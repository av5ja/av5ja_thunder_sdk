#!/usr/bin/env node
// Tests splatnet3-adapter.js in a VM context without host globals, plus the signing CLI and the signed distribution.
//
//   bun scripts/test-adapter.mjs   (or node)
//
// Optional parity checks against real captures, which contain player data and are not committed:
//   THUNDER_API_FIXTURES=<av5ja_thunder_api>/src/tests
//   THUNDER_APP_RESULTS=<av5ja_thunder_app>/ThunderApp/Utils/JSON/results.json
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import vm from "node:vm";
import { canonicalPayload, parseSeed, rawPublicKey, signManifest, verifyManifest } from "./sign-adapter.mjs";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const RESOURCES = path.join(ROOT, "Sources/Firebolt/Resources");
const SOURCE = readFileSync(path.join(RESOURCES, "splatnet3-adapter.js"), "utf8");
const DISTRIBUTION = path.join(ROOT, "dist/adapter/v1");
/** Raw Ed25519 public keys trusted by the SDK, by key ID */
const PRODUCTION_KEYS = { "prod-2027-01": "ebnt1zjaUwgD7rPysftE/RcR4Y6O3EzVJ/Wg22VcVYU=" };
const ENEMY_IDS = [4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 17, 20];
const UNKNOWN_HASH = "ab".repeat(32);

// MARK: Harness

const tests = [];
const skipped = [];
const test = (name, body) => tests.push({ name, body });

const LANGUAGE_GLOBALS = new Set(
  `globalThis Object Function Array Number parseFloat parseInt Infinity NaN undefined Boolean String Symbol Date Promise
   RegExp Error AggregateError EvalError RangeError ReferenceError SyntaxError TypeError URIError JSON Math ArrayBuffer
   DataView Map BigInt Set WeakMap WeakSet WeakRef FinalizationRegistry Proxy Reflect Uint8Array Int8Array Uint16Array
   Int16Array Uint32Array Int32Array Float32Array Float64Array Uint8ClampedArray BigUint64Array BigInt64Array
   decodeURI decodeURIComponent encodeURI encodeURIComponent escape unescape eval isFinite isNaN`.split(/\s+/)
);

/** A fresh context with everything outside the ECMAScript language removed. */
function makeContext() {
  const context = vm.createContext({});
  const names = vm.runInContext("Object.getOwnPropertyNames(globalThis)", context);
  for (const name of names.filter((item) => !LANGUAGE_GLOBALS.has(item))) {
    vm.runInContext(`delete globalThis[${JSON.stringify(name)}]`, context);
  }
  return context;
}

function loadAdapter(setup = "") {
  const context = makeContext();
  vm.runInContext(SOURCE, context);
  vm.runInContext(setup, context);
  return {
    context,
    evaluate: (code) => vm.runInContext(code, context),
    run(route, input, budgetMs) {
      const text = typeof input === "string" ? input : JSON.stringify(input);
      // Strings only, like the Swift bridge
      const args = [route, text].map((value) => JSON.stringify(value)).join(",");
      const budget = budgetMs === undefined ? "" : `,${budgetMs}`;
      return JSON.parse(vm.runInContext(`SplatNet3Adapter.transform(${args}${budget})`, context));
    },
  };
}

const adapter = loadAdapter();
const golden = (name) => JSON.parse(readFileSync(path.join(RESOURCES, `Golden/${name}.json`), "utf8"));
const b64 = (text) => Buffer.from(text, "utf8").toString("base64");
const md5 = (text) => createHash("md5").update(text, "utf8").digest("hex");

function expectError(code, action) {
  let message = null;
  try {
    action();
  } catch (error) {
    message = error.message;
  }
  assert.equal(message, `ADAPTER_ERR:${code}`);
}

/** Runs a golden fixture after `edit` has changed it. */
function runEdited(route, edit, target = adapter) {
  const input = golden(route);
  edit(input);
  return target.run(route, input);
}

const firstDetail = (input) => input.histories[0].results[0].data.coopHistoryDetail;
const runDetail = (edit, target) =>
  runEdited("results", (input) => edit(firstDetail(input)), target).histories[0].results[0];
const expectDetailError = (code, edit) => expectError(code, () => runDetail(edit));
const imageOf = (hash) => ({ image: { url: `https://example.com/weapon_illust/${hash}_0.png` } });

// MARK: Runtime contract

test("exposes only the frozen adapter object and needs no host globals", () => {
  const names = [...adapter.evaluate("Object.getOwnPropertyNames(globalThis)")];
  const extra = names.filter((name) => !LANGUAGE_GLOBALS.has(name));
  assert.deepEqual(extra, ["SplatNet3Adapter"]);
  for (const name of ["atob", "btoa", "TextDecoder", "URL", "Buffer", "crypto", "console", "fetch", "setTimeout"]) {
    assert.equal(adapter.evaluate(`typeof ${name}`), "undefined", name);
  }
  assert.equal(adapter.evaluate("Object.isFrozen(SplatNet3Adapter)"), true);
  assert.equal(adapter.evaluate("SplatNet3Adapter.schemaVersion"), 1);
  assert.equal(adapter.evaluate("SplatNet3Adapter.adapterVersion"), "1.0.0");
  assert.equal(adapter.evaluate("typeof SplatNet3Adapter.transform"), "function");
  assert.ok(Buffer.byteLength(SOURCE) <= 262_144);
});

test("source never names a host global", () => {
  const code = SOURCE.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|\s)\/\/.*$/gm, "$1");
  const banned =
    /\b(atob|btoa|TextDecoder|TextEncoder|URL|Buffer|crypto|console|fetch|setTimeout|setInterval|require|import|export|process|window|self|eval)\b(?!\w)/g;
  assert.deepEqual(code.match(banned) ?? [], []);
});

test("metadata lists the SDK's own query hashes", () => {
  const { queryHashes } = JSON.parse(adapter.evaluate("SplatNet3Adapter.metadata()"));
  const swift = readFileSync(path.join(ROOT, "Sources/Firebolt/Enums/SHA256Hash.swift"), "utf8");
  const names = ["CoopRecordQuery", "CoopHistoryQuery", "CoopHistoryDetailQuery", "WeaponRecordQuery"];
  assert.deepEqual(Object.keys(queryHashes), names);
  for (const name of names) {
    assert.equal(queryHashes[name], new RegExp(`case ${name} = "([0-9a-f]{64})"`).exec(swift)[1], name);
  }
});

// MARK: Golden fixtures

test("golden records", () => {
  const empty = { startTime: null, endTime: null, goldenIkuraNum: null, rank: null, trophy: null };
  assert.deepEqual(adapter.run("records", golden("records")), {
    stageRecords: [
      { stageId: 1, grade: 8, gradePoint: 400, ...empty },
      {
        stageId: 106,
        grade: 8,
        gradePoint: 300,
        startTime: "2026-12-05T00:00:00.000Z",
        endTime: "2026-12-07T00:00:00.000Z",
        goldenIkuraNum: 140,
        rank: 20,
        trophy: "SILVER",
      },
    ],
    enemyRecords: [
      { enemyId: 4, count: 120 },
      { enemyId: 20, count: 30 },
      { enemyId: 23, count: 10 },
    ],
  });
});

test("golden histories: timed and private schedules, empty groups skipped", () => {
  const { histories } = adapter.run("histories", golden("histories"));
  assert.equal(histories.length, 2);
  const [timed, secret] = histories;
  assert.deepEqual(timed.schedule, {
    id: md5("2027-01-01T16:00:00.000Z:2027-01-03T08:00:00.000Z"),
    startTime: "2027-01-01T16:00:00.000Z",
    endTime: "2027-01-03T08:00:00.000Z",
    mode: "REGULAR",
    rule: "REGULAR",
    stageId: 1,
    bossId: null,
    weaponList: [0, 1010, 2010, 8000],
    rareWeapons: [],
  });
  assert.equal(secret.schedule.id, md5("PRIVATE_SCENARIO-REGULAR-7-0,1010,2010,8000"));
  assert.equal(secret.schedule.startTime, null);
  assert.deepEqual(timed.results[0], {
    nplnUserId: "goldenuser0000000001",
    playTime: "2027-01-02T03:04:05.000Z",
    uuid: "00000000-0000-4000-8000-000000000001",
  });
});

test("golden results use the same schedules and IDs as golden histories", () => {
  const histories = adapter.run("histories", golden("histories")).histories;
  const results = adapter.run("results", golden("results")).histories;
  assert.deepEqual(
    results.map(({ schedule }) => schedule),
    histories.map(({ schedule }) => schedule)
  );
  assert.deepEqual(
    results.map((history) => history.results.map(({ id }) => id)),
    histories.map((history) => history.results)
  );
});

test("golden results field mapping", () => {
  const result = adapter.run("results", golden("results")).histories[0].results[0];
  const key = `${Date.UTC(2027, 0, 2, 3, 4, 5) / 1000}-00000000-0000-4000-8000-000000000001`;
  const { myResult, otherResults, waveDetails, schedule, ...rest } = result;
  assert.deepEqual(rest, {
    id: {
      nplnUserId: "goldenuser0000000001",
      playTime: "2027-01-02T03:04:05.000Z",
      uuid: "00000000-0000-4000-8000-000000000001",
    },
    hash: md5(key),
    playTime: "2027-01-02T03:04:05.000Z",
    dangerRate: 2.35,
    scenarioCode: null,
    ikuraNum: 3000,
    goldenIkuraNum: 79,
    goldenIkuraAssistNum: 6,
    scale: [3, 2, 1],
    bossCounts: [5, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 2, 0, 1],
    bossKillCounts: [4, 0, 0, 0, 0, 3, 0, 0, 0, 0, 0, 1, 0, 1],
    jobResult: { isClear: true, failureWave: null, bossId: 23, isBossDefeated: true },
  });
  assert.deepEqual(schedule, golden("results").histories[0].schedule);
  assert.deepEqual(myResult, {
    hash: md5(`${key}-goldenuser0000000001`),
    nplnUserId: "goldenuser0000000001",
    isMyself: true,
    name: "Player 1",
    byname: "Golden Tester",
    nameId: "0001",
    species: "INKLING",
    uniform: 1,
    nameplate: { badges: [5_000_000, null, null], background: { id: 1, textColor: { r: 1, g: 1, b: 1, a: 1 } } },
    weaponList: [0, 1010, 2010, 8000],
    specialId: 20_006,
    specialCounts: [1, 0, 1, 0],
    ikuraNum: 900,
    goldenIkuraNum: 20,
    goldenIkuraAssistNum: 1,
    helpCount: 2,
    deadCount: 1,
    bossKillCountsTotal: 6,
    bossKillCounts: [2, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 1],
    gradeId: 8,
    gradePoint: 400,
    smellMeter: 3,
    jobBonus: 50,
    jobScore: 100,
    kumaPoint: 300,
    jobRate: 2.5,
  });
  assert.equal(otherResults.length, 3);
  for (const member of otherResults) {
    assert.equal(member.isMyself, false);
    assert.equal(member.hash, md5(`${key}-${member.nplnUserId}`));
    assert.deepEqual(member.bossKillCounts, Array(14).fill(null));
    for (const field of ["gradeId", "gradePoint", "smellMeter", "jobBonus", "jobScore", "kumaPoint", "jobRate"]) {
      assert.equal(member[field], null, field);
    }
  }
  assert.deepEqual(waveDetails[1], {
    id: 2,
    hash: md5(`${key}-2`),
    waterLevel: 0,
    eventType: 5,
    quotaNum: 22,
    goldenIkuraNum: 24,
    goldenIkuraPopNum: 45,
    isClear: true,
  });
  assert.equal(waveDetails[3].quotaNum, null);
  assert.equal(waveDetails[3].goldenIkuraNum, null);
});

test("golden results satisfy the Swift validator's rules", () => {
  const seen = new Set();
  for (const { schedule, results } of adapter.run("results", golden("results")).histories) {
    for (const result of results) {
      const key = `${Date.parse(result.playTime) / 1000}-${result.id.uuid}`;
      const members = [result.myResult, ...result.otherResults];
      assert.deepEqual(result.schedule, schedule);
      assert.equal(result.id.playTime, result.playTime);
      assert.equal(result.hash, md5(key));
      assert.ok(!seen.has(result.hash));
      seen.add(result.hash);
      assert.equal(result.scale.length, 3);
      assert.ok(result.bossCounts.length === 14 && result.bossKillCounts.length === 14);
      assert.equal(new Set(members.map(({ hash }) => hash)).size, members.length);
      assert.equal(new Set(result.waveDetails.map(({ id }) => id)).size, result.waveDetails.length);
      for (const member of members) {
        assert.equal(member.hash, md5(`${key}-${member.nplnUserId}`));
        assert.equal(member.bossKillCounts.length, 14);
        assert.equal(member.specialCounts.length, result.waveDetails.length);
      }
      for (const wave of result.waveDetails) {
        assert.equal(wave.hash, md5(`${key}-${wave.id}`));
      }
    }
  }
  assert.equal(seen.size, 3);
});

test("golden weapon_records is an empty object", () => {
  assert.deepEqual(adapter.run("weapon_records", golden("weapon_records")), {});
});

// MARK: Results edge cases

test("bossResult true, false and null", () => {
  const { histories } = adapter.run("results", golden("results"));
  const [won, failedWave] = histories[0].results;
  const [lostToBoss] = histories[1].results;
  assert.deepEqual(won.waveDetails.map((wave) => wave.isClear), [true, true, true, true]);
  assert.deepEqual(failedWave.jobResult, { isClear: false, failureWave: 2, bossId: null, isBossDefeated: null });
  assert.deepEqual(failedWave.waveDetails.map((wave) => wave.isClear), [true, false]);
  assert.deepEqual(failedWave.scale, [null, null, null]);
  assert.deepEqual(lostToBoss.jobResult, { isClear: true, failureWave: null, bossId: 30, isBossDefeated: false });
  assert.deepEqual(lostToBoss.waveDetails.map((wave) => wave.isClear), [true, true, true, false]);
});

test("private results: no special weapon, no grade", () => {
  const [result] = adapter.run("results", golden("results")).histories[1].results;
  assert.equal(result.otherResults[2].specialId, null);
  assert.deepEqual(result.otherResults[2].specialCounts, [0, 0, 0, 0]);
  assert.equal(result.myResult.gradeId, null);
  assert.equal(result.myResult.jobRate, null);
  assert.equal(result.scenarioCode, "SAAAAAAAAAAAAAAA");
});

test("resultWave -1 (disconnected) clears no wave", () => {
  const result = runDetail((detail) => {
    detail.resultWave = -1;
    detail.bossResult = null;
  });
  assert.deepEqual(result.jobResult, { isClear: false, failureWave: -1, bossId: null, isBossDefeated: null });
  assert.ok(result.waveDetails.every((wave) => !wave.isClear));
});

test("hasDefeatBoss must be a boolean", () => {
  for (const value of [null, 0, 1, "true", undefined, {}]) {
    expectDetailError("INVALID_SCHEMA", (detail) => {
      detail.bossResult.hasDefeatBoss = value;
    });
  }
});

test("special weapon falls back to its encoded ID", () => {
  const result = runDetail((detail) => {
    detail.myResult.specialWeapon = { id: b64("SpecialWeapon-20006") };
  });
  assert.equal(result.myResult.specialId, 20_006);
});

test("boss arrays follow ascending enemy IDs", () => {
  const result = runDetail((detail) => {
    detail.enemyResults = [...ENEMY_IDS, 23].reverse().map((id) => ({
      enemy: { id: b64(`CoopEnemy-${id}`) },
      popCount: id + 100,
      teamDefeatCount: id + 50,
      defeatCount: id,
    }));
  });
  assert.deepEqual(result.bossCounts, ENEMY_IDS.map((id) => id + 100));
  assert.deepEqual(result.bossKillCounts, ENEMY_IDS.map((id) => id + 50));
  assert.deepEqual(result.myResult.bossKillCounts, ENEMY_IDS);
});

test("player and detail IDs must belong to the same result", () => {
  const player = (time, uuid) => b64(`CoopPlayer-u-goldenuser0000000001:${time}_${uuid}:u-goldenuser0000000001`);
  const edit = (id) => (detail) => {
    detail.myResult.player.id = id;
  };
  expectDetailError("INVALID_ID", edit(player("20270102T030406", "00000000-0000-4000-8000-000000000001")));
  expectDetailError("INVALID_ID", edit(player("20270102T030405", "00000000-0000-4000-8000-000000000009")));
  expectDetailError("INVALID_ID", edit(b64("CoopPlayer-u-x")));
});

test("malformed IDs", () => {
  const prefix = "CoopHistoryDetail-u-goldenuser0000000001";
  const uuid = "00000000-0000-4000-8000-000000000001";
  const edit = (id) => (detail) => {
    detail.id = id;
  };
  for (const id of ["", "A", "AAAAA", "AA AA", "AAA=A", "A===", "AAA==", "////", "7aCA", "wIA=", null, 7]) {
    expectDetailError("INVALID_ID", edit(id));
  }
  expectDetailError("INVALID_ID", edit(b64(`${prefix}:20270102T030405_${"-".repeat(36)}`)));
  expectDetailError("INVALID_DATE", edit(b64(`${prefix}:20270230T030405_${uuid}`)));
  expectDetailError("INVALID_DATE", edit(b64(`${prefix}:20270102T240000_${uuid}`)));
});

test("Base64URL and missing padding are accepted", () => {
  const standard = runDetail(() => {});
  const urlSafe = runDetail((detail) => {
    for (const owner of [detail, detail.myResult.player, detail.myResult.player.uniform]) {
      owner.id = owner.id.replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
    }
  });
  assert.deepEqual(urlSafe, standard);
});

test("counts must be non-negative integers", () => {
  const edits = [
    (detail, value) => (detail.myResult.deliverCount = value),
    (detail, value) => (detail.waveResults[0].goldenPopCount = value),
    (detail, value) => (detail.enemyResults[0].popCount = value),
    (detail, value) => (detail.scale.gold = value),
  ];
  for (const edit of edits) {
    for (const value of [-1, 1.5, "1", true]) {
      expectDetailError("INVALID_SCHEMA", (detail) => edit(detail, value));
    }
  }
  expectDetailError("INVALID_SCHEMA", (detail) => (detail.dangerRate = -0.1));
  expectDetailError("INVALID_SCHEMA", (detail) => (detail.dangerRate = null));
  expectDetailError("INVALID_SCHEMA", (detail) => (detail.waveResults[0].waveNumber = 0));
});

// MARK: Schedules

test("schedule ID matches the live /v3/schedules formula and keeps a given ID", () => {
  const { histories } = runEdited("histories", (input) => {
    const [group] = input.data.coopResult.historyGroups.nodes;
    group.startTime = "2027-01-08T16:00:00Z";
    group.endTime = "2027-01-10T17:00:00+09:00";
  });
  assert.equal(histories[0].schedule.endTime, "2027-01-10T08:00:00.000Z");
  assert.equal(histories[0].schedule.id, "c41d565969c1bdf89e8eeb4bbb6511c6");

  const kept = runEdited("results", (input) => (input.histories[0].schedule.id = "given"));
  assert.equal(kept.histories[0].schedule.id, "given");
  const expected = golden("results").histories.map(({ schedule }) => schedule.id);
  const computed = runEdited("results", (input) => {
    input.histories[0].schedule.id = "";
    delete input.histories[1].schedule.id;
  });
  assert.deepEqual(computed.histories.map(({ schedule }) => schedule.id), expected);
});

test("legacy results.json vectors", () => {
  // results.json stores a 2024 schedule ID. The adapter must produce the live formula instead.
  const uuid = "06b30acf-9729-4bd5-96ad-3191dd266dee";
  const input = golden("results");
  input.histories.length = 1;
  input.histories[0].results.length = 1;
  Object.assign(input.histories[0].schedule, {
    id: "",
    startTime: "2024-04-06T16:00:00Z",
    endTime: "2024-04-08T08:00:00Z",
  });
  const detail = firstDetail(input);
  const rewrite = (id) =>
    b64(
      Buffer.from(id, "base64")
        .toString()
        .replace("20270102T030405", "20240406T175752")
        .replace("00000000-0000-4000-8000-000000000001", uuid)
    );
  detail.id = rewrite(detail.id);
  detail.playedTime = "2024-04-06T17:57:52Z";
  for (const { player } of [detail.myResult, ...detail.memberResults]) {
    player.id = rewrite(player.id);
  }
  const [history] = adapter.run("results", input).histories;
  assert.equal(history.schedule.id, "103c5441a163fd2b0320751f27c9c577");
  assert.equal(history.results[0].hash, "6d82e12ff59f3592fe5829fa3407d7c6");
  assert.equal(history.results[0].waveDetails[0].hash, "fcfa40cc4412c47f0577c9185436aad2");
});

// MARK: Dates

test("dates need a timezone and a real calendar day", () => {
  const withPlayedTime = (value) => (detail) => (detail.playedTime = value);
  for (const value of ["2027-01-02T03:04:05Z", "2027-01-02T03:04:05.000000000Z", "2027-01-02T12:04:05+09:00", null]) {
    assert.equal(runDetail(withPlayedTime(value)).playTime, "2027-01-02T03:04:05.000Z");
  }
  const invalid = [
    "2027-01-02T03:04:05",
    "2027-01-02",
    "2027-02-30T00:00:00Z",
    "2027-13-01T00:00:00Z",
    "2027-00-01T00:00:00Z",
    "2027-01-02T24:00:00Z",
    "2027-01-02T03:04:60Z",
    "2027-01-02T03:04:05+24:00",
    "2027-01-02T03:04:05+09:60",
    "2027-01-02T03:04:05+0900",
    "2027-01-02 03:04:05Z",
    "2027-01-02T03:04:05Z\n",
    "Sat, 02 Jan 2027 03:04:05 GMT",
    "0000-01-01T00:00:00+01:00",
    "",
    1798859045000,
    "2027-01-02T03:04:06Z", // valid, but not this result's play time
  ];
  for (const value of invalid) {
    expectDetailError("INVALID_DATE", withPlayedTime(value));
  }
});

// MARK: Text

test("unpaired surrogates become U+FFFD", () => {
  const cases = [
    ["a\ud83db", "a\ufffdb"],
    ["\udc00", "\ufffd"],
    ["x\ud83d", "x\ufffd"],
    ["\ud83d\ud83d\ude00", "\ufffd\u{1f600}"],
    ["\u{1f991}いくら", "\u{1f991}いくら"],
  ];
  for (const [input, expected] of cases) {
    const { myResult, scenarioCode } = runDetail((detail) => {
      detail.myResult.player.name = input;
      detail.myResult.player.byname = input;
      detail.scenarioCode = input;
    });
    assert.deepEqual([myResult.name, myResult.byname, scenarioCode], [expected, expected, expected]);
  }
});

test("MD5 and UTF-8 match node:crypto for every padding length", () => {
  // A private schedule's mode is hashed verbatim, which exposes the internal MD5
  const hash = (mode) =>
    runEdited("histories", (input) => {
      const { nodes } = input.data.coopResult.historyGroups;
      nodes[2].mode = mode;
    }).histories[1].schedule.id;
  const suffix = "-REGULAR-7-0,1010,2010,8000";
  for (let length = 1; length <= 130; length += 1) {
    const mode = "x".repeat(length);
    assert.equal(hash(mode), md5(mode + suffix), `length ${length}`);
  }
  for (const mode of ["é", "いくら", "\u{1f991}", "\u07ff\u0800\uffff\u{10ffff}"]) {
    assert.equal(hash(mode), md5(mode + suffix));
  }
  assert.equal(hash("\ud800"), md5(`\ufffd${suffix}`));
});

// MARK: Weapons

test("all 74 weapons match WeaponInfoMain.swift", () => {
  const swift = readFileSync(path.join(ROOT, "Sources/Thunder/Enums/WeaponInfoMain.swift"), "utf8");
  const hashes = [...swift.matchAll(/case \.(\w+):\s*return "([0-9a-f]{64})"/g)];
  const ids = new Map(
    [...swift.matchAll(/case \.(\w+):\s*(?:return )?(-?[\d_]+)\n/g)].map((m) => [m[1], Number(m[2].replaceAll("_", ""))])
  );
  assert.equal(hashes.length, 74);
  for (const [, name, hash] of hashes) {
    const { myResult } = runDetail((detail) => (detail.myResult.weapons = [imageOf(hash)]));
    assert.deepEqual(myResult.weaponList, [ids.get(name)], name);
  }
});

test("unknown weapons throw with their hash", () => {
  const code = `UNKNOWN_WEAPON:${UNKNOWN_HASH}`;
  expectDetailError(code, (detail) => (detail.memberResults[1].weapons[0] = imageOf(UNKNOWN_HASH)));
  expectError(code, () =>
    runEdited("histories", (input) => {
      input.data.coopResult.historyGroups.nodes[0].historyDetails.nodes[0].weapons[3] = imageOf(UNKNOWN_HASH);
    })
  );
});

test("malformed weapon images are schema errors, not Dummy", () => {
  for (const weapon of [null, {}, { image: null }, { image: { url: 1 } }, imageOf("abc"), imageOf("AB".repeat(32))]) {
    expectDetailError("INVALID_SCHEMA", (detail) => (detail.myResult.weapons = [weapon]));
  }
});

// MARK: GraphQL errors

test("GraphQL errors reject the payload even when data is present", () => {
  for (const route of ["records", "histories", "weapon_records"]) {
    const withErrors = (errors) => () => runEdited(route, (input) => (input.errors = errors));
    expectError("GRAPHQL_ERROR", withErrors([{ message: "secret player name" }]));
    expectError("GRAPHQL_ERROR", withErrors([null]));
    expectError("GRAPHQL_PERSISTED_QUERY_NOT_FOUND", withErrors([{ message: "PersistedQueryNotFound" }]));
    expectError(
      "GRAPHQL_PERSISTED_QUERY_NOT_FOUND",
      withErrors([{ message: "other" }, { extensions: { code: "PERSISTED_QUERY_NOT_FOUND" } }])
    );
    assert.doesNotThrow(withErrors([]));
    expectError("GRAPHQL_PERSISTED_QUERY_NOT_FOUND", () =>
      adapter.run(route, { errors: [{ message: "PersistedQueryNotFound" }], data: null })
    );
  }
});

test("GraphQL errors in a nested detail reject the batch", () => {
  const withErrors = (errors) => () =>
    runEdited("results", (input) => (input.histories[1].results[0].errors = errors));
  expectError("GRAPHQL_ERROR", withErrors([{ message: "partial" }]));
  expectError("GRAPHQL_PERSISTED_QUERY_NOT_FOUND", withErrors([{ message: "PersistedQueryNotFound" }]));
});

// MARK: Invalid input

test("invalid input and unknown routes", () => {
  for (const text of ["", "{", "null", "[]", "1", '"text"']) {
    for (const route of ["records", "histories", "results", "weapon_records"]) {
      expectError("INVALID_INPUT", () => adapter.run(route, text));
    }
  }
  expectError("INVALID_INPUT", () => adapter.evaluate('SplatNet3Adapter.transform("records", undefined)'));
  for (const route of ["", "schedules", "constructor", "__proto__"]) {
    expectError("UNKNOWN_ROUTE", () => adapter.run(route, "{}"));
  }
});

test("missing data is a schema error", () => {
  for (const route of ["records", "histories", "weapon_records"]) {
    for (const input of [{}, { data: null }, { data: {} }, { data: [] }]) {
      expectError("INVALID_SCHEMA", () => adapter.run(route, input));
    }
  }
  expectError("INVALID_SCHEMA", () => adapter.run("results", {}));
  expectError("INVALID_SCHEMA", () => adapter.run("results", { histories: [{ results: [] }] }));
  expectError("INVALID_SCHEMA", () =>
    runEdited("records", (input) => delete input.data.coopRecord.bigRunRecord)
  );
});

test("players without Big Run history", () => {
  const { stageRecords } = runEdited("records", (input) => (input.data.coopRecord.bigRunRecord = null));
  assert.equal(stageRecords.length, 1);
});

test("removing any result field fails with a fixed code or is optional", () => {
  // Guards against engine errors, which may quote payload data, escaping the adapter
  const visit = (value, trail, found) => {
    if (value !== null && typeof value === "object") {
      for (const key of Object.keys(value)) {
        found.push([...trail, key]);
        visit(value[key], [...trail, key], found);
      }
    }
    return found;
  };
  for (const route of ["records", "histories", "results", "weapon_records"]) {
    for (const trail of visit(golden(route), [], [])) {
      for (const replacement of [undefined, null, 1.5, "secret", [], {}]) {
        const input = golden(route);
        const parent = trail.slice(0, -1).reduce((node, key) => node[key], input);
        parent[trail.at(-1)] = replacement;
        try {
          adapter.run(route, input);
        } catch (error) {
          assert.match(error.message, /^ADAPTER_ERR:(INVALID_(INPUT|DATE|ID|SCHEMA))$/, trail.join("."));
        }
      }
    }
  }
});

// MARK: Limits and deadline

test("collection limits", () => {
  const limits = [
    [(detail) => detail.waveResults, 10],
    [(detail) => detail.memberResults, 8],
    [(detail) => detail.enemyResults, 64],
    [(detail) => detail.myResult.weapons, 16],
    [(detail) => detail.myResult.player.nameplate.badges, 16],
  ];
  const resize = (list, count) => {
    const [item] = list;
    list.splice(0, list.length, ...Array(count).fill(item));
  };
  for (const [select, limit] of limits) {
    assert.doesNotThrow(() => runDetail((detail) => resize(select(detail), limit)));
    expectDetailError("LIMIT_EXCEEDED", (detail) => resize(select(detail), limit + 1));
  }

  const records = [
    [(record) => record.stageHighestRecords, 1000],
    [(record) => record.bigRunRecord.records.edges, 1000],
    [(record) => record.defeatEnemyRecords, 256],
  ];
  for (const [select, limit] of records) {
    const run = (count) => () => runEdited("records", (input) => resize(select(input.data.coopRecord), count));
    assert.doesNotThrow(run(limit));
    expectError("LIMIT_EXCEEDED", run(limit + 1));
  }

  const groups = (input) => input.data.coopResult.historyGroups.nodes;
  expectError("LIMIT_EXCEEDED", () => runEdited("histories", (input) => resize(groups(input), 1001)));
  expectError("LIMIT_EXCEEDED", () =>
    runEdited("histories", (input) => resize(groups(input)[0].historyDetails.nodes, 501))
  );
});

test("batch limits: 500 results per schedule and 1000 in total", () => {
  const batch = (...counts) => {
    const [history] = golden("results").histories;
    const text = JSON.stringify(history.results[0]);
    const schedule = JSON.stringify(history.schedule);
    const histories = counts.map(
      (count) => `{"schedule":${schedule},"results":[${Array(count).fill(text).join(",")}]}`
    );
    return `{"histories":[${histories.join(",")}]}`;
  };
  assert.equal(adapter.run("results", batch(500, 500)).histories[1].results.length, 500);
  expectError("LIMIT_EXCEEDED", () => adapter.run("results", batch(501)));
  expectError("LIMIT_EXCEEDED", () => adapter.run("results", batch(500, 500, 1)));
});

test("cooperative deadline stops every looping route", () => {
  for (const route of ["records", "histories", "results"]) {
    // The clock starts moving only after parsing, so the loops themselves must notice
    const slow = loadAdapter("let calls = 0; Date.now = () => (++calls <= 2 ? 0 : 60000);");
    expectError("DEADLINE_EXCEEDED", () => slow.run(route, golden(route)));
    assert.equal(slow.evaluate("calls"), 3, route);
  }
});

test("budget defaults and clamping", () => {
  const cases = [
    ["records", undefined, 4000],
    ["results", undefined, 12_000],
    ["records", "null", 4000],
    ["records", "NaN", 4000],
    ["records", 1, 500],
    ["records", 5000, 5000],
    ["results", 99_999, 14_000],
  ];
  for (const [route, budget, expected] of cases) {
    const at = (elapsed) => loadAdapter(`let calls = 0; Date.now = () => (calls++ === 0 ? 0 : ${elapsed});`);
    assert.doesNotThrow(() => at(expected).run(route, golden(route), budget), `${route} ${budget}`);
    expectError("DEADLINE_EXCEEDED", () => at(expected + 1).run(route, golden(route), budget));
  }
});

// MARK: Signing

const VECTOR = {
  seed: "9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
  publicKey: "11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo=",
  script: "globalThis.SplatNet3Adapter = Object.freeze({});\n",
  manifest: {
    manifestVersion: 1,
    keyId: "k1",
    publishedAt: "2027-01-02T00:00:00Z",
    schemaVersion: 1,
    version: "1.1.0",
    minSDKVersion: "1.0.0",
    scriptSHA256: "168fb433615c1e36afe94f00da848a9dde74f635d2eca08dad2e3421df95829b",
    scriptSize: 49,
    scriptURL: "https://api.splatnet3.com/v3/adapter/v1/1.1.0/splatnet3-adapter.js",
    signature: "MWtihy3VhzZsoLHZH3ccJlRrN1/1Yp6lRC7LQx6WHiWKR5iSxAJpFbNiuA5XT2vKE3c5N0oC/GkNQHhzyMRUCQ==",
  },
};

function signVector(overrides = {}) {
  const { keyId, publishedAt, version, minSDKVersion, scriptURL } = VECTOR.manifest;
  const script = Buffer.from(VECTOR.script);
  const seed = parseSeed(VECTOR.seed);
  return signManifest({ script, seed, keyId, publishedAt, version, minSDKVersion, scriptURL, ...overrides });
}

test("signing reproduces the cross-language Ed25519 vector", () => {
  assert.equal(rawPublicKey(parseSeed(VECTOR.seed)).toString("base64"), VECTOR.publicKey);
  assert.deepEqual(signVector(), VECTOR.manifest);
  assert.ok(canonicalPayload(VECTOR.manifest).endsWith(`scriptURL=${VECTOR.manifest.scriptURL}\n`));
});

test("verification rejects any changed field or script", () => {
  const key = Buffer.from(VECTOR.publicKey, "base64");
  const script = Buffer.from(VECTOR.script);
  assert.equal(verifyManifest(VECTOR.manifest, script, key), true);
  assert.equal(verifyManifest(VECTOR.manifest, Buffer.from(VECTOR.script.replace("{}", "[]")), key), false);
  for (const field of Object.keys(VECTOR.manifest).filter((name) => name !== "signature")) {
    const value = VECTOR.manifest[field];
    const changed = { ...VECTOR.manifest, [field]: typeof value === "number" ? value + 1 : `${value}0` };
    assert.equal(verifyManifest(changed, script, key), false, field);
  }
});

test("signing rejects unsafe fields", () => {
  const invalid = [
    { version: "1.1" },
    { version: "01.1.0" },
    { minSDKVersion: "latest" },
    { keyId: "k1\nversion=9.9.9" },
    { publishedAt: "2027-02-30T00:00:00Z" },
    { publishedAt: "2027-01-02" },
    { scriptURL: "http://api.splatnet3.com/a.js" },
    { scriptURL: "https://user@api.splatnet3.com/a.js" },
    { scriptURL: "https://api.splatnet3.com/a.js#x" },
    { script: Buffer.alloc(262_145, 0x20) },
    { script: Buffer.from([0xff]) },
    { script: Buffer.alloc(0) },
  ];
  for (const overrides of invalid) {
    assert.throws(() => signVector(overrides), undefined, Object.keys(overrides)[0]);
  }
});

test("signing CLI", () => {
  const directory = mkdtempSync(path.join(tmpdir(), "sign-adapter-"));
  try {
    const script = path.join(directory, "script.js");
    writeFileSync(script, VECTOR.script);
    const { manifest } = VECTOR;
    const cli = (args, seed = VECTOR.seed) =>
      spawnSync(process.execPath, [path.join(ROOT, "scripts/sign-adapter.mjs"), ...args], {
        encoding: "utf8",
        env: { PATH: process.env.PATH, ...(seed === null ? {} : { THUNDER_ADAPTER_SIGNING_SEED: seed }) },
      });
    const common = ["--key-id", "k1", "--script-url", manifest.scriptURL, "--published-at", manifest.publishedAt];
    const vector = cli([...common, "--version", "1.1.0", "--script", script, "--skip-script-check"]);
    assert.equal(vector.status, 0, vector.stderr);
    assert.deepEqual(JSON.parse(vector.stdout), manifest);

    assert.equal(cli([...common, "--version", "1.0.0"]).status, 0);
    const mismatch = cli([...common, "--version", "1.1.0"]);
    assert.equal(mismatch.status, 1);
    assert.match(mismatch.stderr, /adapterVersion/);
    const noSeed = cli([...common, "--version", "1.0.0"], null);
    assert.equal(noSeed.status, 1);
    assert.match(noSeed.stderr, /THUNDER_ADAPTER_SIGNING_SEED/);
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
});

// MARK: Signed distribution

test("the distributed script is byte-identical to the bundled one", () => {
  const bundled = readFileSync(path.join(RESOURCES, "splatnet3-adapter.js"));
  const distributed = readFileSync(path.join(DISTRIBUTION, "splatnet3-adapter.js"));
  assert.ok(bundled.equals(distributed), "Run: bun scripts/build-adapter.mjs");
});

test("the distributed manifest is signed by the production key", () => {
  const manifest = JSON.parse(readFileSync(path.join(DISTRIBUTION, "manifest.json"), "utf8"));
  const script = readFileSync(path.join(DISTRIBUTION, "splatnet3-adapter.js"));
  assert.ok(Object.hasOwn(PRODUCTION_KEYS, manifest.keyId), `Unknown key ID ${manifest.keyId}`);
  const key = Buffer.from(PRODUCTION_KEYS[manifest.keyId], "base64");
  assert.equal(verifyManifest(manifest, script, key), true, "Sign it again with scripts/sign-adapter.mjs");
  assert.equal(manifest.manifestVersion, 1);
  assert.equal(manifest.schemaVersion, adapter.evaluate("SplatNet3Adapter.schemaVersion"));
  assert.equal(manifest.version, adapter.evaluate("SplatNet3Adapter.adapterVersion"));
  assert.equal(
    manifest.scriptURL,
    "https://raw.githubusercontent.com/av5ja/av5ja_thunder_sdk/master/dist/adapter/v1/splatnet3-adapter.js"
  );
});

// MARK: Parity with real captures (optional)

/** `expected` holds the old API's output, whose ID fields used other formats. */
function assertParity(actual, expected, label) {
  const pick = (object, ignored) =>
    Object.fromEntries(Object.entries(object).filter(([key]) => !ignored.includes(key)).sort(([a], [b]) => (a < b ? -1 : 1)));
  const ids = ["id", "hash", "uuid", "waveId", "bossResults", "schedule", "myResult", "otherResults", "waveDetails", "jobResult"];
  assert.deepEqual(pick(actual, ids), pick(expected, ids), label);
  // The old API turned a lost king fight into null. The adapter keeps false on purpose.
  const { isBossDefeated, ...job } = actual.jobResult;
  const { isBossDefeated: expectedDefeat, ...expectedJob } = expected.jobResult;
  assert.deepEqual(job, expectedJob, label);
  assert.equal(isBossDefeated || null, expectedDefeat, label);
  const members = [actual.myResult, ...actual.otherResults];
  const expectedMembers = [expected.myResult, ...expected.otherResults];
  assert.deepEqual(members.map((m) => pick(m, ids)), expectedMembers.map((m) => pick(m, ids)), label);
  assert.deepEqual(actual.waveDetails.map((w) => pick(w, ids)), expected.waveDetails.map((w) => pick(w, ids)), label);
}

const fixtures = process.env.THUNDER_API_FIXTURES;
if (fixtures) {
  const read = (file) => JSON.parse(readFileSync(path.join(fixtures, file), "utf8"));
  const files = (directory) => readdirSync(path.join(fixtures, directory, "input")).filter((f) => f.endsWith(".json"));

  test("parity: records", () => {
    for (const file of files("records")) {
      assert.deepEqual(adapter.run("records", read(`records/input/${file}`)), read(`records/output/${file}`), file);
    }
  });

  test("parity: histories", () => {
    for (const file of files("histories")) {
      const { histories } = adapter.run("histories", read(`histories/input/${file}`));
      const expected = read(`histories/output/${file}`).histories;
      assert.equal(histories.length, expected.length, file);
      histories.forEach((history, index) => {
        const { bossId, ...schedule } = history.schedule;
        const { bossId: expectedBoss, ...expectedSchedule } = expected[index].schedule;
        assert.equal(bossId, expectedBoss ?? null, file);
        assert.deepEqual(schedule, expectedSchedule, file);
        assert.deepEqual(history.results, expected[index].results.map(({ type, ...id }) => id), file);
      });
    }
  });

  test("parity: history details", () => {
    const schedule = golden("results").histories[0].schedule;
    for (const file of files("history_details")) {
      const input = { histories: [{ schedule, results: [read(`history_details/input/${file}`)] }] };
      const [result] = adapter.run("results", input).histories[0].results;
      assertParity(result, read(`history_details/output/${file}`), file);
    }
  });

  test("parity: results batches", () => {
    for (const file of files("results")) {
      const { histories } = adapter.run("results", read(`results/input/${file}`));
      const expected = read(`results/output/${file}`).histories;
      assert.equal(histories.length, expected.length, file);
      histories.forEach((history, index) => {
        assert.equal(history.schedule.id, expected[index].schedule.id, file);
        assert.equal(history.results.length, expected[index].results.length, file);
        history.results.forEach((result, n) => assertParity(result, expected[index].results[n], `${file} ${index}/${n}`));
      });
    }
  });

  test("parity: weapon records", () => {
    for (const file of files("weapon_records")) {
      assert.deepEqual(adapter.run("weapon_records", read(`weapon_records/input/${file}`)), {}, file);
    }
  });
} else {
  skipped.push("parity with real captures (set THUNDER_API_FIXTURES)");
}

if (fixtures && process.env.THUNDER_APP_RESULTS) {
  test("parity: app results.json hashes", () => {
    const expected = JSON.parse(readFileSync(process.env.THUNDER_APP_RESULTS, "utf8"));
    const input = JSON.parse(readFileSync(path.join(fixtures, "results/input/01.json"), "utf8"));
    const result = adapter
      .run("results", input)
      .histories.flatMap((history) => history.results)
      .find(({ id }) => id.uuid === expected.uuid);
    assertParity(result, expected, "results.json");
    const hashes = (value) =>
      [value, value.myResult, ...value.otherResults, ...value.waveDetails].map(({ hash }) => hash);
    assert.deepEqual(hashes(result), hashes(expected));
  });
} else {
  skipped.push("parity with the app's results.json (also set THUNDER_APP_RESULTS)");
}

// MARK: Run

let failures = 0;
for (const { name, body } of tests) {
  try {
    body();
    console.log(`PASS ${name}`);
  } catch (error) {
    failures += 1;
    console.log(`FAIL ${name}\n${error.stack}`);
  }
}
for (const name of skipped) {
  console.log(`SKIP ${name}`);
}
console.log(`\n${tests.length - failures}/${tests.length} passed, ${skipped.length} skipped`);
process.exitCode = failures === 0 ? 0 : 1;
