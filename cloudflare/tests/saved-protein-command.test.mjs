import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  const base = specifier.startsWith("@/") ? new URL(specifier.slice(2), root) : specifier.startsWith(".") ? new URL(specifier, context.parentURL) : undefined;
  if (base && existsSync(new URL(base.href + ".ts"))) return next(base.href + ".ts", context);
  return next(specifier, context);
} });
const { answersProteinQuestion, interpretSavedProtein, isSavedProteinCommand, reportsOtherFood, savedProteinCommand } = await import("../features/nutrition/saved-protein-command.ts");
const { monthDay, spokenDay, spokenDays, spokenNumber } = await import("../shared/spoken.ts");

const product = { id: "p", name: "合成乳清", scoopGrams: 30, cupMl: 300, powder: { calories: 380, protein: 80, carbs: 10, fat: 2 } };
const today = "2026-12-25";
const read = (text, day = today) => interpretSavedProtein(text, day, product);
const cups = (text, day) => { const recipe = read(text, day); return typeof recipe === "string" ? recipe : Object.fromEntries(recipe.servings.map(({ day, cups }) => [day, cups])); };

test("spoken numbers and dates without a year", () => {
  for (const [text, value] of [["30", 30], ["三十", 30], ["二十五", 25], ["十", 10], ["十二", 12], ["两百五十", 250], ["一百二十", 120], ["一百零五", 105], ["一百五", 150], ["半", 0.5], ["两", 2]]) {
    assert.equal(spokenNumber(text), value, text);
  }
  assert.equal(monthDay(12, 31, "2027-01-02"), "2026-12-31");
  assert.equal(monthDay(12, 26, "2026-12-25"), "2026-12-26");
  assert.equal(monthDay(1, 5, "2027-01-02"), "2027-01-05");
  assert.equal(monthDay(11, 3, "2026-12-25"), "2026-11-03");
});

test("spoken days", () => {
  const read = (text, day = today) => [...text.matchAll(spokenDays)].map((match) => spokenDay(match, day));
  // 2026-12-25 is a Friday.
  for (const [text, date] of [["大前天", "2026-12-22"], ["前天", "2026-12-23"], ["昨晚", "2026-12-24"], ["今早", today], ["三天前", "2026-12-22"], ["10天前", "2026-12-15"],
    ["周五", today], ["周三", "2026-12-23"], ["周日", "2026-12-20"], ["上周五", "2026-12-18"], ["上周日", "2026-12-20"], ["上个星期一", "2026-12-14"], ["这周日", "2026-12-27"],
    ["24号", "2026-12-24"], ["24号下班", "2026-12-24"], ["记24号蛋白粉", "2026-12-24"], ["二十四号两杯", "2026-12-24"], ["30号", "2026-11-30"], ["12月24日", "2026-12-24"], ["十二月二十四日", "2026-12-24"], ["2026年12月1日", "2026-12-01"], ["2026-12-01", "2026-12-01"],
    ["漏了24号的蛋白粉，帮我补记一杯", "2026-12-24"], ["补记一杯24号的蛋白粉", "2026-12-24"], ["补记一份24号的午饭", "2026-12-24"], ["喝了2号的蛋白粉", "2026-12-02"]]) {
    assert.deepEqual(read(text), [date], text);
  }
  for (const text of ["每周三", "下周五", "上上周五", "睡前", "日常", "一周三次", "周六福", "2号套餐", "1号蛋白粉", "喝了1号", "喝了一杯1号蛋白粉", "买了2号", "一日三餐",
    "1号店", "3号线", "95号汽油", "连续3日", "第2日", "三周一次"]) assert.deepEqual(read(text), [], text);
  for (const [text, dates] of [["22号和23号各一杯", ["2026-12-22", "2026-12-23"]], ["22号23号都喝了", ["2026-12-22", "2026-12-23"]],
    ["周一周三各一杯", ["2026-12-21", "2026-12-23"]], ["上周一和周三", ["2026-12-14", "2026-12-16"]], ["上周一、周三和周五", ["2026-12-14", "2026-12-16", "2026-12-18"]],
    // The Monday after last Sunday is this week.
    ["上周日和周一", ["2026-12-20", "2026-12-21"]], ["上周五、周六和周一", ["2026-12-18", "2026-12-19", "2026-12-21"]]]) assert.deepEqual(read(text), dates, text);
  assert.deepEqual(read("去年12月31日", "2027-01-02"), ["2026-12-31"]);
  assert.deepEqual(read("31号", "2027-01-02"), ["2026-12-31"]);
});

test("only a shake that was drunk or asked to be logged is a command", () => {
  for (const text of ["我喝了蛋白粉", "昨天和今天我喝了蛋白粉，各一杯", "记一杯蛋白粉", "记蛋白粉", "帮我加一杯蛋白粉", "再加一杯蛋白粉", "帮我记录昨天的乳清",
    "昨天忘记记蛋白粉了，帮我补上", "刚喝完一勺 whey", "我又喝了一杯蛋白粉", "和朋友喝了一杯蛋白粉",
    "今天还是喝了一杯蛋白粉", "喝了一杯教练推荐的蛋白粉", "上完教练课喝了一杯蛋白粉", "练完什么都没吃，喝了一杯蛋白粉", "记得帮我记一杯蛋白粉",
    "忘记喝晚上那杯了，早上喝了一杯蛋白粉"]) assert.equal(isSavedProteinCommand(text), true, text);
  for (const text of ["蛋白粉加牛奶好还是加水好", "我忘记喝蛋白粉了", "喝了蛋白粉肚子胀怎么办", "喝了蛋白粉多久可以吃饭", "记得喝蛋白粉", "推荐一款蛋白粉",
    "她喝了蛋白粉", "我女朋友今天喝了蛋白粉", "要不要喝蛋白粉", "准备喝了蛋白粉再练", "帮我把蛋白粉入库", "蛋白粉和增肌粉什么区别", "喝了一杯牛奶"]) {
    assert.equal(isSavedProteinCommand(text), false, text);
  }
});

test("Chinese amounts are read in full", () => {
  assert.equal(read("喝了三十克蛋白粉").powderGrams, 30);
  assert.equal(read("喝了二十五克蛋白粉").powderGrams, 25);
  assert.equal(read("喝了蛋白粉，两勺半").powderGrams, 75);
  assert.equal(read("喝了一杯蛋白粉，两百五十毫升水").liquidMl, 250);
  assert.equal(read("喝了一杯蛋白粉，加一杯半脱脂的水").servings[0].cups, 1);
  assert.equal(read("喝了 40g 蛋白粉").powderGrams, 40);
});

test("cups are counted per day", () => {
  assert.deepEqual(cups("喝了一杯半蛋白粉"), { [today]: 1.5 });
  assert.deepEqual(cups("今天早上和晚上各喝了一杯蛋白粉"), { [today]: 2 });
  assert.deepEqual(cups("今早和晚上各喝了一杯蛋白粉"), { [today]: 2 });
  assert.deepEqual(cups("今天早上喝了一杯蛋白粉，晚上又喝了一杯"), { [today]: 2 });
  assert.deepEqual(cups("今天早上喝了一杯蛋白粉，今天晚上又喝了一杯"), { [today]: 2 });
  assert.deepEqual(cups("喝了一杯蛋白粉，再加一杯水"), { [today]: 1 });
  assert.deepEqual(cups("昨天和今天各喝了一杯半蛋白粉"), { "2026-12-24": 1.5, [today]: 1.5 });
  assert.deepEqual(cups("昨天两杯，今天一杯蛋白粉"), { "2026-12-24": 2, [today]: 1 });
  assert.deepEqual(cups("我喝了两杯蛋白粉，昨天"), { "2026-12-24": 2 });
  assert.deepEqual(cups("昨天喝了蛋白粉，今天也喝了"), { "2026-12-24": 1, [today]: 1 });
  assert.deepEqual(cups("昨天喝了一杯1号蛋白粉"), { "2026-12-24": 1 });
  assert.deepEqual(cups("三天前开封的蛋白粉，今天喝了一杯"), { [today]: 1 });
  assert.deepEqual(cups("昨天忘记喝蛋白粉，今天喝了两杯"), { [today]: 2 });
  assert.deepEqual(cups("昨天忘记记蛋白粉了，帮我补上"), { "2026-12-24": 1 });
  assert.deepEqual(cups("把蛋白粉加入仓库，帮我补记昨天喝了两杯，今天喝了一杯蛋白粉"), { "2026-12-24": 2, [today]: 1 });
});

test("another drink in the same message is not a shake", () => {
  for (const text of ["训练前喝了一杯咖啡，训练后喝了一杯蛋白粉", "喝了一杯蛋白粉，又喝了一杯咖啡", "喝了一杯蛋白粉，还喝了两杯可乐", "早上喝了两杯咖啡，练后喝了一杯蛋白粉"]) {
    assert.deepEqual(cups(text), { [today]: 1 }, text);
  }
  assert.deepEqual(cups("喝了两杯咖啡味蛋白粉"), { [today]: 2 });
  assert.deepEqual(cups("今天喝了三杯奶昔，蛋白粉的"), { [today]: 3 });
  assert.deepEqual(cups("早上喝了一杯蛋白粉，中午喝了一杯咖啡，晚上又喝了一杯"), { [today]: 2 });
});

test("a clear report after a refused one is recorded, on its own", () => {
  assert.equal(savedProteinCommand("要不要喝蛋白粉，喝了一杯蛋白粉"), "喝了一杯蛋白粉");
  assert.equal(savedProteinCommand("喝了一杯蛋白粉"), "喝了一杯蛋白粉");
  for (const text of ["她喝了蛋白粉，好", "别记蛋白粉，喝了一杯蛋白粉", "要不要喝蛋白粉，昨天", "我朋友喝了蛋白粉吗，喝了蛋白粉",
    // Installed iPhones send a note about the warehouse with its product. The server then reads all of it, with every day in it.
    "把蛋白粉加入仓库，帮我补记昨天喝了两杯，今天喝了一杯蛋白粉"]) assert.equal(savedProteinCommand(text), undefined, text);
});

test("days are read or asked for, and an answer ends the question", () => {
  assert.deepEqual(cups("大前天喝了一杯蛋白粉"), { "2026-12-22": 1 });
  assert.deepEqual(cups("昨晚喝了一杯蛋白粉"), { "2026-12-24": 1 });
  assert.deepEqual(cups("三天前喝了一杯蛋白粉"), { "2026-12-22": 1 });
  assert.deepEqual(cups("十二月二十四日喝了一杯蛋白粉"), { "2026-12-24": 1 });
  assert.deepEqual(cups("12月31日喝了一杯蛋白粉", "2027-01-02"), { "2026-12-31": 1 });
  assert.deepEqual(cups("上周五喝了一杯蛋白粉"), { "2026-12-18": 1 });
  assert.deepEqual(cups("24号喝了一杯蛋白粉"), { "2026-12-24": 1 });
  assert.match(cups("前几天喝了一杯蛋白粉"), /日期/);
  assert.match(cups("上周喝了一杯蛋白粉"), /日期/);
  assert.match(cups("12月26日喝了一杯蛋白粉"), /已过去/);
  assert.deepEqual(cups("上周喝了两杯蛋白粉，2026-12-18"), { "2026-12-18": 2 });
  assert.deepEqual(cups("前几天喝了一杯蛋白粉，12月18日"), { "2026-12-18": 1 });
  for (const answer of ["昨天", "昨天喝的", "昨天的", "昨天晚上", "昨天下午喝的", "昨天吧", "是昨天。"])
    assert.deepEqual(cups("前几天喝了两杯蛋白粉，" + answer), { "2026-12-24": 2 }, answer);
});

test("only details of the shake continue an unfinished record", () => {
  for (const text of ["昨天", "2%牛奶", "全脂", "两杯", "30g", "加水", "2026-12-18"]) assert.equal(answersProteinQuestion(text), true, text);
  for (const text of ["帮我制定训练计划", "那我今天练什么好", "牛奶多少热量？"]) assert.equal(answersProteinQuestion(text), false, text);
});

test("a message about a whole meal is told apart from one about the shake alone", () => {
  for (const text of ["早餐吃了两个鸡蛋，喝了一杯蛋白粉", "喝了一杯蛋白粉，还吃了一根香蕉", "午饭是鸡胸饭，喝了一杯蛋白粉", "晚餐：牛排，喝了蛋白粉",
    "喝了一杯蛋白粉和两个鸡蛋", "喝了一杯蛋白粉加一根香蕉", "喝了一杯 Whey，还有3片吐司"])
    assert.equal(reportsOtherFood(text), true, text);
  for (const text of ["喝了一杯蛋白粉", "吃完晚饭喝了一杯蛋白粉", "刚吃了饭，喝了一杯蛋白粉", "吃过早餐后喝了一杯蛋白粉", "没吃早餐，喝了一杯蛋白粉",
    "没吃过东西，喝了一杯蛋白粉", "早餐吃过了，记一杯蛋白粉", "晚饭有点晚，喝了一杯蛋白粉", "早餐喝了一杯蛋白粉", "练后喝了两杯蛋白粉",
    "喝了一杯蛋白粉和牛奶", "喝了一杯蛋白粉，两个小时后再练", "喝了一杯蛋白粉，30克粉"]) assert.equal(reportsOtherFood(text), false, text);
});

test("a short answer names the milk, and 早晚各一杯 is two cups", () => {
  const asked = "喝了一杯牛奶冲的蛋白粉";
  assert.match(read(asked), /哪种牛奶/);
  const milk = (answer) => read(asked + "，" + answer).mixer?.name;
  const [low, whole] = [read("喝了一杯2%牛奶冲的蛋白粉").mixer.name, read("喝了一杯全脂牛奶冲的蛋白粉").mixer.name];
  for (const answer of ["2%", "2%的", "按2%记", "用的2%", "低脂", "低脂的"]) assert.equal(milk(answer), low, answer);
  for (const answer of ["全脂", "全脂的"]) assert.equal(milk(answer), whole, answer);
  // Here 全脂 is the powder.
  assert.match(read("喝了一杯牛奶冲的全脂蛋白粉"), /哪种牛奶/);
  assert.deepEqual(cups("早晚各喝了一杯蛋白粉"), { [today]: 2 });
  assert.deepEqual(cups("早中晚各一杯蛋白粉，都喝了"), { [today]: 3 });
  assert.deepEqual(cups("早晚饭之间喝了一杯蛋白粉"), { [today]: 1 });
});

test("undoing, correcting or buying more is not another shake", () => {
  for (const text of ["撤销刚才记的蛋白粉", "取消蛋白粉记录", "查看蛋白粉记录", "不想记蛋白粉", "蛋白粉先不记", "蛋白粉喝完了，要买新的", "刚才的蛋白粉记错了，是两勺", "喝完一桶蛋白粉了"]) {
    assert.equal(isSavedProteinCommand(text), false, text);
  }
  for (const text of ["今天的蛋白粉喝完了", "练后蛋白粉喝完了", "刚把蛋白粉喝完了", "蛋白粉喝完了，帮我记一下", "喝了教练推荐的蛋白粉一杯", "喝了一周前买的蛋白粉"]) {
    assert.equal(isSavedProteinCommand(text), true, text);
  }
});

test("a habit or an old record is not one shake today", () => {
  for (const text of ["这周每天都喝了蛋白粉", "每次练完都喝了蛋白粉", "我以前喝了很多蛋白粉", "刚才记录的蛋白粉不对"]) assert.equal(isSavedProteinCommand(text), false, text);
  for (const text of ["喝了三个月蛋白粉，肌肉没怎么长", "昨天没怎么喝蛋白粉，今天喝了两杯", "取消刚才喝了的蛋白粉"]) assert.equal(isSavedProteinCommand(text), false, text);
  for (const text of ["像平时一样喝了一杯蛋白粉", "今天取消训练，喝了一杯蛋白粉", "每天的蛋白粉喝了", "今天没怎么吃东西，喝了一杯蛋白粉"]) assert.equal(isSavedProteinCommand(text), true, text);
  for (const text of ["这周第一次喝了蛋白粉", "每天都喝蛋白粉，刚喝了一杯", "上周三喝了一杯蛋白粉", "最近没怎么练，今天喝了一杯蛋白粉", "训练以前喝了一杯蛋白粉"]) {
    assert.equal(isSavedProteinCommand(text), true, text);
  }
});
