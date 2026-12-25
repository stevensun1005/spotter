// Temporary: a local HTTPS Worker with synthetic accounts for simulator screenshots. No real data, no secrets.
import { execFileSync, spawn } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { readFileSync, writeFileSync, rmSync, openSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../../", import.meta.url));
const work = process.env.UI_WORK || join(root, "work/ui-check");
const state = join(work, "d1");
const port = Number(process.env.UI_PORT || 8787);
const origin = `https://localhost:${port}`;
// The app only calls the API, so the web files are left out: watching each of them runs out of file handles on macOS.
const built = JSON.parse(readFileSync(join(root, "cloudflare/dist/server/wrangler.json"), "utf8"));
delete built.assets;
const config = join(root, "cloudflare/dist/server/wrangler.ui-check.json");
writeFileSync(config, JSON.stringify(built));
const wrangler = join(root, "cloudflare/node_modules/wrangler/bin/wrangler.js");
const code = "synthetic-access-code-for-ui-check-0001";
const people = [["ui-a", "a@example.com", "小林"], ["ui-b", "b@example.com", "阿杰"]];
const env = { ...process.env, CI: "1", WRANGLER_SEND_METRICS: "false" };
const cwd = join(root, "cloudflare");

rmSync(state, { recursive: true, force: true });
const d1 = (...args) => execFileSync("node", [wrangler, "d1", ...args, "--local", "--persist-to", state, "-c", config], { cwd, env, stdio: ["ignore", "ignore", "inherit"] });
d1("migrations", "apply", "DB");
const access = createHash("sha256").update(code).digest("hex");
writeFileSync(join(work, "seed.sql"), people.map(([id, email, name], i) =>
  `INSERT INTO spotter_access_accounts (id,email,display_name,access_hash) VALUES ('${id}','${email}','${name}','${access}');\n` +
  `INSERT OR REPLACE INTO spotter_account_handles (owner,username,tag) VALUES ('${id}','synthetic.${i}','000${i + 1}');`).join("\n"));
d1("execute", "DB", "--yes", "--file", join(work, "seed.sql"));
const log = openSync(join(work, "worker.log"), "w");
const child = spawn("node", [wrangler, "dev", "-c", config, "--local", "--persist-to", state, "--ip", "127.0.0.1", "--port", String(port),
  "--inspector-port", "0", "--local-protocol", "https", "--https-key-path", join(work, "key.pem"), "--https-cert-path", join(work, "cert.pem")],
  { cwd, env, detached: true, stdio: ["ignore", log, log] });
child.unref();
writeFileSync(join(work, "worker.pid"), String(child.pid));

// run.sh creates cert.pem and starts this script with NODE_EXTRA_CA_CERTS, so TLS checks stay on.
let last = "";
for (let i = 0; ; i++) {
  try { const response = await fetch(origin + "/api/auth/oauth/status"); if (response.status < 500) break; last = response.status + " " + (await response.text()).slice(0, 300); }
  catch (error) { last = String(error) + " " + String(error.cause); }
  if (i > 90) throw new Error("local Worker did not start: " + last);
  await new Promise((done) => setTimeout(done, 1000));
}
const timeZone = process.env.UI_TZ || "America/Toronto";
const day = (offset = 0) => new Intl.DateTimeFormat("en-CA", { timeZone }).format(Date.now() + offset * 86_400_000);
const signIn = async (email) => {
  const response = await fetch(origin + "/api/auth/sign-in", { method: "POST", headers: { "content-type": "application/json", origin }, body: JSON.stringify({ email, accessCode: code }) });
  if (!response.ok) throw new Error("sign-in " + response.status + " " + await response.text());
  return response.headers.get("set-cookie").split(";")[0];
};
const client = (cookie) => async (path, body) => {
  const response = await fetch(origin + path, body ? { method: "POST", headers: { "content-type": "application/json", origin, cookie }, body: JSON.stringify(body) } : { headers: { cookie } });
  const text = await response.text();
  if (!response.ok) throw new Error(path + " " + response.status + " " + text + " " + JSON.stringify(body)?.slice(0, 300));
  return JSON.parse(text);
};
const moves = [["哑铃卧推", 20, 10], ["坐姿划船", 35, 12], ["哑铃肩推", 12.5, 10]].map(([name, weight, reps]) => ({ name, sets: 3, reps, weight, unit: "kg", seconds: 0 }));
const plan = (title, date, shared = true) => ({ title, date, category: "力量训练", minutes: 45, shared, video: "", exercises: moves });
const log2 = (title, date, planId = "") => {
  const started = Date.parse(date + "T22:00:00Z");
  return { plan: plan(title, date), planId, date, started, ended: started + 48 * 60_000, clock: { elapsed: 48 * 60_000, runningSince: null }, minutes: 48, note: "", finishedVideo: false,
    rows: moves.map((move) => Array.from({ length: move.sets }, (_, i) => ({ weight: move.weight, reps: move.reps - i, seconds: 0, done: true }))) };
};
const meal = (date, name, mealName, calories, protein, carbs, fat) => ({ action: "save", data: { kind: "nutrition", id: randomUUID(), date, entry: { type: "meal", meal: mealName, name, calories, protein, carbs, fat, grams: 200 } } });
for (const [id, email] of people) {
  const call = client(await signIn(email));
  await call("/api/workout", { action: "plans", items: [0, 2, 4].map((offset) => ({ id: randomUUID(), data: plan(offset ? "下肢力量训练" : "上肢力量训练", day(offset)) })) });
  for (const offset of [-1, -3, -5, -8, -10, -15, -22, -29]) await call("/api/workout", { action: "log", id: randomUUID(), data: log2(offset % 2 ? "上肢力量训练" : "下肢力量训练", day(offset)) });
  await call("/api/library", { action: "save", data: { kind: "targets", values: { calories: 2200, protein: 140, carbs: 240, fat: 70, water: 2500 } } });
  for (const offset of [0, -1, -2]) {
    await call("/api/library", meal(day(offset), "燕麦牛奶", "早餐", 380, 18, 55, 9));
    await call("/api/library", meal(day(offset), "鸡胸肉饭", "午餐", 620, 48, 72, 12));
    await call("/api/library", { action: "save", data: { kind: "nutrition", id: randomUUID(), date: day(offset), entry: { type: "water", ml: 750 } } });
  }
  for (const [i, offset] of [-60, -45, -30, -20, -12, -6, -1].entries()) {
    await call("/api/library", { action: "save", data: { kind: "nutrition", id: randomUUID(), date: day(offset), entry: { type: "weight", kg: 74.5 - i * 0.4 } } });
  }
  await call("/api/library", { action: "save", data: { kind: "template", id: randomUUID(), plan: plan("推日模板", day()) } });
  if (id === "ui-a") await call("/api/workout", { action: "create" });
  else {
    const a = await client(await signIn(people[0][1]))("/api/workout");
    await call("/api/workout", { action: "join", invite: a.room.invite });
  }
}
console.log("ready", origin, "account", people[0][1]);
