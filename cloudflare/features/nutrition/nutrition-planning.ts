import { emptyNutrition, type LibraryRow, type NutritionValues } from "@/features/library/model";
import { offsetDate, weekdayIndex } from "@/shared/dates";
import type { TrainingEntry } from "@/shared/state";
import { carbDays, type CarbCycle, type CarbDay, type CarbTrainingWeek } from "./nutrition-planning-schema";

export type MacroRatios = { protein: number; carbs: number; fat: number };

export function macroRatios({ protein, carbs, fat }: NutritionValues): MacroRatios {
  const energy = (protein + carbs) * 4 + fat * 9;
  if (!energy) return { protein: 25, carbs: 45, fat: 30 };
  const proteinShare = Math.floor(protein * 400 / energy);
  const carbShare = Math.floor(carbs * 400 / energy);
  return { protein: proteinShare, carbs: carbShare, fat: 100 - proteinShare - carbShare };
}

export function splitCalories(calories: number, ratios: MacroRatios, water: number): NutritionValues {
  return { calories, protein: Math.round(calories * ratios.protein / 400), carbs: Math.round(calories * ratios.carbs / 400),
    fat: Math.round(calories * ratios.fat / 900), water };
}

export const carbTargetShares = { 低碳: 0.8, 中碳: 1, 高碳: 1.2 } as const;

export function carbGramsFromTarget(carbs: number): CarbCycle["grams"] {
  const grams = (share: number) => Math.min(1500, Math.round(carbs * share));
  return { 低碳: grams(carbTargetShares.低碳), 中碳: grams(carbTargetShares.中碳), 高碳: grams(carbTargetShares.高碳) };
}

export function automaticCarbGrams(target: NutritionValues): CarbCycle["grams"] {
  const difference = target.carbs >= 0 && target.carbs <= 1500
    ? Math.min(Math.round(target.carbs * 0.1), Math.floor(Math.max(0, target.calories) * 0.05 / 4)) : 0;
  const grams = (offset: number) => difference === 0 ? target.carbs : Math.max(0, Math.min(1500, target.carbs + offset));
  return { 低碳: grams(-difference), 中碳: grams(0), 高碳: grams(difference) };
}

const highThreshold = { maintain: 50, recompose: 50, gain: 40, lose: 60 };
const activityThresholds = { sedentary: [0, 15], light: [0, 10], moderate: [5, 5], high: [10, 0] } as const;

export function carbWeekStart(date: string) {
  return offsetDate(date, -weekdayIndex(date));
}

export function matchesCarbTraining(training: CarbTrainingWeek | undefined, start: string): training is CarbTrainingWeek {
  return training?.start === start && Array.isArray(training.minutes) && training.minutes.length === 7 &&
    training.minutes.every((minutes) => Number.isInteger(minutes) && minutes >= 0 && minutes <= 360) &&
    (training.fixed === undefined || (Array.isArray(training.fixed) && training.fixed.length === 7 &&
      training.fixed.every((tier) => tier === null || carbDays.includes(tier))));
}

export function carbScheduleForWeek(rows: readonly LibraryRow[], cycle: CarbCycle, start: string, training?: CarbTrainingWeek): CarbDay[] {
  if (!cycle.auto) return cycle.days;
  const { overrides } = cycle.auto;
  const preference = rows.find((row) => row.kind === "targets")?.preference;
  const [highAdjustment, maxLowMinutes] = activityThresholds[preference?.activity ?? "light"];
  const highMinutes = highThreshold[preference?.goal ?? "maintain"] - highAdjustment;
  let days = cycle.days;
  if (matchesCarbTraining(training, start)) {
    const ranked = training.minutes.map((minutes, index) => ({ minutes, index }));
    const high = ranked.filter(({ minutes }) => minutes >= highMinutes)
      .sort((a, b) => b.minutes - a.minutes || a.index - b.index);
    const low = ranked.filter(({ minutes }) => minutes <= maxLowMinutes)
      .sort((a, b) => a.minutes - b.minutes || a.index - b.index);
    const pairs = Math.min(3, high.length, low.length);
    days = Array<CarbDay>(7).fill("中碳");
    high.slice(0, pairs).forEach(({ index }) => { days[index] = "高碳"; });
    low.slice(0, pairs).forEach(({ index }) => { days[index] = "低碳"; });
    // A day that has ended keeps the tier it had then. Only the remaining days follow the new ranking.
    training.fixed?.forEach((tier, index) => { if (tier) days[index] = tier; });
  }
  return days.map((day, index) => overrides[offsetDate(start, index)] ?? day);
}

export function recordedExerciseEnergy(rows: readonly LibraryRow[], date: string, ownLogs?: readonly TrainingEntry[]) {
  const entry = rows.find((row) => row.kind === "nutrition-energy" && row.id === date);
  if (entry?.kind !== "nutrition-energy") return 0;
  const ids = ownLogs && new Set(ownLogs.filter((log) => log.kind === "log" && log.data.date === date).map(({ id }) => id));
  return entry.workouts.reduce((total, item) => total + (!ids || ids.has(item.id) ? item.calories : 0), 0);
}

/** The cut stage in effect on a day. It replaces the calories of the saved targets until a later stage or until the plan is stopped. */
export function cutStageForDate(rows: readonly LibraryRow[], date: string) {
  const plan = rows.find((row) => row.kind === "nutrition-plan");
  return plan?.cut?.filter((stage) => stage.date <= date).slice().sort((a, b) => b.date.localeCompare(a.date))[0];
}

export function plannedTargetForDate(rows: readonly LibraryRow[], date: string, override?: CarbCycle | null,
  training?: CarbTrainingWeek): NutritionValues {
  const base = rows.find((row) => row.kind === "targets")?.values ?? emptyNutrition;
  const plan = rows.find((row) => row.kind === "nutrition-plan");
  const stage = cutStageForDate(rows, date);
  const target = stage ? splitCalories(stage.calories, macroRatios(base), base.water) : { ...base };
  const cycle = override === undefined ? plan?.carbCycle : override;
  if (cycle && target.calories > 0) {
    const kind = carbScheduleForWeek(rows, cycle, carbWeekStart(date), training)[weekdayIndex(date)];
    const grams = cycle.basis === "target"
      ? cycle.auto ? automaticCarbGrams(target) : carbGramsFromTarget(target.carbs) : cycle.grams;
    const carbs = grams[kind];
    // With only a calorie goal there is no carb goal to compare with, so the medium day stands for it.
    const reference = target.carbs || grams["中碳"];
    return { ...target, calories: Math.max(0, target.calories + 4 * (carbs - reference)), carbs };
  }
  return target;
}

export function targetForDate(rows: readonly LibraryRow[], date: string, ownLogs?: readonly TrainingEntry[],
  training?: CarbTrainingWeek): NutritionValues {
  const target = plannedTargetForDate(rows, date, undefined, training);
  if (target.calories > 0) target.calories += recordedExerciseEnergy(rows, date, ownLogs);
  return target;
}
