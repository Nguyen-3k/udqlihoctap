// Deno unit tests for OpenRouter AI Orchestrator (pricing guard, 429 classification, max 2 requests).
// Run with: deno test --allow-net=false supabase/functions/analyze-timetable-image/openrouter_client_test.ts

import {
  clearLivePricingCacheForTest,
  orchestrateOpenRouterFreeCall,
  PRIMARY_GEMMA_MODEL_ID,
} from "./openrouter_client.ts";

function makeModelsResponse(overrides: Record<string, { prompt: string; completion: string; modalities?: string[] }> = {}) {
  const defaults: Record<string, { prompt: string; completion: string; modalities: string[] }> = {
    "google/gemma-4-31b-it:free": { prompt: "0", completion: "0", modalities: ["image", "text"] },
    "google/gemma-4-26b-a4b-it:free": { prompt: "0", completion: "0", modalities: ["image", "text"] },
    "nvidia/nemotron-3.5-super-vl:free": { prompt: "0", completion: "0", modalities: ["image", "text"] },
    "nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free": { prompt: "0", completion: "0", modalities: ["image", "text"] },
  };
  for (const [k, v] of Object.entries(overrides)) {
    defaults[k] = { prompt: v.prompt, completion: v.completion, modalities: v.modalities ?? ["image", "text"] };
  }
  return new Response(
    JSON.stringify({
      data: Object.entries(defaults).map(([id, v]) => ({
        id,
        pricing: { prompt: v.prompt, completion: v.completion },
        architecture: { input_modalities: v.modalities },
      })),
    }),
    { status: 200, headers: { "content-type": "application/json" } }
  );
}

Deno.test("Fail-closed when /models endpoint is unreachable (no paid risk)", async () => {
  clearLivePricingCacheForTest();
  const res = await orchestrateOpenRouterFreeCall({
    apiKey: "test-key",
    feature: "timetable_analysis",
    prompt: "test",
    fetchImpl: async () => new Response("down", { status: 503 }),
  });
  if (res.ok || res.outcome !== "PAID_MODEL_BLOCKED") {
    throw new Error(`Expected PAID_MODEL_BLOCKED, got ${res.outcome}`);
  }
});

Deno.test("Blocks primary & fallback if /models reports non-zero price", async () => {
  clearLivePricingCacheForTest();
  let chatCalls = 0;
  const res = await orchestrateOpenRouterFreeCall({
    apiKey: "test-key",
    feature: "timetable_analysis",
    prompt: "test",
    fetchImpl: async (input) => {
      if (String(input).includes("/models")) {
        return makeModelsResponse({
          "google/gemma-4-31b-it:free": { prompt: "0.001", completion: "0.002" },
        });
      }
      chatCalls++;
      return new Response("{}", { status: 200 });
    },
  });
  if (res.ok || res.outcome !== "PAID_MODEL_BLOCKED" || chatCalls !== 0) {
    throw new Error(`Expected PAID_MODEL_BLOCKED with 0 chat calls, got ${res.outcome}, calls=${chatCalls}`);
  }
});

Deno.test("Provider 429 on primary triggers exactly 1 fallback request (max 2 total)", async () => {
  clearLivePricingCacheForTest();
  const calledModels: string[] = [];
  const res = await orchestrateOpenRouterFreeCall({
    apiKey: "test-key",
    feature: "timetable_analysis",
    prompt: "test",
    fetchImpl: async (input, init) => {
      if (String(input).includes("/models")) return makeModelsResponse();
      const body = JSON.parse(String(init?.body || "{}"));
      calledModels.push(body.model);
      if (body.model === PRIMARY_GEMMA_MODEL_ID) {
        return new Response(
          JSON.stringify({
            error: {
              message: "Provider returned error",
              metadata: { provider_name: "Google" },
            },
          }),
          { status: 429 }
        );
      }
      return new Response(
        JSON.stringify({
          choices: [{ message: { content: '{"success":true,"weeks":[]}' } }],
        }),
        { status: 200 }
      );
    },
  });
  if (!res.ok || res.outcome !== "FALLBACK_SUCCESS" || calledModels.length !== 2) {
    throw new Error(`Expected FALLBACK_SUCCESS with 2 calls, got ${res.outcome}, calls=${calledModels.length}`);
  }
});

Deno.test("Platform 429 (free-models-per-min) and 429 without metadata NEVER fallback", async () => {
  for (const msg of ["Rate limit exceeded: free-models-per-min", "Too Many Requests"]) {
    clearLivePricingCacheForTest();
    let chatCalls = 0;
    const res = await orchestrateOpenRouterFreeCall({
      apiKey: "test-key",
      feature: "timetable_analysis",
      prompt: "test",
      fetchImpl: async (input) => {
        if (String(input).includes("/models")) return makeModelsResponse();
        chatCalls++;
        return new Response(JSON.stringify({ error: { message: msg } }), { status: 429 });
      },
    });
    if (res.ok || chatCalls !== 1) {
      throw new Error(`Expected stop after 1 call for "${msg}", got chatCalls=${chatCalls}`);
    }
  }
});
