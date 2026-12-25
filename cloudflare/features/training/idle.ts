import { pauseClock, workoutElapsed } from "./clock";
import type { Session } from "./model";

/** Three hours without a recorded set: the workout was most likely left open. The iPhone app uses the same limit. */
export const idleLimitMs = 3 * 3_600_000;
const kept = 10;

type Activity = { at: number; sets: string; elapsed?: number };

/** The recorded sets, whatever order their fields are in. */
const recorded = (data: Session) => {
  const text = JSON.stringify([data.finishedVideo, ...data.rows.map((row) =>
    row.map((line) => [line.done, line.weight, line.reps, line.seconds, line.rpe, line.kind, line.right?.weight, line.right?.reps]))]);
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 0x01000193);
  return (hash >>> 0).toString(36) + "." + text.length;
};

/** When this browser last recorded something in each unfinished workout. Saving a draft also happens without the user. */
export function makeWorkoutActivity(key: string) {
  let memory: Record<string, Activity> | undefined;

  function read() {
    if (memory) return memory;
    memory = {};
    try {
      const saved = JSON.parse(window.localStorage.getItem(key) || "{}") as Record<string, Activity> | null;
      for (const [id, item] of Object.entries(saved ?? {})) {
        if (Number.isSafeInteger(item?.at) && item.at > 0 && typeof item.sets === "string") {
          memory[id] = { at: item.at, sets: item.sets, elapsed: Number.isSafeInteger(item.elapsed) ? item.elapsed : undefined };
        }
      }
    } catch { /* Without storage the time is known only while this page is open. */ }
    return memory;
  }
  function write(next: Record<string, Activity>) {
    memory = Object.fromEntries(Object.entries(next).sort(([, a], [, b]) => b.at - a.at).slice(0, kept));
    try { window.localStorage.setItem(key, JSON.stringify(memory)); } catch { /* See above. */ }
  }

  return {
    touch(id: string, data: Session, at = Date.now()) { write({ ...read(), [id]: { at, sets: recorded(data), elapsed: workoutElapsed(data, at) } }); },
    /** `updated` is the stored copy's stamp. It counts when the sets were changed somewhere else. */
    last(id: string, data: Session, updated?: string) {
      const item = read()[id];
      if (item && item.sets === recorded(data)) return item.at;
      const stamp = updated ? Date.parse(updated) : NaN;
      return Number.isNaN(stamp) ? undefined : stamp;
    },
    /** The clock at that moment. Saves in between may already have added the hours since to the stored time. */
    elapsed(id: string, data: Session) {
      const item = read()[id];
      return item && item.sets === recorded(data) ? item.elapsed : undefined;
    },
    forget(id: string) {
      const { [id]: _removed, ...rest } = read();
      write(rest);
    },
  };
}

/**
 * The time of the last recorded set when the workout was left open, otherwise undefined. Cardio and follow-along videos
 * need no taps along the way, so only workouts with finished sets count.
 */
export function idleSince(data: Session, last: number | undefined, now = Date.now()) {
  if (last === undefined || data.cardio || !data.rows.some((row) => row.some((line) => line.done))) return;
  const since = Math.max(last, data.started);
  return now - since > idleLimitMs ? since : undefined;
}

/**
 * Sets the time of a workout that was left open back to its last recorded set, so the night in between is not training time.
 * `elapsed` is the clock at that set. Without it the time can be no longer than from the start to that set.
 */
export function settleIdle(data: Session, last: number | undefined, now = Date.now(), elapsed?: number): Session {
  const since = idleSince(data, last, now);
  if (since === undefined || !data.clock) return data;
  const stopped = pauseClock(data, since);
  const time = Math.min(workoutElapsed(stopped), elapsed ?? since - data.started);
  if (data.clock.runningSince == null && time === data.clock.elapsed) return data;
  return { ...stopped, clock: { elapsed: time, runningSince: null }, rest: undefined };
}
