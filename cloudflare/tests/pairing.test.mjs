import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { test } from "node:test";
import { database, request, signIn } from "./support/app.mjs";

const { GET, POST } = await import("../app/api/workout/route.ts");
const { POST: engage } = await import("../app/api/friends/engagement/route.ts");
const { changeCoaching } = await import("../features/coaching/server.ts");
const { changeSafety } = await import("../features/friends/safety-server.ts");
const { changeSocial, socialState } = await import("../features/friends/social-server.ts");
const { readAccountProfile } = await import("../features/auth/profile-server.ts");

async function post(owner, body, status = 200) {
  signIn(owner);
  const response = await POST(request("/api/workout", body));
  assert.equal(response.status, status, JSON.stringify(await response.clone().json()));
}
async function load(owner, tag) {
  signIn(owner);
  const response = await GET(request("/api/workout?changes=1", undefined, tag ? { "If-None-Match": tag } : {}));
  return { status: response.status, tag: response.headers.get("etag"), room: response.status === 304 ? undefined : (await response.json()).room };
}
const members = (db) => db.sqlite.prepare("SELECT user, room, share_nutrition AS meals FROM members ORDER BY user").all().map((row) => ({ ...row }));

test("pairing by code keeps meals private and accepts the same code again after a lost answer", async (t) => {
  const db = database(t);
  await post("alex", { action: "create" });
  const { invite } = (await load("alex")).room;
  await post("sam", { action: "join", invite });
  const [alex, sam] = members(db);
  assert.equal(alex.room, sam.room);
  assert.deepEqual([alex.meals, sam.meals], [0, 0]);

  // One of them turns sharing on. Repeating the code must not turn it off again.
  db.sqlite.exec("UPDATE members SET share_nutrition = 1 WHERE user = 'alex'");
  await post("sam", { action: "join", invite });
  assert.deepEqual(members(db).map(({ meals }) => meals), [1, 0]);
  await post("lee", { action: "join", invite }, 409);
  assert.equal(members(db).length, 2);
});

test("someone waiting in a space of their own can still enter the partner's code", async (t) => {
  const db = database(t);
  for (const id of ["alex", "sam"]) db.account(id);
  await post("alex", { action: "create" });
  await post("sam", { action: "create" });
  const code = (await load("alex")).room.invite;
  const own = (await load("sam")).room.invite;
  const before = members(db);

  // A code that cannot be used leaves the person's own space alone.
  for (const invite of [own, "0".repeat(32)]) await post("sam", { action: "join", invite }, 409);
  assert.deepEqual(members(db), before);
  await changeSafety(db, "alex", { action: "block", id: "sam", expectedOwner: "alex" });
  await post("sam", { action: "join", invite: code }, 409);
  assert.deepEqual(members(db), before);
  await changeSafety(db, "alex", { action: "unblock", id: "sam", expectedOwner: "alex" });

  await post("sam", { action: "join", invite: code });
  assert.equal(new Set(members(db).map(({ room }) => room)).size, 1);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM rooms").get().n, 1);
  assert.equal((await load("sam")).room.partner.id, "alex");

  // A connected pair is not broken up by another code.
  await post("lee", { action: "create" });
  await post("sam", { action: "join", invite: (await load("lee")).room.invite }, 409);
  assert.equal((await load("sam")).room.partner.id, "alex");
});

test("pairing by code ends the open partner requests of both people", async (t) => {
  const db = database(t);
  for (const id of ["alex", "sam", "lee", "kim"]) {
    db.account(id);
    signIn(id);
    await readAccountProfile(db, id);
  }
  const ask = (from, to) => changeSocial(db, { id: from, name: from }, { action: "request", kind: "buddy", id: to });
  await ask("sam", "lee");
  await ask("kim", "alex");
  await ask("lee", "kim");
  await post("alex", { action: "create" });
  const { invite } = (await load("alex")).room;
  // A code that connects nobody leaves the requests alone.
  await post("sam", { action: "join", invite: "0".repeat(32) }, 409);
  assert.equal((await socialState(db, "lee", true)).incoming.length, 1);
  await post("sam", { action: "join", invite });
  assert.equal((await socialState(db, "lee", true)).incoming.length, 0);
  assert.equal((await socialState(db, "alex", true)).incoming.length, 0);
  assert.equal((await socialState(db, "kim", true)).incoming.length, 1, "a request between two others stays");
});

test("an unanswered training invitation reaches the partner's home page and leaves it once answered", async (t) => {
  const db = database(t);
  db.pair("alex", "sam");
  const { tag } = await load("sam");
  const id = randomUUID();
  const startsAt = Date.now() + 86_400_000;
  const answer = async (owner, body) => {
    signIn(owner);
    assert.equal((await engage(request("/api/friends/engagement", { expectedOwner: owner, ...body }))).status, 200);
  };
  await answer("alex", { action: "propose", id, partner: "sam", startsAt, note: "健身房门口" });
  const waiting = await load("sam", tag);
  assert.equal(waiting.status, 200);
  assert.deepEqual(waiting.room.invitation, { id, startsAt });
  assert.equal((await load("sam", waiting.tag)).status, 304);
  assert.equal((await load("alex")).room.invitation, undefined);

  await answer("sam", { action: "accept", id });
  const answered = await load("sam", waiting.tag);
  assert.equal(answered.status, 200);
  assert.equal(answered.room.invitation, undefined);

  db.sqlite.prepare("UPDATE buddy_workout_appointments SET status = 'pending', starts_at = ?").run(Date.now() - 1);
  assert.equal((await load("sam")).room.invitation, undefined);
});

test("both sides see on the home page what became of a training date", async (t) => {
  const db = database(t);
  db.pair("alex", "sam");
  const change = async (owner, body) => {
    signIn(owner);
    assert.equal((await engage(request("/api/friends/engagement", { expectedOwner: owner, ...body }))).status, 200);
  };
  const shown = async (owner, tag) => {
    const { status, tag: next, room } = await load(owner, tag);
    return { status, tag: next, appointments: room?.appointments?.map(({ id, status }) => [id, status]) };
  };
  const [first, second] = [randomUUID(), randomUUID()];
  const startsAt = Date.now() + 86_400_000;
  await change("alex", { action: "propose", id: first, partner: "sam", startsAt, note: "" });
  assert.deepEqual((await shown("alex")).appointments, [[first, "pending"]]);
  assert.equal((await shown("sam")).appointments, undefined, "an invitation to answer is room.invitation");

  await change("sam", { action: "accept", id: first });
  const agreed = await shown("sam");
  assert.deepEqual([agreed.appointments, (await shown("alex")).appointments], [[[first, "accepted"]], [[first, "accepted"]]]);
  assert.equal((await shown("sam", agreed.tag)).status, 304);

  // The other person has to notice without opening anything.
  await change("alex", { action: "cancel", id: first });
  const cancelled = await shown("sam", agreed.tag);
  assert.deepEqual([cancelled.status, cancelled.appointments], [200, [[first, "cancelled"]]]);

  await change("sam", { action: "propose", id: second, partner: "alex", startsAt: startsAt + 3_600_000, note: "" });
  assert.deepEqual((await shown("sam")).appointments, [[first, "cancelled"], [second, "pending"]], "a later date does not hide the cancelled one");
  await change("alex", { action: "decline", id: second });
  assert.deepEqual((await shown("sam")).appointments, [[first, "cancelled"], [second, "declined"]]);
  assert.deepEqual((await shown("alex")).appointments, [[first, "cancelled"]], "the person who declined knows already");
  db.sqlite.prepare("UPDATE buddy_workout_appointments SET status = 'accepted', starts_at = ?").run(Date.now() - 1);
  assert.equal((await shown("sam")).appointments, undefined);
});

test("a plan from a coach shows on the learner's home page until it is answered", async (t) => {
  const db = database(t);
  const state = async (owner, tag) => {
    signIn(owner);
    const response = await GET(request("/api/workout?changes=1", undefined, tag ? { "If-None-Match": tag } : {}));
    return { status: response.status, tag: response.headers.get("etag"), body: response.status === 304 ? undefined : await response.json() };
  };
  const before = await state("sam");
  assert.equal("coachPlans" in before.body, false);
  db.sqlite.prepare("INSERT INTO coaching_links(id,coach_id,coach_name,student_id,student_name,share_details,created_at) VALUES('link','alex','A','sam','S',0,'2026-12-01')").run();
  db.sqlite.prepare("INSERT INTO coaching_assignments(id,link_id,coach_id,student_id,request_hash,kind,payload,revision,program_id,note,created_at) " +
    "VALUES('one','link','alex','sam','h','plan','{}','r','p','','2026-12-01')").run();
  const waiting = await state("sam", before.tag);
  assert.equal(waiting.status, 200);
  assert.equal(waiting.body.coachPlans, 1);
  assert.equal((await state("sam", waiting.tag)).status, 304);
  assert.equal((await state("alex")).body.coachPlans, undefined);
  db.sqlite.prepare("UPDATE coaching_assignments SET status='declined'").run();
  const answered = await state("sam", waiting.tag);
  assert.equal(answered.status, 200);
  assert.equal(answered.body.coachPlans, undefined);
});

test("entering a coach's code again after a lost answer returns the same connection", async (t) => {
  const db = database(t);
  const [coach, learner, other] = ["coach", "learner", "other"].map((id) => ({ id: db.account(id), name: id }));
  const { invite } = await changeCoaching(db, coach, { action: "invite" });
  const join = (actor, shareDetails = false) => changeCoaching(db, actor, { action: "join", code: invite.code, confirmed: true, shareDetails });
  const first = await join(learner);
  assert.deepEqual(await join(learner, true), first);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM coaching_links").get().n, 1);
  await assert.rejects(join(other), { status: 409 });
  await changeCoaching(db, learner, { action: "disconnect", linkId: first.link.id });
  await assert.rejects(join(learner), { status: 409 });
});
