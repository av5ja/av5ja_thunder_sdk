import { decodeObjectId, md5Hex, parseDetailId } from "./crypto";
import { toAtomISO } from "./dates";
import {
  LIMITS,
  assertNoGraphQLErrors,
  checkDeadline,
  optionalCount,
  requireArray,
  requireInt,
  requireNonEmptyString,
  requireObject,
  sanitizeString,
} from "./errors";
import type { HistoriesOutput, Schedule, ScheduleFields } from "./types";
import { extractWeaponIds } from "./weapons";

// MARK: Schedules

/** Must stay identical to the schedule IDs served by `/v3/schedules`. */
function scheduleId(schedule: ScheduleFields): string {
  return schedule.startTime !== null && schedule.endTime !== null
    ? md5Hex(`${schedule.startTime}:${schedule.endTime}`)
    : md5Hex(`${schedule.mode}-${schedule.rule}-${schedule.stageId}-${schedule.weaponList.join(",")}`);
}

function makeSchedule(fields: ScheduleFields, id: string | null = null): Schedule {
  return { id: id ?? scheduleId(fields), ...fields };
}

export function normalizeSchedule(value: unknown): Schedule {
  const schedule = requireObject(value);
  const requireWeaponIds = (ids: unknown): number[] =>
    requireArray(ids, LIMITS.weapons).map((weaponId) => requireInt(weaponId, Number.MIN_SAFE_INTEGER));
  return makeSchedule(
    {
      startTime: toAtomISO(schedule.startTime),
      endTime: toAtomISO(schedule.endTime),
      mode: requireNonEmptyString(schedule.mode),
      rule: requireNonEmptyString(schedule.rule),
      stageId: requireInt(schedule.stageId, Number.MIN_SAFE_INTEGER),
      bossId: optionalCount(schedule.bossId),
      weaponList: requireWeaponIds(schedule.weaponList),
      rareWeapons: requireWeaponIds(schedule.rareWeapons),
    },
    typeof schedule.id === "string" && schedule.id.length > 0 ? sanitizeString(schedule.id) : null
  );
}

// MARK: histories

export function transformHistories(raw: unknown, deadline: number): HistoriesOutput {
  const coopResult = requireObject(assertNoGraphQLErrors(raw).coopResult);
  const histories: HistoriesOutput["histories"] = [];
  for (const item of requireArray(requireObject(coopResult.historyGroups).nodes, LIMITS.historyGroups)) {
    checkDeadline(deadline);
    const group = requireObject(item);
    const nodes = requireArray(requireObject(group.historyDetails).nodes, LIMITS.resultsPerSchedule);
    if (nodes.length === 0) {
      continue;
    }
    const first = requireObject(nodes[0]);
    const schedule = makeSchedule({
      startTime: toAtomISO(group.startTime),
      endTime: toAtomISO(group.endTime),
      mode: requireNonEmptyString(group.mode),
      rule: requireNonEmptyString(group.rule),
      stageId: decodeObjectId(first.coopStage),
      bossId: null,
      weaponList: extractWeaponIds(first.weapons),
      rareWeapons: [],
    });
    const results = nodes.map((node) => {
      checkDeadline(deadline);
      const { nplnUserId, playTime, uuid } = parseDetailId(requireObject(node).id);
      return { nplnUserId, playTime, uuid };
    });
    histories.push({ schedule, results });
  }
  return { histories };
}
