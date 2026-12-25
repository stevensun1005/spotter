"use client";

import { useState } from "react";
import { ChevronRight, MonitorSmartphone } from "lucide-react";
import { signOutOthersEndpoint } from "@/features/auth/paths";
import { errorText, send } from "@/shared/client";
import { Dialog } from "@/shared/ui";

export function SignOutOthers({ owner }: { owner: string }) {
  const [open, setOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [done, setDone] = useState(false);
  const [error, setError] = useState("");

  async function signOut() {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      await send(signOutOthersEndpoint, { expectedOwner: owner });
      setDone(true);
      setOpen(false);
    } catch (reason) { setError(errorText(reason)); }
    finally { setBusy(false); }
  }

  return <>
    <button type="button" className="settings-row" onClick={() => { setError(""); setOpen(true); }}>
      <span className="settings-icon" data-tone="slate"><MonitorSmartphone size={18} aria-hidden="true" /></span>
      <span><strong>退出其他设备</strong><small role="status">{done ? "其他设备已退出，这台设备保持登录" : "手机丢失或借用过别人的电脑时使用"}</small></span>
      <ChevronRight className="settings-arrow" size={17} aria-hidden="true" />
    </button>
    {open && <Dialog title="退出其他设备？" onClose={() => { if (!busy) setOpen(false); }}>
      <div className="dialog-body feature-stack">
        <p>其他浏览器和 iPhone 需要重新登录，在那之前不再收到推送。这台设备保持登录。</p>
        <p>还没同步的训练会留在原设备上，重新登录后继续上传。</p>
        {error && <p className="inline-error" role="alert">{error}</p>}
      </div>
      <div className="dialog-footer">
        <button type="button" className="button outline" disabled={busy} onClick={() => setOpen(false)}>取消</button>
        <button type="button" className="button primary" disabled={busy} onClick={() => void signOut()}>{busy ? "正在退出…" : "退出其他设备"}</button>
      </div>
    </Dialog>}
  </>;
}
