import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import "./support/app.mjs";

const { commonMoveMuscles } = await import("../features/exercises/common-moves.ts");
const { exerciseMuscles } = await import("../features/exercises/guidance.ts");
const { exerciseHistory } = await import("../features/exercises/history.ts");
const { summarize } = await import("../features/stats/model.ts");
const { datedLabel } = await import("../shared/dates.ts");
const library = JSON.parse(readFileSync(new URL("../public/open-gym/index.json", import.meta.url), "utf8")).rows;
const main = (muscles) => Object.entries(muscles).filter(([, weight]) => weight >= 75).map(([muscle]) => muscle).sort();

test("everyday exercise names have the main muscles of the library exercise they mean", () => {
  const same = {
    "卧推": "0025", "平板杠铃卧推": "0025", "史密斯上斜卧推": "0047", "窄距卧推": "0030", "Bench Press": "0025", "双杠臂屈伸": "0251",
    "硬拉": "0032", "罗马尼亚硬拉": "0085", "RDL": "0085", "深蹲": "0043", "高杠深蹲": "0043", "倒蹬": "0739", "Leg Press": "0739",
    "坐姿腿屈伸": "0585", "俯卧腿弯举": "0586", "保加利亚分腿蹲": "0410", "行走箭步蹲": "0054", "坐姿提踵": "0088", "臀推": "1060",
    "高位下拉": "0150", "宽握引体向上": "0017", "直臂下压": "0238", "单臂哑铃划船": "0292", "坐姿划船": "0861", "Barbell Row": "0027",
    "坐姿哑铃推举": "0290", "站姿推举": "0091", "侧平举": "0334", "俯身飞鸟": "0380", "耸肩": "0095", "二头弯举": "0294",
    "牧师凳弯举": "0070", "绳索三头下压": "0201", "绳索过头臂屈伸": "0194", "卷腹": "0274", "悬垂举腿": "0472",
  };
  for (const [name, id] of Object.entries(same)) {
    assert.deepEqual(main(commonMoveMuscles(name)), main(library.find((item) => item.id === id).muscles), name);
  }
  // 推举 with a leg or hip in front of it is not a shoulder press.
  assert.deepEqual(main(commonMoveMuscles("腿部推举")), main(commonMoveMuscles("腿举")));
  assert.deepEqual(main(commonMoveMuscles("臀部推举")), main(commonMoveMuscles("臀推")));
  assert.deepEqual(main(commonMoveMuscles("深蹲接推举")), ["adductors", "front-delts", "gluteal", "quadriceps"]);
  // Preparation and unknown names stay out of the distribution.
  for (const name of ["腘绳肌拉伸", "肩部绕环", "深蹲热身", "快走", "老张的机器"]) assert.deepEqual(commonMoveMuscles(name), {}, name);
});

test("the rules agree with the library on most of its own names", () => {
  const rows = library.filter(({ type, muscles }) => ["strength", "calisthenics", "isometric", "olympic"].includes(type) && main(muscles).length);
  const read = rows.map((row) => [main(commonMoveMuscles(row.name)), main(row.muscles)]).filter(([found]) => found.length);
  assert.ok(read.length / rows.length > 0.75, String(read.length / rows.length));
  assert.ok(read.filter(([found, known]) => found.some((muscle) => known.includes(muscle))).length / read.length > 0.9);
});

test("the library, a guide and the person's own muscles come before the name", () => {
  const curl = { muscles: { biceps: 100 }, target: "biceps" };
  assert.deepEqual(exerciseMuscles("卧推", curl), { biceps: 100 });
  assert.deepEqual(exerciseMuscles("卧推", undefined, { muscles: { triceps: 100 } }), { triceps: 100 });
  assert.equal(exerciseMuscles("卧推").chest, 100);
});

const done = (weight, reps) => ({ weight, reps, seconds: 0, done: true });
const log = (name, rows, date) => ({ id: date + name, owner: "me", kind: "log", updated: date, data: { date, started: Date.parse(date), minutes: 40,
  plan: { title: "练", category: "力量训练", exercises: [{ name, sets: rows.length, reps: 5, weight: 100, unit: "kg", seconds: 0 }] }, rows: [rows] } });

test("an exercise saved under its English name is in the history that statistics credits it to", () => {
  const logs = [log("Barbell Deadlift", [done(190, 5)], "2026-12-20"), log("杠铃硬拉", [done(180, 5)], "2026-12-10")];
  const item = library.find(({ id }) => id === "0032");
  assert.equal(summarize(logs, library, "all").exercises.get("0032").max.weight, 190);
  assert.deepEqual(exerciseHistory(item.name, logs, "me", item.id, "epley", [item.name, item.en]).map(({ weight }) => weight), [190, 180]);
});

test("a date says its year only when the month alone is unclear", () => {
  const label = (date) => datedLabel(date, "2026-12-25");
  assert.deepEqual(["2026-01-02", "2027-01-05", "2025-12-20", "2024-01-22"].map(label), ["1月2日", "1月5日", "2025年12月20日", "2024年1月22日"]);
  assert.equal(datedLabel("2026-12-30", "2027-01-03"), "12月30日");
});
