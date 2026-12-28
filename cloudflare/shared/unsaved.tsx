"use client";

import { Fragment, useState } from "react";

/**
 * A form with unsaved changes asks before it closes, and one that is being saved stays open, so a failure is not missed.
 * `question` takes the place of the buttons in the dialog footer, where it is always on screen.
 */
export function useUnsaved({ changed, busy = false, close, text = "改动还没有保存，关闭会放弃这次修改。" }: {
  changed: () => boolean; busy?: boolean; close: () => void; text?: string;
}) {
  const [leaving, setLeaving] = useState(false);
  function leave() {
    if (busy) return;
    if (changed()) setLeaving(true);
    else close();
  }
  // The key keeps these buttons from turning into the ones they replace while they are being pressed.
  const question = leaving && <Fragment key="unsaved">
    <p className="dialog-notice" role="alert">{text}</p>
    <button type="button" className="button outline" disabled={busy} onClick={close}>放弃并关闭</button>
    <button type="button" className="button primary" onClick={() => setLeaving(false)}>继续编辑</button>
  </Fragment>;
  return { leave, question };
}
