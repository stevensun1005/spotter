import type { MealEntry } from "@/features/library/model";

export function mealForNow(): MealEntry["meal"] {
  const hour = new Date().getHours();
  return hour < 10 ? "早餐" : hour < 14 ? "午餐" : hour < 17 ? "加餐" : "晚餐";
}
