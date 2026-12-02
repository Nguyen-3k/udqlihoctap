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
  buildAiAssistantPrompt,
  estimateTokens,
  validateAndNormalizeAiAssistantResponse,
} from "./ai_assistant_config.ts";
import {
  FREE_MODEL_ALLOWLIST,
  orchestrateOpenRouterFreeCall,
  PRIMARY_GEMMA_MODEL_ID,
} from "./openrouter_client.ts";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// Giới hạn kích thước ảnh tối đa: 8 MB
const MAX_IMAGE_BYTES = 8 * 1024 * 1024;
const MAX_BASE64_LENGTH = Math.ceil((MAX_IMAGE_BYTES * 4) / 3) + 2048;

// Fallback in-memory rate limiter per IP cho AI Assistant (chống spam nhanh)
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

  if (record.count >= 5) {
    return false;
  }

  record.count++;
  return true;
}

function buildJsonSystemPrompt(jsonSchema: unknown): string {
  return (
    "You are an accurate academic data extraction assistant. " +
    "Return ONLY a single valid JSON object (no markdown fences, no commentary) " +
    "that strictly conforms to this JSON schema:\n" +
    JSON.stringify(jsonSchema)
  );
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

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

  const supabaseUrl = Deno.env.get("SUPABASE_URL") || "";
  const supabaseServiceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "";
  const supabase =
    supabaseUrl && supabaseServiceKey
      ? createClient(supabaseUrl, supabaseServiceKey)
      : null;

  const clientIp =
    req.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ||
    req.headers.get("cf-connecting-ip") ||
    "unknown_client";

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

  const installationId =
    (body?.installation_id || body?.installationId || "").toString().trim() ||
    `ip_${clientIp}`;
  const requestId =
    (body?.request_id || body?.requestId || "").toString().trim() ||
    crypto.randomUUID();
  const feature =
    (body?.feature || body?.action || "timetable_analysis")
      .toString()
      .trim()
      .toLowerCase();

  // Action: get_quota (không áp đặt giới hạn 2 lượt/ngày cho người dùng cá nhân)
  if (body?.action === "get_quota") {
    const isAiAssistantQuota = feature === "ai_assistant";
    if (!isAiAssistantQuota) {
      return new Response(
        JSON.stringify({
          success: true,
          unlimited: true,
          provider: "openrouter",
          model: PRIMARY_GEMMA_MODEL_ID,
          remaining_daily: 999,
          total_daily_limit: 999,
          reset_at: new Date(Date.now() + 86400000).toISOString(),
        }),
        {
          status: 200,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    if (supabase) {
      try {
        const { data: quotaData, error: quotaErr } = await supabase.rpc(
          "get_device_ai_assistant_quota",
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

    return new Response(
      JSON.stringify({
        success: true,
        provider: "openrouter",
        model: PRIMARY_GEMMA_MODEL_ID,
        remaining_daily: AI_ASSISTANT_LIMITS.maxRequestsPerDayDevice,
        total_daily_limit: AI_ASSISTANT_LIMITS.maxRequestsPerDayDevice,
        reset_at: new Date(Date.now() + 86400000).toISOString(),
      }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // Diagnostic endpoint (không làm lộ API key)
  if (body?.action === "list_models") {
    return new Response(
      JSON.stringify({
        success: true,
        provider: "openrouter",
        model: PRIMARY_GEMMA_MODEL_ID,
        allowlist: Object.keys(FREE_MODEL_ALLOWLIST),
      }),
      {
        status: 200,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  const openRouterApiKey = Deno.env.get("OPENROUTER_API_KEY") || "";
  const isStudyPlan =
    feature === "study_plan" || feature === "generate_study_plan";
  const isAiAssistant = feature === "ai_assistant";
  const { image, mimeType } = body || {};
  const hasImage = Boolean(
    image && typeof image === "string" && image.trim() !== ""
  );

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
    const rawMsg =
      typeof body?.message === "string" ? body.message.trim() : "";
    if (!rawMsg) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "INVALID_MESSAGE",
          error: "Vui lòng nhập nội dung câu hỏi hợp lệ.",
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }
    if (rawMsg.length > 800) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "MESSAGE_TOO_LONG",
          error: "Tin nhắn vượt quá giới hạn 800 ký tự.",
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }
    prebuiltAiAssistantPrompt = buildAiAssistantPrompt(body);
    if (
      estimateTokens(prebuiltAiAssistantPrompt) >
      AI_ASSISTANT_LIMITS.maxInputTokens
    ) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "INPUT_TOO_LARGE",
          error: `Ngữ cảnh hội thoại vượt quá giới hạn ${AI_ASSISTANT_LIMITS.maxInputTokens} input tokens.`,
        }),
        {
          status: 400,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }
  }

  let cleanBase64 = "";
  let normalizedMime = "image/jpeg";

  if (hasImage) {
    cleanBase64 = image.includes("base64,")
      ? image.split("base64,")[1].trim()
      : image.trim();

    const estimatedByteSize = Math.floor((cleanBase64.length * 3) / 4);
    if (
      estimatedByteSize > MAX_IMAGE_BYTES ||
      cleanBase64.length > MAX_BASE64_LENGTH
    ) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "IMAGE_TOO_LARGE",
          error: `Dung lượng ảnh vượt quá giới hạn tối đa 8 MB (${(estimatedByteSize / (1024 * 1024)).toFixed(1)} MB). Vui lòng chọn ảnh có kích thước nhỏ hơn.`,
        }),
        {
          status: 413,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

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

  if (!openRouterApiKey || openRouterApiKey.trim() === "") {
    console.error(
      "[Auth Error] OPENROUTER_API_KEY chưa được thiết lập trên Supabase Secrets."
    );
    return new Response(
      JSON.stringify({
        success: false,
        errorCode: "CONFIG_ERROR",
        error:
          "Cấu hình AI chưa hoàn tất: OPENROUTER_API_KEY chưa được thiết lập trên Supabase Secrets.",
      }),
      {
        status: 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  }

  // Không áp dụng giới hạn 2 lượt/ngày cho phân tích ảnh TKB/lịch thi/môn học/kế hoạch ôn thi
  let quotaAcquired = false;
  let remainingDaily = 999;
  let totalDailyLimit = 999;
  let resetAtStr: string | null = null;

  if (isAiAssistant && supabase) {
    try {
      const { data: quotaResult, error: quotaRpcError } = await supabase.rpc(
        "check_and_acquire_ai_assistant_quota",
        {
          p_installation_id: installationId,
          p_client_ip: clientIp,
          p_request_id: requestId,
          p_model: PRIMARY_GEMMA_MODEL_ID,
        }
      );

      if (quotaRpcError) {
        console.warn("[Quota RPC Error]", quotaRpcError);
        if (!checkFallbackRateLimit(clientIp)) {
          return new Response(
            JSON.stringify({
              success: false,
              errorCode: "RATE_LIMITED",
              error:
                "Bạn đã gửi yêu cầu quá nhanh. Vui lòng đợi 1 phút trước khi thử lại.",
            }),
            {
              status: 429,
              headers: { ...corsHeaders, "Content-Type": "application/json" },
            }
          );
        }
      } else if (quotaResult && !quotaResult.allowed) {
        const errorCode = quotaResult.error_code || "QUOTA_EXCEEDED";
        const status =
          errorCode === "DUPLICATE_REQUEST" ||
          errorCode === "REQUEST_IN_PROGRESS"
            ? 409
            : 429;
        return new Response(
          JSON.stringify({
            success: false,
            errorCode,
            error:
              quotaResult.message ||
              "Yêu cầu bị từ chối do giới hạn sử dụng.",
            remainingDaily: quotaResult.remaining_daily ?? 0,
            totalDailyLimit: quotaResult.total_daily_limit ?? 999,
            resetAt: quotaResult.reset_at,
            retryAfterSeconds: quotaResult.retry_after_seconds,
          }),
          {
            status,
            headers: { ...corsHeaders, "Content-Type": "application/json" },
          }
        );
      } else if (quotaResult) {
        quotaAcquired = true;
        remainingDaily = quotaResult.remaining_daily ?? 999;
        totalDailyLimit = quotaResult.total_daily_limit ?? 999;
        resetAtStr = quotaResult.reset_at;
      }
    } catch (dbErr) {
      console.warn("[Quota Check Exception]", dbErr);
    }
  } else if (isAiAssistant) {
    if (!checkFallbackRateLimit(clientIp)) {
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: "RATE_LIMITED",
          error:
            "Bạn đã gửi yêu cầu quá nhanh. Vui lòng đợi 1 phút trước khi thử lại.",
        }),
        {
          status: 429,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }
  }

  let activePrompt = TIMETABLE_VISION_PROMPT;
  let activeJsonSchema: unknown = TIMETABLE_JSON_SCHEMA;
  let activeValidator: (raw: any) => any = validateAndNormalizeAiResponse;

  if (feature === "exam_schedule" || feature === "analyze_exam_schedule") {
    activePrompt = EXAM_SCHEDULE_VISION_PROMPT;
    activeJsonSchema = EXAM_SCHEDULE_JSON_SCHEMA;
    activeValidator = validateAndNormalizeExamResponse;
  } else if (feature === "subject_list" || feature === "analyze_subject_list") {
    activePrompt = SUBJECT_LIST_VISION_PROMPT;
    activeJsonSchema = SUBJECT_LIST_JSON_SCHEMA;
    activeValidator = validateAndNormalizeSubjectResponse;
  } else if (isStudyPlan) {
    activePrompt = buildStudyPlanPrompt({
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
    activePrompt = prebuiltAiAssistantPrompt || buildAiAssistantPrompt(body);
    activeJsonSchema = AI_ASSISTANT_JSON_SCHEMA;
    activeValidator = validateAndNormalizeAiAssistantResponse;
  }

  let finalStatus = "failed";
  let promptTokens = 0;
  let outputTokens = 0;
  let totalTokens = 0;
  let finalErrorCode: string | null = null;
  const startTime = Date.now();

  const normalizedFeature =
    feature === "analyze_exam_schedule"
      ? "exam_schedule"
      : feature === "analyze_subject_list"
      ? "subject_list"
      : isStudyPlan
      ? "study_plan"
      : isAiAssistant
      ? "ai_assistant"
      : "timetable_analysis";

  try {
    const aiResult = await orchestrateOpenRouterFreeCall({
      apiKey: openRouterApiKey,
      feature: normalizedFeature,
      systemPrompt: buildJsonSystemPrompt(activeJsonSchema),
      prompt: activePrompt,
      imageBase64: hasImage ? cleanBase64 : undefined,
      imageMimeType: normalizedMime,
      temperature: isAiAssistant ? 0.2 : 0.1,
      maxTokens: isAiAssistant ? AI_ASSISTANT_LIMITS.maxOutputTokens : 2048,
      attemptTimeoutMs: isAiAssistant
        ? AI_ASSISTANT_LIMITS.totalTimeoutMs
        : 20000,
      totalDeadlineMs: isAiAssistant
        ? AI_ASSISTANT_LIMITS.totalTimeoutMs
        : 42000,
      startTimeMs: startTime,
      requestId,
      validator: (rawJson) => {
        try {
          const normalized = activeValidator(rawJson);
          if (normalized && typeof normalized === "object" && normalized.success === false) {
            return {
              valid: false,
              reason: normalized.message || "Dữ liệu AI trả về không hợp lệ hoặc rỗng.",
            };
          }
          return { valid: true, value: normalized };
        } catch (err: any) {
          return {
            valid: false,
            reason: err?.message || "Lỗi kiểm tra cấu trúc JSON.",
          };
        }
      },
    });

    promptTokens = aiResult.promptTokens;
    outputTokens = aiResult.outputTokens;
    totalTokens = aiResult.totalTokens;

    if (!aiResult.ok || aiResult.validatedData == null) {
      finalErrorCode = aiResult.errorCode || "UPSTREAM_UNAVAILABLE";
      return new Response(
        JSON.stringify({
          success: false,
          errorCode: finalErrorCode,
          outcome: aiResult.outcome,
          usedFallback: aiResult.usedFallback,
          model: aiResult.model,
          rateLimitSource: aiResult.rateLimitSource ?? null,
          error:
            aiResult.errorMessage ||
            "Các dịch vụ AI miễn phí hiện đang bận. Dữ liệu OCR vẫn được giữ lại để bạn chỉnh sửa thủ công.",
          remainingDaily,
          totalDailyLimit,
          resetAt: resetAtStr,
          retryAfterSeconds: aiResult.retryAfterSeconds,
          detail: aiResult.rawDetail,
          diagnostics: aiResult.diagnostics,
        }),
        {
          status: aiResult.statusCode,
          headers: { ...corsHeaders, "Content-Type": "application/json" },
        }
      );
    }

    const validatedResult = aiResult.validatedData as Record<string, unknown>;
    finalStatus = "success";

    const responsePayload = {
      ...validatedResult,
      provider: "openrouter",
      model: aiResult.model,
      usedFallback: aiResult.usedFallback,
      outcome: aiResult.outcome,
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
      `[OpenRouter Success] Outcome: ${aiResult.outcome}, Model: ${aiResult.model}, RequestId: ${requestId}, Tokens: (P: ${promptTokens}, O: ${outputTokens}, T: ${totalTokens})`
    );

    return new Response(JSON.stringify(responsePayload), {
      status: 200,
      headers: { ...corsHeaders, "Content-Type": "application/json" },
    });
  } catch (err: any) {
    const isTimeout = err?.name === "AbortError";
    finalErrorCode = isTimeout ? "TIMEOUT" : "INTERNAL_ERROR";
    return new Response(
      JSON.stringify({
        success: false,
        errorCode: finalErrorCode,
        error: isTimeout
          ? "Quá trình phân tích bằng Gemma (OpenRouter) bị quá thời gian chờ."
          : "Đã xảy ra sự cố không mong muốn trong quá trình xử lý Edge Function.",
        remainingDaily,
        totalDailyLimit,
      }),
      {
        status: isTimeout ? 504 : 500,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      }
    );
  } finally {
    const durationMs = Date.now() - startTime;
    if (quotaAcquired && supabase) {
      try {
        await supabase.rpc("release_ai_assistant_quota", {
          p_request_id: requestId,
          p_status: finalStatus,
          p_prompt_tokens: promptTokens,
          p_output_tokens: outputTokens,
          p_total_tokens: totalTokens,
          p_latency_ms: durationMs,
          p_error_code: finalErrorCode,
        });
      } catch (relErr) {
        console.error("[Release Quota Error]", relErr);
      }
    }
  }
});
