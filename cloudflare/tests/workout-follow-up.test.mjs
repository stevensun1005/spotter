import assert from "node:assert/strict";
import { test } from "node:test";
import "./support/app.mjs";

const { performedPlan } = await import("@/features/training/performed-plan");
const { planCompletion, planCompletions } = await import("@/features/plans/completion");
const { planProblem, pastedVideoLink } = await import("@/features/plans/plan-problem");
const { cleanPlan, planSchema } = await import("@/features/plans/model");
const { restAfterSet } = await import("@/features/training/sequence");
const { buildLoadHistory } = await import("@/features/training/load-progression");
const { seedAddedMove } = await import("@/features/training/workout-loads");
const { removeMove } = await import("@/features/training/set-editor");
const { draftSessionSchema } = await import("@/features/training/model");
const { recordsAssistance } = await import("@/features/exercises/move-name");

const today = "2026-12-25";
const move = (name, extra = {}) => ({ name, sets: 3, reps: 10, weight: 0, unit: "kg", seconds: 0, ...extra });
const line = (weight, reps, extra = {}) => ({ weight, reps, seconds: 0, done: true, ...extra });
const session = (exercises, rows, extra = {}) => ({
  plan: { title: "合成训练", date: today, category: "力量训练", minutes: 0, shared: false, video: "", exercises: exercises.map((item, i) => ({ ...item, sets: rows[i].length })) },
  planId: "", date: today, started: 1, minutes: 30, note: "", finishedVideo: false, rows, ...extra,
});

test("a template saved from a finished workout holds the sets that were done", () => {
  const fives = Array.from({ length: 5 }, () => line(102.5, 5));
  const free = session([move("杠铃深蹲"), move("误加的动作"), move("平板支撑", { reps: 0, seconds: 30 }), move("哑铃卧推")], [
    [line(60, 8, { kind: "warmup" }), ...fives, line(80, 12, { kind: "drop" })],
    [line(0, 10, { done: false })],
    [line(0, 0, { seconds: 60 }), line(0, 0, { seconds: 60 })],
    [line(20, 10), line(22.5, 8), line(25, 6)],
  ]);
  const { exercises } = performedPlan(free);
  assert.deepEqual(exercises.map(({ name, sets, reps, weight, seconds }) => [name, sets, reps, weight, seconds]), [
    ["杠铃深蹲", 5, 5, 102.5, 0], ["平板支撑", 2, 0, 0, 60], ["哑铃卧推", 3, 6, 25, 0]]);
  assert.ok(planSchema.safeParse(performedPlan(free)).success);

  const planned = session([
    move("卧推", { reps: 8, repsMax: 12, weight: 60 }), move("划船", { reps: 5, weight: 80, loadPercent: { percent: 80, reference: 100, unit: "kg" } }), move("未做的动作", { weight: 10 }),
  ], [[line(62.5, 10), line(62.5, 10)], [line(85, 5)], [line(10, 10, { done: false })]], { planId: "plan" });
  const [bench, row, skipped] = performedPlan(planned).exercises;
  assert.deepEqual([bench.weight, bench.reps, bench.repsMax], [62.5, 8, 12]);
  assert.deepEqual([row.weight, row.loadPercent], [85, undefined]);
  assert.deepEqual([skipped.name, skipped.weight], ["未做的动作", 10]);
});

test("a plan shared by the partner is finished by my own check-in", () => {
  const log = (owner, planId) => ({ owner, id: owner + planId, kind: "log", updated: today, data: { planId, started: 1, ended: 2 } });
  const plan = (id, owner, date = today) => ({ id, owner, data: { date } });
  const completions = planCompletions([log("me", "shared-a"), log("partner", "shared-a"), log("partner", "shared-b"), log("partner", "mine"), log("partner", "old")]);
  const owner = (item) => planCompletion(completions, item, "me", today)?.owner;
  assert.equal(owner(plan("shared-a", "partner")), "me");
  assert.equal(owner(plan("shared-b", "partner")), undefined);
  assert.equal(owner(plan("old", "partner", "2026-12-24")), "partner");
  assert.equal(owner(plan("mine", "me")), undefined);
});

test("a refused plan names the field, and a pasted link is taken out of its text", () => {
  const plan = { ...session([move("")], [[line(0, 1)]]).plan, exercises: [move(""), move("卧推"), move("划船", { sets: 0 })] };
  const problem = (change) => { const value = { ...plan, ...change }; return planProblem(value, cleanPlan(value).error.issues); };
  assert.equal(problem({}), "请检查「划船」的组数（1–30）。");
  assert.match(problem({ exercises: [move("卧推")], video: "https://www.example.com/x" }), /跟练链接只支持 https/);
  assert.match(problem({ exercises: [move("卧推")], title: "" }), /名称/);
  assert.equal(problem({ exercises: [move("")] }), "请至少添加一个动作或视频。");
  assert.match(problem({ exercises: [move("卧推", { repsMax: 5 })] }), /「卧推」的次数和次数上限/);
  assert.equal(pastedVideoLink("【练腿】 https://b23.tv/abc 来看"), "https://b23.tv/abc");
  assert.equal(pastedVideoLink("http://www.bilibili.com/video/BV1xx411c7mD"), "https://www.bilibili.com/video/BV1xx411c7mD");
  assert.equal(pastedVideoLink("https://youtu.be/x"), "https://youtu.be/x");
  assert.equal(pastedVideoLink("http://example.com/x"), "http://example.com/x");
  assert.equal(pastedVideoLink("https"), "https");
});

test("the personal rest between movements covers A1 to A2, not the rest between rounds", () => {
  const plan = (restSeconds) => session([move("A1", { block: "A", restSeconds }), move("A2", { block: "A", restSeconds }), move("B")], [[line(1, 1), line(1, 1)], [line(1, 1), line(1, 1)], [line(1, 1)]]).plan;
  const personal = { defaultRest: 90, warmupRest: 20, transitionRest: 0 };
  const rest = (value, from, to, options) => { const { kind, seconds } = restAfterSet(value, from, to, personal, options); return kind + seconds; };
  const [a1, a2, next, b] = [{ move: 0, row: 0 }, { move: 1, row: 0 }, { move: 0, row: 1 }, { move: 2, row: 0 }];
  for (const seconds of [60, undefined]) {
    assert.equal(rest(plan(seconds), a1, a2), "换动作0");
    assert.equal(rest(plan(seconds), a2, next), "轮间休息" + (seconds ?? 90));
  }
  assert.equal(rest(plan(), { move: 1, row: 1 }, b), "换动作0");
  assert.equal(rest(plan(60), { move: 1, row: 1 }, b), "组间休息60");
  assert.equal(rest(plan(), a2, next, { warmup: true }), "轮间休息20");
  assert.equal(rest(plan(), a1, a2, { override: 45 }), "换动作45");
  assert.equal(rest({ ...plan(), defaultRestSeconds: 40 }, a1, a2), "换动作40");
});

test("a movement added to a free workout starts from the count and weight of last time", () => {
  const log = (date, exercises, rows, planId = "") => ({ id: date, owner: "me", kind: "log", updated: date, data: { ...session(exercises, rows), date, planId } });
  const five = [line(102.5, 5), line(102.5, 5), line(102.5, 5)];
  const added = (logs, item = move("杠铃深蹲")) => { const { move: chosen, rows } = seedAddedMove(item, buildLoadHistory(logs, "me")); return [chosen.reps, ...rows.map((row) => row.weight + "x" + row.reps)]; };
  assert.deepEqual(added([log("2026-12-20", [move("杠铃深蹲")], [five])]), [5, "102.5x5", "102.5x5", "102.5x5"]);
  assert.deepEqual(added([log("2026-12-20", [move("杠铃深蹲")], [[line(80, 10), line(80, 12)]])]), [10, "80x10", "80x10", "80x10"]);
  assert.deepEqual(added([]), [10, "0x10", "0x10", "0x10"]);
  assert.deepEqual(added([log("2026-12-20", [move("杠铃深蹲", { reps: 8 })], [[line(80, 8), line(100, 6)]], "plan")]), [6, "80x8", "100x6", "100x6"]);
});

test("a movement added by mistake leaves the workout with its rows", () => {
  const next = removeMove(session([move("A"), move("B")], [[line(1, 1)], [line(2, 2, { done: false })]]), 1);
  assert.deepEqual([next.plan.exercises.map(({ name }) => name), next.rows.length], [["A"], 1]);
  const { started, ...rest } = removeMove(next, 0);
  assert.ok(draftSessionSchema.safeParse({ ...rest, started, clock: { elapsed: 0, runningSince: null } }).success);
});

test("lifting straps and weighted pull-ups are not assisted", () => {
  for (const name of ["助力带负重引体向上", "佩戴助力带引体向上", "辅助绳负重引体向上", "负重引体向上"]) assert.equal(recordsAssistance({ name }), false, name);
  for (const name of ["弹力带辅助引体向上", "辅助带引体向上", "助力引体向上", "辅助双杠臂屈伸"]) assert.equal(recordsAssistance({ name }), true, name);
});
