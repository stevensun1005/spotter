import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { test } from "node:test";
import { database, request, signIn } from "./support/app.mjs";

const { GET, POST } = await import("../app/api/data/route.ts");
const { POST: workout } = await import("../app/api/workout/route.ts");
const { importBackup } = await import("../features/data/server.ts");
const { emptyBackup, splitBackup } = await import("../features/data/model.ts");
const { deletePlan } = await import("../features/plans/plan-server.ts");

const date = "2026-12-20";
const plan = (title) => ({ title, date, category: "力量训练", minutes: 45, shared: false, video: "",
  exercises: [{ name: "杠铃卧推", sets: 1, reps: 8, weight: 60, unit: "kg", seconds: 0 }] });
const session = (title, done) => ({ plan: plan(title), planId: "", date, started: Date.parse(date), minutes: 45,
  note: "", finishedVideo: false, rows: [[{ weight: 60, reps: 8, seconds: 0, done }]] });
const restore = async (file, owner = "") => {
  const response = await POST(request("/api/data" + (owner && "?expectedOwner=" + owner), file));
  return { status: response.status, body: await response.json() };
};
const exported = async (owner = "") => {
  const response = await GET(request("/api/data?scope=all" + (owner && "&expectedOwner=" + owner)));
  return { status: response.status, body: await response.json() };
};

test("restoring a backup brings back a deleted plan and nothing the owner still has or dropped as a draft", async (t) => {
  const db = database(t);
  signIn("alex");
  const post = async (body) => assert.equal((await workout(request("/api/workout", body))).status, 200);
  const [deleted, edited, draft] = [randomUUID(), randomUUID(), randomUUID()];
  await post({ action: "plans", items: [{ id: deleted, data: plan("被删的计划") }, { id: edited, data: plan("原计划") }] });
  await post({ action: "draft", id: draft, data: session("草稿", false) });
  const { body: file } = await exported();
  assert.equal(file.training.length, 3);

  const updated = (id) => db.sqlite.prepare("SELECT updated FROM entries WHERE id = ?").get(id).updated;
  await deletePlan(db, "alex", deleted, updated(deleted), new Date().toISOString());
  await post({ action: "plans", items: [{ id: edited, data: plan("改过的计划"), revision: updated(edited) }] });
  await post({ action: "delete", id: draft, kind: "draft" });

  // An agent or another import never undoes a deletion.
  assert.deepEqual(await importBackup("alex", file), { added: 0, skipped: 3 });
  const tombstone = updated(deleted);
  assert.deepEqual(await restore(file, "alex"), { status: 200, body: { added: 1, skipped: 2 } });
  assert.ok(updated(deleted) >= tombstone);
  const titles = (await exported()).body.training.map(({ kind, data }) => [kind, data.title]).sort();
  assert.deepEqual(titles, [["plan", "改过的计划"], ["plan", "被删的计划"]].sort());
  assert.deepEqual((await restore(file)).body, { added: 0, skipped: 3 });
});

test("a page opened by one account can neither export nor restore for another", async (t) => {
  database(t);
  signIn("sam");
  assert.equal((await exported("alex")).status, 409);
  assert.equal((await restore(emptyBackup(), "alex")).status, 409);
  assert.equal((await exported("sam")).status, 200);
});

test("a large backup is split without separating a check-in from its heart rate", () => {
  const training = Array.from({ length: 40 }, (_, index) => ({ kind: "log", id: "log-" + index, data: { note: "记".repeat(200) } }));
  const heart = training.filter((_, index) => index % 2).map(({ id }) => ({ id, data: { samples: "9".repeat(300) } }));
  const library = Array.from({ length: 30 }, (_, index) => ({ kind: "food", id: "food-" + index, name: "食".repeat(50) }));
  const file = { ...emptyBackup(), training, library, heart: [...heart, { id: "unknown", data: {} }] };
  const parts = splitBackup(file, 5_000);
  assert.ok(parts.length > 5);
  for (const part of parts) {
    assert.ok(new TextEncoder().encode(JSON.stringify(part)).byteLength <= 5_000);
    const logs = new Set(part.training.map(({ id }) => id));
    assert.ok(part.heart.every(({ id }) => id === "unknown" || logs.has(id)));
  }
  assert.deepEqual(parts.flatMap((part) => part.training), training);
  assert.deepEqual(parts.flatMap((part) => part.library), library);
  assert.equal(parts.flatMap((part) => part.heart).length, heart.length + 1);
  assert.equal(splitBackup(file).length, 1);
  assert.deepEqual(splitBackup(emptyBackup()), []);
});
