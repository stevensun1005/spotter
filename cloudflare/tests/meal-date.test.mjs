import assert from "node:assert/strict";
import { test } from "node:test";
import "./support/app.mjs";

const { photoMealDate } = await import("@/features/nutrition/meal-date");
const today = "2026-12-25";

test("a meal photo goes to the day named with it, and an unclear or future day is asked about", () => {
  assert.equal(photoMealDate(["昨天的晚饭"], today), "2026-12-24");
  assert.equal(photoMealDate(["前天中午吃的牛肉面"], today), "2026-12-23");
  assert.equal(photoMealDate(["今天的早餐"], today), today);
  assert.equal(photoMealDate(["半碗米饭", "这是昨晚吃的"], today), "2026-12-24");
  assert.equal(photoMealDate(["今天的，不是昨天", "昨天的晚饭"], today), photoMealDate(["今天的，不是昨天"], today));
  assert.equal(photoMealDate(["一碗牛肉面", ""], today), undefined);
  assert.equal(photoMealDate(["昨天剩的披萨"], today), undefined);
  assert.equal(photoMealDate(["前几天的晚饭"], today), "unclear");
  assert.equal(photoMealDate(["明天的早餐"], today), "unclear");
});
