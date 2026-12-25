import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync } from "node:fs";
import { registerHooks } from "node:module";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
globalThis.__spotterAgentEnv = {};
globalThis.__spotterAgentUser = null;
registerHooks({ resolve(specifier, context, next) {
  if (specifier === "cloudflare:workers") return { url: "data:text/javascript,export const env=globalThis.__spotterAgentEnv;", shortCircuit: true };
  if (specifier === "@/app/chatgpt-auth") return { url: "data:text/javascript,export async function getChatGPTUser(){return globalThis.__spotterAgentUser}", shortCircuit: true };
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + (specifier.endsWith(".json") ? "" : ".ts"), root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) { const file = new URL(specifier + ".ts", context.parentURL); if (existsSync(file)) return next(file.href, context); }
  return next(specifier, context);
} });
const official = await import("../app/mcp/route.ts");
const external = await import("../app/api/agent/mcp/route.ts");
const connections = await import("../app/api/agent/connections/route.ts");
const drafts = await import("../app/api/agent/drafts/route.ts");
const commit = await import("../app/api/agent/commit/route.ts");
const profile = await import("../app/api/agent/profile/route.ts");
const records = await import("../app/api/agent/records/route.ts");
const meals = await import("../app/api/agent/meals/route.ts");
const templates = await import("../app/api/agent/templates/route.ts");
const health = await import("../app/api/health/workout-summary/route.ts");

const { createConnection } = await import("../features/agent-access/store.ts");
const { agentProfileRef } = await import("../features/agent/profile.ts");
const { agentApiSchema } = await import("../features/agent-access/schema.ts");

function fixture(t) {
  const sqlite = new DatabaseSync(":memory:");
  const db = { sqlite, prepare(sql) {
    const statement = sqlite.prepare(sql); let values = [];
    return { bind(...args) { values = args; return this; }, async first() { return statement.get(...values) ?? null; }, async all() { return { results: statement.all(...values) }; }, async run() { return { meta: { changes: statement.run(...values).changes } }; } };
  }, async batch(statements) { sqlite.exec("BEGIN IMMEDIATE"); try { const results = []; for (const statement of statements) results.push(await statement.run()); sqlite.exec("COMMIT"); return results; } catch (error) { sqlite.exec("ROLLBACK"); throw error; } } };
  for (const file of readdirSync(new URL("drizzle/", root)).filter((file) => file.endsWith(".sql")).sort()) sqlite.exec(readFileSync(new URL("drizzle/" + file, root), "utf8"));
  globalThis.__spotterAgentEnv.DB = db;
  globalThis.__spotterAgentUser = { userId: "synthetic-browser-owner", email: "synthetic@example.invalid" };
  t.after(() => { sqlite.close(); globalThis.__spotterAgentEnv.DB = undefined; globalThis.__spotterAgentUser = null; });
  return db;
}
const origin = "https://synthetic.invalid";
function request(path, body, token, suppliedOrigin = origin) {
  return new Request(origin + path, { method: body ? "POST" : "GET", headers: { ...(body && { Origin: suppliedOrigin, "Content-Type": "application/json" }), ...(token && { Authorization: "Bearer " + token }) }, ...(body && { body: JSON.stringify(body) }) });
}
const plan = { title: "Synthetic plan", date: "2026-11-26", category: "力量训练", minutes: 30, shared: false, video: "", exercises: [{ name: "哑铃卧推", sets: 3, reps: 8, weight: 15, unit: "kg", seconds: 0 }] };
const rpc = (method, params, id = 1) => ({ jsonrpc: "2.0", id, method, ...(params && { params }) });
const value = async (response) => (await response.json()).result;

test("the existing Sites MCP keeps old tools and runs the new draft/program workflow under platform identity", async (t) => {
  const db = fixture(t);
  const profileRef = await agentProfileRef(globalThis.__spotterAgentUser.userId);
  const listed = await value(await official.POST(request("/mcp", rpc("tools/list"))));
  const names = listed.tools.map((tool) => tool.name);
  for (const name of ["get_spotter_agent_profile", "add_spotter_plans", "add_spotter_foods", "read_spotter_records", "stage_spotter_plans", "commit_spotter_draft", "stage_spotter_program"]) assert.ok(names.includes(name));
  const initialized = await value(await official.POST(request("/mcp", rpc("initialize", { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "synthetic", version: "1" } }))));
  assert.equal(initialized.protocolVersion, "2025-11-25");
  const invoke = async (name, args) => value(await official.POST(request("/mcp", rpc("tools/call", { name, arguments: args }))));
  const wrong = await invoke("stage_spotter_plans", { profileRef: await agentProfileRef("other"), requestId: crypto.randomUUID(), plans: [plan] });
  assert.equal(wrong.isError, true);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM agent_plan_drafts").get().n, 0);
  const staged = await invoke("stage_spotter_plans", { profileRef, requestId: crypto.randomUUID(), plans: [plan] });
  assert.equal(staged.isError, false);
  const draft = JSON.parse(staged.content[0].text);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM entries").get().n, 0);
  const saved = await invoke("commit_spotter_draft", { profileRef, draftId: draft.id, revision: draft.revision, confirmed: true });
  assert.equal(JSON.parse(saved.content[0].text).added, 1);
  const noId = { jsonrpc: "2.0", method: "tools/call", params: { name: "stage_spotter_plans", arguments: { profileRef, requestId: crypto.randomUUID(), plans: [plan] } } };
  assert.equal((await official.POST(request("/mcp", noId))).status, 400);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM agent_plan_drafts").get().n, 1);
  // The published schema gives minutes, shared and video a default here too.
  const short = { title: "Synthetic short plan", date: "2026-11-28", category: plan.category, exercises: plan.exercises };
  const program = { id: crypto.randomUUID(), title: "Synthetic cycle", startDate: "2026-11-27", weeks: 1, phases: [], sessions: [
    { id: crypto.randomUUID(), week: 1, day: 1, plan: { ...plan, date: "2026-11-27" } }, { id: crypto.randomUUID(), week: 1, day: 2, plan: short }] };
  const stagedProgram = JSON.parse((await invoke("stage_spotter_program", { profileRef, program, revision: null })).content[0].text);
  const preview = JSON.parse((await invoke("preview_spotter_program", { profileRef, programId: program.id, revision: stagedProgram.revision })).content[0].text);
  assert.equal(preview.counts.new, 2);
  const committed = await invoke("commit_spotter_program", { profileRef, programId: program.id, revision: stagedProgram.revision, previewToken: preview.token, confirmed: true });
  assert.equal(JSON.parse(committed.content[0].text).added, 2);
});

test("legacy Sites plan appends resolve exact actions and keep existing plan retries idempotent", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const profileRef = await agentProfileRef(owner);
  const { agentPlanWrite, agentRecordId } = await import("../features/agent/write-model.ts");
  const auth = { profileRef, confirmed: true };
  const call = async (plans) => value(await official.POST(request("/mcp", rpc("tools/call", {
    name: "add_spotter_plans", arguments: { ...auth, plans },
  }))));
  const parsed = (reply) => {
    assert.equal(reply.isError, false, reply.content[0].text);
    return JSON.parse(reply.content[0].text);
  };
  const oldPlan = { ...plan, title: "Saved before exact matching" };
  const data = agentPlanWrite.parse({ ...auth, plans: [oldPlan] }).plans[0];
  const id = await agentRecordId("plan", data);
  db.sqlite.prepare("INSERT INTO entries (owner,id,kind,payload,updated) VALUES (?,?,'plan',?,'synthetic')").run(owner, id, JSON.stringify(data));
  assert.deepEqual(parsed(await call([oldPlan])), { added: 0, skipped: 1, from: plan.date, to: plan.date });
  assert.equal(JSON.parse(db.sqlite.prepare("SELECT payload FROM entries WHERE owner = ? AND id = ?").get(owner, id).payload).exercises[0].catalogueId, undefined);

  const move = plan.exercises[0];
  const personal = "Synthetic Twist Step";
  const variation = "synthetic seated twist step";
  const insert = db.sqlite.prepare("INSERT INTO personal_library (owner,kind,id,payload,updated) VALUES (?,'exercise',?,?,'synthetic')");
  for (const [account, name] of [[owner, personal], ["different-owner", "Synthetic Seated Twist Step"]]) {
    insert.run(account, name, JSON.stringify({ kind: "exercise", item: { name } }));
  }
  const exercises = [move, { ...move, name: personal.toLowerCase() }, { ...move, name: variation }];
  const input = { ...plan, exercises };
  assert.deepEqual(parsed(await call([input])), { added: 1, skipped: 0, from: plan.date, to: plan.date });
  const saved = JSON.parse(db.sqlite.prepare("SELECT payload FROM entries WHERE owner = ? AND id != ?").get(owner, id).payload);
  assert.deepEqual(saved.exercises, [{ ...move, catalogueId: "0289" }, { ...move, name: personal }, { ...move, name: variation }]);
  assert.deepEqual(parsed(await call([{ ...input, exercises: saved.exercises }])), { added: 0, skipped: 1, from: plan.date, to: plan.date });
});

test("generic Agent REST works without a browser identity when its token is scoped and profile-checked", async (t) => {
  const db = fixture(t);
  const created = await connections.POST(request("/api/agent/connections", { action: "create", name: "Synthetic HTTP agent", scopes: ["read:context", "plans:draft", "plans:write"], expiresInDays: 7 }));
  assert.equal(created.status, 200);
  const { token, connection } = await created.json();
  const owner = globalThis.__spotterAgentUser.userId;
  const metadata = await (await connections.GET(request("/api/agent/connections"))).json();
  assert.equal(JSON.stringify(metadata).includes(token), false);
  globalThis.__spotterAgentUser = null;
  const identity = await (await profile.GET(request("/api/agent/profile", null, token))).json();
  assert.equal(identity.profileRef, await agentProfileRef(owner));
  const stage = await drafts.POST(request("/api/agent/drafts", { profileRef: identity.profileRef, requestId: crypto.randomUUID(), plans: [plan] }, token));
  assert.equal(stage.status, 200);
  const draft = await stage.json();
  const committed = await commit.POST(request("/api/agent/commit", { profileRef: identity.profileRef, draftId: draft.id, revision: draft.revision, confirmed: true }, token));
  assert.equal(committed.status, 200);
  assert.equal((await committed.json()).added, 1);
  const readOnly = await createConnection(db, owner, { name: "Read-only", scopes: ["read:context"], expiresInDays: 7 });
  assert.equal((await drafts.GET(request("/api/agent/drafts", null, readOnly.token))).status, 403);
  assert.equal((await commit.POST(request("/api/agent/commit", { profileRef: identity.profileRef, draftId: draft.id, revision: draft.revision, confirmed: true }, readOnly.token))).status, 403);
  assert.equal((await connections.GET(request("/api/agent/connections", null, token))).status, 401, "tokens cannot mint or list connections without a website session");
  globalThis.__spotterAgentUser = { userId: owner, email: "synthetic@example.invalid" };
  assert.equal((await connections.POST(request("/api/agent/connections", { action: "revoke", id: connection.id }))).status, 200);
  globalThis.__spotterAgentUser = null;
  assert.equal((await profile.GET(request("/api/agent/profile", null, token))).status, 401);
});

test("external MCP scope-filtered discovery cannot be bypassed by naming a forbidden write tool", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const { token } = await createConnection(db, owner, { name: "Synthetic reader", scopes: ["read:context"], expiresInDays: 1 });
  globalThis.__spotterAgentUser = null;
  const tools = await value(await external.POST(request("/api/agent/mcp", rpc("tools/list"), token)));
  assert.deepEqual(tools.tools.map((tool) => tool.name), ["get_spotter_agent_profile", "read_spotter_planning_context", "get_spotter_exercise_demo_skill"]);
  const denied = await value(await external.POST(request("/api/agent/mcp", rpc("tools/call", { name: "stage_spotter_plans", arguments: { profileRef: await agentProfileRef(owner), requestId: crypto.randomUUID(), plans: [plan] } }), token)));
  assert.equal(denied.isError, true);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM agent_plan_drafts").get().n, 0);
  assert.equal((await external.POST(request("/api/agent/mcp", rpc("tools/list")))).status, 401);
  assert.equal((await external.GET()).status, 405);
  const schema = agentApiSchema(origin);
  assert.ok(schema.paths["/api/agent/profile"].get);
  assert.ok(schema.components.schemas.Program.properties.sessions);
});

test("external nutrition MCP appends confirmed records for the token owner and skips retries", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const created = await connections.POST(request("/api/agent/connections", { action: "create", name: "Nutrition only", scopes: ["nutrition:write"], expiresInDays: 7 }));
  assert.equal(created.status, 200);
  const { token } = await created.json();
  const reader = await createConnection(db, owner, { name: "Read only", scopes: ["read:context"], expiresInDays: 1 });
  globalThis.__spotterAgentUser = null;
  const profileRef = (await (await profile.GET(request("/api/agent/profile", null, token))).json()).profileRef;
  const methods = await value(await external.POST(request("/api/agent/mcp", rpc("tools/list"), token)));
  assert.deepEqual(methods.tools.map(({ name }) => name), ["get_spotter_agent_profile", "import_spotter_records", "add_spotter_foods", "add_spotter_meals"]);
  assert.deepEqual(methods.tools[1].inputSchema.properties.scope.enum, ["nutrition"]);
  const meal = { kind: "nutrition", id: crypto.randomUUID(), date: plan.date, entry: { type: "meal", meal: "午餐", name: "白米饭", grams: 100, calories: 130, protein: 2.7, carbs: 28, fat: 0.3 } };
  const targets = { kind: "targets", values: { calories: 2000, protein: 130, carbs: 240, fat: 58, water: 2100 } };
  const backup = { format: "spotter-backup", version: 1, training: [], library: [meal, targets], heart: [] };
  const args = { profileRef, scope: "nutrition", confirmed: true, backup };
  const invoke = async (name, arguments_, bearer = token) => value(await external.POST(request("/api/agent/mcp", rpc("tools/call", { name, arguments: arguments_ }), bearer)));
  const put = (input, bearer) => invoke("import_spotter_records", input, bearer);
  assert.equal((await put(args, reader.token)).isError, true);
  assert.equal((await put({ ...args, profileRef: await agentProfileRef("another-owner") })).isError, true);
  assert.equal((await put({ ...args, confirmed: false })).isError, true);
  const weight = { ...meal, id: crypto.randomUUID(), entry: { type: "weight", kg: 76 } };
  assert.equal((await put({ ...args, backup: { ...backup, library: [meal, weight] } })).isError, true);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM personal_library").get().n, 0);
  const outcome = async (result) => JSON.parse((await result).content[0].text);
  assert.deepEqual(await outcome(put(args)), { scope: "饮食", added: 2, skipped: 0 });
  assert.deepEqual(await outcome(put(args)), { scope: "饮食", added: 0, skipped: 2 });
  const changedMeal = { ...meal, entry: { ...meal.entry, grams: 200 } };
  assert.deepEqual(await outcome(put({ ...args, backup: { ...backup, library: [changedMeal] } })), { scope: "饮食", added: 0, skipped: 1 });
  const foodArgs = { profileRef, confirmed: true, foods: [{ name: "常用燕麦", per100g: { calories: 380, protein: 13, carbs: 65, fat: 8 } }] };
  assert.deepEqual(await outcome(invoke("add_spotter_foods", foodArgs)), { added: 1, skipped: 0 });
  assert.deepEqual(await outcome(invoke("add_spotter_foods", foodArgs)), { added: 0, skipped: 1 });
  assert.deepEqual(db.sqlite.prepare("SELECT DISTINCT owner FROM personal_library").all().map((row) => row.owner), [owner]);
  const storedMeal = db.sqlite.prepare("SELECT payload FROM personal_library WHERE id = ?").get(meal.id);
  assert.equal(JSON.parse(storedMeal.payload).entry.grams, 100);
});

test("external record REST uses the same grants and keeps plans on the existing staged route", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const { token } = await createConnection(db, owner, { name: "Body and training", scopes: ["body:write", "training:write", "templates:write"], expiresInDays: 1 });
  const { token: templateEditor } = await createConnection(db, owner, { name: "Template and catalogue", scopes: ["templates:write", "read:context"], expiresInDays: 1 });
  const profileRef = await agentProfileRef(owner);
  const date = plan.date;
  const weight = { kind: "nutrition", id: crypto.randomUUID(), date, entry: { type: "weight", kg: 76 } };
  const backup = { format: "spotter-backup", version: 1, training: [], library: [weight], heart: [] };
  const body = { profileRef, scope: "body", confirmed: true, backup };
  const append = (input, bearer) => records.POST(request("/api/agent/records", input, bearer));
  assert.equal((await append(body)).status, 401);
  globalThis.__spotterAgentUser = null;
  assert.equal((await append({ ...body, scope: "nutrition" }, token)).status, 403);
  const saved = await append(body, token);
  assert.equal(saved.status, 200);
  assert.deepEqual(await saved.json(), { scope: "身体", added: 1, skipped: 0 });
  const template = { kind: "template", id: crypto.randomUUID(), plan };
  const templateImport = { ...body, scope: "templates", backup: { ...backup, library: [template] } };
  assert.equal((await append(templateImport, token)).status, 403);
  const savedTemplate = await append(templateImport, templateEditor);
  assert.equal((await savedTemplate.json()).added, 1);
  const directPlan = { kind: "plan", id: crypto.randomUUID(), data: plan };
  assert.equal((await append({ ...body, scope: "training", backup: { ...backup, library: [], training: [directPlan] } }, token)).status, 400);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM entries").get().n, 0);
  const started = Date.parse(date + "T13:00:00Z");
  const log = { kind: "log", id: crypto.randomUUID(), data: {
    plan, planId: "", date, started, ended: started + 1_800_000, minutes: 30, note: "", finishedVideo: false,
    rows: [Array.from({ length: 3 }, () => ({ reps: 8, weight: 15, seconds: 0, done: true }))],
  } };
  const savedLog = await append({ ...body, scope: "training", backup: { ...backup, library: [], training: [log] } }, token);
  assert.deepEqual(await savedLog.json(), { scope: "训练", added: 1, skipped: 0 });
  assert.equal(db.sqlite.prepare("SELECT kind FROM entries WHERE owner = ? AND id = ?").get(owner, log.id).kind, "log");
  const storedLog = db.sqlite.prepare("SELECT payload FROM entries WHERE owner=? AND id=?").get(owner, log.id);
  assert.deepEqual(JSON.parse(storedLog.payload).plan.exercises, plan.exercises, "preserve the imported historical snapshot");
  assert.ok(agentApiSchema(origin).paths["/api/agent/records"].post);
});

test("Agent appends only distinct personal exercises and canonicalizes template moves for the token owner", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const profileRef = await agentProfileRef(owner);
  const issue = (scopes) => createConnection(db, owner, { name: "Synthetic exercise import", scopes, expiresInDays: 1 });
  const { token } = await issue(["read:context", "training:write", "templates:write"]);
  const { token: blindWrite } = await issue(["training:write"]);
  globalThis.__spotterAgentUser = null;
  const makeExercise = (name, pinned = false, note = "") => ({ kind: "exercise", item: { name, pinned, note, videos: [] } });
  const ownProfile = makeExercise("Personal Pike", true, "Keep this note and pin");
  const otherProfile = makeExercise("Only other account rows", true, "Other private note");
  const seed = db.sqlite.prepare("INSERT INTO personal_library(owner,kind,id,day,payload,updated) VALUES (?,'exercise',?,NULL,?,'saved')");
  seed.run(owner, ownProfile.item.name, JSON.stringify(ownProfile));
  seed.run("another", otherProfile.item.name, JSON.stringify(otherProfile));
  const find = (kind, id) => db.sqlite.prepare("SELECT payload, updated FROM personal_library WHERE owner=? AND kind=? AND id=?").get(owner, kind, id);
  const importRows = (scope, library, bearer = token) => records.POST(request("/api/agent/records", {
    profileRef, scope, confirmed: true, backup: { format: "spotter-backup", version: 1, training: [], library, heart: [] },
  }, bearer));
  const desired = [makeExercise("ＤＵＭＢＢＥＬＬ BENCH PRESS"), makeExercise("personal   pike", false, "Unwanted replacement"),
    makeExercise("Personal Pike with Pause"), makeExercise("personal pike  with pause"), makeExercise(otherProfile.item.name)];
  assert.equal((await importRows("training", desired, blindWrite)).status, 403);
  const added = await importRows("training", desired);
  assert.equal(added.status, 200);
  assert.deepEqual(await added.json(), { scope: "训练", added: 2, skipped: 3 });
  assert.deepEqual(await (await importRows("training", desired)).json(), { scope: "训练", added: 0, skipped: 5 });
  const saved = find("exercise", ownProfile.item.name);
  assert.equal(saved.updated, "saved");
  assert.deepEqual(JSON.parse(saved.payload), ownProfile);
  assert.ok(find("exercise", "Personal Pike with Pause"));
  assert.notEqual(JSON.parse(find("exercise", otherProfile.item.name).payload).item.note, otherProfile.item.note);

  const moves = ["dumbbell bench press", "personal  pike", "personal pike with pause", "Personal Pike with Slow Pause"]
    .map((name, index) => ({ ...plan.exercises[0], name, reps: index + 4 }));
  const template = { kind: "template", id: crypto.randomUUID(), plan: { ...plan, exercises: moves } };
  assert.deepEqual(await (await importRows("templates", [template])).json(), { scope: "模板", added: 1, skipped: 0 });
  const stored = JSON.parse(find("template", template.id).payload);
  assert.deepEqual(stored.plan.exercises.map(({ name, catalogueId, reps }) => [name, catalogueId ?? null, reps]), [
    ["哑铃卧推", "0289", 4], ["Personal Pike", null, 5], ["Personal Pike with Pause", null, 6], ["Personal Pike with Slow Pause", null, 7],
  ]);
  assert.equal(find("exercise", "Personal Pike with Slow Pause"), undefined);

  globalThis.__spotterAgentUser = { userId: owner, email: "synthetic@example.invalid" };
  const legacyImport = async (scope, library, training = []) => {
    const result = await value(await official.POST(request("/mcp", rpc("tools/call", { name: "import_spotter_records", arguments: {
      scope, confirmed: true, backup: { format: "spotter-backup", version: 1, training, library, heart: [] },
    } }))));
    assert.equal(result.isError, false);
    return JSON.parse(result.content[0].text);
  };
  const restoredPlan = { kind: "plan", id: crypto.randomUUID(), data: { ...plan, exercises: [moves[0]] } };
  const started = Date.parse(plan.date + "T13:00:00Z");
  const restoredLog = { kind: "log", id: crypto.randomUUID(), data: { plan: restoredPlan.data, planId: "", date: plan.date,
    started, ended: started + 1_800_000, minutes: 30, note: "", finishedVideo: false,
    rows: [Array.from({ length: moves[0].sets }, () => ({ reps: 4, weight: 15, seconds: 0, done: true }))] } };
  assert.deepEqual(await legacyImport("training", [makeExercise("PERSONAL PIKE"), makeExercise("Personal Pike with Hold")], [restoredPlan, restoredLog]),
    { scope: "训练", added: 3, skipped: 1 });
  const storedTraining = (id) => JSON.parse(db.sqlite.prepare("SELECT payload FROM entries WHERE owner=? AND id=?").get(owner, id).payload);
  assert.deepEqual(storedTraining(restoredPlan.id).exercises, [stored.plan.exercises[0]], "legacy plan imports reuse the existing catalogue ID");
  assert.deepEqual(storedTraining(restoredLog.id).plan.exercises, restoredPlan.data.exercises, "legacy completed log keeps its original snapshot");
  const legacyTemplate = { ...template, id: crypto.randomUUID() };
  assert.deepEqual(await legacyImport("templates", [legacyTemplate]), { scope: "模板", added: 1, skipped: 0 });
  assert.deepEqual(JSON.parse(find("template", legacyTemplate.id).payload).plan.exercises, stored.plan.exercises);
});

test("external Agents read only granted records for the same account and append meals once", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const profileRef = await agentProfileRef(owner);
  const differentRef = await agentProfileRef("another");
  const issued = await connections.POST(request("/api/agent/connections", {
    action: "create", name: "Synthetic analysis", scopes: ["training:read", "nutrition:read", "nutrition:write"], expiresInDays: 2,
  }));
  assert.equal(issued.status, 200);
  const { token } = await issued.json();
  const readOnly = await createConnection(db, owner, { name: "Synthetic read only", scopes: ["nutrition:read"], expiresInDays: 1 });
  const other = await createConnection(db, "another", { name: "Synthetic second", scopes: ["nutrition:read", "nutrition:write"], expiresInDays: 1 });
  globalThis.__spotterAgentUser = null;

  const insert = db.sqlite.prepare("INSERT INTO entries(owner,id,kind,payload,updated) VALUES (?,?,'plan',?,'test')");
  insert.run(owner, crypto.randomUUID(), JSON.stringify(plan));
  insert.run("another", crypto.randomUUID(), JSON.stringify({ ...plan, title: "other owner's private plan" }));

  const reads = await value(await external.POST(request("/api/agent/mcp", rpc("tools/list"), token)));
  assert.deepEqual(reads.tools.find(({ name }) => name === "read_spotter_records").inputSchema.properties.scope.enum, ["training", "nutrition"]);
  const card = (name, arguments_, bearer = token) => external.POST(request("/api/agent/mcp", rpc("tools/call", { name, arguments: arguments_ }), bearer));
  const meal = { id: crypto.randomUUID(), date: plan.date, meal: "午餐", name: "Fixture oats", calories: 140, protein: 7, carbs: 22, fat: 3 };
  const body = { profileRef, confirmed: true, meals: [meal] };
  let response = await meals.POST(request("/api/agent/meals", body, token));
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), { scope: "饮食", added: 1, skipped: 0, dates: [plan.date] });
  const retry = await value(await card("add_spotter_meals", body));
  assert.equal(JSON.parse(retry.content[0].text).skipped, 1);
  assert.equal((await meals.POST(request("/api/agent/meals", body, readOnly.token))).status, 403);
  assert.equal((await meals.POST(request("/api/agent/meals", body, other.token))).status, 403);
  assert.equal((await meals.POST(request("/api/agent/meals", { ...body, confirmed: false }, token))).status, 400);
  assert.equal((await meals.POST(request("/api/agent/meals", { ...body, meals: [meal, meal] }, token))).status, 400);
  const misdated = await meals.POST(request("/api/agent/meals", { ...body, meals: [{ ...meal, date: "2062-12-01" }] }, token));
  assert.deepEqual([misdated.status, /请核对日期/.test(await misdated.text())], [400, true]);

  const nextMeal = { ...meal, id: crypto.randomUUID(), name: "Fixture berries" };
  assert.equal((await meals.POST(request("/api/agent/meals", { ...body, meals: [nextMeal] }, token))).status, 200);
  const otherMeal = { ...meal, id: crypto.randomUUID(), name: "Another owner's meal" };
  assert.equal((await meals.POST(request("/api/agent/meals", { profileRef: differentRef, confirmed: true, meals: [otherMeal] }, other.token))).status, 200);
  const weighIn = { kind: "nutrition", id: crypto.randomUUID(), date: plan.date, entry: { type: "weight", kg: 87.1 } };
  db.sqlite.prepare("INSERT INTO personal_library(owner,kind,id,day,payload,updated) VALUES (?,'nutrition',?,?,?,'test')")
    .run(owner, weighIn.id, plan.date, JSON.stringify(weighIn));

  const path = (scope, reference = profileRef, offset = 0, limit = 1) => "/api/agent/records?" + new URLSearchParams({
    profileRef: reference, scope, from: "2026-11-01", to: "2026-11-30", offset: String(offset), limit: String(limit),
  });
  assert.equal((await records.GET(request(path("nutrition"), null))).status, 401);
  assert.equal((await records.GET(request(path("nutrition", differentRef), null, token))).status, 403);
  assert.equal((await records.GET(request(path("body"), null, token))).status, 400);
  assert.equal((await records.GET(request(path("training"), null, readOnly.token))).status, 403);
  const result = await (await records.GET(request(path("nutrition"), null, token))).json();
  assert.equal(result.nextOffset, 1);
  const second = await (await records.GET(request(path("nutrition", profileRef, result.nextOffset), null, token))).json();
  assert.equal(second.nextOffset, null);
  assert.deepEqual(new Set([...result.records, ...second.records].map(({ id }) => id)), new Set([meal.id, nextMeal.id]));
  const programs = await value(await card("read_spotter_records", { profileRef, scope: "training", from: "2026-11-01", to: "2026-11-30" }));
  assert.equal(programs.isError, false);
  assert.deepEqual(JSON.parse(programs.content[0].text).records.map(({ data }) => data.title), [plan.title]);
});

test("Apple Watch summary is private, time-bound, and retries never overwrite with a partial or affect nutrition", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const checkinId = crypto.randomUUID();
  const started = Date.parse("2026-11-26T17:00:00Z");
  const ended = started + 30 * 60_000;
  const addLog = db.sqlite.prepare("INSERT INTO entries(owner,id,kind,payload,updated) VALUES (?,?,?,?,'test')");
  addLog.run(owner, checkinId, "log", JSON.stringify({ started, ended, minutes: 30 }));
  addLog.run(owner, crypto.randomUUID(), "draft", JSON.stringify({ started, ended, minutes: 30 }));
  const get = () => health.GET(request("/api/health/workout-summary?id=" + checkinId));
  const save = (data, expectedOwner = owner) => health.POST(request("/api/health/workout-summary", { id: checkinId, expectedOwner, data }));
  assert.deepEqual(await (await get()).json(), { data: null });
  const measured = { source: "apple-watch", startedAtMilliseconds: started + 10_000, endedAtMilliseconds: ended,
    activeKilocalories: 223, totalKilocalories: 259.2, averageHeartRate: 144.5 };
  assert.equal((await save({ ...measured, totalKilocalories: 200 })).status, 400);
  assert.equal((await save({ ...measured, startedAtMilliseconds: started - 900_000 })).status, 400);
  assert.equal((await save(measured, "other")).status, 403);
  assert.deepEqual(await (await save(measured)).json(), { data: measured });
  const { totalKilocalories: _total, ...partial } = measured;
  assert.deepEqual(await (await save(partial)).json(), { data: measured });
  assert.deepEqual(await (await save(measured)).json(), { data: measured });
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM workout_health_summaries").get().n, 1);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM personal_library").get().n, 0);
  globalThis.__spotterAgentUser = { userId: "other" };
  assert.equal((await get()).status, 404);
  assert.equal((await save(measured, "other")).status, 404);
  globalThis.__spotterAgentUser = null;
  assert.equal((await get()).status, 401);
  db.sqlite.prepare("DELETE FROM entries WHERE owner=? AND id=?").run(owner, checkinId);
  assert.equal(db.sqlite.prepare("SELECT COUNT(*) AS n FROM workout_health_summaries").get().n, 0);
});

test("an Agent can preview and confirm a personal template rename and exercise list change once", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const profileRef = await agentProfileRef(owner);
  const otherProfile = await agentProfileRef("another");
  const issue = (account, scopes) => createConnection(db, account, { name: "Synthetic template tool", scopes, expiresInDays: 1 });
  const { token } = await issue(owner, ["templates:read", "templates:manage", "read:context"]);
  const { token: appendOnly } = await issue(owner, ["templates:read", "templates:write"]);
  const { token: siblingToken } = await issue(owner, ["templates:manage"]);
  const { token: otherToken } = await issue("another", ["templates:manage"]);
  globalThis.__spotterAgentUser = null;

  const templateId = crypto.randomUUID();
  const revision = "2026-11-20T00:00:00.000Z";
  db.sqlite.prepare("INSERT INTO personal_library(owner,kind,id,day,payload,updated) VALUES (?,'template',?,NULL,?,?)")
    .run(owner, templateId, JSON.stringify({ kind: "template", id: templateId, plan }), revision);
  const own = () => db.sqlite.prepare("SELECT payload, updated FROM personal_library WHERE owner=? AND id=?").get(owner, templateId);
  const send = (input, bearer = token) => templates.POST(request("/api/agent/templates", input, bearer));
  const tool = async (name, arguments_, bearer = token) => value(await external.POST(request("/api/agent/mcp", rpc("tools/call", { name, arguments: arguments_ }), bearer)));
  const names = async (bearer) => (await value(await external.POST(request("/api/agent/mcp", rpc("tools/list"), bearer)))).tools.map(({ name }) => name);
  assert.ok((await names(token)).includes("commit_spotter_template_change"));
  assert.ok((await names(token)).includes("preview_spotter_template_change"));
  assert.ok(!(await names(appendOnly)).includes("preview_spotter_template_change"));
  assert.ok(agentApiSchema(origin).paths["/api/agent/templates"].post);

  const listed = await (await records.GET(request(`/api/agent/records?scope=templates&profileRef=${profileRef}`, null, token))).json();
  assert.equal(listed.records[0].revision, revision);
  const exercises = [{ ...plan.exercises[0], name: "Synthetic Row with Pause", reps: 10 }, { ...plan.exercises[0], name: "Dumbbell bench press" }];
  const change = { kind: "update", title: "Synthetic renamed template", exercises };
  const input = { action: "preview", profileRef, templateId, revision, change };
  assert.equal((await send(input, null)).status, 401);
  assert.equal((await send(input, appendOnly)).status, 403);
  assert.equal((await send(input, siblingToken)).status, 403);
  assert.equal((await send(input, otherToken)).status, 403);
  assert.equal((await send({ ...input, profileRef: otherProfile }, otherToken)).status, 404);
  assert.equal((await send({ ...input, change: { kind: "update", exercises: [] } })).status, 400);
  assert.equal((await send({ ...input, revision: "old" })).status, 409);
  const before = own();
  const renameOnly = await (await send({ ...input, change: { kind: "update", title: change.title } }, siblingToken)).json();
  assert.equal(renameOnly.linkedPlanEffect, "none");
  assert.deepEqual(renameOnly.after.exercises, plan.exercises);
  db.sqlite.prepare("UPDATE agent_template_changes SET next_payload=? WHERE id=?")
    .run(JSON.stringify({ kind: "template", id: templateId, plan: { ...renameOnly.after, exercises } }), renameOnly.previewToken);
  assert.equal((await send({ action: "commit", profileRef, confirmed: true, previewToken: renameOnly.previewToken }, siblingToken)).status, 403,
    "an unresolved preview staged by a previous server version cannot bypass catalogue scope");
  const preview = await send(input);
  assert.equal(preview.status, 200);
  const { after, previewToken, linkedPlanEffect } = await preview.json();
  assert.equal(linkedPlanEffect, "follow-template-unless-customized");
  assert.deepEqual(after, { ...plan, title: change.title, exercises: [exercises[0], { ...plan.exercises[0], catalogueId: "0289" }] });
  assert.deepEqual(own(), before);
  const commitInput = { profileRef, previewToken, confirmed: true };
  assert.equal((await send({ action: "commit", ...commitInput, confirmed: false })).status, 400);
  assert.equal((await send({ action: "commit", ...commitInput, change })).status, 400);
  assert.equal((await send({ action: "commit", ...commitInput }, siblingToken)).status, 404);
  assert.equal((await tool("commit_spotter_template_change", commitInput, appendOnly)).isError, true);
  const profileName = "SYNTHETIC ROW WITH PAUSE";
  const scopedProfile = { kind: "exercise", item: { name: profileName, pinned: true, note: "Existing user preference", videos: [] } };
  db.sqlite.prepare("INSERT INTO personal_library(owner,kind,id,day,payload,updated) VALUES (?,'exercise',?,NULL,?,?)")
    .run(owner, profileName, JSON.stringify(scopedProfile), revision);
  assert.equal((await send({ action: "commit", ...commitInput })).status, 409, "do not change a reviewed movement after the catalogue changes");
  assert.deepEqual(own(), before);
  db.sqlite.prepare("DELETE FROM personal_library WHERE owner=? AND kind='exercise' AND id=?").run(owner, profileName);
  const applied = await tool("commit_spotter_template_change", commitInput);
  assert.equal(applied.isError, false);
  const receipt = JSON.parse(applied.content[0].text);
  const updated = own();
  assert.deepEqual(receipt, { templateId, revision: updated.updated, status: "updated" });
  assert.notEqual(updated.updated, revision);
  assert.deepEqual(JSON.parse(updated.payload).plan, after);
  assert.deepEqual(await (await send({ action: "commit", ...commitInput })).json(), receipt);
  assert.deepEqual(own(), updated);
  const proposal = db.sqlite.prepare("SELECT next_payload FROM agent_template_changes WHERE id=?").get(previewToken);
  assert.equal(proposal.next_payload, null);
});

test("Agent template deletion rejects stale and expired previews and preserves linked planned sessions", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const profileRef = await agentProfileRef(owner);
  const { token } = await createConnection(db, owner, { name: "Synthetic template management", scopes: ["templates:manage"], expiresInDays: 1 });
  globalThis.__spotterAgentUser = null;
  const templateId = crypto.randomUUID();
  const revision = "2026-11-20T00:00:00.000Z";
  const template = { kind: "template", id: templateId, plan };
  const seedLibrary = db.sqlite.prepare("INSERT INTO personal_library(owner,kind,id,day,payload,updated) VALUES (?,'template',?,NULL,?,?)");
  for (const person of [owner, "another"]) seedLibrary.run(person, templateId, JSON.stringify(template), revision);
  const linked = { ...plan, title: "Scheduled plan", templateId, exercises: [] };
  const chosen = [{ ...plan.exercises[0], name: "哑铃肩推" }];
  const custom = { ...linked, ownExercises: true, exercises: chosen };
  const seed = db.sqlite.prepare("INSERT INTO entries(owner,id,kind,payload,updated) VALUES (?,?,?,?,?)");
  const regularId = crypto.randomUUID();
  const customId = crypto.randomUUID();
  const unrelatedId = crypto.randomUUID();
  seed.run(owner, regularId, "plan", JSON.stringify(linked), revision);
  seed.run(owner, customId, "plan", JSON.stringify(custom), revision);
  seed.run("another", unrelatedId, "plan", JSON.stringify(linked), revision);
  const fetchPlan = (id) => JSON.parse(db.sqlite.prepare("SELECT payload FROM entries WHERE id=?").get(id).payload);
  const send = (input) => templates.POST(request("/api/agent/templates", { profileRef, ...input }, token));
  const preview = async (stamp) => {
    const response = await send({ action: "preview", templateId, revision: stamp, change: { kind: "delete" } });
    assert.equal(response.status, 200);
    return response.json();
  };
  const apply = (previewToken) => send({ action: "commit", previewToken, confirmed: true });

  const old = await preview(revision);
  assert.equal(old.after, null);
  assert.equal(old.linkedPlans, 2);
  assert.equal(old.followsTemplateExercises, 1);
  assert.equal(old.linkedPlanEffect, "detach-and-keep");
  const nextRevision = "2026-11-20T00:00:01.000Z";
  db.sqlite.prepare("UPDATE personal_library SET updated=? WHERE owner=? AND id=?").run(nextRevision, owner, templateId);
  assert.equal((await apply(old.previewToken)).status, 409);
  assert.deepEqual(fetchPlan(regularId), linked);
  assert.deepEqual(fetchPlan(customId), custom);
  const timedOut = await preview(nextRevision);
  db.sqlite.prepare("UPDATE agent_template_changes SET expires_at='2000-01-01T00:00:00.000Z' WHERE id=?").run(timedOut.previewToken);
  assert.equal((await apply(timedOut.previewToken)).status, 409);
  assert.deepEqual(fetchPlan(regularId), linked);

  const latest = await preview(nextRevision);
  db.sqlite.exec("CREATE TRIGGER force_template_retry BEFORE DELETE ON personal_library WHEN OLD.kind='template' " +
    "BEGIN SELECT RAISE(ABORT, 'synthetic template deletion failure'); END");
  assert.equal((await apply(latest.previewToken)).status, 500);
  assert.deepEqual(fetchPlan(regularId), linked, "receipt and linked sessions roll back together on a failed delete");
  assert.equal(db.sqlite.prepare("SELECT result FROM agent_template_changes WHERE id=?").get(latest.previewToken).result, null);
  db.sqlite.exec("DROP TRIGGER force_template_retry");
  const deleted = await apply(latest.previewToken);
  assert.equal(deleted.status, 200);
  const receipt = { templateId, revision: null, status: "deleted" };
  assert.deepEqual(await deleted.json(), receipt);
  assert.equal(db.sqlite.prepare("SELECT 1 FROM personal_library WHERE owner=? AND id=?").get(owner, templateId), undefined);
  assert.ok(db.sqlite.prepare("SELECT 1 FROM personal_library WHERE owner='another' AND id=?").get(templateId));
  assert.deepEqual(fetchPlan(regularId), { ...plan, title: linked.title });
  assert.deepEqual(fetchPlan(customId), { ...plan, title: linked.title, exercises: chosen });
  assert.deepEqual(fetchPlan(unrelatedId), linked);
  assert.deepEqual(await (await apply(latest.previewToken)).json(), receipt);
});

test("rejected Agent input names the field and the limit without repeating what was sent", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const { token } = await createConnection(db, owner, { name: "Synthetic", scopes: ["read:context", "plans:draft", "nutrition:write"], expiresInDays: 1 });
  const profileRef = await agentProfileRef(owner);
  globalThis.__spotterAgentUser = null;
  const wrong = { profileRef, requestId: crypto.randomUUID(), plans: [{ ...plan, category: "private words", exercises: [{ ...plan.exercises[0], restSeconds: 900 }] }] };
  const rest = await drafts.POST(request("/api/agent/drafts", wrong, token));
  assert.equal(rest.status, 400);
  const { error } = await rest.json();
  assert.match(error, /plans\[0\]\.category：可选值为 力量训练、/);
  assert.match(error, /plans\[0\]\.exercises\[0\]\.restSeconds：不能大于 600/);
  assert.doesNotMatch(error, /private words|draftId/);
  const call = async (name, args) => (await value(await external.POST(request("/api/agent/mcp", rpc("tools/call", { name, arguments: args }), token)))).content[0].text;
  assert.equal(await call("stage_spotter_plans", wrong), error);
  assert.match(await call("add_spotter_meals", { profileRef, confirmed: true, meals: [{ id: crypto.randomUUID(), date: plan.date, meal: "夜宵", name: "x", calories: 1, protein: 1, carbs: 1 }] }),
    /meals\[0\]\.meal：可选值为 .*；meals\[0\]\.fat：缺少这一项/);
  const program = { id: crypto.randomUUID(), title: "Cycle", startDate: plan.date, weeks: 1, phases: [],
    sessions: [{ id: crypto.randomUUID(), week: 1, day: 1, plan }, { id: crypto.randomUUID(), week: 1, day: 3, plan }] };
  assert.equal(await call("stage_spotter_program", { profileRef, program, revision: null }), "请修改后重试：program.sessions[1]：训练日期、周次或私人快照无效。");
  assert.match(await call("read_spotter_planning_context", {}), /profileRef：请使用 get_spotter_agent_profile/);
});

test("an Agent reads linked plans as edited, reports deleted plans, and cannot store a meal the owner cannot edit", async (t) => {
  const db = fixture(t);
  const owner = globalThis.__spotterAgentUser.userId;
  const { token } = await createConnection(db, owner, { name: "Synthetic", scopes: ["training:read", "nutrition:write"], expiresInDays: 1 });
  const profileRef = await agentProfileRef(owner);
  const templateId = crypto.randomUUID();
  const newer = { ...plan, title: "Template", exercises: [{ ...plan.exercises[0], name: "引体向上", sets: 5 }] };
  db.sqlite.prepare("INSERT INTO personal_library(owner,kind,id,payload,updated) VALUES (?,'template',?,?,'test')").run(owner, templateId, JSON.stringify({ kind: "template", id: templateId, plan: newer }));
  const insert = db.sqlite.prepare("INSERT INTO entries(owner,id,kind,payload,updated) VALUES (?,?,'plan',?,'test')");
  insert.run(owner, "11111111-1111-4111-8111-111111111111", JSON.stringify({ ...plan, title: "Linked", templateId }));
  insert.run(owner, "22222222-2222-4222-8222-222222222222", JSON.stringify({ ...plan, title: "Own moves", templateId, ownExercises: true }));
  insert.run(owner, "33333333-3333-4333-8333-333333333333", JSON.stringify({ ...plan, title: "Template gone", templateId: crypto.randomUUID() }));
  const query = new URLSearchParams({ profileRef, scope: "training", from: plan.date, to: plan.date });
  const read = await (await records.GET(request("/api/agent/records?" + query, null, token))).json();
  assert.deepEqual(read.records.map(({ data }) => [data.title, data.exercises[0].name]), [["Linked", "引体向上"], ["Own moves", "哑铃卧推"], ["Template gone", "哑铃卧推"]]);

  const meal = { kind: "nutrition", id: crypto.randomUUID(), date: plan.date, sourceWorkoutId: crypto.randomUUID(),
    entry: { type: "meal", meal: "加餐", name: "Shake", calories: 120, protein: 24, carbs: 3, fat: 1 } };
  const append = await records.POST(request("/api/agent/records", { profileRef, scope: "nutrition", confirmed: true,
    backup: { format: "spotter-backup", version: 1, training: [], library: [meal], heart: [] } }, token));
  assert.equal((await append.json()).added, 1);
  assert.equal("sourceWorkoutId" in JSON.parse(db.sqlite.prepare("SELECT payload FROM personal_library WHERE id = ?").get(meal.id).payload), false);

  const direct = async () => JSON.parse((await value(await official.POST(request("/mcp", rpc("tools/call", { name: "add_spotter_plans", arguments: { profileRef, confirmed: true, plans: [plan] } }))))).content[0].text);
  assert.equal((await direct()).added, 1);
  assert.equal((await direct()).notAdded, undefined, "a plan still on the calendar is only a retry");
  db.sqlite.prepare("UPDATE entries SET kind = 'deleted-plan', payload = '{}' WHERE json_extract(payload, '$.title') = ?").run(plan.title);
  const repeated = await direct();
  assert.deepEqual([repeated.added, repeated.skipped, repeated.notAdded], [0, 1, 1]);
});
