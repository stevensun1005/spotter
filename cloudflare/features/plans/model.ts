import { z } from "zod";
import { dateSchema } from "@/shared/dates";
import { canonicalCatalogueId, canonicalMoveName, parsePlanMove } from "@/features/exercises/move-name";
import { normalizeTempo, tempoMaxLength } from "@/features/exercises/tempo";

export const categories = ["力量训练", "有氧训练", "拉伸恢复", "跟练视频", "其他"] as const;
export function isFollowAlong(plan: { category: string; video: string }) {
  return plan.category === "跟练视频" || Boolean(plan.video.trim());
}
const text = (max: number) => z.string().trim().min(1).max(max);
export const loadPercentSchema = z.object({
  percent: z.number().finite().min(1).max(150),
  reference: z.number().finite().positive().max(2000),
  unit: z.enum(["kg", "lb"]),
}).strict();
export function prescribedWeight(load: z.infer<typeof loadPercentSchema>, unit: "kg" | "lb") {
  const converted = load.reference * (load.unit === unit ? 1 : load.unit === "lb" ? 0.45359237 : 1 / 0.45359237);
  return Math.round(converted * load.percent / 100 * 100) / 100;
}
export const planMoveSchema = z.object({
  name: text(100).transform(canonicalMoveName),
  catalogueId: z.string().regex(/^\d{4,6}$/).transform(canonicalCatalogueId).optional(),
  block: z.string().regex(/^[A-Z](?:-[2-9]|-[12]\d|-30)?$/).optional(),
  station: text(60).optional(),
  cue: text(220).optional(),
  tempo: text(tempoMaxLength).transform(normalizeTempo).optional(),
  sourceSlot: z.string().regex(/^[A-Z](?:\d+|-warmup)?$/).optional(),
  sourceName: text(100).optional(),
  sets: z.number().int().min(1).max(30),
  reps: z.number().int().min(0).max(999),
  weight: z.number().min(0).max(2000),
  unit: z.enum(["kg", "lb"]),
  seconds: z.number().int().min(0).max(18000),
  restSeconds: z.number().int().min(0).max(600).optional(),
  repsMax: z.number().int().min(1).max(999).optional(),
  targetRpe: z.number().min(1).max(10).multipleOf(0.5).optional(),
  loadPercent: loadPercentSchema.optional(),
  fixedLoad: z.literal(true).optional(),
}).refine(({ reps, repsMax }) => repsMax === undefined || reps > 0 && repsMax >= reps)
  .transform((item, context) => {
    if (!item.loadPercent) return item;
    const weight = prescribedWeight(item.loadPercent, item.unit);
    if (weight > 2000) {
      context.addIssue({ code: "custom", message: "百分比处方换算后的重量超出允许范围。" });
      return z.NEVER;
    }
    return { ...item, weight };
  });
export const videoUrl = z.string().max(1200).refine((value) => {
  if (!value) return true;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && !url.username && !url.password &&
      /^(?:(?:www\.|m\.)?(?:youtube\.com|bilibili\.com)|youtu\.be|b23\.tv)$/.test(url.hostname);
  } catch {
    return false;
  }
});
export const planSchema = z.object({
  title: text(100),
  date: dateSchema,
  templateId: z.string().uuid().optional(),
  ownExercises: z.literal(true).optional(),
  programId: z.string().uuid().optional(),
  programSessionId: z.string().uuid().optional(),
  phaseId: z.string().uuid().optional(),
  week: z.number().int().min(1).max(104).optional(),
  day: z.number().int().min(1).max(7).optional(),
  category: z.enum(categories),
  minutes: z.number().int().min(0).max(720),
  durationNote: z.string().trim().max(380).optional(),
  defaultRestSeconds: z.number().int().min(0).max(600).optional(),
  shared: z.boolean(),
  video: videoUrl,
  exercises: z.array(planMoveSchema).max(30),
}).refine((value) => value.exercises.length > 0 || value.video.length > 0, "请至少添加一个动作或视频。");

export type Move = z.infer<typeof planMoveSchema>;
export type Plan = z.infer<typeof planSchema>;

export type PlannedWorkout = { id: string; data: Plan };

export const moveBlank = (): Move => ({ name: "", sets: 3, reps: 10, weight: 0, unit: "kg", seconds: 0 });
export const planBlank = (date: string): Plan => ({
  title: "", date, category: "力量训练", minutes: 0, shared: false, video: "", exercises: [moveBlank()],
});
export const examples = (date: string): Plan => ({
  ...planBlank(date),
  title: "上肢力量训练",
  minutes: 45,
  exercises: [
    { ...moveBlank(), name: "哑铃卧推", weight: 12, reps: 10 },
    { ...moveBlank(), name: "坐姿划船", weight: 25, reps: 12 },
    { ...moveBlank(), name: "哑铃肩推", weight: 8, reps: 10 },
    { ...moveBlank(), name: "哑铃弯举", weight: 6, reps: 12 },
  ],
});

/** A set is counted or timed. Typing one clears the other, so a hold is never credited with repetitions nobody did. */
export function countOrTime<T extends Pick<Move, "reps" | "repsMax" | "seconds">>(move: T, next: Partial<Pick<Move, "reps" | "seconds">>): T {
  const changed = { ...move, ...next };
  if (next.seconds) return { ...changed, reps: 0, repsMax: undefined };
  if (next.reps) return { ...changed, seconds: 0, repsMax: move.repsMax && move.repsMax >= next.reps ? move.repsMax : undefined };
  if (next.seconds === 0 && move.seconds > 0 && !move.reps) return { ...changed, reps: moveBlank().reps };
  return next.reps === undefined ? changed : { ...changed, repsMax: undefined };
}

export function cleanPlan(value: Plan, { preserveQualifiers = false } = {}) {
  const exercises = value.exercises.filter((item) => item.name.trim()).map((item) => {
    const parsed = parsePlanMove(item.name, { preserveQualifiers });
    return {
      ...item, ...(item.seconds > 0 && { reps: 0, repsMax: undefined }), name: parsed.name, station: item.station?.trim() || undefined,
      cue: item.cue?.trim() || parsed.cue, block: item.block ?? parsed.sourceSlot?.[0],
      sourceSlot: item.sourceSlot ?? parsed.sourceSlot,
    };
  });
  return planSchema.safeParse({ ...value, exercises });
}
