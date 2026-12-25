import assert from "node:assert/strict";
import { test } from "node:test";
import { database, request, signIn } from "./support/app.mjs";

const { GET, POST } = await import("../app/api/library/route.ts");
const { exportBackup } = await import("../features/data/server.ts");
const { matchesFood } = await import("../features/nutrition/foods.ts");
const { cutStageForDate } = await import("../features/nutrition/nutrition-planning.ts");

const day = "2026-12-24";
const values = { calories: 2000, protein: 150, carbs: 200, fat: 60, water: 2000 };
const targets = (calories) => ({ kind: "targets", values: { ...values, calories } });
const meal = (id, calories = 300, date = day) => ({ kind: "nutrition", id, date,
  entry: { type: "meal", meal: "午餐", name: "米饭", calories, protein: 6, carbs: 60, fat: 1, grams: 200 } });

function setup(t) {
  const db = database(t);
  db.account("owner");
  signIn("owner");
  const post = async (body) => {
    const response = await POST(request("/api/library", body));
    return { status: response.status, ...await response.json() };
  };
  return { db, post, save: (data, revision) => post({ action: "save", data, ...(revision === undefined ? {} : { revision }) }),
    rows: async (date = day) => (await (await GET(request("/api/library?date=" + date))).json()).rows };
}

test("an open goals form cannot replace goals saved elsewhere", async (t) => {
  const { save, rows } = setup(t);
  const first = await save(targets(2000), null);
  assert.equal(first.status, 200);
  assert.equal((await save(targets(2100), null)).status, 409, "a form opened before any goals were saved");
  const second = await save(targets(2200), first.updated);
  assert.equal(second.status, 200);
  const stale = await save(targets(2300), first.updated);
  assert.equal(stale.status, 409);
  assert.match(stale.error, /另一处变更/);
  assert.equal((await rows()).find(({ kind }) => kind === "targets").values.calories, 2200);
});

test("a lost reply to saving goals or a meal can be retried", async (t) => {
  const { save, rows } = setup(t);
  const first = await save(targets(2000), null);
  assert.equal((await save(targets(2000), null)).updated, first.updated);
  const second = await save(targets(2200), first.updated);
  assert.equal((await save(targets(2200), first.updated)).updated, second.updated);
  const id = crypto.randomUUID();
  const created = await save(meal(id), null);
  const edited = await save(meal(id, 350), created.updated);
  assert.equal((await save(meal(id, 350), created.updated)).updated, edited.updated);
  assert.equal((await save(meal(id, 400), created.updated)).status, 409);
  assert.equal((await rows()).find((row) => row.id === id).entry.calories, 350);
});

test("deleting a template again after a lost reply succeeds, and a changed one is kept", async (t) => {
  const { save, post } = setup(t);
  const templates = async () => (await (await GET(request("/api/library"))).json()).rows.filter((row) => row.kind === "template");
  const plan = { title: "推", date: day, category: "力量训练", minutes: 40, video: "", shared: false,
    exercises: [{ name: "哑铃卧推", sets: 3, reps: 8, weight: 20, unit: "kg", seconds: 0 }] };
  const id = crypto.randomUUID();
  const first = await save({ kind: "template", id, plan });
  assert.equal(first.status, 200);
  const edited = await save({ kind: "template", id, plan: { ...plan, minutes: 50 } }, first.updated);
  const remove = (revision) => post({ action: "remove", kind: "template", id, revision });
  assert.equal((await remove(first.updated)).status, 409);
  assert.equal((await templates())[0].plan.minutes, 50);
  assert.equal((await remove(edited.updated)).status, 200);
  assert.equal((await remove(edited.updated)).status, 200);
  assert.deepEqual(await templates(), []);
});

test("deleting a meal that was corrected elsewhere is refused", async (t) => {
  const { save, post, rows } = setup(t);
  const id = crypto.randomUUID();
  const created = await save(meal(id), null);
  const edited = await save(meal(id, 350), created.updated);
  const remove = (revision) => post({ action: "remove", kind: "nutrition", id, revision });
  assert.equal((await remove(created.updated)).status, 409);
  assert.equal((await rows()).find((row) => row.id === id).entry.calories, 350);
  assert.equal((await remove(edited.updated)).status, 200);
  assert.equal((await remove(edited.updated)).status, 200, "the same delete again after a lost reply");
});

test("clients that send no revision still replace the goals", async (t) => {
  const { save, rows } = setup(t);
  await save(targets(2000), null);
  assert.equal((await save(targets(1800))).status, 200);
  assert.equal((await rows()).find(({ kind }) => kind === "targets").values.calories, 1800);
});

test("removing a food takes its portions and leaves the diary", async (t) => {
  const { post, save, rows } = setup(t);
  const id = crypto.randomUUID();
  await save({ kind: "food", id, name: "自制酸奶", per100g: { calories: 70, protein: 4, carbs: 6, fat: 3 } });
  await save({ kind: "food-portions", id, portions: [{ name: "碗", grams: 200 }] });
  const logged = meal(crypto.randomUUID());
  await save({ ...logged, entry: { ...logged.entry, foodId: id } }, null);
  assert.equal((await post({ action: "remove", kind: "food", id })).status, 200);
  assert.deepEqual((await rows()).map(({ kind }) => kind), ["nutrition"]);
  assert.equal((await post({ action: "remove", kind: "food", id })).status, 200, "a retry succeeds");
});

test("a day reads only its own diary rows", async (t) => {
  const { db, save, rows } = setup(t);
  await save(targets(2000), null);
  for (const date of ["2026-12-22", "2026-12-23", day]) await save(meal(crypto.randomUUID(), 300, date), null);
  assert.deepEqual((await rows()).map(({ kind }) => kind).sort(), ["nutrition", "targets"]);
  const sql = db.queries.find((query) => query.includes("UNION ALL") && query.includes("nutrition-energy"));
  const plan = db.sqlite.prepare("EXPLAIN QUERY PLAN " + sql).all("owner", "owner", day).map(({ detail }) => detail).join("\n");
  assert.match(plan, /owner=\? AND kind=\? AND day=\?/);
});

test("nutrition and body backups keep the same items as a full backup", async (t) => {
  const { save } = setup(t);
  await save(targets(2000), null);
  await save({ kind: "food", id: crypto.randomUUID(), name: "自制酸奶", per100g: { calories: 70, protein: 4, carbs: 6, fat: 3 } });
  await save(meal(crypto.randomUUID()), null);
  await save({ kind: "nutrition", id: crypto.randomUUID(), date: day, entry: { type: "weight", kg: 80 } }, null);
  await save({ kind: "schedule", values: { weekly: [], cycle: null } });
  const { scopeBackup } = await import("../features/data/model.ts");
  const all = await exportBackup("owner", "all");
  for (const scope of ["nutrition", "body"]) {
    const part = await exportBackup("owner", scope);
    assert.deepEqual(part.library, scopeBackup(all, scope).library, scope);
    assert.ok(part.library.length > 0, scope);
  }
});

test("corrected meal numbers are recognised", () => {
  const rice = { id: "rice", name: "米饭", aliases: [], per100g: { calories: 130, protein: 2.7, carbs: 28, fat: 0.3 } };
  assert.equal(matchesFood({ grams: 200, calories: 260, protein: 5.4, carbs: 56, fat: 0.6 }, rice), true);
  assert.equal(matchesFood({ grams: 200, calories: 300, protein: 5.4, carbs: 56, fat: 0.6 }, rice), false);
  assert.equal(matchesFood({ calories: 260, protein: 5.4, carbs: 56, fat: 0.6 }, rice), false);
});

test("the cut stage in effect is the latest one that has started", () => {
  const rows = [{ kind: "nutrition-plan", updated: "", cut: [{ date: "2026-12-01", calories: 1900 }, { date: "2026-12-20", calories: 1700 }, { date: "2027-01-05", calories: 1600 }] }];
  assert.equal(cutStageForDate(rows, day).calories, 1700);
  assert.equal(cutStageForDate(rows, "2026-11-30"), undefined);
});

test("an open exercise page does not write over a note that was saved on another device", async (t) => {
  const { save, rows } = setup(t);
  const profile = (values) => ({ kind: "exercise", item: { name: "杠杆推胸", pinned: false, note: "", videos: [], ...values } });
  const first = await save(profile({ pinned: true }), null);
  assert.equal(first.status, 200);
  // The iPhone app sends no revision. A save in the same millisecond would get the same stamp.
  await new Promise((resolve) => setTimeout(resolve, 2));
  const phone = await save(profile({ pinned: true, note: "座椅第 4 档" }));
  assert.equal(phone.status, 200);
  const stale = await save(profile({ pinned: false }), first.updated);
  assert.equal(stale.status, 409);
  assert.match(stale.error, /已在另一处变更/);
  assert.equal((await save(profile({ pinned: true }), null)).status, 409, "a page that knew of no saved profile");
  const saved = async () => (await rows()).find(({ kind }) => kind === "exercise")?.item
    ?? (await (await GET(request("/api/library"))).json()).rows.find(({ kind }) => kind === "exercise").item;
  assert.equal((await saved()).note, "座椅第 4 档");
  assert.equal((await save(profile({ pinned: false, note: "座椅第 4 档" }), phone.updated)).status, 200);
  assert.equal((await saved()).pinned, false);
});

test("correcting a weight from an old page neither brings back a deleted reading nor replaces a newer one", async (t) => {
  const { save, post } = setup(t);
  const reading = (id, kg) => ({ kind: "nutrition", id, date: day, entry: { type: "weight", kg } });
  const readings = async () => (await (await GET(request("/api/library?section=body"))).json()).rows
    .flatMap((row) => row.kind === "nutrition" ? [row.entry.kg] : []);
  const [mistyped, other] = [crypto.randomUUID(), crypto.randomUUID()];
  const first = await save(reading(mistyped, 171));
  const second = await save(reading(other, 70));
  assert.equal((await post({ action: "remove", kind: "nutrition", id: mistyped, revision: first.updated })).status, 200);
  assert.equal((await save(reading(other, 72.5), second.updated)).status, 200);
  assert.equal((await save(reading(mistyped, 71), first.updated)).status, 409);
  assert.equal((await save(reading(other, 71), second.updated)).status, 409);
  assert.deepEqual(await readings(), [72.5]);
});
