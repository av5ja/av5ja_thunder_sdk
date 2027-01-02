// Strict UTC date parsing. Every date leaves the adapter as `YYYY-MM-DDTHH:mm:ss.sssZ`.
import { fail } from "./errors";

/** Epoch milliseconds of a UTC calendar date, rejecting rollovers such as February 30. */
function utcMilliseconds(
  year: number,
  month: number,
  day: number,
  hour: number,
  minute: number,
  second: number,
  millisecond: number
): number {
  const ms = Date.UTC(year, month - 1, day, hour, minute, second, millisecond);
  const date = new Date(ms);
  const matches =
    date.getUTCFullYear() === year &&
    date.getUTCMonth() === month - 1 &&
    date.getUTCDate() === day &&
    date.getUTCHours() === hour &&
    date.getUTCMinutes() === minute &&
    date.getUTCSeconds() === second;
  return matches ? ms : fail("INVALID_DATE");
}

/** `20240531T123456` (UTC) */
export function parseCompactUTC(value: string): { iso: string; unix: number } {
  const m = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})$/.exec(value);
  if (m === null) {
    fail("INVALID_DATE");
  }
  const ms = utcMilliseconds(+m[1], +m[2], +m[3], +m[4], +m[5], +m[6], 0);
  return { iso: new Date(ms).toISOString(), unix: Math.floor(ms / 1000) };
}

/** Normalizes an ISO-8601 timestamp with a timezone to `YYYY-MM-DDTHH:mm:ss.sssZ`. */
export function toAtomISO(value: unknown): string | null {
  if (value === null || value === undefined) {
    return null;
  }
  const m =
    typeof value === "string"
      ? /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d{1,9}))?(Z|([+-])(\d{2}):(\d{2}))$/.exec(value)
      : null;
  if (m === null) {
    fail("INVALID_DATE");
  }
  const fraction: string | undefined = m[7];
  const millisecond = fraction === undefined ? 0 : +fraction.padEnd(3, "0").slice(0, 3);
  let ms = utcMilliseconds(+m[1], +m[2], +m[3], +m[4], +m[5], +m[6], millisecond);
  if (m[8] !== "Z") {
    const hours = +m[10];
    const minutes = +m[11];
    if (hours > 23 || minutes > 59) {
      fail("INVALID_DATE");
    }
    ms -= (m[9] === "-" ? -1 : 1) * (hours * 60 + minutes) * 60000;
  }
  const iso = new Date(ms).toISOString();
  return iso.length === 24 ? iso : fail("INVALID_DATE");
}
