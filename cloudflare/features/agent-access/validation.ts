import { z } from "zod";

const typeNames: Record<string, string> = {
  string: "文字", number: "数字", integer: "整数", boolean: "true 或 false", array: "数组", object: "对象", null: "null",
};

const place = (path: (string | number)[]) =>
  path.reduce<string>((text, key) => typeof key === "number" ? text + "[" + key + "]" : text ? text + "." + key : key, "");

function reason(issue: z.ZodIssue): string {
  if (issue.code === "invalid_type") {
    if (issue.received === "undefined") return "缺少这一项";
    return "应为" + (typeNames[issue.expected] ?? issue.expected);
  }
  if (issue.code === "invalid_enum_value") return "可选值为 " + issue.options.join("、");
  if (issue.code === "invalid_literal") return "只能填 " + JSON.stringify(issue.expected);
  if (issue.code === "unrecognized_keys") return "不支持 " + issue.keys.slice(0, 5).map((key) => key.slice(0, 40)).join("、");
  if (issue.code === "too_small" || issue.code === "too_big") {
    const small = issue.code === "too_small";
    const limit = String(small ? issue.minimum : issue.maximum);
    if (issue.type === "array") return (small ? "至少 " : "最多 ") + limit + " 项";
    if (issue.type === "string") return (small ? "至少 " : "最多 ") + limit + " 个字符";
    return (issue.inclusive ? (small ? "不能小于 " : "不能大于 ") : (small ? "要大于 " : "要小于 ")) + limit;
  }
  if (issue.code === "invalid_string" && issue.validation === "uuid") return "应为 UUID";
  // Messages written for this app are in Chinese. The library's own English text can repeat what was sent.
  return /\p{Script=Han}/u.test(issue.message) ? issue.message : "格式不对";
}

const otherAction = (issue: z.ZodIssue) => issue.path.length === 0 && issue.code === "unrecognized_keys" && issue.keys.includes("action") ||
  issue.path.length === 1 && issue.path[0] === "action" && issue.code === "invalid_literal";

/** One branch of a union is usually the intended one: the one for the action that was sent, or else the one with the fewest problems. */
const issuesOf = (error: z.ZodError): z.ZodIssue[] => error.issues.flatMap((issue) => {
  if (issue.code !== "invalid_union") return [issue];
  const all = issue.unionErrors.map(issuesOf);
  const intended = all.filter((branch) => !branch.some(otherAction));
  const branches = intended.length ? intended : all;
  return branches.reduce((best, next) => next.length < best.length ? next : best);
});

/**
 * Tells a connected agent which fields to correct. Names the field and the allowed values or limits, never the value that
 * was sent.
 */
export function agentInputProblem(error: z.ZodError) {
  const lines = [...new Set(issuesOf(error).map((issue) => {
    const field = place(issue.path);
    const text = field === "profileRef" ? "请使用 get_spotter_agent_profile 返回的账号标识" : reason(issue).replace(/[。；]$/, "");
    return field ? field + "：" + text : text;
  }))];
  const shown = lines.slice(0, 5);
  return "请修改后重试：" + shown.join("；") + (lines.length > shown.length ? "；另有 " + (lines.length - shown.length) + " 处" : "") + "。";
}
