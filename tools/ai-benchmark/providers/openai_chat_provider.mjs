import {
  BENCHMARK_SYSTEM_PROMPT,
  CHAT_RESPONSE_JSON_SCHEMA,
} from "./shared_chat_contract.mjs";

export async function runOpenAiChatTurn({
  apiKey,
  model,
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

  const messages = [
    {
      role: "system",
      content: `${BENCHMARK_SYSTEM_PROMPT}\n\nNGỮ CẢNH HỌC TẬP HIỆN TẠI (JSON):\n${JSON.stringify(context)}`,
    },
    ...history.map((m) => ({
      role: m.role === "assistant" ? "assistant" : "user",
      content: m.content,
    })),
    { role: "user", content: userMessage },
  ];

  try {
    const res = await fetch("https://api.openai.com/v1/chat/completions", {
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

    const content = raw?.choices?.[0]?.message?.content || "";
    let parsed = null;
    try {
      parsed = JSON.parse(content);
    } catch {
      return {
        ok: false,
        status: res.status,
        errorCode: "INVALID_RESPONSE",
        error: "Malformed JSON output",
        latencyMs,
        inputTokens: raw?.usage?.prompt_tokens || 0,
        outputTokens: raw?.usage?.completion_tokens || 0,
        parsed: null,
      };
    }

    return {
      ok: true,
      status: res.status,
      errorCode: null,
      error: null,
      latencyMs,
      inputTokens: raw?.usage?.prompt_tokens || 0,
      outputTokens: raw?.usage?.completion_tokens || 0,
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
