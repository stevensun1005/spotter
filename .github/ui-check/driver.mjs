// Temporary: acts as the second device or the server's own state for the simulator flows. Requests and answers are files.
import { mkdirSync, readdirSync, readFileSync, renameSync, unlinkSync, writeFileSync } from "node:fs";

const origin = `https://localhost:${process.env.UI_PORT || 8787}`;
const code = "synthetic-access-code-for-ui-check-0001";
const box = "/tmp/ui-req";
mkdirSync(box, { recursive: true });
const cookies = {};
const signIn = async (who) => {
  const response = await fetch(origin + "/api/auth/sign-in", { method: "POST", headers: { "content-type": "application/json", origin }, body: JSON.stringify({ email: who + "@example.com", accessCode: code }) });
  if (!response.ok) throw new Error("sign-in " + response.status);
  return response.headers.get("set-cookie").split(";")[0];
};
const call = async (who, path, body) => {
  const cookie = cookies[who] ??= await signIn(who);
  const response = await fetch(origin + path, body ? { method: "POST", headers: { "content-type": "application/json", origin, cookie }, body: JSON.stringify(body) } : { headers: { cookie } });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
};
const mine = async (who) => (await call(who, "/api/workout")).body.entries.filter((entry) => entry.owner === "ui-" + who);
const done = (data) => (data.rows ?? []).flat().filter((row) => row.done).length;
const operations = {
  // Another device marks a set that the phone has not touched, from the copy it sees now.
  async markSet({ who = "a", move, row }) {
    const draft = (await mine(who)).find((entry) => entry.kind === "draft");
    if (!draft) return { error: "no draft" };
    draft.data.rows[move][row] = { ...draft.data.rows[move][row], done: true };
    const saved = await call(who, "/api/workout", { action: "draft", id: draft.id, data: draft.data, base: draft.updated });
    return { status: saved.status, done: done(draft.data) };
  },
  async training({ who = "a" }) {
    const entries = await mine(who);
    const draft = entries.find((entry) => entry.kind === "draft");
    const logs = entries.filter((entry) => entry.kind === "log").sort((a, b) => b.updated.localeCompare(a.updated));
    return { draft: draft ? done(draft.data) : -1, logs: logs.length, last: logs[0] ? done(logs[0].data) : -1, lastDate: logs[0]?.data.date ?? "",
      plans: entries.filter((entry) => entry.kind === "plan").map((entry) => entry.data.title + "|" + entry.data.date + "|" + entry.data.exercises.map((move) => `${move.name} ${move.sets}x${move.reps} ${move.weight}${move.unit}`).join(";")) };
  },
  async room({ who = "a" }) { const { room } = (await call(who, "/api/workout?scope=overview")).body; return { partner: room?.partner?.name ?? "" }; },
  async get({ who = "a", path }) { const answer = await call(who, path); return { status: answer.status, text: JSON.stringify(answer.body) }; },
  async post({ who = "a", path, body }) { const answer = await call(who, path, body); return { status: answer.status, text: JSON.stringify(answer.body) }; },
};
console.log("driver ready");
for (;;) {
  for (const name of readdirSync(box).filter((name) => name.endsWith(".json"))) {
    let answer;
    try {
      const request = JSON.parse(readFileSync(`${box}/${name}`, "utf8"));
      answer = await operations[request.op](request);
      console.log(name, request.op, JSON.stringify(answer).slice(0, 300));
    } catch (error) { answer = { error: String(error) }; console.log(name, String(error)); }
    unlinkSync(`${box}/${name}`);
    writeFileSync(`${box}/${name}.tmp`, JSON.stringify(answer));
    renameSync(`${box}/${name}.tmp`, `${box}/${name.replace(/\.json$/, ".out")}`);
  }
  await new Promise((resolve) => setTimeout(resolve, 200));
}
