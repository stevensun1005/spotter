import type { ZodIssue } from "zod";
import type { Plan } from "./model";

const moveFields: Record<string, string> = {
  name: "名称", block: "组别", station: "器械站", cue: "备注", tempo: "节奏", sets: "组数（1–30）", reps: "次数", weight: "重量", seconds: "秒数",
  restSeconds: "组间休息（最多 600 秒）", repsMax: "次数上限", targetRpe: "目标 RPE（1–10，可用半分）", loadPercent: "1RM 百分比和参考重量",
};
const planFields: Record<string, string> = {
  title: "请填写名称，最多 100 字。", date: "请检查日期。", video: "跟练链接只支持 https 开头的 YouTube 或 B 站视频链接。",
  minutes: "预计时长要在 0 到 720 分钟之间。", defaultRestSeconds: "默认休息要在 0 到 600 秒之间。", exercises: "一份计划最多 30 个动作。",
};

/** Says which field stops a plan from being saved. The moves without a name are left out before the check, so the numbers count the others. */
export function planProblem(plan: Plan, issues: readonly ZodIssue[]) {
  const [issue] = issues;
  if (!issue) return "请检查计划内容。";
  const [field, index, part] = issue.path;
  if (field === "exercises" && typeof index === "number") {
    const name = plan.exercises.filter((item) => item.name.trim())[index]?.name.trim() ?? "动作 " + (index + 1);
    // The upper count is checked together with the count, so it has no field of its own.
    return `请检查「${name}」的${moveFields[String(part)] ?? (issue.message.includes("。") ? "重量：" + issue.message.replace(/。$/, "") : "次数和次数上限")}。`;
  }
  return field === undefined ? issue.message : planFields[String(field)] ?? "请检查计划内容。";
}

/** People paste a title together with the link, and older links start with http. */
export function pastedVideoLink(text: string) {
  const value = text.trim();
  const link = /https?:\/\/[^\s"'<>，。；】」）]+/iu.exec(value)?.[0] ?? value;
  return link.replace(/^http:\/\/(?=(?:[\w-]+\.)?(?:youtube\.com|bilibili\.com|youtu\.be|b23\.tv)(?:\/|$))/i, "https://");
}
