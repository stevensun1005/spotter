import { z } from "zod";
import { HttpError, json, readJsonBody } from "@/server/http";
import { agentApi, agentDatabase, requestPrincipal } from "@/features/agent-access/http";
import { agentInputProblem } from "@/features/agent-access/validation";
import { agentIdentity, callPlanningTool, isPlanningTool, toolsFor } from "@/features/agent-access/tools";
import { callRecordTool, isRecordTool, recordToolsFor } from "@/features/agent-access/records";
import { readAgentRecords, recordReadInput, recordReaderTools, recordReadToolName } from "@/features/agent-access/record-read";
import { addAgentMeals, mealWriteInput, mealWriteTool } from "@/features/agent-access/meal-write";
import {
  changeAgentExerciseDemo, exerciseDemoInput, exerciseDemoTool, exerciseDemoSkillInput, exerciseDemoSkillTool, getAgentExerciseDemoSkill,
} from "@/features/agent-access/exercise-demos";
import {
  commitAgentTemplateChange, previewAgentTemplateChange, templateChangeCommitInput, templateChangeCommitTool,
  templateChangePreviewInput, templateChangePreviewTool,
} from "@/features/agent-access/template-change";

export const dynamic = "force-dynamic";
const rpcSchema = z.object({ jsonrpc: z.literal("2.0"), id: z.union([z.string(), z.number(), z.null()]).optional(), method: z.string(), params: z.record(z.unknown()).optional(), _meta: z.record(z.unknown()).optional() });
const toolResult = (value: unknown, isError = false) => ({ content: [{ type: "text", text: typeof value === "string" ? value : JSON.stringify(value) }], isError });
export const POST = agentApi(async (request) => {
  const principal = await requestPrincipal(request);
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") throw new HttpError(415, "需要 application/json。");
  const parsed = rpcSchema.safeParse(await readJsonBody(request, z.unknown(), 1_500_000));
  if (!parsed.success) return json({ jsonrpc: "2.0", id: null, error: { code: -32600, message: "Invalid request" } }, 400);
  const rpc = parsed.data;
  if (rpc.id === undefined && rpc.method.startsWith("notifications/")) return new Response(null, { status: 202 });
  if (rpc.id === undefined) return json({ jsonrpc: "2.0", id: null, error: { code: -32600, message: "Requests require an id" } }, 400);
  const envelope = { jsonrpc: "2.0", id: rpc.id };
  const serverInfo = { name: "spotter-agent", version: "1.0.0" };
  if (rpc.method === "server/discover") return json({ ...envelope, result: { serverInfo, supportedVersions: ["2026-07-28", "2025-11-25", "2025-06-18", "2025-03-26"], capabilities: { tools: {} } } });
  if (rpc.method === "initialize") {
    const requested = rpc.params?.protocolVersion;
    return json({ ...envelope, result: { protocolVersion: ["2025-11-25", "2025-06-18", "2025-03-26"].includes(String(requested)) ? requested : "2025-11-25", capabilities: { tools: {} }, serverInfo } });
  }
  if (rpc.method === "ping") return json({ ...envelope, result: {} });
  if (rpc.method === "tools/list") return json({ ...envelope, result: { tools: [{ name: "get_spotter_agent_profile", description: "Read the account reference and granted scopes for this connection.", inputSchema: { type: "object", properties: {}, additionalProperties: false }, annotations: { readOnlyHint: true, destructiveHint: false } }, ...toolsFor(principal), ...recordReaderTools(principal),
    ...recordToolsFor(principal), ...(principal.scopes.includes("nutrition:write") ? [mealWriteTool] : []),
    ...(principal.scopes.includes("templates:manage") ? [templateChangePreviewTool, templateChangeCommitTool] : []),
    ...(principal.scopes.includes("read:context") ? [exerciseDemoSkillTool] : []),
    ...(principal.scopes.includes("exercise-demos:write") ? [exerciseDemoTool] : [])] } });
  if (rpc.method === "tools/call") {
    try {
      const name = rpc.params?.name;
      if (name === "get_spotter_agent_profile") return json({ ...envelope, result: toolResult(await agentIdentity(principal)) });
      if (name === recordReadToolName) {
        return json({ ...envelope, result: toolResult(await readAgentRecords(agentDatabase(), principal, recordReadInput.parse(rpc.params?.arguments))) });
      }
      if (name === mealWriteTool.name) {
        return json({ ...envelope, result: toolResult(await addAgentMeals(principal, mealWriteInput.parse(rpc.params?.arguments))) });
      }
      if (name === exerciseDemoTool.name) {
        return json({ ...envelope, result: toolResult(await changeAgentExerciseDemo(agentDatabase(), principal, exerciseDemoInput.parse(rpc.params?.arguments))) });
      }
      if (name === exerciseDemoSkillTool.name) {
        return json({ ...envelope, result: toolResult(await getAgentExerciseDemoSkill(agentDatabase(), principal, exerciseDemoSkillInput.parse(rpc.params?.arguments))) });
      }
      if (name === templateChangePreviewTool.name) {
        return json({ ...envelope, result: toolResult(await previewAgentTemplateChange(agentDatabase(), principal, templateChangePreviewInput.parse(rpc.params?.arguments))) });
      }
      if (name === templateChangeCommitTool.name) {
        return json({ ...envelope, result: toolResult(await commitAgentTemplateChange(agentDatabase(), principal, templateChangeCommitInput.parse(rpc.params?.arguments))) });
      }
      if (isRecordTool(name)) return json({ ...envelope, result: toolResult(await callRecordTool(principal, name, rpc.params?.arguments)) });
      if (!isPlanningTool(name)) return json({ ...envelope, error: { code: -32602, message: "Unknown tool" } });
      return json({ ...envelope, result: toolResult(await callPlanningTool(agentDatabase(), principal, name, rpc.params?.arguments)) });
    } catch (error) {
      const message = error instanceof HttpError ? error.message : error instanceof z.ZodError ? agentInputProblem(error) : "操作未完成，请稍后重试。";
      return json({ ...envelope, result: toolResult(message, true) });
    }
  }
  return json({ ...envelope, error: { code: -32601, message: "Method not found" } });
});
export const GET = () => new Response(null, { status: 405, headers: { Allow: "POST" } });
