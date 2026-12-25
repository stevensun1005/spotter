"use client";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { Line, LineChart, XAxis, YAxis, Tooltip, ResponsiveContainer, CartesianGrid } from "recharts";
import { ArrowLeft, Trash2 } from "lucide-react";
import { ClientError, errorText } from "@/shared/client";
import { offsetDate } from "@/shared/dates";
import { useLibrary } from "@/features/library/use-library";
import { circumferenceMeasurements, compositionMeasurements, measurements, type BodyMetric } from "./measurements";
import { readBodyInputs, takenAt, type AnatomyVariant } from "./profile";
import { bodyNumber, BodyProfileForm } from "./profile-form";

const rowsPerPage = 30;
const spans = [["近三个月", 92], ["近半年", 183], ["近一年", 366], ["全部", Infinity]] as const;

export function BodyView({ enabled, today, revision, onGoals, onProfileSaved }: {
  /** Changes when the page may be behind the account, as after returning to the tab. */
  enabled: boolean; today: string; revision: number;
  /** Back to 营养目标, when its form asked for these numbers. */
  onGoals?: () => void;
  onProfileSaved?: (sex: AnatomyVariant | undefined) => void;
}) {
  const body = useLibrary(enabled, undefined, true);
  const { load } = body;
  const shownRevision = useRef(revision);
  useEffect(() => {
    if (shownRevision.current === revision) return;
    shownRevision.current = revision;
    void load(undefined, true);
  }, [load, revision]);
  const [metric, setMetric] = useState<BodyMetric>("weight");
  const [date, setDate] = useState(today);
  const [value, setValue] = useState("");
  const [id, setId] = useState("");
  // The copy that the form was filled from. A reading that was changed or deleted elsewhere is not written over.
  const [editedRevision, setEditedRevision] = useState("");
  // Kept until the reading is stored, so a retry after a lost reply cannot add it twice.
  const [newId, setNewId] = useState(() => crypto.randomUUID());
  const [removing, setRemoving] = useState("");
  const [shown, setShown] = useState(rowsPerPage);
  const [chosenSpan, setSpan] = useState<number>();
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState("");
  const profileRow = body.rows.find((row) => row.kind === "body-profile");
  const bodyInputs = readBodyInputs(body.rows, today);
  const details = measurements[metric];
  const showValue = (amount: number) => [bodyNumber.format(amount), details.unit].filter(Boolean).join(" ");
  const rows = body.rows.flatMap((row) => {
    if (row.kind !== "nutrition") return [];
    if (row.entry.type === "weight" && metric === "weight") return [{ date: row.date, id: row.id, value: row.entry.kg, updated: row.updated, taken: takenAt(row) }];
    if (row.entry.type === "measurement" && row.entry.metric === metric) return [{ date: row.date, id: row.id, value: row.entry.value, updated: row.updated, taken: takenAt(row) }];
    return [];
  }).sort((a, b) => a.date.localeCompare(b.date) || a.taken.localeCompare(b.taken));
  const latest = rows.at(-1);
  const covered = rows.length ? (Date.parse(today) - Date.parse(rows[0].date)) / 86_400_000 : 0;
  // Several years in one chart hide the last weeks, so it starts with a year.
  const span = chosenSpan ?? (covered > 366 ? 366 : Infinity);
  const from = Number.isFinite(span) ? offsetDate(today, -span) : "";
  const points = rows.filter((row) => row.date >= from).map((row) => ({ value: row.value, at: Date.parse(row.date) }));
  const months = points.length > 1 && points[points.length - 1].at - points[0].at > 300 * 86_400_000;
  const dayOf = (at: number) => new Date(at).toISOString().slice(0, 10);
  // The date of a corrected reading must not carry over to the next new one.
  function stopEditing() {
    if (id) setDate(today);
    setId(""); setValue("");
  }
  async function save(event: FormEvent) {
    event.preventDefault();
    if (busy) return;
    setBusy(true); setStatus("");
    try {
      await body.save({ kind: "nutrition", id: id || newId, date, entry: metric === "weight"
        ? { type: "weight", kg: Number(value) } : { type: "measurement", metric, value: Number(value) } }, id ? editedRevision : undefined);
      stopEditing(); setNewId(crypto.randomUUID()); setStatus("已保存到云端");
    } catch (error) {
      if (id && error instanceof ClientError && error.status === 409) { stopEditing(); setStatus("这条记录已在另一处变更，已重新读取。请核对后再修改。"); }
      else setStatus(errorText(error));
    } finally { setBusy(false); }
  }
  async function remove(row: typeof rows[number]) {
    if (busy) return;
    setBusy(true); setStatus("");
    try {
      await body.remove("nutrition", row.id, row.updated);
      if (id === row.id) stopEditing();
      setRemoving(""); setStatus("已删除 " + row.date + " 的记录");
    } catch (error) {
      if (error instanceof ClientError && error.status === 409) { void body.load(); setStatus("这条记录已在另一处变更，已重新读取。请核对后再删除。"); }
      else setStatus(errorText(error));
    } finally { setBusy(false); }
  }
  return <div className="feature-stack">
    {onGoals && <button type="button" className="settings-back" onClick={onGoals}><ArrowLeft size={18} aria-hidden="true" />返回营养目标</button>}
    <BodyProfileForm {...bodyInputs} today={today} revision={profileRow?.updated} enabled={enabled && !body.loading && !body.error}
      save={async (values) => {
        await body.save({ kind: "body-profile", values }, profileRow?.updated ?? null);
        onProfileSaved?.(values.sex);
      }} />
    <section className="card padded feature-stack">
      <div className="section-head"><h2>记录身体测量</h2></div>
      <form className="form-fields" onSubmit={save}>
        <label>测量项目<select value={metric} onChange={(e) => { setMetric(e.target.value as BodyMetric); stopEditing(); setShown(rowsPerPage); setNewId(crypto.randomUUID()); setRemoving(""); setStatus(""); }}>
          <option value="weight">{measurements.weight.name}</option>
          <optgroup label="身体成分">{Object.entries(compositionMeasurements).map(([key, item]) => <option key={key} value={key}>{item.name}</option>)}</optgroup>
          <optgroup label="围度">{Object.entries(circumferenceMeasurements).map(([key, item]) => <option key={key} value={key}>{item.name}</option>)}</optgroup>
        </select></label>
        <div className="field-grid">
          <label>测量日期<input type="date" value={date} max={today} required onChange={(e) => setDate(e.target.value)} /></label>
          <label>{details.name}{details.unit && `（${details.unit}）`}<input type="number" inputMode="decimal" step="0.01" min={details.min} max={details.max} value={value} onChange={(e) => setValue(e.target.value)} required /></label>
        </div>
        <div className="exercise-toolbar">
          {id && <button type="button" className="button outline" onClick={() => { stopEditing(); setStatus(""); }}>取消编辑</button>}
          <button className="button primary" disabled={!enabled || busy}>{id ? "更新记录" : "保存测量"}</button>
        </div>
      </form>
      {status && <p role="status">{status}</p>}
      {!enabled && <p className="muted">登录后可以查看和记录身体数据。</p>}
    </section>
    <section className="card padded feature-stack">
      <div className="section-head"><h2>{details.name}趋势</h2>{latest && <strong>{showValue(latest.value)}</strong>}</div>
      {body.error && <button className="button outline" onClick={() => void body.load()}>{body.error}</button>}
      {!rows.length && <p className="stats-empty">{body.loading ? "正在读取…" : "暂无测量记录。"}</p>}
      {rows.length > 0 && <>
        {covered > 92 && <div className="segmented" role="group" aria-label="曲线范围">{spans.filter(([, days], index) => index === 0 || days === Infinity || covered > spans[index - 1][1]).map(([label, days]) =>
          <button key={label} type="button" aria-pressed={span === days} onClick={() => setSpan(days)}>{label}</button>)}</div>}
        {!points.length ? <p className="stats-empty">这段时间没有测量记录。</p> :
        <div className="stats-chart" role="img" aria-label={details.name + "变化曲线"}><ResponsiveContainer width="100%" height="100%">
          <LineChart data={points} margin={{ top: 15, right: 13, bottom: 0, left: -12 }}>
            <CartesianGrid vertical={false} strokeDasharray="3 3" stroke="var(--stroke)" />
            <XAxis dataKey="at" type="number" scale="time" domain={["dataMin", "dataMax"]} tickFormatter={(at) => months ? dayOf(at).slice(0, 7) : dayOf(at).slice(5)} minTickGap={24} stroke="var(--muted)" tick={{ fill: "var(--muted)" }} /><YAxis domain={["auto", "auto"]} stroke="var(--muted)" tick={{ fill: "var(--muted)" }} />
            <Tooltip contentStyle={{ background: "var(--card)", borderColor: "var(--stroke)" }} itemStyle={{ color: "var(--text)" }} labelFormatter={(at) => dayOf(Number(at))} formatter={(value) => [showValue(Number(value)), details.name]} />
            <Line dataKey="value" stroke="var(--ink, #2c6b4a)" strokeWidth={2.5} dot={points.length <= 60} isAnimationActive={false} />
          </LineChart>
        </ResponsiveContainer></div>}
        {[...rows].reverse().slice(0, shown).map((row) => <div key={row.id} className="list-line">
          <div><strong>{showValue(row.value)}</strong><small>{row.date}</small></div>
          {removing === row.id ? <div className="nutrition-row-actions">
            <button type="button" className="button outline small" disabled={busy} onClick={() => void remove(row)}>确认删除</button>
            <button type="button" className="button subtle small" disabled={busy} onClick={() => setRemoving("")}>取消</button>
          </div> : <div className="nutrition-row-actions">
          <button type="button" className="button outline small" disabled={busy} onClick={() => { setRemoving(""); setId(row.id); setEditedRevision(row.updated); setDate(row.date); setValue(String(Math.round(row.value * 100) / 100)); setStatus("正在编辑 " + row.date + " 的记录"); }}>编辑</button>
            <button type="button" className="icon-button" aria-label={"删除 " + row.date + " 的" + details.name} disabled={busy} onClick={() => setRemoving(row.id)}><Trash2 size={16} aria-hidden="true" /></button>
          </div>}
        </div>)}
        {rows.length > shown && <button type="button" className="button outline" onClick={() => setShown(shown + rowsPerPage)}>显示更多</button>}
      </>}
    </section>
  </div>;
}
