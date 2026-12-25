import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const typescript = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(typescript)) return next(typescript.href, context);
  }
  return next(specifier, context);
} });
const { weightDialogue } = await import("../features/ai-coach/weight-dialogue.ts");

test("confirmed weight logging is deterministic and converts stated units", () => {
  assert.equal(weightDialogue("记体重").kind, "ask");
  assert.deepEqual(weightDialogue("80.5", weightDialogue("记体重")), { kind: "record", kg: 80.5 });
  assert.deepEqual(weightDialogue("８０．５ｋｇ", true), { kind: "record", kg: 80.5 });
  assert.deepEqual(weightDialogue("80.5 kg", true), { kind: "record", kg: 80.5 });
  assert.deepEqual(weightDialogue("180磅", true), { kind: "record", kg: 81.65 });
  assert.deepEqual(weightDialogue("150斤", true), { kind: "record", kg: 75 });
  assert.deepEqual(weightDialogue("帮我把今天的体重记录为 80.5 公斤"), { kind: "record", kg: 80.5, dayOffset: 0 });
  assert.deepEqual(weightDialogue("Please log my weight of 180 pounds"), { kind: "record", kg: 81.65 });
});

test("prior date context survives a follow-up and unsupported dates are clarified", () => {
  const { date, dayOffset } = weightDialogue("记录昨天的体重");
  assert.equal(dayOffset, -1);
  assert.deepEqual(weightDialogue("80.5kg", weightDialogue("记录昨天的体重")), { kind: "record", kg: 80.5, dayOffset: -1 });
  assert.deepEqual(weightDialogue("80.5kg", { ...(date ? { date } : {}), dayOffset }), { kind: "record", kg: 80.5, dayOffset: -1 });
  assert.deepEqual(weightDialogue("记一下 2026-11-23 体重 80.5kg"), { kind: "record", kg: 80.5, date: "2026-11-23" });
  assert.equal(weightDialogue("记一下上周体重80.5kg").dateRequired, true);
  assert.equal(weightDialogue("80.5kg", { dateRequired: true }).dateRequired, true);
  assert.equal(weightDialogue("记体重 2026-02-30 80.5kg").dateRequired, true);
  assert.deepEqual(weightDialogue("2026-11-23 80.5kg", { dateRequired: true }), { kind: "record", kg: 80.5, date: "2026-11-23" });
});

test("ambiguous, unrelated and cancelled replies do not log weight", () => {
  for (const ambiguous of ["80", "80.5g", "80台斤", "80-82kg", "大约80kg", "80kg或81kg", "-80kg", "900kg"]) {
    assert.equal(weightDialogue(ambiguous, true).kind, "ask", ambiguous);
  }
  assert.deepEqual(weightDialogue("我的体重记录是80.5kg"), { kind: "pass", clearPending: false });
  assert.deepEqual(weightDialogue("我体重是80.5kg"), { kind: "pass", clearPending: false });
  assert.deepEqual(weightDialogue("帮我生成明天的训练计划", true), { kind: "pass", clearPending: true });
  assert.deepEqual(weightDialogue("我想减到目标体重 75kg", true), { kind: "pass", clearPending: true });
  assert.deepEqual(weightDialogue("卧推80kg", true), { kind: "pass", clearPending: true });
  assert.deepEqual(weightDialogue("如何记录体重"), { kind: "pass", clearPending: false });
  assert.equal(weightDialogue("算了", true).kind, "cancel");
  assert.equal(weightDialogue("不要记录体重 80kg").kind, "cancel");
  assert.equal(weightDialogue("帮我记女朋友的体重60kg").kind, "cancel");
  assert.equal(weightDialogue("record Alice's weight 170 lb").kind, "cancel");
  assert.equal(weightDialogue("帮小王记体重 75 kg").kind, "cancel");
  assert.deepEqual(weightDialogue("record today's weight 170 lb"), { kind: "record", kg: 77.11, dayOffset: 0 });
});

test("comparing with another day does not move the measurement", () => {
  const recorded = (text) => weightDialogue(text);
  for (const text of ["记体重80kg，比昨天轻了", "记录体重 80kg，跟上周一样", "记体重80kg，比上次轻"]) {
    assert.deepEqual(recorded(text), { kind: "record", kg: 80 }, text);
  }
  assert.deepEqual(recorded("记昨天的体重80kg"), { kind: "record", kg: 80, dayOffset: -1 });
  assert.deepEqual(recorded("记大前天的体重80kg"), { kind: "record", kg: 80, dayOffset: -3 });
  assert.deepEqual(recorded("记3天前的体重80kg"), { kind: "record", kg: 80, dayOffset: -3 });
  for (const text of ["记前几天的体重80kg", "记20号的体重80kg"]) assert.notEqual(recorded(text).kind, "record", text);
});

test("the day belongs to the weighing, not to what else the message tells", () => {
  const day = (text) => { const { kind, kg, dayOffset } = weightDialogue(text); return [kind, kg, dayOffset]; };
  for (const text of ["昨晚吃了火锅，今早体重81kg，帮我记一下", "昨天吃多了，今天体重81kg，记一下", "昨天没称，今天81kg，记体重"]) {
    assert.deepEqual(day(text), ["record", 81, 0], text);
  }
  for (const text of ["记体重80kg，昨天练了腿", "记体重80kg，明天开始减脂"]) assert.deepEqual(day(text), ["record", 80, undefined], text);
  for (const text of ["记体重80kg，是昨天早上空腹称的", "记体重80kg，昨天早上起床后称的", "记体重80kg，这是昨天的数据", "记体重80kg，补昨天的",
    "帮我补记昨天的，体重80kg", "记体重80kg，昨天练完称的"]) assert.deepEqual(day(text), ["record", 80, -1], text);
  assert.equal(weightDialogue("记一下昨天和今天的体重80kg").dateRequired, true);
});

test("natural answers to the weight question are recorded, and lifts or other questions are not", () => {
  const pending = weightDialogue("记体重");
  for (const text of ["空腹80.5kg", "早上80.5", "刚称的80.5", "我80.5", "早上空腹80.5kg", "现在80.5kg", "称了一下，80.5", "体重80.5",
    "80.5kg，跑步后称的", "80.5kg，早饭吃了2个鸡蛋", "80.5kg，是不是胖了"]) {
    assert.deepEqual(weightDialogue(text, pending), { kind: "record", kg: 80.5 }, text);
  }
  for (const text of ["100kg卧推5次", "100kg 5x5", "80公斤的人每天该吃多少蛋白", "75kg是不是太重了", "晚上8点练腿"]) {
    assert.deepEqual(weightDialogue(text, pending), { kind: "pass", clearPending: true }, text);
  }
  assert.equal(weightDialogue("前天早上", { dateRequired: true }).dayOffset, -2);
  assert.equal(weightDialogue("上周三 80.5kg", { dateRequired: true }).dateRequired, true);
});

test("a named day in the calendar is used once the person's own date is known", () => {
  const day = (text, pending) => { const { kind, date, dayOffset } = weightDialogue(text, pending ?? false, "2026-12-25"); return [kind, date ?? dayOffset]; };
  for (const [text, date] of [["记体重 12月24日 72.1kg", "2026-12-24"], ["记体重 12 月 24 日 72.1kg", "2026-12-24"], ["记上周三的体重72.1kg", "2026-12-16"],
    ["记体重72.1kg，周三称的", "2026-12-23"], ["24号称的80.5kg，记体重", "2026-12-24"], ["记30号的体重80kg", "2026-11-30"]]) {
    assert.deepEqual(day(text), ["record", date], text);
  }
  assert.deepEqual(day("上周三 80.5kg", { dateRequired: true }), ["record", "2026-12-16"]);
  // The day belongs to something else.
  for (const text of ["记体重80kg，周三练腿", "记体重80kg，比上周三轻了"]) assert.deepEqual(day(text), ["record", undefined], text);
  for (const text of ["记上周的体重80kg", "记一下20号和21号的体重80kg"]) assert.deepEqual(day(text), ["ask", undefined], text);
});

test("a number without a unit is confirmed, and another person's weight is not logged", () => {
  const asked = weightDialogue("记体重72.1");
  assert.equal(asked.kind, "ask");
  assert.match(asked.message, /72\.1 是公斤吗/u);
  assert.deepEqual(weightDialogue("是", asked), { kind: "record", kg: 72.1 });
  assert.deepEqual(weightDialogue("145斤", asked), { kind: "record", kg: 72.5 });
  for (const text of ["老婆今天52kg，记体重", "我老婆今天52kg，记体重"]) assert.equal(weightDialogue(text).kind, "cancel", text);
  assert.deepEqual(weightDialogue("80kg能推几次", { assumeKg: true }), { kind: "pass", clearPending: true });
  for (const text of ["上秤72.4", "今天早上起来称的72.4", "电子秤显示72.4", "i am 72.4kg"]) assert.equal(weightDialogue(text, { assumeKg: true }).kg, 72.4, text);
});
