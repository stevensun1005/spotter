import type { Move } from "./model";

export type EffortScale = "rpe" | "rir";
/** Stored as RPE. RIR is the number of repetitions left in reserve. */
export const effortText = (rpe: number, scale: EffortScale) => scale === "rir" ? "RIR " + (10 - rpe) : "RPE " + rpe;

export function prescriptionText(move: Move, scale: EffortScale = "rpe") {
  return [
    move.loadPercent && "1RM 的 " + move.loadPercent.percent + "%（手填参考 " + move.loadPercent.reference + " " + move.loadPercent.unit + "）",
    move.targetRpe !== undefined && "目标 " + effortText(move.targetRpe, scale),
  ].filter(Boolean).join(" · ");
}
