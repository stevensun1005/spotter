import type { CatalogEntry } from "./open-gym";
import { preferredFamilyForQuery, type ExerciseFamily } from "./catalog-families";
import { label, termMuscles, types } from "./labels";

export function normalizeSearch(value: string) {
  return value.toLowerCase().normalize("NFKC").replace(/[^\p{L}\p{N}]+/gu, " ").replace(/\s*\bv\s*(\d+)\b/g, " v$1").trim();
}

export function equipmentOptions(rows: readonly Pick<CatalogEntry, "equipment" | "needs">[]) {
  const counts = new Map<string, number>();
  for (const row of rows) {
    for (const item of new Set([row.equipment, ...(row.needs ?? [])])) {
      if (item) counts.set(item, (counts.get(item) ?? 0) + 1);
    }
  }
  return [...counts.keys()].sort((a, b) => counts.get(b)! - counts.get(a)! || a.localeCompare(b));
}

const modifierWords = /杠铃|哑铃|壶铃|绳索|弹力带|自重|史密斯|器械|上斜|下斜|平板|跪姿|坐姿|站姿|单臂|单腿|负重|助力|后踢/g;
// Words used in the gym, and the ones the catalogue has for the same thing.
const sameWords: { words: string[]; not?: RegExp }[] = [
  { words: ["肩推", "推肩", "肩部推举", "肩上推举"] }, { words: ["夹胸", "飞鸟"], not: /反向|后束/ },
  { words: ["摇摆", "甩摆", "摆荡", "摆动"] }, { words: ["举腿", "抬腿"] }, { words: ["登山跑", "登山者"] },
  { words: ["臀推", "髋推"] }, { words: ["弓箭步蹲", "弓箭步", "箭步蹲", "弓步蹲", "弓步"] }, { words: ["翻握", "反握"] },
  { words: ["单手", "单臂"] }, { words: ["龙门架", "绳索"] }, { words: ["助力", "辅助"] },
  { words: ["史密斯机", "史密斯"] }, { words: ["保加利亚分腿蹲", "保加利亚深蹲", "保加利亚蹲"] },
];
const knownWords = new RegExp([...sameWords.flatMap(({ words }) => words), modifierWords.source].join("|"), "g");

/** Splits 坐姿哑铃肩推 into the parts that each have to fit: 坐姿, 哑铃 and 肩推. */
function looseParts(phrase: string) {
  const known = phrase.match(knownWords) ?? [];
  const rest = phrase.replace(knownWords, " ").split(" ").filter(Boolean);
  if (!known.length || rest.some((part) => part.length < 2 && part !== "臀")) return;
  return [...known, ...rest].map((part) => sameWords.find(({ words }) => words.includes(part)) ?? { words: [part] });
}

export function filterRows<T extends Pick<CatalogEntry, "id" | "name" | "en" | "part" | "target" | "equipment" | "type" | "muscles" | "needs">>(rows: readonly T[], {
  query, part, type, equipment, terms, any, gear, families,
}: {
  query: string; part: string; type: string; equipment: string; terms: string[]; any: boolean; gear: string[];
  families?: ReadonlyMap<string, ExerciseFamily>;
}) {
  // The library writes push-up, however the person spells it.
  const phrase = normalizeSearch(query).replace(/\b(push|pull|chin|sit|step) ?ups?\b/g, "$1 up");
  const words = phrase.split(" ").filter(Boolean);
  const benchQuery = phrase.match(/^([^ ]*?)(平板|上斜|下斜)([^ ]*)卧推$/);
  const benchEquipment = benchQuery ? benchQuery[1] + benchQuery[3] : "";
  const preferredFamily = families && preferredFamilyForQuery(phrase);
  const modifiers = phrase.match(modifierWords) ?? [];
  const loose = looseParts(phrase);
  const groups = terms.map(termMuscles);
  const score = new Map<string, number>();
  const scoped = rows.filter((row) => {
    if (part && row.part !== part) return false;
    // The person's own moves stay in view, whatever gear they are filed under.
    if (!equipment && gear.length && !("personal" in row) && row.equipment && row.equipment !== "body weight" && !gear.includes(row.equipment)) return false;
    if (groups.length) {
      const contains = (terms: string[]) => terms.some((key) => row.muscles[key] > 0 || (row.target === "shins" && key === "tibialis"));
      if (!(any ? groups.some(contains) : groups.every(contains))) return false;
    }
    if (!words.length) return true;
    const name = normalizeSearch(row.name);
    const english = normalizeSearch(row.en);
    const category = normalizeSearch([row.part, row.equipment, row.target, ...(row.needs ?? [])].map(label).join(" "));
    const family = families?.get(row.id);
    if (preferredFamily && !("personal" in row) && family?.id !== preferredFamily) return false;
    const commonNames = family ? [family.title, ...(family.aliases ?? [])].map(normalizeSearch) : [];
    const ownText = [name, english, category].join(" ");
    const relatedText = [ownText, ...commonNames].join(" ");
    const familyMatch = modifiers.every((term) => ownText.includes(term)) && words.every((word) => relatedText.includes(word));
    const benchMatch = benchQuery && (!benchEquipment || benchEquipment === label(row.equipment)) &&
      /\bbench press\b/.test(english) && !/\b(?:floor|bridge|side lying|stability ball|exercise ball|form check|catch)\b/.test(english) &&
      benchQuery[2] === (/\bincline(?:d)?\b/.test(english) ? "上斜" : /\bdecline(?:d)?\b/.test(english) ? "下斜" : "平板");
    if (!words.every((word) => ownText.includes(word)) && !familyMatch && !benchMatch) {
      // The parts in another order or wording come after every direct match, the shortest name first.
      if (!loose?.every(({ words, not }) => words.some((word) => relatedText.includes(word)) && (!not || not.test(phrase) || !not.test(name))) ||
        !modifiers.every((term) => (sameWords.find(({ words }) => words.includes(term))?.words ?? [term]).some((word) => ownText.includes(word)))) return false;
      score.set(row.id, phrase.length / (phrase.length + name.length));
      return true;
    }
    score.set(row.id, name === phrase || english === phrase ? 4 : benchMatch || (familyMatch && commonNames.includes(phrase)) ? 3 :
      name.startsWith(phrase) || english.startsWith(phrase) ? 2 : 1);
    return true;
  });
  const found = new Set(scoped.map((row) => row.type));
  const typeOptions = types.filter((value) => found.has(value));
  const activeType = typeOptions.includes(type) ? type : "";
  const typed = activeType ? scoped.filter((row) => row.type === activeType) : scoped;
  const equipmentList = equipmentOptions(typed);
  const activeEquipment = equipment && (equipmentList.includes(equipment) || rows.some((row) =>
    row.equipment === equipment || row.needs?.includes(equipment))) ? equipment : "";
  const final = activeEquipment ? typed.filter((row) => row.equipment === activeEquipment || row.needs?.includes(activeEquipment)) : typed;
  return { rows: final, typeOptions, activeType, equipmentList, activeEquipment, score };
}
