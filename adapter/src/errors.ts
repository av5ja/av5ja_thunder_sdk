// Failures, and the checks that raise them. Errors are always `ADAPTER_ERR:<CODE>` and never contain payload data.
import type { JsonObject } from "./types";

export const ERROR_PREFIX = "ADAPTER_ERR:";

export const LIMITS = Object.freeze({
  historyGroups: 1000,
  resultsPerSchedule: 500,
  totalResultsInBatch: 1000,
  waveResults: 10,
  memberResults: 8,
  enemyResults: 64,
  weapons: 16,
  badges: 16,
  stageRecords: 1000,
  enemyRecords: 256,
  waveSpecialWeapons: 64,
  graphQLErrors: 64,
  idLength: 1024,
});

export function fail(code: string): never {
  throw new Error(ERROR_PREFIX + code);
}

export function checkDeadline(deadline: number): void {
  if (Date.now() > deadline) {
    fail("DEADLINE_EXCEEDED");
  }
}

// MARK: Value checks

export function isObject(value: unknown): value is JsonObject {
  return value !== null && typeof value === "object" && !Array.isArray(value);
}

export function requireObject(value: unknown): JsonObject {
  return isObject(value) ? value : fail("INVALID_SCHEMA");
}

export function requireArray(value: unknown, limit: number): readonly unknown[] {
  if (!Array.isArray(value)) {
    fail("INVALID_SCHEMA");
  }
  if (value.length > limit) {
    fail("LIMIT_EXCEEDED");
  }
  return value;
}

export function requireInt(value: unknown, min: number): number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= min ? value : fail("INVALID_SCHEMA");
}

export function requireCount(value: unknown): number {
  return requireInt(value, 0);
}

export function optionalCount(value: unknown): number | null {
  return value === null || value === undefined ? null : requireCount(value);
}

export function requireNumber(value: unknown): number {
  return typeof value === "number" && Number.isFinite(value) ? value : fail("INVALID_SCHEMA");
}

export function requireNonNegative(value: unknown): number {
  const number = requireNumber(value);
  return number >= 0 ? number : fail("INVALID_SCHEMA");
}

export function requireNonEmptyString(value: unknown): string {
  const text = sanitizeString(value);
  return text.length > 0 ? text : fail("INVALID_SCHEMA");
}

/** Replaces unpaired surrogates with U+FFFD. Swift's JSON decoder rejects them. */
export function sanitizeString(value: unknown): string {
  if (typeof value !== "string") {
    fail("INVALID_SCHEMA");
  }
  let output = "";
  let start = 0;
  for (let i = 0; i < value.length; i += 1) {
    const unit = value.charCodeAt(i);
    if (unit < 0xd800 || unit > 0xdfff) {
      continue;
    }
    if (unit <= 0xdbff && i + 1 < value.length) {
      const next = value.charCodeAt(i + 1);
      if (next >= 0xdc00 && next <= 0xdfff) {
        i += 1;
        continue;
      }
    }
    output += value.slice(start, i) + "\ufffd";
    start = i + 1;
  }
  return start === 0 ? value : output + value.slice(start);
}

// MARK: GraphQL

interface GraphQLErrorLike {
  message?: unknown;
  extensions?: { code?: unknown } | null;
}

function isPersistedQueryNotFound(value: unknown): boolean {
  const error = value as GraphQLErrorLike | null | undefined;
  return (
    error?.extensions?.code === "PERSISTED_QUERY_NOT_FOUND" ||
    (typeof error?.message === "string" && error.message.toLowerCase().includes("persistedquerynotfound"))
  );
}

/** Returns `data`. Any GraphQL error rejects the payload, even when partial `data` is present. */
export function assertNoGraphQLErrors(payload: unknown): JsonObject {
  if (!isObject(payload)) {
    fail("INVALID_INPUT");
  }
  if (Array.isArray(payload.errors) && payload.errors.length > 0) {
    const persisted = payload.errors.slice(0, LIMITS.graphQLErrors).some(isPersistedQueryNotFound);
    fail(persisted ? "GRAPHQL_PERSISTED_QUERY_NOT_FOUND" : "GRAPHQL_ERROR");
  }
  return requireObject(payload.data);
}
