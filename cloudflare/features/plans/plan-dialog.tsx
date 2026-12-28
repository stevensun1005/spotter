"use client";

import { useState, type ReactNode } from "react";
import { Check } from "lucide-react";
import { signInPath } from "@/features/auth/paths";
import type { Plan } from "./model";
import { Dialog } from "@/shared/ui";
import { useUnsaved } from "@/shared/unsaved";

/** The form for a plan or a template. What was typed stays through a failed save, an expired sign-in and a stray Escape. */
export function PlanDialog({ title, data, saveLabel, busy, warning, signedOut, onClose, onSave, action, children }: {
  title: string; data: Plan; saveLabel: string; busy: boolean; warning: string; signedOut: boolean;
  onClose: () => void; onSave: () => void; action?: ReactNode; children: ReactNode;
}) {
  const [opened] = useState(data);
  const { leave, question } = useUnsaved({ busy, close: onClose, changed: () => data !== opened && JSON.stringify(data) !== JSON.stringify(opened) });

  return <Dialog title={title} className="plan-dialog" onClose={leave}>
    <form onSubmit={(event) => { event.preventDefault(); if (!busy) onSave(); }}>
      <fieldset className="feature-fields dialog-body" disabled={busy} style={{ border: 0, margin: 0 }}>{children}</fieldset>
      <div className="dialog-footer">
        {signedOut ? <p className="dialog-notice inline-error" role="alert">登录已过期。<a href={signInPath()} target="_blank">在新标签页登录</a>后回到这里再保存，填写的内容会保留。</p>
          : warning && <p className="dialog-notice inline-error" role="alert">{warning}</p>}
        {question || <>
          {action ?? <button type="button" className="button outline" onClick={leave} disabled={busy}>取消</button>}
          <button className="button primary" disabled={busy}><Check size={18} aria-hidden="true" /> {busy ? "正在保存…" : saveLabel}</button>
        </>}
      </div>
    </form>
  </Dialog>;
}
