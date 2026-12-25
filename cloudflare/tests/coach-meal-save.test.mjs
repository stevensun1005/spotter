import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { registerHooks, stripTypeScriptTypes } from "node:module";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const sharedClient = new URL("shared/client.ts", root);
const runtime = globalThis.__spotterCoachMealTest = { env: {}, owner: "coach-meal-owner" };
registerHooks({ resolve(specifier, context, next) {
  if (specifier === "cloudflare:workers") {
    return { url: "data:text/javascript,export const env=globalThis.__spotterCoachMealTest.env", shortCircuit: true };
  }
  if (specifier === "@/server/account") {
    return { url: "data:text/javascript,export async function requireAccount(){return {id:globalThis.__spotterCoachMealTest.owner}}", shortCircuit: true };
  }
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
}, load(url, context, next) {
  if (url === sharedClient.href) {
    const source = stripTypeScriptTypes(readFileSync(sharedClient, "utf8"), { mode: "transform" });
    return { format: "module", source, shortCircuit: true };
  }
  return next(url, context);
} });
const { POST } = await import("../app/api/library/route.ts");
const { estimateCoachMeal } = await import("../features/nutrition/coach-meal-inference.ts");
const { saveCoachMeal } = await import("../features/nutrition/coach-meal-save.ts");

const origin = "https://coach-meal.test";
const source = { owner: runtime.owner, id: crypto.randomUUID(), date: "2026-11-24", meal: "加餐",
  draft: { name: "牛奶加乳清蛋白粉", grams: 288, calories: 270, protein: 30, carbs: 16, fat: 9 } };

function fixture(t) {
  const db = new DatabaseSync(":memory:");
  t.after(() => { delete runtime.env.DB; runtime.owner = source.owner; db.close(); });
  db.exec("CREATE TABLE personal_library (owner TEXT, kind TEXT, id TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner,kind,id))");
  runtime.env.DB = {
    prepare(sql) {
      const statement = db.prepare(sql);
      return { bind(...args) {
        return {
          async first() { return statement.get(...args) ?? null; },
          async run() { return { meta: { changes: Number(statement.run(...args).changes) } }; },
        };
      } };
    },
  };
  const row = (owner = source.owner) => db.prepare("SELECT payload,updated FROM personal_library WHERE owner=? AND id=?").get(owner, source.id);
  const request = (body) => POST(new Request(origin + "/api/library", {
    method: "POST", headers: { Origin: origin, "Content-Type": "application/json" }, body,
  }));
  let dropResponse = false;
  const fetch = t.mock.method(globalThis, "fetch", async (path, init) => {
    assert.equal(path, "/api/library");
    const response = await request(init.body);
    if (dropResponse) {
      dropResponse = false;
      throw new TypeError("response interrupted");
    }
    return response;
  });
  return { row, request, fetch, dropNextResponse: () => { dropResponse = true; } };
}

test("coach creates one estimated meal after network retry and cannot overwrite later edits", async (t) => {
  const { row, request, dropNextResponse } = fixture(t);
  dropNextResponse();
  await assert.rejects(saveCoachMeal(source), /response interrupted/);
  const first = row();
  assert.ok(first.payload);
  const entry = await saveCoachMeal(source);
  assert.deepEqual(row(), first);
  assert.deepEqual(entry, { ...source.draft, type: "meal", meal: source.meal, name: "牛奶加乳清蛋白粉（估算）" });

  const record = JSON.parse(first.payload);
  const edited = { ...record, entry: { ...record.entry, name: "已核对的牛奶和蛋白粉" } };
  assert.equal((await request(JSON.stringify({ action: "save", data: edited }))).status, 200);
  await assert.rejects(saveCoachMeal(source), { status: 409 });
  assert.deepEqual(JSON.parse(row().payload), edited);
});

test("coach refuses invalid portions and an account switch before inserting a meal", async (t) => {
  const { row, fetch } = fixture(t);
  for (const draft of [
    { ...source.draft, grams: undefined }, { ...source.draft, grams: 10 },
    { ...source.draft, calories: Infinity }, { ...source.draft, fat: -3 },
  ]) await assert.rejects(saveCoachMeal({ ...source, draft }), /请核对/);
  assert.equal(fetch.mock.callCount(), 0);
  runtime.owner = "different-owner";
  await assert.rejects(saveCoachMeal(source), { status: 403 });
  assert.equal(row(), undefined);
  assert.equal(row(runtime.owner), undefined);
});

const plate = { name: "火锅", grams: 500, calories: 700, protein: 40, carbs: 50, fat: 35, estimate: "普通份量" };
const estimate = (...content) => estimateCoachMeal(async () => ({ stop_reason: "tool_use", content: [{ type: "tool_use", name: "prepare_meal_log", input: { meal: "加餐", ...plate } }] }),
  { messages: content.map((text) => ({ role: "user", content: text })), date: "2026-12-25" }, new AbortController().signal);

test("a meal is dated by when it was eaten", async () => {
  for (const [text, date] of [
    ["大前天晚饭吃了火锅，记一下", "2026-12-22"], ["三天前晚饭吃了火锅，记一下", "2026-12-22"], ["前天晚饭吃了火锅，记一下", "2026-12-23"],
    ["周三晚饭吃了火锅，记一下", "2026-12-23"], ["上周五晚饭吃了火锅，记一下", "2026-12-18"], ["24号晚饭吃了火锅，记一下", "2026-12-24"], ["12月1日晚饭吃了火锅，记一下", "2026-12-01"],
    ["昨天晚饭吃了火锅，今天补记", "2026-12-24"], ["今天帮我记一下，昨天晚饭吃了火锅", "2026-12-24"],
    ["今天中午吃了昨天剩的披萨，记一下", "2026-12-25"], ["午饭吃了昨晚买的面包，记一下", "2026-12-25"], ["午饭吃了前几天买的面包，记一下", "2026-12-25"], ["昨天晚饭吃了前天做的红烧肉，记一下", "2026-12-24"],
    ["今天晚饭吃了火锅，明天不吃了，记一下", "2026-12-25"],
    ["今天中午吃了麦当劳3号套餐，记一下", "2026-12-25"], ["昨天晚饭吃了2号套餐，记一下", "2026-12-24"], ["今天中午吃了10号便利店的饭团，记一下", "2026-12-25"],
    ["晚餐吃了6日鲜牛奶一杯，记一下", "2026-12-25"], ["中午吃了周六福便当，记一下", "2026-12-25"], ["24号在公司吃了盖饭，记一下", "2026-12-24"], ["今天想起来12号晚饭吃了火锅，记一下", "2026-12-12"],
  ]) {
    const action = await estimate(text);
    assert.equal(action.kind, "ready", text);
    assert.equal(action.date, date, text);
  }
});

test("a day that cannot be placed is asked for once", async () => {
  for (const text of ["前几天晚饭吃了火锅，记一下", "上周晚饭吃了火锅，记一下", "12月26日晚饭吃了火锅，记一下", "吃了昨天做的晚饭，记一下"]) {
    const action = await estimate(text);
    assert.equal(action.kind, "needs", text);
    assert.match(action.question, /哪天/);
    const answered = await estimate(text, "昨天");
    assert.equal(answered.kind, "ready", text);
    assert.equal(answered.date, "2026-12-24", text);
  }
});

test("several meals are logged one at a time", async () => {
  const report = "早餐吃了两个鸡蛋，晚饭吃了火锅，记一下";
  const action = await estimate(report);
  assert.equal(action.kind, "needs");
  assert.match(action.question, /先记哪一餐/);
  const answered = await estimate(report, "先记早餐");
  assert.equal(answered.kind, "ready");
  assert.equal(answered.meal, "早餐");
});
