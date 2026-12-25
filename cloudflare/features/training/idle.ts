import { pauseClock } from "./clock";
import type { Session } from "./model";

/** Three hours without a recorded set: the workout was most likely left open. The iPhone app uses the same limit. */
export const idleLimitMs = 3 * 3_600_000;
const kept = 10;

type Activity = { at: number; sets: string };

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
        if (Number.isSafeInteger(item?.at) && item.at > 0 && typeof item.sets === "string") memory[id] = { at: item.at, sets: item.sets };
      }
    } catch { /* Without storage the time is known only while this page is open. */ }
    return memory;
  }
  function write(next: Record<string, Activity>) {
    memory = Object.fromEntries(Object.entries(next).sort(([, a], [, b]) => b.at - a.at).slice(0, kept));
    try { window.localStorage.setItem(key, JSON.stringify(memory)); } catch { /* See above. */ }
  }

  return {
    touch(id: string, data: Session, at = Date.now()) { write({ ...read(), [id]: { at, sets: recorded(data) } }); },
    /** `updated` is the stored copy's stamp. It counts when the sets were changed somewhere else. */
    last(id: string, data: Session, updated?: string) {
      const item = read()[id];
      if (item && item.sets === recorded(data)) return item.at;
      const stamp = updated ? Date.parse(updated) : NaN;
      return Number.isNaN(stamp) ? undefined : stamp;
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

/** Stops the clock of a workout that was left open at its last recorded set, so the night in between is not training time. */
export function settleIdle(data: Session, last: number | undefined, now = Date.now()): Session {
  const since = idleSince(data, last, now);
  if (since === undefined || data.clock?.runningSince == null) return data;
  return { ...pauseClock(data, since), rest: undefined };
}
