import { offsetDate } from "@/shared/dates";
import { futureDay, spokenDay, spokenDays, vagueDay } from "@/shared/spoken";

export const mealDate = new RegExp(spokenDays.source + "|" + futureDay.source +
  "|现在|刚[刚才吃]|\\byesterday\\b|\\blast night\\b|\\btoday\\b|\\btomorrow\\b", "giu");
export const mealDateContext = /饮食|餐食|[早午晚]餐|[早午晚]饭|加餐|中午|这(?:一)?顿|吃(?:了|的)|喝(?:了|的)|\b(?:meal|breakfast|lunch|dinner|snack|ate|drank)\b/iu;
const eating = /[吃喝餐饭]|\b(?:meal|breakfast|lunch|dinner|snack|ate|drank|had)\b/iu;
// 昨天剩的披萨, 昨晚买的面包: the day the food comes from, not the day of the meal.
const foodOrigin = /^(?:刚|新)?(?:吃|喝)?(?:剩(?:下)?|没吃完|买|做|带|煮|打包|点|叫|烤|炖|包|腌|蒸)(?:回来|下来)?的\s*([早午晚][餐饭])?/u;
// 今天补记, 今天帮我记: the day of the note.
const recordingTime = /^\s*(?:来|再|才|请|想|要|先|帮我|给我|替我|我)*\s*(?:补|记(?!得)|录|加(?!餐))/u;

/** The day a meal was eaten, as far as the text says it. "unclear" needs a question. */
export function dateInMessage(text: string, localDate: string, exactReference = false) {
  const found = [...text.matchAll(mealDate)].filter(([token]) => !exactReference || !/^(?:刚才|刚刚|刚吃|现在)$/u.test(token)).map((match) => {
    const [token] = match;
    const end = (match.index ?? 0) + token.length;
    const after = text.slice(end);
    const origin = after.match(foodOrigin);
    const future = futureDay.test(token) || /tomorrow/i.test(token);
    const date = future ? offsetDate(localDate, /后天/u.test(token) ? 2 : 1)
      : /现在|刚|today/iu.test(token) ? localDate : /yesterday|last night/iu.test(token) ? offsetDate(localDate, -1) : spokenDay(match, localDate);
    const clause = after.split(/[,，。；;！!\n]/u, 1)[0];
    return { date, future, origin: Boolean(origin), madeMeal: Boolean(origin?.[1]), recording: !origin && recordingTime.test(after), eating: eating.test(clause) };
  });
  const past = found.filter(({ future, origin }) => !future && !origin);
  const eaten = past.filter(({ recording }) => !recording);
  const chosen = eaten.findLast(({ eating }) => eating) ?? eaten.at(-1) ?? past.at(-1) ?? found.find(({ future, eating }) => future && eating);
  if (chosen) return chosen.date;
  // 昨天做的晚饭 may have been eaten then or today.
  const vague = text.match(vagueDay);
  const vagueMeal = vague && !foodOrigin.test(text.slice((vague.index ?? 0) + vague[0].length));
  if (vagueMeal || found.some(({ madeMeal }) => madeMeal)) return "unclear" as const;
}

/** The day named in the notes of a meal photo, newest first. "unclear" also covers days that have not come yet. */
export function photoMealDate(notes: readonly string[], today: string) {
  for (const note of notes) {
    const date = dateInMessage(note.normalize("NFKC").trim(), today);
    if (date) return date === "unclear" || date > today || date < "2000-01-01" ? "unclear" as const : date;
  }
}
