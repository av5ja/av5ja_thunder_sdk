import { assertNoGraphQLErrors, fail } from "./errors";

/** The SDK does not use this payload yet, so only its shape is checked. */
export function transformWeaponRecords(raw: unknown): Record<string, never> {
  const weaponRecords = assertNoGraphQLErrors(raw).weaponRecords as { nodes?: unknown } | null | undefined;
  return Array.isArray(weaponRecords?.nodes) ? {} : fail("INVALID_SCHEMA");
}
