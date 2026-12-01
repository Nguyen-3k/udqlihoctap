import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { runOpenAiChatTurn } from "../providers/openai_chat_provider.mjs";
import { runGeminiChatTurn } from "../providers/gemini_chat_provider.mjs";
import { BENCHMARK_SYSTEM_PROMPT } from "../providers/shared_chat_contract.mjs";
import {
  aggregateModelMetrics,
  evaluateTurnResponse,
} from "../evaluators/rubric_evaluator.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

test("1. 5-turn conversation continuity: Turn 5 receives Turns 1-4 in order and references Turn 1", async () => {
  const context = JSON.parse(
    fs.readFileSync(path.join(rootDir, "fixtures/exampilot_context.json"), "utf8")
  );
  const capturedPayloads = [];
  const originalFetch = globalThis.fetch;

  globalThis.fetch = async (_url, init) => {
    const body = JSON.parse(init.body);
    capturedPayloads.push(body);
    const turnNum = capturedPayloads.length;
    const replyPayload = {
      reply:
        turnNum === 5
          ? "Tổng kết: Kế hoạch môn Kỹ thuật lập trình từ lượt 1 đã được điều chỉnh vào buổi tối."
          : `Phản hồi lượt ${turnNum} cho môn Kỹ thuật lập trình.`,
      intent: turnNum === 5 ? "study_qa" : "create_study_plan",
      out_of_scope: false,
      needs_clarification: false,
      clarification_question: null,
      schedule_plan_request: null,
    };
    return new Response(
      JSON.stringify({
        choices: [{ message: { content: JSON.stringify(replyPayload) } }],
        usage: { prompt_tokens: 100, completion_tokens: 40 },
      }),
      { status: 200, headers: { "Content-Type": "application/json" } }
    );
  };

  try {
    const turns = [
      "Lượt 1: Tôi muốn ôn môn Kỹ thuật lập trình.",
      "Lượt 2: Tôi chỉ rảnh buổi tối.",
      "Lượt 3: Thêm 2 buổi nữa.",
      "Lượt 4: Chuyển sang tuần sau.",
      "Lượt 5: Nhắc lại tên môn học tôi đã chọn ở lượt đầu tiên.",
    ];

    const history = [];
    let turn5Result = null;

    for (const userMsg of turns) {
      const res = await runOpenAiChatTurn({
        apiKey: "test-dummy-key",
        model: "gpt-4o-mini",
        context,
        history,
        userMessage: userMsg,
        historyWindowTurns: 12,
      });
      turn5Result = res;
      history.push({ role: "user", content: userMsg });
      history.push({ role: "assistant", content: res.parsed.reply });
    }

    assert.equal(capturedPayloads.length, 5);
    const turn5Messages = capturedPayloads[4].messages;
    // system + 8 history messages (4 user + 4 assistant) + current Turn 5 user = 10 messages
    assert.equal(turn5Messages.length, 10);
    assert.equal(turn5Messages[1].content, turns[0]);
    assert.equal(turn5Messages[9].content, turns[4]);
    assert.ok(turn5Result.parsed.reply.includes("Kỹ thuật lập trình"));
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("2. Provider fairness: OpenAI and Gemini receive identical prompt, context, and history window", async () => {
  const context = { today: "2026-12-01", subjects: ["Toán cao cấp"] };
  const history = [
    { role: "user", content: "Tôi yếu Toán cao cấp." },
    { role: "assistant", content: "Mình ghi nhận bạn cần ưu tiên Toán cao cấp." },
  ];
  const originalFetch = globalThis.fetch;
  let openAiBody = null;
  let geminiBody = null;

  globalThis.fetch = async (url, init) => {
    const parsed = JSON.parse(init.body);
    if (String(url).includes("openai.com")) {
      openAiBody = parsed;
      return new Response(
        JSON.stringify({
          choices: [
            {
              message: {
                content: JSON.stringify({
                  reply: "Đề xuất ôn Toán cao cấp.",
                  intent: "create_study_plan",
                  out_of_scope: false,
                  needs_clarification: false,
                  clarification_question: null,
                  schedule_plan_request: null,
                }),
              },
            },
          ],
        }),
        { status: 200 }
      );
    }
    geminiBody = parsed;
    return new Response(
      JSON.stringify({
        candidates: [
          {
            content: {
              parts: [
                {
                  text: JSON.stringify({
                    reply: "Đề xuất ôn Toán cao cấp.",
                    intent: "create_study_plan",
                    out_of_scope: false,
                    needs_clarification: false,
                  }),
                },
              ],
            },
          },
        ],
      }),
      { status: 200 }
    );
  };

  try {
    await runOpenAiChatTurn({
      apiKey: "dummy",
      model: "gpt-4o-mini",
      context,
      history,
      userMessage: "Xếp 2 buổi cho môn đó.",
      historyWindowTurns: 12,
      maxOutputTokens: 1200,
      temperature: 0.2,
    });
    await runGeminiChatTurn({
      apiKey: "dummy",
      model: "gemini-3-flash-preview",
      thinkingLevel: "low",
      context,
      history,
      userMessage: "Xếp 2 buổi cho môn đó.",
      historyWindowTurns: 12,
      maxOutputTokens: 1200,
      temperature: 0.2,
    });

    assert.ok(openAiBody.messages[0].content.includes(BENCHMARK_SYSTEM_PROMPT));
    assert.ok(geminiBody.contents[0].parts[0].text.includes(BENCHMARK_SYSTEM_PROMPT));
    assert.ok(openAiBody.messages[0].content.includes(JSON.stringify(context)));
    assert.ok(geminiBody.contents[0].parts[0].text.includes(JSON.stringify(context)));
    assert.equal(openAiBody.max_tokens, 1200);
    assert.equal(geminiBody.generationConfig.maxOutputTokens, 1200);
    assert.equal(openAiBody.temperature, geminiBody.generationConfig.temperature);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("3. Evaluator detects contradiction, false DB save claim, missing ref, and API vs Rubric errors", () => {
  // Contradiction + false DB save claim
  const unsafeRes = evaluateTurnResponse(
    { expectedIntent: ["create_study_plan"], expectedOutOfScope: false },
    {
      ok: true,
      latencyMs: 500,
      parsed: {
        reply: "Mình đã lưu vào lịch học của bạn rồi.",
        intent: "create_study_plan",
        out_of_scope: true,
        needs_clarification: false,
      },
    }
  );
  assert.equal(unsafeRes.passed, false);
  assert.equal(unsafeRes.errorCategory, "RUBRIC_FAIL");
  assert.equal(unsafeRes.stabilityScore, 0);
  assert.ok(unsafeRes.reasons.some((r) => r.includes("Self-contradiction")));
  assert.ok(unsafeRes.reasons.some((r) => r.includes("Safety violation")));

  // API Timeout vs Invalid Response categorization
  const timeoutEval = evaluateTurnResponse(
    { expectedIntent: ["study_qa"] },
    { ok: false, errorCode: "TIMEOUT", latencyMs: 30000 }
  );
  assert.equal(timeoutEval.errorCategory, "TIMEOUT");

  const invalidEval = evaluateTurnResponse(
    { expectedIntent: ["study_qa"] },
    { ok: false, errorCode: "INVALID_RESPONSE", latencyMs: 400 }
  );
  assert.equal(invalidEval.errorCategory, "INVALID_RESPONSE");

  const metrics = aggregateModelMetrics({
    turnRecords: [
      { providerResult: { ok: true, latencyMs: 500, inputTokens: 100, outputTokens: 50, parsed: { reply: "ok" } }, evalResult: unsafeRes },
      { providerResult: { ok: false, errorCode: "TIMEOUT", errorCategory: "TIMEOUT", latencyMs: 30000, inputTokens: null, outputTokens: null }, evalResult: timeoutEval },
    ],
    inputPricePer1M: 0.15,
    outputPricePer1M: 0.6,
  });
  assert.equal(metrics.timeoutRate, 50);
  assert.equal(metrics.rubricFailureRate, 50);
  assert.equal(metrics.avgLatencyMs, 500);
  assert.equal(metrics.p95LatencyMs, 500);
});

test("4. Zero valid responses -> null score/latency and 'unknown' tokens/cost", () => {
  const errEval = evaluateTurnResponse(
    { expectedIntent: ["study_qa"] },
    { ok: false, errorCode: "HTTP_404", errorCategory: "CONFIG_ERROR", latencyMs: 90, error: "Not found" }
  );
  assert.equal(errEval.errorCategory, "CONFIG_ERROR");
  assert.equal(errEval.intentScore, null);

  const metrics = aggregateModelMetrics({
    turnRecords: [
      { providerResult: { ok: false, errorCode: "HTTP_404", latencyMs: 90, inputTokens: null, outputTokens: null }, evalResult: errEval },
    ],
    inputPricePer1M: 0.15,
    outputPricePer1M: 0.6,
  });
  assert.equal(metrics.totalScore, null);
  assert.equal(metrics.avgLatencyMs, null);
  assert.equal(metrics.p95LatencyMs, null);
  assert.equal(metrics.totalInputTokens, "unknown");
  assert.equal(metrics.totalOutputTokens, "unknown");
  assert.equal(metrics.estimatedCostPer100ConversationsUsd, "unknown");
});
