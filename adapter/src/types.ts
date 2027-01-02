// Input is untrusted, so it is only ever typed as `unknown` fields. Output types mirror the SDK's Swift models.

export type JsonObject = Readonly<Record<string, unknown>>;

export type RouteHandler = (raw: unknown, deadline: number) => object;

// MARK: records

export interface StageRecord {
  stageId: number;
  grade: number;
  gradePoint: number;
  startTime: string | null;
  endTime: string | null;
  goldenIkuraNum: number | null;
  rank: number | null;
  trophy: string | null;
}

export interface EnemyRecord {
  enemyId: number;
  count: number;
}

export interface RecordsOutput {
  stageRecords: StageRecord[];
  enemyRecords: EnemyRecord[];
}

// MARK: histories

export interface ScheduleFields {
  startTime: string | null;
  endTime: string | null;
  mode: string;
  rule: string;
  stageId: number;
  bossId: number | null;
  weaponList: number[];
  rareWeapons: number[];
}

export interface Schedule extends ScheduleFields {
  id: string;
}

export interface ResultId {
  nplnUserId: string;
  playTime: string;
  uuid: string;
}

/** A decoded result ID together with the forms of its play time used for hashing and comparison. */
export interface DetailId extends ResultId {
  unix: number;
  compactTime: string;
}

export interface HistoriesOutput {
  histories: { schedule: Schedule; results: ResultId[] }[];
}

// MARK: results

export interface EnemyCounts {
  popCount: number;
  teamDefeatCount: number;
  defeatCount: number;
}

export type EnemyMap = ReadonlyMap<number, EnemyCounts>;

export interface BossResult {
  bossId: number;
  isDefeated: boolean;
}

/** Values shared by every member and wave of one result. */
export interface ResultContext {
  detail: JsonObject;
  detailId: DetailId;
  enemyMap: EnemyMap;
  bossResult: BossResult | null;
  /** 0 when cleared, -1 when the shift ended without a result (disconnected) */
  resultWave: number;
  waveCount: number;
  waveSpecials: number[][];
}

export interface Nameplate {
  badges: (number | null)[];
  background: {
    id: number;
    textColor: { r: number; g: number; b: number; a: number };
  };
}

export interface MemberResult {
  hash: string;
  nplnUserId: string;
  isMyself: boolean;
  name: string;
  byname: string;
  nameId: string;
  species: string;
  uniform: number;
  nameplate: Nameplate;
  weaponList: number[];
  specialId: number | null;
  specialCounts: number[];
  ikuraNum: number;
  goldenIkuraNum: number;
  goldenIkuraAssistNum: number;
  helpCount: number;
  deadCount: number;
  bossKillCountsTotal: number;
  bossKillCounts: (number | null)[];
  gradeId: number | null;
  gradePoint: number | null;
  smellMeter: number | null;
  jobBonus: number | null;
  jobScore: number | null;
  kumaPoint: number | null;
  jobRate: number | null;
}

export interface WaveResult {
  id: number;
  hash: string;
  waterLevel: number;
  eventType: number;
  quotaNum: number | null;
  goldenIkuraNum: number | null;
  goldenIkuraPopNum: number;
  isClear: boolean;
}

export interface CoopResult {
  id: ResultId;
  hash: string;
  playTime: string;
  schedule: Schedule;
  dangerRate: number;
  scenarioCode: string | null;
  ikuraNum: number;
  goldenIkuraNum: number;
  goldenIkuraAssistNum: number;
  scale: (number | null)[];
  bossCounts: number[];
  bossKillCounts: number[];
  jobResult: {
    isClear: boolean;
    failureWave: number | null;
    bossId: number | null;
    isBossDefeated: boolean | null;
  };
  myResult: MemberResult;
  otherResults: MemberResult[];
  waveDetails: WaveResult[];
}

export interface ResultsOutput {
  histories: { schedule: Schedule; results: CoopResult[] }[];
}
