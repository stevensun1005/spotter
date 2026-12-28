import type { TrainingEntry } from "@/shared/state";
import { isWarmupMove } from "@/features/training/sequence";
import { setVolumeKg, toKg } from "@/features/training/volume";
import type { Move } from "@/features/plans/model";
import type { SetLine } from "@/features/training/model";
import { canonicalCatalogueId, parsePlanMove, recordsAssistance } from "./move-name";

export type MaxFormula = "epley" | "brzycki";

export function estimatedMax(weight: number, reps: number, formula: MaxFormula = "epley") {
  if (weight <= 0 || reps < 1 || reps > 10) return null;
  if (reps === 1) return weight;
  return formula === "brzycki" ? weight * 36 / (37 - reps) : weight * (1 + reps / 30);
}

function setMetrics(line: SetLine, move: Move, formula: MaxFormula) {
  const left = toKg(line.weight, move.unit);
  const right = toKg(line.right?.weight ?? 0, move.unit);
  const warmup = line.kind === "warmup" || isWarmupMove(move);
  return {
    volume: setVolumeKg(line, move),
    // A warm-up set is no record, as on the statistics page. The load of a weighted hold is.
    weight: warmup ? null : Math.max(left, right),
    // A timed set has no repetitions to estimate from, even when an old count is stored with it.
    max: line.seconds > 0 || warmup || recordsAssistance(move) ? null
      : Math.max(estimatedMax(left, line.reps, formula) ?? 0, estimatedMax(right, line.right?.reps ?? 0, formula) ?? 0) || null,
  };
}

const nameKey = (name: string) => parsePlanMove(name).name.normalize("NFKC").toLowerCase();

/** `names` are other names of the same exercise, such as the English one. A pasted plan can hold either without an ID. */
export function exerciseHistory(name: string, logs: TrainingEntry[], owner: string, catalogueId?: string, formula: MaxFormula = "epley", names: string[] = []) {
  const known = new Set([name, ...names].map(nameKey));
  const canonicalId = catalogueId && canonicalCatalogueId(catalogueId);
  return logs.filter((log) => log.kind === "log" && log.owner === owner).flatMap((log) =>
    log.data.plan.exercises.flatMap((move, index) => {
      const matches = canonicalId && move.catalogueId
        ? canonicalId === canonicalCatalogueId(move.catalogueId)
        : [move.name, move.sourceName].some((candidate) => candidate && known.has(nameKey(candidate)));
      if (!matches) return [];
      const sets = (log.data.rows[index] ?? []).filter((line) => line.done).map((line) => ({ line, ...setMetrics(line, move, formula) }));
      const weights = sets.flatMap(({ weight }) => weight === null ? [] : [weight]);
      return sets.length ? [{
        id: log.id + ":" + index, title: log.data.plan.title, date: log.data.date, started: log.data.started,
        unit: move.unit, sets, volume: sets.reduce((sum, item) => sum + item.volume, 0),
        weight: weights.length ? Math.max(...weights) : null, max: Math.max(...sets.map((item) => item.max ?? 0)) || null,
      }] : [];
    })
  ).sort((a, b) => b.date.localeCompare(a.date) || b.started - a.started);
}
export type ExerciseSession = ReturnType<typeof exerciseHistory>[number];
