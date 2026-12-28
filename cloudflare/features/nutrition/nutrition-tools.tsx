"use client";

import { useState, type FormEvent, type ReactNode } from "react";
import { Plus, Target, Trash2 } from "lucide-react";
import { Dialog, displayNumber } from "@/shared/ui";
import { errorText } from "@/shared/client";
import { offsetDate, weekdays } from "@/shared/dates";
import type { TrainingEntry } from "@/shared/state";
import { emptyNutrition, type LibraryItem, type LibraryRow } from "@/features/library/model";
import {
  automaticCarbGrams, carbGramsFromTarget, carbScheduleForWeek, carbTargetShares, carbWeekStart,
  macroRatios, matchesCarbTraining, plannedTargetForDate, splitCalories,
} from "./nutrition-planning";
import {
  carbCycleSchema, carbDays, cutStagesSchema, maxCarbCycleOverrides,
  type CarbCycle, type CarbDay, type CarbTrainingWeek, type NutritionPlanningItem,
} from "./nutrition-planning-schema";

const toolNames = { carbCycle: "碳循环设置", cut: "减脂规划", calories: "按热量规划", exercise: "计入运动消耗" };
export type NutritionTool = keyof typeof toolNames;

type Props = {
  tool: NutritionTool; date: string; owner?: string; rows: readonly LibraryRow[];
  logs?: readonly TrainingEntry[]; carbTraining?: CarbTrainingWeek;
  save: (item: LibraryItem, revision?: string | null) => Promise<unknown>; openGoals: () => void; close: () => void;
};
type Work = (job: () => Promise<void>) => void;
/** `revision` names the copy the form was filled from, or null when nothing was saved yet. */
type Accept = (item: LibraryItem, revision?: string | null) => void;
const macroLabels = { protein: "蛋白质", carbs: "碳水", fat: "脂肪" } as const;
const macroFields = ["protein", "carbs", "fat"] as const;

export function NutritionTools(props: Props) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const work: Work = (job) => {
    if (busy) return;
    setError(""); setBusy(true);
    void job().then(props.close, (reason) => { setError(errorText(reason)); setBusy(false); });
  };
  const accept: Accept = (item, revision) => work(async () => { await props.save(item, revision); });
  return <Dialog title={toolNames[props.tool]} onClose={() => { if (!busy) props.close(); }} className="nutrition-tool">
    <div className="dialog-body feature-stack">
      {props.tool === "exercise" ? <ExerciseEnergy {...props} busy={busy} accept={accept} />
        : props.tool === "carbCycle" ? <CarbCycleSettings {...props} busy={busy} accept={accept} />
        : <PlanTargets {...props} busy={busy} accept={accept} />}
      {error && <p className="inline-error" role="alert">{error}</p>}
    </div>
  </Dialog>;
}

const wholeCalories = (value: number) => Number.isInteger(value) && value >= 1200 && value <= 20000;
const caloriesRule = "每日热量要填 1200 到 20000 之间的整数。";

function PlanningForm({ children, busy, enabled, problem, onSubmit, clear, saveLabel = "保存规划", clearLabel = "停用规划" }: {
  children: ReactNode; busy: boolean; enabled: boolean; /** Why it cannot be saved yet. */ problem?: string; onSubmit: () => void; clear?: () => void; saveLabel?: string; clearLabel?: string;
}) {
  return <form className="form-fields" onSubmit={(event) => { event.preventDefault(); onSubmit(); }}>
    <fieldset className="form-fields" disabled={busy}>
      {children}
      {!enabled && problem && <p className="muted" role="status">{problem}</p>}
      <div className="exercise-toolbar">
        {clear && <button className="button outline" type="button" onClick={clear}>{clearLabel}</button>}
        <button className="button primary" type="submit" disabled={!enabled}>{saveLabel}</button>
      </div>
    </fieldset>
  </form>;
}

function CarbCycleSettings({ rows, date, carbTraining, busy, accept, openGoals }: Props & { busy: boolean; accept: Accept }) {
  const [stored] = useState(() => rows.find((row) => row.kind === "nutrition-plan"));
  const plan: NutritionPlanningItem = stored ?? { kind: "nutrition-plan" };
  const revision = stored?.updated ?? null;
  const saved = plan.carbCycle;
  const base = plannedTargetForDate(rows, date, null);
  const linked = carbGramsFromTarget(base.carbs);
  const [followsTarget, setFollowsTarget] = useState(!saved || saved.basis === "target");
  const [days, setDays] = useState<CarbDay[]>(() => saved?.days ?? Array<CarbDay>(7).fill("中碳"));
  const [automatic, setAutomatic] = useState(!saved || Boolean(saved.auto));
  const [overrides, setOverrides] = useState<Record<string, CarbDay>>(() => saved?.auto?.overrides ?? {});
  const [fixed, setFixed] = useState(() => {
    const values = !saved || saved.basis === "target" ? linked : saved.grams;
    return { 低碳: String(values.低碳), 中碳: String(values.中碳), 高碳: String(values.高碳) };
  });
  const grams = (kind: CarbDay) => fixed[kind].trim() ? Number(fixed[kind]) : NaN;
  const draft: CarbCycle = { days, basis: followsTarget ? "target" : undefined,
    grams: followsTarget ? linked : { 低碳: grams("低碳"), 中碳: grams("中碳"), 高碳: grams("高碳") } };
  const monday = carbWeekStart(date);
  const hasTraining = matchesCarbTraining(carbTraining, monday);
  const suggested = automatic ? carbScheduleForWeek(rows, { ...draft, auto: { overrides: {} } }, monday, carbTraining) : days;
  const parsed = carbCycleSchema.safeParse(automatic ? { ...draft, days: suggested, auto: { overrides } } : draft);
  const previews = weekdays.map((_, index) => parsed.success
    ? plannedTargetForDate(rows, offsetDate(monday, index), parsed.data, carbTraining) : undefined);
  const weekCalories = previews.reduce((total, day) => total + (day?.calories ?? 0), 0);
  const displayedGrams = automatic ? automaticCarbGrams(base) : linked;

  function setTier(index: number, day: string, next: CarbDay | "") {
    if (!automatic) {
      setDays((current) => current.map((value, position) => position === index && next ? next : value));
      return;
    }
    setOverrides((current) => {
      const updated = { ...current };
      if (!next) delete updated[day];
      else {
        const oldest = Object.keys(current).sort().find((value) => value !== day);
        if (!current[day] && oldest && Object.keys(current).length >= maxCarbCycleOverrides) delete updated[oldest];
        updated[day] = next;
      }
      return updated;
    });
  }

  const canSave = parsed.success && (!automatic || hasTraining);
  return <PlanningForm busy={busy} enabled={canSave} saveLabel="保存碳循环" clearLabel="停用碳循环"
    onSubmit={() => { if (canSave) accept({ ...plan, carbCycle: parsed.data }, revision); }}
    clear={saved ? () => accept({ ...plan, carbCycle: undefined }, revision) : undefined}>
    <section className="card nutrition-cycle-base" aria-label="当日营养目标">
      <Target size={20} aria-hidden="true" />
      <div><strong>当日营养目标</strong><small>{base.calories > 0
        ? `${displayNumber(base.calories)} 千卡 · 碳水 ${displayNumber(base.carbs)} g`
        : "设置热量目标后，碳循环会应用到饮食记录。"}</small></div>
      <button className="button outline small" type="button" aria-label="编辑营养目标" onClick={openGoals}>编辑</button>
    </section>
    <fieldset className="nutrition-cycle-modes">
      <legend className="field-title">目标基准</legend>
      <label><input type="radio" name="nutrition-cycle-mode" checked={followsTarget}
        onChange={() => setFollowsTarget(true)} /> 跟随营养目标</label>
      <label><input type="radio" name="nutrition-cycle-mode" checked={!followsTarget}
        onChange={() => setFollowsTarget(false)} /> 固定克数</label>
    </fieldset>
    <p className="muted">{followsTarget ? "营养目标或减脂阶段变化时，各档碳水会自动重新计算。" : "调整营养目标后，各档碳水仍按这里填写的克数计算。"}</p>
    <section className="feature-stack" aria-labelledby="nutrition-cycle-level-heading">
      <h3 id="nutrition-cycle-level-heading">碳水档位</h3>
      <div className="nutrition-cycle-levels">{carbDays.map((kind) => <div key={kind} className="nutrition-cycle-level" data-tier={kind}>
        {followsTarget ? <div><span>{kind}{automatic ? "" : ` · ${Math.round(carbTargetShares[kind] * 100)}%`}</span>
          <strong>{base.calories > 0 ? `${displayNumber(displayedGrams[kind])} g` : "—"}</strong></div>
          : <label>{kind}（g）<input type="number" min={0} max={1500} step="any" required value={fixed[kind]}
            onChange={(event) => setFixed({ ...fixed, [kind]: event.target.value })} /></label>}
      </div>)}</div>
      <p className="muted">{!followsTarget && !parsed.success ? "请输入 0–1500 克，低碳 ≤ 中碳 ≤ 高碳。"
        : "碳水每增减 1 克，热量相应增减 4 千卡。蛋白质和脂肪沿用当日目标。"}</p>
    </section>
    <section className="feature-stack" aria-labelledby="nutrition-cycle-week-heading">
      <h3 id="nutrition-cycle-week-heading">每周安排与预览</h3>
      <fieldset className="nutrition-cycle-modes">
        <legend className="field-title">排档方式</legend>
        <label><input type="radio" name="nutrition-cycle-schedule" checked={automatic}
          onChange={() => setAutomatic(true)} /> 自动安排</label>
        <label><input type="radio" name="nutrition-cycle-schedule" checked={!automatic}
          onChange={() => setAutomatic(false)} /> 手动安排</label>
      </fieldset>
      {automatic && <p className="muted">{hasTraining
        ? "按已保存的营养目标、活动量、本人训练日历和已打卡的训练排档。已过去的日期保持当天的档位。手动改档只影响对应日期。"
        : "暂时无法读取本周训练日历。可查看预设档位，或改用手动安排。"}</p>}
      <div className="nutrition-cycle-week">{weekdays.map((name, index) => {
        const day = offsetDate(monday, index);
        const preview = previews[index];
        const override = automatic ? overrides[day] : undefined;
        const kind = override ?? suggested[index];
        const summary = preview && preview.calories > 0
          ? `碳水 ${displayNumber(preview.carbs)} g · ${displayNumber(preview.calories)} 千卡`
          : !followsTarget && parsed.success ? `碳水 ${displayNumber(parsed.data.grams[kind])} g` : undefined;
        return <label className="nutrition-cycle-day" key={day} data-tier={kind}>
          <span>周{name}{summary && <small>{summary}</small>}
            {automatic && hasTraining && <small>{carbTraining.minutes[index] > 0
              ? `训练 ${carbTraining.minutes[index]} 分钟` : "无训练"}</small>}</span>
          <select aria-label={`周${name}碳水档位`} value={automatic ? override ?? "" : kind}
            onChange={(event) => setTier(index, day, event.target.value as CarbDay | "")}>
            {automatic && <option value="">自动 · {suggested[index]}</option>}
            {carbDays.map((value) => <option key={value}>{value}</option>)}
          </select>
        </label>;
      })}</div>
      {weekCalories > 0 && <p className="muted" aria-live="polite">全周 {displayNumber(weekCalories)} 千卡 · 日均 {displayNumber(weekCalories / 7)} 千卡</p>}
      <p className="muted">{automatic ? "显示所选周的安排。" : "手动选择的档位每周重复。"}预览不含单独计入的运动消耗。</p>
    </section>
  </PlanningForm>;
}

function PlanTargets({ tool, date, rows, busy, accept }: Props & { busy: boolean; accept: Accept }) {
  const [savedTarget] = useState(() => rows.find((row) => row.kind === "targets"));
  const [storedPlan] = useState(() => rows.find((row) => row.kind === "nutrition-plan"));
  const base = savedTarget?.values ?? emptyNutrition;
  const plan: NutritionPlanningItem = storedPlan ?? { kind: "nutrition-plan" };
  const revision = storedPlan?.updated ?? null;
  const [calories, setCalories] = useState(base.calories ? String(Math.round(base.calories)) : "");
  const [ratios, setRatios] = useState(() => macroRatios(base));
  const [stages, setStages] = useState(() => plan.cut ?? [{ date, calories: Math.round(base.calories) }]);
  const ratioTotal = ratios.protein + ratios.carbs + ratios.fat;
  function updateStage(index: number, update: Partial<typeof stages[number]>) {
    setStages(stages.map((stage, position) => position === index ? { ...stage, ...update } : stage));
  }

  const cutProblem = stages.some(({ date }) => !date) ? "请选好每个阶段的起始日。" : stages.some((stage) => !wholeCalories(stage.calories)) ? caloriesRule
    : new Set(stages.map(({ date }) => date)).size < stages.length ? "两个阶段的起始日不能相同。" : undefined;
  if (tool === "cut") return <PlanningForm busy={busy} enabled={stages.length > 0 && cutStagesSchema.safeParse(stages).success} problem={cutProblem}
    onSubmit={() => accept({ ...plan, cut: stages }, revision)} clear={plan.cut?.length ? () => accept({ ...plan, cut: undefined }, revision) : undefined}>
    <p className="muted">设置各阶段的起始日和每日热量。系统沿用当前的宏量营养比例。</p>
    {stages.map((stage, index) => <div className="nutrition-stage-editor" key={index}>
      <label>第 {index + 1} 阶段起始日<input type="date" required value={stage.date}
        onChange={(event) => updateStage(index, { date: event.target.value })} /></label>
      <label>每日热量（千卡）<input type="number" required min={1200} max={20000} value={stage.calories || ""}
        onChange={(event) => updateStage(index, { calories: Number(event.target.value) })} /></label>
      {stages.length > 1 && <button className="icon-button" type="button" aria-label={`移除第 ${index + 1} 阶段`}
        onClick={() => setStages(stages.filter((_, position) => position !== index))}><Trash2 size={16} /></button>}
    </div>)}
    {stages.length < 8 && <button className="button outline" type="button" onClick={() => {
      const last = stages.at(-1);
      setStages([...stages, { date: offsetDate(last?.date || date, 14), calories: last?.calories || Math.round(base.calories) }]);
    }}><Plus size={16} /> 添加阶段</button>}
  </PlanningForm>;

  const next = splitCalories(Number(calories), ratios, base.water);
  return <PlanningForm busy={busy} enabled={ratioTotal === 100 && wholeCalories(Number(calories))} problem={wholeCalories(Number(calories)) ? undefined : caloriesRule}
    onSubmit={() => accept({ ...savedTarget, kind: "targets", values: next }, savedTarget?.updated ?? null)}>
    <label>每日热量（千卡）<input type="number" required min={1200} max={20000} value={calories}
      onChange={(event) => setCalories(event.target.value)} /></label>
    <div className="field-grid">{macroFields.map((nutrient) => <label key={nutrient}>{macroLabels[nutrient]}（%）
      <input type="number" required min={0} max={100} value={ratios[nutrient]}
        onChange={(event) => setRatios({ ...ratios, [nutrient]: Number(event.target.value) })} />
    </label>)}</div>
    <p className="muted">{ratioTotal === 100 ? macroFields.map((nutrient) => macroLabels[nutrient] + " " + next[nutrient] + " g").join(" · ")
      : "营养比例合计需要为 100%。"}</p>
  </PlanningForm>;
}

function ExerciseEnergy({ date, owner, rows, logs, busy, accept }: Props & { busy: boolean; accept: Accept }) {
  const workouts = logs?.filter((log) => log.kind === "log" && log.owner === owner && log.data.date === date) ?? [];
  const saved = rows.find((row) => row.kind === "nutrition-energy" && row.id === date);
  const [selected, setSelected] = useState<Record<string, string>>(() => Object.fromEntries(
    saved?.kind === "nutrition-energy" ? saved.workouts.map(({ id, calories }) => [id, String(calories)]) : []));
  const chosen = workouts.flatMap((workout) => Object.hasOwn(selected, workout.id) ? [{ id: workout.id, calories: Number(selected[workout.id]) }] : []);
  function save(event: FormEvent) {
    event.preventDefault();
    accept({ kind: "nutrition-energy", id: date, workouts: chosen });
  }
  if (!workouts.length) return <p className="muted">当天没有已完成的训练可选择。</p>;
  return <form className="form-fields" onSubmit={save}>
    <p className="muted">勾选训练并填入设备或记录上的消耗。保存后会加到当天的热量目标。</p>
    {workouts.map((workout) => <div className="nutrition-energy-row" key={workout.id}>
      <label><input type="checkbox" checked={Object.hasOwn(selected, workout.id)} disabled={busy} onChange={(event) => {
        const next = { ...selected };
        if (event.target.checked) next[workout.id] = "";
        else delete next[workout.id];
        setSelected(next);
      }} /> {workout.data.plan.title}{workout.data.minutes > 0 && <small> · {workout.data.minutes} 分钟</small>}</label>
      {Object.hasOwn(selected, workout.id) && <label>消耗（千卡）
        <input type="number" required min={1} max={5000} step="any" value={selected[workout.id]} disabled={busy}
          onChange={(event) => setSelected({ ...selected, [workout.id]: event.target.value })} />
      </label>}
    </div>)}
    <button className="button primary" type="submit" disabled={busy}>保存运动消耗</button>
  </form>;
}
