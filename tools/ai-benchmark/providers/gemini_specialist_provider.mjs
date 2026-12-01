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

  const url = `https://generativelanguage.googleapis.com/v1beta/models/${model}:generateContent?key=${apiKey}`;

  try {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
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
    const raw = await res.json().catch(() => ({}));
    if (!res.ok) {
      return {
        ok: false,
        status: res.status,
        errorCode: `HTTP_${res.status}`,
        latencyMs,
        parsed: null,
      };
    }

    const text = raw?.candidates?.[0]?.content?.parts?.[0]?.text || "";
    const parsed = JSON.parse(text);
    return {
      ok: true,
      status: res.status,
      errorCode: null,
      latencyMs,
      parsed,
    };
  } catch (err) {
    return {
      ok: false,
      status: err?.name === "AbortError" ? 504 : 0,
      errorCode: err?.name === "AbortError" ? "TIMEOUT" : "ERROR",
      latencyMs: Date.now() - startedAt,
      parsed: null,
    };
  } finally {
    clearTimeout(timer);
  }
}
