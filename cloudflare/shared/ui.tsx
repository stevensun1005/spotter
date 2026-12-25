"use client";

import { useEffect, useRef, useSyncExternalStore, type ReactNode } from "react";
import { Check, CirclePlay, ExternalLink, X } from "lucide-react";

export const displayNumber = (value: number) => new Intl.NumberFormat("zh-CN", { maximumFractionDigits: 1 }).format(value);

export const avatar = (name: string) => Array.from(name.trim())[0]?.toUpperCase() || "我";

// Everything outside an open dialog is hidden from screen readers, so each dialog repeats the current toast for them.
let announced = "";
const announcementListeners = new Set<() => void>();
const useAnnouncement = () => useSyncExternalStore((listener) => {
  announcementListeners.add(listener);
  return () => { announcementListeners.delete(listener); };
}, () => announced, () => "");

export function Toast({ text }: { text: string }) {
  const toast = useRef<HTMLDivElement>(null);
  useEffect(() => {
    announced = text;
    announcementListeners.forEach((listener) => listener());
    // A popover shown last sits above any open dialog.
    toast.current?.hidePopover?.();
    if (text) toast.current?.showPopover?.();
  }, [text]);
  return <>
    <p className="sr-only" role="status">{text}</p>
    <div ref={toast} className="toast" aria-hidden="true" popover="manual" hidden={!text}><Check size={17} />{text}</div>
  </>;
}

export function Dialog({ title, onClose, children, className = "" }: {
  title: string; onClose: () => void; children: ReactNode; className?: string;
}) {
  const dialog = useRef<HTMLDialogElement>(null);
  const announcement = useAnnouncement();
  useEffect(() => {
    const opener = document.activeElement;
    dialog.current?.showModal();
    return () => { if (opener instanceof HTMLElement && opener.isConnected) opener.focus({ preventScroll: true }); };
  }, []);
  // Dialogs nested in this one and file inputs send their own cancel and close events through here.
  return <dialog ref={dialog} className={`dialog ${className}`} aria-label={title}
    onCancel={(event) => { if (event.target === event.currentTarget) { event.preventDefault(); onClose(); } }}
    onClose={(event) => {
      // Browsers close a dialog on the second Escape even when its owner refuses, for example while it is saving.
      if (event.target === event.currentTarget && event.currentTarget.isConnected && !event.currentTarget.open) event.currentTarget.showModal();
    }}>
    <div className="dialog-heading"><h2>{title}</h2><button className="icon-button" aria-label="关闭" onClick={onClose}><X /></button></div>
    {children}
    <p className="sr-only" role="status">{announcement}</p>
  </dialog>;
}

export function VideoLink({ url }: { url: string }) {
  return <a className="button outline" href={url} target="_blank" rel="noopener noreferrer"><CirclePlay size={18} /> 打开跟练视频 <ExternalLink size={14} /></a>;
}
