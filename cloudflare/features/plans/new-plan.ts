import { readWorkoutPreferences, type WorkoutPreferences } from "@/features/settings/workout-prefs";
import { planBlank, type Move } from "./model";

/** The sets, repetitions and unit this account starts a new move with. */
export function newMoveValues(prefs: WorkoutPreferences = readWorkoutPreferences()): Pick<Move, "sets" | "reps" | "unit"> {
  return { sets: prefs.newSets, reps: prefs.newReps, unit: prefs.defaultUnit };
}

/** An empty plan to fill in by hand. Its first move starts with the account's own values. */
export function startPlan(date: string) {
  const plan = planBlank(date);
  return { ...plan, exercises: plan.exercises.map((move) => ({ ...move, ...newMoveValues() })) };
}
