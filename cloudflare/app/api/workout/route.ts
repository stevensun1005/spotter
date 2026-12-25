import { env } from "cloudflare:workers";
import { z } from "zod";
import { getChatGPTUser } from "../../chatgpt-auth";
import { draftSessionSchema, planSchema, sessionSchema, type Entry, type State } from "../../workout";

import { api } from "@/server/http";
import { previewMove, reschedule } from "@/features/plans/schedule-server";
import { moveChoiceSchema, planRevisionSchema } from "@/features/plans/schedule";
import { deletePlan, writePlans } from "@/features/plans/plan-server";
import { resolvePlanTemplate } from "@/features/plans/template-link";
import { ownTemplateJoin } from "@/features/plans/template-server";
import { updateLog } from "@/features/history/update-log";
import { checkinOwnerMatches, checkinProblem } from "@/features/training/checkin-outbox";
import { syncWorkoutProteinMeal } from "@/features/training/protein-nutrition";
import { changesFrom, parseRevisionTag, revisionTag, stateRevision, waitingCoachPlans } from "@/features/training/state-revision";
import type { StateChanges } from "@/features/training/state-changes";
import { buddyCheckins, friendCurrentDay, friendDateLimited, friendDateVisible } from "@/features/friends/server";
import { upcomingAppointments, waitingInvitation } from "@/features/friends/appointments";
import { activePair, disconnectPair, joinPair, membership, sendPairCheer, validTimeZone } from "@/features/pair/server";
import { publicPartnerSession } from "@/features/friends/public-training";
import { dispatchNotifications, notificationAudience, shouldNotifyWorkout, workoutNotificationInsert, type NotificationEvent } from "@/features/notifications/server";
import { anatomyVariant } from "@/features/body/profile";
import { dateSchema, offsetDate } from "@/shared/dates";

export const dynamic = "force-dynamic";

const id = z.string().uuid();
const expectedOwner = z.string().min(1).max(300).optional();
const pairTarget = z.object({ partner: z.string().trim().min(1).max(120), connection: id });
const mutation = z.discriminatedUnion("action", [
  z.object({ action: z.literal("plans"), expectedOwner, skipExisting: z.boolean().optional(), reviseExisting: z.boolean().optional(), items: z.array(z.object({ id, data: planSchema, revision: planRevisionSchema.nullable().optional() })).min(1).max(20) }),
  moveChoiceSchema.extend({ action: z.literal("previewMove") }),
  moveChoiceSchema.extend({ action: z.literal("move"), token: z.string().regex(/^[a-f0-9]{64}$/) }),
  z.object({ action: z.literal("delete"), id, kind: z.enum(["plan", "draft"]), revision: planRevisionSchema.optional(), expectedOwner }),
  // base is the stamp of the copy this draft was edited from. Without it the draft always replaces the stored one.
  z.object({ action: z.literal("draft"), id, data: draftSessionSchema, expectedOwner, base: z.string().max(40).optional() }),
  z.object({ action: z.literal("log"), id, data: sessionSchema, expectedOwner }),
  z.object({ action: z.literal("editLog"), id, data: sessionSchema, revision: z.string().min(1).max(40) }),
  z.object({ action: z.literal("create") }),
  z.object({ action: z.literal("join"), invite: z.string().regex(/^[a-f0-9]{32}$/) }),
  pairTarget.extend({ action: z.literal("disconnect") }),
  pairTarget.extend({ action: z.literal("cheer"), timeZone: z.string().max(64).refine(validTimeZone) }),
]);

type Row = Omit<Entry, "data"> & { payload: string; templatePlan: string | null };

const reply = (body: unknown, status = 200, headers?: Record<string, string>) =>
  Response.json(body, { status, headers: { "Cache-Control": "no-store", ...headers } });

function ownEntry({ payload, templatePlan, ...row }: Row): Entry {
  const entry = { ...row, data: JSON.parse(payload) } as Entry;
  return entry.kind === "plan" && templatePlan ? { ...entry, data: resolvePlanTemplate(entry.data, JSON.parse(templatePlan)) } : entry;
}

/** The caller's own record with the stored text as it is, which spares reading and writing a whole training history again. */
function storedEntry({ payload, templatePlan: _none, ...row }: Row) {
  return JSON.stringify(row).slice(0, -1) + ',"data":' + payload + "}";
}

// The caller's own records written since `from`. A deleted plan or draft keeps its row under another kind.
async function ownChanges(db: D1Database, owner: string, pair: readonly [string, string, string] | null, from: string): Promise<StateChanges> {
  const { results } = await db.prepare("SELECT e.id, e.owner, e.kind, e.payload, e.updated, json_extract(t.payload, '$.plan') AS templatePlan " +
    "FROM entries e" + ownTemplateJoin + "WHERE e.owner = ? AND e.updated >= ? ORDER BY e.updated DESC")
    .bind(owner, owner, from).all<Row>();
  const entries: Entry[] = [];
  const removed: string[] = [];
  for (const row of results) {
    if (row.kind === "plan" || row.kind === "draft" || row.kind === "log") entries.push(ownEntry(row));
    else if (row.kind === "cheer") {
      const { templatePlan: _none, payload, ...cheer } = row;
      const { date, connection, recipient } = JSON.parse(payload) as { date: string; connection: string; recipient: string };
      if (pair && connection === pair[0] && recipient === pair[2]) entries.push({ ...cheer, kind: "cheer", data: { date } });
    } else removed.push(row.id);
  }
  return { changes: { entries, removed } };
}

export async function GET(request?: Request) {
  const user = await getChatGPTUser();
  if (!user) return reply({ error: "登录后可以保存到云端。" }, 401);
  if (!env.DB) return reply({ error: "云端数据库暂不可用。" }, 503);
  const me = { id: user.userId, name: user.fullName || user.email.split("@")[0] };
  const member = await membership(env.DB, me.id);
  const partner = member?.partnerId;
  const pair = partner && member ? [member.connectionId, me.id, partner] as const : null;
  const today = friendCurrentDay(request);
  const search = request ? new URL(request.url).searchParams : undefined;
  const scope = search?.get("scope");
  const history = scope === "history" ? z.object({ from: dateSchema, to: dateSchema }).safeParse({
    from: search?.get("from"), to: search?.get("to"),
  }) : undefined;
  if (history && (!history.success || history.data.to < history.data.from ||
    Date.parse(history.data.to) - Date.parse(history.data.from) > 3_660 * 86_400_000)) {
    return reply({ error: "训练历史的日期范围无效。" }, 400);
  }
  const historyFrom = scope === "overview" ? offsetDate(today, -62) : undefined;
  // A client that keeps the state open asks with changes=1 and gets 304, or only its own changed records, when it can.
  // The revision is read before the records, so a write that lands in between is picked up by the next request.
  const revision = !history && search?.get("changes") === "1"
    ? await stateRevision(env.DB, me, member, today, historyFrom ?? "all") : undefined;
  const headers = revision && { ETag: revisionTag(revision) };
  const known = revision && parseRevisionTag(request?.headers.get("if-none-match"));
  if (revision && known?.shared === revision.shared && known.own === revision.own) {
    return new Response(null, { status: 304, headers: { "Cache-Control": "no-store", ...headers } });
  }
  const from = revision && !historyFrom ? changesFrom(known, revision) : undefined;
  if (from) return reply(await ownChanges(env.DB, me.id, pair, from), 200, headers);
  const entryDay = "json_extract(e.payload, '$.date')";
  const dateFilter = history?.success ? " AND e.kind = 'log' AND " + entryDay + " BETWEEN ? AND ?" :
    historyFrom ? " AND (e.kind <> 'log' OR " + entryDay + " >= ?)" : "";
  const dateArgs = history?.success ? [history.data.from, history.data.to] : historyFrom ? [historyFrom] : [];
  const partnerPlanVisible = friendDateVisible(me.id, { id: pair?.[2] ?? "" }, entryDay, today);
  const partnerDoneVisible = friendDateVisible(me.id, { id: pair?.[2] ?? "" }, entryDay, today, 1);
  const ownCheer = pair ? " OR (e.kind = 'cheer' AND json_extract(e.payload, '$.connection') = ? " +
    "AND json_extract(e.payload, '$.recipient') = ? AND " + activePair + ")" : "";
  const partnerFilter = pair ?
    " OR (e.owner = ? AND " + activePair + " AND " + partnerDoneVisible.condition + " AND (e.kind = 'log' " +
    "OR (e.kind = 'plan' AND json_extract(e.payload, '$.shared') = 1 AND " + partnerPlanVisible.condition + ") " +
    "OR (e.kind = 'cheer' AND json_extract(e.payload, '$.connection') = ? AND json_extract(e.payload, '$.recipient') = ?)))" : "";
  const ownCheerArgs = pair ? [pair[0], pair[2], ...pair] : [];
  const partnerArgs = pair ? [pair[2], ...pair, ...partnerDoneVisible.args, ...partnerPlanVisible.args, pair[0], me.id] : [];
  const [rows, partnerCheckins, stillPaired, profiles, partnerPlans, completedPlans, invitation, appointments, coachPlans] = await Promise.all([
    env.DB.prepare("SELECT e.id, e.owner, e.kind, e.payload, e.updated, json_extract(t.payload, '$.plan') AS templatePlan FROM entries e" + ownTemplateJoin +
      "WHERE ((e.owner = ? AND (e.kind IN ('plan', 'draft', 'log')" + ownCheer + "))" + partnerFilter + ")" +
      dateFilter + " ORDER BY e.updated DESC")
      .bind(me.id, me.id, ...ownCheerArgs, ...partnerArgs, ...dateArgs).all<Row>(),
    pair && !history ? buddyCheckins(env.DB, me.id, pair[2], pair[0], today) : undefined,
    pair ? env.DB.prepare("SELECT " + friendDateLimited("?") + " AS recentOnly WHERE " + activePair)
      .bind(me.id, pair[2], ...pair).first<{ recentOnly: number }>() : undefined,
    env.DB.prepare("SELECT p.owner, json_extract(p.payload, '$.values.sex') AS variant FROM personal_library p " +
      "WHERE p.kind = 'body-profile' AND (p.owner = ?" +
      (pair ? " OR (p.owner = ? AND " + activePair + ")" : "") + ")")
      .bind(me.id, ...(pair ? [pair[2], ...pair] : [])).all<{ owner: string; variant: unknown }>(),
    pair && history ? env.DB.prepare("SELECT e.id FROM entries e WHERE e.owner = ? AND " + activePair +
      " AND e.kind = 'plan' AND json_extract(e.payload, '$.shared') = 1 AND " + partnerPlanVisible.condition)
      .bind(pair[2], ...pair, ...partnerPlanVisible.args).all<{ id: string }>() : undefined,
    historyFrom ? env.DB.prepare(
      "SELECT DISTINCT json_extract(log.payload,'$.planId') AS id FROM entries log " +
      "JOIN entries plan ON plan.owner=log.owner AND plan.id=json_extract(log.payload,'$.planId') AND plan.kind='plan' " +
      "WHERE log.owner=? AND log.kind='log' AND json_extract(log.payload,'$.date') < ?"
    ).bind(me.id, historyFrom).all<{ id: string }>() : undefined,
    pair && !history ? env.DB.prepare("SELECT id, starts_at AS startsAt " + waitingInvitation)
      .bind(me.id, pair[0], Date.now()).first<{ id: string; startsAt: number }>() : undefined,
    pair && !history ? env.DB.prepare("SELECT id, starts_at AS startsAt, status " + upcomingAppointments)
      .bind(pair[0], me.id, me.id, Date.now(), me.id).all<NonNullable<NonNullable<State["room"]>["appointments"]>[number]>() : undefined,
    history ? undefined : env.DB.prepare(waitingCoachPlans).bind(me.id).first<{ count: number }>(),
  ]);
  const sharedPlanIds = new Set((partnerPlans?.results ??
    rows.results.filter((row) => row.owner === partner && row.kind === "plan")).map((row) => row.id));
  const visible = (row: Row): Entry[] => {
    const entry = ownEntry(row);
    const own = entry.owner === me.id;
    if (!own && !stillPaired) return [];
    if (entry.kind === "cheer") return stillPaired ? [{ ...entry, data: { date: entry.data.date } }] : [];
    if (entry.kind === "plan") {
      if (own) return [entry];
      const { templateId: _privateTemplateId, ...data } = entry.data;
      return [{ ...entry, data }];
    }
    if (entry.kind === "log" && !own) {
      const sharedPlanId = sharedPlanIds.has(entry.data.planId) ? entry.data.planId : "";
      return [{ ...entry, updated: entry.data.date, data: publicPartnerSession(entry.data, sharedPlanId) }];
    }
    return [entry];
  };
  const entries = rows.results.flatMap((row) => row.owner === me.id && row.kind !== "cheer" && !row.templatePlan ? storedEntry(row)
    : visible(row).map((entry) => JSON.stringify(entry)));
  const variants = new Map(profiles.results.map(({ owner, variant }) => [owner, anatomyVariant(variant)]));
  const state: Omit<State, "entries"> = {
    me: { ...me, anatomyVariant: variants.get(me.id) },
    room: member && (!partner || stillPaired) ? {
      connectionId: member.connectionId,
      invite: member.creator === me.id && !partner ? member.invite : null,
      partner: partner ? { id: partner, name: member.partnerName || "搭子",
        anatomyVariant: variants.get(partner) } : null,
      ...(partner ? {
        partnerCheckins,
        partnerTrainingShared: true,
        partnerCheckinsFrom: stillPaired?.recentOnly ? offsetDate(today, -2) : undefined,
        ...(invitation ? { invitation } : {}),
        ...(appointments?.results.length ? { appointments: appointments.results } : {}),
      } : {}),
    } : null,
    ...(coachPlans?.count ? { coachPlans: coachPlans.count } : {}),
  };
  const rest = JSON.stringify(historyFrom ? { ...state, historyFrom, completedPlanIds: completedPlans?.results.map(({ id }) => id) ?? [] } : state);
  return new Response('{"entries":[' + entries.join(",") + "]," + rest.slice(1), {
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store", ...headers },
  });
}

export const POST = api(async (request) => {
  const user = await getChatGPTUser();
  const db = env.DB;
  if (!user) return reply({ error: "请登录后再保存。" }, 401);
  if (!db) return reply({ error: "云端数据库暂不可用。" }, 503);
  if (request.headers.get("sec-fetch-site") === "cross-site" || !request.headers.get("content-type")?.startsWith("application/json")) {
    return reply({ error: "请求格式无效。" }, 403);
  }
  const raw = await request.text();
  if (raw.length > 500_000) return reply({ error: "内容太长，请分批导入。" }, 413);
  let decoded: unknown;
  try {
    decoded = JSON.parse(raw);
  } catch {
    return reply({ error: "请求格式无效。" }, 400);
  }
  const result = mutation.safeParse(decoded);
  if (!result.success) return reply({ error: "有字段超出允许范围，请检查后重试。" }, 400);
  const body = result.data;
  const owner = user.userId;
  const name = user.fullName || user.email.split("@")[0];
  const timestamp = Date.now();
  const now = new Date(timestamp).toISOString();
  const save = (itemId: string, kind: Entry["kind"], data: unknown, base?: string) => db.prepare(
    "INSERT INTO entries (owner, id, kind, payload, updated) VALUES (?, ?, ?, ?, ?) " +
    "ON CONFLICT (owner, id) DO UPDATE SET kind = excluded.kind, payload = excluded.payload, updated = excluded.updated " +
    // A finished workout also wins over a deletion of its draft on another device.
    "WHERE (entries.kind = 'draft' AND excluded.kind IN ('draft', 'log') OR entries.kind = 'deleted-draft' AND excluded.kind = 'log')" + (base === undefined ? "" : " AND entries.updated = ?")
  ).bind(owner, itemId, kind, JSON.stringify(data), now, ...(base === undefined ? [] : [base]));

  if (body.action === "previewMove") {
    return reply(await previewMove(db, owner, body));
  } else if (body.action === "move") {
    return reply(await reschedule(db, owner, body, body.token, now));
  } else if (body.action === "delete") {
    if (!checkinOwnerMatches(owner, body.expectedOwner)) {
      return reply({ error: "登录账号已切换，请切回记录训练的账号。", code: "account_mismatch" }, 403);
    }
    if (body.kind === "plan") {
      await deletePlan(db, owner, body.id, body.revision, now);
      return reply({ ok: true });
    }
    const removed = await db.prepare(
      "INSERT INTO entries (owner, id, kind, payload, updated) VALUES (?, ?, ?, '{}', ?) " +
      "ON CONFLICT(owner, id) DO UPDATE SET kind = excluded.kind, payload = '{}', updated = excluded.updated WHERE entries.kind = ? OR entries.kind = excluded.kind"
    ).bind(owner, body.id, "deleted-" + body.kind, now, body.kind).run();
    if (!removed.meta.changes) return reply({ error: "这条记录已变更，无法删除。" }, 409);
  } else if (body.action === "plans") {
    if (body.expectedOwner !== undefined && body.expectedOwner !== owner) {
      return reply({ error: "登录账号已切换。请切回原账号后再保存计划。", code: "account_mismatch" }, 409);
    }
    return reply(await writePlans(db, owner, body.items, now, body));
  } else if (body.action === "editLog") {
    return reply(await updateLog(db, owner, body.id, body.revision, body.data, now));
  } else if (body.action === "draft" || body.action === "log") {
    if (!checkinOwnerMatches(owner, body.expectedOwner)) {
      return reply({ error: "登录账号已切换。切回记录训练的账号后同步。", code: "account_mismatch" }, 403);
    }
    if (body.action === "log") {
      const problem = checkinProblem(body.data);
      if (problem) return reply({ error: problem }, 400);
    } else if (body.data.finishedVideo && !body.data.plan.video) {
      return reply({ error: "这次训练没有视频链接。" }, 400);
    }
    const write = save(body.id, body.action, body.data, body.action === "draft" ? body.base : undefined);
    const notify = body.action === "log" && shouldNotifyWorkout(body.data, friendCurrentDay(request), timestamp);
    const writes = [
      write,
      // The notification reads changes() from the write, so it must stay directly after it.
      ...(notify ? [workoutNotificationInsert(db, owner, body.id, timestamp, notificationAudience(env))] : []),
      ...(body.action === "log" && body.data.proteinProduct ? [syncWorkoutProteinMeal(db, owner, body.id, body.data, now)] : []),
    ];
    const [saved, notifications] = writes.length > 1 ? await db.batch<NotificationEvent>(writes) : [await write.run<NotificationEvent>()];
    if (body.action === "draft") {
      if (saved.meta.changes) return reply({ ok: true, updated: now });
      const stored = await db.prepare("SELECT kind, payload, updated FROM entries WHERE owner = ? AND id = ?")
        .bind(owner, body.id).first<{ kind: string; payload: string; updated: string }>();
      if (stored?.kind === "draft") return reply({ error: "这份草稿已在另一台设备更新。", code: "draft_conflict",
        current: { data: JSON.parse(stored.payload), updated: stored.updated } }, 409);
      return stored?.kind === "deleted-draft" ? reply({ error: "这份草稿已在另一台设备删除，完成训练后仍会保存打卡。", code: "draft_deleted" }, 409)
        : reply({ error: "此训练已打卡，草稿不能继续修改。" }, 409);
    }
    if (body.action === "log") {
      if (saved.meta.changes) {
        if (notify && notifications) await dispatchNotifications(db, env, notifications.results ?? []);
        return reply({ data: body.data, updated: now });
      }
      const previous = await db.prepare("SELECT payload, updated FROM entries WHERE owner = ? AND id = ? AND kind = 'log'")
        .bind(owner, body.id).first<{ payload: string; updated: string }>();
      return previous ? reply({ data: JSON.parse(previous.payload), updated: previous.updated }) : reply({ error: "这条训练已变更，请刷新后重试。" }, 409);
    }
  } else if (body.action === "create") {
    if (!await membership(db, owner)) {
      const room = crypto.randomUUID();
      try {
        await db.batch([
          db.prepare("INSERT INTO rooms (id, invite, owner) VALUES (?, ?, ?)").bind(room, crypto.randomUUID().replace(/-/g, ""), owner),
          db.prepare("INSERT INTO members (user, room, name) VALUES (?, ?, ?)").bind(owner, room, name),
        ]);
      } catch (error) {
        if (!await membership(db, owner)) throw error;
      }
    }
  } else if (body.action === "join") {
    await joinPair(db, owner, name, body.invite);
  } else if (body.action === "disconnect") {
    await disconnectPair(db, owner, body.partner, body.connection);
  } else if (body.action === "cheer") {
    await sendPairCheer(db, owner, body.partner, body.connection, body.timeZone);
  }
  return reply({ ok: true });
});
