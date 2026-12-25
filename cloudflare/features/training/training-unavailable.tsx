import { ClipboardList, RotateCw } from "lucide-react";

/** Shown in place of plans, history or statistics until the account's records have been read once. */
export function TrainingUnavailable({ loading, retry }: { loading: boolean; retry: () => void }) {
  return <section className="card empty-state" role="status">
    <span className="tile mint"><ClipboardList size={22} aria-hidden="true" /></span>
    <h3>{loading ? "正在读取训练记录…" : "暂时读不到训练记录"}</h3>
    {!loading && <>
      <p className="muted">云端的计划和打卡没有改动。请检查网络后重试。</p>
      <button className="button outline small" type="button" onClick={retry}><RotateCw size={16} aria-hidden="true" /> 重试</button>
    </>}
  </section>;
}
