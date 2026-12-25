import { env } from "cloudflare:workers";
import { HttpError } from "@/server/http";
import type { LibraryItem, LibraryRow } from "./model";
import { libraryDay, libraryKey } from "@/features/data/model";
import { nextRevision } from "@/features/plans/schedule";
import { withoutTemplateLink } from "@/features/plans/template-link";
import { freezeTemplatePlans, type TemplateWriteGuard } from "@/features/plans/template-server";
import { asDate, offsetDate, weekdayIndex } from "@/shared/dates";
import { carbDayItem, type CarbDay, type CarbTrainingWeek } from "@/features/nutrition/nutrition-planning-schema";
import { carbScheduleForWeek } from "@/features/nutrition/nutrition-planning";
import { validTimeZone } from "@/features/pair/server";
import type { RecentMealFood } from "@/features/nutrition/recent-foods";

function database() {
  if (!env.DB) throw new HttpError(503, "云端数据库暂不可用。");
  return env.DB;
}

// Each branch names its kinds, so D1 walks the (owner, kind, day) index and skips meals outside the dates asked for.
function bodyStatement(db: D1Database, owner: string, since?: string) {
  const select = "SELECT payload, updated, day FROM personal_library WHERE owner = ? AND kind = ";
  const reading = "'nutrition' AND json_extract(payload, '$.entry.type') ";
  const rows = (branches: string[]) => "SELECT payload, updated FROM (" + [select + "'body-profile'", ...branches].join(" UNION ALL ") +
    ") ORDER BY day ASC, updated DESC";
  if (!since) return db.prepare(rows([select + reading + "IN ('weight','measurement')"])).bind(owner, owner);
  // The newest weigh-in day before `since` comes along, so the current weight is known even if it is older.
  return db.prepare(rows([
    select + reading + "IN ('weight','measurement') AND day >= ?",
    select + reading + "= 'weight' AND day = (SELECT day FROM personal_library WHERE owner = ? AND kind = " + reading +
      "= 'weight' AND day < ? ORDER BY day DESC LIMIT 1)",
  ])).bind(owner, owner, since, owner, owner, since);
}

export async function readLibrary(owner: string, day?: string, body = false, since?: string): Promise<LibraryRow[]> {
  const db = database();
  const statement = body ? bodyStatement(db, owner, since)
    : day
    ? db.prepare("SELECT payload, updated FROM (" +
      "SELECT payload, updated FROM personal_library WHERE owner = ? AND kind IN ('targets', 'food', 'food-portions', 'nutrition-plan') UNION ALL " +
      "SELECT payload, updated FROM personal_library WHERE owner = ? AND kind IN ('nutrition', 'nutrition-energy') AND day = ?) " +
      "ORDER BY updated DESC").bind(owner, owner, day)
    : db.prepare("SELECT payload, updated FROM personal_library WHERE owner = ? AND kind IN ('exercise', 'template', 'schedule', 'stats-pins', 'protein-preference', 'protein-warehouse', 'history-order') ORDER BY updated DESC").bind(owner);
  const { results } = await statement.all<{ payload: string; updated: string }>();
  return results.map(({ payload, updated }) => ({ ...JSON.parse(payload) as LibraryItem, updated }));
}

/**
 * The earliest day that can still be in progress for the caller. Cloudflare supplies the time zone of the request.
 * Without one, a day counts as ended only once it is over everywhere (UTC-12).
 */
export function firstOpenDay(request: Request, now = Date.now()) {
  const zone = (request as Request & { cf?: { timezone?: unknown } }).cf?.timezone;
  return typeof zone === "string" && zone.length <= 64 && validTimeZone(zone) ? asDate(now, zone) : asDate(now - 12 * 3_600_000, "UTC");
}

const usableMinutes = "CASE WHEN typeof(duration) IN ('integer', 'real') AND duration > 0 THEN MIN(360, ROUND(duration)) ELSE 45 END";
const entryDay = "json_extract(payload, '$.date')";
// Planned minutes come from the owner's plans, using the linked template's current duration. Done minutes come from
// every check-in, including template, free and cardio workouts. A plan that was completed on another day counts
// only where it was done. Each day takes the larger of the two totals, and a plan or check-in without a duration
// counts as 45. Only the week is read by date. All check-ins are passed once, to find plans done on another day.
const carbMinutes =
  "WITH plans AS MATERIALIZED (SELECT id, " + entryDay + " AS day, json_extract(payload, '$.templateId') AS template, " +
  "json_extract(payload, '$.minutes') AS minutes FROM entries WHERE owner = ? AND kind = 'plan' AND " + entryDay + " BETWEEN ? AND ?), " +
  "moved AS MATERIALIZED (SELECT p.id FROM entries log JOIN plans p ON p.id = json_extract(log.payload, '$.planId') " +
  "WHERE log.owner = ? AND log.kind = 'log' AND json_extract(log.payload, '$.date') <> p.day), " +
  "calendar AS (SELECT p.day, 0 AS done, " +
  "CASE WHEN t.id IS NULL THEN p.minutes ELSE json_extract(t.payload, '$.plan.minutes') END AS duration " +
  "FROM plans p LEFT JOIN personal_library t ON t.owner = ? AND t.kind = 'template' AND t.id = p.template " +
  "WHERE p.id NOT IN (SELECT id FROM moved) " +
  "UNION ALL SELECT day, 1, CASE WHEN typeof(minutes) IN ('integer', 'real') AND minutes > 0 THEN minutes ELSE planned END " +
  "FROM (SELECT " + entryDay + " AS day, json_extract(payload, '$.minutes') AS minutes, json_extract(payload, '$.plan.minutes') AS planned " +
  "FROM entries WHERE owner = ? AND kind = 'log' AND " + entryDay + " BETWEEN ? AND ?)) " +
  "SELECT day, MIN(360, MAX(SUM(CASE WHEN done = 0 THEN " + usableMinutes + " ELSE 0 END), " +
  "SUM(CASE WHEN done = 1 THEN " + usableMinutes + " ELSE 0 END))) AS minutes FROM calendar GROUP BY day";

/**
 * Training minutes for the week of `day`, with the settled tiers of its past days.
 * With `settle`, days before `settle.before` that have no stored tier yet are stored now, from the automatic ranking.
 */
export async function readCarbTraining(owner: string, day: string,
  settle?: { rows: readonly LibraryRow[]; before: string }): Promise<CarbTrainingWeek> {
  const start = offsetDate(day, -weekdayIndex(day));
  const end = offsetDate(start, 6);
  const db = database();
  const stored = () => db.prepare("SELECT id, json_extract(payload, '$.tier') AS tier FROM personal_library " +
    "WHERE owner = ? AND kind = 'carb-day' AND id BETWEEN ? AND ?").bind(owner, start, end);
  const [training, saved] = await Promise.all([
    db.prepare(carbMinutes).bind(owner, start, end, owner, owner, owner, start, end).all<{ day: string; minutes: number }>(),
    stored().all<{ id: string; tier: string }>(),
  ]);
  const minutes = Array<number>(7).fill(0);
  for (const result of training.results) minutes[weekdayIndex(result.day)] = result.minutes;
  const fixed = Array<CarbDay | null>(7).fill(null);
  const keep = (rows: { id: string; tier: string }[]) => {
    for (const { id, tier } of rows) {
      const parsed = carbDayItem.shape.tier.safeParse(tier);
      if (parsed.success) fixed[weekdayIndex(id)] = parsed.data;
    }
  };
  keep(saved.results);
  const cycle = settle?.rows.find((row) => row.kind === "nutrition-plan")?.carbCycle;
  if (settle && cycle?.auto) {
    // Manual changes for a date stay in the plan and still win when the tier is read.
    const tiers = carbScheduleForWeek(settle.rows, { ...cycle, auto: { overrides: {} } }, start, { start, minutes, fixed });
    const ended = tiers.flatMap((tier, index) => {
      const id = offsetDate(start, index);
      return id < settle.before && !fixed[index] ? [carbDayItem.parse({ kind: "carb-day", id, tier })] : [];
    });
    if (ended.length) {
      const updated = new Date().toISOString();
      const results = await db.batch<{ id: string; tier: string }>([
        ...ended.map((item) => db.prepare("INSERT INTO personal_library (owner, kind, id, day, payload, updated) " +
          "VALUES (?, 'carb-day', ?, ?, ?, ?) ON CONFLICT (owner, kind, id) DO NOTHING")
          .bind(owner, item.id, item.id, JSON.stringify(item), updated)),
        // Read back what is stored, so a concurrent request that settled the same day first is the one reported.
        stored(),
      ]);
      keep(results[results.length - 1].results);
    }
  }
  return fixed.some(Boolean) ? { start, minutes, fixed } : { start, minutes };
}

export async function readRecentMealFoods(owner: string, day: string): Promise<RecentMealFood[]> {
  const { results } = await database().prepare(
    "SELECT json_extract(payload, '$.entry.foodId') AS foodId, json_extract(payload, '$.entry.meal') AS meal, " +
    "json_extract(payload, '$.entry.grams') AS grams FROM personal_library WHERE owner = ? AND kind = 'nutrition' " +
    "AND day BETWEEN date(?, '-29 days') AND ? AND json_extract(payload, '$.entry.type') = 'meal' " +
    "AND json_type(payload, '$.entry.foodId') = 'text' AND json_type(payload, '$.entry.grams') IN ('integer','real') " +
    "ORDER BY day DESC, updated DESC, id DESC LIMIT 240"
  ).bind(owner, day, day).all<RecentMealFood>();
  return results;
}

const staleLibraryItem = () => new HttpError(409, "模板或计划设置已在另一处变更，请关闭此窗口，刷新后重新编辑。");

type TemplateItem = Extract<LibraryItem, { kind: "template" }>;

export function updateTemplateRevision(db: D1Database, owner: string, item: TemplateItem, revision: string, updated: string, guard?: TemplateWriteGuard) {
  const payload = JSON.stringify({ ...item, plan: withoutTemplateLink(item.plan) });
  return db.prepare(
    "UPDATE personal_library SET day=?, payload=?, updated=? WHERE owner=? AND kind='template' AND id=? AND updated=?" +
    (guard ? " AND " + guard.condition : "")
  ).bind(libraryDay(item), payload, updated, owner, item.id, revision, ...(guard?.values ?? []));
}

export function removeTemplateRevision(db: D1Database, owner: string, id: string, revision: string, updated: string, guard?: TemplateWriteGuard) {
  return [
    freezeTemplatePlans(db, owner, id, updated, revision, guard),
    db.prepare("DELETE FROM personal_library WHERE owner=? AND kind='template' AND id=? AND updated=?" + (guard ? " AND " + guard.condition : ""))
      .bind(owner, id, revision, ...(guard?.values ?? [])),
  ];
}

export async function saveLibrary(owner: string, item: LibraryItem, revision?: string | null) {
  if (item.kind === "nutrition" && item.sourceWorkoutId) throw new HttpError(400, "在对应的训练记录中编辑蛋白粉打卡。");
  if (item.kind === "carb-day") throw new HttpError(400, "已结束日期的碳循环档位由系统记录，可在碳循环设置里手动改档。");
  const id = libraryKey(item);
  const day = libraryDay(item);
  const payload = JSON.stringify(item.kind === "template" ? { ...item, plan: withoutTemplateLink(item.plan) } : item);
  const protectedWrite = item.kind === "template" || item.kind === "schedule" || item.kind === "body-profile" || item.kind === "protein-warehouse";
  const createMeal = item.kind === "nutrition" && item.entry.type === "meal" && revision === null;
  const editMeal = item.kind === "nutrition" && Boolean(revision);
  // The web names the copy its form was filled from, or null when there was none. Clients that send nothing still replace.
  const nutritionGoal = (item.kind === "targets" || item.kind === "nutrition-plan") && revision !== undefined;
  const exerciseProfile = item.kind === "exercise" && revision !== undefined;
  const guarded = protectedWrite || editMeal || nutritionGoal || exerciseProfile;
  const updated = nextRevision(new Date().toISOString(), guarded ? [revision] : []);
  const db = database();
  const result = item.kind === "template" && revision ? await updateTemplateRevision(db, owner, item, revision, updated).run()
    : guarded && revision ? await db.prepare(
    "UPDATE personal_library SET day=?, payload=?, updated=? WHERE owner=? AND kind=? AND id=? AND updated=?" +
    (editMeal ? " AND json_extract(payload, '$.sourceWorkoutId') IS NULL" : "")
  ).bind(day, payload, updated, owner, item.kind, id, revision).run() : await db.prepare(
    "INSERT INTO personal_library (owner, kind, id, day, payload, updated) VALUES (?, ?, ?, ?, ?, ?) " +
    "ON CONFLICT (owner, kind, id) " +
    (protectedWrite || createMeal || nutritionGoal || exerciseProfile ? "DO NOTHING" : "DO UPDATE SET day=excluded.day,payload=excluded.payload,updated=excluded.updated") +
    (item.kind === "nutrition" && !createMeal ? " WHERE json_extract(personal_library.payload, '$.sourceWorkoutId') IS NULL" : "")
  ).bind(owner, item.kind, id, day, payload, updated).run();
  if ((guarded || createMeal) && !result.meta.changes) {
    // The same submission can be retried after a lost response without overwriting a later edit.
    const existing = await db.prepare(
      "SELECT updated FROM personal_library WHERE owner=? AND kind=? AND id=? AND payload=?"
    ).bind(owner, item.kind, id, payload).first<{ updated: string }>();
    if (existing) return existing.updated;
    if (item.kind === "body-profile") throw new HttpError(409, "身体档案已在另一处变更，请刷新后重新编辑。");
    if (item.kind === "protein-warehouse") throw new HttpError(409, "仓库已在另一台设备更新，请确认最新产品后重试。");
    if (protectedWrite) throw staleLibraryItem();
    if (exerciseProfile) throw new HttpError(409, "这个动作的资料已在另一处变更，已重新读取。请核对后再改一次。");
    throw new HttpError(409, nutritionGoal ? "营养目标或规划已在另一处变更。请关闭此窗口，重新打开后核对最新内容再保存。"
      : "这条饮食记录已变更，请在饮食日记中查看。");
  }
  if (item.kind === "nutrition" && !result.meta.changes) throw new HttpError(409, "在对应的训练记录中编辑蛋白粉打卡。");
  return updated;
}

export async function removeLibrary(owner: string, kind: "template" | "nutrition" | "food", id: string, revision?: string) {
  const db = database();
  if (kind === "template") {
    if (!revision) throw staleLibraryItem();
    const [, removed] = await db.batch(removeTemplateRevision(db, owner, id, revision, nextRevision(new Date().toISOString(), [revision])));
    // A delete is sent again when its answer was lost. Only a template that is still there was changed elsewhere.
    if (!removed?.meta.changes && await db.prepare("SELECT 1 FROM personal_library WHERE owner=? AND kind='template' AND id=?")
      .bind(owner, id).first()) throw staleLibraryItem();
  } else if (kind === "food") {
    // Diary entries keep their own numbers, so removing a food only takes it and its portions out of the food list.
    await db.prepare("DELETE FROM personal_library WHERE owner = ? AND kind IN ('food', 'food-portions') AND id = ?").bind(owner, id).run();
  } else {
    const removed = await db.prepare("DELETE FROM personal_library WHERE owner = ? AND kind = ? AND id = ? " +
      "AND json_extract(payload, '$.sourceWorkoutId') IS NULL AND (? IS NULL OR updated=?)")
      .bind(owner, kind, id, revision ?? null, revision ?? null).run();
    if (!removed.meta.changes && await db.prepare("SELECT 1 FROM personal_library WHERE owner = ? AND kind = ? AND id = ?")
      .bind(owner, kind, id).first()) throw new HttpError(409, revision
        ? "这条饮食记录已变更，请在饮食日记中查看。"
        : "在对应的训练记录中取消蛋白粉打卡。");
  }
}
