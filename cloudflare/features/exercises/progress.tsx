"use client";

import { useEffect, useRef, useState } from "react";
import { darkTheme, onThemeChange } from "@/shared/canvas-theme";
import { displayNumber } from "@/shared/ui";
import type { ExerciseSession } from "./history";

const charts: { label: string; unit: string; color: string; dark: string; value: (row: ExerciseSession) => number | null }[] = [
  { label: "总容量", unit: "kg", color: "#9e5331", dark: "#eda27f", value: (row: ExerciseSession) => row.volume },
  { label: "完成组数", unit: "组", color: "#7466aa", dark: "#b7abec", value: (row: ExerciseSession) => row.sets.length },
  { label: "最大重量", unit: "kg", color: "#42694c", dark: "#93d0a3", value: (row: ExerciseSession) => row.weight },
  { label: "估算 1RM", unit: "kg", color: "#2a658a", dark: "#8cc4ea", value: (row: ExerciseSession) => row.max },
];

/** A session with no set of 1 to 10 repetitions has no estimate. It is left out instead of drawn as 0 kg. */
const measured = (rows: ExerciseSession[], metric: typeof charts[number]) => rows.flatMap((row) => {
  const value = metric.value(row);
  return value === null ? [] : [{ date: row.date, value }];
});

function Plot({ rows, metric }: { rows: ReturnType<typeof measured>; metric: typeof charts[number] }) {
  const ref = useRef<HTMLCanvasElement>(null);
  const values = rows.map(({ value }) => value);
  const floor = Math.min(...values);
  const ceiling = Math.max(...values);
  useEffect(() => {
    const canvas = ref.current;
    if (!canvas) return;
    const draw = () => {
      const ctx = canvas.getContext("2d");
      if (!ctx) return;
      const color = darkTheme() ? metric.dark : metric.color;
      const { clientWidth: width, clientHeight: height } = canvas;
      const scale = window.devicePixelRatio || 1;
      canvas.width = width * scale; canvas.height = height * scale;
      ctx.scale(scale, scale);
      const xs = values.map((_, index) => values.length === 1 ? width / 2 : 9 + index * (width - 18) / (values.length - 1));
      const ys = values.map((value) => ceiling === floor ? height / 2 : height - 11 - (value - floor) * (height - 22) / (ceiling - floor));
      ctx.strokeStyle = darkTheme() ? "#3d4d42" : "#e2e9dd";
      ctx.setLineDash([4, 4]);
      for (const y of [12, height / 2, height - 12]) { ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(width, y); ctx.stroke(); }
      ctx.setLineDash([]);
      ctx.lineWidth = 2;
      ctx.strokeStyle = color;
      ctx.beginPath();
      xs.forEach((x, index) => { if (index === 0) ctx.moveTo(x, ys[index]); else ctx.lineTo(x, ys[index]); });
      ctx.stroke();
      for (const [index, x] of xs.entries()) { ctx.fillStyle = color; ctx.beginPath(); ctx.arc(x, ys[index], 3, 0, Math.PI * 2); ctx.fill(); }
    };
    draw();
    const observer = new ResizeObserver(draw);
    observer.observe(canvas);
    const stopWatching = onThemeChange(draw);
    return () => { observer.disconnect(); stopWatching(); };
  }, [values, floor, ceiling, metric.color, metric.dark]);
  return <section className="exercise-plot">
    <div><strong>{metric.label}</strong><span>{displayNumber(values.at(-1) ?? 0)} {metric.unit} · 最近一次</span></div>
    <canvas ref={ref} role="img" aria-label={metric.label + "趋势，从 " + rows[0].date + " 至 " + rows.at(-1)?.date} />
    <div><span>{rows[0].date}</span><span>{rows.at(-1)?.date}</span></div>
  </section>;
}

/** `assisted`: the weight is the help of the machine, so a larger one is not a record. */
export function ExerciseProgress({ history, assisted }: { history: ExerciseSession[]; assisted?: boolean }) {
  const years = [...new Set(history.map((item) => item.date.slice(0, 4)))];
  const [year, setYear] = useState("all");
  const filtered = year === "all" ? history : history.filter((item) => item.date.startsWith(year));
  const rows = [...filtered].reverse();
  const plots = charts.filter(({ label }) => !assisted || label !== "最大重量" && label !== "估算 1RM").map((metric) => ({ metric, points: measured(rows, metric) }));
  if (!rows.length) return <p className="empty-copy">完成这个动作的打卡后，就能在这里查看变化。</p>;
  return <div className="feature-stack">
    <label className="exercise-period">时间范围<select value={year} onChange={(event) => setYear(event.target.value)}><option value="all">全部</option>{years.map((item) => <option key={item}>{item}</option>)}</select></label>
    <div className="exercise-records">{plots.filter(({ metric }) => metric.unit === "kg").map(({ metric, points }) => <div key={metric.label}><small>{metric.label}纪录</small><strong>{points.length
      ? <>{displayNumber(Math.max(...points.map(({ value }) => value)))} <small>kg</small></> : "—"}</strong></div>)}</div>
    {plots.map(({ metric, points }) => points.length > 0 && <Plot key={metric.label} rows={points} metric={metric} />)}
    <p className="muted">{assisted ? "这个动作填写的是器械给的助力，越大越轻松，所以不显示最大重量和 1RM。" : "1RM 由 1–10 次的负重组估算，分侧动作按单侧较高值计算。"}</p>
  </div>;
}
