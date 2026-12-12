"use client";

import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { Ban, Ellipsis } from "lucide-react";
import { errorText, send } from "@/shared/client";
import { avatar, Dialog } from "@/shared/ui";
import { reportDetailsLimit, reportReasonLabels, reportReasons, type BlockedPerson, type ReportReason, type SafetyState } from "./safety-model";

const endpoint = "/api/friends";
const blockEffect = "拉黑后，你们的好友、搭子和教练关系会立即解除，互相搜索不到对方，对方也无法再向你发送申请。对方不会收到通知。";

type Person = { id: string; name: string };
type Step = "menu" | "block" | "report" | "reported";

async function change(owner: string, body: Record<string, unknown>) {
  const response = await send(endpoint, { ...body, expectedOwner: owner });
  return await response.json() as SafetyState;
}

export function PersonSafety({ owner, person, compact = false, disabled = false, onBlocked }: {
  owner: string; person: Person; compact?: boolean; disabled?: boolean; onBlocked: (message: string) => void;
}) {
  const [step, setStep] = useState<Step>();
  const [reason, setReason] = useState<ReportReason>("harassment");
  const [details, setDetails] = useState("");
  const [alsoBlock, setAlsoBlock] = useState(true);
  const [blocked, setBlocked] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const length = Array.from(details.trim()).length;

  function open(next: Step) {
    setError("");
    setStep(next);
  }

  function close() {
    if (busy) return;
    const finished = step === "reported" && blocked;
    setStep(undefined);
    setError("");
    if (finished) onBlocked("举报已提交，并已拉黑" + person.name + "。");
  }

  async function block() {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      await change(owner, { action: "block", id: person.id });
      setStep(undefined);
      onBlocked("已拉黑" + person.name + "。");
    } catch (cause) { setError(errorText(cause)); }
    finally { setBusy(false); }
  }

  async function report() {
    if (busy || length > reportDetailsLimit) return;
    setBusy(true);
    setError("");
    try {
      await change(owner, { action: "report", id: person.id, reason, details: details.trim() || undefined, block: alsoBlock });
      setBlocked(alsoBlock);
      setDetails("");
      setStep("reported");
    } catch (cause) { setError(errorText(cause)); }
    finally { setBusy(false); }
  }

  const failure = error && <p className="inline-error" role="alert">{error}</p>;
  const dialog = step === "menu" ? <Dialog title={person.name} onClose={close}>
    <div className="dialog-body feature-stack">
      <button className="button outline" type="button" onClick={() => open("report")}>举报</button>
      <button className="button outline friend-block" type="button" onClick={() => open("block")}>拉黑</button>
    </div>
  </Dialog> : step === "block" ? <Dialog title={"拉黑" + person.name + "？"} onClose={close}>
    <div className="dialog-body feature-stack"><p>{blockEffect}</p><p className="muted">之后可以在「好友 → 权限设置 → 黑名单」解除，解除后不会自动恢复原来的关系。</p>{failure}</div>
    <div className="dialog-footer"><button className="button outline" type="button" disabled={busy} onClick={close}>取消</button>
      <button className="button subtle" type="button" disabled={busy} onClick={() => void block()}>确认拉黑</button></div>
  </Dialog> : step === "report" ? <Dialog title={"举报" + person.name} onClose={close}>
    <form onSubmit={(event) => { event.preventDefault(); void report(); }}>
      <div className="dialog-body form-fields">
        <label>举报原因<select value={reason} disabled={busy} onChange={(event) => setReason(event.target.value as ReportReason)}>
          {reportReasons.map((key) => <option key={key} value={key}>{reportReasonLabels[key]}</option>)}
        </select></label>
        <label>补充说明（可不填）<textarea rows={3} value={details} disabled={busy} placeholder="发生了什么、大概在什么时候"
          aria-describedby="friend-report-hint" onChange={(event) => setDetails(event.target.value)} /></label>
        <p className={length > reportDetailsLimit ? "inline-error" : "muted"} id="friend-report-hint">{length} / {reportDetailsLimit}</p>
        <label className="toggle-label"><input type="checkbox" checked={alsoBlock} disabled={busy}
          onChange={(event) => setAlsoBlock(event.target.checked)} /> 同时拉黑对方</label>
        <p className="muted">举报内容只交给训练搭子的维护者核实，不会告诉对方是谁举报的。</p>
        {failure}
      </div>
      <div className="dialog-footer"><button className="button outline" type="button" disabled={busy} onClick={close}>取消</button>
        <button className="button primary" disabled={busy || length > reportDetailsLimit}>提交举报</button></div>
    </form>
  </Dialog> : step === "reported" ? <Dialog title="举报已提交" onClose={close}>
    <div className="dialog-body feature-stack"><p>维护者会核实这条举报，并对违规账号做出处理。</p>
      <p className="muted">{blocked ? "已同时拉黑" + person.name + "。" : "需要时还可以随时拉黑对方。"}</p></div>
    <div className="dialog-footer"><button className="button primary" type="button" onClick={close}>知道了</button></div>
  </Dialog> : null;

  return <>
    {compact
      ? <button className="icon-button friend-safety-more" type="button" disabled={disabled} aria-label={"举报或拉黑" + person.name}
        onClick={() => open("menu")}><Ellipsis size={18} aria-hidden="true" /></button>
      : <div className="friend-safety">
        <button className="text-button" type="button" disabled={disabled} onClick={() => open("report")}>举报</button>
        <button className="text-button friend-block" type="button" disabled={disabled} onClick={() => open("block")}>拉黑</button>
      </div>}
    {dialog && createPortal(dialog, document.body)}
  </>;
}

export function BlockedPeople({ owner }: { owner: string }) {
  const [people, setPeople] = useState<BlockedPerson[]>();
  const [attempt, setAttempt] = useState(0);
  const [busy, setBusy] = useState("");
  const [error, setError] = useState("");

  useEffect(() => {
    const abort = new AbortController();
    void fetch(endpoint + "?section=blocked", { cache: "no-store", signal: abort.signal }).then(async (response) => {
      const data = await response.json().catch(() => null) as Partial<SafetyState> & { error?: string } | null;
      if (abort.signal.aborted) return;
      if (!response.ok || !Array.isArray(data?.blocked)) throw new Error(data?.error || "黑名单暂时无法读取。");
      setPeople(data.blocked);
      setError("");
    }).catch((reason) => { if (!abort.signal.aborted) setError(errorText(reason, "黑名单暂时无法读取。")); });
    return () => abort.abort();
  }, [owner, attempt]);

  async function unblock(person: BlockedPerson) {
    if (busy) return;
    setBusy(person.id);
    setError("");
    try { setPeople((await change(owner, { action: "unblock", id: person.id })).blocked); }
    catch (reason) { setError(errorText(reason)); }
    finally { setBusy(""); }
  }

  return <section className="card padded feature-stack friend-blocked">
    <div className="friend-record-heading"><span className="tile lilac"><Ban size={18} aria-hidden="true" /></span><h2>黑名单</h2></div>
    <p className="muted">被拉黑的人搜索不到你，也无法向你发送好友、搭子或教练申请。解除后不会自动恢复原来的关系。</p>
    {error && <div className="feature-stack"><p className="inline-error" role="alert">{error}</p>
      {!people && <button className="button outline" type="button" onClick={() => { setError(""); setAttempt((value) => value + 1); }}>重新读取</button>}</div>}
    {!people && !error && <p className="muted" role="status">正在读取黑名单…</p>}
    {people?.length === 0 && <p className="empty-copy">没有拉黑任何人。</p>}
    {!!people?.length && <ul className="friend-people-list">{people.map((person) => <li className="friend-person-line" key={person.id}>
      <span className="avatar lime" aria-hidden="true">{avatar(person.name)}</span>
      <span><strong>{person.name}</strong><small className="muted"> {new Date(person.blockedAt).toLocaleDateString("zh-CN", { year: "numeric", month: "numeric", day: "numeric" })} 拉黑</small></span>
      <button className="button outline small" type="button" disabled={Boolean(busy)} onClick={() => void unblock(person)}>解除拉黑</button>
    </li>)}</ul>}
  </section>;
}
