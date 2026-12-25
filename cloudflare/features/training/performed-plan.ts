import { recordsAssistance } from "@/features/exercises/move-name";
import { prescribedWeight, type Move, type Plan } from "@/features/plans/model";
import type { Session, SetLine } from "./model";

const sameSet = (a: SetLine, b: SetLine) => a.weight === b.weight && a.reps === b.reps && a.seconds === b.seconds;

/** The set that was repeated most often. Of equally frequent ones, the heaviest, and with an assisted machine the last. */
function typicalSet(move: Move, sets: readonly SetLine[]) {
  const times = (line: SetLine) => sets.filter((other) => sameSet(line, other)).length;
  const assisted = recordsAssistance(move);
  return sets.reduce((best, line) => times(line) > times(best) ||
    times(line) === times(best) && (assisted || line.weight >= best.weight) ? line : best);
}

function performedMove(move: Move, rows: readonly SetLine[]): Move | undefined {
  const done = rows.filter((line) => line.done);
  const work = done.filter((line) => !line.kind);
  const sets = work.length ? work : done;
  if (!sets.length) return;
  const { weight, reps, seconds } = typicalSet(move, sets);
  const performed: Move = { ...move, sets: sets.length, weight };
  if (seconds) Object.assign(performed, { seconds, reps: 0, repsMax: undefined });
  // Within the planned range the range itself stays.
  else if (reps && !(move.repsMax && reps >= move.reps && reps <= move.repsMax)) Object.assign(performed, { reps, repsMax: undefined, seconds: 0 });
  if (move.loadPercent && prescribedWeight(move.loadPercent, move.unit) !== weight) performed.loadPercent = undefined;
  return performed;
}

/** The plan of a finished workout with the sets that were done. The numbers typed during a workout only change its rows. */
export function performedPlan({ plan, planId, rows }: Session): Plan {
  const exercises = plan.exercises.flatMap((move, index) => performedMove(move, rows[index] ?? []) ?? (planId ? [move] : []));
  return exercises.length ? { ...plan, exercises } : plan;
}
