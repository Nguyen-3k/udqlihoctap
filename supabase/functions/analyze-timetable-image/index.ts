import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { TIMETABLE_JSON_SCHEMA } from "./schema.ts";
import { TIMETABLE_VISION_PROMPT } from "./prompt.ts";
import { EXAM_SCHEDULE_JSON_SCHEMA } from "./exam_schema.ts";
import { EXAM_SCHEDULE_VISION_PROMPT } from "./exam_prompt.ts";
import { SUBJECT_LIST_JSON_SCHEMA } from "./subject_schema.ts";
import { SUBJECT_LIST_VISION_PROMPT } from "./subject_prompt.ts";
import { STUDY_PLAN_JSON_SCHEMA } from "./study_plan_schema.ts";
import { buildStudyPlanPrompt } from "./study_plan_prompt.ts";
import {
  validateAndNormalizeAiResponse,
  validateAndNormalizeExamResponse,
  validateAndNormalizeSubjectResponse,
  validateAndNormalizeStudyPlanResponse,
} from "./validation.ts";
import {
  AI_ASSISTANT_JSON_SCHEMA,
  AI_ASSISTANT_LIMITS,
  AI_ASSISTANT_THINKING_CONFIG,
  buildAiAssistantPrompt,
  estimateTokens,
  validateAndNormalizeAiAssistantResponse,
} from "./ai_assistant_config.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Giới hạn kích thước ảnh tối đa: 8 MB (Phase 7B.0)
const MAX_IMAGE_BYTES = 8 * 1024 * 1024;
// Dự phòng kích thước chuỗi base64 tương đương với 8 MB binary
const MAX_BASE64_LENGTH = Math.ceil((MAX_IMAGE_BYTES * 4) / 3) + 2048;

// Fallback in-memory rate limiter per IP (nếu Supabase DB RPC chưa sẵn sàng)
interface RateLimitRecord {
  count: number;
  resetAt: number;
}
const fallbackRateLimitMap = new Map<string, RateLimitRecord>();

function checkFallbackRateLimit(clientIp: string): boolean {
  const now = Date.now();
  const record = fallbackRateLimitMap.get(clientIp);

  if (!record || now > record.resetAt) {
    fallbackRateLimitMap.set(clientIp, { count: 1, resetAt: now + 60000 });
    return true;
  }

  if (record.count >= 2) {
    return false;
  }

  record.count++;
  return true;
}

Deno.serve(async (req: Request) => {
  // 1. Xử lý preflight CORS
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  // 2. Kiểm tra phương thức HTTP
  if (req.method !== "POST") {
    return new Response(
      JSON.stringify({
        success: false,
        errorCode: "METHOD_NOT_ALLOWED",
        error: "Chỉ hỗ trợ phương thức POST.",
      }),
      {
        status: 405,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // 3. Khởi tạo Supabase client với Service Role Key để gọi atomic RPC
  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const supabase =
    supabaseUrl && supabaseServiceKey
      ? createClient(supabaseUrl, supabaseServiceKey)
      : null;

  // Lấy IP client
  const clientIp =
    req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    req.headers.get("cf-connecting-ip") ||
    "unknown_client";

  // 4. Phân tích nội dung JSON từ client
  let body: any;
  try {
    body = await req.json();
  } catch {
    return new Response(
      JSON.stringify({
        success: false,
        errorCode: "INVALID_JSON",
        error: "Dữ liệu JSON gửi lên không hợp lệ.",
      }),
      {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // Trích xuất installation_id và request_id
  const installationId =
    (body?.installation_id || body?.installationId || "").toString().trim() ||
    `ip_${clientIp}`;
  const requestId =
    (body?.request_id || body?.requestId || "").toString().trim() ||
    crypto.randomUUID();
  const feature =
    (body?.feature || body?.action || "timetable_analysis").toString().trim().toLowerCase();

  // 5. Action: get_quota (Cho phép client đọc số lượt còn lại mà không tốn quota)
  if (body?.action === "get_quota") {
    const isAiAssistantQuota = feature === "ai_assistant";
    if (supabase) {
      try {
        const { data: quotaData, error: quotaErr } = await supabase.rpc(
          isAiAssistantQuota
            ? "get_device_ai_assistant_quota"
            : "get_device_gemini_quota",
          { p_installation_id: installationId }
        );
        if (!quotaErr && quotaData) {
          return new Response(JSON.stringify(quotaData), {
            status: 200,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          });
        }
      } catch (e) {
        console.warn("[Quota Check Error]", e);
      }
    }
    // Fallback response nếu chưa migrate DB
    return new Response(
      JSON.stringify({
        success: true,
        remaining_daily: isAiAssistantQuota ? AI_ASSISTANT_LIMITS.maxRequestsPerDayDevice : 2,
        total_daily_limit: isAiAssistantQuota ? AI_ASSISTANT_LIMITS.maxRequestsPerDayDevice : 2,
        reset_at: new Date(Date.now() + 86400000).toISOString(),
      }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // Chế độ chẩn đoán an toàn: liệt kê danh sách model
  const geminiApiKey = Deno.env.get("GEMINI_API_KEY");
  const configuredModel = (Deno.env.get("GEMINI_MODEL") || "gemini-3.8-flash").trim();
  const apiVersion = "v1beta";

  if (body?.action === "list_models") {
    if (!geminiApiKey) {
      return new Response(
        JSON.stringify({ success: false, error: "GEMINI_API_KEY chưa cấu hình." }),
        { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }
    try {
      const listUrl = `https://generativelanguage.googleapis.com/${apiVersion}/models?key=${geminiApiKey}`;
      const listResp = await fetch(listUrl);
      const listData = await listResp.json();
      return new Response(JSON.stringify(listData), {
        status: listResp.status,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    } catch (err: any) {
      return new Response(
        JSON.stringify({ success: false, error: `Lỗi: ${err?.message || err}` }),
        { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }
  }

  // 6. Kiểm tra dữ liệu ảnh (Base64) - Với feature "study_plan" và "ai_assistant", ảnh là tùy chọn
  const isStudyPlan = feature === "study_plan" || feature === "generate_study_plan";
  const isAiAssistant = feature === "ai_assistant";
  const { image, mimeType } = body || {};
  const hasImage = Boolean(image && typeof image === "string" && image.trim() !== "");

  if (!isStudyPlan && !isAiAssistant && !hasImage) {
    return new Response(
      JSON.stringify({
        success: false,
        errorCode: "INVALID_IMAGE",
        error: "Vui lòng cung cấp dữ liệu hình ảnh dạng Base64 hợp lệ.",
      }),
      {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  let prebuiltAiAssistantPrompt = "";
  if (isAiAssistant) {
    const rawMsg = typeof body?.message === "string" ? body.message.trim() : "";
    if (!rawMsg) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "INVALID_MESSAGE",
          error: "Vui lòng nhập nội dung câu hỏi hợp lệ.",
        }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }
    if (rawMsg.length > 800) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "MESSAGE_TOO_LONG",
          error: "Tin nhắn vượt quá giới hạn 800 ký tự.",
        }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }
    prebuiltAiAssistantPrompt = buildAiAssistantPrompt(body);
    if (estimateTokens(prebuiltAiAssistantPrompt) > AI_ASSISTANT_LIMITS.maxInputTokens) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "INPUT_TOO_LARGE",
          error: `Ngữ cảnh hội thoại vượt quá giới hạn ${AI_ASSISTANT_LIMITS.maxInputTokens} input tokens.`,
        }),
        { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }
  }

  // Làm sạch chuỗi Base64 nếu có ảnh
  let cleanBase64 = "";
  let normalizedMime = "image/jpeg";

  if (hasImage) {
    cleanBase64 = image.includes("base64,")
      ? image.split("base64,")[1].trim()
      : image.trim();

    // 7. Kiểm tra kích thước ảnh: tối đa 8 MB (Phase 7B.0)
    const estimatedByteSize = Math.floor((cleanBase64.length * 3) / 4);
    if (estimatedByteSize > MAX_IMAGE_BYTES || cleanBase64.length > MAX_BASE64_LENGTH) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "IMAGE_TOO_LARGE",
          error: `Dung lượng ảnh vượt quá giới hạn tối đa 8 MB (${(estimatedByteSize / (1024 * 1024)).toFixed(1)} MB). Vui lòng chọn hoặc chụp ảnh có kích thước nhỏ hơn.`,
        }),
        {
          status: 413,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    // 8. Kiểm tra MIME type
    const validMimes = ["image/jpeg", "image/png", "image/webp", "image/jpg"];
    normalizedMime = (mimeType || "image/jpeg").toLowerCase();
    if (!validMimes.includes(normalizedMime)) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "INVALID_IMAGE",
          error: `Định dạng ảnh không được hỗ trợ (${mimeType}). Chỉ hỗ trợ JPG, PNG, WEBP.`,
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }
  }

  // 9. Kiểm tra GEMINI_API_KEY
  if (!geminiApiKey || geminiApiKey.trim() === "") {
    console.error("[Auth Error] GEMINI_API_KEY chưa được thiết lập trên Supabase Secrets.");
    return new Response(
      JSON.stringify({
        success: false,
        errorCode: "CONFIG_ERROR",
        error: "Cấu hình AI chưa hoàn tất: GEMINI_API_KEY chưa được thiết lập trên Supabase Secrets.",
      }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // 10. Atomic RPC: Kiểm tra Quota & Rate Limit (DB-backed atomic acquire lock)
  let quotaAcquired = false;
  let remainingDaily = 2;
  let totalDailyLimit = 2;
  let resetAtStr: string | null = null;

  if (supabase) {
    try {
      const rpcName = isAiAssistant
        ? "check_and_acquire_ai_assistant_quota"
        : "check_and_acquire_gemini_quota";
      const rpcArgs = isAiAssistant
        ? {
            p_installation_id: installationId,
            p_client_ip: clientIp,
            p_request_id: requestId,
            p_model: configuredModel,
          }
        : {
            p_installation_id: installationId,
            p_client_ip: clientIp,
            p_request_id: requestId,
            p_feature: feature,
            p_model: configuredModel,
          };
      const { data: quotaResult, error: quotaRpcError } = await supabase.rpc(
        rpcName,
        rpcArgs
      );

      if (quotaRpcError) {
        console.warn("[Quota RPC Error]", quotaRpcError);
        // Nếu lỗi RPC (chưa tạo function hoặc lỗi connection), fallback qua in-memory rate limiter
        if (!checkFallbackRateLimit(clientIp)) {
          return new Response(
            JSON.stringify({
              success: false,
              errorCode: "RATE_LIMITED",
              error: "Bạn đã gửi yêu cầu quá nhanh. Vui lòng đợi 1 phút trước khi thử lại.",
            }),
            {
              status: 429,
              headers: { ...corsHeaders, "Content-Type": "application/json" },
            }
          );
        }
      } else if (quotaResult) {
        if (!quotaResult.allowed) {
          const errorCode = quotaResult.error_code || "QUOTA_EXCEEDED";
          const status =
            errorCode === "DUPLICATE_REQUEST"
              ? 409
              : errorCode === "REQUEST_IN_PROGRESS"
              ? 409
              : 429;

          return new Response(
            JSON.stringify({
              success: false,
              errorCode,
              error: quotaResult.message || "Yêu cầu bị từ chối do giới hạn sử dụng.",
              remainingDaily: quotaResult.remaining_daily ?? 0,
              totalDailyLimit: quotaResult.total_daily_limit ?? 2,
              resetAt: quotaResult.reset_at,
              retryAfterSeconds: quotaResult.retry_after_seconds,
            }),
            {
              status,
              headers: { ...corsHeaders, "Content-Type": "application/json" },
            }
          );
        }

        quotaAcquired = true;
        remainingDaily = quotaResult.remaining_daily ?? 1;
        totalDailyLimit = quotaResult.total_daily_limit ?? 2;
        resetAtStr = quotaResult.reset_at;
      }
    } catch (dbErr) {
      console.warn("[Quota Check Exception]", dbErr);
    }
  } else {
    // Không có Supabase client, sử dụng fallback memory limiter
    if (!checkFallbackRateLimit(clientIp)) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "RATE_LIMITED",
          error: "Bạn đã gửi yêu cầu quá nhanh. Vui lòng đợi 1 phút trước khi thử lại.",
        }),
        {
          status: 429,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }
  }

  // 11. Chuẩn bị Gemini Payload theo tính năng
  const candidateModels = Array.from(
    new Set([
      configuredModel,
      "gemini-3-flash-preview",
      "gemini-2.5-flash",
    ])
  );

  let activeVisionPrompt = TIMETABLE_VISION_PROMPT;
  let activeJsonSchema: any = TIMETABLE_JSON_SCHEMA;
  let activeValidator: (raw: any) => any = validateAndNormalizeAiResponse;

  if (feature === "exam_schedule" || feature === "analyze_exam_schedule") {
    activeVisionPrompt = EXAM_SCHEDULE_VISION_PROMPT;
    activeJsonSchema = EXAM_SCHEDULE_JSON_SCHEMA;
    activeValidator = validateAndNormalizeExamResponse;
  } else if (feature === "subject_list" || feature === "analyze_subject_list") {
    activeVisionPrompt = SUBJECT_LIST_VISION_PROMPT;
    activeJsonSchema = SUBJECT_LIST_JSON_SCHEMA;
    activeValidator = validateAndNormalizeSubjectResponse;
  } else if (isStudyPlan) {
    activeVisionPrompt = buildStudyPlanPrompt({
      subjects: body?.subjects || [],
      availableSlots: body?.available_slots || body?.availableSlots || [],
      notes: body?.notes || "",
    });
    activeJsonSchema = STUDY_PLAN_JSON_SCHEMA;
    activeValidator = (raw) =>
      validateAndNormalizeStudyPlanResponse(
        raw,
        body?.available_slots || body?.availableSlots
      );
  } else if (isAiAssistant) {
    activeVisionPrompt = prebuiltAiAssistantPrompt || buildAiAssistantPrompt(body);
    activeJsonSchema = AI_ASSISTANT_JSON_SCHEMA;
    activeValidator = validateAndNormalizeAiAssistantResponse;
  }

  const contentParts: any[] = [{ text: activeVisionPrompt }];
  if (hasImage && cleanBase64) {
    contentParts.push({
      inline_data: {
        mime_type:
          normalizedMime === "image/jpg" ? "image/jpeg" : normalizedMime,
        data: cleanBase64,
      },
    });
  }

  const geminiPayload = {
    contents: [
      {
        role: "user",
        parts: contentParts,
      },
    ],
    generationConfig: {
      response_mime_type: "application/json",
      response_schema: activeJsonSchema,
      temperature: isAiAssistant ? 0.2 : 0.1,
      maxOutputTokens: isAiAssistant
        ? AI_ASSISTANT_LIMITS.maxOutputTokens
        : 2048, // Phase 7B.0: Giới hạn 2048 output tokens (800 cho AI Assistant)
      ...(isAiAssistant ? { thinkingConfig: AI_ASSISTANT_THINKING_CONFIG } : {}),
    },
  };

  let finalStatus = "failed";
  let promptTokens = 0;
  let outputTokens = 0;
  let totalTokens = 0;
  let finalErrorCode: string | null = null;
  const startTime = Date.now();
  const aiDeadlineAt = startTime + AI_ASSISTANT_LIMITS.totalTimeoutMs;

  try {
    let geminiResponse: Response | null = null;
    let activeModel = configuredModel;
    let lastErrorDetail = "";
    let lastStatusCode = 0;

    for (let i = 0; i < candidateModels.length; i++) {
      if (isAiAssistant) {
        const remainingBudgetMs = aiDeadlineAt - Date.now();
        if (remainingBudgetMs <= 0) {
          const timeoutErr = new Error("AI Assistant total timeout budget exceeded");
          timeoutErr.name = "AbortError";
          throw timeoutErr;
        }
        if (i > 0 && remainingBudgetMs < AI_ASSISTANT_LIMITS.minFallbackBudgetMs) {
          console.warn(
            `[AI Assistant Fallback Skipped] Remaining budget ${remainingBudgetMs}ms < ${AI_ASSISTANT_LIMITS.minFallbackBudgetMs}ms`
          );
          break;
        }
      }

      activeModel = candidateModels[i];
      const geminiUrl = `https://generativelanguage.googleapis.com/${apiVersion}/models/${activeModel}:generateContent?key=${geminiApiKey}`;

      console.log(
        `[Gemini Call Start] Attempt ${i + 1}/${candidateModels.length}. Model: ${activeModel}, RequestId: ${requestId}, Payload length: ${cleanBase64.length} chars`
      );

      // Retry policy: AI Assistant không tự động retry; OCR retry tối đa 1 lần khi gặp 429/503
      const maxRetriesPerModel = isAiAssistant ? 0 : 1;
      let attempt = 0;

      while (attempt <= maxRetriesPerModel) {
        attempt++;
        const abortController = new AbortController();
        const timeoutMs = isAiAssistant
          ? Math.max(1, aiDeadlineAt - Date.now())
          : 25000;
        const timeoutId = setTimeout(() => abortController.abort(), timeoutMs);

        try {
          geminiResponse = await fetch(geminiUrl, {
            method: "POST",
            headers: { "Content-Type": "application/json" },
            body: JSON.stringify(geminiPayload),
            signal: abortController.signal,
          });
        } catch (fetchErr: any) {
          const isTimeout = fetchErr?.name === "AbortError";
          console.warn(`[Gemini Fetch Error] Model: ${activeModel}, Attempt: ${attempt}, Timeout: ${isTimeout}`);
          if (isAiAssistant) {
            // AI Assistant uses a shared total deadline and never falls back after a timeout.
            throw fetchErr;
          }
          if (attempt <= maxRetriesPerModel && !isTimeout) {
            const jitterDelay = 1000 + Math.random() * 500;
            await new Promise((r) => setTimeout(r, jitterDelay));
            continue;
          }
          if (i < candidateModels.length - 1) {
            break; // Thử model tiếp theo
          }
          throw fetchErr;
        } finally {
          clearTimeout(timeoutId);
        }

        if (geminiResponse.ok) {
          break; // Thành công!
        }

        lastStatusCode = geminiResponse.status;
        try {
          const errJson = await geminiResponse.json();
          lastErrorDetail = errJson?.error?.message || "";
        } catch {
          lastErrorDetail = await geminiResponse.text().catch(() => "");
        }

        // Retry nếu là 429 hoặc 503 từ Google
        if ((lastStatusCode === 429 || lastStatusCode === 503) && attempt <= maxRetriesPerModel) {
          console.log(`[Gemini Retry] Status: ${lastStatusCode}, Waiting with jitter backoff...`);
          const jitterDelay = 1500 * attempt + Math.random() * 500;
          await new Promise((r) => setTimeout(r, jitterDelay));
          continue;
        }

        break;
      }

      if (geminiResponse && geminiResponse.ok) {
        break;
      }

      const shouldFailover =
        lastStatusCode === 503 ||
        lastStatusCode === 500 ||
        lastStatusCode === 502 ||
        lastStatusCode === 504 ||
        lastStatusCode === 404 ||
        lastStatusCode === 429;
      if (shouldFailover && i < candidateModels.length - 1) {
        if (
          isAiAssistant &&
          aiDeadlineAt - Date.now() < AI_ASSISTANT_LIMITS.minFallbackBudgetMs
        ) {
          console.warn(`[AI Assistant Failover Skipped] Insufficient remaining budget after ${lastStatusCode}.`);
          break;
        }
        console.log(`[Gemini Failover] Model ${activeModel} failed (${lastStatusCode}), switching to ${candidateModels[i + 1]}.`);
        continue;
      }

      break;
    }

    // 12. Xử lý phản hồi lỗi từ Google Gemini
    if (!geminiResponse || !geminiResponse.ok) {
      const statusCode = lastStatusCode || 500;
      if (isAiAssistant) {
        if (statusCode === 429) {
          finalErrorCode = "RATE_LIMITED";
          return new Response(
            JSON.stringify({
              success: false,
              errorCode: finalErrorCode,
              error: "Trợ lý AI đang nhận quá nhiều yêu cầu. Vui lòng thử lại sau 1-2 phút.",
              remainingDaily,
              totalDailyLimit,
              resetAt: resetAtStr,
            }),
            { status: 429, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }
        if (statusCode === 503) {
          finalErrorCode = "UPSTREAM_UNAVAILABLE";
          return new Response(
            JSON.stringify({
              success: false,
              errorCode: finalErrorCode,
              error: "Dịch vụ AI tạm thời quá tải. Vui lòng thử lại sau ít phút.",
              remainingDaily,
              totalDailyLimit,
            }),
            { status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }
        if (statusCode === 404 || (statusCode === 400 && /model/i.test(lastErrorDetail))) {
          finalErrorCode = "INVALID_MODEL";
          return new Response(
            JSON.stringify({
              success: false,
              errorCode: finalErrorCode,
              error: "Cấu hình model AI hiện tại không khả dụng. Vui lòng thử lại sau.",
              remainingDaily,
              totalDailyLimit,
            }),
            { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } }
          );
        }
        finalErrorCode = "UPSTREAM_UNAVAILABLE";
        return new Response(
          JSON.stringify({
            success: false,
            errorCode: finalErrorCode,
            error: "Dịch vụ trợ lý AI tạm thời gặp sự cố. Vui lòng thử lại sau.",
            remainingDaily,
            totalDailyLimit,
          }),
          { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      finalErrorCode = `GEMINI_HTTP_${statusCode}`;
      const sanitizedDetail = lastErrorDetail.replace(/key=[^&\s]+/gi, "key=[REDACTED]").trim();

      if (statusCode === 429) {
        finalErrorCode = "GOOGLE_RATE_LIMIT_EXCEEDED";
        return new Response(
          JSON.stringify({
            success: false,
            errorCode: finalErrorCode,
            error: "Hạn mức gọi Google Gemini AI tạm thời bị giới hạn. Vui lòng thử lại sau 1-2 phút.",
            remainingDaily,
            totalDailyLimit,
            resetAt: resetAtStr,
            detail: sanitizedDetail,
          }),
          { status: 429, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      if (statusCode === 503) {
        finalErrorCode = "GEMINI_UNAVAILABLE";
        return new Response(
          JSON.stringify({
            success: false,
            errorCode: finalErrorCode,
            error: "Dịch vụ Google Gemini AI đang quá tải hoặc tạm thời không khả dụng (HTTP 503). Vui lòng thử lại sau ít phút.",
            remainingDaily,
            totalDailyLimit,
            detail: sanitizedDetail,
          }),
          { status: 503, headers: { ...corsHeaders, "Content-Type": "application/json" } }
        );
      }

      return new Response(
        JSON.stringify({
          success: false,
          errorCode: finalErrorCode,
          error: `Dịch vụ Gemini AI tạm thời gặp sự cố (HTTP ${statusCode}). Vui lòng thử lại sau.`,
          remainingDaily,
          totalDailyLimit,
          detail: sanitizedDetail,
        }),
        { status: 502, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // 13. Phân tích kết quả và Token Usage
    const geminiData = await geminiResponse.json();
    const usageMetadata = geminiData?.usageMetadata;
    promptTokens = Number(usageMetadata?.promptTokenCount || 0);
    outputTokens = Number(usageMetadata?.candidatesTokenCount || 0);
    totalTokens = Number(usageMetadata?.totalTokenCount || 0);

    // Kiểm tra finishReason: phát hiện nếu token bị cắt ngắn
    const candidate = geminiData?.candidates?.[0];
    const finishReason = candidate?.finishReason;
    if (finishReason === "MAX_TOKENS") {
      finalErrorCode = isAiAssistant ? "INVALID_RESPONSE" : "TOKEN_LIMIT_EXCEEDED";
      console.warn(`[Token Limit Exceeded] FinishReason: MAX_TOKENS, OutputTokens: ${outputTokens}`);
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: finalErrorCode,
          error: isAiAssistant
            ? `Phản hồi trợ lý AI vượt giới hạn ${AI_ASSISTANT_LIMITS.maxOutputTokens} output tokens. Vui lòng đặt câu hỏi ngắn gọn hơn.`
            : "Thời khóa biểu quá dài khiến phản hồi AI bị ngắt quãng do vượt giới hạn token (2048 output tokens). Vui lòng chụp/chọn ảnh với phạm vi ít tuần hơn hoặc chia nhỏ thời khóa biểu.",
          remainingDaily,
          totalDailyLimit,
          tokenUsage: { promptTokens, outputTokens, totalTokens },
        }),
        { status: isAiAssistant ? 502 : 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const candidateText = candidate?.content?.parts?.[0]?.text;
    if (!candidateText || typeof candidateText !== "string") {
      finalErrorCode = isAiAssistant ? "INVALID_RESPONSE" : "EMPTY_AI_RESPONSE";
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: finalErrorCode,
          error: isAiAssistant
            ? "Trợ lý AI không trả về nội dung hợp lệ. Vui lòng thử lại."
            : "Gemini Vision không trích xuất được dữ liệu văn bản từ ảnh.",
          remainingDaily,
          totalDailyLimit,
        }),
        { status: isAiAssistant ? 502 : 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    // 14. Parse JSON và chuẩn hóa dữ liệu
    let rawParsed: any;
    try {
      rawParsed = JSON.parse(candidateText);
    } catch {
      finalErrorCode = isAiAssistant ? "INVALID_RESPONSE" : "JSON_PARSE_ERROR";
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: finalErrorCode,
          error: isAiAssistant
            ? "Phản hồi từ trợ lý AI không đúng định dạng. Vui lòng thử lại."
            : "Dữ liệu trả về từ Gemini không đúng định dạng JSON.",
          remainingDaily,
          totalDailyLimit,
        }),
        { status: isAiAssistant ? 502 : 200, headers: { ...corsHeaders, "Content-Type": "application/json" } }
      );
    }

    const validatedResult = activeValidator(rawParsed);
    finalStatus = "success";

    // Bổ sung metadata giới hạn sử dụng vào response cho client
    const responsePayload = {
      ...validatedResult,
      remainingDaily,
      totalDailyLimit,
      resetAt: resetAtStr,
      tokenUsage: {
        promptTokens,
        outputTokens,
        totalTokens,
      },
    };

    console.log(
      `[AI Success] RequestId: ${requestId}, Tokens: (P: ${promptTokens}, O: ${outputTokens}, T: ${totalTokens}), Remaining: ${remainingDaily}/${totalDailyLimit}`
    );

    return new Response(JSON.stringify(responsePayload), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err: any) {
    const isTimeout = err?.name === "AbortError";
    finalErrorCode = isTimeout ? "TIMEOUT" : "INTERNAL_ERROR";
    const errorMessage = isAiAssistant
      ? isTimeout
        ? "Trợ lý AI phản hồi quá thời gian chờ. Vui lòng thử lại sau ít phút."
        : "Trợ lý AI tạm thời gặp sự cố xử lý. Vui lòng thử lại sau."
      : isTimeout
      ? "Quá trình phân tích ảnh bằng Gemini AI bị quá hạn (Timeout 25s). Vui lòng thử lại với ảnh dung lượng nhỏ hơn."
      : "Đã xảy ra sự cố không mong muốn trong quá trình xử lý Edge Function.";

    return new Response(
      JSON.stringify({
        success: false,
        errorCode: finalErrorCode,
        error: errorMessage,
        remainingDaily,
        totalDailyLimit,
      }),
      {
        status: isAiAssistant && isTimeout ? 504 : 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  } finally {
    // 15. Giải phóng lock in-flight và lưu thông tin usage / latency / tokens
    const durationMs = Date.now() - startTime;
    if (quotaAcquired && supabase) {
      try {
        await supabase.rpc(
          isAiAssistant ? "release_ai_assistant_quota" : "release_gemini_quota",
          {
            p_request_id: requestId,
            p_status: finalStatus,
            p_prompt_tokens: promptTokens,
            p_output_tokens: outputTokens,
            p_total_tokens: totalTokens,
            p_latency_ms: durationMs,
            p_error_code: finalErrorCode,
          }
        );
      } catch (relErr) {
        console.error("[Release Quota Error]", relErr);
      }
    }
  }
});
