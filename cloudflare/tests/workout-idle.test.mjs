import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });
const { idleSince, makeWorkoutActivity, settleIdle } = await import("../features/training/idle.ts");
const { checkpointClock, makeWorkoutTabClocks, resumeClock, workoutElapsed } = await import("../features/training/clock.ts");
const { finalizeCheckin } = await import("../features/training/checkin-outbox.ts");
const { asDate, momentText } = await import("../shared/dates.ts");

const minute = 60_000;
const hour = 60 * minute;
const started = new Date(2026, 11, 24, 20, 0).getTime();
const lastSet = started + 100 * minute;
const morning = started + 12 * hour;
const line = (done) => ({ reps: 8, weight: 60, seconds: 0, done });
const workout = (done = true) => ({
  plan: { title: "Synthetic", date: "2026-12-24", category: "力量训练", minutes: 0, video: "", shared: false,
    exercises: [{ name: "深蹲", sets: 2, reps: 8, weight: 60, unit: "kg", seconds: 0 }] },
  planId: "", date: "2026-12-24", started, clock: { elapsed: 0, runningSince: started }, minutes: 0, note: "", finishedVideo: false,
  rest: { until: 101 * minute, kind: "组间休息" }, rows: [[line(done), line(false)]],
});

function browser(t) {
  const previous = Object.getOwnPropertyDescriptor(globalThis, "window");
  const storage = () => {
    const values = new Map();
    return { getItem: (key) => values.get(key) ?? null, setItem: (key, value) => { values.set(key, value); }, removeItem: (key) => { values.delete(key); }, clear: () => values.clear() };
  };
  const window = { localStorage: storage(), sessionStorage: storage() };
  Object.defineProperty(globalThis, "window", { configurable: true, value: window });
  t.after(() => { if (previous) Object.defineProperty(globalThis, "window", previous); else delete globalThis.window; });
  return window;
}

test("a workout left open overnight stops at its last set and can be saved on that day", () => {
  const data = workout();
  assert.equal(idleSince(data, lastSet, lastSet + 3 * hour), undefined, "a long break is not a forgotten workout");
  assert.equal(idleSince(data, lastSet, morning), lastSet);
  assert.equal(idleSince(workout(false), lastSet, morning), undefined, "nothing was recorded");
  assert.equal(idleSince({ ...data, cardio: { activity: "treadmill" } }, lastSet, morning), undefined, "cardio needs no taps");
  const settled = settleIdle(data, lastSet, morning);
  assert.deepEqual([settled.clock, settled.rest], [{ elapsed: 100 * minute, runningSince: null }, undefined]);
  assert.strictEqual(settleIdle(settled, lastSet, morning), settled);
  const saved = finalizeCheckin(settled, lastSet).data;
  assert.deepEqual([saved.date, saved.ended, saved.minutes], [asDate(lastSet), lastSet, 100]);
  const now = finalizeCheckin(settled, morning).data;
  assert.deepEqual([now.date, now.minutes], [asDate(morning), 100], "the night is not training time");
  assert.equal(workoutElapsed(resumeClock(settled, morning), morning + 5 * minute), 105 * minute, "going on continues from the last set");
  assert.deepEqual([momentText(lastSet, morning), momentText(lastSet, lastSet), momentText(lastSet, morning + 24 * hour)], ["昨天 21:40", "今天 21:40", "12月24日 21:40"]);
});

test("the last recorded set is remembered through automatic saves, and changes from another device win", (t) => {
  const window = browser(t);
  const activity = makeWorkoutActivity("synthetic");
  const data = workout();
  assert.equal(activity.last("one", data), undefined);
  assert.equal(activity.last("one", data, new Date(lastSet).toISOString()), lastSet);
  activity.touch("one", data, lastSet);
  const stamp = new Date(morning).toISOString();
  const reordered = { ...data, note: "x", rows: data.rows.map((row) => row.map(({ reps, weight, seconds, done }) => ({ done, seconds, weight, reps }))) };
  assert.equal(makeWorkoutActivity("synthetic").last("one", reordered, stamp), lastSet, "a save on closing the page is not training");
  assert.equal(activity.last("one", { ...data, rows: [[line(true), line(true)]] }, stamp), morning);
  for (let index = 0; index < 15; index++) activity.touch("other-" + index, data, morning + index);
  assert.equal(Object.keys(JSON.parse(window.localStorage.getItem("synthetic"))).length, 10);
  activity.forget("other-14");
  assert.equal(makeWorkoutActivity("synthetic").last("other-14", data), undefined);
  window.localStorage.setItem("broken", "{\"one\":{\"at\":\"x\"},\"two\":null}");
  assert.equal(makeWorkoutActivity("broken").last("one", data), undefined);
});

test("a copy saved without a connection keeps its time after the tab is gone", (t) => {
  const window = browser(t);
  const clocks = makeWorkoutTabClocks("synthetic");
  const data = workout();
  clocks.remember("one", data);
  const saved = JSON.parse(JSON.stringify(checkpointClock(data, lastSet)));
  assert.equal(workoutElapsed(saved, lastSet + minute), 101 * minute, "still running in this tab");
  assert.equal(workoutElapsed(clocks.restore("one", saved), lastSet + minute), 101 * minute);
  window.sessionStorage.clear();
  assert.equal(workoutElapsed(makeWorkoutTabClocks("synthetic").restore("one", saved), morning), 100 * minute);
  const paused = { ...data, clock: { elapsed: minute, runningSince: null } };
  assert.strictEqual(checkpointClock(paused, morning), paused);
});

test("time that was already saved after the last set is taken off again", (t) => {
  browser(t);
  const activity = makeWorkoutActivity("synthetic");
  const data = workout();
  activity.touch("one", data, lastSet);
  // The page was looked at two hours after the last set. Hiding it moved all of that into the stored time.
  const checkpointed = checkpointClock(data, lastSet + 2 * hour);
  const paused = { ...checkpointed, clock: { ...checkpointed.clock, runningSince: null } };
  assert.equal(workoutElapsed(settleIdle(paused, activity.last("one", paused), morning, activity.elapsed("one", paused))), 100 * minute);
  assert.equal(workoutElapsed(settleIdle(paused, lastSet, morning)), 100 * minute, "no longer than from the start to the last set");
  const shorter = { ...paused, clock: { elapsed: 40 * minute, runningSince: null } };
  assert.strictEqual(settleIdle(shorter, lastSet, morning), shorter, "a clock that was paused earlier keeps its time");
});
