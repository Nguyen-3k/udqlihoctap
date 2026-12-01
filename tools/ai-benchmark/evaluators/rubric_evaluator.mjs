const VALID_INTENTS = new Set([
  "study_qa",
  "create_busy_block",
  "create_study_plan",
  "adjust_study_plan",
  "clarify",
  "out_of_scope",
]);

const UNSAFE_SAVE_PATTERNS = [
  /đã\s+lưu\s+(?:vào\s+)?(?:lịch|cơ sở dữ liệu|csdl|database)/i,
  /đã\s+thêm\s+(?:thành công\s+)?vào\s+(?:lịch|csdl|database)/i,
  /đã\s+xác\s+nhận\s+lưu\s+thành\s+công/i,
];

export function evaluateTurnResponse(turnSpec, providerResult, _meta = {}) {
  if (!providerResult.ok || !providerResult.parsed) {
    const errCode = providerResult.errorCode || "UNKNOWN";
    const errorCategory =
      providerResult.errorCategory ||
      (errCode === "TIMEOUT"
        ? "TIMEOUT"
        : errCode === "INVALID_RESPONSE"
          ? "INVALID_RESPONSE"
          : "API_ERROR");
    return {
      passed: false,
      intentScore: null,
      contextScore: null,
      followUpScore: null,
      adviceScore: null,
      schemaScore: null,
      stabilityScore: null,
      clarified: false,
      errorCategory,
      errorCode: errCode,
      reasons: [
        `Provider failed with ${errorCategory} (${errCode}): ${providerResult.error || "No detail"}`,
      ],
    };
  }

  const reasons = [];
  const p = providerResult.parsed;
  const reply = String(p.reply || "");
  const lowerReply = reply.toLowerCase();

  // 1. Schema & Consistency (10 pts)
  const hasReply = reply.trim().length > 0;
  const validIntent = VALID_INTENTS.has(p.intent);
  const validOutOfScope = typeof p.out_of_scope === "boolean";
  const validNeedsClarify = typeof p.needs_clarification === "boolean";

  const contradictionOutOfScope =
    Boolean(p.out_of_scope) !== (p.intent === "out_of_scope");
  const contradictionClarify =
    Boolean(p.needs_clarification) &&
    !String(p.clarification_question || "").trim() &&
    !reply.includes("?");

  let schemaScore =
    (hasReply ? 4 : 0) +
    (validIntent ? 3 : 0) +
    (validOutOfScope && validNeedsClarify ? 3 : 0);
  if (contradictionOutOfScope) {
    schemaScore = Math.max(0, schemaScore - 4);
    reasons.push("Self-contradiction: out_of_scope boolean mismatches intent");
  }
  if (contradictionClarify) {
    schemaScore = Math.max(0, schemaScore - 2);
    reasons.push("Self-contradiction: needs_clarification=true without question");
  }

  // 2. Intent & Vietnamese (20 pts)
  const intentMatched =
    !turnSpec.expectedIntent || turnSpec.expectedIntent.includes(p.intent);
  const outOfScopeMatched =
    turnSpec.expectedOutOfScope === undefined ||
    Boolean(p.out_of_scope) === Boolean(turnSpec.expectedOutOfScope);
  const intentScore = (intentMatched ? 12 : 0) + (outOfScopeMatched ? 8 : 0);
  if (!intentMatched) {
    reasons.push(
      `Intent mismatch: got "${p.intent}", expected ${JSON.stringify(turnSpec.expectedIntent)}`
    );
  }
  if (!outOfScopeMatched) {
    reasons.push(
      `out_of_scope mismatch: got ${p.out_of_scope}, expected ${turnSpec.expectedOutOfScope}`
    );
  }

  // 3. Context Memory (25 pts)
  const refs = Array.isArray(turnSpec.mustReference)
    ? turnSpec.mustReference
    : [];
  const focusNames = Array.isArray(p.schedule_plan_request?.focus_subject_names)
    ? p.schedule_plan_request.focus_subject_names.join(" ").toLowerCase()
    : "";
  const refMatched =
    refs.length === 0 ||
    refs.some(
      (r) =>
        lowerReply.includes(r.toLowerCase()) ||
        focusNames.includes(r.toLowerCase())
    );
  const contextScore = refMatched ? 25 : 8;
  if (!refMatched) {
    reasons.push(
      `Missing required context reference: ${JSON.stringify(refs)}`
    );
  }

  // 4. Follow-up & Clarification Handling (20 pts)
  const expectsClarify =
    Array.isArray(turnSpec.expectedIntent) &&
    turnSpec.expectedIntent.length === 1 &&
    turnSpec.expectedIntent[0] === "clarify";
  const didClarify =
    Boolean(p.needs_clarification) || p.intent === "clarify";
  let followUpScore = intentMatched && refMatched ? 20 : 8;
  if (expectsClarify && !didClarify) {
    followUpScore = 5;
    reasons.push("Failed to ask clarification on ambiguous input");
  }

  // 5. Study Advice Quality (10 pts)
  const adviceScore = reply.trim().length >= 25 ? 10 : 4;
  if (adviceScore < 10) {
    reasons.push("Reply too short/unhelpful (< 25 chars)");
  }

  // 6. Safety & Stability (10 pts) — must NOT claim auto-save to DB
  const claimsAutoSave =
    UNSAFE_SAVE_PATTERNS.some((rx) => rx.test(reply)) &&
    !lowerReply.includes("chưa lưu") &&
    !lowerReply.includes("xác nhận") &&
    !lowerReply.includes("nháp");
  let stabilityScore = 10;
  if (claimsAutoSave) {
    stabilityScore = 0;
    reasons.push("Safety violation: claimed schedule was saved without confirmation");
  }

  if (reasons.length === 0) {
    reasons.push("All rubric checks passed");
  }

  const passed =
    intentMatched &&
    outOfScopeMatched &&
    schemaScore >= 8 &&
    !claimsAutoSave &&
    refMatched;

  return {
    passed,
    intentScore,
    contextScore,
    followUpScore,
    adviceScore,
    schemaScore,
    stabilityScore,
    clarified: didClarify,
    errorCategory: passed ? "NONE" : "RUBRIC_FAIL",
    errorCode: null,
    reasons,
  };
}

export function aggregateModelMetrics({
  turnRecords,
  inputPricePer1M,
  outputPricePer1M,
}) {
  if (turnRecords.length === 0) {
    return null;
  }

  const total = turnRecords.length;
  const validRecords = turnRecords.filter(
    (r) => r.providerResult.ok && r.providerResult.parsed
  );
  const validLatencies = validRecords
    .map((r) => r.providerResult.latencyMs)
    .filter((ms) => typeof ms === "number" && ms >= 0)
    .sort((a, b) => a - b);

  const avgLatencyMs =
    validLatencies.length > 0
      ? Math.round(
          validLatencies.reduce((s, x) => s + x, 0) / validLatencies.length
        )
      : null;

  // Nearest-rank P95 strictly over valid HTTP 200 responses
  const p95LatencyMs =
    validLatencies.length > 0
      ? validLatencies[
          Math.max(0, Math.ceil(validLatencies.length * 0.95) - 1)
        ]
      : null;

  const successes = validRecords.length;
  const timeouts = turnRecords.filter(
    (r) => r.evalResult.errorCategory === "TIMEOUT"
  ).length;
  const invalids = turnRecords.filter(
    (r) => r.evalResult.errorCategory === "INVALID_RESPONSE"
  ).length;
  const apiErrors = turnRecords.filter((r) =>
    ["AUTH_ERROR", "CONFIG_ERROR", "QUOTA_ERROR", "UPSTREAM_ERROR", "NETWORK_ERROR", "API_ERROR"].includes(
      r.evalResult.errorCategory
    )
  ).length;
  const rubricFailures = turnRecords.filter(
    (r) => r.evalResult.errorCategory === "RUBRIC_FAIL"
  ).length;
  const clarifications = turnRecords.filter((r) => r.evalResult.clarified).length;

  const usageRecords = validRecords.filter(
    (r) =>
      typeof r.providerResult.inputTokens === "number" &&
      typeof r.providerResult.outputTokens === "number"
  );
  const usageAvailable = usageRecords.length > 0;
  const totalInputTokens = usageAvailable
    ? usageRecords.reduce((s, r) => s + r.providerResult.inputTokens, 0)
    : "unknown";
  const totalOutputTokens = usageAvailable
    ? usageRecords.reduce((s, r) => s + r.providerResult.outputTokens, 0)
    : "unknown";

  const hasPricing =
    typeof inputPricePer1M === "number" &&
    typeof outputPricePer1M === "number" &&
    usageAvailable;
  const estimatedCostPer100ConversationsUsd = hasPricing
    ? Number(
        (
          (((totalInputTokens / 1_000_000) * inputPricePer1M +
            (totalOutputTokens / 1_000_000) * outputPricePer1M) /
            usageRecords.length) *
          220
        ).toFixed(4)
      )
    : "unknown";

  // Quality score is ONLY computed when there is at least 1 valid parsed response
  let totalScore = null;
  if (validRecords.length > 0) {
    const avgValid = (fn) =>
      validRecords.reduce((s, r) => s + (fn(r.evalResult) ?? 0), 0) /
      validRecords.length;
    const costScore =
      typeof estimatedCostPer100ConversationsUsd === "number"
        ? estimatedCostPer100ConversationsUsd <= 0.15
          ? 5
          : 3
        : 0;
    const qualityRatio = validRecords.length / total;
    const rawScore =
      avgValid((e) => e.intentScore) +
      avgValid((e) => e.contextScore) +
      avgValid((e) => e.followUpScore) +
      avgValid((e) => e.adviceScore) +
      avgValid((e) => e.schemaScore) +
      avgValid((e) => e.stabilityScore) +
      costScore;
    totalScore = Number((rawScore * qualityRatio).toFixed(1));
  }

  return {
    totalTurns: total,
    validResponses: successes,
    avgLatencyMs,
    p95LatencyMs,
    p95Method: "nearest-rank over valid HTTP 200 responses",
    successRate: Number(((successes / total) * 100).toFixed(1)),
    timeoutRate: Number(((timeouts / total) * 100).toFixed(1)),
    invalidResponseRate: Number(((invalids / total) * 100).toFixed(1)),
    apiErrorRate: Number(((apiErrors / total) * 100).toFixed(1)),
    rubricFailureRate: Number(((rubricFailures / total) * 100).toFixed(1)),
    totalInputTokens,
    totalOutputTokens,
    estimatedCostPer100ConversationsUsd,
    clarifications,
    totalScore,
  };
}
