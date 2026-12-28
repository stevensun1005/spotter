// Loads server modules and route handlers in Node against an in-memory SQLite database with every migration applied.
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { registerHooks } from "node:module";
import { DatabaseSync } from "node:sqlite";

export const root = new URL("../../", import.meta.url);
export const origin = "https://spotter.example";
const key = Symbol.for("spotter-app-tests");
export const runtime = globalThis[key] = { user: null, env: {}, cookies: new Map() };
const mock = (code) => ({ url: "data:text/javascript," + encodeURIComponent(code), shortCircuit: true });

registerHooks({ resolve(specifier, context, next) {
  if (specifier === "cloudflare:workers") return mock('export const env = globalThis[Symbol.for("spotter-app-tests")].env;');
  if (/(?:^|\/)chatgpt-auth$/.test(specifier)) {
    return mock('export async function getChatGPTUser() { return globalThis[Symbol.for("spotter-app-tests")].user; }');
  }
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });

export const signIn = (id, name = id) => {
  runtime.user = id ? { userId: id, email: id.replace(/\W/g, "-") + "@example.test", fullName: name, displayName: name } : null;
};

export function database(t) {
  const sqlite = new DatabaseSync(":memory:");
  const migrations = new URL("drizzle/", root);
  for (const file of readdirSync(migrations).filter((name) => name.endsWith(".sql")).sort()) {
    sqlite.exec(readFileSync(new URL(file, migrations), "utf8"));
  }
  const db = {
    sqlite,
    queries: [],
    prepare(sql) {
      const statement = sqlite.prepare(sql);
      let values = [];
      const run = () => {
        db.queries.push(sql);
        if (statement.columns().length) return { results: statement.all(...values).map((row) => ({ ...row })), meta: { changes: 0 } };
        return { results: [], meta: { changes: Number(statement.run(...values).changes) } };
      };
      return {
        bind(...next) {
          assert.equal(next.length, (sql.match(/\?/g) ?? []).length, "D1 requires an argument for each positional parameter");
          assert.ok(!next.includes(undefined), "D1 rejects undefined parameters");
          values = next;
          return this;
        },
        async first() { return run().results[0] ?? null; },
        async all() { return run(); },
        async run() { return run(); },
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
    account(id, name = id) {
      sqlite.prepare("INSERT INTO spotter_access_accounts (id, email, display_name, access_hash) VALUES (?, ?, ?, ?)")
        .run(id, id.replace(/\W/g, "-").toLowerCase() + "@example.test", name, "0".repeat(64));
      return id;
    },
    pair(first, second, room = "room-" + first + "-" + second) {
      sqlite.prepare("INSERT INTO rooms (id, invite, owner) VALUES (?, ?, ?)").run(room, room, first);
      for (const id of [first, second]) sqlite.prepare("INSERT INTO members (user, room, name) VALUES (?, ?, ?)").run(id, room, id);
      return room;
    },
  };
  runtime.env.DB = db;
  t.after(() => { runtime.env.DB = undefined; runtime.user = null; sqlite.close(); });
  return db;
}

export function request(path, body, headers = {}) {
  return new Request(origin + path, body === undefined ? { headers } : {
    method: "POST", headers: { "Content-Type": "application/json", Origin: origin, ...headers }, body: JSON.stringify(body),
  });
}
