import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });

const { cleanPlan, countOrTime, moveBlank, planBlank } = await import("../features/plans/model.ts");
const { planWeekDay } = await import("../features/plans/scheduled-title.ts");
const { convertWeight, setVolumeKg } = await import("../features/training/volume.ts");
const { flipWeightUnit } = await import("../features/training/set-editor.ts");
const { exerciseHistory } = await import("../features/exercises/history.ts");
const { newCatalogMove } = await import("../features/exercises/replacements.ts");
const { recordsAssistance } = await import("../features/exercises/move-name.ts");
const { elapsedRanges, summarize } = await import("../features/stats/model.ts");

const done = (weight, reps, seconds = 0) => ({ weight, reps, seconds, done: true });
const log = (move, rows, date) => ({ id: date, owner: "me", kind: "log", updated: date,
  data: { date, started: Date.parse(date), minutes: 30, plan: { ...planBlank(date), title: "测试", exercises: [move] }, rows: [rows] } });

test("typing seconds clears the repetitions, and typing repetitions clears the seconds", () => {
  const range = { ...moveBlank(), reps: 8, repsMax: 12 };
  assert.deepEqual(countOrTime(range, { seconds: 45 }), { ...range, reps: 0, repsMax: undefined, seconds: 45 });
  const timed = { ...moveBlank(), reps: 0, seconds: 45 };
  assert.deepEqual(countOrTime(timed, { reps: 12 }), { ...timed, reps: 12, repsMax: undefined, seconds: 0 });
  assert.equal(countOrTime(timed, { seconds: 0 }).reps, 10);
  assert.equal(countOrTime(range, { reps: 10 }).repsMax, 12);
  assert.equal(countOrTime(range, { reps: 15 }).repsMax, undefined);
  assert.equal(countOrTime(range, { reps: 0 }).repsMax, undefined);
  assert.equal(countOrTime(range, { seconds: 0 }).reps, 8);
});

test("a timed move is stored without repetitions, whoever wrote the plan", () => {
  const plan = { ...planBlank("2026-12-01"), title: "核心", exercises: [
    { ...moveBlank(), name: "负重平板支撑", weight: 20, reps: 10, repsMax: 12, seconds: 60 }, { ...moveBlank(), name: "哑铃卧推", weight: 20 }] };
  const { data } = cleanPlan(plan);
  assert.deepEqual(data.exercises.map(({ reps, repsMax, seconds }) => [reps, repsMax, seconds]), [[0, undefined, 60], [10, undefined, 0]]);
});

test("timed sets add no volume, best set or estimated maximum, even with an old repetition count", () => {
  const hold = { ...moveBlank(), name: "负重平板支撑", weight: 20, reps: 10, seconds: 60 };
  assert.equal(setVolumeKg(done(20, 10, 60), hold), 0);
  assert.equal(setVolumeKg(done(20, 10), hold), 200);
  const logs = [log(hold, [done(20, 10, 60), done(20, 10, 60)], "2026-12-01")];
  const [session] = exerciseHistory(hold.name, logs, "me");
  assert.deepEqual([session.sets.length, session.volume, session.weight, session.max], [2, 0, 20, null]);
  const { total, exercises } = summarize(logs, [], "all");
  assert.deepEqual([total.sets, total.volume], [2, 0]);
  assert.ok([...exercises.values()].every((item) => !item.max && !item.weight));
});

test("a session without a set of 1 to 10 repetitions has no estimated maximum instead of 0 kg", () => {
  const move = { ...moveBlank(), name: "哑铃侧平举", weight: 10, reps: 15 };
  const rows = exerciseHistory(move.name, [log(move, [done(10, 15)], "2026-12-01"), log(move, [done(12, 10)], "2026-12-03")], "me");
  assert.deepEqual(rows.map((row) => row.max && Math.round(row.max)), [16, null]);
});

test("help on an assisted machine is no record, and a part of a muscle also gets the sets of the whole muscle", () => {
  for (const name of ["辅助引体向上", "助力引体机", "Assisted Pull-Up", "assisted triceps dips"]) assert.ok(recordsAssistance({ name }), name);
  for (const name of ["引体向上", "辅助引体机站姿单腿下踩", "assisted hamstring stretch", "负重臂屈伸"]) assert.ok(!recordsAssistance({ name }), name);
  const help = { ...moveBlank(), name: "辅助引体向上", weight: 40, reps: 8 };
  const logs = [log(help, [done(40, 8)], "2026-12-01")];
  assert.equal(exerciseHistory(help.name, logs, "me")[0].max, null);
  assert.ok([...summarize(logs, [], "all").exercises.values()].every((item) => item.sets === 1 && !item.max && !item.weight));

  const entry = (id, muscles) => ({ id, name: id, en: id, part: "chest", equipment: "barbell", type: "strength", muscles });
  const catalogue = [entry("平板", { chest: 100 }), entry("上斜", { "upper-chest": 100 }), entry("划船", { "upper-back": 100 })];
  const day = (id) => log({ ...moveBlank(), name: id, catalogueId: id }, [done(60, 8), done(60, 8)], "2026-12-0" + (catalogue.findIndex((item) => item.id === id) + 1));
  assert.deepEqual(summarize(catalogue.map(({ id }) => day(id)), catalogue, "all").primary.regions, { chest: 2, "upper-chest": 4, "upper-back": 2 });
});

test("the exercise page keeps warm-up sets out of the records", () => {
  const move = { ...moveBlank(), name: "杠铃卧推", weight: 60, reps: 8 };
  const warmup = { ...done(80, 1), kind: "warmup" };
  const rows = exerciseHistory(move.name, [log(move, [warmup, done(60, 8)], "2026-12-01"), log(move, [warmup], "2026-12-03")], "me");
  assert.deepEqual(rows.map(({ weight, max, sets }) => [weight, max && Math.round(max), sets.length]), [[null, null, 1], [60, 76, 2]]);
});

test("muscles set on a person's own exercise count in the distribution", () => {
  const logs = [log({ ...moveBlank(), name: "老张的机器" }, [done(40, 8), done(40, 8)], "2026-12-01")];
  const guide = { description: "", steps: [], muscles: { chest: 100, triceps: 40 } };
  const named = summarize(logs, [], "all", undefined, [{ name: "老张的机器", pinned: false, note: "", videos: [], guide }]);
  assert.deepEqual([named.primary.regions, named.secondary.regions, named.unlabelled], [{ chest: 2 }, { triceps: 2 }, []]);
  assert.deepEqual(summarize(logs, [], "all").unlabelled, [{ choice: { name: "老张的机器", catalogueId: undefined }, sets: 2 }]);
});

test("an unfinished period is compared with as many days of the other one", () => {
  const week = { from: "2026-12-21", to: "2026-12-27" };
  const last = { from: "2026-12-14", to: "2026-12-20" };
  assert.deepEqual(elapsedRanges(week, last, "2026-12-25"), { elapsed: { from: "2026-12-21", to: "2026-12-25" }, compared: { from: "2026-12-14", to: "2026-12-18" } });
  assert.deepEqual(elapsedRanges(last, week, "2026-12-25"), { elapsed: last, compared: week });
  // March 30 has no counterpart in February.
  assert.deepEqual(elapsedRanges({ from: "2026-03-01", to: "2026-03-31" }, { from: "2026-02-01", to: "2026-02-28" }, "2026-03-30").compared,
    { from: "2026-02-01", to: "2026-02-28" });
});

test("pound plates keep their weight through kilograms", () => {
  for (let pounds = 0.5; pounds <= 1000; pounds += 0.5) assert.equal(convertWeight(convertWeight(pounds, "lb", "kg"), "kg", "lb"), pounds);
  assert.equal(convertWeight(65, "lb", "kg"), 29.48);
  assert.equal(convertWeight(20, "kg", "lb"), 44.09);
  assert.equal(convertWeight(61.234, "kg", "kg"), 61.234);
  const session = { plan: { exercises: [{ ...moveBlank(), name: "杠铃卧推", weight: 185, unit: "lb" }] },
    rows: [[{ ...done(135, 8), right: { weight: 205, reps: 8 } }]] };
  assert.deepEqual(flipWeightUnit(flipWeightUnit(session, 0), 0), session);
});

test("a move added to a plan keeps its own prescription, and a bare one starts with the account's values", () => {
  const defaults = { sets: 4, reps: 6, unit: "lb" };
  const plain = newCatalogMove({ name: "杠铃卧推", catalogueId: "0025" }, { id: "0025", type: "strength" }, defaults);
  assert.deepEqual([plain.sets, plain.reps, plain.unit, plain.seconds], [4, 6, "lb", 0]);
  const hold = newCatalogMove({ name: "平板支撑" }, { id: "0001", type: "isometric", hold: true }, defaults);
  assert.deepEqual([hold.sets, hold.reps, hold.seconds], [4, 0, 30]);
  const written = { ...moveBlank(), name: "杠铃卧推", sets: 5, reps: 3, repsMax: 5, weight: 100 };
  assert.deepEqual(newCatalogMove(written, { id: "0025", type: "strength" }, defaults), written);
  const timed = { ...moveBlank(), name: "平板支撑", reps: 0, seconds: 75 };
  assert.equal(newCatalogMove(timed, { id: "0001", type: "isometric", hold: true }, defaults).seconds, 75);
});

test("the day number of a training cycle is a day of the week, and elsewhere a session number", () => {
  const plan = { ...planBlank("2026-12-01"), title: "下肢", week: 2, day: 3 };
  assert.match(planWeekDay(plan), /第 3 练/);
  assert.match(planWeekDay({ ...plan, programId: "11111111-2222-4333-8444-555555555555" }), /第 3 天/);
});
