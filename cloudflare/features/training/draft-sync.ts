import type { Session } from "./model";

type Known = { base?: string; sent?: Session };

/**
 * What this browser knows about the stored copy of each unfinished workout: the stamp it was last saved to or loaded from,
 * and the copy sent last without an answer. Kept next to the drafts, so a reload does not take this browser's own save for
 * a change made on another device.
 */
export function makeDraftSync(key: string) {
  let known: Map<string, Known> | undefined;
  let kept: string[] = [];

  function all() {
    if (known) return known;
    known = new Map();
    try {
      const saved = JSON.parse(window.localStorage.getItem(key) || "{}") as Record<string, Known | null> | null;
      for (const [id, item] of Object.entries(saved ?? {})) {
        if (!item || typeof item !== "object") continue;
        known.set(id, { base: typeof item.base === "string" ? item.base : undefined, sent: item.sent });
      }
      kept = [...known.keys()];
    } catch { /* Without storage this is known only while the page is open. */ }
    return known;
  }
  function write() {
    const items = kept.flatMap((id) => { const item = all().get(id); return item ? [[id, item] as const] : []; });
    try {
      if (items.length) window.localStorage.setItem(key, JSON.stringify(Object.fromEntries(items)));
      else window.localStorage.removeItem(key);
    } catch { /* See above. */ }
  }

  return {
    base(id: string) { return all().get(id)?.base; },
    /** The server's copy has this stamp now. */
    stored(id: string, updated: string) { all().set(id, { base: updated }); write(); },
    /** Returns the copy that was sent before this one and never answered. */
    sending(id: string, data: Session) {
      const item = all().get(id);
      all().set(id, { ...item, sent: data });
      write();
      return item?.sent;
    },
    /** Only workouts with unsaved changes need to survive a reload. */
    keep(ids: string[]) { all(); kept = ids; write(); },
  };
}
