import type { Move } from "@/features/plans/model";
import { parsePlanMove } from "@/features/exercises/move-name";
import type { SetLine } from "./model";

const kgPerLb = 0.45359237;
export const toKg = (weight: number, unit: Move["unit"]) => unit === "lb" ? weight * kgPerLb : weight;

/** Pounds go back to the plate weight they came from: 135 lb is stored as 61.23 kg, which alone would give 134.99. */
export function convertWeight(weight: number, from: Move["unit"], to: Move["unit"]) {
  if (from === to) return weight;
  if (to === "kg") return Math.round(weight * kgPerLb * 100) / 100;
  const pounds = weight / kgPerLb;
  const plate = Math.round(pounds * 2) / 2;
  return Math.abs(pounds - plate) <= 0.0111 ? plate : Math.round(pounds * 100) / 100;
}

type Load = Pick<Move, "name" | "cue">;

// People write 每手 in the name or in the cue. 单臂 counts only in the name, because a cue such as 单臂扶稳 is about balance.
// The iPhone follows the same rule, so both show the same volume.
export function isPerSideLoad(move: Load) {
  const text = move.name + " " + (move.cue ?? "");
  if (/总重|合计|总次数|(?:只做|仅做?)[左右]/.test(text)) return false;
  return /每手|单手|每侧(?:重量|配重|负重)/.test(text) ||
    // A1 哑铃推举 · 单臂扶稳 holds its cue in the name.
    /单臂|双(?:绳索|滑轮).*推胸|\b(?:single|one)[ -]arm\b/i.test(parsePlanMove(move.name, { preserveQualifiers: true }).name);
}

export function setVolumeKg(line: SetLine, move: Load & Pick<Move, "unit">) {
  // A timed set can still hold a repetition count from before it was timed. The screens show only its seconds.
  if (line.seconds > 0) return 0;
  const load = line.weight * line.reps;
  const total = line.right
    ? load + line.right.weight * line.right.reps
    : load * (load > 0 && isPerSideLoad(move) ? 2 : 1);
  return toKg(total, move.unit);
}
