"use client";

import { useEffect, useEffectEvent, useRef } from "react";

export type AppPage<View extends string = string, Setting extends string = string> = { view: View; setting?: Setting };
type Entry = { spotterPage: AppPage; spotterFrom?: AppPage; spotterStep?: string; spotterScroll?: number };

const samePage = (a?: AppPage, b?: AppPage) => a?.view === b?.view && a?.setting === b?.setting;
const readEntry = (state: unknown) => (state as Entry | null)?.spotterPage ? state as Entry : undefined;

/** How each open detail, such as one friend, closes itself. */
const details = new Map<string, () => void>();
/** The entry on screen. When Back is pressed the browser has already moved to another one. */
let shown: Entry | undefined;
/** Where the page was scrolled to before the next one started at its top. */
let scrolled = 0;

function push(entry: Entry) {
  window.history.replaceState({ ...window.history.state as object, spotterScroll: scrolled }, "");
  window.history.pushState(entry, "");
  shown = entry;
}

const scrollAfterRender = (top = 0) => requestAnimationFrame(() => window.scrollTo({ top }));

/** Back was used for something else than leaving, such as closing a dialog. The entry comes back and the page stays where it was. */
function stay(entry: Entry, at = scrolled) {
  window.history.pushState(entry, "");
  shown = entry;
  scrollAfterRender(at);
}

/** Closes the top dialog the way Escape does, so an unsaved form still asks first. */
function closeTopDialog() {
  const top = [...document.querySelectorAll<HTMLDialogElement>("dialog:modal")].at(-1);
  top?.dispatchEvent(new Event("cancel", { cancelable: true }));
  return Boolean(top);
}

/**
 * Gives each page of the app an entry in the browser history, so Back leads to the page before it and not out of the app.
 * The address stays the same. `active` is false while a workout is open, because a workout has its own address.
 */
export function usePageHistory<Page extends AppPage>({ view, setting }: Page, active: boolean, show: (page: Page) => void) {
  const page = useRef<AppPage>(undefined);
  const returning = useRef(false);
  const showPage = useEffectEvent((next: AppPage) => show(next as Page));

  useEffect(() => {
    if (!active) return;
    const next: AppPage = { view, setting };
    const state = window.history.state as unknown;
    const entry = readEntry(state);
    if (!page.current && entry && view === "today" && !samePage(entry.spotterPage, next)) {
      // After a reload the entry still knows its page. An address that asks for a page, such as a sign-in result, has set it already.
      page.current = entry.spotterPage;
      shown = entry;
      showPage(entry.spotterPage);
      if (entry.spotterStep) window.history.back();
    } else if (!page.current || samePage(page.current, next)) {
      page.current = next;
      if (entry && samePage(entry.spotterPage, next)) shown = entry;
      else window.history.replaceState(shown = { ...state as object, spotterPage: next }, "");
    } else if (entry?.spotterFrom && samePage(entry.spotterFrom, next)) {
      page.current = next;
      returning.current = true;
      window.history.back();
    } else {
      push({ spotterPage: next, spotterFrom: page.current });
      page.current = next;
    }
  }, [active, view, setting]);

  useEffect(() => {
    const move = (event: PopStateEvent) => {
      const next = readEntry(event.state);
      const left = shown;
      const pressed = returning.current;
      returning.current = false;
      if (!next || !page.current) return;
      shown = next;
      const detail = left?.spotterStep;
      if (samePage(next.spotterPage, page.current)) {
        // A tab opens at its top. The settings list keeps its place.
        if (pressed) scrollAfterRender(next.spotterPage.view === "settings" ? next.spotterScroll : 0);
        if (!left || !detail || next.spotterStep === detail || !details.has(detail)) return;
        if (closeTopDialog()) { stay(left); return; }
        const at = scrolled;
        details.get(detail)?.();
        scrollAfterRender(next.spotterScroll);
        // A detail with unsaved changes asks first and stays open.
        window.setTimeout(() => { if (details.has(detail)) stay(left, at); });
        return;
      }
      if (closeTopDialog()) { stay(left ?? { spotterPage: page.current, spotterFrom: next.spotterPage }); return; }
      page.current = next.spotterPage;
      showPage(next.spotterPage);
      scrollAfterRender(next.spotterScroll);
      // The detail of this entry is no longer open.
      if (next.spotterStep && !details.has(next.spotterStep)) window.history.back();
    };
    const scroll = () => { scrolled = window.scrollY; };
    window.addEventListener("popstate", move);
    window.addEventListener("scroll", scroll, { passive: true });
    return () => {
      window.removeEventListener("popstate", move);
      window.removeEventListener("scroll", scroll);
    };
  }, []);
}

/** A detail inside a page, such as one friend, closes on Back before the page itself does. */
export function useBackStep(open: boolean, close: () => void) {
  const step = useRef<string>(undefined);
  const closeDetail = useEffectEvent(close);
  useEffect(() => {
    if (!open) {
      if (step.current && readEntry(window.history.state)?.spotterStep === step.current) window.history.back();
      step.current = undefined;
      return;
    }
    const id = crypto.randomUUID();
    // The page that opened with this detail gets its entry first.
    const timer = window.setTimeout(() => {
      const spotterPage = readEntry(window.history.state)?.spotterPage;
      if (!spotterPage) return;
      step.current = id;
      details.set(id, () => closeDetail());
      push({ spotterPage, spotterStep: id });
    });
    return () => { window.clearTimeout(timer); details.delete(id); };
  }, [open]);
}
