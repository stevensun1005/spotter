"use client";

import { useCallback, useEffect, useRef, useState } from "react";
import { ClientError, send } from "@/shared/client";
import { libraryItem, type LibraryItem, type LibraryRow } from "./model";
import type { CarbTrainingWeek } from "@/features/nutrition/nutrition-planning-schema";
import type { RecentMealFood } from "@/features/nutrition/recent-foods";

function matches(a: LibraryItem, b: LibraryItem) {
  if (a.kind !== b.kind) return false;
  if (a.kind === "exercise" && b.kind === "exercise") return a.item.name === b.item.name;
  if (a.kind === "protein-warehouse") return true;
  if (a.kind === "targets" || a.kind === "nutrition-plan" || a.kind === "schedule" || a.kind === "stats-pins" || a.kind === "protein-preference" || a.kind === "body-profile") return true;
  return "id" in a && "id" in b && a.id === b.id;
}

/** `body` reads the body section. `{ since }` limits it to readings from that day on, plus the newest earlier weigh-in day. */
export function useLibrary(enabled: boolean, date?: string, body: boolean | { since: string } = false, carbWeek = false) {
  const url = "/api/library" + (body ? "?section=body" + (body === true ? "" : "&since=" + encodeURIComponent(body.since))
    : date ? "?date=" + encodeURIComponent(date) + (carbWeek ? "&carbWeek=1" : "") : "");
  const [state, setState] = useState<{ url: string; loaded: boolean; rows: LibraryRow[]; recentMeals?: RecentMealFood[]; carbTraining?: CarbTrainingWeek; error: string }>();
  const revision = useRef(0);
  const currentUrl = useRef(url);
  useEffect(() => { currentUrl.current = url; }, [url]);
  const load = useCallback(async (signal?: AbortSignal, background = false) => {
    const generation = ++revision.current;
    if (!enabled) return;
    try {
      const response = await fetch(url, { cache: "no-store", signal });
      if (!response.ok) throw new Error();
      const { rows, recentMeals, carbTraining } = await response.json() as {
        rows: LibraryRow[]; recentMeals?: RecentMealFood[]; carbTraining?: CarbTrainingWeek;
      };
      if (!signal?.aborted && generation === revision.current) setState({ url, loaded: true, rows, recentMeals, carbTraining, error: "" });
    } catch {
      if (!signal?.aborted && generation === revision.current) {
        // An open form keeps its records and what was typed when only a reread in the background fails.
        setState((prev) => background && prev?.url === url && prev.loaded ? prev : ({ url, loaded: prev?.url === url && prev.loaded, rows: prev?.url === url ? prev.rows : [],
          recentMeals: prev?.url === url ? prev.recentMeals : undefined,
          carbTraining: prev?.url === url ? prev.carbTraining : undefined, error: "云端记录读取失败，请重试。" }));
      }
    }
  }, [enabled, url]);

  useEffect(() => {
    const abort = new AbortController();
    void load(abort.signal);
    return () => abort.abort();
  }, [load]);

  /**
   * After a conflict the copy on this page is out of date. Without an answer the change may be stored all the same.
   * Both read the stored records, so the page shows them and the next form starts from them.
   */
  function reread(reason: unknown): never {
    // Another day may be open by now. Reading this one again would cancel its request.
    if (currentUrl.current !== url) throw reason;
    if (!(reason instanceof ClientError) || reason.status === 409 || reason.status >= 500) void load(undefined, true);
    throw reason;
  }

  /** Saves one item and returns its new revision, for a form that stays open and may be saved again. */
  async function commit(item: LibraryItem, expected?: string | null, expectedOwner?: string) {
    if (!enabled) throw new Error("登录后可以保存记录。");
    const valid = libraryItem.safeParse(item);
    if (!valid.success) throw new Error("请检查字段长度、数值或视频链接。");
    const response = await send("/api/library", { action: "save", data: valid.data, revision: expected, expectedOwner }).catch(reread);
    const { updated } = await response.json() as { updated: string };
    // Another day may be open by now. It has its own request and must not be replaced by this one.
    if (currentUrl.current !== url) return updated;
    revision.current++;
    setState((prev) => ({ url, loaded: prev?.url === url && prev.loaded, error: "", recentMeals: prev?.url === url ? prev.recentMeals : undefined,
      carbTraining: prev?.url === url ? prev.carbTraining : undefined, rows: [
      { ...valid.data, updated: updated ?? new Date().toISOString() },
      ...(prev?.url === url ? prev.rows : []).filter((row) => !matches(row, valid.data)),
    ] }));
    void load();
    return updated;
  }

  async function save(...input: Parameters<typeof commit>) { await commit(...input); }

  async function remove(kind: "template" | "nutrition" | "food", id: string, expected?: string) {
    await send("/api/library", { action: "remove", kind, id, revision: expected }).catch(reread);
    if (currentUrl.current !== url) return;
    revision.current++;
    setState((prev) => prev && { ...prev, rows: prev.rows.filter((row) => row.kind !== kind || row.id !== id) });
    if (kind !== "template" && date) void load();
  }

  return { rows: state?.url === url ? state.rows : [], recentMeals: state?.url === url ? state.recentMeals ?? [] : [], error: state?.url === url ? state.error : "",
    carbTraining: state?.url === url ? state.carbTraining : undefined,
    loading: enabled && state?.url !== url, loaded: state?.url === url && state.loaded, load, save, commit, remove };
}
