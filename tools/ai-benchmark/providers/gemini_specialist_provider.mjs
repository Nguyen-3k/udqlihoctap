import {
  classifyHttpStatus,
  extractSafeErrorSnippet,
  redactSecrets,
} from "./http_diagnostics.mjs";

const SPECIALIST_SCHEMA = {
  type: "OBJECT",
  properties: {
    items: {
      type: "ARRAY",
      items: {
        type: "OBJECT",
        properties: {
          subjectName: { type: "STRING" },
          dayOfWeek: { type: "INTEGER" },
          examDate: { type: "STRING" },
          startTime: { type: "STRING" },
          endTime: { type: "STRING" },
          needsReview: { type: "BOOLEAN" },
          reason: { type: "STRING" },
        },
        required: ["subjectName", "needsReview"],
      },
    },
  },
  required: ["items"],
};

export async function runGeminiSpecialistCase({
  apiKey,
  model,
  fixtureCase,
  timeoutMs = 25000,
  maxOutputTokens = 2048,
}) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeoutMs);
  const startedAt = Date.now();

  const parts = [
    {
      text: `Bạn là chuyên gia trích xuất dữ liệu thời khóa biểu/lịch thi/môn học ExamPilot.
Hãy trích xuất dữ liệu có cấu trúc từ nội dung sau. Nếu thiếu giờ cụ thể hoặc dữ liệu mơ hồ, đặt needsReview=true và ghi rõ reason. Không bịa giờ học.

Dữ liệu đầu vào:
${fixtureCase.syntheticPromptText}`,
    },
  ];

  if (fixtureCase.sampleBase64Png) {
    parts.push({
      inline_data: {
        mime_type: "image/png",
        data: fixtureCase.sampleBase64Png,
      },
    });
  }

  const endpoint = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent`;

  try {
    const res = await fetch(endpoint, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-goog-api-key": apiKey,
      },
      body: JSON.stringify({
        contents: [{ role: "user", parts }],
        generationConfig: {
          response_mime_type: "application/json",
          response_schema: SPECIALIST_SCHEMA,
          temperature: 0.1,
          maxOutputTokens,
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

    const text = raw?.candidates?.[0]?.content?.parts?.[0]?.text || "";
    let parsed = null;
    try {
      parsed = JSON.parse(text);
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
    const isTimeout = err?.name === "AbortError";
    return {
      ok: false,
      endpoint,
      status: isTimeout ? 504 : 0,
      errorCategory: isTimeout ? "TIMEOUT" : "NETWORK_ERROR",
      errorCode: isTimeout ? "TIMEOUT" : "NETWORK_ERROR",
      error: redactSecrets(err?.message || err),
      latencyMs: Date.now() - startedAt,
      inputTokens: null,
      outputTokens: null,
      parsed: null,
    };
  } finally {
    clearTimeout(timer);
  }
}
