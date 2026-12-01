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

  for (const scenario of scenarios) {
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
              timeoutMs: config.timeoutMs,
              maxOutputTokens: config.chatMaxOutputTokens,
              temperature: config.temperature,
            });

      const evalResult = evaluateTurnResponse(turn, providerResult);
      if (!evalResult.passed) scenarioPassed = false;

      turnRecords.push({ scenarioId: scenario.id, providerResult, evalResult });
      perTurn.push({
        user: turn.user,
        ok: providerResult.ok,
        latencyMs: providerResult.latencyMs,
        intent: providerResult.parsed?.intent || null,
        errorCode: providerResult.errorCode,
        passed: evalResult.passed,
      });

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

  return {
    provider: providerName,
    model: modelSpec.id,
    status: "COMPLETED",
    metrics: aggregateModelMetrics({
      turnRecords,
      inputPricePer1M: modelSpec.inputPricePer1M,
      outputPricePer1M: modelSpec.outputPricePer1M,
    }),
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
            latencyMs: res.latencyMs,
            errorCode: res.errorCode,
            itemsExtracted: res.parsed?.items?.length || 0,
          });
        }
        report.geminiSpecialist.push({
          provider: "gemini_specialist",
          model: m.id,
          status: "COMPLETED",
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
