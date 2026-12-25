import type { Move } from "@/features/plans/model";
import type { SetLine } from "./model";

export const toKg = (weight: number, unit: Move["unit"]) => unit === "lb" ? weight * 0.45359237 : weight;

type Load = Pick<Move, "name" | "cue">;

// People write 单臂 or 每手 in the name or in the cue. The iPhone reads both together too, so both show the same volume.
export function isPerSideLoad(move: Load) {
  const text = move.name + " " + (move.cue ?? "");
  if (/总重|合计|总次数|(?:只做|仅做?)[左右]/.test(text)) return false;
  return /每手|单手|每侧(?:重量|配重|负重)|单臂|双(?:绳索|滑轮).*推胸|\b(?:single|one)[ -]arm\b/i.test(text);
}

export function setVolumeKg(line: SetLine, move: Load & Pick<Move, "unit">) {
  const load = line.weight * line.reps;
  const total = line.right
    ? load + line.right.weight * line.right.reps
    : load * (load > 0 && isPerSideLoad(move) ? 2 : 1);
  return toKg(total, move.unit);
}
