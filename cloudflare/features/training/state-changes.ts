import type { Entry, State } from "@/shared/state";

/** Sent instead of the whole state when only the caller's own records changed since the revision they hold. */
export type StateChanges = { changes: { entries: Entry[]; removed: string[] } };

/** Changed records go first, newest first, as in the full state. Records the server no longer has are dropped. */
export function applyStateChanges(state: State, { changes }: StateChanges): State {
  const owner = state.me.id;
  const stale = new Set([...changes.removed, ...changes.entries.map((entry) => entry.id)]);
  if (!stale.size) return state;
  return { ...state, entries: [...changes.entries, ...state.entries.filter((entry) => entry.owner !== owner || !stale.has(entry.id))] };
}
