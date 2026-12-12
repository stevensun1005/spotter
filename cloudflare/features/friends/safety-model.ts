import { z } from "zod";

const personId = z.string().trim().min(1).max(120);
const expectedOwner = z.string().min(1).max(250).optional();

export const reportReasons = ["harassment", "inappropriate", "impersonation", "spam", "other"] as const;
export const reportReasonLabels: Record<ReportReason, string> = {
  harassment: "骚扰或辱骂",
  inappropriate: "不当的昵称、头像或记录内容",
  impersonation: "冒充他人",
  spam: "垃圾信息或广告",
  other: "其他",
};
export const reportDetailsLimit = 300;

export const safetyMutationSchema = z.discriminatedUnion("action", [
  z.object({ action: z.literal("block"), id: personId, expectedOwner }).strict(),
  z.object({ action: z.literal("unblock"), id: personId, expectedOwner }).strict(),
  z.object({
    action: z.literal("report"), id: personId, reason: z.enum(reportReasons),
    details: z.string().trim().refine((value) => [...value].length <= reportDetailsLimit).optional(),
    block: z.boolean().optional(), expectedOwner,
  }).strict(),
]);

export type ReportReason = typeof reportReasons[number];
export type SafetyMutation = z.infer<typeof safetyMutationSchema>;
export type BlockedPerson = { id: string; name: string; blockedAt: string };
export type SafetyState = { blocked: BlockedPerson[]; reported?: true };
