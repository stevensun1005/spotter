"use client";

import { useContext, useMemo, useState } from "react";
import { Bookmark, Check, Pencil, Share2 } from "lucide-react";
import { Dialog, displayNumber, VideoLink } from "@/shared/ui";
import { asDate, datedLabel } from "@/shared/dates";
import { effortText, prescriptionText } from "@/features/plans/prescription";
import { useWorkoutPreferences } from "@/features/settings/workout-prefs";
import { sessionTotals, type Session } from "@/features/training/model";
import { formatCardioDuration } from "@/features/training/cardio";
import { parsePlanMove } from "@/features/exercises/move-name";
import { fromCatalogue, useCatalogue } from "@/features/exercises/open-gym";
import { OwnMoves } from "@/features/exercises/own-moves";
import { Anatomy, type AnatomyVariant } from "@/features/exercises/anatomy";
import { exerciseTempo, tempoNotationHint } from "@/features/exercises/tempo";
import { summarize } from "@/features/stats/model";
import { EditLog } from "./edit-log";
import { ShareCard } from "@/features/share/share-card";
import { HeartPanel } from "@/features/heart/heart-panel";
import type { WhoopStatus } from "@/features/heart/whoop";
import { kindLabels } from "@/features/training/set-row";
import { ProteinCheck, ProteinProductSummary } from "@/features/training/protein-check";
import type { ProteinProduct } from "@/features/training/protein";
import type { TrainingEntry } from "@/shared/state";

export function LogDetail({ log, close, own, whoop, onTemplate, onEdit, today, share, trackProtein,
  proteinProducts, defaultProteinProductId, pendingSync, signedOut, syncProblem, onRetrySync, onDiscard, sex }: {
  log: TrainingEntry; close: () => void; own: boolean; whoop?: WhoopStatus; onTemplate?: () => void;
  today?: string; onEdit?: (from: TrainingEntry, next: Session) => Promise<void>; trackProtein?: boolean; pendingSync?: boolean; signedOut?: boolean;
  /** Why the server refused this check-in. It then waits for the user instead of being sent again. */
  syncProblem?: string; onRetrySync?: () => void; onDiscard?: () => void;
  proteinProducts?: readonly ProteinProduct[];
  defaultProteinProductId?: string;
  share?: { name: string; owner: string; logs: TrainingEntry[] };
  sex?: AnatomyVariant | null;
}) {
  // The record as it was when 编辑记录 was pressed. A newer copy that arrives meanwhile must not be written over.
  const [editing, setEditing] = useState<TrainingEntry>();
  const [sharing, setSharing] = useState(false);
  const [discarding, setDiscarding] = useState(false);
  const { data: catalogue } = useCatalogue();
  const { effortScale } = useWorkoutPreferences();
  const { profiles } = useContext(OwnMoves);
  const { volume, sets } = sessionTotals(log.data);
  const muscles = useMemo(() => summarize([log], catalogue?.rows ?? [], "all", undefined, own ? profiles : []).primary.regions,
    [catalogue, log, own, profiles]);
  if (sharing && own && share) return <ShareCard log={log} {...share} sex={sex ?? undefined} close={() => setSharing(false)} />;
  if (editing && onEdit && today) return <EditLog original={editing.data} today={today} cancel={() => setEditing(undefined)} save={async (next) => {
    await onEdit(editing, next);
    setEditing(undefined);
  }} />;
  const canShare = own && share;
  const cardio = log.data.cardio;
  const canTemplate = !cardio && onTemplate;
  return <Dialog title={log.data.plan.title} className="log-detail-dialog" onClose={close}>
    <div className="dialog-body log-detail-body">
      <header className="log-overview">
        <p className="muted">{datedLabel(log.data.date, today ?? asDate())} · {log.data.plan.category}</p>
        {cardio ? <div className="totals">
          <div><strong>{cardio.durationSeconds === undefined ? "—" : formatCardioDuration(cardio.durationSeconds)}</strong><span>实际时长</span></div>
          {cardio.incline?.value !== undefined && <div><strong>{cardio.incline.value}</strong><span>{cardio.incline.kind === "percent" ? "坡度 %" : "跑步机档位"}</span></div>}
          {cardio.distanceKm !== undefined && <div><strong>{cardio.distanceKm}</strong><span>距离 km</span></div>}
          {cardio.speedKmh !== undefined && <div><strong>{cardio.speedKmh}</strong><span>速度 km/h</span></div>}
        </div> : <div className="totals">
          <div><strong>{log.data.minutes}</strong><span>分钟</span></div>
          <div><strong>{sets}</strong><span>完成组数</span></div>
          <div><strong>{displayNumber(volume)}</strong><span>容量 kg</span></div>
        </div>}
      </header>
      {own && (trackProtein && onEdit && !pendingSync
        ? <ProteinCheck checked={log.data.proteinShake === true} product={log.data.proteinProduct} products={proteinProducts}
          defaultProteinProductId={defaultProteinProductId}
          save={(proteinShake, proteinProduct) => onEdit(log, { ...log.data, proteinShake, proteinProduct })} />
        : log.data.proteinShake && log.data.proteinProduct && <ProteinProductSummary product={log.data.proteinProduct} />)}
      {log.data.note && <p className="note">{log.data.note}</p>}
      {log.data.plan.video && <VideoLink url={log.data.plan.video} />}
      {pendingSync && !syncProblem && <p className="muted" role="status">已在本机打卡，{signedOut ? "重新登录后" : "联网后"}自动同步</p>}
      {syncProblem && <section className="sync-notice" role="alert">
        <strong>这次打卡没有保存到云端</strong>
        <p>{syncProblem}记录目前只在这个浏览器里。</p>
        {discarding ? <div><span>删除后无法恢复。</span>
          <button className="button outline small" type="button" onClick={() => setDiscarding(false)}>保留</button>
          <button className="button primary small" type="button" onClick={onDiscard}>确认删除</button>
        </div> : <div>
          <button className="button outline small" type="button" onClick={() => setDiscarding(true)}>删除这次打卡</button>
          <button className="button primary small" type="button" onClick={onRetrySync}>重试上传</button>
        </div>}
      </section>}
      {own && !pendingSync && <HeartPanel id={log.id} session={log.data} whoopResult={whoop} />}
      {Object.keys(muscles).length > 0 && <details className="card padded">
        <summary>肌群分布</summary><Anatomy weights={muscles} showIntensity sex={sex} />
      </details>}
      {log.data.plan.exercises.length > 0 && <section className="log-exercises" aria-label="训练动作">
        <h3>训练动作</h3>
        {log.data.plan.exercises.map((item, i) => {
          const { name, cue } = parsePlanMove(item.name);
          const choice = { ...item, name, cue: item.cue ?? cue };
          const tempo = exerciseTempo(choice, fromCatalogue(catalogue, choice), log.data.plan.category);
          const prescription = prescriptionText(item, effortScale);
          if (!log.data.rows[i].some((line) => line.done)) return <div className="log-move" key={i}><strong>{name}</strong><p className="muted"><small>这次没有完成</small></p></div>;
          return <div className="log-move" key={i}><strong>{name}</strong>
            {prescription && <p className="muted"><small>计划处方：{prescription}</small></p>}
            <p className="muted" title={tempo.numeric ? tempoNotationHint : undefined}><small>{tempo.label} {tempo.text}</small></p>
            {log.data.rows[i].map((line, j) => line.done && <div key={j}>
              <span>第 {j + 1} 组{line.kind ? " · " + kindLabels[line.kind] : ""}</span>
              <span>{line.seconds ? line.seconds + " 秒" + (line.weight ? " · " + line.weight + " " + item.unit : "") :
                line.right ? "左 " + line.weight + " " + item.unit + " × " + line.reps + " · 右 " + line.right.weight + " " + item.unit + " × " + line.right.reps :
                line.weight + " " + item.unit + " × " + line.reps + " 次"}{line.rpe === undefined ? "" : " · " + effortText(line.rpe, effortScale)}</span>
              <Check size={16} />
            </div>)}
          </div>;
        })}
      </section>}
    </div>
    {(canTemplate || onEdit || canShare) && <div className="dialog-footer log-detail-actions">
      {onEdit && <button className="button primary small" type="button" onClick={() => setEditing(log)}><Pencil size={16} /> 编辑记录</button>}
      {canTemplate && <button className="button outline small" type="button" onClick={canTemplate}><Bookmark size={16} /> 另存为模板</button>}
      {canShare && <button className="button outline small" type="button" onClick={() => setSharing(true)}><Share2 size={16} /> 分享训练</button>}
    </div>}
  </Dialog>;
}
