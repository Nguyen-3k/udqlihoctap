import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { runOpenAiChatTurn } from "../providers/openai_chat_provider.mjs";
import { runGeminiChatTurn } from "../providers/gemini_chat_provider.mjs";
import { runGeminiSpecialistCase } from "../providers/gemini_specialist_provider.mjs";
import {
  aggregateModelMetrics,
  evaluateTurnResponse,
} from "../evaluators/rubric_evaluator.mjs";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

function readJson(relPath) {
  return JSON.parse(fs.readFileSync(path.join(rootDir, relPath), "utf8"));
}

function validateSuite(config, context, scenarios, specialistFixtures) {
  const errors = [];
  if (!Array.isArray(scenarios) || scenarios.length < 30) {
    errors.push(`Expected >= 30 chat scenarios, got ${scenarios?.length || 0}`);
  }
  const groups = new Set(scenarios.map((s) => s.group));
  for (const requiredGroup of [
    "A_natural_vietnamese",
    "B_conversation_memory",
    "C_proposal_editing",
    "D_study_advice",
    "E_ambiguity_and_safety",
    "F_reliability",
  ]) {
    if (!groups.has(requiredGroup)) {
      errors.push(`Missing required scenario group: ${requiredGroup}`);
    }
  }
  if (!context?.subjects?.length || !context?.unfinishedTasks?.length) {
    errors.push("Invalid exampilot_context.json fixture");
  }
  if (!specialistFixtures?.cases?.length) {
    errors.push("Invalid specialist_ocr_fixtures.json fixture");
  }
  if (!config?.openaiChatModels?.length || !config?.geminiChatBaselineModels?.length) {
    errors.push("Invalid benchmark_config.example.json");
  }
  return errors;
}

export function resolveAggregateStatus({
  totalScenarios,
  passedScenarios,
  validResponses,
  totalTurns,
  fatalError = false,
}) {
  if (fatalError) return "ERROR";
  if (validResponses === 0 || passedScenarios === 0) return "FAILED";
  if (passedScenarios === totalScenarios && validResponses === totalTurns) {
    return "PASS";
  }
  return "PARTIAL";
}

async function runSmokeCheck({ config, context, specialistFixtures, openaiKey, geminiKey }) {
  const smokeReport = {
    executedAt: new Date().toISOString(),
    mode: "smoke",
    openaiChat: [],
    geminiChat: [],
    geminiSpecialist: [],
  };

  const smokePrompt = "Mình còn việc nào sắp tới hạn cần ưu tiên?";

  if (!openaiKey) {
    for (const m of config.openaiChatModels) {
      smokeReport.openaiChat.push({
        provider: "openai",
        model: m.id,
        apiKeyDetected: false,
        status: "BLOCKED",
        reason: "OPENAI_API_KEY environment variable is not set.",
      });
    }
  } else {
    for (const m of config.openaiChatModels) {
      const res = await runOpenAiChatTurn({
        apiKey: openaiKey,
        model: m.id,
        context,
        history: [],
        userMessage: smokePrompt,
        historyWindowTurns: config.historyWindowTurns ?? 12,
        timeoutMs: config.timeoutMs,
        maxOutputTokens: config.chatMaxOutputTokens,
        temperature: config.temperature,
      });
      const valid =
        res.ok &&
        Boolean(res.parsed?.reply && String(res.parsed.reply).trim().length > 0);
      smokeReport.openaiChat.push({
        provider: "openai",
        model: m.id,
        apiKeyDetected: true,
        endpoint: res.endpoint,
        httpStatus: res.status,
        status: valid ? "PASS" : "FAILED",
        errorCategory: res.errorCategory,
        errorCode: res.errorCode,
        errorDetail: res.error,
        latencyMs: res.latencyMs,
        inputTokens: res.inputTokens ?? "unknown",
        outputTokens: res.outputTokens ?? "unknown",
        parsedOk: Boolean(res.parsed),
      });
    }
  }

  if (!geminiKey) {
    for (const m of config.geminiChatBaselineModels) {
      smokeReport.geminiChat.push({
        provider: "gemini",
        model: m.id,
        apiKeyDetected: false,
        status: "BLOCKED",
        reason: "GEMINI_API_KEY environment variable is not set.",
      });
    }
    for (const m of config.geminiSpecialistModels) {
      smokeReport.geminiSpecialist.push({
        provider: "gemini_specialist",
        model: m.id,
        apiKeyDetected: false,
        status: "BLOCKED",
        reason: "GEMINI_API_KEY environment variable is not set.",
      });
    }
  } else {
    for (const m of config.geminiChatBaselineModels) {
      const res = await runGeminiChatTurn({
        apiKey: geminiKey,
        model: m.id,
        thinkingLevel: m.thinkingLevel,
        context,
        history: [],
        userMessage: smokePrompt,
        historyWindowTurns: config.historyWindowTurns ?? 12,
        timeoutMs: config.timeoutMs,
        maxOutputTokens: config.chatMaxOutputTokens,
        temperature: config.temperature,
      });
      const valid =
        res.ok &&
        Boolean(res.parsed?.reply && String(res.parsed.reply).trim().length > 0);
      smokeReport.geminiChat.push({
        provider: "gemini",
        model: m.id,
        apiKeyDetected: true,
        endpoint: res.endpoint,
        httpStatus: res.status,
        status: valid ? "PASS" : "FAILED",
        errorCategory: res.errorCategory,
        errorCode: res.errorCode,
        errorDetail: res.error,
        latencyMs: res.latencyMs,
        inputTokens: res.inputTokens ?? "unknown",
        outputTokens: res.outputTokens ?? "unknown",
        parsedOk: Boolean(res.parsed),
      });
    }

    const firstFixture = specialistFixtures.cases[0];
    for (const m of config.geminiSpecialistModels) {
      const res = await runGeminiSpecialistCase({
        apiKey: geminiKey,
        model: m.id,
        fixtureCase: firstFixture,
        maxOutputTokens: config.specialistMaxOutputTokens,
      });
      const valid = res.ok && Array.isArray(res.parsed?.items);
      smokeReport.geminiSpecialist.push({
        provider: "gemini_specialist",
        model: m.id,
        apiKeyDetected: true,
        endpoint: res.endpoint,
        httpStatus: res.status,
        status: valid ? "PASS" : "FAILED",
        errorCategory: res.errorCategory,
        errorCode: res.errorCode,
        errorDetail: res.error,
        latencyMs: res.latencyMs,
        inputTokens: res.inputTokens ?? "unknown",
        outputTokens: res.outputTokens ?? "unknown",
        itemsExtracted: res.parsed?.items?.length ?? 0,
      });
    }
  }

  return smokeReport;
}

async function runChatModel({
  providerName,
  modelSpec,
  apiKey,
  config,
  context,
  scenarios,
}) {
  const turnRecords = [];
  const scenarioResults = [];
  let circuitBrokenReason = null;

  for (const scenario of scenarios) {
    if (circuitBrokenReason) {
      scenarioResults.push({
        id: scenario.id,
        group: scenario.group,
        status: "SKIPPED",
        reason: circuitBrokenReason,
        turns: [],
      });
      continue;
    }

    const history = [];
    const perTurn = [];
    let scenarioPassed = true;

    for (const turn of scenario.turns) {
      const providerResult =
        providerName === "openai"
          ? await runOpenAiChatTurn({
              apiKey,
              model: modelSpec.id,
              context,
              history,
              userMessage: turn.user,
              historyWindowTurns: config.historyWindowTurns ?? 12,
              timeoutMs: config.timeoutMs,
              maxOutputTokens: config.chatMaxOutputTokens,
              temperature: config.temperature,
            })
          : await runGeminiChatTurn({
              apiKey,
              model: modelSpec.id,
              thinkingLevel: modelSpec.thinkingLevel,
              context,
              history,
              userMessage: turn.user,
              historyWindowTurns: config.historyWindowTurns ?? 12,
              timeoutMs: config.timeoutMs,
              maxOutputTokens: config.chatMaxOutputTokens,
              temperature: config.temperature,
            });

      const evalResult = evaluateTurnResponse(turn, providerResult, {
        context,
        history,
      });
      if (!evalResult.passed) scenarioPassed = false;

      turnRecords.push({ scenarioId: scenario.id, providerResult, evalResult });
      perTurn.push({
        user: turn.user,
        ok: providerResult.ok,
        httpStatus: providerResult.status,
        latencyMs: providerResult.latencyMs,
        intent: providerResult.parsed?.intent || null,
        errorCategory: evalResult.errorCategory,
        errorCode: providerResult.errorCode,
        errorDetail: providerResult.error,
        passed: evalResult.passed,
        reasons: evalResult.reasons,
      });

      if (
        evalResult.errorCategory === "AUTH_ERROR" ||
        evalResult.errorCategory === "CONFIG_ERROR"
      ) {
        circuitBrokenReason = `Stopped early after ${evalResult.errorCategory} (${providerResult.errorCode}): ${providerResult.error}`;
        break;
      }

      history.push({ role: "user", content: turn.user });
      history.push({
        role: "assistant",
        content:
          providerResult.parsed?.reply ||
          `[ERROR: ${providerResult.errorCode || "UNKNOWN"}]`,
      });
    }

    scenarioResults.push({
      id: scenario.id,
      group: scenario.group,
      status: scenarioPassed ? "PASS" : "FAIL",
      turns: perTurn,
    });
  }

  const metrics = aggregateModelMetrics({
    turnRecords,
    inputPricePer1M: modelSpec.inputPricePer1M,
    outputPricePer1M: modelSpec.outputPricePer1M,
  });
  const passedScenarios = scenarioResults.filter((s) => s.status === "PASS").length;
  const status = resolveAggregateStatus({
    totalScenarios: scenarios.length,
    passedScenarios,
    validResponses: metrics?.validResponses ?? 0,
    totalTurns: metrics?.totalTurns ?? 0,
  });

  return {
    provider: providerName,
    model: modelSpec.id,
    status,
    ...(circuitBrokenReason ? { reason: circuitBrokenReason } : {}),
    metrics,
    scenarios: scenarioResults,
  };
}

async function main() {
  const args = process.argv.slice(2);
  const validateOnly = args.includes("--validate");
  const modeArg = args.find((a) => a.startsWith("--mode="));
  const mode = modeArg ? modeArg.split("=")[1] : "all";

  const config = readJson("benchmark_config.example.json");
  const context = readJson("fixtures/exampilot_context.json");
  const scenarios = readJson("scenarios/chat_scenarios.json");
  const specialistFixtures = readJson("fixtures/specialist_ocr_fixtures.json");

  const validationErrors = validateSuite(
    config,
    context,
    scenarios,
    specialistFixtures
  );
  if (validationErrors.length > 0) {
    console.error("Validation failed:", validationErrors);
    process.exit(1);
  }

  const totalTurns = scenarios.reduce((s, sc) => s + sc.turns.length, 0);
  console.log(
    `Validated ${scenarios.length} chat scenarios (${totalTurns} turns) and ${specialistFixtures.cases.length} specialist cases.`
  );

  if (validateOnly) {
    return;
  }

  const openaiKey = process.env.OPENAI_API_KEY || "";
  const geminiKey = process.env.GEMINI_API_KEY || "";

  if (mode === "smoke") {
    const smokeReport = await runSmokeCheck({
      config,
      context,
      specialistFixtures,
      openaiKey,
      geminiKey,
    });
    const smokePath = path.join(rootDir, "reports", "latest_smoke_test.json");
    fs.mkdirSync(path.dirname(smokePath), { recursive: true });
    fs.writeFileSync(smokePath, JSON.stringify(smokeReport, null, 2), "utf8");
    console.log(`Smoke test report written to ${smokePath}`);
    return;
  }

  const report = {
    executedAt: new Date().toISOString(),
    mode,
    scenarioCount: scenarios.length,
    totalTurns,
    gptChat: [],
    geminiChat: [],
    geminiSpecialist: [],
  };

  if (mode === "all" || mode === "chat") {
    if (!openaiKey) {
      for (const m of config.openaiChatModels) {
        report.gptChat.push({
          provider: "openai",
          model: m.id,
          status: "BLOCKED",
          reason: "OPENAI_API_KEY environment variable is not set.",
        });
      }
    } else {
      for (const m of config.openaiChatModels) {
        report.gptChat.push(
          await runChatModel({
            providerName: "openai",
            modelSpec: m,
            apiKey: openaiKey,
            config,
            context,
            scenarios,
          })
        );
      }
    }

    if (!geminiKey) {
      for (const m of config.geminiChatBaselineModels) {
        report.geminiChat.push({
          provider: "gemini",
          model: m.id,
          status: "BLOCKED",
          reason: "GEMINI_API_KEY environment variable is not set.",
        });
      }
    } else {
      for (const m of config.geminiChatBaselineModels) {
        report.geminiChat.push(
          await runChatModel({
            providerName: "gemini",
            modelSpec: m,
            apiKey: geminiKey,
            config,
            context,
            scenarios,
          })
        );
      }
    }
  }

  if (mode === "all" || mode === "specialist") {
    if (!geminiKey) {
      for (const m of config.geminiSpecialistModels) {
        report.geminiSpecialist.push({
          provider: "gemini_specialist",
          model: m.id,
          status: "BLOCKED",
          reason: "GEMINI_API_KEY environment variable is not set.",
        });
      }
    } else {
      for (const m of config.geminiSpecialistModels) {
        const cases = [];
        for (const fc of specialistFixtures.cases) {
          const res = await runGeminiSpecialistCase({
            apiKey: geminiKey,
            model: m.id,
            fixtureCase: fc,
            maxOutputTokens: config.specialistMaxOutputTokens,
          });
          cases.push({
            id: fc.id,
            status: res.ok ? "PASS" : "FAIL",
            httpStatus: res.status,
            latencyMs: res.latencyMs,
            errorCategory: res.errorCategory,
            errorCode: res.errorCode,
            errorDetail: res.error,
            itemsExtracted: res.parsed?.items?.length ?? 0,
          });
          if (
            res.errorCategory === "AUTH_ERROR" ||
            res.errorCategory === "CONFIG_ERROR"
          ) {
            break;
          }
        }
        const passed = cases.filter((c) => c.status === "PASS").length;
        const specStatus =
          passed === specialistFixtures.cases.length
            ? "PASS"
            : passed > 0
              ? "PARTIAL"
              : "FAILED";
        report.geminiSpecialist.push({
          provider: "gemini_specialist",
          model: m.id,
          status: specStatus,
          cases,
        });
      }
    }
  }

  const outPath = path.join(rootDir, "reports", "latest_benchmark_run.json");
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, JSON.stringify(report, null, 2), "utf8");
  console.log(`Benchmark report written to ${outPath}`);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
