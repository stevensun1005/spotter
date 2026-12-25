"use client";

import { ChevronLeft, ClipboardList } from "lucide-react";

export function TrainingNotice({ loading, unavailable, signIn, finished, onBack, onDetails, onRetry }: {
  loading: boolean; unavailable?: boolean; signIn?: string; onRetry: () => void; finished?: boolean; onBack: () => void; onDetails?: () => void;
}) {
  return <main className="training-page" aria-label="训练记录">
    <div className="training-shell">
      <header className="training-header">
        <button className="button subtle" onClick={onBack}><ChevronLeft size={18} /> 返回</button>
        <h1>训练记录</h1>
      </header>
      <section className="training-notice" aria-live="polite">
        <span className="tile mint"><ClipboardList size={22} /></span>
        <h2>{finished ? "这次训练已打卡" : loading ? "正在读取训练草稿" : signIn ? "登录后继续这次训练" : unavailable ? "暂时读不到训练草稿" : "找不到这次训练草稿"}</h2>
        {finished && onDetails && <button className="button primary" onClick={onDetails}>查看打卡</button>}
        {!loading && !finished && signIn && <><p className="muted">训练草稿保存在你的账号和这个浏览器里。</p>
          <a className="button primary" href={signIn}>登录</a></>}
        {!loading && !finished && !signIn && unavailable && <button className="button primary" onClick={onRetry}>重试</button>}
        {!loading && !finished && <button className="button outline" onClick={onBack}>返回训练计划</button>}
      </section>
    </div>
  </main>;
}
