import { BENCHMARK_SYSTEM_PROMPT } from "./shared_chat_contract.mjs";
import {
  classifyHttpStatus,
  extractSafeErrorSnippet,
  redactSecrets,
} from "./http_diagnostics.mjs";

const GEMINI_CHAT_SCHEMA = {
  type: "OBJECT",
  properties: {
    reply: { type: "STRING" },
    intent: {
      type: "STRING",
      enum: [
        "study_qa",
        "create_busy_block",
        "create_study_plan",
        "adjust_study_plan",
        "clarify",
        "out_of_scope",
      ],
    },
    out_of_scope: { type: "BOOLEAN" },
    needs_clarification: { type: "BOOLEAN" },
    clarification_question: { type: "STRING" },
    schedule_plan_request: {
      type: "OBJECT",
      properties: {
        horizon_days: { type: "INTEGER" },
        requested_sessions: { type: "INTEGER" },
        start_offset_days: { type: "INTEGER" },
        preferred_session_minutes: { type: "INTEGER" },
        focus_subject_names: {
          type: "ARRAY",
          items: { type: "STRING" },
        },
      },
    },
  },
  required: ["reply", "intent", "out_of_scope", "needs_clarification"],
};

export async function runGeminiChatTurn({
  apiKey,
  model,
  thinkingLevel,
  context,
  history,
  userMessage,
  historyWindowTurns = 12,
  timeoutMs = 30000,
  maxOutputTokens = 1200,
  temperature = 0.2,
}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const startedAt = Date.now();

  const historyText = history
    .slice(-historyWindowTurns)
    .map(
      (m) =>
        `${m.role === "user" ? "Người dùng" : "ExamPilot AI"}: ${m.content}`
    )
    .join("\n");

  const prompt = [
    BENCHMARK_SYSTEM_PROMPT,
    "",
    "NGỮ CẢNH HỌC TẬP HIỆN TẠI (JSON):",
    JSON.stringify(context),
    historyText ? `\nLỊCH SỬ HỘI THOẠI GẦN ĐÂY:\n${historyText}` : "",
    `\nTIN NHẮN MỚI CỦA NGƯỜI DÙNG:\n${userMessage}`,
  ]
    .filter(Boolean)
    .join("\n");

  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`;

  try {
    const res = await fetch(endpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": apiKey,
      },
      body: JSON.stringify({
        contents: [{ role: "user", parts: [{ text: prompt }] }],
        generationConfig: {
          response_mime_type: "application/json",
          response_schema: GEMINI_CHAT_SCHEMA,
          temperature,
          maxOutputTokens,
          ...(thinkingLevel ? { thinkingConfig: { thinkingLevel } } : {}),
        },
      }),
      signal: controller.signal,
    });

    const latencyMs = Date.now() - startedAt;
    const raw = await res.json().catch(() => null);
    if (!res.ok) {
      return {
        ok: false,
        endpoint,
        status: res.status,
        errorCategory: classifyHttpStatus(res.status),
        errorCode: `HTTP_${res.status}`,
        error: extractSafeErrorSnippet(raw, res.status),
        latencyMs,
        inputTokens: null,
        outputTokens: null,
        parsed: null,
      };
    }

    const usage = raw?.usageMetadata || {};
    const inputTokens =
      typeof usage.promptTokenCount === "number"
        ? usage.promptTokenCount
        : null;
    const outputTokens =
      typeof usage.candidatesTokenCount === "number"
        ? usage.candidatesTokenCount
        : null;

    const candidateText =
      raw?.candidates?.[0]?.content?.parts?.[0]?.text || "";
    let parsed = null;
    try {
      parsed = JSON.parse(candidateText);
    } catch {
      return {
        ok: false,
        endpoint,
        status: res.status,
        errorCategory: "INVALID_RESPONSE",
        errorCode: "INVALID_RESPONSE",
        error: "Malformed JSON output",
        latencyMs,
        inputTokens,
        outputTokens,
        parsed: null,
      };
    }

    return {
      ok: true,
      endpoint,
      status: res.status,
      errorCategory: "NONE",
      errorCode: null,
      error: null,
      latencyMs,
      inputTokens,
      outputTokens,
      parsed,
    };
  } catch (err) {
    const latencyMs = Date.now() - startedAt;
    const isTimeout = err?.name === "AbortError";
    return {
      ok: false,
      endpoint,
      status: isTimeout ? 504 : 0,
      errorCategory: isTimeout ? "TIMEOUT" : "NETWORK_ERROR",
      errorCode: isTimeout ? "TIMEOUT" : "NETWORK_ERROR",
      error: redactSecrets(err?.message || err),
      latencyMs,
      inputTokens: null,
      outputTokens: null,
      parsed: null,
    };
  } finally {
    clearTimeout(timer);
  }
}
