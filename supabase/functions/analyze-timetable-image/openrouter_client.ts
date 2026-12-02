// Shared OpenRouter AI Orchestrator for ExamPilot
// Enforces free-only model allowlist, max 2 AI requests per task (1 primary + at most 1 fallback),
// strict cost/capability guards, and safe structured diagnostic logging.

export const OPENROUTER_CHAT_COMPLETIONS_URL =
  "https://openrouter.ai/api/v1/chat/completions";
export const OPENROUTER_MODELS_URL = "https://openrouter.ai/api/v1/models";
export const MODEL_PRICING_CACHE_TTL_MS = 10 * 60 * 1000; // 10 minutes

export const PRIMARY_GEMMA_MODEL_ID = "google/gemma-4-31b-it:free";

export interface LiveOpenRouterModelInfo {
  readonly id: string;
  readonly promptPrice: number;
  readonly completionPrice: number;
  readonly inputModalities: readonly string[];
}

interface LivePricingCacheEntry {
  readonly fetchedAtMs: number;
  readonly models: ReadonlyMap<string, LiveOpenRouterModelInfo>;
}

let livePricingCache: LivePricingCacheEntry | null = null;

export function clearLivePricingCacheForTest(): void {
  livePricingCache = null;
}

export type OrchestratorOutcome =
  | "PRIMARY_SUCCESS"
  | "FALLBACK_SUCCESS"
  | "ALL_MODELS_FAILED"
  | "PLATFORM_QUOTA_EXCEEDED"
  | "PROVIDER_RATE_LIMITED"
  | "INVALID_MODEL_CONFIGURATION"
  | "PAID_MODEL_BLOCKED";

export interface AllowedFreeModelSpec {
  readonly id: string;
  readonly role: "primary" | "fallback";
  readonly priority: number;
  readonly promptPrice: number;
  readonly completionPrice: number;
  readonly supportsImage: boolean;
  readonly supportsText: boolean;
  readonly supportsResponseFormat: boolean;
}

/**
 * Verified free-model allowlist (checked against https://openrouter.ai/api/v1/models):
 * - All models have promptPrice = 0, completionPrice = 0, and `:free` suffix.
 * - Client requests CANNOT override or inject arbitrary model IDs.
 */
export const FREE_MODEL_ALLOWLIST: Readonly<Record<string, AllowedFreeModelSpec>> =
  Object.freeze({
    "google/gemma-4-31b-it:free": {
      id: "google/gemma-4-31b-it:free",
      role: "primary",
      priority: 0,
      promptPrice: 0,
      completionPrice: 0,
      supportsImage: true,
      supportsText: true,
      supportsResponseFormat: true,
    },
    "google/gemma-4-26b-a4b-it:free": {
      id: "google/gemma-4-26b-a4b-it:free",
      role: "fallback",
      priority: 1,
      promptPrice: 0,
      completionPrice: 0,
      supportsImage: true,
      supportsText: true,
      supportsResponseFormat: true,
    },
    "nvidia/nemotron-3.5-super-vl:free": {
      id: "nvidia/nemotron-3.5-super-vl:free",
      role: "fallback",
      priority: 2,
      promptPrice: 0,
      completionPrice: 0,
      supportsImage: true,
      supportsText: true,
      supportsResponseFormat: true,
    },
    "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free": {
      id: "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
      role: "fallback",
      priority: 3,
      promptPrice: 0,
      completionPrice: 0,
      supportsImage: true,
      supportsText: true,
      supportsResponseFormat: false,
    },
  });

export interface FeatureModelPolicy {
  readonly feature: string;
  readonly requiresImage: boolean;
  readonly primaryModelId: string;
  readonly fallbackModelIds: readonly string[];
}

export const FEATURE_POLICIES: Readonly<Record<string, FeatureModelPolicy>> =
  Object.freeze({
    timetable_analysis: {
      feature: "timetable_analysis",
      requiresImage: true,
      primaryModelId: "google/gemma-4-31b-it:free",
      fallbackModelIds: [
        "google/gemma-4-26b-a4b-it:free",
        "nvidia/nemotron-3.5-super-vl:free",
        "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
      ],
    },
    exam_schedule: {
      feature: "exam_schedule",
      requiresImage: true,
      primaryModelId: "google/gemma-4-31b-it:free",
      fallbackModelIds: [
        "google/gemma-4-26b-a4b-it:free",
        "nvidia/nemotron-3.5-super-vl:free",
        "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
      ],
    },
    subject_list: {
      feature: "subject_list",
      requiresImage: true,
      primaryModelId: "google/gemma-4-31b-it:free",
      fallbackModelIds: [
        "google/gemma-4-26b-a4b-it:free",
        "nvidia/nemotron-3.5-super-vl:free",
        "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
      ],
    },
    study_plan: {
      feature: "study_plan",
      requiresImage: false,
      primaryModelId: "google/gemma-4-31b-it:free",
      fallbackModelIds: [
        "google/gemma-4-26b-a4b-it:free",
        "nvidia/nemotron-3.5-super-vl:free",
        "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free",
      ],
    },
    ai_assistant: {
      feature: "ai_assistant",
      requiresImage: false,
      primaryModelId: "google/gemma-4-31b-it:free",
      fallbackModelIds: [
        "google/gemma-4-26b-a4b-it:free",
        "nvidia/nemotron-3.5-super-vl:free",
      ],
    },
  });

export interface OpenRouterDiagnostics {
  requestId: string;
  feature: string;
  model: string;
  attemptedModels: string[];
  successfulModel: string | null;
  totalRequests: number;
  startedAt: string;
  endedAt: string;
  durationMs: number;
  httpStatus: number;
  rateLimitSource: "openrouter_platform" | "provider" | "none";
  fallbackReason: string | null;
  timeoutMs: number;
  validationResult: "passed" | "failed" | "skipped";
  outcome: OrchestratorOutcome;
  errorMessage: string | null;
  errorType: string | null;
  providerCode: string | null;
  providerName: string | null;
  retryAfter: string | null;
  xRateLimitLimit: string | null;
  xRateLimitRemaining: string | null;
  xRateLimitReset: string | null;
}

export interface OrchestratorCallOptions<TValidated = unknown> {
  apiKey: string;
  feature: string;
  prompt: string;
  systemPrompt?: string;
  imageBase64?: string;
  imageMimeType?: string;
  temperature?: number;
  maxTokens?: number;
  attemptTimeoutMs?: number;
  totalDeadlineMs?: number;
  startTimeMs?: number;
  requestId?: string;
  validator?: (rawJson: unknown) => { valid: boolean; value?: TValidated; reason?: string };
  allowlistOverride?: Readonly<Record<string, AllowedFreeModelSpec>>;
  liveModelsOverride?: ReadonlyMap<string, LiveOpenRouterModelInfo>;
  fetchImpl?: typeof fetch;
}

export interface OrchestratorCallResult<TValidated = unknown> {
  ok: boolean;
  statusCode: number;
  outcome: OrchestratorOutcome;
  model: string;
  usedFallback: boolean;
  errorCode?: string;
  errorMessage?: string;
  rateLimitSource?: "openrouter_platform" | "provider" | "none";
  rawDetail?: string;
  diagnostics: OpenRouterDiagnostics;
  contentText?: string;
  parsedJson?: unknown;
  validatedData?: TValidated;
  promptTokens: number;
  outputTokens: number;
  totalTokens: number;
  retryAfterSeconds?: number;
}

export async function fetchVerifiedLiveModels(
  fetchImpl: typeof fetch = fetch,
  nowMs: number = Date.now()
): Promise<{ ok: boolean; models?: ReadonlyMap<string, LiveOpenRouterModelInfo>; reason?: string }> {
  if (
    livePricingCache &&
    nowMs - livePricingCache.fetchedAtMs >= 0 &&
    nowMs - livePricingCache.fetchedAtMs < MODEL_PRICING_CACHE_TTL_MS
  ) {
    return { ok: true, models: livePricingCache.models };
  }

  const abortController = new AbortController();
  const timeoutId = setTimeout(() => abortController.abort(), 5000);
  try {
    const resp = await fetchImpl(OPENROUTER_MODELS_URL, {
      method: "GET",
      headers: { Accept: "application/json" },
      signal: abortController.signal,
    });
    if (!resp.ok) {
      return {
        ok: false,
        reason: `Không thể xác minh giá model từ OpenRouter /models (HTTP ${resp.status}).`,
      };
    }
    const json = await resp.json();
    const list = Array.isArray(json?.data) ? json.data : null;
    if (!list) {
      return {
        ok: false,
        reason: "Phản hồi OpenRouter /models không đúng cấu trúc.",
      };
    }

    const map = new Map<string, LiveOpenRouterModelInfo>();
    for (const item of list) {
      const id = typeof item?.id === "string" ? item.id.trim() : "";
      if (!id) continue;
      const promptPrice = Number(item?.pricing?.prompt);
      const completionPrice = Number(item?.pricing?.completion);
      const inputModalities = Array.isArray(item?.architecture?.input_modalities)
        ? item.architecture.input_modalities.map((m: unknown) => String(m).toLowerCase())
        : [];
      map.set(id, {
        id,
        promptPrice: Number.isFinite(promptPrice) ? promptPrice : Number.NaN,
        completionPrice: Number.isFinite(completionPrice) ? completionPrice : Number.NaN,
        inputModalities,
      });
    }

    livePricingCache = { fetchedAtMs: nowMs, models: map };
    return { ok: true, models: map };
  } catch (err: any) {
    return {
      ok: false,
      reason: `Lỗi kết nối khi xác minh giá OpenRouter /models: ${err?.message || err}`,
    };
  } finally {
    clearTimeout(timeoutId);
  }
}

export function validateModelEligibility(
  modelId: string,
  requiresImage: boolean,
  allowlist: Readonly<Record<string, AllowedFreeModelSpec>> = FREE_MODEL_ALLOWLIST,
  liveModels?: ReadonlyMap<string, LiveOpenRouterModelInfo>
): { eligible: boolean; outcome?: OrchestratorOutcome; reason?: string; spec?: AllowedFreeModelSpec } {
  const spec = allowlist[modelId];
  if (!spec) {
    return {
      eligible: false,
      outcome: "INVALID_MODEL_CONFIGURATION",
      reason: `Model ${modelId} không nằm trong danh sách cho phép.`,
    };
  }
  if (!spec.id.endsWith(":free") || spec.id === "openrouter/auto") {
    return {
      eligible: false,
      outcome: "PAID_MODEL_BLOCKED",
      reason: `Model ${modelId} không có hậu tố :free nên bị chặn để bảo vệ chi phí.`,
    };
  }
  if (spec.promptPrice !== 0 || spec.completionPrice !== 0) {
    return {
      eligible: false,
      outcome: "PAID_MODEL_BLOCKED",
      reason: `Model ${modelId} có giá > 0 nên bị chặn để bảo vệ chi phí.`,
    };
  }
  if (requiresImage && !spec.supportsImage) {
    return {
      eligible: false,
      outcome: "INVALID_MODEL_CONFIGURATION",
      reason: `Model ${modelId} không hỗ trợ đầu vào hình ảnh.`,
    };
  }
  if (!requiresImage && !spec.supportsText) {
    return {
      eligible: false,
      outcome: "INVALID_MODEL_CONFIGURATION",
      reason: `Model ${modelId} không hỗ trợ đầu vào văn bản.`,
    };
  }

  // Live OpenRouter /models verification (fail-closed if liveModels provided and model is missing/paid/unsupported)
  if (liveModels) {
    const live = liveModels.get(modelId);
    if (!live) {
      return {
        eligible: false,
        outcome: "INVALID_MODEL_CONFIGURATION",
        reason: `Model ${modelId} không còn tồn tại trên OpenRouter /models.`,
      };
    }
    if (live.promptPrice !== 0 || live.completionPrice !== 0) {
      return {
        eligible: false,
        outcome: "PAID_MODEL_BLOCKED",
        reason: `Model ${modelId} hiện có giá không miễn phí trên OpenRouter /models (prompt=${live.promptPrice}, completion=${live.completionPrice}).`,
      };
    }
    if (requiresImage && !live.inputModalities.includes("image")) {
      return {
        eligible: false,
        outcome: "INVALID_MODEL_CONFIGURATION",
        reason: `Model ${modelId} không hỗ trợ đầu vào image theo OpenRouter /models.`,
      };
    }
  }

  return { eligible: true, spec };
}

export function extractAndParseGemmaJson(rawText: string): unknown | null {
  if (!rawText || typeof rawText !== "string") return null;
  let cleaned = rawText.trim();

  try {
    return JSON.parse(cleaned);
  } catch {
    // continue
  }

  const fenceMatch = cleaned.match(/```(?:json)?\s*([\s\S]*?)```/i);
  if (fenceMatch && fenceMatch[1]) {
    const inner = fenceMatch[1].trim();
    try {
      return JSON.parse(inner);
    } catch {
      cleaned = inner;
    }
  }

  const firstBrace = cleaned.indexOf("{");
  const lastBrace = cleaned.lastIndexOf("}");
  if (firstBrace !== -1 && lastBrace > firstBrace) {
    const candidate = cleaned.slice(firstBrace, lastBrace + 1);
    try {
      return JSON.parse(candidate);
    } catch {
      const repaired = candidate.replace(/,\s*([}\]])/g, "$1");
      try {
        return JSON.parse(repaired);
      } catch {
        // continue
      }
    }
  }

  return null;
}

function parseRetryAfterSeconds(headerValue: string | null): number | undefined {
  if (!headerValue) return undefined;
  const trimmed = headerValue.trim();
  const num = Number(trimmed);
  if (!Number.isNaN(num) && num >= 0) {
    return Math.ceil(num);
  }
  const dateMs = Date.parse(trimmed);
  if (!Number.isNaN(dateMs)) {
    const diffSec = Math.ceil((dateMs - Date.now()) / 1000);
    return diffSec > 0 ? diffSec : 1;
  }
  return undefined;
}

function redactSecrets(input: string): string {
  return input
    .replace(/Bearer\s+[A-Za-z0-9._-]+/gi, "Bearer [REDACTED]")
    .replace(/sk-or-[A-Za-z0-9._-]+/gi, "[REDACTED]")
    .replace(/key=[^&\s]+/gi, "key=[REDACTED]")
    .trim();
}

function classify429Source(
  errJson: any,
  sanitizedDetail: string
): "openrouter_platform" | "provider" | "unknown" {
  const providerName = errJson?.error?.metadata?.provider_name;
  const rawMeta = redactSecrets(String(errJson?.error?.metadata?.raw || ""));
  const errorType = String(errJson?.error?.metadata?.error_type || errJson?.error?.type || "");

  // Explicit OpenRouter platform quota messages -> MUST NOT fallback
  if (
    /free-models-per-min|free-models-per-day|rate limit exceeded:\s*free-models|insufficient|account|burst/i.test(
      sanitizedDetail
    ) ||
    /platform_rate_limit/i.test(errorType)
  ) {
    return "openrouter_platform";
  }

  // Clear upstream provider evidence -> eligible for single fallback
  if (
    Boolean(providerName) ||
    /provider returned error/i.test(sanitizedDetail) ||
    (/upstream/i.test(sanitizedDetail) && !/openrouter/i.test(sanitizedDetail)) ||
    /resource_exhausted/i.test(rawMeta)
  ) {
    return "provider";
  }

  // Ambiguous 429 -> default to stop (do NOT risk burning quota)
  return "unknown";
}

interface SingleModelAttemptResult<TValidated> {
  ok: boolean;
  statusCode: number;
  errorCode: string;
  errorMessage: string;
  canFallback: boolean;
  fallbackReason?: string;
  rateLimitSource: "openrouter_platform" | "provider" | "none";
  rawDetail?: string;
  errorType: string | null;
  providerCode: string | null;
  providerName: string | null;
  retryAfter: string | null;
  xRateLimitLimit: string | null;
  xRateLimitRemaining: string | null;
  xRateLimitReset: string | null;
  retryAfterSeconds?: number;
  contentText?: string;
  parsedJson?: unknown;
  validatedData?: TValidated;
  validationResult: "passed" | "failed" | "skipped";
  promptTokens: number;
  outputTokens: number;
  totalTokens: number;
}

async function invokeSingleModel<TValidated>(params: {
  spec: AllowedFreeModelSpec;
  apiKey: string;
  prompt: string;
  systemPrompt?: string;
  imageBase64?: string;
  imageMimeType: string;
  temperature: number;
  maxTokens: number;
  timeoutMs: number;
  validator?: (rawJson: unknown) => { valid: boolean; value?: TValidated; reason?: string };
  fetchImpl: typeof fetch;
}): Promise<SingleModelAttemptResult<TValidated>> {
  const {
    spec,
    apiKey,
    prompt,
    systemPrompt,
    imageBase64,
    imageMimeType,
    temperature,
    maxTokens,
    timeoutMs,
    validator,
    fetchImpl,
  } = params;

  const userContent: unknown =
    imageBase64 && imageBase64.trim() !== ""
      ? [
          { type: "text", text: prompt },
          {
            type: "image_url",
            image_url: {
              url: `data:${imageMimeType === "image/jpg" ? "image/jpeg" : imageMimeType};base64,${imageBase64}`,
            },
          },
        ]
      : prompt;

  const messages: Array<{ role: string; content: unknown }> = [];
  if (systemPrompt && systemPrompt.trim() !== "") {
    messages.push({ role: "system", content: systemPrompt });
  }
  messages.push({ role: "user", content: userContent });

  const payloadObj: Record<string, unknown> = {
    model: spec.id,
    messages,
    temperature,
    max_tokens: maxTokens,
  };
  if (spec.supportsResponseFormat) {
    payloadObj.response_format = { type: "json_object" };
  }

  const abortController = new AbortController();
  const timeoutId = setTimeout(() => abortController.abort(), timeoutMs);

  let response: Response;
  try {
    response = await fetchImpl(OPENROUTER_CHAT_COMPLETIONS_URL, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${apiKey.trim()}`,
        "HTTP-Referer": "https://exampilot.local",
        "X-Title": "ExamPilot",
      },
      body: JSON.stringify(payloadObj),
      signal: abortController.signal,
    });
  } catch (fetchErr: any) {
    clearTimeout(timeoutId);
    const isTimeout = fetchErr?.name === "AbortError";
    return {
      ok: false,
      statusCode: isTimeout ? 504 : 502,
      errorCode: isTimeout ? "TIMEOUT" : "UPSTREAM_UNAVAILABLE",
      errorMessage: isTimeout
        ? `Model ${spec.id} vượt quá thời gian chờ (${timeoutMs}ms).`
        : `Không thể kết nối tới OpenRouter cho model ${spec.id}.`,
      canFallback: true,
      fallbackReason: isTimeout ? "PRIMARY_TIMEOUT" : "PRIMARY_NETWORK_ERROR",
      rateLimitSource: "none",
      rawDetail: redactSecrets(String(fetchErr?.message || fetchErr || "")),
      errorType: null,
      providerCode: null,
      providerName: null,
      retryAfter: null,
      xRateLimitLimit: null,
      xRateLimitRemaining: null,
      xRateLimitReset: null,
      validationResult: "skipped",
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  } finally {
    clearTimeout(timeoutId);
  }

  const retryAfterHeader = response.headers.get("retry-after");
  const xRateLimitLimit = response.headers.get("x-ratelimit-limit");
  const xRateLimitRemaining = response.headers.get("x-ratelimit-remaining");
  const xRateLimitReset = response.headers.get("x-ratelimit-reset");
  const retryAfterSeconds = parseRetryAfterSeconds(retryAfterHeader);

  if (response.ok) {
    let data: any;
    try {
      data = await response.json();
    } catch {
      return {
        ok: false,
        statusCode: 502,
        errorCode: "INVALID_RESPONSE",
        errorMessage: "Phản hồi từ OpenRouter không phải JSON hợp lệ.",
        canFallback: true,
        fallbackReason: "INVALID_ENVELOPE_JSON",
        rateLimitSource: "none",
        errorType: null,
        providerCode: null,
        providerName: null,
        retryAfter: retryAfterHeader ?? null,
        xRateLimitLimit: xRateLimitLimit ?? null,
        xRateLimitRemaining: xRateLimitRemaining ?? null,
        xRateLimitReset: xRateLimitReset ?? null,
        validationResult: "failed",
        promptTokens: 0,
        outputTokens: 0,
        totalTokens: 0,
      };
    }

    const usage = data?.usage || {};
    const promptTokens = Number(usage.prompt_tokens || 0);
    const outputTokens = Number(usage.completion_tokens || 0);
    const totalTokens = Number(usage.total_tokens || promptTokens + outputTokens);

    const choice = data?.choices?.[0];
    const finishReason = choice?.finish_reason ? String(choice.finish_reason) : undefined;
    const rawContent = choice?.message?.content;
    const contentText =
      typeof rawContent === "string"
        ? rawContent
        : Array.isArray(rawContent)
        ? rawContent.map((p: any) => (typeof p?.text === "string" ? p.text : "")).join("\n")
        : "";

    if (finishReason === "length") {
      return {
        ok: false,
        statusCode: 200,
        errorCode: "TOKEN_LIMIT_EXCEEDED",
        errorMessage: "Phản hồi AI bị cắt ngắn do vượt giới hạn output tokens.",
        canFallback: true,
        fallbackReason: "TOKEN_LIMIT_EXCEEDED",
        rateLimitSource: "none",
        errorType: null,
        providerCode: null,
        providerName: null,
        retryAfter: retryAfterHeader ?? null,
        xRateLimitLimit: xRateLimitLimit ?? null,
        xRateLimitRemaining: xRateLimitRemaining ?? null,
        xRateLimitReset: xRateLimitReset ?? null,
        contentText,
        validationResult: "failed",
        promptTokens,
        outputTokens,
        totalTokens,
      };
    }

    if (!contentText || contentText.trim() === "") {
      return {
        ok: false,
        statusCode: 200,
        errorCode: "EMPTY_AI_RESPONSE",
        errorMessage: "Model AI không trả về nội dung phân tích.",
        canFallback: true,
        fallbackReason: "EMPTY_AI_RESPONSE",
        rateLimitSource: "none",
        errorType: null,
        providerCode: null,
        providerName: null,
        retryAfter: retryAfterHeader ?? null,
        xRateLimitLimit: xRateLimitLimit ?? null,
        xRateLimitRemaining: xRateLimitRemaining ?? null,
        xRateLimitReset: xRateLimitReset ?? null,
        validationResult: "failed",
        promptTokens,
        outputTokens,
        totalTokens,
      };
    }

    const parsedJson = extractAndParseGemmaJson(contentText);
    if (parsedJson == null) {
      return {
        ok: false,
        statusCode: 200,
        errorCode: "JSON_PARSE_ERROR",
        errorMessage: "Dữ liệu trả về từ AI không đúng định dạng JSON.",
        canFallback: true,
        fallbackReason: "JSON_PARSE_ERROR",
        rateLimitSource: "none",
        errorType: null,
        providerCode: null,
        providerName: null,
        retryAfter: retryAfterHeader ?? null,
        xRateLimitLimit: xRateLimitLimit ?? null,
        xRateLimitRemaining: xRateLimitRemaining ?? null,
        xRateLimitReset: xRateLimitReset ?? null,
        contentText,
        validationResult: "failed",
        promptTokens,
        outputTokens,
        totalTokens,
      };
    }

    if (validator) {
      const check = validator(parsedJson);
      if (!check.valid) {
        return {
          ok: false,
          statusCode: 200,
          errorCode: "INVALID_RESPONSE",
          errorMessage: check.reason || "Dữ liệu AI trả về không đạt kiểm tra schema.",
          canFallback: true,
          fallbackReason: "SCHEMA_VALIDATION_FAILED",
          rateLimitSource: "none",
          errorType: null,
          providerCode: null,
          providerName: null,
          retryAfter: retryAfterHeader ?? null,
          xRateLimitLimit: xRateLimitLimit ?? null,
          xRateLimitRemaining: xRateLimitRemaining ?? null,
          xRateLimitReset: xRateLimitReset ?? null,
          contentText,
          parsedJson,
          validationResult: "failed",
          promptTokens,
          outputTokens,
          totalTokens,
        };
      }
      return {
        ok: true,
        statusCode: 200,
        errorCode: "",
        errorMessage: "",
        canFallback: false,
        rateLimitSource: "none",
        errorType: null,
        providerCode: null,
        providerName: null,
        retryAfter: retryAfterHeader ?? null,
        xRateLimitLimit: xRateLimitLimit ?? null,
        xRateLimitRemaining: xRateLimitRemaining ?? null,
        xRateLimitReset: xRateLimitReset ?? null,
        contentText,
        parsedJson,
        validatedData: check.value,
        validationResult: "passed",
        promptTokens,
        outputTokens,
        totalTokens,
      };
    }

    return {
      ok: true,
      statusCode: 200,
      errorCode: "",
      errorMessage: "",
      canFallback: false,
      rateLimitSource: "none",
      errorType: null,
      providerCode: null,
      providerName: null,
      retryAfter: retryAfterHeader ?? null,
      xRateLimitLimit: xRateLimitLimit ?? null,
      xRateLimitRemaining: xRateLimitRemaining ?? null,
      xRateLimitReset: xRateLimitReset ?? null,
      contentText,
      parsedJson,
      validationResult: "passed",
      promptTokens,
      outputTokens,
      totalTokens,
    };
  }

  let errJson: any = null;
  let lastErrorDetail = "";
  try {
    errJson = await response.json();
    lastErrorDetail = errJson?.error?.message || JSON.stringify(errJson);
  } catch {
    lastErrorDetail = await response.text().catch(() => "");
  }
  const sanitizedDetail = redactSecrets(lastErrorDetail);
  const errorType: string | null =
    errJson?.error?.metadata?.error_type?.toString() ??
    errJson?.error?.type?.toString() ??
    null;
  const providerCode: string | null =
    errJson?.error?.metadata?.provider_code?.toString() ??
    errJson?.error?.code?.toString() ??
    null;
  const providerName: string | null =
    errJson?.error?.metadata?.provider_name?.toString() ?? null;

  if (response.status === 401 || response.status === 403) {
    return {
      ok: false,
      statusCode: response.status,
      errorCode: "AUTH_ERROR",
      errorMessage: "OPENROUTER_API_KEY không hợp lệ hoặc không có quyền truy cập.",
      canFallback: false,
      rateLimitSource: "none",
      rawDetail: sanitizedDetail,
      errorType,
      providerCode,
      providerName,
      retryAfter: retryAfterHeader ?? null,
      xRateLimitLimit: xRateLimitLimit ?? null,
      xRateLimitRemaining: xRateLimitRemaining ?? null,
      xRateLimitReset: xRateLimitReset ?? null,
      validationResult: "skipped",
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  if (response.status === 402) {
    return {
      ok: false,
      statusCode: 402,
      errorCode: "PAYMENT_OR_CREDIT_ERROR",
      errorMessage:
        "Tài khoản OpenRouter chưa đủ điều kiện hoặc bị giới hạn credit. Ứng dụng không tự chuyển sang model trả phí.",
      canFallback: false,
      rateLimitSource: "none",
      rawDetail: sanitizedDetail,
      errorType,
      providerCode,
      providerName,
      retryAfter: retryAfterHeader ?? null,
      xRateLimitLimit: xRateLimitLimit ?? null,
      xRateLimitRemaining: xRateLimitRemaining ?? null,
      xRateLimitReset: xRateLimitReset ?? null,
      validationResult: "skipped",
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  if (response.status === 404) {
    return {
      ok: false,
      statusCode: 404,
      errorCode: "INVALID_MODEL",
      errorMessage: `Model ${spec.id} hoặc endpoint OpenRouter không khả dụng.`,
      canFallback: false,
      rateLimitSource: "none",
      rawDetail: sanitizedDetail,
      errorType,
      providerCode,
      providerName,
      retryAfter: retryAfterHeader ?? null,
      xRateLimitLimit: xRateLimitLimit ?? null,
      xRateLimitRemaining: xRateLimitRemaining ?? null,
      xRateLimitReset: xRateLimitReset ?? null,
      validationResult: "skipped",
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  if (response.status === 429) {
    const source = classify429Source(errJson, sanitizedDetail);
    const isProvider = source === "provider";
    return {
      ok: false,
      statusCode: 429,
      errorCode: isProvider
        ? "PROVIDER_RATE_LIMITED"
        : "OPENROUTER_PLATFORM_RATE_LIMITED",
      errorMessage: isProvider
        ? "Nhà cung cấp mô hình đang quá tải hoặc giới hạn tạm thời (không phải do hết hạn mức Key OpenRouter)."
        : "Hạn mức nền tảng OpenRouter (lượt/phút hoặc lượt/ngày cho model miễn phí) tạm thời bị giới hạn.",
      canFallback: isProvider, // ONLY fallback on clear upstream provider 429!
      fallbackReason: isProvider ? "PROVIDER_429" : undefined,
      rateLimitSource: isProvider ? "provider" : "openrouter_platform",
      rawDetail: sanitizedDetail,
      errorType,
      providerCode,
      providerName,
      retryAfter: retryAfterHeader ?? null,
      xRateLimitLimit: xRateLimitLimit ?? null,
      xRateLimitRemaining: xRateLimitRemaining ?? null,
      xRateLimitReset: xRateLimitReset ?? null,
      retryAfterSeconds,
      validationResult: "skipped",
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  if (response.status >= 500) {
    return {
      ok: false,
      statusCode: response.status,
      errorCode: "UPSTREAM_UNAVAILABLE",
      errorMessage: `Dịch vụ AI tạm thời quá tải (HTTP ${response.status}).`,
      canFallback: true,
      fallbackReason: `HTTP_${response.status}`,
      rateLimitSource: "none",
      rawDetail: sanitizedDetail,
      errorType,
      providerCode,
      providerName,
      retryAfter: retryAfterHeader ?? null,
      xRateLimitLimit: xRateLimitLimit ?? null,
      xRateLimitRemaining: xRateLimitRemaining ?? null,
      xRateLimitReset: xRateLimitReset ?? null,
      validationResult: "skipped",
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  return {
    ok: false,
    statusCode: response.status,
    errorCode: `OPENROUTER_HTTP_${response.status}`,
    errorMessage: `Yêu cầu AI không thành công (HTTP ${response.status}).`,
    canFallback: false,
    rateLimitSource: "none",
    rawDetail: sanitizedDetail,
    errorType,
    providerCode,
    providerName,
    retryAfter: retryAfterHeader ?? null,
    xRateLimitLimit: xRateLimitLimit ?? null,
    xRateLimitRemaining: xRateLimitRemaining ?? null,
    xRateLimitReset: xRateLimitReset ?? null,
    validationResult: "skipped",
    promptTokens: 0,
    outputTokens: 0,
    totalTokens: 0,
  };
}

/**
 * Main OpenRouter Orchestrator entry point:
 * - Strictly enforces allowlist + free-only pricing (prompt=0, completion=0, :free)
 * - Strictly caps AI calls per task to max 2 (1 primary + at most 1 eligible fallback)
 */
export async function orchestrateOpenRouterFreeCall<TValidated = unknown>(
  options: OrchestratorCallOptions<TValidated>
): Promise<OrchestratorCallResult<TValidated>> {
  const {
    apiKey,
    feature,
    prompt,
    systemPrompt,
    imageBase64,
    imageMimeType = "image/jpeg",
    temperature = 0.1,
    maxTokens = 2048,
    attemptTimeoutMs = 20000,
    totalDeadlineMs = 42000,
    startTimeMs = Date.now(),
    requestId = "",
    validator,
    allowlistOverride,
    liveModelsOverride,
    fetchImpl = fetch,
  } = options;

  const allowlist = allowlistOverride ?? FREE_MODEL_ALLOWLIST;
  const startedAtIso = new Date(startTimeMs).toISOString();
  const hasImage = Boolean(imageBase64 && imageBase64.trim() !== "");
  const policy = FEATURE_POLICIES[feature] ?? FEATURE_POLICIES.timetable_analysis;
  const requiresImage = policy.requiresImage || hasImage;

  const makeDiag = (partial: Partial<OpenRouterDiagnostics>): OpenRouterDiagnostics => ({
    requestId,
    feature,
    model: partial.model ?? policy.primaryModelId,
    attemptedModels: partial.attemptedModels ?? [],
    successfulModel: partial.successfulModel ?? null,
    totalRequests: partial.totalRequests ?? 0,
    startedAt: startedAtIso,
    endedAt: new Date().toISOString(),
    durationMs: Date.now() - startTimeMs,
    httpStatus: partial.httpStatus ?? 500,
    rateLimitSource: partial.rateLimitSource ?? "none",
    fallbackReason: partial.fallbackReason ?? null,
    timeoutMs: attemptTimeoutMs,
    validationResult: partial.validationResult ?? "skipped",
    outcome: partial.outcome ?? "ALL_MODELS_FAILED",
    errorMessage: partial.errorMessage ?? null,
    errorType: partial.errorType ?? null,
    providerCode: partial.providerCode ?? null,
    providerName: partial.providerName ?? null,
    retryAfter: partial.retryAfter ?? null,
    xRateLimitLimit: partial.xRateLimitLimit ?? null,
    xRateLimitRemaining: partial.xRateLimitRemaining ?? null,
    xRateLimitReset: partial.xRateLimitReset ?? null,
  });

  if (!apiKey || apiKey.trim() === "") {
    const diag = makeDiag({
      httpStatus: 500,
      outcome: "INVALID_MODEL_CONFIGURATION",
      errorMessage: "OPENROUTER_API_KEY chưa được thiết lập.",
    });
    console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
    return {
      ok: false,
      statusCode: 500,
      outcome: "INVALID_MODEL_CONFIGURATION",
      model: policy.primaryModelId,
      usedFallback: false,
      errorCode: "CONFIG_ERROR",
      errorMessage: "OPENROUTER_API_KEY chưa được thiết lập trên Supabase Secrets.",
      diagnostics: diag,
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  // 0. Verify live pricing & modalities via OpenRouter /api/v1/models (0 inference quota, fail-closed)
  let liveModels: ReadonlyMap<string, LiveOpenRouterModelInfo> | undefined =
    liveModelsOverride;
  if (!liveModels) {
    const liveCheck = await fetchVerifiedLiveModels(fetchImpl, Date.now());
    if (!liveCheck.ok || !liveCheck.models) {
      const diag = makeDiag({
        httpStatus: 503,
        outcome: "PAID_MODEL_BLOCKED",
        errorMessage:
          liveCheck.reason ??
          "Không thể xác minh giá miễn phí hiện tại của model từ OpenRouter.",
      });
      console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
      return {
        ok: false,
        statusCode: 503,
        outcome: "PAID_MODEL_BLOCKED",
        model: policy.primaryModelId,
        usedFallback: false,
        errorCode: "PAID_MODEL_BLOCKED",
        errorMessage:
          "Không thể xác minh trạng thái miễn phí của model từ OpenRouter (/models). Từ chối gọi để bảo vệ chi phí.",
        diagnostics: diag,
        promptTokens: 0,
        outputTokens: 0,
        totalTokens: 0,
      };
    }
    liveModels = liveCheck.models;
  }

  // 1. Validate primary model eligibility (allowlist + live pricing + modality)
  const primaryCheck = validateModelEligibility(
    policy.primaryModelId,
    requiresImage,
    allowlist,
    liveModels
  );
  if (!primaryCheck.eligible || !primaryCheck.spec) {
    const outcome = primaryCheck.outcome ?? "INVALID_MODEL_CONFIGURATION";
    const diag = makeDiag({
      httpStatus: 400,
      outcome,
      errorMessage: primaryCheck.reason ?? "Model chính không hợp lệ.",
    });
    console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
    return {
      ok: false,
      statusCode: 400,
      outcome,
      model: policy.primaryModelId,
      usedFallback: false,
      errorCode: outcome,
      errorMessage: primaryCheck.reason ?? "Model chính không hợp lệ.",
      diagnostics: diag,
      promptTokens: 0,
      outputTokens: 0,
      totalTokens: 0,
    };
  }

  // 2. Request 1: Primary model
  const attemptedModels: string[] = [primaryCheck.spec.id];
  const primaryRes = await invokeSingleModel<TValidated>({
    spec: primaryCheck.spec,
    apiKey,
    prompt,
    systemPrompt,
    imageBase64,
    imageMimeType,
    temperature,
    maxTokens,
    timeoutMs: Math.min(attemptTimeoutMs, Math.max(3000, totalDeadlineMs - (Date.now() - startTimeMs))),
    validator,
    fetchImpl,
  });

  if (primaryRes.ok) {
    const diag = makeDiag({
      model: primaryCheck.spec.id,
      attemptedModels,
      successfulModel: primaryCheck.spec.id,
      totalRequests: 1,
      httpStatus: 200,
      validationResult: primaryRes.validationResult,
      outcome: "PRIMARY_SUCCESS",
    });
    console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
    return {
      ok: true,
      statusCode: 200,
      outcome: "PRIMARY_SUCCESS",
      model: primaryCheck.spec.id,
      usedFallback: false,
      diagnostics: diag,
      contentText: primaryRes.contentText,
      parsedJson: primaryRes.parsedJson,
      validatedData: primaryRes.validatedData,
      promptTokens: primaryRes.promptTokens,
      outputTokens: primaryRes.outputTokens,
      totalTokens: primaryRes.totalTokens,
    };
  }

  // 3. Check if fallback is permitted
  if (!primaryRes.canFallback) {
    const outcome: OrchestratorOutcome =
      primaryRes.rateLimitSource === "openrouter_platform"
        ? "PLATFORM_QUOTA_EXCEEDED"
        : primaryRes.errorCode === "PROVIDER_RATE_LIMITED"
        ? "PROVIDER_RATE_LIMITED"
        : "ALL_MODELS_FAILED";
    const diag = makeDiag({
      model: primaryCheck.spec.id,
      attemptedModels,
      totalRequests: 1,
      httpStatus: primaryRes.statusCode,
      rateLimitSource: primaryRes.rateLimitSource,
      validationResult: primaryRes.validationResult,
      outcome,
      errorMessage: primaryRes.rawDetail || primaryRes.errorMessage,
      errorType: primaryRes.errorType,
      providerCode: primaryRes.providerCode,
      providerName: primaryRes.providerName,
      retryAfter: primaryRes.retryAfter,
      xRateLimitLimit: primaryRes.xRateLimitLimit,
      xRateLimitRemaining: primaryRes.xRateLimitRemaining,
      xRateLimitReset: primaryRes.xRateLimitReset,
    });
    console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
    return {
      ok: false,
      statusCode: primaryRes.statusCode,
      outcome,
      model: primaryCheck.spec.id,
      usedFallback: false,
      errorCode: primaryRes.errorCode,
      errorMessage: primaryRes.errorMessage,
      rateLimitSource: primaryRes.rateLimitSource,
      rawDetail: primaryRes.rawDetail,
      diagnostics: diag,
      retryAfterSeconds: primaryRes.retryAfterSeconds,
      promptTokens: primaryRes.promptTokens,
      outputTokens: primaryRes.outputTokens,
      totalTokens: primaryRes.totalTokens,
    };
  }

  // 4. Select ONE eligible fallback model (skip any ineligible/paid/non-image models)
  let selectedFallback: AllowedFreeModelSpec | null = null;
  let blockedReason: string | null = null;
  let blockedOutcome: OrchestratorOutcome | null = null;

  for (const fbId of policy.fallbackModelIds) {
    const check = validateModelEligibility(fbId, requiresImage, allowlist, liveModels);
    if (check.eligible && check.spec) {
      selectedFallback = check.spec;
      break;
    }
    if (check.outcome === "PAID_MODEL_BLOCKED") {
      blockedOutcome = "PAID_MODEL_BLOCKED";
      blockedReason = check.reason ?? null;
    }
  }

  const remainingMs = totalDeadlineMs - (Date.now() - startTimeMs);
  if (!selectedFallback || remainingMs < 3000) {
    const outcome: OrchestratorOutcome =
      blockedOutcome ??
      (primaryRes.rateLimitSource === "provider"
        ? "PROVIDER_RATE_LIMITED"
        : "ALL_MODELS_FAILED");
    const diag = makeDiag({
      model: primaryCheck.spec.id,
      attemptedModels,
      totalRequests: 1,
      httpStatus: primaryRes.statusCode,
      rateLimitSource: primaryRes.rateLimitSource,
      fallbackReason: blockedReason ?? primaryRes.fallbackReason ?? "NO_ELIGIBLE_FALLBACK",
      validationResult: primaryRes.validationResult,
      outcome,
      errorMessage: primaryRes.rawDetail || primaryRes.errorMessage,
      errorType: primaryRes.errorType,
      providerCode: primaryRes.providerCode,
      providerName: primaryRes.providerName,
      retryAfter: primaryRes.retryAfter,
      xRateLimitLimit: primaryRes.xRateLimitLimit,
      xRateLimitRemaining: primaryRes.xRateLimitRemaining,
      xRateLimitReset: primaryRes.xRateLimitReset,
    });
    console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
    return {
      ok: false,
      statusCode: primaryRes.statusCode,
      outcome,
      model: primaryCheck.spec.id,
      usedFallback: false,
      errorCode: blockedOutcome ?? primaryRes.errorCode,
      errorMessage: primaryRes.errorMessage,
      rateLimitSource: primaryRes.rateLimitSource,
      rawDetail: primaryRes.rawDetail,
      diagnostics: diag,
      retryAfterSeconds: primaryRes.retryAfterSeconds,
      promptTokens: primaryRes.promptTokens,
      outputTokens: primaryRes.outputTokens,
      totalTokens: primaryRes.totalTokens,
    };
  }

  // 5. Request 2 (FINAL allowed AI request): Single fallback model
  attemptedModels.push(selectedFallback.id);
  const fbRes = await invokeSingleModel<TValidated>({
    spec: selectedFallback,
    apiKey,
    prompt,
    systemPrompt,
    imageBase64,
    imageMimeType,
    temperature,
    maxTokens,
    timeoutMs: Math.min(attemptTimeoutMs, remainingMs),
    validator,
    fetchImpl,
  });

  if (fbRes.ok) {
    const diag = makeDiag({
      model: selectedFallback.id,
      attemptedModels,
      successfulModel: selectedFallback.id,
      totalRequests: 2,
      httpStatus: 200,
      fallbackReason: primaryRes.fallbackReason ?? null,
      validationResult: fbRes.validationResult,
      outcome: "FALLBACK_SUCCESS",
    });
    console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
    return {
      ok: true,
      statusCode: 200,
      outcome: "FALLBACK_SUCCESS",
      model: selectedFallback.id,
      usedFallback: true,
      diagnostics: diag,
      contentText: fbRes.contentText,
      parsedJson: fbRes.parsedJson,
      validatedData: fbRes.validatedData,
      promptTokens: primaryRes.promptTokens + fbRes.promptTokens,
      outputTokens: primaryRes.outputTokens + fbRes.outputTokens,
      totalTokens: primaryRes.totalTokens + fbRes.totalTokens,
    };
  }

  const finalOutcome: OrchestratorOutcome =
    fbRes.rateLimitSource === "openrouter_platform"
      ? "PLATFORM_QUOTA_EXCEEDED"
      : "ALL_MODELS_FAILED";
  const diag = makeDiag({
    model: selectedFallback.id,
    attemptedModels,
    totalRequests: 2,
    httpStatus: fbRes.statusCode,
    rateLimitSource: fbRes.rateLimitSource,
    fallbackReason: primaryRes.fallbackReason ?? null,
    validationResult: fbRes.validationResult,
    outcome: finalOutcome,
    errorMessage: fbRes.rawDetail || fbRes.errorMessage,
    errorType: fbRes.errorType,
    providerCode: fbRes.providerCode,
    providerName: fbRes.providerName,
    retryAfter: fbRes.retryAfter,
    xRateLimitLimit: fbRes.xRateLimitLimit,
    xRateLimitRemaining: fbRes.xRateLimitRemaining,
    xRateLimitReset: fbRes.xRateLimitReset,
  });
  console.log(JSON.stringify({ event: "openrouter_orchestrator", ...diag }));
  return {
    ok: false,
    statusCode: fbRes.statusCode,
    outcome: finalOutcome,
    model: selectedFallback.id,
    usedFallback: true,
    errorCode: fbRes.errorCode,
    errorMessage:
      "Các dịch vụ AI miễn phí hiện đang bận. Dữ liệu OCR vẫn được giữ lại để bạn chỉnh sửa thủ công.",
    rateLimitSource: fbRes.rateLimitSource,
    rawDetail: fbRes.rawDetail,
    diagnostics: diag,
    retryAfterSeconds: fbRes.retryAfterSeconds,
    promptTokens: primaryRes.promptTokens + fbRes.promptTokens,
    outputTokens: primaryRes.outputTokens + fbRes.outputTokens,
    totalTokens: primaryRes.totalTokens + fbRes.totalTokens,
  };
}
