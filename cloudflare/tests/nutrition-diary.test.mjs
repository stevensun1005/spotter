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

const { automaticCarbGrams, carbGramsFromTarget, carbScheduleForWeek, macroRatios, plannedTargetForDate, splitCalories, targetForDate, recordedExerciseEnergy } = await import("../features/nutrition/nutrition-planning.ts");
const { libraryDay, libraryScope, scopeBackup, emptyBackup } = await import("../features/data/model.ts");
const { libraryItem } = await import("../features/library/model.ts");

const target = { kind: "targets", targetWeightKg: 75, values: { calories: 2200, protein: 100, carbs: 315, fat: 60, water: 2000 } };
const planning = { kind: "nutrition-plan", cut: [{ date: "2026-11-23", calories: 2000 }, { date: "2026-12-07", calories: 1900 }],
  carbCycle: { days: ["高碳", "低碳", "中碳", "中碳", "高碳", "低碳", "中碳"], grams: { 低碳: 180, 中碳: 230, 高碳: 300 } } };
const workoutId = "11111111-2222-4333-8444-555555555555";
const energy = { kind: "nutrition-energy", id: "2026-11-23", workouts: [{ id: workoutId, calories: 275 }] };

test("dated nutrition targets combine phases, weekday carbs and explicit exercise allowances", () => {
  const rows = [target, planning, energy];
  assert.equal(targetForDate(rows, "2026-11-23", []).calories, 2060);
  assert.equal(targetForDate(rows, "2026-11-23", [{ id: workoutId, kind: "log", data: { date: "2026-11-23" } }]).calories, 2335);
  assert.equal(targetForDate(rows, "2026-11-24").carbs, 180);
  assert.ok(targetForDate(rows, "2026-12-07").protein < targetForDate(rows, "2026-11-23").protein);
  assert.equal(targetForDate(rows, "2026-11-23").water, 2000);
  assert.equal(recordedExerciseEnergy(rows, "2026-11-24"), 0);
  assert.deepEqual(splitCalories(1600, { protein: 25, carbs: 50, fat: 25 }, 1800),
    { calories: 1600, protein: 100, carbs: 200, fat: 44, water: 1800 });
  assert.equal(Object.values(macroRatios(target.values)).reduce((a, b) => a + b), 100);
});

test("nutrition configuration is validated and included in the right backup scope", () => {
  for (const item of [target, planning, energy]) assert.ok(libraryItem.safeParse(item).success);
  assert.equal(libraryItem.safeParse({ ...energy, workouts: [energy.workouts[0], energy.workouts[0]] }).success, false);
  assert.equal(libraryItem.safeParse({ ...planning, cut: [planning.cut[0], planning.cut[0]] }).success, false);
  assert.equal(libraryDay(energy), "2026-11-23");
  assert.equal(libraryDay(planning), null);
  assert.equal(libraryScope(energy), "nutrition");
  assert.deepEqual(scopeBackup({ ...emptyBackup(), library: [target, planning, energy] }, "nutrition").library, [target, planning, energy]);
});

test("linked carb cycle follows current goals and cut phases without changing explicit exercise allowances", () => {
  const linked = { ...planning, carbCycle: { ...planning.carbCycle, basis: "target" } };
  const rows = [target, linked, energy];
  const monday = "2026-11-23";
  assert.equal(libraryItem.parse(linked).carbCycle.basis, "target");
  assert.equal(libraryItem.parse(planning).carbCycle.basis, undefined);
  assert.deepEqual(carbGramsFromTarget(1500), { 低碳: 1200, 中碳: 1500, 高碳: 1500 });
  assert.equal(plannedTargetForDate(rows, monday, null).carbs, 285);
  assert.equal(plannedTargetForDate(rows, monday, linked.carbCycle).calories, 2228);
  assert.deepEqual(targetForDate(rows, monday), { calories: 2503, carbs: 342, protein: 90, fat: 56, water: 2000 });
  const changed = { ...target, values: { ...target.values, calories: 2400, carbs: 365 } };
  assert.equal(targetForDate([changed, linked], monday).carbs, 360);
  assert.equal(targetForDate([changed, planning], monday).carbs, 300);
  assert.equal(targetForDate([linked], "2026-11-22").calories, 0);
});

test("a calorie-only goal keeps its calories on a medium day of a fixed-gram carb cycle", () => {
  const calories = { ...target, values: { calories: 2000, protein: 0, carbs: 0, fat: 0, water: 0 } };
  const plan = { kind: "nutrition-plan", carbCycle: planning.carbCycle };
  const energyOn = (date) => plannedTargetForDate([calories, plan], date).calories;
  assert.equal(energyOn("2026-11-25"), 2000);
  assert.equal(energyOn("2026-11-23"), 2000 + 4 * (300 - 230));
  assert.equal(energyOn("2026-11-24"), 2000 - 4 * (230 - 180));
});

test("automatic cycle balances training and lower-load days using the saved goal and activity", () => {
  const cycle = { ...planning.carbCycle, auto: { overrides: {} } };
  const start = "2026-11-23";
  const week = { start, minutes: [52, 0, 43, 8, 70, 12, 0] };
  const tiers = (goal, activity) => carbScheduleForWeek([{ ...target, preference: { goal, activity } }], cycle, start, week);
  assert.deepEqual(tiers("maintain", "light"), ["高碳", "低碳", "中碳", "中碳", "高碳", "中碳", "低碳"]);
  assert.deepEqual(tiers("lose", "light"), ["中碳", "低碳", "中碳", "中碳", "高碳", "中碳", "中碳"]);
  assert.deepEqual(tiers("gain", "light"), ["高碳", "低碳", "高碳", "低碳", "高碳", "中碳", "低碳"]);
  assert.deepEqual(tiers("gain", "high"), ["高碳", "低碳", "中碳", "中碳", "高碳", "中碳", "低碳"]);
  assert.deepEqual(carbScheduleForWeek([target], cycle, start, { start, minutes: Array(7).fill(0) }), Array(7).fill("中碳"));
  assert.deepEqual(carbScheduleForWeek([target], cycle, start, { start, minutes: Array(7).fill(70) }), Array(7).fill("中碳"));
  assert.deepEqual(carbScheduleForWeek([target], cycle, start, { start, minutes: [361, 0, 0, 0, 80, 0, 0] }), cycle.days);
});

test("automatic carb overrides affect only one date and directly recalculate planned and final energy", () => {
  const start = "2026-11-23";
  const current = { start, minutes: [50, 30, 0, 0, 0, 0, 0] };
  const saved = { kind: "nutrition-plan", carbCycle: {
    days: Array(7).fill("中碳"), grams: carbGramsFromTarget(315), basis: "target",
    auto: { overrides: { [start]: "低碳" } },
  } };
  assert.deepEqual(libraryItem.parse(saved).carbCycle.auto, saved.carbCycle.auto);
  assert.equal(libraryItem.safeParse({ ...saved, carbCycle: { ...saved.carbCycle, auto: { overrides: { "2026-02-29": "低碳" } } } }).success, false);
  assert.deepEqual(automaticCarbGrams(target.values), { 低碳: 288, 中碳: 315, 高碳: 342 });
  assert.deepEqual(automaticCarbGrams({ ...target.values, carbs: 315.3 }), { 低碳: 288.3, 中碳: 315.3, 高碳: 342.3 });
  const shifted = { ...target.values, calories: 2092, carbs: 288 };
  const rows = [target, saved, energy];
  assert.deepEqual(plannedTargetForDate(rows, start, undefined, current), shifted);
  assert.deepEqual(targetForDate(rows, start, undefined, current), { ...shifted, calories: 2367 });
  assert.deepEqual(plannedTargetForDate(rows, start), shifted);
  assert.deepEqual(plannedTargetForDate(rows, "2026-11-30", undefined, current), target.values);
  assert.deepEqual(plannedTargetForDate([{ ...target, values: { ...target.values, carbs: 1600 } }, saved], start, undefined, current),
    { ...target.values, carbs: 1600 });
  const moved = { ...current, minutes: [0, 75, 30, 0, 0, 0, 0] };
  assert.equal(plannedTargetForDate(rows, "2026-11-24", undefined, current).calories, 2200);
  assert.equal(plannedTargetForDate(rows, "2026-11-24", undefined, moved).calories, 2308);
  assert.equal(plannedTargetForDate([target, { ...saved, carbCycle: { ...saved.carbCycle, basis: undefined } }], start, undefined, current).carbs, 252);
});
