"use client";

import { useEffect, useSyncExternalStore, type ComponentType } from "react";

/** `failures` counts the tries somebody was waiting for. */
type Late<Value> = { value?: Value; loading?: boolean; failures: number };
const notLoaded: Late<never> = { failures: 0 };
const starts: (() => Promise<void>)[] = [];

/**
 * Something the first screen does not need, kept out of the first script. It loads when a component asks for it, or
 * earlier through `loadLateModules`, so later page changes stay immediate and work without a connection.
 */
export function lateModule<Value>(load: () => Promise<Value>) {
  let current: Late<Value> = notLoaded;
  let pending: Promise<void> | undefined;
  let awaited = false;
  const listeners = new Set<() => void>();
  const change = (next: Late<Value>) => { current = next; listeners.forEach((notify) => notify()); };
  function fetchValue() {
    if (current.value) return Promise.resolve();
    if (pending) return pending;
    change({ ...current, loading: true });
    return pending = load().then((value) => change({ value, failures: 0 }), () => {
      pending = undefined;
      change({ failures: current.failures + Number(awaited) });
    });
  }
  const start = () => { awaited = true; return fetchValue(); };
  const subscribe = (notify: () => void) => { listeners.add(notify); return () => { listeners.delete(notify); }; };
  starts.push(fetchValue);
  function useLate(wanted = true): Late<Value> {
    const late = useSyncExternalStore(subscribe, () => current, () => notLoaded);
    useEffect(() => { if (wanted) void start(); }, [wanted]);
    return late;
  }
  return { start, useLate };
}

/** A page as a late module. One that stays mounted while hidden passes `active`, and waits until it is active. */
export function lateView<Props extends object>(load: () => Promise<ComponentType<Props>>) {
  const { start, useLate } = lateModule(load);
  return function LateView(props: Props & { active?: boolean }) {
    const { value: View, loading, failures } = useLate(props.active !== false);
    if (View) return <View {...props} />;
    if (loading || !failures) return <p className="card padded empty-copy" role="status">正在载入…</p>;
    // A page opened before an update asks for a script that the server no longer has. Only a refresh helps then.
    return <section className="card padded feature-stack" role="alert">
      <p>这一页没有载入成功。请检查网络后重试；如果还是不行，请刷新网页。</p>
      <div className="plan-actions">
        <button className="button outline small" type="button" onClick={() => void start()}>重试</button>
        {failures > 1 && <button className="button outline small" type="button" onClick={() => window.location.reload()}>刷新网页</button>}
      </div>
    </section>;
  };
}

/** Adds other work, such as a data file, to what `loadLateModules` does. */
export const loadLater = (start: () => Promise<void>) => { starts.push(start); };

/** Loads every late module one after the other while the browser has nothing else to do. */
export function loadLateModules() {
  let stopped = false;
  const run = async () => { for (const start of starts) { if (stopped) return; await start(); } };
  const timer = setTimeout(() => {
    // Safari has no requestIdleCallback.
    if ("requestIdleCallback" in window) window.requestIdleCallback(() => void run(), { timeout: 3000 });
    else void run();
  }, 300);
  return () => { stopped = true; clearTimeout(timer); };
}
