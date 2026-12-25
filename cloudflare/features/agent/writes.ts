import { env } from "cloudflare:workers";
import { resolveAgentPlanExercises } from "@/features/agent-access/exercise-library";
import { emptyBackup } from "@/features/data/model";
import { importBackup } from "@/features/data/server";
import { checkPlanDates } from "@/features/plans/schedule-server";
import { HttpError } from "@/server/http";
import { agentFoodWrite, agentPlanWrite, agentRecordId, type AgentWriteTool } from "./write-model";

export { agentWriteTools, isAgentWriteTool } from "./write-model";

// The MCP entry point binds owner to the authenticated account and checks profileRef.
export async function writeAgentData(owner: string, tool: AgentWriteTool, args: unknown) {
  const backup = emptyBackup();
  if (tool === "add_spotter_plans") {
    const { plans: requested } = agentPlanWrite.parse(args);
    const db = env.DB;
    if (!db) throw new HttpError(503, "云端数据库暂不可用。");
    const plans = await resolveAgentPlanExercises(db, owner, requested);
    const candidates = await Promise.all(plans.map(async (data, index) => {
      const id = await agentRecordId("plan", data);
      const previousId = data === requested[index] ? id : await agentRecordId("plan", requested[index]);
      return { id, previousId, data };
    }));
    const previousIds = candidates.filter(({ id, previousId }) => id !== previousId).map(({ previousId }) => previousId);
    const legacyIds = new Map<string, string>();
    if (previousIds.length) {
      // A retry of a plan saved before exercise resolution still belongs to its original record.
      const { results } = await db.prepare("SELECT id FROM entries WHERE owner = ? AND id IN (SELECT value FROM json_each(?))")
        .bind(owner, JSON.stringify(previousIds)).all<{ id: string }>();
      const existing = new Set(results.map(({ id }) => id));
      for (const { id, previousId } of candidates) {
        if (existing.has(previousId)) legacyIds.set(id, previousId);
      }
    }
    const items = candidates.map(({ id, data }) => ({ id: legacyIds.get(id) ?? id, data }));
    await checkPlanDates(db, owner, items);
    backup.training = items.map((item) => ({ ...item, kind: "plan" }));
    const dates = plans.map(({ date }) => date).sort();
    const result = await importBackup(owner, backup);
    // A deleted plan is not added again. Report it, or the caller would tell the user that the plan is on the calendar.
    const deleted = result.skipped ? (await db.prepare(
      "SELECT COUNT(*) AS count FROM entries WHERE owner = ? AND kind = 'deleted-plan' AND id IN (SELECT value FROM json_each(?))"
    ).bind(owner, JSON.stringify(items.map(({ id }) => id))).first<{ count: number }>())?.count ?? 0 : 0;
    return { ...result, from: dates[0], to: dates[dates.length - 1],
      ...(deleted && { notAdded: deleted, note: deleted + " 堂与以前删除过的训练相同，没有加入日历。用户仍想要时，请用 stage_spotter_plans 重新起草。" }) };
  }

  const { foods } = agentFoodWrite.parse(args);
  backup.library = await Promise.all(foods.map(async (food) => ({
    ...food, kind: "food" as const, id: await agentRecordId("food", food),
  })));
  return importBackup(owner, backup);
}
