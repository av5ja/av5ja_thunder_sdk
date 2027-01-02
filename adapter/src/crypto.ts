// UTF-8, Base64, MD5 and the identifiers built on them. Written out because the engine provides none of these.
import { parseCompactUTC } from "./dates";
import { LIMITS, fail, requireObject, sanitizeString } from "./errors";
import type { DetailId } from "./types";

// MARK: Text

function utf8Encode(value: string): Uint8Array {
  const text = sanitizeString(value);
  const bytes = new Uint8Array(text.length * 3);
  let length = 0;
  for (let i = 0; i < text.length; i += 1) {
    // Never undefined: `i` is always inside the string
    const code = text.codePointAt(i) as number;
    if (code < 0x80) {
      bytes[length++] = code;
    } else if (code < 0x800) {
      bytes[length++] = 0xc0 | (code >> 6);
      bytes[length++] = 0x80 | (code & 0x3f);
    } else if (code < 0x10000) {
      bytes[length++] = 0xe0 | (code >> 12);
      bytes[length++] = 0x80 | ((code >> 6) & 0x3f);
      bytes[length++] = 0x80 | (code & 0x3f);
    } else {
      bytes[length++] = 0xf0 | (code >> 18);
      bytes[length++] = 0x80 | ((code >> 12) & 0x3f);
      bytes[length++] = 0x80 | ((code >> 6) & 0x3f);
      bytes[length++] = 0x80 | (code & 0x3f);
      i += 1;
    }
  }
  return bytes.subarray(0, length);
}

/** Strict UTF-8: rejects overlong forms, surrogates, truncation and values above U+10FFFF. */
function utf8Decode(bytes: Uint8Array): string {
  let output = "";
  let i = 0;
  while (i < bytes.length) {
    const lead = bytes[i];
    i += 1;
    if (lead < 0x80) {
      output += String.fromCharCode(lead);
      continue;
    }
    let extra: number;
    let code: number;
    let min: number;
    if (lead >= 0xc2 && lead <= 0xdf) {
      extra = 1;
      code = lead & 0x1f;
      min = 0x80;
    } else if (lead >= 0xe0 && lead <= 0xef) {
      extra = 2;
      code = lead & 0x0f;
      min = 0x800;
    } else if (lead >= 0xf0 && lead <= 0xf4) {
      extra = 3;
      code = lead & 0x07;
      min = 0x10000;
    } else {
      fail("INVALID_ID");
    }
    if (i + extra > bytes.length) {
      fail("INVALID_ID");
    }
    for (let n = 0; n < extra; n += 1) {
      const next = bytes[i];
      i += 1;
      if ((next & 0xc0) !== 0x80) {
        fail("INVALID_ID");
      }
      code = (code << 6) | (next & 0x3f);
    }
    if (code < min || code > 0x10ffff || (code >= 0xd800 && code <= 0xdfff)) {
      fail("INVALID_ID");
    }
    output += String.fromCodePoint(code);
  }
  return output;
}

function base64Value(unit: number): number {
  if (unit >= 0x41 && unit <= 0x5a) return unit - 0x41; // A-Z
  if (unit >= 0x61 && unit <= 0x7a) return unit - 0x61 + 26; // a-z
  if (unit >= 0x30 && unit <= 0x39) return unit - 0x30 + 52; // 0-9
  if (unit === 0x2b || unit === 0x2d) return 62; // + -
  if (unit === 0x2f || unit === 0x5f) return 63; // / _
  return fail("INVALID_ID");
}

/** Accepts Base64 and Base64URL, with or without padding. */
function base64DecodeUTF8(value: unknown): string {
  if (typeof value !== "string" || value.length === 0 || value.length > LIMITS.idLength) {
    fail("INVALID_ID");
  }
  let end = value.length;
  while (end > 0 && value.length - end < 2 && value.charCodeAt(end - 1) === 0x3d) {
    end -= 1;
  }
  if (end % 4 === 1 || (end !== value.length && value.length % 4 !== 0)) {
    fail("INVALID_ID");
  }
  const bytes = new Uint8Array(Math.floor((end * 3) / 4));
  let length = 0;
  let buffer = 0;
  let bits = 0;
  for (let i = 0; i < end; i += 1) {
    buffer = ((buffer << 6) | base64Value(value.charCodeAt(i))) & 0xffff;
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      bytes[length++] = (buffer >> bits) & 0xff;
    }
  }
  return utf8Decode(bytes);
}

// MARK: MD5 (RFC 1321)

const MD5_SHIFTS = Object.freeze([
  7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
  5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
  4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
  6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
]);

// Literal table: deriving it from Math.sin would depend on the engine's precision.
const MD5_CONSTANTS = Object.freeze([
  0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
  0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
  0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
  0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
  0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
  0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
  0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
  0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
]);

export function md5Hex(value: string): string {
  const message = utf8Encode(value);
  const paddedLength = (((message.length + 8) >> 6) + 1) * 64;
  const bytes = new Uint8Array(paddedLength);
  bytes.set(message);
  bytes[message.length] = 0x80;
  const view = new DataView(bytes.buffer);
  view.setUint32(paddedLength - 8, (message.length << 3) >>> 0, true);
  view.setUint32(paddedLength - 4, message.length >>> 29, true);

  let a0 = 0x67452301;
  let b0 = 0xefcdab89 | 0;
  let c0 = 0x98badcfe | 0;
  let d0 = 0x10325476;
  for (let offset = 0; offset < paddedLength; offset += 64) {
    let a = a0;
    let b = b0;
    let c = c0;
    let d = d0;
    for (let i = 0; i < 64; i += 1) {
      let mix: number;
      let word: number;
      if (i < 16) {
        mix = (b & c) | (~b & d);
        word = i;
      } else if (i < 32) {
        mix = (d & b) | (~d & c);
        word = (5 * i + 1) % 16;
      } else if (i < 48) {
        mix = b ^ c ^ d;
        word = (3 * i + 5) % 16;
      } else {
        mix = c ^ (b | ~d);
        word = (7 * i) % 16;
      }
      const sum = (a + mix + MD5_CONSTANTS[i] + view.getUint32(offset + word * 4, true)) | 0;
      const shift = MD5_SHIFTS[i];
      a = d;
      d = c;
      c = b;
      b = (b + ((sum << shift) | (sum >>> (32 - shift)))) | 0;
    }
    a0 = (a0 + a) | 0;
    b0 = (b0 + b) | 0;
    c0 = (c0 + c) | 0;
    d0 = (d0 + d) | 0;
  }

  const digest = new DataView(new ArrayBuffer(16));
  [a0, b0, c0, d0].forEach((word, index) => digest.setUint32(index * 4, word, true));
  let hex = "";
  for (let i = 0; i < 16; i += 1) {
    hex += digest.getUint8(i).toString(16).padStart(2, "0");
  }
  return hex;
}

// MARK: Identifiers

const UUID_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** `CoopStage-7` -> 7, `CoopStage--1` -> -1 */
export function decodeRawInt(value: unknown): number {
  const m = /-(-?\d+)$/.exec(base64DecodeUTF8(value));
  const id = m === null ? NaN : Number(m[1]);
  return Number.isSafeInteger(id) ? id : fail("INVALID_ID");
}

export function decodeObjectId(value: unknown): number {
  return decodeRawInt(requireObject(value).id);
}

export function parseDetailId(value: unknown): DetailId {
  const m = /^([A-Za-z]+)-([a-z])-([a-z0-9]{20}):([0-9T]{15})_([0-9a-f-]{36})$/.exec(base64DecodeUTF8(value));
  if (m === null) {
    fail("INVALID_ID");
  }
  const uuid = m[5].toLowerCase();
  if (!UUID_PATTERN.test(uuid)) {
    fail("INVALID_ID");
  }
  const { iso, unix } = parseCompactUTC(m[4]);
  return { nplnUserId: m[3], playTime: iso, uuid, unix, compactTime: m[4] };
}

/** The player's own NPLN user ID. The embedded play time and UUID must belong to the same result. */
export function parsePlayerId(value: unknown, detailId: DetailId): string {
  const m = /^([A-Za-z]+)-([a-z])-([a-z0-9]{20}):([0-9T]{15})_([0-9a-f-]{36}):([a-z])-([a-z0-9]{20})$/.exec(
    base64DecodeUTF8(value)
  );
  if (m === null || m[4] !== detailId.compactTime || m[5].toLowerCase() !== detailId.uuid) {
    fail("INVALID_ID");
  }
  return m[7];
}
