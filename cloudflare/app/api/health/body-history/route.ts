import { env } from "cloudflare:workers";
import { requireAccount } from "@/server/account";
import { api, HttpError, json, readJson } from "@/server/http";
import { bodyHistoryImport, saveAppleHealthBodyHistory } from "@/features/body/health-history";

export const dynamic = "force-dynamic";

export const POST = api(async (request) => {
  const { id } = await requireAccount();
  const { expectedOwner, samples } = await readJson(request, bodyHistoryImport, 48000);
  if (expectedOwner !== id) throw new HttpError(403, "登录账号已切换，请重新打开记录后再操作。");
  if (!env.DB) throw new HttpError(503, "云端数据库暂不可用。");
  return json(await saveAppleHealthBodyHistory(env.DB, id, samples));
});
