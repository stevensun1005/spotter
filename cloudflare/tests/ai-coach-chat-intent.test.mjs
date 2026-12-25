import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  const local = specifier.startsWith("@/") ? new URL(specifier.slice(2) + ".ts", root)
    : specifier.startsWith(".") && context.parentURL?.endsWith(".ts") ? new URL(specifier + ".ts", context.parentURL) : undefined;
  return next(local && existsSync(local) ? local.href : specifier, context);
} });
const { asksForTrainingPlan, asksToLogMeal, reportsEatenMeal, separateMeals, statedMealType } = await import("../features/ai-coach/chat-intent.ts");

test("Chinese training plan requests enter the conversation drafting flow", () => {
  for (const message of [
    "生成计划",
    "我今天想练上半身，只有30分钟",
    "帮我排30分钟的上半身",
    "我要排个训练计划",
    "帮我做个每周三练的增肌计划",
    "给我生成一个 4 周增肌计划，不要饮食",
    "我想排个四周计划",
    "能不能帮忙做一个训练计划",
    "你可以生成我的训练计划吗",
    "给我安排下周训练",
    "帮我把下周的训练排一下",
    "教练，能帮我定制一个健身方案吗？",
    "我想要一份适合初学者的力量训练计划",
    "给我一份增肌训练计划",
    "帮我做一份不需要器械的训练计划",
    "我每周可以练三天。请帮我排个训练计划！",
    "不要给我写饮食计划，帮我制定下周的训练计划",
    "帮我排一个新计划",
    "重新排一个计划",
    "再帮我安排一份新的训练计划",
  ]) assert.equal(asksForTrainingPlan(message), true, message);
});

test("English training plan requests enter the conversation drafting flow", () => {
  for (const message of [
    "Please create a workout plan.",
    "Can you make me a 4-week lifting plan?",
    "I'd like a beginner gym routine.",
    "I want you to put together a strength training program.",
    "I want you to help me plan my workouts.",
    "Could you plan my workouts for next week?",
    "Help me come up with a training plan.",
  ]) assert.equal(asksForTrainingPlan(message), true, message);
});

test("questions, negation, critiques and unrelated plans stay in free chat", () => {
  for (const message of [
    "怎么安排两天训练？",
    "训练计划需要热身吗？",
    "我想了解怎么生成训练计划",
    "帮我看看这个训练计划怎么样",
    "我想优化一下现有的训练计划",
    "我要看看现有的训练计划",
    "帮我把训练计划排一下顺序",
    "我想分享一个训练计划",
    "我想让你帮我看看训练计划",
    "生成一个训练计划的分析",
    "一份适合初学者的训练计划",
    "先不用生成计划，讲讲组间休息",
    "重新排了训练计划",
    "别给我做训练计划",
    "帮我做个增肌饮食计划",
    "帮我制定学习计划",
    "帮我做个钢琴练习计划",
    "先练胸还是先练背？",
    "How can I make a training plan?",
    "Could you explain how to build a training plan?",
    "I want to know how to create a workout plan.",
    "Can you review my workout plan?",
    "Write a review of a training plan.",
    "Please don't make a workout plan.",
    "I'd like not to make a workout plan.",
    "Make me a meal plan for gym days.",
    "I did that workout yesterday.",
  ]) assert.equal(asksForTrainingPlan(message), false, message);
});

test("a meal named only as a time of day is not a meal report", () => {
  for (const message of ["吃了晚饭再去健身房", "吃了饭才有时间", "我吃了午饭就练", "吃了晚饭还有两小时才练", "吃了晚饭再练一小时", "吃了晚饭有点撑"]) assert.equal(reportsEatenMeal(message), false, message);
  for (const message of ["吃了晚饭，牛肉面一碗", "吃了饭团", "吃了晚饭后又吃了一个苹果", "刚吃了早饭还有一杯豆浆", "吃了晚饭再来一碗汤", "晚上吃了牛肉面"]) assert.equal(reportsEatenMeal(message), true, message);
});

test("a meal can be logged for any stated day", () => {
  for (const message of ["记昨天的早餐：两个鸡蛋", "记前天的晚饭：火锅", "记大前天的晚饭：火锅", "记3天前的午饭：牛肉面", "记周三的晚饭：火锅", "记12月24日的晚饭：火锅", "记24号的晚饭：火锅", "周三晚饭吃了火锅，记一下"]) {
    assert.equal(asksToLogMeal(message), true, message);
  }
});

test("a dish made from leftovers keeps the meal it was eaten at", () => {
  assert.equal(statedMealType("晚饭吃了午饭剩下的鸡肉"), "晚餐");
  assert.equal(statedMealType("午饭吃了早餐没吃完的面包"), "午餐");
  assert.equal(statedMealType("不对，是午饭"), "午餐");
  assert.equal(statedMealType("晚饭剩了一半"), "晚餐");
});

test("several meals in one message are noticed", () => {
  const meals = (text) => [...separateMeals(text)];
  assert.deepEqual(meals("早餐吃了鸡蛋，午饭吃了牛肉面"), ["早餐", "午餐"]);
  assert.deepEqual(meals("记饮食：早饭两个鸡蛋；晚饭一碗米饭"), ["晚餐"]);
  assert.deepEqual(meals("早饭：两个鸡蛋；晚饭：一碗米饭"), ["早餐", "晚餐"]);
  for (const text of ["晚饭吃了午饭剩下的鸡肉", "晚饭吃了牛肉饭，还有一杯豆浆", "不对，早餐吃了鸡蛋，不是午饭吃的", "午餐肉两片，早餐吃的"]) {
    assert.ok(separateMeals(text).size < 2, text);
  }
});
