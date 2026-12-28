import type { Membership } from "@/features/pair/server";
import { upcomingAppointments, waitingInvitation } from "@/features/friends/appointments";
import { friendDateLimited } from "@/features/friends/server";

// Raise this when the same stored data starts to produce a different response.
const format = 1;
// Writes are stamped by whichever server handled them. Reading slightly before the known stamp covers clock differences.
const overlapMs = 5_000;

/** Plans a coach sent to this person that are neither accepted nor declined. */
export const waitingCoachPlans = "SELECT COUNT(*) AS count FROM coaching_assignments WHERE student_id = ? AND status = 'pending'";

export type StateRevision = { shared: string; own: string };

/**
 * Identifies everything GET /api/workout depends on without reading the training records.
 * `own` is the caller's newest write, `shared` covers the rest: the pair, the partner's visible records, templates,
 * body profiles, the next training invitation, the arranged dates, plans from a coach that wait for an answer, the date and the requested scope. Every write to `entries` stamps `updated` and deletions leave a row.
 */
export async function stateRevision(db: D1Database, me: { id: string; name: string }, member: Membership | null,
  today: string, scope: string): Promise<StateRevision> {
  const partner = member?.partnerId ?? "";
  const row = await db.prepare(
    "SELECT (SELECT MAX(updated) FROM entries WHERE owner = ?) AS own, " +
    // A partner's draft never reaches the caller, so an ongoing workout there must not invalidate this state.
    "(SELECT updated FROM entries WHERE owner = ? AND kind NOT IN ('draft', 'deleted-draft') ORDER BY updated DESC LIMIT 1) AS partner, " +
    "(SELECT COUNT(*) || ' ' || MAX(updated) FROM personal_library WHERE owner = ? AND kind = 'template') AS templates, " +
    "(SELECT GROUP_CONCAT(owner || ' ' || updated) FROM personal_library WHERE kind = 'body-profile' AND owner IN (?, ?)) AS profiles, " +
    "(SELECT id " + waitingInvitation + ") AS invitation, " +
    "(SELECT group_concat(id || ' ' || status || ' ' || starts_at) FROM (SELECT id, status, starts_at " + upcomingAppointments + ")) AS appointments, (" + waitingCoachPlans + ") AS coachPlans, " +
    friendDateLimited("?") + " AS recentOnly"
  ).bind(me.id, partner, me.id, me.id, partner, me.id, member?.connectionId ?? "", Date.now(),
    member?.connectionId ?? "", me.id, me.id, Date.now(), me.id, me.id, me.id, partner)
    .first<{ own: string | null } & Record<string, unknown>>();
  const { own, ...rest } = row ?? { own: null };
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(
    JSON.stringify([format, scope, today, me.id, me.name, member, rest])));
  return { shared: Array.from(new Uint8Array(digest, 0, 16), (byte) => byte.toString(16).padStart(2, "0")).join(""), own: own ?? "0" };
}

// Weak, because Cloudflare compresses the body on the way out.
export const revisionTag = ({ shared, own }: StateRevision) => `W/"${shared}.${own}"`;

export function parseRevisionTag(value?: string | null): StateRevision | undefined {
  const match = value?.match(/^(?:W\/)?"([a-f0-9]{32})\.([0-9TZ:.-]{1,40})"$/);
  return match ? { shared: match[1], own: match[2] } : undefined;
}

/** First stamp to read for the changes after `known`, or undefined when the whole state is needed. */
export function changesFrom(known: StateRevision | undefined, current: StateRevision) {
  if (!known || known.shared !== current.shared || !(known.own < current.own)) return undefined;
  const stamp = Date.parse(known.own);
  return Number.isFinite(stamp) ? new Date(stamp - overlapMs).toISOString() : undefined;
}
