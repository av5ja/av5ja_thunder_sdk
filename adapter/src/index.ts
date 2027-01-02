// SplatNet 3 -> Firebolt response adapter.
//
// Runs inside a bare JavaScriptCore context: pure ES2020 with no browser or Node globals
// (no base64, text decoding, URL, hashing, logging, networking or timers).
// `scripts/build-adapter.mjs` bundles this entry point into the script the SDK ships and downloads.
import { ERROR_PREFIX, checkDeadline, fail } from "./errors";
import { transformHistories } from "./histories";
import { transformRecords } from "./records";
import { transformResults } from "./results";
import type { RouteHandler } from "./types";
import { transformWeaponRecords } from "./weapon_records";

interface SplatNet3AdapterAPI {
  readonly schemaVersion: number;
  readonly adapterVersion: string;
  /** JSON with the persisted query hashes this script was written for */
  metadata(): string;
  /** Converts a raw response to the SDK's JSON, or throws `ADAPTER_ERR:<CODE>`. */
  transform(route: unknown, rawJsonString: unknown, budgetMs?: unknown): string;
}

declare global {
  // The name the Swift bridge looks up
  var SplatNet3Adapter: SplatNet3AdapterAPI;
}

const SCHEMA_VERSION = 1;
const ADAPTER_VERSION = "1.0.0";

const QUERY_HASHES = Object.freeze({
  CoopRecordQuery: "56f989a59643642e0799c90d3f6d0457f5f5f72d4444dfae87043c4a23d13043",
  CoopHistoryQuery: "0f8c33970a425683bb1bdecca50a0ca4fb3c3641c0b2a1237aedfde9c0cb2b8f",
  CoopHistoryDetailQuery: "f2d55873a9281213ae27edc171e2b19131b3021a2ae263757543cdd3bf015cc8",
  WeaponRecordQuery: "974fad8a1275b415c3386aa212b07eddc3f6582686e4fef286ec4043cdf17135",
});

const MIN_BUDGET_MS = 500;
const MAX_BUDGET_MS = 14000;
const DEFAULT_BUDGET_MS = 4000;
const DEFAULT_RESULTS_BUDGET_MS = 12000;

// `unknown` keys: the route comes from the host and is only looked up
const ROUTES: ReadonlyMap<unknown, RouteHandler> = new Map<unknown, RouteHandler>([
  ["records", transformRecords],
  ["histories", transformHistories],
  ["results", transformResults],
  ["weapon_records", transformWeaponRecords],
]);

function makeDeadline(route: unknown, budgetMs: unknown): number {
  const fallback = route === "results" ? DEFAULT_RESULTS_BUDGET_MS : DEFAULT_BUDGET_MS;
  const budget = typeof budgetMs === "number" && !Number.isNaN(budgetMs) ? budgetMs : fallback;
  return Date.now() + Math.min(Math.max(budget, MIN_BUDGET_MS), MAX_BUDGET_MS);
}

function parseInput(rawJsonString: unknown): unknown {
  if (typeof rawJsonString !== "string") {
    fail("INVALID_INPUT");
  }
  try {
    return JSON.parse(rawJsonString);
  } catch (_) {
    // The engine's message may quote the payload
    return fail("INVALID_INPUT");
  }
}

function transform(route: unknown, rawJsonString: unknown, budgetMs?: unknown): string {
  try {
    const handler = ROUTES.get(route);
    if (handler === undefined) {
      fail("UNKNOWN_ROUTE");
    }
    const deadline = makeDeadline(route, budgetMs);
    const raw = parseInput(rawJsonString);
    checkDeadline(deadline);
    const output = handler(raw, deadline);
    checkDeadline(deadline);
    return JSON.stringify(output);
  } catch (error) {
    if (error instanceof Error && error.message.startsWith(ERROR_PREFIX)) {
      throw error;
    }
    // Engine errors may quote payload data, so only a fixed code may leave the adapter
    return fail("INVALID_SCHEMA");
  }
}

globalThis.SplatNet3Adapter = Object.freeze({
  schemaVersion: SCHEMA_VERSION,
  adapterVersion: ADAPTER_VERSION,
  metadata() {
    return JSON.stringify({ queryHashes: QUERY_HASHES });
  },
  transform,
});
