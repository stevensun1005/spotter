import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { test } from "node:test";
import { database, request, signIn } from "./support/app.mjs";

const { GET, POST } = await import("../app/api/workout/route.ts");
const { saveLibrary, removeLibrary } = await import("../features/library/server.ts");
const { applyStateChanges } = await import("../features/training/state-changes.ts");
const { asDate } = await import("../shared/dates.ts");

const today = asDate(Date.now(), "UTC");
const plan = (title, extra = {}) => ({ title, date: today, category: "力量训练", minutes: 45, shared: false, video: "",
  exercises: [{ name: "杠铃卧推", sets: 1, reps: 8, weight: 60, unit: "kg", seconds: 0 }], ...extra });
const session = (title, done = true) => ({ plan: plan(title), planId: "", date: today, started: Date.now() - 3_600_000, minutes: 45,
  note: "", finishedVideo: false, rows: [[{ weight: 60, reps: 8, seconds: 0, done }]] });

async function send(owner, body) {
  signIn(owner);
  const response = await POST(request("/api/workout", body));
  assert.equal(response.status, 200, JSON.stringify(await response.clone().json()));
}

async function load(owner, tag, query = "?changes=1") {
  signIn(owner);
  const response = await GET(request("/api/workout" + query, undefined, tag ? { "If-None-Match": tag } : {}));
  return { status: response.status, tag: response.headers.get("etag"), body: response.status === 304 ? null : await response.json() };
}

// Stamps have millisecond precision, so keep consecutive writes apart.
const tick = () => new Promise((resolve) => setTimeout(resolve, 3));

test("an unchanged state answers 304 without reading the training records", async (t) => {
  const db = database(t);
  db.pair("alex", "sam");
  await send("alex", { action: "log", id: randomUUID(), data: session("推") });
  const first = await load("alex");
  assert.equal(first.status, 200);
  assert.match(first.tag, /^W\//);
  db.queries.length = 0;
  const second = await load("alex", first.tag);
  assert.equal(second.status, 304);
  assert.equal(second.tag, first.tag);
  assert.ok(!db.queries.some((sql) => /payload.* FROM entries/.test(sql)), "no record payload is read");
  // Cloudflare may hand the tag back without the weak marker.
  assert.equal((await load("alex", first.tag.replace("W/", ""))).status, 304);
  assert.equal((await load("alex", "W/\"broken\"")).status, 200);
});

test("the whole state returns records exactly as they are stored", async (t) => {
  const db = database(t);
  db.pair("alex", "sam");
  const id = randomUUID();
  const note = "引号\" 反斜杠\\ 换行\n 分隔\u2028 表情💪 {\"entries\":[]}";
  await send("alex", { action: "log", id, data: { ...session("推"), note } });
  await send("sam", { action: "log", id: randomUUID(), data: { ...session("拉"), note: "只给自己看" } });
  await send("alex", { action: "draft", id: randomUUID(), data: session("草稿", false) });
  const { body } = await load("alex");
  assert.equal(body.me.id, "alex");
  assert.equal(body.room.partner.id, "sam");
  assert.equal(body.entries.length, 3);
  const own = body.entries.find((entry) => entry.id === id);
  assert.equal(own.data.note, note);
  for (const { id: entry, owner, kind, updated, payload } of db.sqlite.prepare("SELECT id, owner, kind, updated, payload FROM entries WHERE owner = 'alex'").all()) {
    assert.deepEqual(body.entries.find((item) => item.id === entry), { id: entry, owner, kind, updated, data: JSON.parse(payload) });
  }
  assert.ok(!JSON.stringify(body.entries.filter(({ owner }) => owner === "sam")).includes("只给自己看"));
});

test("clients that do not ask for changes keep the whole state and get no tag", async (t) => {
  database(t);
  await send("alex", { action: "log", id: randomUUID(), data: session("推") });
  const { tag } = await load("alex");
  for (const query of ["", "?scope=overview"]) {
    const plain = await load("alex", tag, query);
    assert.equal(plain.status, 200);
    assert.equal(plain.tag, null);
    assert.equal(plain.body.entries.length, 1);
  }
});

test("applying the changes after every own write gives the same state as reading everything", async (t) => {
  const db = database(t);
  const room = db.pair("alex", "sam", randomUUID());
  const [planId, draftId, laterId] = [randomUUID(), randomUUID(), randomUUID()];
  await send("sam", { action: "log", id: randomUUID(), data: session("搭子训练") });
  await send("alex", { action: "log", id: randomUUID(), data: session("旧训练") });
  // Move the seed out of the overlap window, so only new writes can arrive as changes.
  db.sqlite.exec("UPDATE entries SET updated = '2026-01-01T00:00:00.000Z' WHERE owner = 'alex'");
  let { body: state, tag } = await load("alex");
  const steps = [
    ["new plan", () => send("alex", { action: "plans", items: [{ id: planId, data: plan("计划") }] })],
    ["edited plan", async () => send("alex", { action: "plans", items: [{ id: planId, data: plan("计划改名"),
      revision: state.entries.find(({ id }) => id === planId).updated }] })],
    ["draft", () => send("alex", { action: "draft", id: draftId, data: session("进行中", false) })],
    ["draft again", () => send("alex", { action: "draft", id: draftId, data: session("进行中 2", false) })],
    ["draft becomes a log", () => send("alex", { action: "log", id: draftId, data: session("完成") })],
    ["cheer", () => send("alex", { action: "cheer", partner: "sam", connection: room, timeZone: "UTC" })],
    ["other draft", () => send("alex", { action: "draft", id: laterId, data: session("不要了", false) })],
    ["deleted draft", () => send("alex", { action: "delete", id: laterId, kind: "draft" })],
    ["deleted plan", async () => send("alex", { action: "delete", id: planId, kind: "plan",
      revision: state.entries.find(({ id }) => id === planId).updated })],
  ];
  for (const [name, run] of steps) {
    await run();
    const next = await load("alex", tag);
    assert.equal(next.status, 200, name);
    assert.ok(next.body.changes, name + " arrives as changes");
    assert.notEqual(next.tag, tag, name);
    state = applyStateChanges(state, next.body);
    tag = next.tag;
    const full = (await load("alex")).body;
    const byId = (entries) => [...entries].sort((a, b) => a.id.localeCompare(b.id));
    assert.deepEqual({ ...state, entries: byId(state.entries) }, { ...full, entries: byId(full.entries) }, name);
    assert.deepEqual(state.entries.filter(({ owner }) => owner === "alex").map(({ id }) => id),
      full.entries.filter(({ owner }) => owner === "alex").map(({ id }) => id), name + " keeps the order");
    await tick();
  }
  assert.ok(!state.entries.some(({ id }) => id === planId || id === laterId));
  assert.equal((await load("alex", tag)).status, 304);
});

test("changes outside the caller's own records return the whole state", async (t) => {
  const db = database(t);
  db.account("alex", "小林");
  db.account("sam", "阿哲");
  db.pair("alex", "sam");
  const templateId = randomUUID();
  const templated = plan("推", { templateId });
  signIn("alex");
  let revision = await saveLibrary("alex", { kind: "template", id: templateId, plan: plan("推") }, null);
  await send("alex", { action: "plans", items: [{ id: randomUUID(), data: templated }] });
  let { tag } = await load("alex");
  const expectFull = async (name, run) => {
    await run();
    const next = await load("alex", tag);
    assert.equal(next.status, 200, name);
    assert.ok(Array.isArray(next.body.entries) && next.body.me, name);
    tag = next.tag;
    assert.equal((await load("alex", tag)).status, 304, name + " settles");
    await tick();
    return next.body;
  };
  const sharedId = randomUUID();
  assert.equal((await expectFull("partner's shared plan", () => send("sam", { action: "plans", items: [{ id: sharedId, data: plan("一起练", { shared: true }) }] })))
    .entries.filter(({ owner }) => owner === "sam").length, 1);
  await expectFull("partner's log", () => send("sam", { action: "log", id: randomUUID(), data: session("搭子完成") }));
  const updated = await expectFull("template edit", async () => {
    revision = await saveLibrary("alex", { kind: "template", id: templateId, plan: plan("推", { minutes: 90 }) }, revision);
  });
  assert.equal(updated.entries.find(({ data }) => data.templateId === templateId).data.minutes, 90);
  await expectFull("template removal", () => removeLibrary("alex", "template", templateId, revision));
  await expectFull("body profile", () => saveLibrary("sam", { kind: "body-profile", values: { heightCm: 170, age: 30, sex: "female", ageAsOf: today } }, null));
  await expectFull("recent-only sharing", () => db.sqlite.exec(
    "INSERT INTO friend_profiles (owner, name, search_name, recent_only) VALUES ('sam', '阿哲', '阿哲', 1)"));
  assert.equal((await expectFull("partner renamed", () => db.sqlite.exec(
    "UPDATE spotter_access_accounts SET display_name = '新名字' WHERE id = 'sam'"))).room.partner.name, "新名字");
  assert.equal((await expectFull("pair ended", () => db.sqlite.exec("DELETE FROM members WHERE user = 'sam'"))).room.partner, null);
});

test("a partner's workout in progress does not invalidate the state", async (t) => {
  const db = database(t);
  db.pair("alex", "sam");
  const { tag } = await load("alex");
  const id = randomUUID();
  await send("sam", { action: "draft", id, data: session("进行中", false) });
  assert.equal((await load("alex", tag)).status, 304);
  await send("sam", { action: "log", id, data: session("完成") });
  assert.equal((await load("alex", tag)).status, 200);
});
