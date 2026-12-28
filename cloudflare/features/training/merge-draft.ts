import { workoutElapsed } from "./clock";
import { draftSessionSchema, sessionTotals, type Session } from "./model";

const moveKey = (session: Session) => JSON.stringify(session.plan.exercises.map(({ name, catalogueId, unit }) => [name, catalogueId, unit]));

/**
 * Combines two copies of one unfinished workout that were changed on different devices.
 * A set that either copy marked as done stays done. With different exercises, the copy with more done sets is kept whole.
 */
export function mergeDrafts(local: Session, cloud: Session, now = Date.now()): Session {
  const clock = local.clock && { elapsed: Math.max(workoutElapsed(local, now), workoutElapsed(cloud, now)),
    runningSince: local.clock.runningSince === null ? null : now };
  if (moveKey(local) !== moveKey(cloud)) {
    const [mine, theirs] = [sessionTotals(local).sets, sessionTotals(cloud).sets];
    return { ...(theirs > mine || theirs === mine && cloud.rows.length > local.rows.length ? cloud : local), ...(clock && { clock }) };
  }
  const rows = local.rows.map((row, move) => Array.from({ length: Math.max(row.length, cloud.rows[move].length) }, (_, set) => {
    const [mine, theirs] = [row[set], cloud.rows[move][set]];
    return !mine || theirs?.done && !mine.done ? theirs : mine;
  }));
  return {
    ...cloud, ...local, rows, note: local.note || cloud.note, ...(clock && { clock }),
    plan: { ...local.plan, exercises: local.plan.exercises.map((move, i) => ({ ...move, sets: rows[i].length })) },
  };
}

/** Compares the stored content, whatever order the fields are in. */
export function sameDraft(a: Session, b: Session) {
  const [one, two] = [draftSessionSchema.safeParse(a), draftSessionSchema.safeParse(b)];
  return one.success && two.success && JSON.stringify(one.data) === JSON.stringify(two.data);
}

/** Whether two copies show the same exercises, sets and note. */
export function sameProgress(a: Session, b: Session) {
  return moveKey(a) === moveKey(b) && a.note === b.note && JSON.stringify(a.rows) === JSON.stringify(b.rows);
}
