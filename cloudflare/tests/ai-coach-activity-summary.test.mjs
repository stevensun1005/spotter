import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + ".ts", root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });

const { readActivitySummary } = await import("../features/ai-coach/activity-summary.ts");
const { asksToReviseDraft, draftWindowFor } = await import("../features/ai-coach/plan-conversation.ts");
const { startSession, startFreeSession } = await import("../features/training/model.ts");
const today = "2026-11-24";
const own = "synthetic-owner";

test("plan dialogue follows the requested dates and carries the draft window through edits", () => {
  assert.deepEqual(draftWindowFor("今天在家练上半身，30分钟", today), { date: today, draftDays: 1 });
  assert.deepEqual(draftWindowFor("排 3 天居家训练", today), { date: today, draftDays: 3 });
  const fortnight = { date: today, draftDays: 14 };
  assert.deepEqual(draftWindowFor("给我安排两周训练", today), fortnight);
  assert.deepEqual(draftWindowFor("把俯卧撑换成哑铃卧推", today, fortnight), fortnight);
  assert.equal(asksToReviseDraft("把俯卧撑换成哑铃卧推"), true);
  assert.equal(asksToReviseDraft("为什么把俯卧撑换成哑铃卧推"), false);
});

test("how often, which session and how long someone paused do not set the length of a plan", () => {
  const xmas = "2026-12-25";
  const window = (text, previous, plans) => {
    const { date, draftDays } = draftWindowFor(text, xmas, previous, plans);
    return date + " +" + draftDays;
  };
  for (const [text, expected] of Object.entries({
    "帮我制定一个每周4天的训练计划": "2026-12-25 +7", "一周练四天，帮我排": "2026-12-25 +7", "Make me a 4 days a week training plan": "2026-12-25 +7",
    "从下周开始每周4天": "2026-12-28 +7", "从明天开始，每周练3次": "2026-12-26 +7", "今天有点累，帮我排下周的计划": "2026-12-28 +7",
    "练三天休一天的计划": "2026-12-25 +7", "隔两天练一次的计划": "2026-12-25 +7",
    "已经休息了10天，帮我排计划": "2026-12-25 +7", "两周没练了，帮我排个恢复计划": "2026-12-25 +7",
    "12周的增肌计划": "2026-12-25 +28", "四周增肌计划，每周四练": "2026-12-25 +28", "排 3 天居家训练": "2026-12-25 +3",
    "1月5日的训练": "2027-01-05 +1", "1月5日到11日的计划": "2027-01-05 +7", "28号和30号各练一次": "2026-12-28 +3",
    "2027-01-04 到 2027-01-10 的训练": "2027-01-04 +7", "明天的训练": "2026-12-26 +1",
  })) assert.equal(window(text), expected, text);
  const drafted = { date: xmas, draftDays: 7 };
  for (const text of ["健身房，4天", "把第3天的卧推换成俯卧撑", "改成每周3天", "把第二周的深蹲换成腿举", "把其中一次换成跑步", "减少一次"]) assert.equal(window(text, drafted), "2026-12-25 +7", text);
  assert.equal(window("缩短到3天", drafted), "2026-12-25 +3");
  assert.equal(window("延长到两周", drafted), "2026-12-25 +14");
  assert.equal(window("把30号的训练改短一点", drafted, [{ date: xmas }, { date: "2026-12-31" }]), "2026-12-25 +7");
});

function lift(date, owner = own, kind = "log", done = true) {
  const plan = { title: "合成力量训练", date, category: "力量训练", minutes: 55, shared: false, video: "",
    exercises: [{ name: "单手哑铃卧推", weight: 10, unit: "lb", reps: 8, seconds: 0, sets: 2 }] };
  const data = { ...startSession(plan, "", date), minutes: 30, note: "private synthetic note" };
  data.rows[0][0].done = done;
  return { id: `${owner}-${date}-${kind}`, updated: date, owner, kind, data };
}

test("only the current owner's completed logs contribute their actual sets, time and bilateral volume", () => {
  const cardio = startFreeSession(today, "incline");
  cardio.cardio.durationSeconds = 1_560;
  cardio.minutes = 26;
  const records = [
    lift(today), lift("2026-11-23", own, "log", false), lift(today, own, "draft"),
    lift(today, "synthetic-buddy"), lift("2026-11-25"), lift("2026-11-22"),
    { id: "cardio", owner: own, kind: "log", updated: today, data: cardio },
  ];
  const result = readActivitySummary("本周我练了多少？", today, records, own);
  const { totals, ...summary } = result;
  const { volume, ...counts } = totals;
  assert.deepEqual(summary, {
    from: "2026-11-23", to: today,
    english: false,
    reply: "2026-11-23 至 2026-11-24 的已完成训练\n2 次 · 1 天 · 56 分钟 · 1 组 · 容量 72.6 kg",
  });
  assert.deepEqual(counts, { sessions: 2, days: 1, minutes: 56, sets: 1 });
  assert.equal(Math.round(volume * 10), 726);
  assert.equal(readActivitySummary("today's workout summary", today, records, ""), undefined);
  assert.match(readActivitySummary("昨天的训练统计", today, records, own).reply, /暂无已完成/);
});

test("supports calendar boundaries, rolling days and ISO day/range without guessing unsupported dates", () => {
  const date = "2026-01-02";
  for (const [message, from, to] of [
    ["今天练了多少组", date, date], ["昨天训练多久", "2026-01-01", "2026-01-01"],
    ["上周训练统计", "2025-12-22", "2025-12-28"], ["本周训练统计", "2025-12-29", date],
    ["我要训练统计", "2025-12-29", date],
    ["本月训练统计", "2026-01-01", date], ["上个月训练了多久", "2025-12-01", "2025-12-31"],
    ["最近七天的训练统计", "2025-12-27", date], ["过去 30 天运动统计", "2025-12-04", date],
    ["How many workouts did I do in the past 30 days?", "2025-12-04", date],
    ["2025-12-30 的训练统计", "2025-12-30", "2025-12-30"],
    ["2025-12-15 到 2026-01-01 的训练统计", "2025-12-15", "2026-01-01"],
  ]) {
    const result = readActivitySummary(message, date, [], own);
    assert.deepEqual([result?.from, result?.to], [from, to], message);
  }
  for (const message of ["上上周训练统计", "上周三训练记录", "最近训练汇总", "最近 400 天训练统计",
    "2026-02-29 的训练统计", "2025-12-20 到 2025-12-10 训练汇总", "2020-01-01 到 2025-12-10 训练统计"]) {
    assert.equal(readActivitySummary(message, date, [], own), undefined, message);
  }
});

test("keeps other people's requests, advice and plan generation out of the local lookup", () => {
  for (const message of ["搭子昨天训练了多久？", "我今天训练多久才合适？", "制定本周训练计划",
    "对比一下本周和上周训练统计", "给我朋友看看本周训练统计", "How long should I train today?", "What are my partner's workout stats?"]) {
    assert.equal(readActivitySummary(message, today, [lift(today)], own), undefined, message);
  }
});

test("a question about one exercise, a muscle or another period is not answered with the totals", () => {
  const read = (message) => readActivitySummary(message, today, [lift(today)], own);
  for (const message of ["这周练了几次腿", "本月卧推练了多少组", "这周跑步练了多久", "我一共练了多少次", "近两周练了几次", "本季度训练容量", "这周平均每天练多久"]) {
    assert.match(read(message), /只能按日期汇总全部训练/, message);
  }
  assert.match(read("How many leg workouts did I do this week, legs only?"), /only total/i);
  // Advice goes to the coach.
  for (const message of ["深蹲一般练多少组", "新手一周练几次", "运动多久才有效", "我这周腿练了三次，还能练几次", "How long is a good workout?"]) {
    assert.equal(read(message), undefined, message);
  }
  assert.deepEqual([read("这周一共练了几次").from, read("这周一共练了几次").to], ["2026-11-23", today]);
});

test("a day or week that is named counts, also with 一共, 近一周 or a polite request", () => {
  const range = (message) => { const reply = readActivitySummary(message, today, [], own); return typeof reply === "object" ? reply.from + ".." + reply.to : reply; };
  for (const [message, expected] of [
    ["今天一共练了多久", "2026-11-24..2026-11-24"], ["training summary for today so far", "2026-11-24..2026-11-24"],
    ["这一周练了几次", "2026-11-23..2026-11-24"], ["近一周练了几次", "2026-11-18..2026-11-24"], ["最近一个月训练了多久", "2026-10-26..2026-11-24"],
    ["可以帮我总结这周的训练吗", "2026-11-23..2026-11-24"], ["我需要本周训练统计", "2026-11-23..2026-11-24"],
  ]) assert.equal(range(message), expected, message);
  assert.match(range("到今天一共练了几次"), /只能按日期汇总/);
  for (const message of ["今天可以练多久", "本周还可以练几次", "这周需要练几次"]) assert.equal(range(message), undefined, message);
});

test("draft changes and lengths are read in everyday words", () => {
  for (const text of ["把周三的训练挪到周四", "周三挪到周四", "深蹲去掉", "再轻一点", "卧推换成哑铃"]) assert.equal(asksToReviseDraft(text), true, text);
  for (const text of ["我昨天把深蹲改成了腿举", "昨天深蹲换成腿举了", "不要挪到周四", "为什么深蹲去掉"]) assert.equal(asksToReviseDraft(text), false, text);
  const days = (text, previous) => draftWindowFor(text, "2026-12-25", previous).draftDays;
  assert.deepEqual(["帮我制定一个月的训练计划", "五周训练计划", "十二周训练计划", "两周的计划", "停练了三个月，帮我排个计划", "一周练四天的计划"].map((text) => days(text)), [28, 28, 28, 14, 7, 7]);
  const week = { date: "2026-12-25", draftDays: 7 };
  assert.deepEqual(["安排10天", "改成10天", "改成4天", "延长到14天", "10天前拉伤了，轻一点"].map((text) => days(text, week)), [10, 10, 7, 14, 7]);
  // The time until or since something else is not the length of the plan.
  assert.deepEqual(["还有八周比赛，帮我安排明天训练", "停练一个月后的恢复计划", "十周后比赛，帮我安排下周训练"].map((text) => days(text)), [1, 7, 7]);
  assert.deepEqual(["我10天后要出差", "还有20天比赛", "我受伤12天了"].map((text) => days(text, week)), [7, 7, 7]);
  // A meal or a setting is not the draft.
  for (const text of ["牛奶换成豆浆", "早餐里的麦片去掉", "昵称改成小林", "单位改成lb"]) assert.equal(asksToReviseDraft(text), false, text);
  assert.equal(asksToReviseDraft("鸡蛋去掉", true), false);
});
