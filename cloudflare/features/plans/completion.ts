import type { TrainingEntry } from "@/shared/state";

export function planCompletions(entries: readonly TrainingEntry[]) {
  const completions = new Map<string, Map<string, TrainingEntry>>();
  for (const entry of entries) {
    const { planId, ended, started } = entry.data;
    if (entry.kind !== "log" || !planId) continue;

    let own = completions.get(entry.owner);
    if (!own) {
      own = new Map();
      completions.set(entry.owner, own);
    }
    const previous = own.get(planId);
    if (!previous || (ended ?? started) > (previous.data.ended ?? previous.data.started)) {
      own.set(planId, entry);
    }
  }
  return completions;
}

/**
 * The check-in that finishes a plan for `me`. A plan shared by the buddy is finished by my own check-in.
 * Theirs only closes it once its day is over, so I can still do it with them or after them.
 */
export function planCompletion(completions: ReturnType<typeof planCompletions>, plan: { id: string; owner: string; data: { date: string } }, me: string, today: string) {
  const own = completions.get(me)?.get(plan.id);
  if (own || plan.owner === me || plan.data.date >= today) return own;
  return completions.get(plan.owner)?.get(plan.id);
}
