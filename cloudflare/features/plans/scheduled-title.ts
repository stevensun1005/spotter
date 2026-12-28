import type { Plan } from "./model";

export function planDisplayTitle(plan: Plan) {
  return plan.week !== undefined && plan.day !== undefined
    ? plan.title.replace(/^W\d{2} D\d\s*·\s*/, "")
    : plan.title;
}

export function planWeekDay(plan: Plan) {
  const week = plan.week === undefined ? "" : "第 " + plan.week + " 周";
  // In a training cycle the number is the day of the week it falls on, not the third session.
  const day = plan.day === undefined ? "" : "第 " + plan.day + (plan.programId ? " 天" : " 练");
  return [week, day].filter(Boolean).join(" · ");
}
