// A save whose answer was lost is sent again unchanged. It must succeed, and a different save must still be refused.
import assert from "node:assert/strict";
import { test } from "node:test";
import { database, request, signIn } from "./support/app.mjs";

const workout = await import("../app/api/workout/route.ts");
const library = await import("../app/api/library/route.ts");
const programs = await import("../app/api/programs/route.ts");
const { buildProgram, copyProgram } = await import("../features/programs/builder.ts");
const { programSchema } = await import("../features/programs/model.ts");
const { startSession } = await import("../features/training/model.ts");
const { sameJson } = await import("../shared/same-json.ts");

const plan = (title, extra = {}) => ({ title, date: "2026-12-28", category: "力量训练", minutes: 40, shared: false, video: "",
  exercises: [{ name: "哑铃卧推", sets: 3, reps: 8, seconds: 0, weight: 20, unit: "kg" }], ...extra });

function setup(t) {
  const db = database(t);
  db.account("owner");
  signIn("owner");
  const post = async (route, path, body) => {
    const response = await route.POST(request(path, body));
    return { status: response.status, ...await response.json() };
  };
  return { db, plans: (items, extra = {}) => post(workout, "/api/workout", { action: "plans", items, ...extra }),
    workout: (body) => post(workout, "/api/workout", body), library: (body) => post(library, "/api/library", body),
    program: (program, revision) => post(programs, "/api/programs", { action: "save", program, revision }),
    stored: (id) => ({ ...db.sqlite.prepare("SELECT kind, payload, updated FROM entries WHERE owner='owner' AND id=?").get(id) }) };
}
const pause = () => new Promise((resolve) => setTimeout(resolve, 3));

test("a new plan, an edited plan and a whole batch can be sent again", async (t) => {
  const { db, plans, stored } = setup(t);
  const [first, second] = [crypto.randomUUID(), crypto.randomUUID()];
  assert.equal((await plans([{ id: first, data: plan("推") }])).status, 200);
  const created = stored(first);
  await pause();
  assert.equal((await plans([{ id: first, data: plan("推") }])).status, 200);
  assert.deepEqual(stored(first), created, "the retry writes nothing");
  assert.equal((await plans([{ id: first, data: plan("拉") }])).status, 409);

  // A plan that belongs to a cycle keeps its link, which the editor does not send.
  const link = { programId: crypto.randomUUID(), programSessionId: crypto.randomUUID() };
  db.sqlite.prepare("UPDATE entries SET payload=json_patch(payload,?) WHERE id=?").run(JSON.stringify(link), first);
  const edit = [{ id: first, data: plan("推 2"), revision: created.updated }];
  assert.equal((await plans(edit)).status, 200);
  const edited = stored(first);
  assert.equal(JSON.parse(edited.payload).programId, link.programId);
  await pause();
  assert.equal((await plans(edit)).status, 200);
  assert.deepEqual(stored(first), edited);
  assert.equal((await plans([{ id: first, data: plan("推 3"), revision: created.updated }])).status, 409);

  assert.equal((await plans([...edit, { id: second, data: plan("腿") }])).status, 409, "one plan of the batch was never stored");
  assert.equal(stored(second).kind, undefined);
  const revise = { items: [{ id: first, data: plan("推 2", { minutes: 55 }), revision: edited.updated }], reviseExisting: true };
  assert.deepEqual(await plans(revise.items, revise), { status: 200, revised: 1 });
  await pause();
  assert.deepEqual(await plans(revise.items, revise), { status: 200, revised: 1 });
  assert.equal(JSON.parse(stored(first).payload).minutes, 55);
  db.sqlite.prepare("UPDATE entries SET kind='deleted-plan', payload='{}' WHERE id=?").run(first);
  assert.equal((await plans(edit)).status, 409, "a deleted plan is not reported as saved");
});

test("a template can be sent again", async (t) => {
  const { library } = setup(t);
  const item = { kind: "template", id: crypto.randomUUID(), plan: plan("模板") };
  const save = (data, revision) => library({ action: "save", data, revision });
  const created = await save(item, null);
  assert.equal(created.status, 200);
  await pause();
  assert.equal((await save(item, null)).updated, created.updated);
  const next = { ...item, plan: plan("模板 2") };
  const edited = await save(next, created.updated);
  await pause();
  assert.equal((await save(next, created.updated)).updated, edited.updated);
  assert.equal((await save(item, created.updated)).status, 409);
});

test("an edited check-in can be sent again", async (t) => {
  const { workout, stored } = setup(t);
  const id = crypto.randomUUID();
  const session = startSession(plan("推"), "", "2026-12-24");
  Object.assign(session, { minutes: 40, ended: session.started + 2_400_000 });
  session.rows[0][0].done = true;
  assert.equal((await workout({ action: "log", id, data: session })).status, 200);
  const { updated } = stored(id);
  await pause();
  const edit = { action: "editLog", id, revision: updated, data: { ...session, note: "第二组偏重", minutes: 45 } };
  const saved = await workout(edit);
  assert.equal(saved.status, 200);
  await pause();
  const again = await workout(edit);
  assert.equal(again.status, 200);
  assert.equal(again.updated, saved.updated);
  assert.deepEqual(again.data, saved.data);
  assert.equal((await workout({ ...edit, data: { ...edit.data, note: "另一处的修改" } })).status, 409);
});

test("a cycle can be sent again, and a copy shares no id with its original", async (t) => {
  const { db, program } = setup(t);
  const built = buildProgram({ title: "四周", startDate: "2026-12-28", weeks: 2, days: [{ day: 1, plan: plan("推") }],
    phases: [{ id: crypto.randomUUID(), name: "基础", fromWeek: 1, toWeek: 2, color: "mint" }] });
  const created = await program(built, null);
  assert.equal(created.status, 200);
  assert.equal((await program(built, null)).program.revision, created.program.revision);
  assert.equal((await program({ ...built, title: "改名" }, null)).status, 409);
  const renamed = await program({ ...built, title: "改名" }, created.program.revision);
  assert.equal((await program({ ...built, title: "改名" }, created.program.revision)).program.revision, renamed.program.revision);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS count FROM training_programs").get().count, 1);

  const copy = programSchema.parse(copyProgram(built));
  const ids = (value) => [value.id, ...value.phases.map(({ id }) => id), ...value.sessions.map(({ id }) => id)];
  assert.ok(ids(copy).every((id) => !ids(built).includes(id)));
  assert.ok(copy.sessions.every(({ id, phaseId, plan }) => plan.programId === copy.id && plan.programSessionId === id && phaseId === copy.phases[0].id && plan.phaseId === phaseId));
  assert.equal((await program(copy, null)).status, 200);
});

test("stored JSON is compared by value", () => {
  assert.ok(sameJson({ a: 1, b: [1, { c: 2 }], d: undefined }, { b: [1, { c: 2 }], a: 1 }));
  for (const [a, b] of [[{ a: 1 }, { a: 2 }], [[1, 2], [2, 1]], [[1], [1, 2]], [{ a: null }, {}], [[], {}], [0, false]]) assert.equal(sameJson(a, b), false);
});
