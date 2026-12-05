import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { DatabaseSync } from "node:sqlite";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
const runtime = globalThis.__spotterBodyHistoryTest = { env: {}, owner: "synthetic-body-owner" };
registerHooks({ resolve(specifier, context, next) {
  if (specifier === "cloudflare:workers") {
    return { url: "data:text/javascript,export const env=globalThis.__spotterBodyHistoryTest.env", shortCircuit: true };
  }
  if (specifier === "@/server/account") {
    return { url: "data:text/javascript,export async function requireAccount(){return {id:globalThis.__spotterBodyHistoryTest.owner}}", shortCircuit: true };
  }
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });

const { POST } = await import("../app/api/health/body-history/route.ts");
const { nutrition } = await import("../features/library/model.ts");
const origin = "https://body-history.synthetic.invalid";
const old = { id: "aaaaaaaa-1111-4111-8111-111111111111", date: "2019-01-15",
  measuredAt: "2019-01-15T12:35:00.123Z", metric: "weight", value: 72 };
const weight = { ...old, id: "bbbbbbbb-2222-4222-8222-222222222222", date: "2020-07-10",
  measuredAt: "2020-07-10T13:45:00.456Z", value: 73.25 };
const fat = { ...weight, id: "cccccccc-3333-4333-8333-333333333333", metric: "fat", value: 19.5 };

function request(samples, expectedOwner = runtime.owner) {
  return POST(new Request(origin + "/api/health/body-history", {
    method: "POST",
    headers: { origin, "content-type": "application/json" },
    body: JSON.stringify({ expectedOwner, samples }),
  }));
}

test("historical Apple Health upload is private, insert-only, and retains weight and fat sample timestamps", async () => {
  const sqlite = new DatabaseSync(":memory:");
  try {
    sqlite.exec("CREATE TABLE personal_library (owner TEXT, kind TEXT, id TEXT, day TEXT, payload TEXT, updated TEXT, PRIMARY KEY(owner, kind, id))");
    runtime.env.DB = { prepare(sql) {
      return { bind(...args) {
        return { async run() { return { meta: { changes: Number(sqlite.prepare(sql).run(...args).changes) } }; } };
      } };
    } };
    const query = sqlite.prepare("SELECT payload FROM personal_library WHERE owner=? ORDER BY id");
    const read = (owner) => query.all(owner).map(({ payload }) => JSON.parse(payload));
    const manual = { kind: "nutrition", id: old.id, date: old.date, entry: { type: "weight", kg: 70 } };
    sqlite.prepare("INSERT INTO personal_library VALUES (?, 'nutrition', ?, ?, ?, ?)").run(
      runtime.owner, manual.id, manual.date, JSON.stringify(manual), old.measuredAt
    );

    assert.equal((await request([weight], "another-owner")).status, 403);
    assert.equal((await request([{ ...fat, value: 150 }])).status, 400);
    assert.equal((await request(Array(101).fill(weight))).status, 400);
    assert.deepEqual(read(runtime.owner), [manual]);

    const first = await request([old, { ...weight, id: weight.id.toUpperCase() }, fat, fat]);
    assert.equal(first.status, 200);
    assert.deepEqual(await first.json(), { saved: 2, skipped: 2 });
    const stored = read(runtime.owner);
    assert.deepEqual(stored, [
      manual,
      { kind: "nutrition", id: weight.id, date: weight.date, appleHealth: { measuredAt: weight.measuredAt },
        entry: { type: "weight", kg: weight.value } },
      { kind: "nutrition", id: fat.id, date: fat.date, appleHealth: { measuredAt: fat.measuredAt },
        entry: { type: "measurement", metric: fat.metric, value: fat.value } },
    ]);
    assert.deepEqual(stored.map((item) => nutrition.parse(item)), stored);

    const retry = await request([old, { ...weight, value: 75 }, fat]);
    assert.deepEqual(await retry.json(), { saved: 0, skipped: 3 });
    assert.deepEqual(read(runtime.owner), stored);
    assert.deepEqual(read("another-owner"), []);
  } finally {
    sqlite.close();
    delete runtime.env.DB;
  }
});
