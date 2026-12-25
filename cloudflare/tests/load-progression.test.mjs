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

const { applyLoadSuggestion, buildLoadHistory, recommendLoads } = await import("../features/training/load-progression.ts");
const trainingMove = (extra = {}) => ({ name: "哑铃交替二头弯举", catalogueId: "0285", sets: 4, weight: 30, unit: "lb", reps: 8, seconds: 0, ...extra });
const completed = (weight, reps, extra = {}) => ({ weight, reps, seconds: 0, done: true, ...extra });
const pending = (weight = 30, reps = 8) => ({ weight, reps, seconds: 0, done: false });
const history = (entries = []) => buildLoadHistory(entries, "me");
const log = (move, rows, date, extra = {}) => ({ id: date, owner: "me", kind: "log", updated: date,
  data: { date, started: Date.parse(date), plan: { category: "力量训练", exercises: [move] }, rows: [rows] }, ...extra });

test("proven higher load is reused across plans by canonical ID, excluding other people and drafts", () => {
  const prior = trainingMove({ name: "杠铃二头交替弯举", catalogueId: "0023", sets: 3 });
  const move = trainingMove();
  const cardio = log(move, [completed(90, 10)], "2026-11-21");
  cardio.data.plan.category = "有氧训练";
  const entries = [
    cardio,
    log(move, [completed(80, 10)], "2026-11-20", { owner: "buddy" }),
    log(move, [completed(65, 10)], "2026-11-19", { kind: "draft" }),
    log(prior, [completed(25, 8), completed(25, 8), completed(35, 8)], "2026-11-18"),
    log(trainingMove({ catalogueId: "0030" }), [completed(55, 10)], "2026-11-17"),
  ];
  const rows = Array.from({ length: 4 }, () => pending());
  assert.deepEqual(recommendLoads(move, rows, history(entries)), rows.map(() => ({ weight: 35, reason: "history" })));
  assert.ok(rows.every((row) => row.weight === 30 && !row.done));
});

test("legacy plan names use exact normalized identity, without merging different exercises", () => {
  const current = trainingMove({ name: "Cable Triceps Pushdown", catalogueId: undefined, unit: "kg" });
  const legacy = { ...current, name: "A1 ＣＡＢＬＥ   triceps pushdown" };
  const kg = history([
    log({ ...current, name: "Kneeling Cable Triceps Pushdown" }, [completed(60, 8)], "2026-11-20"),
    log(legacy, [completed(45, 8)], "2026-11-19"),
  ]);
  assert.deepEqual(recommendLoads(current, [pending()], kg), [{ weight: 45, reason: "history" }]);
  assert.deepEqual(recommendLoads({ ...current, name: "Cable Triceps Extension" }, [pending()], kg), [null]);
});

test("working-set positions skip warm-up and drop sets and preserve a descending load profile", () => {
  const move = trainingMove();
  const entries = [
    log({ ...move, block: "W" }, [completed(70, 10)], "2026-11-21"),
    log(move, [completed(25, 8, { kind: "warmup" }), completed(45, 8), completed(40, 8),
      completed(20, 12, { kind: "drop" }), pending(), completed(35, 10)], "2026-11-19"),
  ];
  const rows = [{ ...pending(), kind: "warmup" }, pending(), pending(), pending(), pending()];
  assert.deepEqual(recommendLoads(move, rows, history(entries)).map((item) => item?.weight), [undefined, 45, 40, 35, 35]);
});

test("one-rep overload immediately backs off and is not reused next time", () => {
  const move = trainingMove({ repsMax: 12 });
  const get = (rows, entries) => recommendLoads(move, rows, history(entries));
  const poor = [completed(30, 12), completed(35, 1)];
  assert.deepEqual(get([...poor, pending(), pending()]), [null, null, { weight: 30, reason: "backoff" }, null]);
  assert.deepEqual(get([pending()], [log(move, poor, "2026-11-19")]), [{ weight: 30, reason: "history" }]);
  assert.equal(get([pending()], [log(move, [completed(35, 1)], "2026-11-19")])[0], null);
  assert.deepEqual(get([completed(35, 4), pending()], [log(move, [completed(30, 10)], "2026-11-19")]),
    [null, { weight: 30, reason: "backoff" }]);
  assert.equal(get([completed(32.5, 1), ...Array.from({ length: 3 }, () => completed(30, 12)), pending()]).at(-1), null);
});

test("a heavier old weight is not suggested after newer sets missed the target at less", () => {
  const move = trainingMove({ name: "杠铃卧推", catalogueId: "0025", sets: 3, weight: 60, unit: "kg" });
  const june = log({ ...move, weight: 100 }, [completed(100, 8), completed(100, 8)], "2026-06-10");
  const missed = log(move, [completed(60, 6), completed(60, 6), completed(60, 5)], "2026-12-20");
  const rows = Array.from({ length: 3 }, () => pending(60));
  assert.deepEqual(recommendLoads(move, rows, history([missed, june])), [null, null, null]);
  const lighter = log(move, [completed(55, 8)], "2026-12-10");
  assert.deepEqual(recommendLoads(move, rows, history([missed, lighter, june])), rows.map(() => ({ weight: 55, reason: "history" })));
  // A light day that missed only its own higher count says nothing about this plan's five repetitions.
  const heavy = { ...move, reps: 5, weight: 100 };
  const lightDay = log({ ...move, reps: 12 }, [completed(60, 10), completed(60, 9)], "2026-12-20");
  assert.equal(recommendLoads(heavy, rows, history([lightDay, log(heavy, [completed(100, 5)], "2026-12-10")]))[0].weight, 100);
  // A speed day of triples that was completed as planned did not miss the five repetitions of this plan.
  const speedDay = log({ ...heavy, reps: 3, weight: 60 }, [completed(60, 3), completed(60, 3)], "2026-12-20");
  assert.equal(recommendLoads(heavy, rows, history([speedDay, log(heavy, [completed(100, 5)], "2026-12-10")]))[0].weight, 100);
});

test("a light day or a deload does not hide the last heavy weight", () => {
  const move = trainingMove({ name: "杠铃卧推", catalogueId: "0025", unit: "kg", reps: 5, weight: 107.5 });
  const day = (weight, reps, date, title = "推") => {
    const entry = log({ ...move, reps, weight }, Array.from({ length: 3 }, () => completed(weight, reps)), date);
    entry.data.plan.title = title;
    return entry;
  };
  const first = (entries, extra = {}) => recommendLoads({ ...move, ...extra }, [pending(107.5, 5)], history(entries))[0]?.weight;
  const heavy = day(105, 5, "2026-12-21");
  const light = day(80, 10, "2026-12-23");
  assert.equal(first([light, heavy]), 105);
  assert.equal(first([day(80, 5, "2026-12-23", "减量周 推"), heavy]), 105);
  // The light day itself still starts from the light day.
  assert.equal(first([light, heavy], { reps: 10, weight: 75 }), 80);
  // More repetitions with more weight is progress, not a light day.
  assert.equal(first([day(110, 6, "2026-12-23"), heavy]), 110);
  // Half a year ago is no guide. The plan is, unless it has no weight or a lower one.
  const june = day(140, 5, "2026-06-01");
  assert.equal(first([light, june]), undefined);
  assert.equal(first([light, june], { weight: 0 }), 80);
  assert.equal(first([light], { weight: 70 }), 80);
});

test("an exercise listed twice keeps the weight of each place", () => {
  const move = trainingMove({ name: "杠铃全蹲", catalogueId: "0043", unit: "kg", reps: 5, weight: 142.5 });
  const twice = (first, second) => {
    const entry = log(first, [completed(first.weight, first.reps)], "2026-12-23");
    entry.data.plan.exercises.push(second);
    entry.data.rows.push([completed(second.weight, second.reps), completed(second.weight, second.reps)]);
    return history([entry]);
  };
  const ramp = { ...move, reps: 8, weight: 40 };
  const seed = (item, logs) => recommendLoads(item, [pending(item.weight, item.reps)], logs)[0]?.weight;
  assert.deepEqual([ramp, move].map((item) => seed(item, twice(ramp, move))), [40, 142.5]);
  const backOff = { ...move, weight: 120 };
  assert.deepEqual([move, backOff].map((item) => seed(item, twice(move, backOff))), [142.5, 120]);
  assert.equal(seed({ ...backOff, weight: 125 }, twice(move, backOff)), 120);
});

test("a failed recent overload stays on cooldown until another workout proves the baseline", () => {
  const move = trainingMove({ repsMax: 12 });
  const stable = Array.from({ length: 3 }, () => completed(30, 12));
  const recentFailure = log(move, [...stable, completed(32.5, 1)], "2026-11-19");
  const current = [...stable, pending()];
  assert.equal(recommendLoads(move, current, history([recentFailure])).at(-1), null);
  const onlyFailed = log(move, [completed(32.5, 1)], "2026-11-21");
  const olderSolid = log(move, stable, "2026-11-18");
  assert.equal(recommendLoads(move, current, history([onlyFailed, olderSolid])).at(-1), null);
  const recovery = log(move, stable, "2026-11-22");
  assert.deepEqual(recommendLoads(move, current, history([recovery, recentFailure])).at(-1),
    { weight: 32.5, reason: "increase" });
});

test("fourth set increases following three repeatable top-range or fixed-rep sets", () => {
  const move = trainingMove({ repsMax: 12 });
  const three = (reps, extra) => Array.from({ length: 3 }, () => completed(30, reps, extra));
  const get = (move, rows, step) => recommendLoads(move, [...rows, pending()], history(), step).at(-1);
  assert.deepEqual(get(move, three(12)), { weight: 32.5, reason: "increase" });
  assert.deepEqual(get({ ...move, repsMax: undefined }, three(8)), { weight: 32.5, reason: "increase" });
  assert.deepEqual(get(move, three(9, { rpe: 7 }), 1), { weight: 31, reason: "increase" });
  assert.equal(get(move, three(11)), null);
  assert.equal(get(move, [...three(12).slice(0, 2), completed(30, 12, { rpe: 9 })]), null);
  assert.equal(get(move, three(12), 5), null);
  assert.equal(get(move, [...three(12).slice(0, 2), completed(30, 12, { kind: "warmup" })]), null);
  assert.equal(get({ ...move, fixedLoad: true }, three(12)), null);
  assert.equal(get({ ...move, loadPercent: { percent: 70, reference: 50, unit: "lb" } }, three(12)), null);
});

test("heavier working sets are offered for carryover while RPE and actual records retain their values", () => {
  const move = trainingMove({ repsMax: 12 });
  const actual = completed(40, 9, { rpe: 8.5 });
  const rows = [actual, pending(), pending()];
  const result = recommendLoads(move, rows, history());
  assert.deepEqual(result, [null, { weight: 40, reason: "current" }, null]);
  const applied = applyLoadSuggestion(rows[1], result[1]);
  assert.deepEqual(applied, { ...rows[1], weight: 40 });
  assert.equal(applyLoadSuggestion(actual, result[1]), actual);
  assert.deepEqual(recommendLoads(move, [actual, applied, pending()], history()), [null, null, null]);
});

test("per-side loads preserve both actual weights, and the weaker side controls progression", () => {
  const move = trainingMove({ unit: "kg", repsMax: 12 });
  const reps = 12;
  const rows = Array.from({ length: 3 }, () => completed(25, reps, { right: { weight: 30, reps } }));
  const next = { ...pending(25), right: { weight: 30, reps: 8 } };
  const hint = recommendLoads(move, [...rows, next], history()).at(-1);
  assert.deepEqual(hint, { weight: 27.5, rightWeight: 32.5, reason: "increase" });
  assert.deepEqual(applyLoadSuggestion(next, hint), { ...next, weight: 27.5, right: { weight: 32.5, reps: 8 } });

  const failRight = completed(24, 12, { right: { weight: 35, reps: 1 } });
  assert.deepEqual(recommendLoads(move, [rows[0], failRight, next], history()).at(-1),
    { weight: 24, rightWeight: 30, reason: "backoff" });
  assert.deepEqual(recommendLoads(move, [next], history([log(move, [...rows, failRight], "2026-11-19")])),
    [{ weight: 25, rightWeight: 30, reason: "history" }]);

  const pounds = { ...move, unit: "lb" };
  const baseline = recommendLoads(move, [next], history([log(pounds, [completed(45, 12, { right: { weight: 50, reps } })], "2026-11-19")]))[0];
  assert.deepEqual(baseline, { weight: 20.41, rightWeight: 22.68, reason: "history" });
});

test("a per-side weight counts both sides for 每手 in the name or cue and for 单臂 in the name", async () => {
  const { setVolumeKg } = await import("../features/training/volume.ts");
  const volume = (name, cue) => setVolumeKg(completed(20, 10), { name, cue, unit: "kg" });
  for (const [name, cue] of [["单臂哑铃划船", ""], ["单手哑铃划船", "慢放"], ["哑铃卧推（每手）", undefined], ["A1 哑铃卧推（每手）", "慢放"],
    ["哑铃卧推", "每手 20 公斤"], ["Single-arm row", undefined], ["A1 哑铃推举（单臂）", undefined]]) assert.equal(volume(name, cue), 400, name + " / " + cue);
  for (const [name, cue] of [["杠铃卧推", ""], ["哑铃深蹲", "单臂扶稳架子"], ["A1 哑铃深蹲 · 单臂扶稳", undefined], ["单臂哑铃划船", "总重"], ["哑铃推举（只做左侧）", "单臂"]]) assert.equal(volume(name, cue), 200, name + " / " + cue);
});

test("on an assisted pull-up the weight is help, so it is repeated but never raised or lowered as a load", () => {
  const move = trainingMove({ name: "辅助引体向上", catalogueId: "0017", sets: 3, weight: 0, unit: "kg" });
  const rows = (...done) => [...done, ...Array.from({ length: 4 - done.length }, () => pending(30))];
  // More help in the later sets is fatigue, not a new working weight.
  const tired = history([log(move, [completed(20, 8), completed(25, 8), completed(30, 8)], "2026-11-20")]);
  assert.deepEqual(recommendLoads(move, [pending(0), pending(0), pending(0)], tired).map((item) => item?.weight), [20, 25, 30]);
  // A failed try with less help does not hide the session that worked.
  const tried = history([log(move, [completed(10, 3)], "2026-11-21"), log(move, [completed(20, 8)], "2026-11-20")]);
  assert.equal(recommendLoads(move, [pending(0)], tried)[0]?.weight, 20);
  const steady = [completed(30, 12), completed(30, 12), completed(30, 12)];
  assert.equal(recommendLoads(move, rows(...steady), history(), 2.5)[3], null, "no step up to 32.5 kg of help");
  assert.equal(recommendLoads({ ...move, name: "高位下拉", catalogueId: "0150" }, rows(...steady), history(), 2.5)[3]?.reason, "increase");
  assert.deepEqual(recommendLoads(move, rows(completed(20, 8)), history())[1], { weight: 20, reason: "current" });
  assert.equal(recommendLoads(move, rows(completed(20, 3)), history([log(move, [completed(25, 8)], "2026-11-20")]))[1], null, "less help is not backing off");
});
