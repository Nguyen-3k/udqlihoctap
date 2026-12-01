import { BENCHMARK_SYSTEM_PROMPT } from "./shared_chat_contract.mjs";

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
  timeoutMs = 30000,
  maxOutputTokens = 1200,
  temperature = 0.2,
}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const startedAt = Date.now();

  const historyText = history
    .slice(-10)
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

  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;

  try {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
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
    const raw = await res.json().catch(() => ({}));
    if (!res.ok) {
      return {
        ok: false,
        status: res.status,
        errorCode: `HTTP_${res.status}`,
        error: raw?.error?.message || `HTTP ${res.status}`,
        latencyMs,
        inputTokens: 0,
        outputTokens: 0,
        parsed: null,
      };
    }

    const candidateText =
      raw?.candidates?.[0]?.content?.parts?.[0]?.text || "";
    const usage = raw?.usageMetadata || {};
    let parsed = null;
    try {
      parsed = JSON.parse(candidateText);
    } catch {
      return {
        ok: false,
        status: res.status,
        errorCode: "INVALID_RESPONSE",
        error: "Malformed JSON output",
        latencyMs,
        inputTokens: usage.promptTokenCount || 0,
        outputTokens: usage.candidatesTokenCount || 0,
        parsed: null,
      };
    }

    return {
      ok: true,
      status: res.status,
      errorCode: null,
      error: null,
      latencyMs,
      inputTokens: usage.promptTokenCount || 0,
      outputTokens: usage.candidatesTokenCount || 0,
      parsed,
    };
  } catch (err) {
    const latencyMs = Date.now() - startedAt;
    const isTimeout = err?.name === "AbortError";
    return {
      ok: false,
      status: isTimeout ? 504 : 0,
      errorCode: isTimeout ? "TIMEOUT" : "NETWORK_ERROR",
      error: String(err?.message || err),
      latencyMs,
      inputTokens: 0,
      outputTokens: 0,
      parsed: null,
    };
  } finally {
    clearTimeout(timer);
  }
}
