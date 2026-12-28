import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const boundary = Symbol.for("spotter-offline-checkin-test");
const worker = { owner: "member:a", env: {} };
globalThis[boundary] = worker;
const mocked = (code) => ({ url: "data:text/javascript," + encodeURIComponent(code), shortCircuit: true });
registerHooks({ resolve(specifier, context, next) {
  if (specifier === "cloudflare:workers") {
    return mocked('export const env = globalThis[Symbol.for("spotter-offline-checkin-test")].env;');
  }
  if ((specifier === "../../chatgpt-auth" && context.parentURL?.endsWith("/app/api/workout/route.ts")) || specifier === "@/app/chatgpt-auth") {
    return mocked('export async function getChatGPTUser() { const userId = globalThis[Symbol.for("spotter-offline-checkin-test")].owner; return userId ? { userId, email: "offline-example@example.com" } : null; }');
  }
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const typeScript = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(typeScript)) return next(typeScript.href, context);
  }
  return next(specifier, context);
} });

const { GET, POST } = await import("../app/api/workout/route.ts");
const {
  checkinRejected, discardCheckin, finalizeCheckin, hasWorkoutCheckinKey, isCheckinQueued, mergePendingCheckins, queueCheckin, readCheckins,
  replayCheckin, setCheckinRejected,
} = await import("../features/training/checkin-outbox.ts");
const { draftSessionSchema, sessionSchema, startFreeSession, startSession } = await import("../features/training/model.ts");
const { makeDraftSync } = await import("../features/training/draft-sync.ts");
const { mergeDrafts, sameDraft, sameProgress } = await import("../features/training/merge-draft.ts");
const { crossedRestDeadline, restReminderMode } = await import("../features/training/rest-reminder.ts");

const owner = "member:a";
const another = "member";
const logId = "03f1eaab-2612-4955-8c54-f3246ec7ebc4";
const secondId = "e1815a88-0139-43a4-a975-0d08b386e0ca";
const plan = {
  title: "离线训练", date: "2026-11-23", minutes: 0, category: "力量训练", shared: false, video: "",
  exercises: [{ name: "哑铃卧推", sets: 1, reps: 10, weight: 20, unit: "kg", seconds: 0 }],
};
const start = new Date(2026, 10, 23, 23, 56).getTime();
const end = new Date(2026, 10, 24, 0, 1).getTime();
function workout(done = true) {
  const session = startSession(plan, "", plan.date);
  session.started = start;
  session.clock = { elapsed: 0, runningSince: start };
  session.rows[0][0].done = done;
  return session;
}

function memoryStorage() {
  const items = new Map();
  return {
    get length() { return items.size; },
    key: (i) => [...items.keys()][i] ?? null,
    getItem: (key) => items.get(key) ?? null,
    setItem: (key, data) => items.set(key, data),
    removeItem: (key) => items.delete(key),
  };
}

function database(t) {
  const sql = new DatabaseSync(":memory:");
  sql.exec("CREATE TABLE entries (owner TEXT, id TEXT, kind TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, id))");
  worker.env.DB = {
    async batch(statements) {
      sql.exec("BEGIN");
      try {
        const outputs = [];
        for (const statement of statements) outputs.push(await statement.run());
        sql.exec("COMMIT");
        return outputs;
      } catch (reason) {
        sql.exec("ROLLBACK");
        throw reason;
      }
    },
    prepare(query) {
      const statement = sql.prepare(query);
      let values = [];
      return {
        bind(...args) { values = args; return this; },
        async first() { return statement.get(...values) ?? null; },
        async all() { return { results: statement.all(...values) }; },
        async run() {
          return statement.columns().length ? { results: statement.all(...values), meta: { changes: 0 } }
            : { meta: { changes: statement.run(...values).changes } };
        },
      };
    },
  };
  t.after(() => { worker.env.DB = undefined; sql.close(); });
  return sql;
}

function request(body) {
  return new Request("https://spotter.example/api/workout", {
    method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body),
  });
}

test("checked protein serving syncs one snack, including the mixer, through retries and workout edits", async (t) => {
  const { defaultWorkoutProteinProduct, proteinPreference, withoutProteinShake, proteinProductSchema } =
    await import("../features/training/protein.ts");
  const { publicPartnerSession } = await import("../features/friends/public-training.ts");
  const sql = database(t);
  sql.exec("CREATE TABLE personal_library (owner TEXT, kind TEXT, id TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, kind, id))");
  worker.owner = owner;
  const product = proteinProductSchema.parse({
    id: secondId, name: "合成试验乳清", scoopGrams: 30, cupMl: 600, scoopEstimated: true, powderEstimated: true,
    powder: { calories: 400, protein: 75, carbs: 8, fat: 7 },
    mixer: { name: "试验牛奶", per100ml: { calories: 48, protein: 3.4, carbs: 5, fat: 1.5 } },
  });
  const otherProduct = { ...product, id: logId, name: "另一款乳清" };
  const incomplete = { ...otherProduct, powder: undefined };
  assert.equal(defaultWorkoutProteinProduct([otherProduct, product]), undefined);
  assert.equal(defaultWorkoutProteinProduct([incomplete, product]), product);
  assert.equal(defaultWorkoutProteinProduct([incomplete, product], incomplete.id), undefined);
  assert.equal(proteinPreference.safeParse({ kind: "protein-preference", enabled: true }).success, true);
  const preference = proteinPreference.parse({ kind: "protein-preference", enabled: true, defaultProductId: product.id });
  const selected = defaultWorkoutProteinProduct([otherProduct, product], preference.defaultProductId);
  assert.equal(selected, product);
  const { data } = finalizeCheckin({ ...workout(), proteinShake: true, proteinProduct: selected }, end);
  assert.deepEqual(sessionSchema.parse(data).proteinProduct, product);
  assert.equal(sessionSchema.safeParse({ ...data, proteinShake: false }).success, false);
  assert.equal(withoutProteinShake(data).proteinProduct, undefined);
  assert.equal(publicPartnerSession(data, "").proteinProduct, undefined);
  const postLog = (checked) => POST(request({ action: "log", expectedOwner: owner, id: logId, data: checked }));
  const first = await postLog(data);
  assert.equal(first.status, 200);
  const { updated } = await first.json();
  const meal = () => sql.prepare("SELECT payload FROM personal_library WHERE owner = ? AND kind = 'nutrition'").all(owner)
    .map(({ payload }) => JSON.parse(payload));
  const original = meal();
  assert.equal(original.length, 1);
  assert.equal(original[0].sourceWorkoutId, logId);
  assert.deepEqual(original[0].entry, {
    type: "meal", meal: "加餐", name: product.name + "（估算）", grams: 630, calories: 408, protein: 42.9, carbs: 32.4, fat: 11.1,
  });

  const retry = await postLog({ ...data, proteinProduct: { ...product, cupMl: 300 } });
  assert.equal(retry.status, 200);
  assert.deepEqual(meal(), original);
  const moved = { ...data, date: "2026-11-25" };
  const edited = await POST(request({ action: "editLog", id: logId, revision: updated, data: moved }));
  assert.equal(edited.status, 200);
  assert.equal(meal()[0].date, moved.date);
  const cleared = await POST(request({ action: "editLog", id: logId, revision: (await edited.json()).updated,
    data: { ...moved, proteinShake: false, proteinProduct: undefined } }));
  assert.equal(cleared.status, 200);
  assert.deepEqual(meal(), []);
});

test("a stale plan review cannot save to the newly signed-in account", async (t) => {
  const sql = database(t);
  worker.owner = another;
  const response = await POST(request({ action: "plans", expectedOwner: owner, skipExisting: true,
    items: [{ id: logId, data: plan }] }));
  assert.equal(response.status, 409);
  assert.equal((await response.json()).code, "account_mismatch");
  assert.equal(sql.prepare("SELECT COUNT(*) AS count FROM entries").get().count, 0);
});

test("queued check-ins keep tap-time date, duration and distinct keys for same-browser accounts", () => {
  const storage = memoryStorage();
  const receipt = finalizeCheckin(workout(), end);
  assert.equal(receipt.data.date, "2026-11-24");
  assert.equal(receipt.data.ended, end);
  assert.equal(receipt.data.minutes, 5);
  assert.equal(receipt.data.clock.runningSince, null);
  assert.throws(() => finalizeCheckin(workout(false), end), /至少完成一组/);

  const first = queueCheckin(storage, owner, logId, receipt);
  const next = queueCheckin(storage, owner, logId, finalizeCheckin(workout(), end + 180_000));
  assert.deepEqual(next, first);
  queueCheckin(storage, owner, secondId, receipt);
  queueCheckin(storage, another, logId, receipt);
  assert.deepEqual(readCheckins(storage, owner).map((row) => row.id), [logId, secondId]);
  assert.deepEqual(readCheckins(storage, another).map((row) => [row.owner, row.id]), [[another, logId]]);
  assert.equal(hasWorkoutCheckinKey(another, storage.key(0)), false);
  assert.equal(hasWorkoutCheckinKey(owner, storage.key(0)), true);
  assert.equal(isCheckinQueued(storage, owner, logId), true);

  const old = { ...first, kind: "draft" };
  const other = { ...first, owner: another };
  assert.deepEqual(mergePendingCheckins([old, other], readCheckins(storage, owner), owner)
    .map((entry) => [entry.owner, entry.id, entry.kind]),
    [[owner, logId, "log"], [owner, secondId, "log"], [another, logId, "log"]]);
  assert.equal(mergePendingCheckins([first], [first], owner)[0], first);
});

test("real log endpoint retries lost replies by UUID and rejects wrong-account drafts or check-ins", async (t) => {
  const sql = database(t);
  const storage = memoryStorage();
  const queued = queueCheckin(storage, owner, logId, finalizeCheckin(workout(), end));
  worker.owner = another;
  for (const action of ["draft", "log"]) {
    const response = await POST(request({ action, expectedOwner: owner, id: logId, data: queued.data }));
    assert.equal(response.status, 403);
    assert.equal((await response.json()).code, "account_mismatch");
  }
  assert.equal(sql.prepare("SELECT COUNT(*) AS count FROM entries").get().count, 0);
  await assert.rejects(replayCheckin(storage, owner, logId, async (body) => {
    const response = await POST(request({ action: "log", ...body }));
    assert.equal(response.status, 403);
    throw new Error("switch account");
  }), /switch account/);
  assert.equal(isCheckinQueued(storage, owner, logId), true);

  worker.owner = owner;
  const existingDraft = await POST(request({ action: "draft", id: logId, data: workout() }));
  assert.equal(existingDraft.status, 200);
  await assert.rejects(replayCheckin(storage, owner, logId, async (body) => {
    const response = await POST(request({ action: "log", ...body }));
    assert.equal(response.status, 200);
    throw new Error("reply lost after save");
  }), /reply lost after save/);
  assert.equal(isCheckinQueued(storage, owner, logId), true);
  const first = sql.prepare("SELECT payload, updated FROM entries WHERE owner = ? AND id = ?").get(owner, logId);
  const receipt = await replayCheckin(storage, owner, logId, async (body) => {
    assert.equal(body.expectedOwner, owner);
    assert.equal(body.id, logId);
    assert.equal(body.data.ended, end);
    const response = await POST(request({ action: "log", ...body }));
    assert.equal(response.status, 200);
    return response.json();
  });
  assert.deepEqual(receipt.data, JSON.parse(first.payload));
  assert.equal(receipt.updated, first.updated);
  assert.equal(isCheckinQueued(storage, owner, logId), false);
  assert.equal(sql.prepare("SELECT COUNT(*) AS count FROM entries").get().count, 1);
  const lateDraft = await POST(request({ action: "draft", expectedOwner: owner, id: logId, data: workout() }));
  assert.equal(lateDraft.status, 409);
  assert.equal(await replayCheckin(storage, owner, logId, () => assert.fail("synced queue should be empty")), undefined);
});

test("incline walks keep exact workout time, machine units and zero-percent grades through checkout, replay and historical edits", async (t) => {
  database(t);
  worker.owner = owner;
  const draft = startFreeSession(plan.date, "incline");
  draft.started = start;
  draft.clock = { elapsed: 37_000, runningSince: null };
  draft.cardio.incline = { kind: "level", value: 6.5 };
  draft.cardio.distanceKm = 0.72;
  draft.cardio.speedKmh = 5.1;
  assert.equal(draftSessionSchema.safeParse(draft).success, true);
  assert.equal(sessionSchema.safeParse(draft).success, false);
  assert.equal((await POST(request({ action: "draft", id: logId, expectedOwner: owner, data: draft }))).status, 200);
  const storage = memoryStorage();
  const receipt = finalizeCheckin(draft, end);
  assert.equal(receipt.data.cardio.durationSeconds, 37);
  assert.deepEqual(receipt.data.rows, []);
  assert.equal(receipt.data.minutes, 1);
  assert.equal(finalizeCheckin({ ...draft, cardio: { ...draft.cardio, durationSeconds: 245 } }, end).data.minutes, 4);
  assert.throws(() => finalizeCheckin({ ...draft, clock: { elapsed: 0, runningSince: null } }, end), /记录有氧训练时长/);
  assert.equal(draftSessionSchema.safeParse({ ...draft, cardio: { ...draft.cardio, incline: { kind: "level", value: -2.5 } } }).success, false);

  queueCheckin(storage, owner, logId, receipt);
  const saved = await replayCheckin(storage, owner, logId, async (body) => {
    const response = await POST(request({ action: "log", ...body }));
    assert.equal(response.status, 200);
    return response.json();
  });
  assert.deepEqual(saved.data.cardio, { ...draft.cardio, durationSeconds: 37 });
  const changes = { ...saved.data, minutes: 4, cardio: { ...saved.data.cardio, durationSeconds: 245, incline: { kind: "percent", value: 0 } } };
  const updated = await POST(request({ action: "editLog", id: logId, revision: saved.updated, data: changes }));
  assert.equal(updated.status, 200);
  assert.deepEqual((await updated.json()).data.cardio, changes.cardio);
  const { backupSchema, emptyBackup } = await import("../features/data/model.ts");
  const restored = backupSchema.parse({ ...emptyBackup(), training: [{ kind: "log", id: logId, data: changes }] });
  assert.deepEqual(restored.training[0].data.cardio, changes.cardio);
});

test("general cardio and HIIT accept duration-only check-ins from the shared app route", async (t) => {
  const sql = database(t);
  worker.owner = owner;
  for (const [activity, id] of [["cardio", logId], ["hiit", secondId]]) {
    const draft = startFreeSession(plan.date, activity);
    draft.started = start;
    draft.clock = { elapsed: 97_000, runningSince: null };
    assert.equal(draftSessionSchema.safeParse(draft).success, true);
    assert.equal(sessionSchema.safeParse(draft).success, false);
    const finalized = finalizeCheckin(draft, end).data;
    assert.deepEqual(finalized.cardio, { activity, durationSeconds: 97 });
    assert.deepEqual(finalized.rows, []);
    assert.equal(draftSessionSchema.safeParse({ ...draft, cardio: { activity, incline: { kind: "percent" } } }).success, false);
    const response = await POST(request({ action: "log", id, expectedOwner: owner, data: finalized }));
    assert.equal(response.status, 200);
    assert.deepEqual((await response.json()).data.cardio, finalized.cardio);
  }
  assert.equal(sql.prepare("SELECT COUNT(*) AS count FROM entries WHERE owner=? AND kind='log'").get(owner).count, 2);
});

test("expanded native cardio activities keep their kind and measurements through saved drafts and check-ins", async (t) => {
  const sql = database(t);
  worker.owner = owner;
  const activities = ["running", "treadmill-running", "cycling", "stationary-cycling", "rowing",
    "elliptical", "walking", "stair-climbing", "swimming", "jump-rope"];
  for (const activity of activities) {
    const id = crypto.randomUUID();
    const draft = startFreeSession(plan.date, "cardio");
    draft.started = start;
    draft.clock = { elapsed: 97_000, runningSince: null };
    draft.cardio = { activity, ...(!["stair-climbing", "jump-rope"].includes(activity) && {
      distanceKm: 0.35, speedKmh: activity.includes("cycling") ? 56 : 10,
    }) };
    assert.equal((await POST(request({ action: "draft", id, expectedOwner: owner, data: draft }))).status, 200);
    const log = finalizeCheckin(draft, end).data;
    const response = await POST(request({ action: "log", id, expectedOwner: owner, data: log }));
    assert.equal(response.status, 200);
    assert.deepEqual((await response.json()).data.cardio, { ...draft.cardio, durationSeconds: 97 });
  }
  const draft = startFreeSession(plan.date, "cardio");
  assert.equal(draftSessionSchema.safeParse({ ...draft, cardio: { activity: "running", speedKmh: 56 } }).success, false);
  assert.equal(draftSessionSchema.safeParse({ ...draft, cardio: { activity: "cycling", speedKmh: 121 } }).success, false);
  assert.equal(draftSessionSchema.safeParse({ ...draft, cardio: { activity: "unknown" } }).success, false);
  assert.equal(sql.prepare("SELECT COUNT(*) AS count FROM entries WHERE owner=? AND kind='log'").get(owner).count, activities.length);
});

test("an offline draft deletion stays account-scoped and cannot remove a completed workout", async (t) => {
  const sql = database(t);
  worker.owner = owner;
  const draft = { action: "draft", id: logId, expectedOwner: owner, data: workout(false) };
  const remove = { action: "delete", kind: "draft", id: logId, expectedOwner: owner };
  assert.equal((await POST(request(draft))).status, 200);
  worker.owner = another;
  assert.equal((await POST(request(remove))).status, 403);
  assert.equal(sql.prepare("SELECT COUNT(*) AS count FROM entries WHERE owner=?").get(another).count, 0);
  worker.owner = owner;
  assert.equal((await POST(request(remove))).status, 200);
  assert.equal((await POST(request(remove))).status, 200);
  assert.equal((await POST(request(draft))).status, 409);
  const completed = finalizeCheckin(workout(), end);
  assert.equal((await POST(request({ action: "log", id: secondId, expectedOwner: owner, data: completed.data }))).status, 200);
  assert.equal((await POST(request({ ...remove, id: secondId }))).status, 409);
  assert.deepEqual(sql.prepare("SELECT kind FROM entries WHERE owner=? ORDER BY kind").all(owner).map(({ kind }) => kind),
    ["deleted-draft", "log"]);
});

test("workout overview and explicit history keep private data scoped and preserve old completion state", async (t) => {
  const sql = database(t);
  sql.exec(`
    CREATE TABLE rooms(id TEXT PRIMARY KEY, invite TEXT, owner TEXT);
    CREATE TABLE members(user TEXT PRIMARY KEY, room TEXT, name TEXT);
    CREATE TABLE spotter_access_accounts(id TEXT PRIMARY KEY, display_name TEXT);
    CREATE TABLE spotter_account_handles(owner TEXT PRIMARY KEY, username TEXT, tag TEXT);
    CREATE TABLE friend_profiles(owner TEXT PRIMARY KEY, recent_only INTEGER DEFAULT 0);
    CREATE TABLE personal_library(owner TEXT, kind TEXT, id TEXT, payload TEXT);
    CREATE TABLE buddy_workout_appointments(id TEXT PRIMARY KEY, room TEXT, sender TEXT, recipient TEXT, starts_at INTEGER, status TEXT);
    CREATE TABLE coaching_assignments(id TEXT PRIMARY KEY, student_id TEXT, status TEXT);
  `);
  worker.owner = owner;
  const today = Date.now();
  const day = (offset) => new Date(today + offset * 86_400_000).toISOString().slice(0, 10);
  const old = day(-120);
  const cutoff = day(-62);
  const recent = day(-1);
  const buddy = "other-buddy";
  const insert = sql.prepare("INSERT INTO entries VALUES (?, ?, ?, ?, ?)");
  const seed = (who, id, kind, date, planId = "") => {
    const data = kind === "plan" ? { ...plan, date, shared: who === buddy } :
      { ...workout(), date, planId, ended: end, note: "Synthetic private note" };
    insert.run(who, id, kind, JSON.stringify(data), "2026-11-24T00:00:00Z");
  };
  seed(owner, "old-plan", "plan", old);
  seed(owner, "old-log", "log", old, "old-plan");
  seed(owner, "old-draft", "draft", old);
  seed(owner, "boundary-log", "log", cutoff);
  seed(owner, "recent-log", "log", recent);
  seed(buddy, "buddy-plan", "plan", old);
  seed(buddy, "buddy-old-log", "log", old, "buddy-plan");
  seed(buddy, "buddy-recent-log", "log", recent);
  seed(another, "unrelated-log", "log", recent);
  sql.prepare("INSERT INTO rooms VALUES (?, ?, ?)").run("shared-room", "synthetic-invite", owner);
  sql.prepare("INSERT INTO members VALUES (?, ?, ?)").run(owner, "shared-room", "Synthetic Owner");
  sql.prepare("INSERT INTO members VALUES (?, ?, ?)").run(buddy, "shared-room", "Synthetic Buddy");
  const get = (query = "") => GET(new Request("https://spotter.example/api/workout" + query));
  const identifiers = (state) => new Set(state.entries.map(({ id }) => id));
  const overviewResponse = await get("?scope=overview");
  assert.equal(overviewResponse.status, 200);
  const overview = await overviewResponse.json();
  assert.equal(overview.historyFrom, cutoff);
  assert.deepEqual(overview.completedPlanIds, ["old-plan"]);
  assert.deepEqual(identifiers(overview),
    new Set(["old-plan", "old-draft", "boundary-log", "recent-log", "buddy-plan", "buddy-recent-log"]));
  const historyQuery = `?scope=history&from=${old}&to=${old}`;
  const older = await (await get(historyQuery)).json();
  assert.deepEqual(identifiers(older), new Set(["old-log", "buddy-old-log"]));
  const shared = older.entries.find(({ owner }) => owner === buddy).data;
  assert.equal(shared.planId, "buddy-plan");
  assert.equal(shared.ended, undefined);
  assert.equal(shared.note, "");
  const legacy = await (await get()).json();
  assert.ok(identifiers(legacy).has("old-log"));
  assert.equal(legacy.historyFrom, undefined);
  assert.equal((await get("?scope=history&from=2000-01-01&to=2026-01-01")).status, 400);
  sql.prepare("INSERT INTO friend_profiles VALUES (?, 1)").run(buddy);
  assert.deepEqual(identifiers(await (await get(historyQuery)).json()), new Set(["old-log"]));
  worker.owner = null;
  assert.equal((await get("?scope=overview")).status, 401);
});

test("a rest reminder crosses only its active deadline once", () => {
  assert.equal(restReminderMode("sound"), "sound");
  assert.equal(restReminderMode("unknown"), "visual");
  const before = { until: 5000, elapsed: 4900 };
  const after = { until: 5000, elapsed: 5000 };
  assert.equal(crossedRestDeadline(undefined, after), false);
  assert.equal(crossedRestDeadline(before, before), false);
  assert.equal(crossedRestDeadline(before, after), true);
  assert.equal(crossedRestDeadline(after, after), false);
  assert.equal(crossedRestDeadline(before, { until: undefined, elapsed: 5000 }), false);
  assert.equal(crossedRestDeadline(before, { until: 5010, elapsed: 5010 }), false);
});

test("CSV export is account-scoped, date-filtered and safe for spreadsheets", async (t) => {
  const { GET } = await import("../app/api/data/route.ts");
  const sql = database(t);
  sql.exec("CREATE TABLE personal_library (owner TEXT, id TEXT, kind TEXT, day TEXT, payload TEXT)");
  const addTraining = sql.prepare("INSERT INTO entries (owner,id,kind,payload) VALUES (?,?,?,?)");
  const date = "2026-11-24";
  const started = Date.parse("2026-11-24T19:00:00Z");
  const strength = workout();
  strength.date = date;
  strength.started = started;
  strength.ended = started + 1_200_000;
  strength.minutes = 20;
  strength.plan = { ...plan, title: "\u200b ＝SUM(\"1,2\")", exercises: [{ ...plan.exercises[0], sets: 3, block: "A", sourceSlot: "A1" }] };
  strength.rows = [[{ ...strength.rows[0][0], kind: "warmup", seconds: 25, rpe: 7, right: { weight: 21, reps: 9 } },
    { weight: 20, reps: 99, seconds: 0, done: false }, { weight: 10, reps: 5, seconds: 0, kind: "drop", done: true }]];
  addTraining.run(owner, "STRENGTH", "log", JSON.stringify(strength));
  addTraining.run(owner, "DRAFT", "draft", JSON.stringify(strength));
  addTraining.run(another, "OTHER_ACCOUNT", "log", JSON.stringify(strength));
  addTraining.run(owner, "OLDER", "log", JSON.stringify({ ...strength, date: "2026-11-23" }));
  const cardio = { ...startFreeSession(date, "incline"), started: started + 3_600_000, minutes: 4,
    cardio: { activity: "incline-walk", durationSeconds: 245, distanceKm: 0.4, speedKmh: 5.8, incline: { kind: "percent", value: -5 } } };
  addTraining.run(owner, "CARDIO", "log", JSON.stringify(cardio));
  const video = { ...startFreeSession(date), started: started + 7_200_000, finishedVideo: true,
    plan: { ...plan, category: "跟练视频", title: "已完成跟练", video: "https://youtu.be/example", exercises: [] } };
  addTraining.run(owner, "VIDEO", "log", JSON.stringify(video));
  const addBody = sql.prepare("INSERT INTO personal_library VALUES (?,?,'nutrition',?,?)");
  const body = (person, id, day, entry) => addBody.run(person, id, day, JSON.stringify({ kind: "nutrition", id, date: day, entry }));
  body(owner, "WEIGHT", date, { type: "weight", kg: 73.4 });
  body(owner, "WAIST", date, { type: "measurement", metric: "waist", value: 82.5 });
  body(another, "OTHER_BODY", date, { type: "weight", kg: 60 });
  body(owner, "OLDER_BODY", "2026-11-23", { type: "weight", kg: 65 });
  body(owner, "WATER", date, { type: "water", ml: 250 });
  const download = (scope, format = "csv") =>
    GET(new Request("https://spotter.example/api/data?format=" + format + "&scope=" + scope + "&from=" + date + "&to=" + date));
  worker.owner = undefined;
  assert.equal((await download("training")).status, 401);
  worker.owner = owner;
  const response = await download("training");
  assert.equal(response.headers.get("content-type"), "text/csv; charset=utf-8");
  assert.equal(response.headers.get("cache-control"), "private, no-store");
  assert.match(response.headers.get("content-disposition"), /attachment; filename=spotter-training-.+\.csv$/);
  const csv = Buffer.from(await response.arrayBuffer()).toString("utf8");
  assert.ok(csv.startsWith("\uFEFF\"日期\""));
  const [header, warmup, drop, aerobic, followed] = csv.trimEnd().split("\r\n");
  assert.match(header, /"重量单位".*"RPE".*"循环组别"/);
  assert.ok(warmup.includes("\"'\u200b ＝SUM(\"\"1,2\"\")\""));
  assert.match(warmup, /"2026-11-24T19:00:00.000Z".*1,"热身",20,"kg",10,21,9,7,25,"A","A1"/);
  assert.match(drop, /"STRENGTH".*3,"递减",10,"kg",5/);
  assert.match(aerobic, /"CARDIO".*"爬坡走",245,0\.4,5\.8,-5,"%","有氧记录"/);
  assert.match(followed, /"VIDEO".*"是".*"视频跟练"/);
  assert.equal(csv.trimEnd().split("\r\n").length, 5);
  assert.doesNotMatch(csv, /OTHER_ACCOUNT|DRAFT|OLDER|,99,/);

  const measurements = await (await download("body")).text();
  assert.match(measurements, /"WEIGHT","体重",73\.4,"kg"/);
  assert.match(measurements, /"WAIST","腰围",82\.5,"cm"/);
  assert.doesNotMatch(measurements, /OTHER_BODY|OLDER_BODY|WATER|STRENGTH/);
  assert.equal((await download("nutrition")).status, 400);
  const json = await download("body", "json");
  assert.equal(json.headers.get("content-type"), "application/json; charset=utf-8");
  assert.equal((await json.json()).library.length, 2);
});

test("private body profile and precise composition records round-trip in their own scope", async (t) => {
  const { GET, POST } = await import("../app/api/library/route.ts");
  const { backupSchema, emptyBackup, scopeBackup } = await import("../features/data/model.ts");
  const { readBodyInputs } = await import("../features/body/profile.ts");
  const sql = database(t);
  sql.exec("CREATE TABLE personal_library (owner TEXT, id TEXT, kind TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, kind, id))");
  const root = "https://spotter.example/api/library";
  const save = (data, revision) => POST(new Request(root, { method: "POST", headers: { "Content-Type": "application/json", Origin: new URL(root).origin },
    body: JSON.stringify({ action: "save", data, revision }) }));
  const rows = (query) => GET(new Request(root + query)).then((response) => response.json()).then((result) => result.rows);
  const date = "2025-06-12";
  const profile = { kind: "body-profile", values: { heightCm: 167.5, age: 40, sex: "female", ageAsOf: date } };
  const weight = { kind: "nutrition", id: logId, date, entry: { type: "weight", kg: 71.82 } };
  const composition = { kind: "nutrition", id: secondId, date, entry: { type: "measurement", metric: "skeletalMuscle", value: 24.73 } };
  const targets = { kind: "targets", values: { calories: 2400, protein: 129, carbs: 321, fat: 67, water: 2000 },
    preference: { goal: "recompose", activity: "moderate", weightRange: { minKg: 69, maxKg: 74 } } };
  worker.owner = owner;
  assert.equal((await save({ ...profile, values: { ...profile.values, heightCm: 0 } }, null)).status, 400);
  assert.equal((await save({ ...composition, entry: { ...composition.entry, value: 300 } })).status, 400);
  const initial = await save(profile, null);
  assert.equal(initial.status, 200);
  const { updated } = await initial.json();
  assert.equal((await save({ ...profile, values: { ...profile.values, age: 41 } }, null)).status, 409);
  assert.equal((await save({ ...profile, values: { ...profile.values, age: 41 } }, updated)).status, 200);
  assert.equal((await save(weight)).status, 200);
  assert.equal((await save(composition)).status, 200);
  const body = await rows("?section=body");
  assert.deepEqual(readBodyInputs(body, date), { profile: { ...profile.values, age: 41 }, weightKg: 71.82, weightDate: date });
  assert.equal(readBodyInputs(body, "2025-06-11").weightKg, undefined);
  assert.equal(body.find((row) => row.id === secondId)?.entry.value, 24.73);
  assert.equal((await save(targets)).status, 200);
  const nutrition = await rows("?date=" + date);
  assert.equal(nutrition.some((row) => row.kind === "body-profile"), false);
  assert.deepEqual(nutrition.find((row) => row.kind === "targets")?.preference, targets.preference);
  worker.owner = another;
  assert.deepEqual(await rows("?section=body"), []);
  assert.deepEqual(await rows("?date=" + date), []);
  worker.owner = owner;
  const file = backupSchema.parse({ ...emptyBackup(), library: [profile, weight, composition, targets] });
  assert.deepEqual(scopeBackup(file, "body").library, [profile, weight, composition]);
  assert.deepEqual(scopeBackup(file, "nutrition").library, [targets]);
});

test("body readings can start at a date and still include the newest earlier weigh-in day", async (t) => {
  const { GET } = await import("../app/api/library/route.ts");
  const { readBodyInputs } = await import("../features/body/profile.ts");
  const sql = database(t);
  sql.exec("CREATE TABLE personal_library (owner TEXT, kind TEXT, id TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, kind, id))");
  sql.exec("CREATE INDEX personal_library_day ON personal_library (owner, kind, day)");
  const add = sql.prepare("INSERT INTO personal_library VALUES (?, ?, ?, ?, ?, ?)");
  const reading = (id, date, entry, updated = date + "T08:00:00.000Z", account = owner) =>
    add.run(account, "nutrition", id, date, JSON.stringify({ kind: "nutrition", id, date, entry }), updated);
  add.run(owner, "body-profile", "body-profile", null,
    JSON.stringify({ kind: "body-profile", values: { heightCm: 170, age: 30, sex: "male", ageAsOf: "2026-01-01" } }), "2026-01-01T00:00:00.000Z");
  reading("old-weight", "2026-08-01", { type: "weight", kg: 70 });
  reading("morning", "2026-09-10", { type: "weight", kg: 71 }, "2026-09-10T07:00:00.000Z");
  reading("evening", "2026-09-10", { type: "weight", kg: 71.4 }, "2026-09-10T21:00:00.000Z");
  reading("old-fat", "2026-09-10", { type: "measurement", metric: "fat", value: 19 });
  reading("meal", "2026-11-20", { type: "meal", meal: "午餐", name: "米饭", calories: 200, protein: 4, carbs: 44, fat: 1 });
  reading("water", "2026-11-20", { type: "water", ml: 300 });
  reading("weight", "2026-11-20", { type: "weight", kg: 72 });
  reading("fat", "2026-11-21", { type: "measurement", metric: "fat", value: 18 });
  reading("other-account", "2026-11-25", { type: "weight", kg: 90 }, undefined, another);
  worker.owner = owner;
  t.after(() => { worker.owner = owner; });
  const read = (query) => GET(new Request("https://spotter.example/api/library" + query));
  const ids = async (query) => (await (await read(query)).json()).rows.map((row) => row.id ?? row.kind);
  const everything = ["body-profile", "old-weight", "evening", "old-fat", "morning", "weight", "fat"];

  assert.deepEqual(await ids("?section=body"), everything);
  assert.deepEqual(await ids("?section=body&since=2026-07-01"), everything);
  assert.deepEqual(await ids("?section=body&since=2026-11-01"), ["body-profile", "evening", "morning", "weight", "fat"]);
  assert.deepEqual(await ids("?section=body&since=2026-11-20"), ["body-profile", "evening", "morning", "weight", "fat"]);
  assert.deepEqual(await ids("?section=body&since=2026-11-21"), ["body-profile", "weight", "fat"]);
  const recent = (await (await read("?section=body&since=2026-12-01")).json()).rows;
  assert.deepEqual(recent.map((row) => row.id ?? row.kind), ["body-profile", "weight"]);
  assert.deepEqual(readBodyInputs(recent, "2026-12-12"), { profile: recent[0].values, weightKg: 72, weightDate: "2026-11-20" });

  assert.equal((await read("?section=body&since=2026-13-01")).status, 400);
  assert.equal((await read("?section=body&since=")).status, 400);
  assert.equal((await read("?date=2026-11-20&since=ignored-outside-body")).status, 200);
  worker.owner = another;
  assert.deepEqual(await ids("?section=body&since=2026-11-01"), ["other-account"]);
  assert.deepEqual(await ids("?section=body&since=2026-12-01"), ["other-account"]);
});

test("nutrition week context uses owned planned and checked-in minutes and only travels through dated nutrition reads", async (t) => {
  const { GET: getLibrary, POST: saveLibrary } = await import("../app/api/library/route.ts");
  const { GET: exportData } = await import("../app/api/data/route.ts");
  // The week has not started, so no day is settled here.
  t.mock.timers.enable({ apis: ["Date"], now: new Date("2026-11-22T12:00:00Z") });
  const sql = database(t);
  sql.exec("CREATE TABLE personal_library (owner TEXT, kind TEXT, id TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, kind, id))");
  worker.owner = owner;
  t.after(() => { worker.owner = owner; });

  const monday = "2026-11-23";
  const sunday = "2026-11-29";
  const otherPlan = "next-week";
  const addEntry = sql.prepare("INSERT INTO entries VALUES (?, ?, ?, ?, ?)");
  const addPlan = (id, date, minutes, planOwner = owner, kind = "plan", templateId) =>
    addEntry.run(planOwner, id, kind, JSON.stringify({ ...plan, date, minutes, templateId, shared: planOwner === another }), monday);
  const templateId = "template-matches-only-the-same-owner";
  const addTemplate = sql.prepare("INSERT INTO personal_library VALUES (?, 'template', ?, NULL, ?, ?)");
  const template = (minutes) => JSON.stringify({ kind: "template", id: templateId, plan: { ...plan, minutes } });
  addTemplate.run(owner, templateId, template(72), monday);
  addTemplate.run(another, templateId, template(210), monday);
  addPlan("training", monday, 52.5);
  addPlan("no-duration", monday, 0);
  addPlan("earliest-next-day", "2026-11-24", 340);
  addPlan("independent-next-day", "2026-11-24", 45);
  addPlan("linked", "2026-11-25", 20, owner, "plan", templateId);
  addPlan("draft", "2026-11-26", 80, owner, "draft");
  addPlan("log", "2026-11-27", 90, owner, "log");
  addPlan("shared-buddy", "2026-11-28", 120, another);
  addPlan(otherPlan, "2026-11-30", 60);
  const libraryURL = "https://spotter.example/api/library";
  const read = (query) => getLibrary(new Request(libraryURL + query)).then((response) => response.json());
  const backup = (query) => exportData(new Request("https://spotter.example/api/data?" + query)).then((response) => response.json());
  const weekScope = `scope=nutrition&from=${monday}&to=${sunday}`;
  const preview = "?date=2026-11-24&carbWeek=1";

  assert.equal((await read("?date=" + monday)).carbTraining, undefined);
  assert.equal((await backup(weekScope)).carbTraining, undefined);
  const first = { start: monday, minutes: [98, 360, 72, 0, 90, 0, 0] };
  assert.deepEqual((await read(preview)).carbTraining, first);
  assert.equal((await read(preview + "&section=body")).carbTraining, undefined);

  const carbCycle = { days: Array(7).fill("中碳"), grams: { 低碳: 180, 中碳: 200, 高碳: 220 }, basis: "target",
    auto: { overrides: { [monday]: "低碳" } } };
  const saved = await saveLibrary(new Request(libraryURL, { method: "POST",
    headers: { "Content-Type": "application/json", Origin: new URL(libraryURL).origin },
    body: JSON.stringify({ action: "save", data: { kind: "nutrition-plan", carbCycle } }) }));
  assert.equal(saved.status, 200);
  const savedDay = await read("?date=" + monday);
  assert.deepEqual(savedDay.rows.find(({ kind }) => kind === "nutrition-plan").carbCycle, carbCycle);
  assert.deepEqual(savedDay.carbTraining, first);
  assert.deepEqual((await backup(weekScope)).carbTraining, first);
  assert.equal((await backup("scope=nutrition&from=2026-11-23&to=2026-11-27")).carbTraining, undefined);
  assert.equal((await backup("scope=body&from=2026-11-23&to=2026-11-29")).carbTraining, undefined);

  sql.prepare("UPDATE entries SET payload = json_set(payload, '$.date', '2026-11-26') WHERE owner = ? AND id = 'training'").run(owner);
  sql.prepare("UPDATE personal_library SET payload = ? WHERE owner = ? AND kind = 'template' AND id = ?").run(template(86), owner, templateId);
  const minutes = async () => (await read("?date=" + monday)).carbTraining.minutes;
  assert.deepEqual(await minutes(), [45, 360, 86, 53, 90, 0, 0]);

  // Check-ins count whether they came from a plan, a template or a free workout. Each day takes the larger total.
  const addLog = (id, date, logged, planId = "", planned = 0) => addEntry.run(owner, id, "log",
    JSON.stringify({ plan: { ...plan, date, minutes: planned }, planId, date, minutes: logged }), monday);
  addLog("free-cardio", "2026-11-28", 35);
  addLog("free-lift", "2026-11-28", 30);
  assert.deepEqual(await minutes(), [45, 360, 86, 53, 90, 65, 0]);
  addLog("shorter-than-planned", "2026-11-25", 40, "linked");
  addLog("longer-than-planned", "2026-11-26", 75, "training");
  assert.deepEqual(await minutes(), [45, 360, 86, 75, 90, 65, 0]);
  addLog("untimed-uses-plan", "2026-11-29", 0, "", 50);
  addLog("untimed-unknown", "2026-11-29", 0);
  assert.deepEqual(await minutes(), [45, 360, 86, 75, 90, 65, 95]);
  // A plan finished on another day counts where it was done, not where it was scheduled.
  addPlan("done-early", "2026-11-29", 200);
  assert.deepEqual(await minutes(), [45, 360, 86, 75, 90, 65, 200]);
  addLog("early", "2026-11-23", 60, "done-early");
  assert.deepEqual(await minutes(), [60, 360, 86, 75, 90, 65, 95]);
  addEntry.run(another, "others-log", "log", JSON.stringify({ plan, planId: "no-duration", date: "2026-11-24", minutes: 300 }), monday);
  assert.deepEqual(await minutes(), [60, 360, 86, 75, 90, 65, 95]);
  assert.equal((await read("?date=" + monday)).carbTraining.fixed, undefined);

  worker.owner = another;
  assert.equal((await read("?date=" + monday)).carbTraining, undefined);
  assert.deepEqual((await read(preview)).carbTraining.minutes, [0, 300, 0, 0, 0, 120, 0]);
});

test("an automatic carb week settles each day once it has ended", async (t) => {
  const { GET: getLibrary, POST: saveLibrary } = await import("../app/api/library/route.ts");
  const { GET: exportData } = await import("../app/api/data/route.ts");
  const { firstOpenDay } = await import("../features/library/server.ts");
  const { carbScheduleForWeek, plannedTargetForDate } = await import("../features/nutrition/nutrition-planning.ts");
  const { backupSchema } = await import("../features/data/model.ts");
  t.mock.timers.enable({ apis: ["Date"], now: new Date("2026-11-23T18:00:00Z") });
  const sql = database(t);
  sql.exec("CREATE TABLE personal_library (owner TEXT, kind TEXT, id TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, kind, id))");
  worker.owner = owner;
  t.after(() => { worker.owner = owner; });
  const monday = "2026-11-23";
  const url = "https://spotter.example/api/library";
  const save = (data) => saveLibrary(new Request(url, { method: "POST",
    headers: { "Content-Type": "application/json", Origin: new URL(url).origin }, body: JSON.stringify({ action: "save", data }) }));
  const read = (query = "?date=" + monday) => getLibrary(new Request(url + query)).then((response) => response.json());
  const settled = () => sql.prepare("SELECT owner, id, day, payload FROM personal_library WHERE kind = 'carb-day' ORDER BY owner, id").all()
    .map(({ owner: account, id, day, payload }) => [account, id, day, JSON.parse(payload).tier]);
  const addPlan = (id, date, minutes) => sql.prepare("INSERT INTO entries VALUES (?, ?, 'plan', ?, ?)")
    .run(owner, id, JSON.stringify({ ...plan, date, minutes }), monday);
  const cycle = { days: Array(7).fill("中碳"), grams: { 低碳: 180, 中碳: 200, 高碳: 220 }, basis: "target", auto: { overrides: {} } };
  const week = async (query) => {
    const { rows, carbTraining } = await read(query);
    return carbScheduleForWeek(rows, rows.find(({ kind }) => kind === "nutrition-plan").carbCycle, monday, carbTraining).join("");
  };
  assert.equal((await save({ kind: "targets", values: { calories: 2400, protein: 150, carbs: 300, fat: 67, water: 2000 } })).status, 200);
  addPlan("monday", monday, 60);
  addPlan("wednesday", "2026-11-25", 60);
  addPlan("friday", "2026-11-27", 60);

  // A preview from a manual schedule reads the week and settles nothing.
  assert.deepEqual((await read("?date=" + monday + "&carbWeek=1")).carbTraining, { start: monday, minutes: [60, 0, 60, 0, 60, 0, 0] });
  assert.equal((await save({ kind: "nutrition-plan", carbCycle: cycle })).status, 200);
  // Monday evening: Monday can still change, so nothing is settled yet.
  assert.deepEqual((await read()).carbTraining, { start: monday, minutes: [60, 0, 60, 0, 60, 0, 0] });
  assert.equal(await week(), "高碳低碳高碳低碳高碳低碳中碳");
  assert.deepEqual(settled(), []);

  // Tuesday evening: Monday has ended and keeps the tier it had.
  t.mock.timers.setTime(Date.parse("2026-11-24T18:00:00Z"));
  const afterMonday = [ "高碳", null, null, null, null, null, null ];
  assert.deepEqual((await read()).carbTraining, { start: monday, minutes: [60, 0, 60, 0, 60, 0, 0], fixed: afterMonday });
  assert.deepEqual(settled(), [[owner, monday, monday, "高碳"]]);

  // The missed Monday session moves to Sunday and a long Saturday session is added. Monday stays high-carb.
  sql.prepare("UPDATE entries SET payload = json_set(payload, '$.date', '2026-11-29') WHERE owner = ? AND id = 'monday'").run(owner);
  addPlan("saturday", "2026-11-28", 120);
  assert.deepEqual((await read()).carbTraining, { start: monday, minutes: [0, 0, 60, 0, 60, 120, 60], fixed: afterMonday });
  assert.equal(await week(), "高碳低碳高碳低碳高碳高碳中碳");
  assert.equal(await week("?date=2026-11-27"), "高碳低碳高碳低碳高碳高碳中碳");
  const { rows } = await read();
  assert.equal(carbScheduleForWeek(rows, cycle, monday, { start: monday, minutes: [0, 0, 60, 0, 60, 120, 60] }).join(""),
    "低碳低碳高碳低碳高碳高碳中碳");
  assert.equal(plannedTargetForDate(rows, monday, undefined, (await read()).carbTraining).carbs, 330);

  // An unplanned Tuesday workout raises Tuesday while it is still open, then Tuesday and Wednesday settle on Thursday.
  sql.prepare("INSERT INTO entries VALUES (?, 'free', 'log', ?, ?)")
    .run(owner, JSON.stringify({ plan: { ...plan, date: "2026-11-24" }, planId: "", date: "2026-11-24", minutes: 130 }), monday);
  assert.equal(await week(), "高碳高碳中碳低碳中碳高碳中碳");
  t.mock.timers.setTime(Date.parse("2026-11-26T18:00:00Z"));
  const afterWednesday = ["高碳", "高碳", "中碳", null, null, null, null];
  assert.deepEqual((await read()).carbTraining.fixed, afterWednesday);
  sql.prepare("DELETE FROM entries WHERE owner = ? AND id IN ('free', 'wednesday')").run(owner);
  assert.deepEqual((await read()).carbTraining, { start: monday, minutes: [0, 0, 0, 0, 60, 120, 60], fixed: afterWednesday });
  assert.equal(await week(), "高碳高碳中碳中碳高碳高碳高碳");

  // A manual change for a settled date still wins, and the stored tier is unchanged.
  assert.equal((await save({ kind: "nutrition-plan", carbCycle: { ...cycle, auto: { overrides: { [monday]: "低碳" } } } })).status, 200);
  assert.equal(await week(), "低碳高碳中碳中碳高碳高碳高碳");
  assert.equal((await save({ kind: "carb-day", id: monday, tier: "低碳" })).status, 400);
  // Switching to a manual schedule stops settling. The stored days remain for a preview of the automatic mode.
  assert.equal((await save({ kind: "nutrition-plan", carbCycle: { ...cycle, auto: undefined } })).status, 200);
  t.mock.timers.setTime(Date.parse("2026-11-30T18:00:00Z"));
  assert.equal((await read()).carbTraining, undefined);
  assert.deepEqual((await read("?date=" + monday + "&carbWeek=1")).carbTraining.fixed, afterWednesday);
  assert.deepEqual(settled().map(([, id]) => id), [monday, "2026-11-24", "2026-11-25"]);

  // The settled days are part of the member's nutrition backup, and no other account sees them.
  const backup = await (await exportData(new Request("https://spotter.example/api/data?scope=nutrition&from=" + monday + "&to=2026-11-29"))).json();
  assert.deepEqual(backupSchema.parse(backup).library.filter(({ kind }) => kind === "carb-day"), [
    { kind: "carb-day", id: monday, tier: "高碳" }, { kind: "carb-day", id: "2026-11-24", tier: "高碳" },
    { kind: "carb-day", id: "2026-11-25", tier: "中碳" },
  ]);
  worker.owner = another;
  assert.deepEqual((await read("?date=" + monday + "&carbWeek=1")).carbTraining, { start: monday, minutes: Array(7).fill(0) });

  // Cloudflare's time zone decides when a day has ended. Without one, it must be over everywhere.
  const at = Date.parse("2026-11-24T17:00:00Z");
  const from = (timezone) => Object.assign(new Request(url), { cf: { timezone } });
  assert.equal(firstOpenDay(from("Asia/Shanghai"), at), "2026-11-25");
  assert.equal(firstOpenDay(from("America/Toronto"), at), "2026-11-24");
  assert.equal(firstOpenDay(from("Not/AZone"), at), "2026-11-24");
  assert.equal(firstOpenDay(new Request(url), at), "2026-11-24");
  assert.equal(firstOpenDay(new Request(url), Date.parse("2026-11-24T11:59:00Z")), "2026-11-23");
});

test("a finished workout is saved even after its draft was deleted on another device", async (t) => {
  const sql = database(t);
  worker.owner = owner;
  const storage = memoryStorage();
  assert.equal((await POST(request({ action: "draft", id: logId, data: workout() }))).status, 200);
  assert.equal((await POST(request({ action: "delete", id: logId, kind: "draft" }))).status, 200);
  const deleted = await POST(request({ action: "draft", id: logId, data: workout() }));
  assert.equal(deleted.status, 409);
  assert.equal((await deleted.json()).code, "draft_deleted");

  queueCheckin(storage, owner, logId, finalizeCheckin(workout(), end));
  const post = async (body) => {
    const response = await POST(request({ action: "log", ...body }));
    if (!response.ok) throw Object.assign(new Error((await response.json()).error), { status: response.status });
    return response.json();
  };
  const [first, second] = await Promise.all([replayCheckin(storage, owner, logId, post), replayCheckin(storage, owner, logId, post)]);
  assert.equal(first.id, logId);
  assert.equal(second.id, logId);
  assert.deepEqual(readCheckins(storage, owner), []);
  assert.deepEqual(sql.prepare("SELECT id, kind FROM entries").all().map((row) => ({ ...row })), [{ id: logId, kind: "log" }]);
  assert.equal((await POST(request({ action: "draft", id: logId, data: workout() }))).status, 409);
});

test("a refused check-in keeps its reason on the device until it is retried or deleted", () => {
  const storage = memoryStorage();
  queueCheckin(storage, owner, logId, finalizeCheckin(workout(), end));
  for (const status of [400, 409, 413, 422]) assert.equal(checkinRejected(Object.assign(new Error(), { status })), true);
  for (const status of [401, 403, 429, 500, undefined]) assert.equal(checkinRejected(Object.assign(new Error(), { status })), false);
  setCheckinRejected(storage, owner, logId, "有字段超出允许范围，请检查后重试。");
  assert.equal(readCheckins(storage, owner)[0].rejected, "有字段超出允许范围，请检查后重试。");
  setCheckinRejected(storage, owner, logId, undefined);
  assert.equal(readCheckins(storage, owner)[0].rejected, undefined);
  discardCheckin(storage, owner, logId);
  assert.deepEqual(readCheckins(storage, owner), []);
});

test("a draft edited from an outdated copy is refused with the stored one, and older clients keep replacing it", async (t) => {
  database(t);
  worker.owner = owner;
  const save = async (data, base) => {
    const response = await POST(request({ action: "draft", id: logId, data, ...(base === undefined ? {} : { base }) }));
    return { status: response.status, body: await response.json() };
  };
  const first = await save(workout(false), "");
  assert.equal(first.status, 200);
  await new Promise((resolve) => setTimeout(resolve, 3));
  const phone = await save(workout(true));
  assert.equal(phone.status, 200);
  const stale = await save(workout(false), first.body.updated);
  assert.equal(stale.status, 409);
  assert.equal(stale.body.code, "draft_conflict");
  assert.equal(stale.body.current.updated, phone.body.updated);
  assert.equal(stale.body.current.data.rows[0][0].done, true);
  assert.equal((await save(workout(true), phone.body.updated)).status, 200);
  assert.equal((await POST(request({ action: "log", id: logId, data: finalizeCheckin(workout(), end).data }))).status, 200);
  const finished = await save(workout(), phone.body.updated);
  assert.equal(finished.status, 409);
  assert.equal(finished.body.code, undefined);
});

test("merging two copies of a draft keeps the sets done on either device", () => {
  const session = (rows, extra = {}) => ({
    plan: { ...plan, exercises: rows.map((row, i) => ({ name: "动作 " + i, sets: row.length, reps: 8, weight: 20, unit: "kg", seconds: 0 })) },
    planId: "", date: plan.date, started: start, clock: { elapsed: 60_000, runningSince: null }, minutes: 0, note: "", finishedVideo: false,
    rows: rows.map((row) => row.map((weight) => ({ weight: weight || 20, reps: 8, seconds: 0, done: weight > 0 }))), ...extra,
  });
  const local = session([[30, 0], [0, 0]], { clock: { elapsed: 10_000, runningSince: start } });
  const cloud = session([[25, 25, 0], [40, 0]], { note: "手机上写的" });
  const merged = mergeDrafts(local, cloud, start + 5_000);
  assert.deepEqual(merged.rows.map((row) => row.map(({ weight, done }) => done ? weight : 0)), [[30, 25, 0], [40, 0]]);
  assert.deepEqual(merged.plan.exercises.map(({ sets }) => sets), [3, 2]);
  assert.equal(merged.note, "手机上写的");
  assert.deepEqual(merged.clock, { elapsed: 60_000, runningSince: start + 5_000 });
  assert.equal(draftSessionSchema.safeParse(merged).success, true);

  const { clock, ...rest } = structuredClone(cloud);
  assert.equal(sameDraft(cloud, { clock, ...rest }), true, "field order does not matter");
  assert.equal(sameDraft(cloud, local), false);

  const longer = session([[25], [40], [10]]);
  assert.equal(mergeDrafts(local, longer, start).rows.length, 3, "the copy with more done sets wins when exercises differ");
  assert.equal(mergeDrafts(longer, local, start).rows.length, 3);

  assert.equal(sameProgress(local, merged), false);
  assert.equal(sameProgress(merged, mergeDrafts(merged, session([[25, 0, 0], [0, 0]]), start)), true, "nothing new came from the older copy");
});

test("a reload keeps the stamp of the stored copy and the save that was still on its way", (t) => {
  const previous = Object.getOwnPropertyDescriptor(globalThis, "window");
  const localStorage = memoryStorage();
  Object.defineProperty(globalThis, "window", { configurable: true, value: { localStorage } });
  t.after(() => { if (previous) Object.defineProperty(globalThis, "window", previous); else delete globalThis.window; });
  const data = workout(true);
  const tab = makeDraftSync("synthetic");
  tab.stored("one", "2026-01-01T00:00:00.000Z");
  tab.stored("two", "2026-01-01T00:00:00.000Z");
  tab.keep(["one"]);
  assert.equal(tab.sending("one", data), undefined);
  const reloaded = makeDraftSync("synthetic");
  assert.equal(reloaded.base("one"), "2026-01-01T00:00:00.000Z");
  assert.equal(reloaded.base("two"), undefined, "only unsaved workouts are kept");
  assert.equal(sameDraft(reloaded.sending("one", workout(false)), data), true);
  reloaded.stored("one", "2026-01-01T00:00:01.000Z");
  assert.equal(reloaded.sending("one", data), undefined, "that save was answered");
  reloaded.keep([]);
  assert.equal(localStorage.getItem("synthetic"), null);
  localStorage.setItem("broken", "{\"one\":3,\"two\":null}");
  assert.equal(makeDraftSync("broken").base("one"), undefined);
});
