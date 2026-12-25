import { env } from "cloudflare:workers";
import { cookies } from "next/headers";
import { z } from "zod";
import { endOtherSessions, sessionCookieName } from "@/features/auth/server";
import { requireAccount } from "@/server/account";
import { api, HttpError, json, readJson } from "@/server/http";

const input = z.object({ expectedOwner: z.string().min(1).max(250) }).strict();

export const POST = api(async (request) => {
  const { expectedOwner } = await readJson(request, input, 1024);
  const { id } = await requireAccount();
  if (expectedOwner !== id) throw new HttpError(403, "登录账号已切换，请刷新页面后核对当前账号。");
  if (!env.DB) throw new HttpError(503, "云端数据库暂不可用。");
  await endOtherSessions(env.DB, id, (await cookies()).get(sessionCookieName)?.value);
  return json({ ok: true });
});
