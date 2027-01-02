#!/usr/bin/env node
// Signs Sources/Firebolt/Resources/splatnet3-adapter.js and writes the update manifest.
//
//   THUNDER_ADAPTER_SIGNING_SEED=<32-byte Ed25519 seed, hex or base64> \
//   node scripts/sign-adapter.mjs --version 1.1.0 --key-id k1 \
//     --script-url https://api.splatnet3.com/v3/adapter/v1/1.1.0/splatnet3-adapter.js --out manifest.json
//
// The seed is read from the environment or --seed-file. It is never accepted as an argument,
// because arguments are visible to other processes and stored in shell history.
import { createHash, createPrivateKey, createPublicKey, sign, verify } from "node:crypto";
import { readFileSync, realpathSync, writeFileSync } from "node:fs";
import { fileURLToPath, pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import vm from "node:vm";

export const MAX_SCRIPT_BYTES = 262_144;
const SEED_ENV = "THUNDER_ADAPTER_SIGNING_SEED";
const PAYLOAD_HEADER = "splatnet3-adapter-manifest-v1";
/** Fixed order of the signed fields. Changing it breaks every shipped SDK. */
const SIGNED_FIELDS = Object.freeze([
  "manifestVersion",
  "keyId",
  "publishedAt",
  "schemaVersion",
  "version",
  "minSDKVersion",
  "scriptSHA256",
  "scriptSize",
  "scriptURL",
]);
const SEMVER = /^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;
// DER prefixes that wrap raw 32-byte Ed25519 keys (RFC 8410)
const PKCS8_PREFIX = Buffer.from("302e020100300506032b657004220420", "hex");
const SPKI_PREFIX = Buffer.from("302a300506032b6570032100", "hex");

function check(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

/** The exact UTF-8 text covered by the signature, including the trailing newline. */
export function canonicalPayload(manifest) {
  const lines = SIGNED_FIELDS.map((field) => {
    const value = manifest[field];
    check(typeof value === "string" || Number.isSafeInteger(value), `${field} must be a string or an integer`);
    check(!/[\r\n\0]/.test(String(value)), `${field} contains a forbidden control character`);
    return `${field}=${value}`;
  });
  return `${[PAYLOAD_HEADER, ...lines].join("\n")}\n`;
}

export function parseSeed(text) {
  const value = text.trim();
  const seed = /^[0-9a-fA-F]{64}$/.test(value)
    ? Buffer.from(value, "hex")
    : /^[A-Za-z0-9+/]{43}=$/.test(value)
      ? Buffer.from(value, "base64")
      : null;
  check(seed !== null && seed.length === 32, "The signing seed must be 32 bytes, encoded as hex or base64");
  return seed;
}

function privateKeyFrom(seed) {
  return createPrivateKey({ key: Buffer.concat([PKCS8_PREFIX, seed]), format: "der", type: "pkcs8" });
}

/** Raw 32-byte public key, as used by `Curve25519.Signing.PublicKey(rawRepresentation:)`. */
export function rawPublicKey(seed) {
  return createPublicKey(privateKeyFrom(seed)).export({ format: "der", type: "spki" }).subarray(SPKI_PREFIX.length);
}

function validateFields(manifest) {
  check(manifest.manifestVersion === 1, "manifestVersion must be 1");
  check(manifest.schemaVersion === 1, "schemaVersion must be 1");
  check(/^[A-Za-z0-9._-]{1,64}$/.test(manifest.keyId), "keyId must be 1-64 characters of A-Z a-z 0-9 . _ -");
  check(SEMVER.test(manifest.version), "version must be MAJOR.MINOR.PATCH");
  check(SEMVER.test(manifest.minSDKVersion), "minSDKVersion must be MAJOR.MINOR.PATCH");

  const isTimestamp = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/.test(manifest.publishedAt);
  const date = new Date(manifest.publishedAt);
  const roundTrips = isTimestamp && !Number.isNaN(date.getTime());
  check(
    roundTrips && date.toISOString().replace(".000Z", "Z") === manifest.publishedAt,
    "publishedAt must be a valid YYYY-MM-DDTHH:mm:ssZ timestamp"
  );

  check(/^https:\/\/[^\s@#]+$/.test(manifest.scriptURL), "scriptURL must be https without user info or fragment");
  check(new URL(manifest.scriptURL).href === manifest.scriptURL, "scriptURL must be in normalized form");
}

/** Builds and signs a manifest for the exact script bytes that will be published. */
export function signManifest({ script, seed, keyId, version, minSDKVersion, publishedAt, scriptURL }) {
  check(script.length > 0 && script.length <= MAX_SCRIPT_BYTES, `The script must be 1-${MAX_SCRIPT_BYTES} bytes`);
  new TextDecoder("utf-8", { fatal: true }).decode(script);
  const manifest = {
    manifestVersion: 1,
    keyId,
    publishedAt,
    schemaVersion: 1,
    version,
    minSDKVersion,
    scriptSHA256: createHash("sha256").update(script).digest("hex"),
    scriptSize: script.length,
    scriptURL,
  };
  validateFields(manifest);
  const payload = Buffer.from(canonicalPayload(manifest), "utf8");
  manifest.signature = sign(null, payload, privateKeyFrom(seed)).toString("base64");
  check(verifyManifest(manifest, script, rawPublicKey(seed)), "The new signature failed verification");
  return manifest;
}

export function verifyManifest(manifest, script, publicKey) {
  const key = createPublicKey({ key: Buffer.concat([SPKI_PREFIX, publicKey]), format: "der", type: "spki" });
  return (
    manifest.scriptSize === script.length &&
    manifest.scriptSHA256 === createHash("sha256").update(script).digest("hex") &&
    verify(null, Buffer.from(canonicalPayload(manifest), "utf8"), key, Buffer.from(manifest.signature, "base64"))
  );
}

/** SDKs reject a script whose own version differs from the manifest, so catch it before publishing. */
function checkScriptVersion(script, version) {
  const context = vm.createContext({});
  vm.runInContext(script.toString("utf8"), context, { timeout: 2000 });
  const read = (key) => vm.runInContext(`globalThis.SplatNet3Adapter?.${key}`, context);
  check(read("schemaVersion") === 1, "The script's schemaVersion is not 1");
  check(read("adapterVersion") === version, `The script's adapterVersion does not match --version ${version}`);
}

const USAGE = `Usage: sign-adapter.mjs --version X.Y.Z --key-id ID --script-url URL [options]

  --script PATH            Script to sign (default: the bundled adapter)
  --min-sdk-version X.Y.Z  Oldest SDK that may install it (default: 1.0.0)
  --published-at TIME      YYYY-MM-DDTHH:mm:ssZ (default: now)
  --seed-file PATH         Read the Ed25519 seed from a file instead of ${SEED_ENV}
  --out PATH               Write the manifest to a file (default: stdout)
  --skip-script-check      Do not compare the script's own version with --version
  --print-public-key       Print the raw public key as base64 and exit`;

function main() {
  const { values } = parseArgs({
    options: {
      script: { type: "string" },
      version: { type: "string" },
      "key-id": { type: "string" },
      "script-url": { type: "string" },
      "min-sdk-version": { type: "string", default: "1.0.0" },
      "published-at": { type: "string" },
      "seed-file": { type: "string" },
      out: { type: "string" },
      "skip-script-check": { type: "boolean", default: false },
      "print-public-key": { type: "boolean", default: false },
      help: { type: "boolean", default: false },
    },
  });
  if (values.help) {
    console.log(USAGE);
    return;
  }
  const seedText = values["seed-file"] ? readFileSync(values["seed-file"], "utf8") : process.env[SEED_ENV];
  check(seedText, `Set ${SEED_ENV} or pass --seed-file`);
  const seed = parseSeed(seedText);
  if (values["print-public-key"]) {
    console.log(rawPublicKey(seed).toString("base64"));
    return;
  }
  for (const name of ["version", "key-id", "script-url"]) {
    check(values[name], `--${name} is required\n\n${USAGE}`);
  }
  const defaultScript = new URL("../Sources/Firebolt/Resources/splatnet3-adapter.js", import.meta.url);
  const script = readFileSync(values.script ?? fileURLToPath(defaultScript));
  if (!values["skip-script-check"]) {
    checkScriptVersion(script, values.version);
  }
  const manifest = signManifest({
    script,
    seed,
    keyId: values["key-id"],
    version: values.version,
    minSDKVersion: values["min-sdk-version"],
    publishedAt: values["published-at"] ?? new Date().toISOString().replace(/\.\d{3}Z$/, "Z"),
    scriptURL: values["script-url"],
  });
  const json = `${JSON.stringify(manifest, null, 2)}\n`;
  if (values.out) {
    writeFileSync(values.out, json);
  } else {
    process.stdout.write(json);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(realpathSync(process.argv[1])).href) {
  try {
    main();
  } catch (error) {
    console.error(`error: ${error.message}`);
    process.exitCode = 1;
  }
}
