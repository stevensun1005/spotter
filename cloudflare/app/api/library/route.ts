import { requireAccount } from "@/server/account";
import { api, HttpError, json, readJson } from "@/server/http";
import { dateSchema } from "@/shared/dates";
import { libraryMutation } from "@/features/library/model";
import { firstOpenDay, readCarbTraining, readLibrary, readRecentMealFoods, removeLibrary, saveLibrary } from "@/features/library/server";

export const dynamic = "force-dynamic";

export const GET = api(async (request) => {
  const { id } = await requireAccount();
  const query = new URL(request.url).searchParams;
  const day = query.get("date");
  if (day !== null && !dateSchema.safeParse(day).success) throw new HttpError(400, "日期无效。");
  const body = query.get("section") === "body";
  // Optional first day of body readings. Without it the whole history is returned, as before.
  const since = body ? query.get("since") : null;
  if (since !== null && !dateSchema.safeParse(since).success) throw new HttpError(400, "日期无效。");
  const [rows, recentMeals] = await Promise.all([
    readLibrary(id, day ?? undefined, body, since ?? undefined), day && !body ? readRecentMealFoods(id, day) : undefined,
  ]);
  const automatic = rows.some((row) => row.kind === "nutrition-plan" && row.carbCycle?.auto);
  // Only a saved automatic schedule settles past days. A preview from another mode just reads the week.
  const carbTraining = day && !body && (query.get("carbWeek") === "1" || automatic)
    ? await readCarbTraining(id, day, automatic ? { rows, before: firstOpenDay(request) } : undefined) : undefined;
  return json({ rows, recentMeals, carbTraining });
});

export const POST = api(async (request) => {
  const { id } = await requireAccount();
  const item = await readJson(request, libraryMutation, 48000);
  if (item.expectedOwner && item.expectedOwner !== id) throw new HttpError(403, "登录账号已切换，请重新打开记录后再操作。");
  if (item.action === "save") {
    return json({ ok: true, updated: await saveLibrary(id, item.data, item.revision) });
  }
  await removeLibrary(id, item.kind, item.id, item.revision);
  return json({ ok: true });
});
