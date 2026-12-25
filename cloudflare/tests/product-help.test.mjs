import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { registerHooks } from "node:module";
import { test } from "node:test";

const root = new URL("../", import.meta.url);
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith("@/")) return next(new URL(specifier.slice(2) + (specifier.endsWith(".json") ? "" : ".ts"), root).href, context);
  if (specifier.startsWith(".") && context.parentURL?.endsWith(".ts")) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(file)) return next(file.href, context);
  }
  return next(specifier, context);
} });
const { productHelpReply } = await import("../features/ai-coach/product-help.ts");
const { topics } = JSON.parse(readFileSync(new URL("shared/product-help.json", root), "utf8"));

function topicOf(question) {
  const reply = productHelpReply(question);
  if (!reply) return;
  return topics.find(({ title }) => reply.startsWith("「" + title + "」"))?.id ?? reply;
}

test("short how-to questions find their steps without the app's own wording", () => {
  for (const [question, topic] of [
    ["怎么加计划", "create-plan"],
    ["计划在哪加", "create-plan"],
    ["怎么删计划", "reschedule"],
    ["训练计划怎么删", "reschedule"],
    ["怎么把这个计划删了", "reschedule"],
    ["怎么删掉今天的训练计划", "reschedule"],
    ["训练计划怎么改日期", "reschedule"],
    ["怎么把训练改到明天", "reschedule"],
    ["怎么把训练计划存成模板", "personal-templates"],
    ["我的模板在哪", "personal-templates"],
    ["从哪添加官方模板？", "official-templates"],
    ["怎么开始训练", "workout"],
    ["怎么结束训练", "workout"],
    ["怎么扫条码", "meal-quick-entry"],
    ["怎么记喝水", "nutrition"],
    ["目标体重怎么改", "nutrition-goals"],
    ["组间休息在哪改", "workout-exercise-settings"],
    ["怎么加动作", "workout-exercise-settings"],
    ["怎么新建动作", "exercise-library"],
    ["怎么写心得", "workout-sets"],
    ["训练心得怎么写", "workout-sets"],
    ["怎么约下次训练", "buddy-appointments"],
    ["怎么删好友", "friend-removal"],
    ["头像怎么换", "account"],
    ["怎么恢复备份", "export"],
    ["怎么导出体重", "export"],
    ["训练提醒在哪开", "notifications"],
    ["在哪里修改昵称", "account"],
    ["自由训练在哪", "workout"],
    ["训练分享卡在哪", "workout-share"],
    ["搭子和好友的区别在哪", "friends"],
    ["打卡没有同步怎么弄", "workout"],
    ["怎么更换头像？", "account"],
    ["在哪编辑个人模板", "personal-templates"],
    ["我在哪重新看引导？", "onboarding"],
    ["哪里有官方模板", "official-templates"],
    ["哪里有动作演示", "exercise-library"],
    ["在哪注销账号", "account-session"],
    ["AI教练哪里打开", "coach"],
    ["数据导出在哪里", "export"],
    ["A1 和 A2 怎么轮换？", "workout-sets"],
    ["怎么改训练计划", "reschedule"],
    ["明天有事，训练怎么改到后天", "reschedule"],
    ["计划排错了怎么改日期", "reschedule"],
    ["怎么换动作", "workout-exercise-settings"],
    ["怎么改饮食记录", "meal-edit"],
    ["怎么删除饮食记录", "meal-edit"],
    ["怎么改餐次", "meal-edit"],
    ["怎么扫描条码", "meal-quick-entry"],
    ["怎么记夜宵", "nutrition"],
    ["怎么搜索好友", "friends"],
    ["动作怎么替换", "workout-exercise-settings"],
    ["肌群图在哪", "workout-history"],
    ["分享卡在哪", "workout-share"],
    ["claude怎么连", "external-agent"],
    ["怎么接受教练的计划", "coaching"],
    ["餐次记错了怎么改", "meal-edit"],
    ["饮食记录在哪", "nutrition"],
    ["用户名怎么改", "account"],
    ["组间休息怎么改", "workout-exercise-settings"],
  ]) {
    assert.equal(topicOf(question), topic, question);
  }
});

test("questions about training, food and the body are left for the coach", () => {
  for (const question of [
    "哪里都行，没有器械",
    "在家练，器械就一对哑铃，练哪里都行",
    "按我的训练计划，明天练哪里？",
    "今天该练哪里？看看我的训练计划",
    "这个训练计划哪里可以改进",
    "我的训练计划哪里有问题",
    "附近哪里有健身房",
    "没有杠铃怎么替换动作",
    "有氧放在哪里",
    "体重一直不掉问题出在哪",
    "体重卡在哪里",
    "有氧和力量的区别在哪",
    "超级组好在哪里",
    "怎么看待体重波动？",
    "体重怎么看才准",
    "午餐怎么样？",
    "我的训练计划怎么样",
    "蛋白粉怎么喝",
    "划船机怎么用",
    "怎么用哑铃练胸",
    "怎么加强核心",
    "卧推怎么加重",
    "怎么写训练计划",
    "我的训练计划怎么改比较好",
    "膝盖疼怎么替换动作",
    "新手怎么开始训练",
    "高碳日怎么吃",
    "加餐怎么选",
    "怎么坚持每天记录饮食",
    "怎么约束自己的饮食",
    "午餐吃了一碗牛肉面，在哪买的忘了",
    "午餐吃了入口即化的豆腐",
    "帮我改一下明天的训练计划，看哪里能加点背",
    "我膝盖不舒服，计划怎么改",
    "这周只能练两天，计划怎么改",
    "平台期了，计划怎么改",
    "体重不降怎么改饮食",
    "肩膀不舒服怎么换动作",
    "怎么把训练改成四分化",
    "停练两周后怎么重新开始训练",
    "胸背训练计划怎么轮换",
    "哪里有低卡早餐",
  ]) {
    assert.equal(topicOf(question), undefined, question);
  }
});

test("each surface gets steps for its own screens", () => {
  const question = "怎么开通知？";
  assert.match(productHelpReply(question), /网页版/u);
  assert.match(productHelpReply(question, "ios"), /iPhone App/u);
  assert.match(productHelpReply("网页上怎么开通知？", "ios"), /网页版/u);
});
