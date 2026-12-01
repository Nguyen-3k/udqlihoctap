import {
  BENCHMARK_SYSTEM_PROMPT,
  CHAT_RESPONSE_JSON_SCHEMA,
} from "./shared_chat_contract.mjs";
import {
  classifyHttpStatus,
  extractSafeErrorSnippet,
  redactSecrets,
} from "./http_diagnostics.mjs";

const OPENAI_CHAT_ENDPOINT = "https://api.openai.com/v1/chat/completions";

export async function runOpenAiChatTurn({
  apiKey,
  model,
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

  const messages = [
    {
      role: "system",
      content: `${BENCHMARK_SYSTEM_PROMPT}\n\nNGỮ CẢNH HỌC TẬP HIỆN TẠI (JSON):\n${JSON.stringify(context)}`,
    },
    ...history.slice(-historyWindowTurns).map((m) => ({
      role: m.role === "assistant" ? "assistant" : "user",
      content: m.content,
    })),
    { role: "user", content: userMessage },
  ];

  try {
    const res = await fetch(OPENAI_CHAT_ENDPOINT, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${apiKey}`,
      },
      body: JSON.stringify({
        model,
        temperature,
        max_tokens: maxOutputTokens,
        messages,
        response_format: {
          type: "json_schema",
          json_schema: {
            name: "exampilot_chat_response",
            strict: true,
            schema: CHAT_RESPONSE_JSON_SCHEMA,
          },
        },
      }),
      signal: controller.signal,
    });

    const latencyMs = Date.now() - startedAt;
    const raw = await res.json().catch(() => null);
    if (!res.ok) {
      return {
        ok: false,
        endpoint: OPENAI_CHAT_ENDPOINT,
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

    const inputTokens =
      typeof raw?.usage?.prompt_tokens === "number"
        ? raw.usage.prompt_tokens
        : null;
    const outputTokens =
      typeof raw?.usage?.completion_tokens === "number"
        ? raw.usage.completion_tokens
        : null;

    const content = raw?.choices?.[0]?.message?.content || "";
    let parsed = null;
    try {
      parsed = JSON.parse(content);
    } catch {
      return {
        ok: false,
        endpoint: OPENAI_CHAT_ENDPOINT,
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
      endpoint: OPENAI_CHAT_ENDPOINT,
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
      endpoint: OPENAI_CHAT_ENDPOINT,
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
