import { decodeObjectId } from "./crypto";
import { toAtomISO } from "./dates";
import {
  LIMITS,
  assertNoGraphQLErrors,
  checkDeadline,
  optionalCount,
  requireArray,
  requireCount,
  requireObject,
  sanitizeString,
} from "./errors";
import type { EnemyRecord, RecordsOutput, StageRecord } from "./types";

export function transformRecords(raw: unknown, deadline: number): RecordsOutput {
  const record = requireObject(assertNoGraphQLErrors(raw).coopRecord);
  const stageRecords: StageRecord[] = [];
  const enemyRecords: EnemyRecord[] = [];

  for (const item of requireArray(record.stageHighestRecords, LIMITS.stageRecords)) {
    checkDeadline(deadline);
    const { coopStage, grade, gradePoint } = requireObject(item);
    if (grade == null || gradePoint == null) {
      continue;
    }
    stageRecords.push({
      stageId: decodeObjectId(coopStage),
      grade: decodeObjectId(grade),
      gradePoint: requireCount(gradePoint),
      startTime: null,
      endTime: null,
      goldenIkuraNum: null,
      rank: null,
      trophy: null,
    });
  }

  // null when the player has no Big Run history. A missing key is a schema change.
  const bigRunEdges =
    record.bigRunRecord === null ? [] : requireObject(requireObject(record.bigRunRecord).records).edges;
  for (const edge of requireArray(bigRunEdges, LIMITS.stageRecords)) {
    checkDeadline(deadline);
    const node = requireObject(requireObject(edge).node);
    if (node.highestGrade == null || node.highestGradePoint == null) {
      continue;
    }
    stageRecords.push({
      stageId: decodeObjectId(node.coopStage),
      grade: decodeObjectId(node.highestGrade),
      gradePoint: requireCount(node.highestGradePoint),
      startTime: toAtomISO(node.startTime),
      endTime: toAtomISO(node.endTime),
      goldenIkuraNum: optionalCount(node.highestJobScore),
      rank: optionalCount(node.rankPercentile),
      trophy: node.trophy == null ? null : sanitizeString(node.trophy),
    });
  }

  for (const source of [record.defeatEnemyRecords, record.defeatBossRecords]) {
    for (const item of requireArray(source, LIMITS.enemyRecords)) {
      checkDeadline(deadline);
      const { enemy, defeatCount } = requireObject(item);
      enemyRecords.push({
        enemyId: requireCount(requireObject(enemy).coopEnemyId),
        count: requireCount(defeatCount),
      });
    }
  }
  return { stageRecords, enemyRecords };
}
