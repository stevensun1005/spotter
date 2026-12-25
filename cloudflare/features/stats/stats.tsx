"use client";

import { Fragment, useContext, useId, useMemo, useState, type CSSProperties } from "react";
import { BarChart3, CalendarDays, Check, ChevronLeft, ChevronRight, Clock3, Dumbbell, Settings2 } from "lucide-react";
import { Area, AreaChart, CartesianGrid, ResponsiveContainer, Tooltip, XAxis, YAxis } from "recharts";
import { Anatomy, type AnatomyVariant } from "@/features/exercises/anatomy";
import { muscleBlues, neutralMuscle } from "@/features/exercises/muscle-colors";
import { OwnMoves } from "@/features/exercises/own-moves";
import { type ExerciseChoice, useCatalogue } from "@/features/exercises/open-gym";
import type { Person, TrainingEntry } from "@/shared/state";
import { DateInput, displayNumber } from "@/shared/ui";
import { offsetDate } from "@/shared/dates";
import { ActivityCalendar } from "./activity-calendar";
import {
  cumulative, elapsedRanges, metrics, muscleGroups, periodLabel, periodRange, previousRange, rangeDays, summarize,
  type Metric, type Period, type Range, type StatsSummary,
} from "./model";

const periods = [
  ["week", "周"], ["month", "月"], ["quarter", "季"], ["year", "年"], ["recent", "最近"], ["custom", "自定义"],
] as const;
const metricIcons = { volume: BarChart3, sessions: CalendarDays, minutes: Clock3, sets: Check };
const defaultPins = ["0025", "0043", "0032", "0314"];

function MetricSelect({ value, set, label }: { value: Metric; set: (value: Metric) => void; label: string }) {
  return <select aria-label={label} value={value} onChange={(event) => set(event.target.value as Metric)}>
    {Object.entries(metrics).map(([key, metric]) => <option key={key} value={key}>{metric.label}</option>)}
  </select>;
}

function Trend({ selected, set, current, comparison, range, compare }: {
  selected: Metric; set: (value: Metric) => void; current: StatsSummary; comparison?: StatsSummary; range: Range; compare: Range;
}) {
  const gradient = useId();
  const points = Math.max(2, Math.min(120, Math.max(rangeDays(range), rangeDays(compare))));
  const here = cumulative(current, range, selected, points);
  const other = comparison && cumulative(comparison, compare, selected, points);
  const rows = here.map((value, i) => ({ value, previous: other?.[i],
    day: offsetDate(range.from, Math.floor((rangeDays(range) - 1) * i / (points - 1))) }));
  const long = rangeDays(range) > 366;
  const unit = metrics[selected].unit;
  return <section className="card padded stats-panel">
    <div className="stats-section-heading"><h2>累计趋势</h2><MetricSelect value={selected} set={set} label="趋势指标" /></div>
    <div className="stats-trend-values">
      <div><span>本期累计</span><strong>{displayNumber(current.total[selected])} <small>{unit}</small></strong></div>
      {comparison && <div><span>对比期累计</span><strong>{displayNumber(comparison.total[selected])} <small>{unit}</small></strong></div>}
    </div>
    {current.total.sessions || comparison?.total.sessions ? <div className="stats-chart" role="img" aria-label={metrics[selected].label + "累计趋势"}>
      <ResponsiveContainer width="100%" height="100%"><AreaChart data={rows} margin={{ top: 10, left: 0, right: 6, bottom: 0 }}>
        <defs><linearGradient id={gradient} x1="0" x2="0" y1="0" y2="1">
          <stop offset="0%" stopColor="#74b587" stopOpacity={0.45} />
          <stop offset="100%" stopColor="#74b587" stopOpacity={0.05} />
        </linearGradient></defs>
        <CartesianGrid vertical={false} strokeDasharray="3 3" stroke="var(--stroke)" />
        <XAxis dataKey="day" tickFormatter={(day: string) => long ? day.slice(0, 7) : day.slice(5)} tickLine={false} axisLine={false} minTickGap={24} tick={{ fontSize: 11, fill: "var(--stats-muted)" }} />
        <YAxis tickLine={false} axisLine={false} width={36} tick={{ fontSize: 11, fill: "var(--stats-muted)" }} tickFormatter={(n: number) => new Intl.NumberFormat("zh-CN", { notation: "compact" }).format(n)} />
        <Tooltip contentStyle={{ background: "var(--card)", borderColor: "var(--stroke)" }} itemStyle={{ color: "var(--text)" }} labelFormatter={(day) => "本期 " + (long ? day : String(day).slice(5))} formatter={(value, name) => [displayNumber(Number(value)) + " " + unit, name === "value" ? "本期" : "对比期同进度"]} />
        {other && <Area type="stepAfter" dataKey="previous" stroke="var(--stats-muted)" fill="none" strokeDasharray="5 4" isAnimationActive={false} />}
        <Area type="stepAfter" dataKey="value" stroke="var(--stats-accent)" fill={"url(#" + gradient + ")"} strokeWidth={2.5} isAnimationActive={false} />
      </AreaChart></ResponsiveContainer>
    </div> : <p className="stats-empty">这个周期打卡后，这里会显示累计曲线。</p>}
  </section>;
}

function MusclePanel({ current, loading, error, sex, onExercise }: {
  current: StatsSummary; loading: boolean; error: string; sex?: AnatomyVariant | null; onExercise: (choice: ExerciseChoice) => void;
}) {
  const missing = current.unlabelled;
  const [layer, setLayer] = useState<"primary" | "secondary">("primary");
  const muscles = current[layer];
  const max = Math.max(1, ...Object.values(muscles.buckets));
  return <section className="card padded stats-panel">
    <div className="stats-section-heading"><h2>肌群训练分布</h2></div>
    <p className="muted stats-description">按完成的正式组计数，不含热身。每组可能训练多个肌群。</p>
    <div className="segmented stats-segment">
      <button type="button" aria-pressed={layer === "primary"} onClick={() => setLayer("primary")}>主要训练</button>
      <button type="button" aria-pressed={layer === "secondary"} onClick={() => setLayer("secondary")}>辅助参与</button>
    </div>
    {(loading || error) ? <p className="stats-empty">{error || "正在读取肌群标注…"}</p> : <>
      <Anatomy key={layer} weights={muscles.regions} showIntensity sex={sex} />
      <div className="stats-heat-legend"><span>未训练</span><i style={{ background: neutralMuscle }} /><span>少</span>{muscleBlues.map((blue) => <i key={blue} style={{ background: blue }} />)}<span>多</span></div>
      <div className="stats-muscles" style={{ "--muscle-meter-fill": muscleBlues[3], "--muscle-meter-track": neutralMuscle } as CSSProperties}>{muscleGroups.map(({ id, name }) => {
        const count = muscles.buckets[id] ?? 0;
        return <div className="stats-muscle" key={id}><strong>{name}</strong><span>{count} 组</span><progress value={count} max={max} aria-label={name + "相对训练量"} /></div>;
      })}</div>
      {missing.length > 0 && <p className="muted">没有肌群标注，未计入分布：{missing.slice(0, 5).map(({ choice, sets }, i) => <Fragment key={choice.catalogueId ?? choice.name}>
        {i > 0 && "、"}<button type="button" className="text-button" onClick={() => onExercise(choice)}>{choice.name}</button> {sets} 组</Fragment>)}
        {missing.length > 5 && "，还有 " + (missing.length - 5) + " 个动作"}。</p>}
    </>}
  </section>;
}

function Performance({ current, comparison, year, onExercise, pinned = defaultPins, savePins }: {
  current: StatsSummary; year: string; comparison?: StatsSummary; onExercise: (choice: ExerciseChoice) => void;
  pinned?: string[]; savePins?: (ids: string[]) => Promise<void>;
}) {
  const canPin = Boolean(savePins);
  const [view, setView] = useState<"max" | "weight">("max");
  const [sorting, setSorting] = useState<"pinned" | "weight" | "sets">("pinned");
  const [editing, setEditing] = useState(false);
  const [warning, setWarning] = useState("");
  const [saving, setSaving] = useState(false);
  const togglePin = async (id: string) => {
    if (!savePins || saving) return;
    const next = pinned.includes(id) ? pinned.filter((item) => item !== id) : [...pinned, id];
    setSaving(true); setWarning("");
    try { await savePins(next); }
    catch { setWarning("无法保存关注，请重试。"); }
    finally { setSaving(false); }
  };
  const available = [...current.exercises].filter(([, item]) => item.weight);
  const sorted = available.sort(([aId, a], [bId, b]) => sorting === "sets" ? b.sets - a.sets
    : sorting === "pinned" && pinned.includes(aId) !== pinned.includes(bId) ? Number(pinned.includes(bId)) - Number(pinned.includes(aId))
    : (b[view]?.value ?? 0) - (a[view]?.value ?? 0));
  const visible = editing ? sorted : sorted.slice(0, 8);
  return <section className="card padded stats-panel">
    <div className="stats-section-heading"><h2>动作表现</h2>{canPin && <button className="button subtle small" aria-expanded={editing} onClick={() => setEditing(!editing)}><Settings2 size={16} />{editing ? "完成排序" : "关注与排序"}</button>}</div>
    <div className="segmented stats-segment">
      <button type="button" aria-pressed={view === "max"} onClick={() => setView("max")}>1RM 估算</button>
      <button type="button" aria-pressed={view === "weight"} onClick={() => setView("weight")}>最大重量</button>
    </div>
    {editing && <label className="stats-compare-select">排序<select value={sorting} onChange={(event) => setSorting(event.target.value as typeof sorting)}>
      <option value="pinned">关注优先</option><option value="weight">成绩从高到低</option><option value="sets">完成组数</option>
    </select></label>}
    {visible.length ? <div className="stats-performance">{visible.map(([id, item]) => {
      const best = item[view];
      const compared = comparison?.exercises.get(id)?.[view];
      return <div className="stats-lift" key={id}>
        <button className="stats-lift-link" onClick={() => onExercise(item)}><Dumbbell size={16} /><strong>{item.name}</strong><ChevronRight size={16} /></button>
        <strong className="stats-lift-value">{best ? displayNumber(best.value) : "—"} <small>kg</small></strong>
        <span>{best ? displayNumber(best.weight) + " kg × " + best.reps + " 次 · " : "需要 1–10 次负重组"}{best && <time dateTime={best.date} style={{ whiteSpace: "nowrap" }}>{best.date.slice(0, 4) === year ? best.date.slice(5) : best.date}</time>}</span>
        {comparison && <span>{compared ? "对比期 " + displayNumber(compared.value) + " kg" : "对比期暂无记录"}</span>}
        {editing && canPin && <button type="button" className="button outline small" aria-pressed={pinned.includes(id)} disabled={saving || !pinned.includes(id) && pinned.length >= 80} onClick={() => void togglePin(id)}>{pinned.includes(id) ? "取消关注" : "关注此动作"}</button>}
      </div>;
    })}</div> : <p className="stats-empty">此周期没有可计算的负重纪录。</p>}
    {warning && <p className="inline-error" role="alert">{warning}</p>}
    <p className="muted stats-description">重量统一换算为 kg。分侧记录按较重一侧统计个人纪录。</p>
  </section>;
}

export function Stats({ today, logs, self, partner, partnerFrom, onExercise, pinned, savePins, maxFormula }: {
  today: string; logs: TrainingEntry[]; self: string; partner: Person | null;
  /** The first day of the partner's training this person may see. */
  partnerFrom?: string;
  onExercise: (choice: ExerciseChoice, owner: string) => void; pinned?: string[]; savePins?: (ids: string[]) => Promise<void>;
  maxFormula?: import("@/features/exercises/history").MaxFormula;
}) {
  const [period, setPeriod] = useState<Period>("week");
  const [stepping, setStepping] = useState(0);
  const [recent, setRecent] = useState(30);
  const [custom, setCustom] = useState<Range>({ from: offsetDate(today, -29), to: today });
  const [person, setPerson] = useState(self);
  const subject = partner?.id === person ? person : self;
  const [comparison, setComparison] = useState<"previous" | "year" | "none">("previous");
  const [metric, setMetric] = useState<Metric>("volume");
  const [trend, setTrend] = useState<Metric>("volume");
  const { data, error } = useCatalogue();
  const range = periodRange(period, today, stepping, recent, custom);
  const activityEnd = range.to < today ? range.to : today;
  const customValid = range.from <= range.to && rangeDays(range) <= 3660 && range.from >= "1900-01-01";
  // On a Friday the week so far is compared with Monday to Friday of the other week.
  const { elapsed, compared: compare } = elapsedRanges(range, comparison === "year"
    ? { from: lastYear(range.from), to: lastYear(range.to) }
    : previousRange(period, customValid ? range : { from: today, to: today }, today, stepping, recent), today);
  const { profiles } = useContext(OwnMoves);
  const { current, former } = useMemo(() => {
    const owned = logs.filter((log) => log.kind === "log" && log.owner === subject);
    const slice = (span: Range) => owned.filter((log) => log.data.date >= span.from && log.data.date <= span.to);
    const own = subject === self ? profiles : [];
    return { current: summarize(customValid ? slice(range) : [], data?.rows ?? [], "all", maxFormula, own),
      former: comparison === "none" || !customValid ? undefined : summarize(slice(compare), data?.rows ?? [], "all", maxFormula, own) };
  }, [logs, subject, self, profiles, range.from, range.to, compare.from, compare.to, data, comparison, customValid, maxFormula]);
  const focus = metric === "volume" ? current.total.volume / (customValid ? rangeDays(elapsed) : 1) : current.total[metric];
  const formerFocus = former && (metric === "volume" ? former.total.volume / rangeDays(compare) : former.total[metric]);
  const max = Math.max(1, focus, formerFocus ?? 0);
  const scoreUnit = metrics[metric].unit + (metric === "volume" ? "/天" : "");
  const shiftCustom = (n: number) => setCustom({ from: offsetDate(custom.from, n * rangeDays(custom)), to: offsetDate(custom.to, n * rangeDays(custom)) });
  const navigate = (n: number) => period === "custom" ? shiftCustom(n) : setStepping(stepping + n);
  // One-line range title. Week, recent and custom ranges show years only outside the current year,
  // and keep the end year when the range crosses one.
  const thisYear = today.slice(0, 4);
  const rangeTitle = period === "year" || period === "quarter" || period === "month" ||
    (range.from.slice(0, 4) === thisYear && range.to.slice(0, 4) === thisYear)
    ? periodLabel(period, range)
    : range.from + " 至 " + (range.from.slice(0, 4) === range.to.slice(0, 4) ? range.to.slice(5) : range.to);
  return <div className="stats-page stats-dashboard">
    <div className="stats-top card padded">
      <div className="stats-periods" role="group" aria-label="统计周期">{periods.map(([value, title]) => <button type="button" key={value} aria-pressed={period === value} onClick={() => { setPeriod(value); setStepping(0); }}>{title}</button>)}</div>
      {period === "recent" && <label className="stats-compare-select">最近天数<select value={recent} onChange={(event) => { setRecent(Number(event.target.value)); setStepping(0); }}>
        {[7, 30, 90, 365].map((days) => <option key={days} value={days}>{days} 天</option>)}
      </select></label>}
      {period === "custom" && <div className="stats-dates">
        <label>开始日期<DateInput max={today} value={custom.from} onDate={(from) => setCustom({ ...custom, from })} /></label>
        <label>结束日期<DateInput min={custom.from} max={today} value={custom.to} onDate={(to) => setCustom({ ...custom, to })} /></label>
      </div>}
      <div className="stats-range-row">
        <div className="period-stepper">
          <button className="icon-button" aria-label="上一周期" disabled={!customValid || range.from < "1901-01-01"} onClick={() => navigate(-1)}><ChevronLeft size={19} /></button>
          <div><strong>{rangeTitle}</strong><span>{range.from} — {range.to}</span></div>
          <button className="icon-button" aria-label="下一周期" disabled={!customValid || (period === "custom" ? offsetDate(range.to, rangeDays(range)) > today : stepping >= 0)} onClick={() => navigate(1)}><ChevronRight size={19} /></button>
        </div>
        {partner && <div className="stats-people" role="group" aria-label="统计对象">
          <button type="button" aria-pressed={subject === self} onClick={() => setPerson(self)}>我</button>
          <button type="button" aria-pressed={subject === partner.id} aria-label={"搭子 " + partner.name} title={"搭子 · " + partner.name}
            onClick={() => setPerson(partner.id)}><span>{partner.name}</span></button>
        </div>}
      </div>
    </div>
    {subject !== self && partnerFrom && range.from < partnerFrom && <p className="card padded muted" role="note">
      你或搭子开启了「仅显示最近 3 天」，这里只统计 {partnerFrom} 起的训练。</p>}
    {!customValid ? <p className="card padded" role="alert">请选择有效日期，范围最长 10 年。</p> : <>
      <section className="stats-tiles stats-summary-tiles" aria-label="本期训练数据">{(Object.keys(metrics) as Metric[]).map((id) => {
        const item = metrics[id]; const Icon = metricIcons[id]; const value = current.total[id];
        const old = former?.total[id]; const diff = value - (old ?? 0);
        return <div className={"card metric stats-metric" + (id === "volume" ? " stats-metric-lead" : "")} key={id}>
          <div className="stats-metric-title"><span>{item.label}{id === "sessions" && " / 天数"}</span><i aria-hidden="true"><Icon size={17} /></i></div>
          <strong><span>{displayNumber(value)}</span><small>{item.unit}{id === "sessions" && " · " + current.daily.size + " 天"}</small></strong>
          {former && <span>{former.total.sessions ? "较对比期 " + (diff > 0 ? "+" : "") + displayNumber(diff) + " " + item.unit : "对比期暂无记录"}</span>}
        </div>;
      })}</section>
      <section className="card padded stats-panel stats-summary">
        <div className="stats-section-heading"><h2>周期对比</h2><div className="stats-summary-selects">
          <MetricSelect value={metric} set={setMetric} label="对比指标" />
          <select aria-label="比较范围" value={comparison} onChange={(e) => setComparison(e.target.value as typeof comparison)}>
            <option value="previous">上一周期</option><option value="year">上年同期</option><option value="none">关闭对比</option>
          </select>
        </div></div>
        {former && elapsed.to < range.to && <p className="muted stats-description">按本期已过去的 {rangeDays(elapsed)} 天对比。</p>}
        <div className="stats-comparisons">{([{ label: "本期", span: elapsed, value: focus, active: current.total.sessions }, ...(former ? [{ label: "对比期", span: compare, value: formerFocus!, active: former.total.sessions }] : [])]).map((item) =>
          <div className="stats-comparison" key={item.label}>
            <div><span>{item.label}</span><strong>{item.active ? displayNumber(item.value) : "—"} <small>{scoreUnit}</small></strong></div>
            <progress value={item.value} max={max} aria-label={item.label + " " + metrics[metric].label} />
            <span>{item.span.from} — {item.span.to}{!item.active && " · 暂无记录"}</span>
          </div>)}</div>
      </section>
      <Trend selected={trend} set={setTrend} current={current} comparison={former} range={elapsed} compare={compare} />
      <ActivityCalendar key={subject + "/" + activityEnd} logs={logs} owner={subject} end={activityEnd} />
      <MusclePanel key={"muscles/" + subject} current={current} loading={!data && !error} error={error}
        sex={subject === self ? undefined : partner?.anatomyVariant ?? null} onExercise={(choice) => onExercise(choice, subject)} />
      <Performance key={subject} year={today.slice(0, 4)} current={current} comparison={former} onExercise={(choice) => onExercise(choice, subject)}
        pinned={subject === self ? pinned : undefined} savePins={subject === self ? savePins : undefined} />
    </>}
  </div>;
}

function lastYear(date: string) {
  const year = Number(date.slice(0, 4)) - 1;
  const monthDay = date.slice(4);
  const leap = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  return year + (monthDay === "-02-29" && !leap ? "-02-28" : monthDay);
}
