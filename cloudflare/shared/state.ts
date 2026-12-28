import type { AnatomyVariant } from "@/features/body/profile";
import type { Plan } from "@/features/plans/model";
import type { Session } from "@/features/training/model";

export type Person = { id: string; name: string; anatomyVariant?: AnatomyVariant };
export type Checkin = { date: string; count: number };
export type Pair = {
  connectionId?: string;
  invite: string | null;
  partner: Person | null;
  partnerCheckins?: Checkin[];
  partnerCheckinsFrom?: string;
  partnerTrainingShared?: boolean;
  /** The next training invitation from the partner that still needs an answer. */
  invitation?: { id: string; startsAt: number };
  /** Dates that are still ahead: agreed, invited by the person, declined or cancelled. Soonest first. */
  appointments?: { id: string; startsAt: number; status: "pending" | "accepted" | "declined" | "cancelled" }[];
};
type EntryBase = { id: string; owner: string; updated: string };
export type PlanEntry = EntryBase & { kind: "plan"; data: Plan };
export type TrainingEntry = EntryBase & { kind: "draft" | "log"; data: Session };
export type CheerEntry = EntryBase & { kind: "cheer"; data: { date: string } };
export type Entry = PlanEntry | TrainingEntry | CheerEntry;
export type State = { me: Person; room: Pair | null; entries: Entry[];
  /** How many plans from a coach wait for this person's answer. Left out when there are none. */
  coachPlans?: number };

export function isTraining(entry: Entry): entry is TrainingEntry {
  return entry.kind === "draft" || entry.kind === "log";
}
