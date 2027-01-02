import { decodeObjectId, decodeRawInt, md5Hex, parseDetailId, parsePlayerId } from "./crypto";
import { toAtomISO } from "./dates";
import {
  LIMITS,
  assertNoGraphQLErrors,
  checkDeadline,
  fail,
  isObject,
  optionalCount,
  requireArray,
  requireCount,
  requireInt,
  requireNonEmptyString,
  requireNonNegative,
  requireNumber,
  requireObject,
  sanitizeString,
} from "./errors";
import { normalizeSchedule } from "./histories";
import type {
  BossResult,
  CoopResult,
  EnemyCounts,
  EnemyMap,
  JsonObject,
  MemberResult,
  Nameplate,
  ResultContext,
  ResultsOutput,
  Schedule,
  WaveResult,
} from "./types";
import { extractWeaponIds } from "./weapons";

/** Regular Salmonids in ascending ID order. Kings (23, 24, 25, 30) are not part of the boss arrays. */
const ENEMY_IDS: readonly number[] = Object.freeze([4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 17, 20]);

function makeEnemyMap(enemyResults: unknown): EnemyMap {
  const map = new Map<number, EnemyCounts>();
  for (const item of requireArray(enemyResults, LIMITS.enemyResults)) {
    const result = requireObject(item);
    const id = decodeObjectId(result.enemy);
    if (!map.has(id)) {
      map.set(id, {
        popCount: requireCount(result.popCount),
        teamDefeatCount: requireCount(result.teamDefeatCount),
        defeatCount: requireCount(result.defeatCount),
      });
    }
  }
  return map;
}

function enemyCounts(enemyMap: EnemyMap, key: keyof EnemyCounts): number[] {
  return ENEMY_IDS.map((id) => enemyMap.get(id)?.[key] ?? 0);
}

function makeNameplate(value: unknown): Nameplate {
  const nameplate = requireObject(value);
  const background = requireObject(nameplate.background);
  const textColor = requireObject(background.textColor);
  return {
    badges: requireArray(nameplate.badges, LIMITS.badges).map((badge) =>
      badge == null ? null : decodeObjectId(badge)
    ),
    background: {
      id: decodeRawInt(background.id),
      textColor: {
        r: requireNumber(textColor.r),
        g: requireNumber(textColor.g),
        b: requireNumber(textColor.b),
        a: requireNumber(textColor.a),
      },
    },
  };
}

function specialWeaponId(value: unknown): number | null {
  if (value == null) {
    return null;
  }
  const special = requireObject(value);
  return typeof special.weaponId === "number"
    ? requireInt(special.weaponId, Number.MIN_SAFE_INTEGER)
    : decodeRawInt(special.id);
}

function makeMember(value: unknown, context: ResultContext, isMyself: boolean): MemberResult {
  const { detail, detailId, enemyMap, waveSpecials } = context;
  const result = requireObject(value);
  const player = requireObject(result.player);
  const nplnUserId = parsePlayerId(player.id, detailId);
  const specialId = specialWeaponId(result.specialWeapon);
  return {
    hash: md5Hex(`${detailId.unix}-${detailId.uuid}-${nplnUserId}`),
    nplnUserId,
    isMyself,
    name: sanitizeString(player.name),
    byname: sanitizeString(player.byname),
    nameId: sanitizeString(player.nameId),
    species: requireNonEmptyString(player.species),
    uniform: decodeObjectId(player.uniform),
    nameplate: makeNameplate(player.nameplate),
    weaponList: extractWeaponIds(result.weapons),
    specialId,
    specialCounts: waveSpecials.map((ids) =>
      specialId === null ? 0 : ids.filter((id) => id === specialId).length
    ),
    ikuraNum: requireCount(result.deliverCount),
    goldenIkuraNum: requireCount(result.goldenDeliverCount),
    goldenIkuraAssistNum: requireCount(result.goldenAssistCount),
    helpCount: requireCount(result.rescueCount),
    deadCount: requireCount(result.rescuedCount),
    bossKillCountsTotal: requireCount(result.defeatEnemyCount),
    bossKillCounts: isMyself ? enemyCounts(enemyMap, "defeatCount") : ENEMY_IDS.map(() => null),
    gradeId: isMyself && detail.afterGrade != null ? decodeObjectId(detail.afterGrade) : null,
    gradePoint: isMyself ? optionalCount(detail.afterGradePoint) : null,
    smellMeter: isMyself ? optionalCount(detail.smellMeter) : null,
    jobBonus: isMyself ? optionalCount(detail.jobBonus) : null,
    jobScore: isMyself ? optionalCount(detail.jobScore) : null,
    kumaPoint: isMyself ? optionalCount(detail.jobPoint) : null,
    jobRate: isMyself && detail.jobRate != null ? requireNonNegative(detail.jobRate) : null,
  };
}

function makeBossResult(value: unknown): BossResult | null {
  if (value == null) {
    return null;
  }
  const { hasDefeatBoss, boss } = requireObject(value);
  if (typeof hasDefeatBoss !== "boolean") {
    fail("INVALID_SCHEMA");
  }
  return { bossId: decodeObjectId(boss), isDefeated: hasDefeatBoss };
}

function makeWave(wave: JsonObject, context: ResultContext): WaveResult {
  const { detailId, resultWave, bossResult, waveCount } = context;
  const id = requireInt(wave.waveNumber, 1);
  let isClear: boolean;
  if (bossResult === null) {
    isClear = resultWave === 0 || id < resultWave;
  } else {
    isClear = id < waveCount || bossResult.isDefeated;
  }
  return {
    id,
    hash: md5Hex(`${detailId.unix}-${detailId.uuid}-${id}`),
    waterLevel: requireCount(wave.waterLevel),
    eventType: wave.eventWave == null ? 0 : decodeObjectId(wave.eventWave),
    quotaNum: optionalCount(wave.deliverNorm),
    goldenIkuraNum: optionalCount(wave.teamDeliverCount),
    goldenIkuraPopNum: requireCount(wave.goldenPopCount),
    isClear,
  };
}

function makeScale(value: unknown): (number | null)[] {
  if (value == null) {
    return [null, null, null];
  }
  const scale = requireObject(value);
  return [optionalCount(scale.bronze), optionalCount(scale.silver), optionalCount(scale.gold)];
}

function sumOf<K extends string>(items: readonly Record<K, number | null>[], key: K): number {
  return items.reduce((sum, item) => sum + (item[key] ?? 0), 0);
}

function makeResult(raw: unknown, schedule: Schedule): CoopResult {
  const detail = requireObject(assertNoGraphQLErrors(raw).coopHistoryDetail);
  const detailId = parseDetailId(detail.id);
  if (detail.playedTime != null && toAtomISO(detail.playedTime) !== detailId.playTime) {
    fail("INVALID_DATE");
  }
  const waves = requireArray(detail.waveResults, LIMITS.waveResults).map(requireObject);
  const context: ResultContext = {
    detail,
    detailId,
    enemyMap: makeEnemyMap(detail.enemyResults),
    bossResult: makeBossResult(detail.bossResult),
    // -1 when the shift ended without a result (disconnected)
    resultWave: requireInt(detail.resultWave, -1),
    waveCount: waves.length,
    waveSpecials: waves.map((wave) =>
      requireArray(wave.specialWeapons, LIMITS.waveSpecialWeapons).map(decodeObjectId)
    ),
  };
  const { bossResult, resultWave, enemyMap } = context;
  const myResult = makeMember(detail.myResult, context, true);
  const otherResults = requireArray(detail.memberResults, LIMITS.memberResults).map((member) =>
    makeMember(member, context, false)
  );
  const members = [myResult, ...otherResults];
  const waveDetails = waves.map((wave) => makeWave(wave, context));
  return {
    id: { nplnUserId: detailId.nplnUserId, playTime: detailId.playTime, uuid: detailId.uuid },
    hash: md5Hex(`${detailId.unix}-${detailId.uuid}`),
    playTime: detailId.playTime,
    schedule,
    dangerRate: requireNonNegative(detail.dangerRate),
    scenarioCode: detail.scenarioCode == null ? null : sanitizeString(detail.scenarioCode),
    ikuraNum: sumOf(members, "ikuraNum"),
    goldenIkuraNum: sumOf(waveDetails, "goldenIkuraNum"),
    goldenIkuraAssistNum: sumOf(members, "goldenIkuraAssistNum"),
    scale: makeScale(detail.scale),
    bossCounts: enemyCounts(enemyMap, "popCount"),
    bossKillCounts: enemyCounts(enemyMap, "teamDefeatCount"),
    jobResult: {
      isClear: resultWave === 0,
      failureWave: resultWave === 0 ? null : resultWave,
      bossId: bossResult === null ? null : bossResult.bossId,
      isBossDefeated: bossResult === null ? null : bossResult.isDefeated,
    },
    myResult,
    otherResults,
    waveDetails,
  };
}

export function transformResults(raw: unknown, deadline: number): ResultsOutput {
  if (!isObject(raw)) {
    fail("INVALID_INPUT");
  }
  let total = 0;
  const histories = requireArray(raw.histories, LIMITS.historyGroups).map((item) => {
    checkDeadline(deadline);
    const history = requireObject(item);
    const schedule = normalizeSchedule(history.schedule);
    const details = requireArray(history.results, LIMITS.resultsPerSchedule);
    total += details.length;
    if (total > LIMITS.totalResultsInBatch) {
      fail("LIMIT_EXCEEDED");
    }
    const results = details.map((detail) => {
      checkDeadline(deadline);
      return makeResult(detail, schedule);
    });
    return { schedule, results };
  });
  return { histories };
}
