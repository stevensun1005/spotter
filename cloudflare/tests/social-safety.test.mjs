import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { registerHooks } from "node:module";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const runtime = { owner: null, env: {} };
const runtimeKey = Symbol.for("spotter-safety-tests");
globalThis[runtimeKey] = runtime;
const mock = (code) => ({ url: "data:text/javascript," + encodeURIComponent(code), shortCircuit: true });
registerHooks({ resolve(specifier, context, next) {
  if (specifier === "cloudflare:workers") return mock('export const env = globalThis[Symbol.for("spotter-safety-tests")].env;');
  if (specifier === "@/app/chatgpt-auth") {
    return mock('export async function getChatGPTUser() { const { owner } = globalThis[Symbol.for("spotter-safety-tests")]; return owner ? { userId: owner, fullName: "Synthetic", email: "example@example.invalid" } : null; }');
  }
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });

const { blockedPeople, changeSafety } = await import("../features/friends/safety-server.ts");
const { safetyMutationSchema, reportReasons, reportReasonLabels } = await import("../features/friends/safety-model.ts");
const { changeSocial, searchPeople, socialState } = await import("../features/friends/social-server.ts");
const { changeFriendFeedCheer, changeFriends, friendDay, friendFeed, listFriends } = await import("../features/friends/server.ts");
const { changeWorkoutAppointment } = await import("../features/friends/appointments.ts");
const { readAccountProfile } = await import("../features/auth/profile-server.ts");
const { joinPair, membership } = await import("../features/pair/server.ts");
const { changeCoaching, coachingHome } = await import("../features/coaching/server.ts");
const { notificationInbox } = await import("../features/notifications/server.ts");
const { GET: loadFriends, POST: mutateFriends } = await import("../app/api/friends/route.ts");

function fixture(t) {
  const sqlite = new DatabaseSync(":memory:");
  t.after(() => sqlite.close());
  const migrations = new URL("drizzle/", root);
  for (const name of readdirSync(migrations).filter((file) => file.endsWith(".sql")).sort()) {
    sqlite.exec(readFileSync(new URL(name, migrations), "utf8"));
  }
  return {
    sqlite,
    prepare(sql) {
      const statement = sqlite.prepare(sql);
      let parameters = [];
      return {
        bind(...values) {
          assert.equal(values.length, (sql.match(/\?/g) ?? []).length, "D1 requires an argument for each positional parameter");
          parameters = values;
          return this;
        },
        async first() { return statement.get(...parameters) ?? null; },
        async all() { return { results: statement.all(...parameters).map((row) => ({ ...row })) }; },
        async run() {
          return statement.columns().length ? this.all() : { meta: { changes: Number(statement.run(...parameters).changes) } };
        },
      };
    },
    async batch(statements) {
      sqlite.exec("BEGIN IMMEDIATE");
      try {
        const results = [];
        for (const statement of statements) results.push(await statement.run());
        sqlite.exec("COMMIT");
        return results;
      } catch (error) {
        sqlite.exec("ROLLBACK");
        throw error;
      }
    },
  };
}

const alex = { id: "safety-alex", name: "Alex" };
const sam = { id: "safety-sam", name: "Sam" };
const lee = { id: "safety-lee", name: "Lee" };
const today = "2026-12-12";
const count = (db, table) => db.sqlite.prepare("SELECT COUNT(*) AS n FROM " + table).get().n;
const block = (db, from, to) => changeSafety(db, from.id, { action: "block", id: to.id, expectedOwner: from.id });
const unblock = (db, from, to) => changeSafety(db, from.id, { action: "unblock", id: to.id });
const ask = (db, from, to, kind) => changeSocial(db, from, { action: "request", id: to.id, ...(kind ? { kind } : {}) });

async function people(t) {
  const db = fixture(t);
  const handles = {};
  for (const person of [alex, sam, lee]) {
    db.sqlite.prepare("INSERT INTO spotter_access_accounts (id, email, display_name, access_hash) VALUES (?, ?, ?, ?)")
      .run(person.id, person.id + "@example.invalid", person.name, "0".repeat(64));
    handles[person.id] = (await readAccountProfile(db, person.id)).handle;
  }
  return { db, handles };
}

async function befriend(db, first, second) {
  await ask(db, first, second);
  const [pending] = (await socialState(db, second.id)).incoming;
  await changeSocial(db, second, { action: "respond", id: pending.id, decision: "accept" });
}

async function pairUp(db, first, second) {
  await ask(db, first, second, "buddy");
  const [pending] = (await socialState(db, second.id, true)).incoming;
  await changeSocial(db, second, { action: "respond", id: pending.id, decision: "accept" });
}

function logWorkout(db, owner) {
  const workout = { date: today, plan: { title: "合成力量", category: "力量训练", exercises: [] }, rows: [], minutes: 20, finishedVideo: false };
  db.sqlite.prepare("INSERT INTO entries (owner, id, kind, payload, updated) VALUES (?, 'log', 'log', ?, ?)")
    .run(owner, JSON.stringify(workout), today);
}

test("blocking ends a friendship for both people and removes what connected them", async (t) => {
  const { db, handles } = await people(t);
  await befriend(db, alex, sam);
  await befriend(db, alex, lee);
  logWorkout(db, sam.id);
  await changeFriendFeedCheer(db, alex.id, sam.id, today, true, today);
  db.sqlite.prepare("INSERT INTO notifications (id, recipient, actor, kind, reference, created_at) VALUES ('event', ?, ?, 'friend-workout', 'log', ?)")
    .run(alex.id, sam.id, Date.now());
  assert.equal((await notificationInbox(db, alex.id)).items.length, 1);

  const state = await block(db, alex, sam);
  assert.deepEqual(state.blocked.map(({ id, name }) => ({ id, name })), [{ id: sam.id, name: sam.name }]);
  assert.match(state.blocked[0].blockedAt, /^\d{4}-\d{2}-\d{2}T/);
  assert.deepEqual((await listFriends(db, alex.id)).friends.map(({ id }) => id), [lee.id]);
  assert.deepEqual((await listFriends(db, sam.id)).friends, []);
  await assert.rejects(friendDay(db, sam.id, alex.id, today, today), { status: 404 });
  await assert.rejects(friendDay(db, alex.id, sam.id, today, today), { status: 404 });
  assert.equal(count(db, "friend_feed_cheers"), 0);
  assert.equal(count(db, "notifications"), 0);
  assert.deepEqual((await friendFeed(db, alex.id, today)).days.flatMap(({ items }) => items), []);
  assert.deepEqual(await blockedPeople(db, sam.id), [], "the blocked person is not told and keeps an empty list");

  // Neither side finds the other, and requests in either direction fail without revealing who blocked whom.
  assert.deepEqual(await searchPeople(db, sam.id, handles[alex.id], "friend"), []);
  assert.deepEqual(await searchPeople(db, alex.id, handles[sam.id], "friend"), []);
  assert.deepEqual(await searchPeople(db, sam.id, handles[alex.id], "buddy"), []);
  assert.equal((await searchPeople(db, lee.id, handles[sam.id], "friend")).length, 1);
  await assert.rejects(ask(db, sam, alex), { status: 404, message: "找不到这位用户，请重新搜索。" });
  await assert.rejects(ask(db, sam, alex, "buddy"), { status: 404, message: "找不到这位用户，请重新搜索。" });
  await assert.rejects(ask(db, alex, sam), { status: 409, message: /解除拉黑/ });
  await assert.rejects(ask(db, alex, sam, "buddy"), { status: 409, message: /解除拉黑/ });
  assert.equal(count(db, "friend_requests") + count(db, "buddy_requests"), 0);

  // A blocked person's invite code is refused and stays usable for others.
  await changeFriends(db, sam, { action: "invite" });
  const { code } = db.sqlite.prepare("SELECT code FROM friend_invites WHERE owner = ?").get(sam.id);
  await assert.rejects(changeFriends(db, alex, { action: "join", code }), { status: 409 });
  assert.equal(count(db, "friend_invites"), 1);
  assert.equal(count(db, "friend_links"), 1);

  // Blocking again is a no-op. Unblocking allows contact again without restoring the friendship.
  assert.equal((await block(db, alex, sam)).blocked.length, 1);
  assert.deepEqual((await unblock(db, alex, sam)).blocked, []);
  assert.deepEqual((await unblock(db, alex, sam)).blocked, []);
  assert.deepEqual((await listFriends(db, alex.id)).friends.map(({ id }) => id), [lee.id]);
  assert.equal((await searchPeople(db, alex.id, handles[sam.id], "friend")).length, 1);
  await changeFriends(db, alex, { action: "join", code });
  assert.deepEqual((await listFriends(db, alex.id)).friends.map(({ id }) => id).sort(), [lee.id, sam.id]);
});

test("pending requests in both directions disappear with a block", async (t) => {
  const { db } = await people(t);
  await ask(db, sam, alex);
  await ask(db, sam, alex, "buddy");
  await ask(db, lee, alex);
  assert.equal((await socialState(db, alex.id, true)).incoming.length, 3);
  await block(db, alex, sam);
  assert.deepEqual((await socialState(db, alex.id, true)).incoming.map(({ personId }) => personId), [lee.id]);
  assert.deepEqual((await socialState(db, sam.id, true)).outgoing, []);
  // A server without the block check may still store one. It is neither shown nor accepted.
  db.sqlite.prepare("INSERT INTO friend_requests (first_id, second_id, id, sender, receiver, sender_name, receiver_name, created_at) VALUES (?, ?, 'old', ?, ?, 'Sam', 'Alex', ?)")
    .run(alex.id, sam.id, sam.id, alex.id, today);
  assert.deepEqual((await socialState(db, alex.id)).incoming.map(({ personId }) => personId), [lee.id]);
  await changeSocial(db, alex, { action: "respond", id: "old", decision: "accept" });
  assert.equal(count(db, "friend_links"), 0);
});

test("blocking a training buddy unpairs both people and a pair code cannot cross a block", async (t) => {
  const { db } = await people(t);
  await pairUp(db, alex, sam);
  const paired = await membership(db, alex.id);
  assert.equal(paired.partnerId, sam.id);
  await changeWorkoutAppointment(db, alex.id, {
    action: "propose", expectedOwner: alex.id, partner: sam.id, id: crypto.randomUUID(), startsAt: Date.now() + 3_600_000, note: "",
  });
  assert.equal(count(db, "buddy_workout_appointments"), 1);

  await block(db, sam, alex);
  assert.equal(await membership(db, alex.id), null);
  assert.equal(await membership(db, sam.id), null);
  assert.equal(count(db, "rooms"), 0);
  assert.equal(count(db, "buddy_workout_appointments"), 0);
  assert.deepEqual((await listFriends(db, alex.id)).friends, []);

  // Alex opens a new pair space. Sam cannot join it with the code while the block stands, but Lee can.
  db.sqlite.prepare("INSERT INTO rooms (id, invite, owner) VALUES ('space', 'pair-code', ?)").run(alex.id);
  db.sqlite.prepare("INSERT INTO members (user, room, name) VALUES (?, 'space', ?)").run(alex.id, alex.name);
  await assert.rejects(joinPair(db, sam.id, sam.name, "pair-code"), { status: 409 });
  assert.equal((await membership(db, alex.id)).partnerId, null);
  await joinPair(db, lee.id, lee.name, "pair-code");
  assert.equal((await membership(db, alex.id)).partnerId, lee.id);

  // A block against someone else leaves the current pair alone.
  await block(db, alex, sam);
  assert.equal((await membership(db, alex.id)).partnerId, lee.id);
});

test("blocking ends a coaching relationship and refuses a new one", async (t) => {
  const { db } = await people(t);
  const invite = async () => (await changeCoaching(db, alex, { action: "invite" })).invite.code;
  const join = (code) => changeCoaching(db, sam, { action: "join", code, confirmed: true, shareDetails: false });
  const { link } = await join(await invite());
  db.sqlite.prepare("INSERT INTO coaching_assignments (id, link_id, coach_id, student_id, request_hash, kind, payload, revision, program_id, note, created_at) " +
    "VALUES ('task', ?, ?, ?, 'hash', 'plan', '{}', 'r1', '', '', ?)").run(link.id, alex.id, sam.id, new Date().toISOString());

  await block(db, sam, alex);
  assert.deepEqual((await coachingHome(db, alex)).links, []);
  assert.deepEqual((await coachingHome(db, sam)).links, []);
  assert.equal(db.sqlite.prepare("SELECT status FROM coaching_assignments WHERE id = 'task'").get().status, "cancelled");
  await assert.rejects(join(await invite()), { status: 409 });
  assert.equal(db.sqlite.prepare("SELECT claimed_by FROM coaching_invites").get().claimed_by, null);
  await unblock(db, sam, alex);
  assert.equal((await join(await invite())).link.coachId, alex.id);
});

test("reports keep one open record per person, snapshot the name and are rate limited", async (t) => {
  const { db } = await people(t);
  const now = new Date("2026-12-12T10:00:00.000Z");
  const report = (from, to, extra = {}, at = now) =>
    changeSafety(db, from.id, { action: "report", id: to.id, reason: "harassment", ...extra }, at);
  assert.deepEqual(await report(alex, sam, { details: "合成的举报说明" }), { blocked: [], reported: true });
  db.sqlite.prepare("UPDATE spotter_access_accounts SET display_name = 'Renamed' WHERE id = ?").run(sam.id);
  await report(alex, sam, { reason: "inappropriate" }, new Date(now.getTime() + 60_000));
  const rows = db.sqlite.prepare("SELECT reporter, reported, reported_name, reason, details, created_at, resolved_at FROM social_reports").all();
  assert.deepEqual(rows.map((row) => ({ ...row })), [{
    reporter: alex.id, reported: sam.id, reported_name: "Renamed", reason: "inappropriate", details: "",
    created_at: "2026-12-12T10:01:00.000Z", resolved_at: null,
  }]);

  // After the maintainer resolves a report, the same person can be reported again as a new record.
  db.sqlite.prepare("UPDATE social_reports SET resolved_at = ?, resolution = 'synthetic'").run(now.toISOString());
  await report(alex, sam);
  assert.equal(count(db, "social_reports"), 2);

  await assert.rejects(report(alex, alex), { status: 400 });
  await assert.rejects(report(alex, { id: "safety-nobody" }), { status: 404 });
  await assert.rejects(changeSafety(db, alex.id, { action: "report", id: sam.id, reason: "spam", expectedOwner: lee.id }), { status: 403 });
  await assert.rejects(block(db, alex, { id: "safety-nobody" }), { status: 404 });
  await assert.rejects(block(db, alex, alex), { status: 400 });

  // Reporting with the block option also blocks. Lee's report is independent of Alex's.
  const both = await report(lee, sam, { block: true });
  assert.deepEqual(both.blocked.map(({ id }) => id), [sam.id]);
  assert.equal(both.reported, true);
  assert.equal(count(db, "social_reports"), 3);

  // 20 reports in 24 hours is the limit. Older reports stop counting.
  const insert = db.sqlite.prepare("INSERT INTO social_reports (id, reporter, reported, reported_name, reason, created_at, resolved_at) VALUES (?, ?, ?, 'x', 'spam', ?, ?)");
  for (let index = 0; index < 19; index += 1) insert.run("filler-" + index, lee.id, alex.id, now.toISOString(), now.toISOString());
  await assert.rejects(report(lee, alex, {}, new Date(now.getTime() + 3_600_000)), { status: 429 });
  await report(lee, alex, {}, new Date(now.getTime() + 25 * 3_600_000));

  // Deleting an account removes the blocks and reports that mention it.
  db.sqlite.prepare("DELETE FROM spotter_access_accounts WHERE id = ?").run(sam.id);
  assert.deepEqual(await blockedPeople(db, lee.id), []);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM social_reports WHERE reported = ?").get(sam.id).n, 0);
});

test("report and block inputs are validated", () => {
  const parse = (value) => safetyMutationSchema.safeParse(value).success;
  assert.equal(parse({ action: "block", id: "someone" }), true);
  assert.equal(parse({ action: "block", id: "" }), false);
  assert.equal(parse({ action: "block", id: "someone", reason: "spam" }), false);
  assert.equal(parse({ action: "report", id: "someone" }), false);
  assert.equal(parse({ action: "report", id: "someone", reason: "rude" }), false);
  assert.equal(parse({ action: "report", id: "someone", reason: "other", details: "字".repeat(300), block: true }), true);
  assert.equal(parse({ action: "report", id: "someone", reason: "other", details: "字".repeat(301) }), false);
  assert.deepEqual(Object.keys(reportReasonLabels), [...reportReasons]);
});

test("friends API serves the block list and routes block, unblock and report for the signed-in account", async (t) => {
  const { db } = await people(t);
  const origin = "https://example.invalid";
  const endpoint = origin + "/api/friends";
  runtime.env.DB = db;
  t.after(() => { runtime.owner = null; runtime.env.DB = undefined; });
  const post = (body) => mutateFriends(new Request(endpoint, {
    method: "POST", body: JSON.stringify(body), headers: { origin, "Content-Type": "application/json" },
  }));
  const blocked = async () => (await (await loadFriends(new Request(endpoint + "?section=blocked"))).json()).blocked;

  assert.equal((await loadFriends(new Request(endpoint + "?section=blocked"))).status, 401);
  assert.equal((await post({ action: "block", id: sam.id })).status, 401);
  runtime.owner = alex.id;
  assert.deepEqual(await blocked(), []);
  assert.equal((await post({ action: "block", id: sam.id, expectedOwner: lee.id })).status, 403);
  assert.equal((await post({ action: "report", id: sam.id, reason: "unknown" })).status, 400);
  const reported = await post({ action: "report", id: sam.id, reason: "spam", details: "合成说明", block: true, expectedOwner: alex.id });
  assert.equal(reported.status, 200);
  const body = await reported.json();
  assert.equal(body.reported, true);
  assert.deepEqual(body.blocked.map(({ id, name }) => ({ id, name })), [{ id: sam.id, name: sam.name }]);
  assert.deepEqual((await blocked()).map(({ id }) => id), [sam.id]);
  runtime.owner = sam.id;
  assert.deepEqual(await blocked(), []);
  runtime.owner = alex.id;
  assert.deepEqual(await (await post({ action: "unblock", id: sam.id, expectedOwner: alex.id })).json(), { blocked: [] });
  assert.equal(count(db, "social_reports"), 1);
});
