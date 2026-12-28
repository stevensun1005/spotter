import { dateSchema } from "@/shared/dates";
import { futureDay, spokenDay, spokenDays, spokenNumber, spokenNumeral, vagueDay } from "@/shared/spoken";
import { maxFoodGrams } from "./limits";
import type { ProteinProduct } from "@/features/training/protein";
import { milkFor } from "@/features/ai-coach/protein-photo-workflow";

const amount = "(" + spokenNumeral + ")";
// 半 after the unit adds half of it: 一杯半. 一杯半脱脂牛奶 is one cup of semi-skimmed milk.
const cups = new RegExp(amount + "\\s*(?:大|小|满)?杯(半(?!脱))?", "gu");
const scoops = new RegExp(amount + "\\s*(?:大|小|满|平)?勺(半(?!脱))?", "u");
const grams = new RegExp(amount + "\\s*(?:克|g)(?!(?:[a-z]|\\s*(?:的)?(?:牛奶|牛乳|水)))", "iu");
const milliliters = new RegExp(amount + "\\s*(?:m\\s*l|毫升)", "iu");
const each = /各|每次|都/u;
const timesOfDay = /早上|早晨|今早|上午|中午|下午|傍晚|晚上|今晚|昨晚|前晚|睡前|(?:训)?练前|(?:训)?练后|运动前|运动后/gu;
const noLogging = /[?？]|(?:要不要|是否|还是(?!(?:又|再|照常|照样)?喝[了完])|哪[个款种]|(?<!没[吃喝练做])什么(?![都也])|为啥|(?<!没)怎么|没怎么(?!吃|睡|练|动|运动|锻炼|休息)|多久|推荐(?!的)|能不能|可不可以|会不会|会胖|是不是|有没有|该不该|几杯|多少|可以吗|好吗|吗$|(?:打算|准备|想要?)喝|没喝|没有喝|不喝|忘[记了]喝(?![^,，。;；]*[,，。;；].*喝[了完])|记得(?!(?:[帮给替]我)?[记加录])|别记|不要记|不用记|已经记|喝过了吗)/u;
const otherPeople = /(?<![和跟与同])(?:他|她|朋友|同事|教练|老婆|老公|对象|搭子|室友|妈妈?|爸爸?|孩子|儿子|女儿)[^,，。;；我的课]{0,6}喝/u;
const unclearDay = (text: string) => vagueDay.test(text) || futureDay.test(text);
const drank = /喝(?:了|完)|刚喝|饮用/u;
const logs = new RegExp("(?<![忘日笔标])记(?!得|住|忆|性|者|录?的)|录(?!像|音|取|制|的)|(?:帮我|给我|再|多)\\s*加|(?<!增)加\\s*" + spokenNumeral + "\\s*[杯勺]", "u");
// 这周每天都喝了蛋白粉 tells of a habit, not of one more shake. 训练以前喝了 is about today.
const habit = /(?:[这上本]个?(?:周|星期|礼拜|月)(?![一二三四五六日天末第])|最近|前(?:阵子|段时间)|(?<![练动觉饭餐])以前(?!一样)|平时(?!一样|的(?:配方|量|喝法))|经常|常常|一直|天天|每[天日周次回](?!的(?:蛋白粉|乳清)))/u;
const powderName = /蛋白粉|乳清|\bwhey\b/iu;
// Undoing, correcting, declining, or a whole tub that is used up is not another shake.
const notADrink = /撤销|撤回|(?:取消|删除?|去掉)(?!了?(?:今天|昨天|明天)?的?(?:训练|健身|运动|有氧|早餐|午餐|晚餐|早饭|午饭|晚饭|聚餐|加餐|约))|查看|记(?:错|重复)|改成|改为|不(?:想|要|用|必)?(?:再)?记|喝完了?[^,，。;；]{0,4}[桶罐袋]|(?:蛋白粉|乳清)\s*(?:都|快|刚好|已经|又)*要?喝完了?[\s,，。;；]*(?:要|该|得|需要|准备|想|去|再|帮我|给我)*(?:买|换|囤|下单|补货|推荐)/u;
const nameKey = (name: string) => name.normalize("NFKC").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");

/** Whether one message on its own says that the person drank a protein shake or asks to log one. */
export function isSavedProteinCommand(message: string) {
  const note = message.normalize("NFKC").trim().replace(/[。.！!]$/u, "");
  const drinks = note.split(/[,，。;；!！\n]/u).filter((clause) => drank.test(clause));
  if (!logs.test(note) && drinks.length && drinks.every((clause) => habit.test(clause) && !/[今昨前][天日早晚]|刚/u.test(clause))) return false;
  return !noLogging.test(note) && !notADrink.test(note) && !otherPeople.test(note) && !/(?:仓库|入库)/u.test(note) &&
    (drank.test(note) || logs.test(note)) && powderName.test(note);
}

/** 早餐吃了两个鸡蛋，喝了一杯蛋白粉 and 喝了一杯蛋白粉和两个鸡蛋 are whole meals. The saved shake alone would leave the eggs out. */
export function reportsOtherFood(message: string) {
  return /(?:蛋白粉|乳清|whey)\s*(?:和|跟|加|、|,|还有|以及|外加)+\s*(?:还?吃了)?[一二两三四五六七八九十半几\d.]+\s*(?:个(?!半?小时|多?月|人|动作)|根|片|碗|块|只|颗|盘|串|条)|(?<![没不好])吃(?:了|过|的是)\s*(?!(?:早|午|中|晚)?(?:餐|饭)|饱|药|完|了|点?东西|蛋白粉)[^\s,，。;；]|(?:餐|饭|夜宵|宵夜)(?:是|有|[:：])\s*(?!蛋白粉|点)[^\s,，。;；]/iu.test(message.normalize("NFKC"));
}

/**
 * The part of a message to record, if any. Installed iPhone apps add what is typed next to a sentence that was refused, so the
 * last part counts when it names an amount on its own and nothing before it says not to record. A note about the warehouse
 * comes with its product and is read as a whole.
 */
export function savedProteinCommand(message: string) {
  if (isSavedProteinCommand(message)) return message;
  const at = message.lastIndexOf("，");
  const [refused, next] = [message.slice(0, Math.max(at, 0)), message.slice(at + 1)];
  // 朋友说，喝了一杯蛋白粉 is one sentence. A refused one named the powder itself.
  return powderName.test(refused) && next.search(cups) >= 0 && isSavedProteinCommand(next) &&
    !/别记|不要记|不用记|已经记|没喝|没有喝|不喝|仓库|入库/u.test(refused) ? next : undefined;
}

/** Whether a message answers the question asked about a shake: its day, amount or liquid. */
export function answersProteinQuestion(message: string) {
  const reply = message.normalize("NFKC").trim();
  return reply.length <= 40 && !noLogging.test(reply) && (reply.search(spokenDays) >= 0 || unclearDay(reply) || reply.search(cups) >= 0 ||
    scoops.test(reply) || grams.test(reply) || milliliters.test(reply) || /奶|水|脂|%/u.test(reply));
}

export function selectSavedProtein(products: readonly ProteinProduct[], text: string, selected?: string) {
  if (selected) return products.find(({ id }) => id === selected);
  const note = nameKey(text);
  const exact = products.filter(({ name }) => note.includes(nameKey(name)))
    .sort((left, right) => nameKey(right.name).length - nameKey(left.name).length);
  if (exact[0] && (!exact[1] || nameKey(exact[0].name).length > nameKey(exact[1].name).length)) return exact[0];
  if (!exact.length && products.length === 1) return products[0];
}

type Serving = { day: string; cups: number };
type Recipe = { servings: Serving[]; powderGrams: number; liquidMl: number; mixer: ProteinProduct["mixer"]; estimated: boolean };
const numeric = (match: RegExpMatchArray | null) => match ? spokenNumber(match[1]) + (match[2] ? 0.5 : 0) : undefined;

// 一杯咖啡, 一杯温水. A cup that also names the powder is a shake: 两杯咖啡味蛋白粉.
const otherDrink = /^[^,，。;；!！]{0,6}?(?:奶(?!昔)|水|茶|汁|酒|汤|咖啡|美式|拿铁|摩卡|豆浆|可乐|雪碧|饮料|红牛|肌酸|氮泵|粥)/u;
const shake = /^[^,，。;；!！]*(?:蛋白|乳清|\bwhey\b|[冲泡])/iu;

/** Cups of the shake in one part of the message that belongs to a single day. */
function cupsIn(text: string) {
  const all = [...text.matchAll(cups)];
  const found = all.filter((match, index) => {
    const after = text.slice((match.index ?? 0) + match[0].length, all[index + 1]?.index);
    return shake.test(after) || !otherDrink.test(after);
  });
  if (!found.length) return;
  const first = numeric(found[0]) ?? 1;
  if (found.length === 1) {
    // 早上和晚上各喝了一杯
    const lead = text.slice(0, found[0].index);
    const times = /早中晚/u.test(lead) ? 3 : /早晚(?![起饭餐])/u.test(lead) ? 2 : new Set([...lead.matchAll(timesOfDay)].map(([time]) => time)).size;
    return times > 1 && each.test(text) ? first * times : first;
  }
  // 早上喝了一杯，晚上又喝了一杯
  return found.slice(1).reduce((total, match, index) => {
    const between = text.slice((found[index].index ?? 0) + found[index][0].length, match.index);
    return total + (/又|再|还/u.test(between) || between.search(timesOfDay) >= 0 ? numeric(match) ?? 1 : 0);
  }, first);
}

export function interpretSavedProtein(text: string, today: string, product: ProteinProduct): Recipe | string {
  const note = text.normalize("NFKC");
  const matches = [...note.matchAll(spokenDays)];
  const remaining = note.replace(spokenDays, "");
  // The client adds the answer to the question below as a last part of its own. It then names the day for everything before it.
  const last = matches.at(-1);
  const tail = last ? note.slice((last.index ?? 0) + last[0].length).replace(timesOfDay, "") : "";
  const answer = last && /^\s*(?:练完)?(?:喝)?(?:的|吧|了|呀|啊)*[。.！!\s]*$/u.test(tail) && /[,，]\s*(?:是|就是)?\s*$/u.test(note.slice(0, last.index))
    ? last : undefined;
  if (unclearDay(remaining) && !answer) return "请告诉我喝蛋白粉的日期，例如「昨天」或「2026-11-23」。";
  const byDay = new Map<string, number>();
  if (answer && (unclearDay(remaining) || matches.length === 1)) byDay.set(spokenDay(answer, today), cupsIn(remaining) ?? 1);
  else if (!matches.length) byDay.set(today, cupsIn(note) ?? 1);
  else {
    const parts = matches.map((match, index) => {
      const text = note.slice(match.index, matches[index + 1]?.index);
      return { day: spokenDay(match, today), cups: cupsIn(text), rest: text.slice(match[0].length).replace(timesOfDay, "") };
    });
    // 三天前开封的蛋白粉，今天喝了一杯: only the days on which something was drunk count.
    const forgotten = /忘[记了]?喝|没有?喝/u;
    const drunk = parts.filter(({ cups, rest }, index) => cups !== undefined || !forgotten.test(rest) && (/[喝记加录补]/u.test(rest) ||
      index < parts.length - 1 && /^[和跟与及、,，\s]*$/u.test(rest)));
    const found = drunk.length ? drunk : parts;
    // 昨天和今天各喝了一杯半: the amount after the last day holds for the days before it.
    const shared = matches.length === 1 ? cupsIn(note) : each.test(remaining) ? found.at(-1)?.cups : undefined;
    for (const { day, cups } of found) byDay.set(day, (byDay.get(day) ?? 0) + (cups ?? (byDay.has(day) ? 0 : shared ?? 1)));
  }
  const servings = Array.from(byDay, ([day, cups]) => ({ day, cups }));
  if (servings.length > 3 || servings.some(({ day, cups }) => !dateSchema.safeParse(day).success || day > today || cups <= 0 || cups > 10)) {
    return "请核对日期和杯数。一次可记三个已过去的日期，每天最多十杯。";
  }
  const overrideGrams = numeric(note.match(grams));
  const powderGrams = overrideGrams ?? product.scoopGrams * (numeric(note.match(scoops)) ?? 1);
  const liquidMl = numeric(note.match(milliliters)) ?? product.cupMl;
  const water = /(?:用|加|兑|冲)(?:\s*\d+(?:\.\d+)?\s*(?:m\s*l|毫升)\s*)?(?:清|纯)?水|(?:清|纯)?水(?:冲|泡)/iu.test(note);
  const milkFat = note.match(/(\d+(?:\.\d+)?)\s*%\s*(?:牛奶|牛乳)|(?:牛奶|牛乳)\s*(\d+(?:\.\d+)?)\s*%/u);
  const namedMilk = /牛奶|牛乳/u.test(note);
  // The question about the milk is often answered with only 2%, 全脂 or 低脂的, which arrives after the last comma.
  const saidFat = namedMilk ? note.match(/[,，]\s*(?:(?:是|用|按)的?\s*)?(?:(全脂)|(低脂)|(\d+(?:\.\d+)?)\s*%)[^,，]{0,4}$/u) : null;
  const specifiedFat = /全脂(?:奶|牛奶|牛乳)/u.test(note) || saidFat?.[1] ? 3.25 : saidFat?.[2] ? 2
    : milkFat ? Number(milkFat[1] ?? milkFat[2]) : saidFat ? Number(saidFat[3]) : undefined;
  const mixer = water ? undefined : specifiedFat !== undefined ? milkFor(specifiedFat) : product.mixer;
  if (!water && (specifiedFat !== undefined && !mixer ||
      namedMilk && (!mixer || !/牛奶|牛乳|^milk\b/iu.test(mixer.name)))) {
    return "你用的是哪种牛奶？我可以按 2% 或全脂牛奶记录。";
  }
  if ([powderGrams, liquidMl].some((value) => !Number.isFinite(value) || value <= 0) || powderGrams > 250 || liquidMl > 2000 ||
      servings.some(({ cups }) => (powderGrams + liquidMl) * cups > maxFoodGrams)) return "请核对这次的粉量、液体量和杯数。";
  return { servings, powderGrams, liquidMl, mixer, estimated: Boolean(product.powderEstimated || product.scoopEstimated && overrideGrams === undefined) };
}
