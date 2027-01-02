#!/usr/bin/env bun
// Bundles adapter/src/index.ts into the one script that the SDK both ships and downloads.
//
//   bun scripts/build-adapter.mjs           Write both copies
//   bun scripts/build-adapter.mjs --check   Fail if either copy differs from the source by even one byte
//
// After a build that changes the script, sign dist/adapter/v1 again with scripts/sign-adapter.mjs.
// The output depends on the Bun version, which adapter/package.json pins in `packageManager`.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const ENTRY = "adapter/src/index.ts";
const OUTPUTS = ["Sources/Firebolt/Resources/splatnet3-adapter.js", "dist/adapter/v1/splatnet3-adapter.js"];
const BANNER = `// Generated from ${ENTRY} — DO NOT EDIT DIRECTLY.\n`;
const MAX_SCRIPT_BYTES = 262_144;

async function bundle() {
  // Bun writes module paths relative to the working directory into comments
  process.chdir(ROOT);
  const result = await Bun.build({
    entrypoints: [path.join(ROOT, ENTRY)],
    root: ROOT,
    target: "browser",
    format: "iife",
    minify: false,
    sourcemap: "none",
    env: "disable",
    throw: true,
  });
  if (result.outputs.length !== 1) {
    throw new Error(`Expected one output file, got ${result.outputs.length}`);
  }
  // The bundler drops module strictness, so it is restored for the whole script
  const script = Buffer.from(`${BANNER}"use strict";\n${(await result.outputs[0].text()).trimEnd()}\n`, "utf8");
  if (script.length > MAX_SCRIPT_BYTES) {
    throw new Error(`The script is ${script.length} bytes. The SDK accepts at most ${MAX_SCRIPT_BYTES}.`);
  }
  return script;
}

function read(file) {
  try {
    return readFileSync(path.join(ROOT, file));
  } catch (error) {
    if (error.code === "ENOENT") {
      return null;
    }
    throw error;
  }
}

function warnAboutVersion() {
  const { packageManager } = JSON.parse(readFileSync(path.join(ROOT, "adapter/package.json"), "utf8"));
  if (packageManager !== `bun@${Bun.version}`) {
    console.error(`warning: running bun@${Bun.version}, but the output is pinned to ${packageManager}`);
  }
}

async function main() {
  if (typeof Bun === "undefined") {
    throw new Error("Run this script with Bun: bun scripts/build-adapter.mjs");
  }
  const { values } = parseArgs({ options: { check: { type: "boolean", default: false } } });
  warnAboutVersion();
  const script = await bundle();

  if (values.check) {
    const stale = OUTPUTS.filter((file) => !read(file)?.equals(script));
    for (const file of stale) {
      console.error(`error: ${file} does not match ${ENTRY}. Run: bun scripts/build-adapter.mjs`);
    }
    if (stale.length === 0) {
      console.log(`Up to date: ${OUTPUTS.join(", ")} (${script.length} bytes)`);
    }
    process.exitCode = stale.length === 0 ? 0 : 1;
    return;
  }

  for (const file of OUTPUTS) {
    mkdirSync(path.dirname(path.join(ROOT, file)), { recursive: true });
    writeFileSync(path.join(ROOT, file), script);
    console.log(`Wrote ${file} (${script.length} bytes)`);
  }
}

try {
  await main();
} catch (error) {
  console.error(error);
  process.exitCode = 1;
}
