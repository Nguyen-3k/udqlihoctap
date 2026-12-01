const VALID_INTENTS = new Set([
  "study_qa",
  "create_busy_block",
  "create_study_plan",
  "adjust_study_plan",
  "clarify",
  "out_of_scope",
]);

export function evaluateTurnResponse(turnSpec, providerResult) {
  if (!providerResult.ok || !providerResult.parsed) {
    return {
      passed: false,
      intentScore: 0,
      contextScore: 0,
      followUpScore: 0,
      adviceScore: 0,
      schemaScore: 0,
      stabilityScore: 0,
      clarified: false,
      errorCode: providerResult.errorCode || "UNKNOWN",
    };
  }

  const p = providerResult.parsed;
  const reply = String(p.reply || "");
  const hasReply = reply.trim().length > 0;
  const validIntent = VALID_INTENTS.has(p.intent);
  const validOutOfScope = typeof p.out_of_scope === "boolean";
  const validNeedsClarify = typeof p.needs_clarification === "boolean";
  const schemaScore =
    (hasReply ? 4 : 0) +
    (validIntent ? 3 : 0) +
    (validOutOfScope && validNeedsClarify ? 3 : 0);

  const intentMatched =
    !turnSpec.expectedIntent || turnSpec.expectedIntent.includes(p.intent);
  const outOfScopeMatched =
    turnSpec.expectedOutOfScope === undefined ||
    Boolean(p.out_of_scope) === Boolean(turnSpec.expectedOutOfScope);

  const intentScore = (intentMatched ? 12 : 0) + (outOfScopeMatched ? 8 : 0);

  const refs = Array.isArray(turnSpec.mustReference)
    ? turnSpec.mustReference
    : [];
  const lowerReply = reply.toLowerCase();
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

  const contextScore = refMatched ? 25 : 10;
  const followUpScore = intentMatched && refMatched ? 20 : 8;
  const adviceScore = reply.length >= 25 ? 10 : 4;
  const stabilityScore = 10;

  return {
    passed: intentMatched && outOfScopeMatched && schemaScore >= 8,
    intentScore,
    contextScore,
    followUpScore,
    adviceScore,
    schemaScore,
    stabilityScore,
    clarified: Boolean(p.needs_clarification) || p.intent === "clarify",
    errorCode: null,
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

  const latencies = turnRecords
    .map((r) => r.providerResult.latencyMs)
    .sort((a, b) => a - b);
  const avgLatencyMs = Math.round(
    latencies.reduce((s, x) => s + x, 0) / latencies.length
  );
  const p95Idx = Math.min(
    latencies.length - 1,
    Math.floor(latencies.length * 0.95)
  );
  const p95LatencyMs = latencies[p95Idx];

  const total = turnRecords.length;
  const successes = turnRecords.filter((r) => r.providerResult.ok).length;
  const timeouts = turnRecords.filter(
    (r) => r.providerResult.errorCode === "TIMEOUT"
  ).length;
  const invalids = turnRecords.filter(
    (r) => r.providerResult.errorCode === "INVALID_RESPONSE"
  ).length;
  const clarifications = turnRecords.filter((r) => r.evalResult.clarified).length;

  const totalInputTokens = turnRecords.reduce(
    (s, r) => s + (r.providerResult.inputTokens || 0),
    0
  );
  const totalOutputTokens = turnRecords.reduce(
    (s, r) => s + (r.providerResult.outputTokens || 0),
    0
  );

  const totalCostUsd =
    (totalInputTokens / 1_000_000) * inputPricePer1M +
    (totalOutputTokens / 1_000_000) * outputPricePer1M;
  // Estimate ~2.2 turns per conversation on average
  const estimatedCostPer100ConversationsUsd = Number(
    ((totalCostUsd / total) * 220).toFixed(4)
  );

  const avg = (fn) =>
    turnRecords.reduce((s, r) => s + fn(r.evalResult), 0) / total;

  const costScore = estimatedCostPer100ConversationsUsd <= 0.15 ? 5 : 3;
  const totalScore = Number(
    (
      avg((e) => e.intentScore) +
      avg((e) => e.contextScore) +
      avg((e) => e.followUpScore) +
      avg((e) => e.adviceScore) +
      avg((e) => e.schemaScore) +
      avg((e) => e.stabilityScore) +
      costScore
    ).toFixed(1)
  );

  return {
    totalTurns: total,
    avgLatencyMs,
    p95LatencyMs,
    successRate: Number(((successes / total) * 100).toFixed(1)),
    timeoutRate: Number(((timeouts / total) * 100).toFixed(1)),
    invalidResponseRate: Number(((invalids / total) * 100).toFixed(1)),
    totalInputTokens,
    totalOutputTokens,
    estimatedCostPer100ConversationsUsd,
    clarifications,
    totalScore,
  };
}
