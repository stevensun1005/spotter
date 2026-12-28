import { env } from "cloudflare:workers";
import { z } from "zod";
import { accountWorkoutPreferences, keepOtherGyms, type AccountWorkoutPreferences } from "@/features/settings/account-workout-model";
import { requireAccount } from "@/server/account";
import { api, HttpError, json, readJson } from "@/server/http";

export const dynamic = "force-dynamic";

const kind = "workout-preferences";
const update = z.object({
  expectedOwner: z.string().min(1).max(300),
  preferences: accountWorkoutPreferences.refine((value) => Object.keys(value).length > 0),
  initialize: z.boolean().optional(),
}).strict();

async function storedPreferences(db: D1Database, owner: string): Promise<AccountWorkoutPreferences> {
  const row = await db.prepare("SELECT payload FROM personal_library WHERE owner=? AND kind=? AND id=?")
    .bind(owner, kind, kind).first<{ payload: string }>();
  return row ? accountWorkoutPreferences.parse(JSON.parse(row.payload).values) : {};
}

export const GET = api(async () => {
  const { id } = await requireAccount();
  if (!env.DB) throw new HttpError(503, "训练偏好暂时无法同步。");
  return json({ owner: id, preferences: await storedPreferences(env.DB, id) });
});

export const POST = api(async (request) => {
  const { id } = await requireAccount();
  if (!env.DB) throw new HttpError(503, "训练偏好暂时无法同步。");
  const input = await readJson(request, update, 24_000);
  if (input.expectedOwner !== id) throw new HttpError(403, "登录账号已切换，请重新打开设置。");
  const { gyms } = input.preferences;
  const values = gyms && !input.initialize
    ? { ...input.preferences, gyms: keepOtherGyms(gyms, (await storedPreferences(env.DB, id)).gyms) } : input.preferences;
  const payload = JSON.stringify({ kind, values });
  const existing = "json_extract(personal_library.payload,'$.values')";
  const incoming = "json_extract(excluded.payload,'$.values')";
  const merge = input.initialize ? `json_patch(${incoming},${existing})` : `json_patch(${existing},${incoming})`;
  const saved = await env.DB.prepare(
    "INSERT INTO personal_library(owner,kind,id,day,payload,updated) VALUES(?,?,?,NULL,?,?) " +
    `ON CONFLICT(owner,kind,id) DO UPDATE SET payload=json_set(excluded.payload,'$.values',${merge}), ` +
    "updated=excluded.updated RETURNING payload"
  ).bind(id, kind, kind, payload, new Date().toISOString()).first<{ payload: string }>();
  if (!saved) throw new HttpError(503, "训练偏好暂时无法同步。");
  return json({ owner: id, preferences: accountWorkoutPreferences.parse(JSON.parse(saved.payload).values) });
});
