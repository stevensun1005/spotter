"use client";

import { useCallback, useEffect, useMemo, useRef, useState, type FormEvent } from "react";
import {
  BarChart3, CalendarDays, Check, ChevronDown, ChevronLeft, ChevronRight, ClipboardList, Clock3,
  Bookmark, CalendarClock, Copy, Dumbbell, GraduationCap, House, LogIn, Play, Plus, Settings, Sparkles, Trash2, Utensils, Users,
} from "lucide-react";
import {
  examples, offsetDate, planBlank, sessionTotals, startFreeSession, startSession,
  type Entry, type Plan, type Session, type State,
} from "./workout";
import {
  cleanPlan, Dialog, draftsOrLogs, History, LogDetail, PlanFields, shortDate, VideoLink, weekdayIndex, weekdays,
  type Log,
} from "./panels";
import {
  AgentPack, BodyView, BuddyFinder, CoachingView, CoachMealPhoto, DataView, FriendsView, ImportView, NutritionView, PlanAssistant,
  ProgramView, ProteinWarehouse, SettingsContent, Stats,
} from "./late-views";
import { sameJson } from "@/shared/same-json";
import { asDate, datedLabel, momentText } from "@/shared/dates";
import { loadLateModules } from "@/shared/late-view";
import { Toast, useLostFocus } from "@/shared/ui";
import { usePageHistory } from "@/features/navigation/page-history";
import { useTrainingNavigation } from "@/features/training/navigation";
import { TrainingNotice } from "@/features/training/training-notice";
import { TrainingUnavailable } from "@/features/training/training-unavailable";
import { Workout } from "@/features/training/workout";
import { buildLoadHistory } from "@/features/training/load-progression";
import { seedSessionLoads } from "@/features/training/workout-loads";
import { TrainingLaunch } from "@/features/training/training-launch";
import type { FreeWorkoutKind } from "@/features/training/model";
import { PlanDialog } from "@/features/plans/plan-dialog";
import { ProteinCheck } from "@/features/training/protein-check";
import { defaultWorkoutProteinProduct } from "@/features/training/protein";
import type { ProteinProduct } from "@/features/training/protein";
import { PairToday } from "@/features/pair/pair-today";
import { DisconnectPair } from "@/features/pair/disconnect-pair";
import { WeekCheckins } from "@/features/pair/week-checkins";
import type { PlanAssistantMode } from "@/features/ai-coach/mode-tabs";
import { readActivitySummary } from "@/features/ai-coach/activity-summary";
import { CoachSheet, type CoachSheetSize } from "@/features/ai-coach/coach-sheet";
import { accountDeletedPath, appSessionRecoveryPath, signInPath, takeReturnPath } from "@/features/auth/paths";
import { clearDeletedAccountBrowserData, rememberSignedInAccount, signedInAccount, signedInAccountKey, workoutActivityKey, workoutClocksKey, workoutDraftsKey, workoutDraftSyncKey } from "@/features/auth/account-browser-data";
import type { OAuthNotice } from "@/features/auth/oauth-ui";
import type { WhoopStatus } from "@/features/heart/whoop";
import { ExerciseDetail } from "@/features/exercises/exercise-view";
import { AnatomySubject } from "@/features/exercises/anatomy";
import { OpenGymCatalogue } from "@/features/exercises/open-gym-catalogue";
import { blankProfile } from "@/features/library/model";
import { newCatalogMove } from "@/features/exercises/replacements";
import { OwnMoves } from "@/features/exercises/own-moves";
import type { CatalogEntry, ExerciseChoice } from "@/features/exercises/open-gym";
import { mealForNow } from "@/features/nutrition/meal-now";
import type { CoachMealRequest } from "@/features/nutrition/meal-editor";
import { saveCoachMeal } from "@/features/nutrition/coach-meal-save";
import { saveCoachProtein } from "@/features/nutrition/coach-protein-save";
import { HomeNutrition } from "@/features/nutrition/home-nutrition";
import { useNutritionPreferences } from "@/features/nutrition/nutrition-preferences";
import type { NutritionShortcut } from "@/features/nutrition/nutrition-summary";
import { EngagementDialog } from "@/features/friends/engagement-panel";
import { useContactRemarks } from "@/features/friends/remarks-client";
import { planCompletion, planCompletions } from "@/features/plans/completion";
import { planProblem } from "@/features/plans/plan-problem";
import { isFollowAlong } from "@/features/plans/model";
import { PlanSections } from "@/features/plans/plan-sections";
import { newMoveValues, startPlan } from "@/features/plans/new-plan";
import { planDisplayTitle, planWeekDay } from "@/features/plans/scheduled-title";
import { withoutTemplateLink } from "@/features/plans/template-link";

import { useLibrary } from "@/features/library/use-library";
import { PlanActions } from "@/features/plans/plan-actions";
import { MovePlan, ScheduleSettings } from "@/features/plans/schedule-view";
import { blocked, openSchedule, type MovePreview, type Schedule } from "@/features/plans/schedule";
import { checkpointClock, makeWorkoutTabClocks, pauseClock, resumeClock, workoutElapsed } from "@/features/training/clock";
import { idleSince, makeWorkoutActivity, settleIdle } from "@/features/training/idle";
import { finalizeCheckin, mergePendingCheckins, type CheckinReceipt, type CheckinUpload, type QueuedCheckin } from "@/features/training/checkin-outbox";
import { useCheckinOutbox } from "@/features/training/use-checkin-outbox";
import { applyStateChanges, type StateChanges } from "@/features/training/state-changes";
import { makeDraftSync } from "@/features/training/draft-sync";
import { mergeDrafts, sameDraft, sameProgress } from "@/features/training/merge-draft";
import { refreshDraftPlan } from "@/features/training/refresh-plan";
import { parsePlanMove } from "@/features/exercises/move-name";
import { performedPlan } from "@/features/training/performed-plan";
import { PlanSequence } from "@/features/training/plan-sequence";
import { useDisplayPreferences } from "@/features/settings/display-preferences";
import { useAccountWorkoutPreferences } from "@/features/settings/account-workout-client";
import { SettingsHub, SettingsLink, SettingsRows, type SettingsPage } from "@/features/settings/settings-hub";
import { useWorkoutReminder } from "@/features/settings/reminders";

type View = "today" | "plans" | "programs" | "assistant" | "coaching" | "stats" | "friends" | "nutrition" | "body" | "data" | "settings";
type KeyedPlan = { id: string; data: Plan; revision?: string };
type Overlay = { kind: "pair" | "launch" | "friend-sharing" | "invitation" } |
  { kind: "schedule"; restDay?: string; settings: Schedule; revision: string | null } |
  { kind: "move"; item: PlanEntry } |
  { kind: "delete"; itemId: string; label: string; type: "plan" | "draft"; revision?: string } |
  { kind: "editor"; plan: KeyedPlan } | { kind: "template"; item: KeyedPlan; editing?: boolean } |
  { kind: "session"; id: string; data: Session } | { kind: "log"; log: Log; whoop?: WhoopStatus };
type PlanEntry = Extract<Entry, { kind: "plan" }>;
const primaryTabs = [
  { id: "today", label: "今日", icon: House },
  { id: "plans", label: "训练", icon: Dumbbell },
  { id: "stats", label: "统计", icon: BarChart3 },
  { id: "friends", label: "好友", icon: Users },
] as const;
const viewNames: Record<View, string> = {
  today: "今日", plans: "训练计划", programs: "训练周期", assistant: "AI 教练", coaching: "教练与学员", stats: "统计", friends: "好友",
  nutrition: "饮食记录", body: "身体数据", data: "数据导出与导入", settings: "设置",
};
const pageTitles: Partial<Record<View, string>> = {
  programs: "训练周期", friends: "好友",
  coaching: "教练与学员", body: "身体数据", data: "数据导出与导入", settings: "设置",
};
// The page keeps its copy of the records current with small updates and reads everything again after this long.
const fullRefreshMs = 10 * 60_000;
const completedPageSize = 30;
const missedPageSize = 5;
const orphanDraftSync = "草稿已在其他设备删除，完成后另存为一次打卡";
const signedOut = "登录已过期";
const trialSync = "试用训练，不会保存";
const demoUser = { id: "demo", name: "我" };
const demoPartner = { id: "demo-partner", name: "搭子" };

function demoState(today: string): State {
  const entries: Entry[] = [[-6, "全身拉伸", 22], [-4, "下肢力量训练", 43], [-2, "核心稳定训练", 28], [0, "轻有氧跟练", 24]].map(([days, title, minutes], i) => {
    const date = offsetDate(today, days as number);
    const plan = { ...examples(date), title: String(title), minutes: Number(minutes) };
    const data: Session = {
      plan, planId: "sample-" + i, date, started: new Date(date + "T16:00:00Z").getTime(),
      minutes: Number(minutes), note: "", finishedVideo: false,
      rows: plan.exercises.map((move) => Array.from({ length: move.sets }, () => ({ weight: move.weight, reps: move.reps, seconds: 0, done: true }))),
    };
    return { id: "sample-log-" + i, owner: i === 3 ? demoPartner.id : demoUser.id, kind: "log", data, updated: date };
  });
  return { me: demoUser, room: { invite: null, partner: demoPartner }, entries };
}

function avatar(name: string) {
  return Array.from(name.trim())[0]?.toUpperCase() || "我";
}

async function post(body: unknown) {
  const response = await fetch("/api/workout", {
    method: "POST", headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body), signal: AbortSignal.timeout(12000),
  });
  if (!response.ok) {
    const data = await response.json().catch(() => null) as { error?: string; code?: string; current?: unknown } | null;
    throw Object.assign(new Error(data?.error || "云端保存失败，请重试。"), { status: response.status, code: data?.code, current: data?.current });
  }
  return response;
}

async function uploadCheckin(body: CheckinUpload): Promise<CheckinReceipt> {
  const response = await post({ action: "log", ...body });
  return response.json();
}

const message = (reason: unknown, fallback: string) =>
  reason instanceof Error && reason.name === "Error" ? reason.message : fallback;

function MovementCard({ plan, onExercise }: { plan: Plan; onExercise: (choice: ExerciseChoice) => void }) {
  // The list reads the whole exercise library, so it waits until somebody opens it.
  const [opened, setOpened] = useState(false);
  return <details className="card movement-card" onToggle={(event) => { if (event.currentTarget.open) setOpened(true); }}>
    <summary className="movement-toggle">
      <h2><span>动作清单</span><span className="movement-meta"><span className="count-label">{plan.exercises.length} 个动作</span><ChevronDown size={18} aria-hidden="true" /></span></h2>
    </summary>
    <div className="movement-content">{opened && <PlanSequence plan={plan} onExercise={onExercise} />}</div>
  </details>;
}

export default function Dashboard({ viewer, requiresSignIn, initialDate, initialWorkoutId, heartReturn, profileRef, authNotice }: {
  viewer: State["me"] | null; initialDate: string; initialWorkoutId?: string; heartReturn?: { id: string; result: WhoopStatus }; profileRef?: string;
  authNotice?: OAuthNotice; requiresSignIn: boolean;
}) {
  // The first render uses the server's date. The browser's own date replaces it as soon as the page runs.
  const [today, setToday] = useState(initialDate);
  const [selected, setSelected] = useState(initialDate);
  const knownToday = useRef(initialDate);
  const updateToday = useCallback(() => {
    const previous = knownToday.current;
    const next = asDate();
    if (next === previous) return;
    knownToday.current = next;
    setToday(next);
    // The home page follows today unless another day was chosen.
    setSelected((date) => date === previous ? next : date);
  }, []);
  const [view, setView] = useState<View>(authNotice ? "settings" : heartReturn ? "stats" : "today");
  const [settingsPage, setSettingsPage] = useState<SettingsPage | undefined>(authNotice ? "account" : undefined);
  useEffect(() => {
    if (!authNotice) return;
    const url = new URL(window.location.href);
    url.searchParams.delete("auth");
    window.history.replaceState(window.history.state, "", url);
  }, [authNotice]);
  useEffect(() => {
    // Apple and Google sign-in end here. Continue to the page that asked for the sign-in, such as a friend invite.
    const url = new URL(window.location.href);
    if (!viewer || url.searchParams.get("auth") !== "signed-in") return;
    const path = takeReturnPath();
    if (path !== "/") { window.location.replace(path); return; }
    url.searchParams.delete("auth");
    window.history.replaceState(window.history.state, "", url);
  }, [viewer]);
  const { display, changeDisplay } = useDisplayPreferences();
  const contactRemarks = useContactRemarks(viewer?.id);
  useAccountWorkoutPreferences(viewer?.id);
  const { preferences: nutritionPreferences, update: updateNutrition } = useNutritionPreferences(viewer?.id ?? "guest", !display.nutrition);
  const orderedNutritionShortcuts: NutritionShortcut[] = [...nutritionPreferences.mealOrder, "饮水", "体重"];
  const homeNutritionShortcuts = orderedNutritionShortcuts.filter((shortcut) => nutritionPreferences.homeShortcuts.includes(shortcut));
  const [nutritionShortcut, setNutritionShortcut] = useState<NutritionShortcut>();
  const [nutritionStartDate, setNutritionStartDate] = useState<string>();
  // 营养目标 sends people to 身体数据 for their height or weight. Coming back from there opens the form again.
  const [goals, setGoals] = useState<"waiting" | "open">();
  const nutritionToggle = useRef<HTMLButtonElement>(null);
  const focusNutritionToggle = useRef(false);
  const [assistantMode, setAssistantMode] = useState<PlanAssistantMode>("coach");
  const [coachSheet, setCoachSheet] = useState<CoachSheetSize>();
  const [assistantMeal, setAssistantMeal] = useState<CoachMealRequest & { fromCoach: boolean }>();
  const [assistantMealResult, setAssistantMealResult] = useState<{ id: string; owner: string; message: string }>();
  const assistantOrigin = useRef<{ view: View; setting?: SettingsPage }>({ view: "plans" });
  const [statsTab, setStatsTab] = useState<"overview" | "history">(heartReturn ? "history" : "overview");
  const [friendFocus, setFriendFocus] = useState<{ id: string; date: string }>();
  const [exerciseSelection, setExerciseSelection] = useState<{ choice: ExerciseChoice; owner?: string }>();
  const exercise = exerciseSelection?.choice;
  const setExercise = (choice?: ExerciseChoice) => setExerciseSelection(choice ? { choice } : undefined);
  const [planPick, setPlanPick] = useState<{ choice: ExerciseChoice; row?: CatalogEntry }>();
  const [targetPlan, setTargetPlan] = useState("");
  const [planTab, setPlanTab] = useState<"个人模板">();
  const [planStatus, setPlanStatus] = useState<"pending" | "completed">("pending");
  const [completedShown, setCompletedShown] = useState(completedPageSize);
  const [missedShown, setMissedShown] = useState(missedPageSize);
  const [confirmRemoveTemplate, setConfirmRemoveTemplate] = useState(false);
  const library = useLibrary(Boolean(viewer));
  const proteinFoods = useLibrary(Boolean(viewer && view === "settings" && settingsPage === "proteinWarehouse"), today);
  const reloadLibrary = library.load;
  const libraryFailed = useRef(false);
  useEffect(() => { libraryFailed.current = Boolean(library.error); }, [library.error]);
  // An exercise note or the pinned list is saved whole, so it must not be built from a library that was never read.
  const libraryReady = !viewer || library.loaded;
  const [diaryRevision, setDiaryRevision] = useState(0);
  const [returnToLog, setReturnToLog] = useState(heartReturn);
  const [state, setState] = useState<State>(() => viewer ? { me: viewer, entries: [], room: null } : demoState(initialDate));
  const [cloud, setCloud] = useState(viewer ? "正在连接" : "本机演示");
  const [recordsLoaded, setRecordsLoaded] = useState(!viewer);
  // The other pages load once the home page has its records, so they do not hold it up.
  useEffect(() => recordsLoaded ? loadLateModules() : undefined, [recordsLoaded]);
  const [overlay, setOverlay] = useState<Overlay | null>(null);
  const trainingNav = useTrainingNavigation(initialWorkoutId ?? null);
  const main = useRef<HTMLElement>(null);
  useLostFocus(main, trainingNav.id ? "training" : view);
  const [draftsReady, setDraftsReady] = useState(false);
  const [busy, setBusy] = useState(false);
  const [warning, setWarning] = useState("");
  const [toast, setToast] = useState("");
  const [invite, setInvite] = useState("");
  const [pendingDrafts, setPendingDrafts] = useState<Record<string, Session>>({});
  const pendingRef = useRef<Record<string, Session>>({});
  const deletedDrafts = useRef(new Set<string>());
  // Drafts deleted on another device that already have done sets. They stay in this browser until finished or deleted here.
  const orphanDrafts = useRef(new Set<string>());
  const saveTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const queue = useRef(Promise.resolve());
  const refreshId = useRef(0);
  const refreshing = useRef(false);
  const synced = useRef<{ tag: string; full: number }>(undefined);
  const [sessionRedirect, setSessionRedirect] = useState(false);
  const redirecting = useRef(false);
  const draftKey = workoutDraftsKey(viewer?.id ?? "demo");
  const liveClocks = useMemo(() => makeWorkoutTabClocks(workoutClocksKey(viewer?.id ?? "demo")), [viewer?.id]);
  const activity = useMemo(() => makeWorkoutActivity(workoutActivityKey(viewer?.id ?? "demo")), [viewer?.id]);
  const draftSync = useMemo(() => makeDraftSync(workoutDraftSyncKey(viewer?.id ?? "demo")), [viewer?.id]);
  const [sync, setSync] = useState("正在保存");
  const [friendInvite, setFriendInvite] = useState<string>();
  // This browser was signed in and never signed out, so the sample data needs an explanation.
  const [lapsed, setLapsed] = useState(false);
  useEffect(() => {
    if (viewer) rememberSignedInAccount(viewer.id);
    else setLapsed(Boolean(signedInAccount()));
  }, [viewer]);

  useEffect(() => {
    if (!focusNutritionToggle.current) return;
    nutritionToggle.current?.focus({ preventScroll: true });
    focusNutritionToggle.current = false;
  }, [nutritionPreferences.collapsed]);

  useEffect(() => {
    const openFriendInvite = () => {
      const code = /^#friend-invite=([a-f0-9]{32})$/i.exec(window.location.hash)?.[1];
      if (!code) return;
      setFriendInvite(code.toLowerCase());
      setView("friends");
      // Left in the address, the code would open the dialog again on every visit, and each Back would lead to it.
      window.history.replaceState(window.history.state, "", window.location.pathname + window.location.search);
    };
    openFriendInvite();
    window.addEventListener("hashchange", openFriendInvite);
    return () => window.removeEventListener("hashchange", openFriendInvite);
  }, []);

  const setPending = useCallback((next: Record<string, Session>) => {
    if (redirecting.current) return;
    pendingRef.current = next;
    setPendingDrafts(next);
    try {
      const now = Date.now();
      const snapshots = Object.fromEntries(Object.entries(next).map(([id, data]) => [id, pauseClock(data, now)]));
      localStorage.setItem(draftKey, JSON.stringify(snapshots));
    } catch { /* Browser storage may be disabled. */ }
    draftSync.keep(Object.keys(next));
  }, [draftKey, draftSync]);

  const recoverSession = useCallback((status: "expired" | "account-changed") => {
    const { pathname, search, hash } = window.location;
    const destination = appSessionRecoveryPath(requiresSignIn, status, pathname + search + hash);
    if (!destination || redirecting.current) return;
    redirecting.current = true;
    ++refreshId.current;
    setSessionRedirect(true);
    window.location.replace(destination);
  }, [requiresSignIn]);

  function finishAccountDeletion(needsAppleRevocation: boolean) {
    if (!viewer) return;
    redirecting.current = true;
    ++refreshId.current;
    pendingRef.current = {};
    setSessionRedirect(true);
    clearDeletedAccountBrowserData(viewer.id, window);
    window.location.replace(accountDeletedPath(needsAppleRevocation));
  }

  const refresh = useCallback(async () => {
    if (!viewer || redirecting.current) return;
    const generation = ++refreshId.current;
    refreshing.current = true;
    const known = synced.current && Date.now() - synced.current.full < fullRefreshMs ? synced.current : undefined;
    try {
      const response = await fetch("/api/workout?changes=1", { cache: "no-store", signal: AbortSignal.timeout(10000),
        headers: known && { "If-None-Match": known.tag } });
      if (generation !== refreshId.current) return;
      if (response.status === 401 && requiresSignIn) { recoverSession("expired"); return; }
      if (response.status === 401) { setCloud(signedOut); return; }
      if (response.status === 304) { setCloud("云端已连接"); return; }
      if (!response.ok) throw new Error();
      const next = await response.json() as State | StateChanges;
      if (generation !== refreshId.current) return;
      const tag = response.headers.get("etag");
      if ("changes" in next) {
        synced.current = known && tag ? { ...known, tag } : undefined;
        setState((current) => applyStateChanges(current, next));
        setCloud("云端已连接");
        return;
      }
      if (next.me.id !== viewer.id) { recoverSession("account-changed"); return; }
      synced.current = tag ? { tag, full: Date.now() } : undefined;
      setState(next);
      setRecordsLoaded(true);
      setCloud("云端已连接");
    } catch {
      if (generation === refreshId.current) setCloud("云端连接异常");
    } finally {
      if (generation === refreshId.current) refreshing.current = false;
    }
  }, [viewer, requiresSignIn, recoverSession]);

  const receiveCheckin = useCallback((record: QueuedCheckin) => {
    if (record.owner !== viewer?.id) return;
    ++refreshId.current;
    setState((value) => ({ ...value, entries: [record,
      ...value.entries.filter((entry) => entry.owner !== record.owner || entry.id !== record.id)] }));
    setOverlay((value) => value?.kind === "log" && value.log.owner === record.owner && value.log.id === record.id
      ? { ...value, log: record } : value);
    setToast("打卡已同步到云端");
    // The protein shake of a workout is in the food diary too.
    if (record.data.proteinShake) setDiaryRevision((value) => value + 1);
    void refresh();
  }, [viewer?.id, refresh]);
  const { pending: pendingCheckins, enqueue: enqueueCheckin, has: hasQueuedCheckin, retry: retryCheckin, discard: discardQueuedCheckin } =
    useCheckinOutbox(viewer?.id, uploadCheckin, receiveCheckin, refresh);

  const replaceDraft = useCallback((id: string, data: Session) => {
    liveClocks.remember(id, data);
    setOverlay((value) => value?.kind === "session" && value.id === id ? { ...value, data } : value);
  }, [liveClocks]);

  const flushDraft = useCallback((id: string, data: Session) => {
    if (!viewer) { setSync(trialSync); return; }
    const snapshot = pauseClock(data);
    const drop = () => {
      liveClocks.forget(id);
      const next = { ...pendingRef.current };
      delete next[id];
      setPending(next);
    };
    queue.current = queue.current.then(async () => {
      if (redirecting.current || !navigator.onLine || hasQueuedCheckin(id) || deletedDrafts.current.has(id) ||
        orphanDrafts.current.has(id) || pendingRef.current[id] !== data) return;
      setSync("正在保存");
      const previous = draftSync.sending(id, snapshot);
      try {
        const response = await post({ action: "draft", id, data: snapshot, expectedOwner: viewer.id, base: draftSync.base(id) ?? "" });
        const { updated } = await response.json() as { updated: string };
        draftSync.stored(id, updated);
        // A refresh that started before this save would put the older copy back. Ask again instead.
        if (refreshing.current) void refresh();
        if (pendingRef.current[id] === data) {
          const next = { ...pendingRef.current };
          delete next[id];
          setPending(next);
          setSync("云端已保存");
        }
        setState((current) => {
          if (current.entries.some((entry) => entry.id === id && entry.owner === viewer.id && entry.kind === "log")) return current;
          const entry: Entry = { id, data: snapshot, owner: viewer.id, kind: "draft", updated };
          return { ...current, entries: [entry, ...current.entries.filter((row) => row.id !== id || row.owner !== viewer.id)] };
        });
      } catch (reason) {
        const { status, code, current } = reason as { status?: number; code?: string; current?: { data: Session; updated: string } };
        const latest = pendingRef.current[id];
        if (code === "draft_conflict" && current && latest) {
          // Continued on another device since this copy was loaded. Keep the done sets of both and save the result.
          // When the stored copy is one this tab sent without seeing the answer, only the save has to be repeated.
          const own = previous && sameDraft(previous, current.data) || sameDraft(pauseClock(latest), current.data);
          // The copy in storage has its clock stopped. This tab knows whether it is running.
          const mine = own ? latest : liveClocks.restore(id, latest);
          const merged = own ? latest : mergeDrafts(mine, current.data);
          draftSync.stored(id, current.updated);
          setPending({ ...pendingRef.current, [id]: merged });
          if (!own) replaceDraft(id, merged);
          if (!own && !sameProgress(mine, merged)) setToast("已合并另一台设备上的训练进度");
          flushDraftRef.current(id, merged);
        } else if (code === "draft_deleted" && latest && sessionTotals(latest).sets > 0) {
          orphanDrafts.current.add(id);
          setSync(orphanDraftSync);
        } else if (status === 409) {
          drop();
          setSync(code === "draft_deleted" ? "草稿已在其他设备删除" : "已在其他设备打卡");
          void refresh();
        } else {
          setSync("草稿待同步");
          if (requiresSignIn && (status === 401 || status === 403)) void refresh();
        }
      }
    });
  }, [viewer, setPending, refresh, hasQueuedCheckin, liveClocks, requiresSignIn, replaceDraft, draftSync]);
  const flushDraftRef = useRef(flushDraft);
  useEffect(() => { flushDraftRef.current = flushDraft; }, [flushDraft]);

  const openSession = useRef<{ id: string; data: Session }>(undefined);
  useEffect(() => { openSession.current = overlay?.kind === "session" ? overlay : undefined; }, [overlay]);
  useEffect(() => {
    if (!viewer) return;
    for (const entry of state.entries) {
      // A draft with unsaved changes here goes through the conflict check when it is saved.
      if (entry.kind !== "draft" || entry.owner !== viewer.id || pendingRef.current[entry.id]) continue;
      const known = draftSync.base(entry.id);
      if (known !== undefined && entry.updated <= known) continue;
      draftSync.stored(entry.id, entry.updated);
      const open = openSession.current;
      if (known === undefined || open?.id !== entry.id) continue;
      // The open workout was continued on another device. Show its sets and keep this tab's clock going.
      const now = Date.now();
      replaceDraft(entry.id, { ...entry.data, clock: { elapsed: Math.max(workoutElapsed(open.data, now), workoutElapsed(entry.data, now)),
        runningSince: open.data.clock?.runningSince == null ? null : now } });
    }
  }, [viewer, state.entries, replaceDraft, draftSync]);

  useEffect(() => {
    let drafts: Record<string, Session> = {};
    try { drafts = JSON.parse(localStorage.getItem(draftKey) || "{}"); } catch { /* A malformed cache can be ignored. */ }
    setPending(drafts);
    setDraftsReady(true);
    const retry = () => {
      for (const [id, data] of Object.entries(pendingRef.current)) flushDraft(id, data);
    };
    retry();
    updateToday();
    if (!viewer && asDate() !== initialDate) setState(demoState(asDate()));
    void refresh();
    const timer = setInterval(() => {
      if (document.visibilityState !== "visible") return;
      void refresh(); retry(); updateToday();
      if (libraryFailed.current) void reloadLibrary();
    }, 15000);
    let woke = 0;
    // Another tab may have signed in to another account. The requests of this page would read and change that one.
    const switched = () => {
      const account = signedInAccount();
      if (!viewer || !account || account === viewer.id) return false;
      recoverSession("account-changed");
      return true;
    };
    const accountStored = (event: StorageEvent) => { if (event.key === signedInAccountKey && !switched()) void refresh(); };
    const wake = () => {
      woke = Date.now();
      if (switched()) return;
      void refresh(); void reloadLibrary(); setDiaryRevision((value) => value + 1); retry(); updateToday();
    };
    // Returning to a tab fires both focus and visibilitychange.
    const returnToTab = () => { if (Date.now() - woke >= 1000) wake(); };
    const regainVisibility = () => { if (document.visibilityState === "visible") returnToTab(); };
    window.addEventListener("online", wake);
    window.addEventListener("focus", returnToTab);
    window.addEventListener("storage", accountStored);
    if (requiresSignIn) window.addEventListener("pageshow", regainVisibility);
    document.addEventListener("visibilitychange", regainVisibility);
    return () => {
      clearInterval(timer);
      if (saveTimer.current) clearTimeout(saveTimer.current);
      window.removeEventListener("online", wake);
      window.removeEventListener("focus", returnToTab);
      window.removeEventListener("storage", accountStored);
      window.removeEventListener("pageshow", regainVisibility);
      document.removeEventListener("visibilitychange", regainVisibility);
    };
  }, [viewer, initialDate, draftKey, flushDraft, refresh, reloadLibrary, setPending, requiresSignIn, updateToday, recoverSession]);

  useEffect(() => {
    if (!toast) return;
    const timer = setTimeout(() => setToast(""), 3200);
    return () => clearTimeout(timer);
  }, [toast]);

  const { me, room } = state;
  const entries = useMemo(() => mergePendingCheckins(state.entries, pendingCheckins, me.id), [state.entries, pendingCheckins, me.id]);
  const queuedLog = overlay?.kind === "log" ? pendingCheckins.find((item) => item.owner === overlay.log.owner && item.id === overlay.log.id) : undefined;
  const pendingLog = Boolean(queuedLog);
  // An open record follows a correction that was made elsewhere.
  const shownLog = overlay?.kind === "log" ? entries.find((entry): entry is Log =>
    entry.kind === "log" && entry.owner === overlay.log.owner && entry.id === overlay.log.id) ?? overlay.log : undefined;
  const rejectedCheckins = pendingCheckins.filter((item) => item.rejected);
  useEffect(() => {
    if (!returnToLog || cloud !== "云端已连接") return;
    const log = entries.find((entry): entry is Log => entry.kind === "log" && entry.owner === me.id && entry.id === returnToLog.id);
    if (log) setOverlay({ kind: "log", log, whoop: returnToLog.result });
    setReturnToLog(undefined);
    window.history.replaceState(window.history.state, "", "/");
  }, [returnToLog, entries, cloud, me.id]);

  const partner = room?.partner;
  const partnerName = partner ? contactRemarks.values[partner.id] ?? partner.name : undefined;
  const partnerWithDetails = room?.partnerTrainingShared === false ? null : partner;
  const demo = !viewer;
  const logs = useMemo(() => entries.filter(draftsOrLogs).filter((entry) => entry.kind === "log"), [entries]);
  const ownNutritionLogs = useMemo(() => logs.filter((log) => log.owner === viewer?.id), [logs, viewer?.id]);
  const loadDate = overlay?.kind === "session" ? overlay.data.date : today;
  const loadHistory = useMemo(() => buildLoadHistory(logs.filter((log) => log.data.date <= loadDate), me.id), [logs, loadDate, me.id]);
  const plans = entries.filter((entry): entry is PlanEntry => entry.kind === "plan");
  const completions = planCompletions(logs);
  const completionFor = (item: PlanEntry) => planCompletion(completions, item, me.id, today);
  const doneByPartner = (item: PlanEntry) => item.owner !== me.id && Boolean(completions.get(item.owner)?.get(item.id));
  const pendingPlans = plans.filter((item) => !completionFor(item));
  const completedPlans = plans.filter(completionFor);
  const visiblePlans = planStatus === "completed"
    ? completedPlans.sort((a, b) => (completionFor(b)?.data.date ?? b.data.date).localeCompare(completionFor(a)?.data.date ?? a.data.date))
    : [...pendingPlans].sort((a, b) => a.data.date.localeCompare(b.data.date));
  const waitingPlans = planStatus === "pending" ? visiblePlans.filter(({ data }) => !isFollowAlong(data)) : [];
  const comingPlans = waitingPlans.filter(({ data }) => data.date >= today);
  // The newest first: last week's plan may still be trained, one of last year hardly.
  const missedPlans = waitingPlans.filter(({ data }) => data.date < today).reverse();
  const followAlongPlans = planStatus === "pending" ? visiblePlans.filter(({ data }) => isFollowAlong(data)) : [];
  const drafts = useMemo(() => {
    const ownDrafts = entries.filter(draftsOrLogs).filter((entry) => entry.kind === "draft" && entry.owner === me.id);
    return [...Object.entries(pendingDrafts), ...ownDrafts.filter((item) => !pendingDrafts[item.id]).map((item) => [item.id, item.data] as const)]
      .filter(([id]) => !logs.some((log) => log.owner === me.id && log.id === id));
  }, [entries, logs, me.id, pendingDrafts]);
  const lastRecorded = useCallback((id: string, data: Session) =>
    activity.last(id, data, state.entries.find((entry) => entry.id === id && entry.kind === "draft" && entry.owner === me.id)?.updated),
  [activity, state.entries, me.id]);
  // Saving the settled copy gives it a new stamp, so its time is noted first.
  const settle = useCallback((id: string, data: Session) => {
    const last = lastRecorded(id, data);
    const next = settleIdle(data, last, Date.now(), activity.elapsed(id, data));
    if (next !== data) activity.touch(id, next, last);
    return next;
  }, [activity, lastRecorded]);
  const routeDraft = drafts.find(([id]) => id === trainingNav.id);
  const completedWorkout = logs.find((log) => log.owner === me.id && log.id === trainingNav.id);
  const profiles = useMemo(() => library.rows.filter((item) => item.kind === "exercise").map(({ item }) => item), [library.rows]);
  const templates = library.rows.filter((item) => item.kind === "template");
  const moving = overlay?.kind === "move" ? plans.find((item) => item.id === overlay.item.id && item.owner === overlay.item.owner) ?? overlay.item : undefined;
  const proteinPreference = viewer ? library.rows.find((item) => item.kind === "protein-preference") : undefined;
  const proteinWarehouse = viewer ? library.rows.find((item) => item.kind === "protein-warehouse") : undefined;
  const proteinProducts = proteinWarehouse?.products ?? [];
  const defaultProteinProductId = proteinPreference?.defaultProductId;
  const trackProtein = Boolean(viewer && (proteinPreference?.enabled ?? proteinProducts.length > 0));
  const scheduleRow = library.rows.find((item) => item.kind === "schedule");
  const schedule = scheduleRow?.values ?? openSchedule;
  const exerciseNames = useMemo(() => [
    ...entries.filter((entry): entry is PlanEntry => entry.kind === "plan" && entry.owner === me.id).flatMap((plan) => plan.data.exercises.map((item) => item.name)),
    ...logs.filter((log) => log.owner === me.id).flatMap((log) => log.data.plan.exercises.map((item) => item.name)),
  ].map((name) => parsePlanMove(name).name), [entries, logs, me.id]);
  const ownMoves = useMemo(() => ({ profiles, names: exerciseNames }), [profiles, exerciseNames]);
  // Today and later first, then overdue plans from the newest.
  const plansToExtend = pendingPlans.filter((item) => item.owner === me.id && item.data.exercises.length < 30)
    .sort((a, b) => Number(a.data.date < today) - Number(b.data.date < today) ||
      (a.data.date < today ? b.data.date.localeCompare(a.data.date) : a.data.date.localeCompare(b.data.date)));
  const todaysPlans = pendingPlans.filter((item) => item.data.date === selected)
    .sort((a, b) => Number(b.owner === me.id) - Number(a.owner === me.id));
  const selectedPlanCompletions = completedPlans.filter((item) => item.data.date === selected);
  // Free workouts, plans made up on another day and plans deleted since then have no plan on this day.
  const selectedCheckins = logs.filter((log) => log.owner === me.id && log.data.date === selected && !selectedPlanCompletions.some((item) => completionFor(item) === log));
  const latestPartner = logs.filter((log) => log.owner === partner?.id && log.data.date <= today).sort((a, b) => b.data.date.localeCompare(a.data.date))[0];
  const partnerLastDay = room?.partnerCheckins?.reduce((last, day) => day.count > 0 && day.date <= today && day.date > last ? day.date : last, "") || latestPartner?.data.date;
  const myToday = logs.filter((log) => log.owner === me.id && log.data.date === today);
  const partnerToday = logs.filter((log) => log.owner === partner?.id && log.data.date === today);
  const buddyStatus = demo ? "signed-out" : cloud === "正在连接" ? "loading" : cloud === "云端已连接" ? "ready" : "offline";
  const recordsMissing = !recordsLoaded && <TrainingUnavailable loading={buddyStatus === "loading"} retry={() => void refresh()} />;
  // A shared plan that the partner has finished can still be done, but it is no longer the next workout.
  const current = todaysPlans.find((item) => !doneByPartner(item));
  const otherPlans = todaysPlans.filter((item) => item !== current);
  const canManageToday = current?.owner === me.id;
  const sentCheer = entries.some((entry) => entry.kind === "cheer" && entry.owner === me.id && entry.data.date === today);
  const receivedCheer = entries.some((entry) => entry.kind === "cheer" && entry.owner === partner?.id && asDate(Date.parse(entry.updated)) === today);
  const sundayFirst = display.firstWeekday === "sunday";
  const weekStart = offsetDate(selected, -((weekdayIndex(selected) + Number(sundayFirst)) % 7));
  const weekDays = sundayFirst ? [weekdays[6], ...weekdays.slice(0, 6)] : weekdays;
  const weekEnd = offsetDate(weekStart, 6);
  const weeklyCheckins = logs.filter((item) => item.owner === me.id && item.data.date >= weekStart && item.data.date <= weekEnd).length;
  useWorkoutReminder({ owner: viewer?.id ?? "", today,
    scheduled: !trainingNav.id && !overlay && pendingPlans.some((item) => item.owner === me.id && item.data.date === today), notify: setToast });
  // The records come in the order they were last changed, and an old one may have been corrected today.
  const latestOwnWorkout = logs.filter((item) => item.owner === me.id && item.data.date <= today)
    .reduce<Log | undefined>((latest, item) => !latest || item.data.date > latest.data.date ||
      item.data.date === latest.data.date && item.data.started > latest.data.started ? item : latest, undefined);

  const go = (next: View) => {
    setCoachSheet(undefined);
    setAssistantMeal(undefined);
    setView(next === "data" ? "settings" : next);
    if (next === "settings" || next === "data") setSettingsPage(next === "data" ? "data" : undefined);
    setPlanTab(undefined);
    if (next === "plans" && view !== "plans") setPlanStatus("pending");
    setWarning("");
    setFriendFocus(undefined);
    setNutritionShortcut(undefined);
    setGoals(goals === "waiting" && view === "body" && next === "nutrition" ? "open" : undefined);
    if (next === "stats" && view !== "stats") setStatsTab("overview");
    window.scrollTo({ top: 0 });
  };
  function openSetting(page?: SettingsPage) {
    setSettingsPage(page);
    window.scrollTo({ top: 0 });
  }
  usePageHistory({ view, setting: view === "settings" ? settingsPage : undefined }, !trainingNav.id && !sessionRedirect, (page) => {
    go(page.view);
    setSettingsPage(page.setting);
  });
  function openNutrition(shortcut?: NutritionShortcut) {
    go("nutrition");
    setNutritionShortcut(shortcut);
    setNutritionStartDate(undefined);
  }
  function toggleNutrition(collapsed: boolean) {
    focusNutritionToggle.current = true;
    updateNutrition({ collapsed });
  }
  function openPlanAssistant(mode: PlanAssistantMode) {
    if (view !== "assistant") assistantOrigin.current = { view, setting: settingsPage };
    setAssistantMode(mode);
    go("assistant");
  }
  function changeAssistantMode(mode: PlanAssistantMode) {
    if (mode === assistantMode) return;
    setAssistantMode(mode);
    window.scrollTo({ top: 0 });
  }
  function openMealPhoto(date = asDate(), meal = mealForNow()) {
    if (!viewer) return;
    setNutritionStartDate(date);
    setNutritionShortcut(undefined);
    const fromCoach = view === "assistant" || Boolean(coachSheet);
    if (fromCoach) {
      setAssistantMode("coach");
      if (coachSheet) setCoachSheet("full");
    } else openPlanAssistant("coach");
    setAssistantMeal({ date, meal, owner: viewer.id, id: crypto.randomUUID(), fromCoach });
  }
  function leavePlanAssistant() {
    const { view: previous, setting } = assistantOrigin.current;
    go(previous);
    if (previous === "settings") setSettingsPage(setting);
  }
  function showBuddy(date = partnerLastDay || today) {
    if (!partner) return;
    go("friends");
    setFriendFocus({ id: partner.id, date });
  }
  const open = (next: Overlay) => { setWarning(""); setOverlay(next); };
  const openScheduleSettings = (restDay?: string) =>
    open({ kind: "schedule", restDay, settings: schedule, revision: scheduleRow?.updated ?? null });
  const checkpointWorkouts = useCallback((workouts: ReadonlyMap<string, Session>) => {
    if (redirecting.current) return;
    const next = { ...pendingRef.current };
    let changed = false;
    for (const [id, data] of workouts) {
      if (!liveClocks.has(id)) continue;
      const live = liveClocks.restore(id, next[id] ?? data);
      if (live.clock?.runningSince != null) {
        next[id] = checkpointClock(settle(id, live));
        changed = true;
      }
    }
    if (changed) setPending(next);
    for (const id of workouts.keys()) if (next[id]) void flushDraft(id, next[id]);
  }, [liveClocks, setPending, flushDraft, settle]);

  useEffect(() => {
    if (busy) return;
    const checkpoint = () => {
      const workouts = new Map(drafts.filter(([id]) => liveClocks.has(id)));
      if (overlay?.kind === "session") workouts.set(overlay.id, overlay.data);
      checkpointWorkouts(workouts);
    };
    const wake = () => {
      if (overlay?.kind !== "session") return;
      const data = settle(overlay.id, overlay.data);
      if (data === overlay.data) return;
      replaceDraft(overlay.id, data);
      setPending({ ...pendingRef.current, [overlay.id]: data });
      void flushDraft(overlay.id, data);
    };
    const onVisibility = () => { if (document.visibilityState === "hidden") checkpoint(); else wake(); };
    document.addEventListener("visibilitychange", onVisibility);
    window.addEventListener("pagehide", checkpoint);
    return () => {
      document.removeEventListener("visibilitychange", onVisibility);
      window.removeEventListener("pagehide", checkpoint);
    };
  }, [overlay, busy, drafts, liveClocks, checkpointWorkouts, settle, replaceDraft, setPending, flushDraft]);

  const close = useCallback(() => {
    if (busy) return;
    if (overlay?.kind === "session") checkpointWorkouts(new Map([[overlay.id, overlay.data]]));
    setOverlay(null); setWarning("");
  }, [busy, overlay, checkpointWorkouts]);

  const activeSessionId = overlay?.kind === "session" ? overlay.id : null;

  useEffect(() => {
    if (trainingNav.id && routeDraft && activeSessionId !== trainingNav.id) {
      const [id, draft] = routeDraft;
      const data = settle(id, liveClocks.restore(id, refreshDraftPlan(draft, plans.find((plan) => plan.id === draft.planId)?.data)));
      setWarning("");
      setSync(demo ? trialSync : pendingDrafts[id] ? "草稿待同步" : "云端已保存");
      setOverlay({ kind: "session", id, data });
    } else if (!trainingNav.id && activeSessionId) {
      close();
    }
  }, [trainingNav.id, routeDraft, activeSessionId, close, demo, pendingDrafts, plans, liveClocks, settle]);

  async function act(action: () => Promise<void>) {
    if (busy) return;
    setBusy(true); setWarning("");
    try { await action(); } catch (reason) {
      const { status } = reason as { status?: number };
      if (status === 401) setCloud(signedOut);
      // The next try has to start from what the other device saved.
      if (status === 409) await refresh();
      setWarning(message(reason, "操作未保存，请检查网络后重试。"));
    }
    finally { setBusy(false); }
  }

  // Looking back at an earlier week on the home page is no wish to plan for it.
  const planningDay = selected < today ? today : selected;
  function newPlan(data = startPlan(planningDay)) {
    setPlanStatus("pending");
    open({ kind: "editor", plan: { id: crypto.randomUUID(), data } });
  }

  async function importPlans(items: KeyedPlan[], revise: boolean) {
    if (!revise) { await savePlans(items, true); return; }
    if (!viewer) throw new Error("请先登录训练搭子。");
    const owned = plans.filter((plan) => plan.owner === me.id);
    const next = items.map(({ data }) => {
      const existing = owned.filter((plan) => plan.data.title === data.title.trim());
      if (existing.length !== 1) throw new Error("找不到唯一的现有计划「" + data.title + "」。更新未保存。");
      const [plan] = existing;
      return { id: plan.id, revision: plan.updated, data: { ...data, date: plan.data.date, shared: plan.data.shared } };
    });
    if (new Set(next.map((item) => item.id)).size !== next.length) throw new Error("同一计划在这批文件里出现了多次。");
    const response = await post({ action: "plans", items: next, reviseExisting: true, expectedOwner: viewer.id });
    const { revised } = await response.json() as { revised: number };
    await refresh(); setToast("已更新 " + revised + " 个现有计划");
  }

  function openTemplate(plan = startPlan(selected), id = crypto.randomUUID(), revision?: string) {
    setConfirmRemoveTemplate(false);
    open({ kind: "template", item: { id, revision, data: { ...withoutTemplateLink(plan), title: planDisplayTitle(plan), shared: false } },
      editing: Boolean(revision) });
  }

  function planExercise(choice: ExerciseChoice, row?: CatalogEntry) {
    setExercise(undefined); setWarning(""); setTargetPlan("");
    setPlanPick({ choice, row });
  }

  function applyPlanExercise() {
    if (!planPick) return;
    // The place in a template's circuit means nothing in another plan.
    const move = { ...newCatalogMove(planPick.choice, planPick.row, newMoveValues()), block: undefined, sourceSlot: undefined };
    const plan = plansToExtend.find((item) => item.id === targetPlan);
    if (targetPlan && !plan) { setWarning("这个计划已更新，请重新选一个。"); return; }
    const next = plan ? { ...plan.data, templateId: undefined, exercises: [...plan.data.exercises, move] }
      : { ...planBlank(planningDay), title: move.name, exercises: [move] };
    setPlanPick(undefined);
    go("plans");
    if (plan) open({ kind: "editor", plan: { id: plan.id, data: next, revision: plan.updated } });
    else newPlan(next);
  }

  async function savePlans(items: KeyedPlan[], skipExisting = false, announce = true) {
    const clean = items.map((item) => ({ ...item, checked: cleanPlan(item.data) }));
    const broken = clean.findIndex((item) => !item.checked.success);
    if (broken >= 0) throw new Error((clean.length > 1 ? "第 " + (broken + 1) + " 个计划：" : "") +
      planProblem(clean[broken].data, clean[broken].checked.error?.issues ?? []));
    const ready = clean.flatMap((item) => item.checked.success ? [{ id: item.id, data: item.checked.data, revision: item.revision }] : []);
    if (viewer) {
      const reply = await post({ action: "plans", items: ready, skipExisting, expectedOwner: viewer.id });
      await refresh();
      if (skipExisting) {
        const { added, skipped } = await reply.json() as { added: number; skipped: number };
        if (announce) setToast("已导入 " + added + " 个计划" + (skipped ? "，跳过 " + skipped + " 个重复计划" : ""));
        return;
      }
    } else {
      setState((value) => ({ ...value, entries: [
        ...ready.map((item): Entry => ({ ...item, owner: me.id, kind: "plan", updated: new Date().toISOString() })),
        ...value.entries.filter((entry) => entry.owner !== me.id || !ready.some((item) => item.id === entry.id)),
      ] }));
    }
    setToast(demo ? "已添加到演示计划" : "计划已保存到云端");
  }

  async function saveCoachDraft(items: KeyedPlan[], replaced: readonly KeyedPlan[]) {
    await savePlans(items, true, false);
    const stale = replaced.flatMap(({ id, data }) => {
      const plan = plans.find((item) => item.id === id && item.owner === me.id);
      return plan ? [{ plan, untouched: sameJson(plan.data, data) && !completionFor(plan) && !drafts.some(([, draft]) => draft.planId === id) }] : [];
    });
    let kept = 0;
    for (const { plan, untouched } of stale) {
      if (!untouched) { kept++; continue; }
      try { await post({ action: "delete", id: plan.id, kind: "plan", revision: plan.updated }); }
      catch { kept++; }
    }
    if (kept < stale.length) await refresh();
    return kept;
  }

  function upsertLocalDraft(id: string, data: Session) {
    liveClocks.remember(id, data);
    const saved = checkpointClock(data);
    setPending({ ...pendingRef.current, [id]: saved });
    setSync(demo ? trialSync : orphanDrafts.current.has(id) ? orphanDraftSync : "草稿待同步");
    if (saveTimer.current) clearTimeout(saveTimer.current);
    saveTimer.current = setTimeout(() => flushDraft(id, saved), 420);
  }

  /** Continues the clock, unless the workout was left open: then the owner decides whether it ended at its last set. */
  function reopen(id: string, draft: Session) {
    const data = settle(id, liveClocks.restore(id, draft));
    if (idleSince(data, lastRecorded(id, data)) !== undefined) return data;
    const next = resumeClock(data);
    activity.touch(id, next);
    return next;
  }

  function begin(item?: PlanEntry, kind?: FreeWorkoutKind) {
    const completion = item && completionFor(item);
    if (completion) {
      open({ kind: "log", log: completion });
      return;
    }
    const existing = item && drafts.find(([, data]) => data.planId === item.id && data.date === today);
    const id = existing?.[0] ?? crypto.randomUUID();
    const data = item
      ? existing
        ? reopen(id, refreshDraftPlan(existing[1], item.data))
        : seedSessionLoads(startSession({ ...item.data, title: planDisplayTitle(item.data) }, item.id, today), loadHistory)
      : startFreeSession(today, kind);
    if (!existing || data !== existing[1]) upsertLocalDraft(id, data);
    else setSync(demo ? trialSync : pendingDrafts[id] ? "草稿待同步" : "云端已保存");
    open({ kind: "session", id, data });
    trainingNav.enter(id);
  }

  function resumeDraft(id: string, data: Session) {
    const latest = plans.find((plan) => plan.id === data.planId && plan.owner === me.id);
    const next = reopen(id, refreshDraftPlan(data, latest?.data));
    if (next !== data) upsertLocalDraft(id, next);
    else setSync(demo ? trialSync : pendingDrafts[id] ? "草稿待同步" : "云端已保存");
    open({ kind: "session", id, data: next });
    trainingNav.enter(id);
  }

  function updateSession(id: string, previous: Session, data: Session) {
    const recorded = data.rows !== previous.rows || data.plan.exercises !== previous.plan.exercises;
    // Recording another set in a workout that was left open means it goes on.
    const next = recorded && idleSince(previous, lastRecorded(id, previous)) !== undefined ? resumeClock(data) : data;
    if (recorded || next.clock !== previous.clock || next.finishedVideo !== previous.finishedVideo) activity.touch(id, next);
    setOverlay({ kind: "session", id, data: next });
    upsertLocalDraft(id, next);
  }

  async function deleteRecord(id: string, kind: "plan" | "draft", revision?: string) {
    await act(async () => {
      if (kind === "draft") {
        deletedDrafts.current.add(id);
        await queue.current;
      }
      try {
        if (viewer) await post({ action: "delete", id, kind, revision });
        if (kind === "draft") {
          liveClocks.forget(id); activity.forget(id);
          const next = { ...pendingRef.current };
          delete next[id]; setPending(next);
        }
        setState((prev) => ({ ...prev, entries: prev.entries.filter((item) => item.id !== id || item.owner !== me.id) }));
        if (viewer) void refresh();
        setOverlay(null); setToast(kind === "draft" ? "草稿已删除" : "计划已删除");
      } catch (reason) {
        deletedDrafts.current.delete(id);
        throw reason;
      }
    });
  }

  /** `endedAt` is the last recorded set of a workout that was left open. */
  async function finishSession(id: string, data: Session, endedAt?: number) {
    await act(async () => {
      const latest = settle(id, liveClocks.restore(id, pendingRef.current[id] ?? data));
      const proteinProduct = trackProtein && latest.proteinShake && !latest.proteinProduct
        ? defaultWorkoutProteinProduct(proteinProducts, defaultProteinProductId) : undefined;
      const receipt = { ...finalizeCheckin(proteinProduct ? { ...latest, proteinProduct } : latest, endedAt), updated: new Date().toISOString() };
      if (saveTimer.current) clearTimeout(saveTimer.current);
      let record: QueuedCheckin = { id, owner: me.id, kind: "log", ...receipt };
      let queued = false;
      if (viewer) {
        try {
          record = enqueueCheckin(id, receipt);
          queued = true;
        } catch (reason) {
          if (!navigator.onLine) throw reason;
          const saved = await uploadCheckin({ expectedOwner: viewer.id, id, data: receipt.data });
          record = { ...record, ...saved };
        }
      }
      liveClocks.forget(id); activity.forget(id);
      const next = { ...pendingRef.current };
      delete next[id];
      setPending(next);
      if (!queued) {
        setState((value) => ({ ...value, entries: [record,
          ...value.entries.filter((entry) => entry.owner !== me.id || entry.id !== id)] }));
        if (viewer) { void refresh(); if (record.data.proteinShake) setDiaryRevision((value) => value + 1); }
      }
      setToast(demo ? "试用训练已完成，没有保存。登录后可以记录" : queued
        ? cloud === signedOut ? "打卡已在本机保存，重新登录后自动同步" : navigator.onLine ? "打卡已在本机保存，正在同步" : "离线打卡已保存，联网后自动同步"
        : "打卡已同步到云端");
      setOverlay({ kind: "log", log: record });
      trainingNav.leave();
    });
  }

  async function saveProteinProducts(products: ProteinProduct[]) {
    if (!viewer) throw new Error("登录后可以保存蛋白粉。");
    try {
      await library.save({ kind: "protein-warehouse", products }, proteinWarehouse?.updated ?? null, viewer.id);
    } catch (reason) {
      await library.load();
      throw reason;
    }
  }

  async function saveLogEdit(log: Log, data: Session) {
    const response = await post({ action: "editLog", id: log.id, revision: log.updated, data }).catch(async (reason) => {
      if ((reason as { status?: number }).status === 409) await refresh();
      throw reason;
    });
    const changes = await response.json() as Pick<Log, "data" | "updated">;
    const next = { ...log, ...changes };
    setState((value) => ({ ...value, entries: value.entries.map((item) => item.id === log.id && item.owner === me.id ? next : item) }));
    setOverlay((value) => value?.kind === "log" && value.log.id === log.id && value.log.owner === me.id ? { ...value, log: next } : value);
    setToast("训练记录已更新");
    if (log.data.proteinShake || next.data.proteinShake) setDiaryRevision((value) => value + 1);
    void refresh();
  }

  async function copy(value: string, label: string) {
    try { await navigator.clipboard.writeText(value); setToast(label); }
    catch { setToast("请长按文本手动复制。"); }
  }

  function planActions(item: PlanEntry) {
    const editable = { id: item.id, data: item.data, revision: item.updated };
    return viewer ? <PlanActions title={item.data.title} edit={() => open({ kind: "editor", plan: editable })}
      move={completionFor(item) ? undefined : () => open({ kind: "move", item })} saveTemplate={() => openTemplate(item.data)}
      remove={() => open({ kind: "delete", itemId: item.id, label: item.data.title, type: "plan", revision: item.updated })} /> :
      <button className="button subtle small" onClick={() => open({ kind: "editor", plan: editable })}>编辑</button>;
  }

  function renderPlan(item: PlanEntry) {
    const own = item.owner === me.id;
    const completion = completionFor(item);
    const weekDay = planWeekDay(item.data);
    const fromTemplate = own && templates.some((row) => row.id === item.data.templateId);
    return <div className="plan-line" key={item.owner + ":" + item.id}>
      <span className={"tile " + (own ? "mint" : "lilac")}>{completion ? <Check size={20} /> : item.data.video ? <Play size={20} /> : <Dumbbell size={20} />}</span>
      <div><strong>{planDisplayTitle(item.data)}</strong><small>{[datedLabel(item.data.date, today), weekDay, item.data.category,
        item.data.minutes > 0 && item.data.minutes + " 分钟", fromTemplate && "模板", own ? item.data.shared && "共享" : (partnerName ?? "搭子") + "共享",
        completion?.owner === me.id ? completion.data.date === item.data.date ? "已完成" : datedLabel(completion.data.date, today) + "打卡"
          : doneByPartner(item) && (partnerName ?? "搭子") + "已完成"].filter(Boolean).join(" · ")}</small></div>
      <div className="plan-actions">{own && planActions(item)}
        <button type="button" className="button outline small" onClick={() => begin(item)}>{completion ? "查看记录" : "开始"}</button>
      </div>
    </div>;
  }

  function renderCheckin(log: Log) {
    const { plan, minutes } = log.data;
    return <div className="plan-line" key={log.id}>
      <span className="tile mint"><Check size={20} /></span>
      <div><strong>{planDisplayTitle(plan)}</strong><small>{[plan.category, minutes > 0 && minutes + " 分钟", "已完成"].filter(Boolean).join(" · ")}</small></div>
      <div className="plan-actions"><button type="button" className="button outline small" onClick={() => open({ kind: "log", log })}>查看记录</button></div>
    </div>;
  }

  const exerciseOwner = !exerciseSelection?.owner || exerciseSelection.owner === me.id ? me
    : exerciseSelection.owner === partnerWithDetails?.id ? partnerWithDetails : undefined;
  const exerciseDialog = exercise && exerciseOwner && <ExerciseDetail key={exerciseOwner.id + ":" + (exercise.catalogueId ?? exercise.name)}
    choice={exercise} close={() => setExercise(undefined)} maxFormula={display.maxFormula} sex={exerciseOwner.anatomyVariant ?? null}
    canSeePersonalDemo={viewer?.id === exerciseOwner.id}
    select={(choice) => setExerciseSelection({ choice, owner: exerciseOwner.id })} profiles={profiles} names={exerciseNames} logs={logs} owner={exerciseOwner.id}
    ready={libraryReady} save={async (item) => {
      if (!libraryReady) { void library.load(); throw new Error("还没有读到这个动作已保存的资料，请稍后再试。"); }
      const stored = library.rows.find((row) => row.kind === "exercise" && row.item.name === item.name);
      await library.save({ kind: "exercise", item }, stored?.updated ?? null);
    }} addToPlan={trainingNav.id || overlay?.kind === "template" ? undefined : planExercise} />;

  if (sessionRedirect) return <main className="content" role="status">正在验证登录状态… <a href="/">重新打开</a></main>;

  const toastNotice = <Toast text={toast} />;
  if (trainingNav.id) {
    if (overlay?.kind === "session" && overlay.id === trainingNav.id && !completedWorkout) {
      return <AnatomySubject.Provider value={me.anatomyVariant}><OwnMoves.Provider value={ownMoves}><Workout key={overlay.id} onExercise={setExercise} data={overlay.data} trackProtein={trackProtein}
        proteinProducts={proteinProducts} defaultProteinProductId={defaultProteinProductId} close={() => { close(); trainingNav.leave(); }}
        loadHistory={loadHistory}
        update={(data) => updateSession(overlay.id, overlay.data, data)} lastRecorded={lastRecorded(overlay.id, overlay.data)}
        finish={(endedAt) => void finishSession(overlay.id, overlay.data, endedAt)} error={warning} pending={busy}
        trial={demo} sync={cloud === signedOut ? "登录已过期，训练先保存在这个浏览器里" : sync} />{exerciseDialog}{toastNotice}</OwnMoves.Provider></AnatomySubject.Provider>;
    }
    return <TrainingNotice loading={!draftsReady || cloud === "正在连接" || Boolean(routeDraft)}
      unavailable={!recordsLoaded} signIn={demo ? signInPath("/training/" + trainingNav.id) : undefined} onRetry={() => void refresh()} finished={Boolean(completedWorkout)} onBack={trainingNav.leave}
      onDetails={() => {
        if (completedWorkout) open({ kind: "log", log: completedWorkout });
        trainingNav.leave();
      }} />;
  }

  const assistantPage = view === "assistant";
  const heading = pageTitles[view];
  const coachMeal = (assistantPage || coachSheet) && assistantMeal?.owner === viewer?.id ? assistantMeal : undefined;
  const activeTab = view === "programs" ? "plans"
    : view === "coaching" ? "friends" : view === "body" ? "stats" : view;
  const calendarOpen = view === "stats" && statsTab === "history";
  return <AnatomySubject.Provider value={me.anatomyVariant}><OwnMoves.Provider value={ownMoves}><div className={calendarOpen ? "app app-history" : "app"}>
    <div className="stage">
      <main ref={main} tabIndex={-1} aria-label={viewNames[view]} className={view === "today" ? "content content-today" : view === "nutrition" ? "content content-nutrition" : assistantPage ? "content content-coach" : "content"}>
        {cloud === signedOut && <section className="card sync-notice" role="alert">
          <strong>{signedOut}</strong>
          <p>重新登录前，训练和打卡只保存在这个浏览器里，其他改动无法保存。{pendingCheckins.length > 0 && "有 " + pendingCheckins.length + " 次打卡等待上传。"}</p>
          <a className="button primary small" href={signInPath()}><LogIn size={16} aria-hidden="true" /> 重新登录</a>
        </section>}
        {demo && lapsed && <section className="card sync-notice" role="alert">
          <strong>{signedOut}</strong>
          <p>现在显示的是示例数据，在这里做的训练和改动不会保存。你的记录仍在账号里，重新登录后就能看到。</p>
          <a className="button primary small" href={signInPath()}><LogIn size={16} aria-hidden="true" /> 重新登录</a>
        </section>}
        {view === "today" && <>
          <header className="home-toolbar">
            <div className="home-toolbar-start">
              {nutritionPreferences.collapsed && <button type="button" className="icon-button home-nutrition-restore" ref={nutritionToggle}
                aria-controls="today-nutrition" aria-expanded="false" aria-label="展开饮食记录" title="展开饮食记录" onClick={() => toggleNutrition(false)}>
                <Utensils size={19} aria-hidden="true" />
              </button>}
              <button className="button primary" type="button" onClick={() => open({ kind: "launch" })}>
                <Play size={17} fill="currentColor" aria-hidden="true" /> 训练
              </button>
            </div>
            <button className="icon-button home-settings" type="button" onClick={() => go("settings")} aria-label="设置" title="设置">
              <Settings size={21} aria-hidden="true" />
            </button>
          </header>
          {rejectedCheckins.length > 0 && <section className="card sync-notice" aria-label="没有保存到云端的打卡">
            <strong>{rejectedCheckins.length} 次打卡没有保存到云端</strong>
            {rejectedCheckins.map((item) => <div key={item.id}><span>{datedLabel(item.data.date, today)} · {item.data.plan.title}</span>
              <button className="button outline small" type="button" onClick={() => open({ kind: "log", log: item })}>处理</button></div>)}
          </section>}
          {Boolean(state.coachPlans) && <button className="import-callout home-coach-plans" type="button" onClick={() => go("coaching")}>
            <span className="tile lilac"><GraduationCap size={20} aria-hidden="true" /></span>
            <span><strong>教练发来 {state.coachPlans} 份计划</strong><small>预览并确认后加入你的日历</small></span><ChevronRight size={18} aria-hidden="true" /></button>}
          {demo && !lapsed && <p className="muted home-demo">正在查看示例数据，这里的训练和改动不会保存。<a href={signInPath()}>登录训练搭子</a></p>}
          <div id="today-nutrition" hidden={nutritionPreferences.collapsed}>
            {!nutritionPreferences.collapsed && <HomeNutrition key={viewer?.id ?? "guest"} owner={viewer?.id ?? ""} today={today} revision={diaryRevision}
              shortcuts={homeNutritionShortcuts} cacheEnabled={nutritionPreferences.cacheEnabled} logs={ownNutritionLogs} open={openNutrition}
              dismiss={() => toggleNutrition(true)} dismissRef={nutritionToggle} />}
          </div>
        </>}
        {heading && view !== "settings" && <div className={view === "friends" ? "page-heading friends-heading" : "page-heading"}>
          <h1>{heading}</h1>
          {view === "friends" && <button className="button outline small" type="button" onClick={() => go("coaching")}>
            <GraduationCap size={16} aria-hidden="true" /> 教练与学员
            {Boolean(state.coachPlans) && <span className="coach-waiting">{state.coachPlans}<span className="sr-only"> 份计划待接收</span></span>}
          </button>}
        </div>}

        {view === "today" && <div className="today-grid">
          {display.social && <div className="home-pair">
            <PairToday me={me} partner={partner} partnerName={partnerName} partnerHidden={room?.partnerTrainingShared === false}
              myToday={myToday} partnerToday={partnerToday} latestPartner={latestPartner} today={today} partnerLastDay={partnerLastDay}
              signedIn={!demo} loading={buddyStatus === "loading"} unavailable={buddyStatus === "offline"} busy={busy}
              sentCheer={sentCheer} receivedCheer={receivedCheer} invitation={room?.invitation} appointments={room?.appointments} onInvitation={() => open({ kind: "invitation" })} onShowLog={(log) => open({ kind: "log", log })}
              onConnect={() => open({ kind: "pair" })}
              onPartnerHistory={showBuddy}
              onCheer={() => {
                if (!viewer || !partner || !room?.connectionId) return;
                const target = { partner: partner.id, connection: room.connectionId };
                const timeZone = Intl.DateTimeFormat().resolvedOptions().timeZone || "UTC";
                void act(async () => { await post({ action: "cheer", ...target, timeZone }); updateToday(); await refresh(); setToast("已给搭子加油"); });
              }} />
          </div>}
          <div className="main-column">
            <section className="card week-card" aria-label="本周训练日期">
              <div className="section-head"><h2>训练日程</h2><div className="steppers">{selected !== today && <button className="text-button" type="button" onClick={() => setSelected(today)}>回今天</button>}<button className="icon-button" onClick={() => setSelected(offsetDate(selected, -7))} aria-label="上一周"><ChevronLeft size={18} /></button><button className="icon-button" onClick={() => setSelected(offsetDate(selected, 7))} aria-label="下一周"><ChevronRight size={18} /></button></div></div>
              <div className="week-days">
                {weekDays.map((day, i) => {
                  const date = offsetDate(weekStart, i);
                  return <button key={day} aria-pressed={selected === date} aria-current={date === today ? "date" : undefined} aria-label={date + (date === today ? "，今天" : "") + (blocked(schedule, date) ? "，休息" : "")} onClick={() => setSelected(date)}><span>周{day}</span><strong>{Number(date.slice(8))}</strong><span className="week-dot">{blocked(schedule, date) ? <small>休</small> : (plans.some((item) => item.data.date === date) || logs.some((log) => log.owner === me.id && log.data.date === date)) && <i />}</span></button>;
                })}
              </div>
              {display.weeklyGoal > 0 && recordsLoaded && <div className="weekly-goal">
                <label htmlFor="weekly-workout-goal">{today >= weekStart && today <= weekEnd ? "本周" : "这一周"}打卡 {weeklyCheckins} / {display.weeklyGoal} 次</label>
                <progress id="weekly-workout-goal" max={display.weeklyGoal} value={Math.min(weeklyCheckins, display.weeklyGoal)} />
              </div>}
            </section>

            {blocked(schedule, selected) && <p className="muted">这天设为不安排训练。已有计划可移动到其他日期。</p>}
            <div className="section-head section-break"><h2>{selected === today ? "今日训练" : shortDate(selected) + "的训练"}</h2><button className="text-button" onClick={() => go("plans")}>全部计划 <ChevronRight size={15} /></button></div>
            {selected === today && drafts.length > 0 && <section className="card plan-list">{drafts.map(([id, data]) => <div className="plan-line" key={id}><span className="tile mint"><Clock3 size={19} /></span><div><strong>{data.plan.title}</strong><small>{sessionTotals(data).sets} 组完成 · {pendingDrafts[id] && !demo ? "待同步" : "训练草稿"}{(() => {
              const since = idleSince(data, lastRecorded(id, data));
              return since === undefined ? "" : " · 停在" + momentText(since);
            })()}</small></div><div className="plan-actions"><button className="button outline small" onClick={() => resumeDraft(id, data)}>继续</button>
              <button className="icon-button" aria-label={"删除草稿 " + data.plan.title} onClick={() => open({ kind: "delete", itemId: id, label: data.plan.title, type: "draft" })}><Trash2 size={16} /></button></div></div>)}</section>}
            {current ? <>
              <section className={"card today-workout-card" + (current.data.durationNote ? " has-estimate" : "")}>
                <div className="hero">
                  <div className="hero-content">
                    <span className="hero-tag"><span />{!canManageToday ? "搭子共享 · " + current.data.category : current.data.category}</span>
                    <h2>{planDisplayTitle(current.data)}</h2>
                    <div className="hero-meta">{planWeekDay(current.data) && <span><CalendarDays size={16} /> {planWeekDay(current.data)}</span>}{current.data.minutes > 0 && <span><Clock3 size={16} /> {current.data.minutes} 分钟</span>}{current.data.exercises.length > 0 && <span><Dumbbell size={16} /> {current.data.exercises.length} 个动作</span>}{current.data.video && <span><Play size={16} /> 跟练视频</span>}</div>
                    <button className="button hero-button" onClick={() => begin(current)}><Play size={17} fill="currentColor" /> 开始计划训练</button>
                  </div>
                </div>
                {canManageToday && <div className="hero-menu" key={current.id}>{planActions(current)}</div>}
                {current.data.durationNote && <p className="hero-duration-note">{current.data.durationNote}</p>}
              </section>
              {otherPlans.length > 0 && <section className="card plan-list">{otherPlans.map(renderPlan)}</section>}
              {current.data.exercises.length > 0 && <MovementCard key={current.id + ":" + selected} plan={current.data}
                onExercise={(choice) => setExerciseSelection({ choice, owner: current.owner })} />}
              {current.data.video && <section className="card padded"><VideoLink url={current.data.video} /></section>}
            </> : recordsMissing ? recordsMissing : otherPlans.length ? <section className="card plan-list">{otherPlans.map(renderPlan)}</section>
              : selectedPlanCompletions.length || selectedCheckins.length ? null : <section className="card empty-state"><span className="tile mint"><Dumbbell /></span><h3>这天还没有安排</h3>{selected !== today && <button className="button outline small" onClick={() => go("plans")}>去安排训练</button>}</section>}
            {selectedPlanCompletions.length + selectedCheckins.length > 0 && <section className="card plan-list" aria-label="已完成训练">
              {selectedPlanCompletions.map(renderPlan)}{selectedCheckins.map(renderCheckin)}</section>}
          </div>

          <aside className="right-column">
            {display.weeklyCheckins && <WeekCheckins today={today} me={me} partner={display.social ? partnerWithDetails : undefined} partnerName={partnerName}
              partnerCheckins={display.social ? room?.partnerCheckins : undefined} partnerCheckinsFrom={room?.partnerCheckinsFrom}
              logs={logs} status={buddyStatus} showStats={() => go("stats")} />}
            {display.planShortcuts && <button className="import-callout" onClick={() => openPlanAssistant("coach")}><span className="tile lilac"><Sparkles size={20} /></span><span><strong>添加计划</strong><small>用 AI 起草训练计划</small></span><ChevronRight size={18} /></button>}
            {warning && !overlay && <p className="inline-error" role="alert">{warning}</p>}
          </aside>
        </div>}

        {view === "plans" && <PlanSections key={planTab ?? "plans"} date={planningDay} templates={templates} initial={planTab}
          exerciseLibrary={<OpenGymCatalogue names={exerciseNames} profiles={profiles} choose={setExercise} quick={planExercise}
            create={viewer && libraryReady ? (name) => library.save({ kind: "exercise", item: blankProfile(name) }, null) : undefined} />}
          schedule={newPlan} newTemplate={() => openTemplate()} edit={(row) => openTemplate(row.plan, row.id, row.updated)}
          exerciseProfiles={profiles} onExercise={setExercise}><section className="card padded plans-list-card">
          <div className="section-head plans-list-heading">
            <h2>全部计划</h2>
            <div className="plans-list-actions">
              <button className="button outline small" type="button" onClick={() => go("programs")}><CalendarClock size={17} /> 训练周期</button>
              <button className="button subtle small" type="button" onClick={() => openPlanAssistant("coach")}><Sparkles size={17} /> 添加计划</button>
              <button className="button primary small" type="button" onClick={() => newPlan()}><Plus size={17} /> 新建计划</button>
            </div>
          </div>
          <div className="segmented plans-status-tabs" role="group" aria-label="计划状态">
            <button type="button" aria-pressed={planStatus === "pending"} onClick={() => { setPlanStatus("pending"); setMissedShown(missedPageSize); }}>待训练</button>
            <button type="button" aria-pressed={planStatus === "completed"} onClick={() => { setPlanStatus("completed"); setCompletedShown(completedPageSize); }}>已完成</button>
          </div>
          {recordsMissing ? recordsMissing : visiblePlans.length ? (planStatus === "completed" ? visiblePlans.slice(0, completedShown) : comingPlans).map(renderPlan) : <div className="empty-state"><span className="tile mint"><ClipboardList size={22} /></span>
            <h3>{planStatus === "completed" ? "还没有已完成的计划" : plans.length ? "没有待训练的计划" : "还没有训练计划"}</h3></div>}
          {planStatus === "completed" && !recordsMissing && visiblePlans.length > completedShown && <button className="button outline small" type="button"
            onClick={() => setCompletedShown((shown) => shown + completedPageSize)}>显示更多（还有 {visiblePlans.length - completedShown} 个）</button>}
          {missedPlans.length > 0 && <section className="missed-plans" aria-label="之前没练的计划">
            <h3>之前没练的</h3>
            {missedPlans.slice(0, missedShown).map(renderPlan)}
            {missedPlans.length > missedShown && <button className="button outline small" type="button"
              onClick={() => setMissedShown((shown) => shown + completedPageSize)}>显示更早的（还有 {missedPlans.length - missedShown} 个）</button>}
          </section>}
          {followAlongPlans.length > 0 && <section className="feature-stack" aria-label="跟练视频">
            <h3>跟练视频</h3>
            {followAlongPlans.map(renderPlan)}
          </section>}
        </section></PlanSections>}
        {view === "plans" && library.error && <button className="button outline small" onClick={() => void library.load()}>{library.error}</button>}
        {view === "nutrition" && <NutritionView key={viewer?.id ?? "guest"} enabled={Boolean(viewer)} owner={viewer?.id} today={today}
          records={ownNutritionLogs} initialDate={nutritionStartDate} initialShortcut={nutritionShortcut} initialGoals={goals === "open"} revision={diaryRevision} onMealPhoto={openMealPhoto}
          proteinProducts={proteinProducts} onProteinWarehouse={() => { go("settings"); openSetting("proteinWarehouse"); }}
          onBack={() => go("today")} onBody={() => { go("body"); setGoals("waiting"); }}
          onDevices={() => { go("settings"); openSetting("watches"); }} />}
        {view === "body" && <BodyView enabled={Boolean(viewer)} today={today} revision={diaryRevision} onGoals={goals === "waiting" ? () => go("nutrition") : undefined} onProfileSaved={(sex) => {
          setState((current) => ({ ...current, me: { ...current.me, anatomyVariant: sex } }));
          void refresh();
        }} />}
        <div hidden={view !== "programs"}><ProgramView active={view === "programs"} enabled={Boolean(viewer)} today={today} templates={templates.map((item) => ({ id: item.id, plan: item.plan }))} saved={() => { void refresh(); void library.load(); }} /></div>
        <div hidden={view !== "coaching"}><CoachingView active={view === "coaching"} enabled={Boolean(viewer)} today={today} waiting={Boolean(state.coachPlans)}
          templates={templates.map(({ id, plan }) => ({ id, plan }))}
          plans={pendingPlans.filter((item) => item.owner === me.id).map(({ id, data }) => ({ id, plan: data }))}
          saved={() => { void refresh(); void library.load(); }} /></div>
        {view === "settings" && <SettingsHub page={settingsPage} open={openSetting} close={() => go("today")} name={me.name} cloud={cloud} account={Boolean(viewer)}>
          {viewer && library.error && (settingsPage === "workout" || settingsPage === "proteinWarehouse" || settingsPage === "schedule") &&
            <button className="button outline small" type="button" onClick={() => void library.load()}>{library.error}</button>}
          <SettingsContent page={settingsPage} open={openSetting} owner={viewer?.id ?? ""} name={me.name} cloud={cloud} sex={me.anatomyVariant} authNotice={authNotice}
            onNicknameSaved={(name) => {
              setState((current) => ({ ...current, me: { ...current.me, name } }));
              void refresh();
            }}
            accountDeleted={finishAccountDeletion}
            sync={() => { void refresh(); void library.load(); }} pair={() => open({ kind: "pair" })}
            sharing={viewer ? () => open({ kind: "friend-sharing" }) : undefined}
            coaching={() => go("coaching")} body={() => go("body")} schedule={() => {
              if (libraryReady) openScheduleSettings();
              else { void library.load(); setToast("还没有读到已保存的休息日，请稍后再试。"); }
            }}
            programs={() => go("programs")} plans={() => go("plans")}
            planImport={<ImportView today={today} save={importPlans} canRevise={Boolean(viewer)}
              onPrograms={() => go("programs")} onData={() => openSetting("data")}
              saved={() => { void refresh(); go("plans"); }} />}
            latestWorkout={viewer && latestOwnWorkout ? () => open({ kind: "log", log: latestOwnWorkout }) : undefined}
            display={display} changeDisplay={changeDisplay}
            protein={<section className="card padded feature-stack"><ProteinCheck label="显示蛋白粉打卡" checked={trackProtein}
              disabled={!viewer || library.loading || Boolean(library.error)}
              save={(enabled) => library.save({ kind: "protein-preference", enabled, defaultProductId: defaultProteinProductId }, undefined, viewer?.id)} />
              <p className="muted">开启后可在结束训练时记录蛋白粉。</p></section>}
            proteinWarehouse={<ProteinWarehouse owner={viewer?.id ?? ""} products={proteinProducts}
              defaultProductId={defaultProteinProductId}
              disabled={!viewer || library.loading || Boolean(library.error)} save={saveProteinProducts}
              chooseDefault={(id) => library.save({ kind: "protein-preference", enabled: trackProtein || Boolean(id), defaultProductId: id }, undefined, viewer?.id)}
              personalFoods={viewer ? proteinFoods.rows.filter((item) => item.kind === "food") : []}
              onUseAgent={() => openPlanAssistant("ai")} />}
            data={<DataView owner={viewer?.id} saved={() => { void refresh(); void library.load(); }} importPlans={() => openSetting("planImport")} />}
            agent={<div className="feature-stack"><SettingsRows>
              <SettingsLink label="打开站内 AI 教练" detail="问答定制或自由对话" icon={Sparkles} onClick={() => openPlanAssistant("coach")} />
              <SettingsLink label="用自己的 AI" detail="提示词、Agent 连接和草稿" onClick={() => openPlanAssistant("ai")} />
            </SettingsRows>
              <AgentPack profileRef={profileRef} /></div>} />
        </SettingsHub>}

        {view === "stats" && <div className={calendarOpen ? "feature-stack history-layout" : "feature-stack"}>
          <div className="segmented stats-page-tabs" role="group" aria-label="统计页面">
            <button type="button" aria-pressed={statsTab === "overview"} onClick={() => setStatsTab("overview")}>训练统计</button>
            <button type="button" aria-pressed={statsTab === "history"} onClick={() => setStatsTab("history")}>打卡历史</button>
          </div>
          {!libraryReady && library.error && <button className="button outline small" type="button" onClick={() => void library.load()}>{library.error}</button>}
          {recordsMissing ? recordsMissing : calendarOpen ? <History today={today} self={me.id} partner={partnerWithDetails ? partnerName : undefined} partnerFrom={room?.partnerCheckinsFrom} logs={logs}
            orderByDay={new Map(library.rows.flatMap((item) => item.kind === "history-order" ? [[item.id, item.entries] as const] : []))}
            saveOrder={viewer ? (date, entries) => library.save({ kind: "history-order", id: date, entries }) : undefined}
            show={(log) => open({ kind: "log", log })} /> :
            <Stats today={today} self={me.id} partner={partnerWithDetails && partnerName ? { ...partnerWithDetails, name: partnerName } : null} partnerFrom={room?.partnerCheckinsFrom} logs={logs} maxFormula={display.maxFormula}
              onExercise={(choice, owner) => setExerciseSelection({ choice, owner })}
              pinned={library.rows.find((item) => item.kind === "stats-pins")?.ids}
              savePins={viewer && libraryReady ? (ids) => library.save({ kind: "stats-pins", ids }) : undefined} />}
        </div>}
        {view === "friends" && <FriendsView key={(viewer?.id ?? "guest") + ":" + (friendFocus?.id ?? "friends")} enabled={Boolean(viewer)} owner={viewer?.id}
          today={today} partnerId={partner?.id} initialFriendId={friendFocus?.id} initialDate={friendFocus?.date} remarks={contactRemarks} onChanged={() => void refresh()} invitationWaiting={Boolean(room?.invitation)}
          inviteCode={friendInvite} onInviteOpened={viewer ? () => setFriendInvite(undefined) : undefined}
          openOwnLog={(id) => { const log = logs.find((entry) => entry.id === id && entry.owner === viewer?.id); if (log) open({ kind: "log", log }); }} />}

        <CoachSheet size={coachSheet} inlineOpen={assistantPage} mode={assistantMode} onModeChange={changeAssistantMode}
          onResize={setCoachSheet} onClose={() => setCoachSheet(undefined)}>
          <PlanAssistant key={viewer?.id ?? "guest"} today={today} selectedDate={selected} owner={viewer?.id} profileRef={profileRef}
            active={assistantPage || Boolean(coachSheet)} mode={assistantMode} onModeChange={changeAssistantMode}
            inSheet={Boolean(coachSheet)}
            compact={coachSheet === "half"} onExpandCoach={coachSheet === "half" ? () => setCoachSheet("full") : undefined}
            backLabel={coachMeal ? coachMeal.fromCoach ? "返回 AI 教练" : "返回饮食记录" : "返回"}
            onBack={coachMeal?.fromCoach ? () => { setAssistantMode("coach"); go("assistant"); } : leavePlanAssistant}
            mealPhoto={coachMeal && <CoachMealPhoto key={coachMeal.id} request={coachMeal} onSaved={(entry) => {
              if (!coachMeal.fromCoach) { go("nutrition"); return; }
              setAssistantMeal(undefined);
              setAssistantMealResult({ id: coachMeal.id, owner: coachMeal.owner, message: `已记入${entry.meal}「${entry.name}」。` });
            }} />}
            mealPhotoId={coachMeal?.id} mealResult={assistantMealResult?.owner === viewer?.id ? assistantMealResult : undefined}
            onDismissMeal={coachMeal ? () => { if (coachMeal.fromCoach) setAssistantMeal(undefined); else leavePlanAssistant(); } : undefined}
            onPrograms={() => go("programs")} onData={() => go("data")}
            coachActions={{
              logMeal: viewer && display.nutrition ? (meal) => openMealPhoto(undefined, meal) : undefined,
              photoMeal: viewer && display.nutrition ? {
                currentMeal: mealForNow,
                proteinProducts,
                defaultProteinProductId: proteinPreference?.enabled ? defaultProteinProductId : undefined,
                proteinWarehouseStatus: library.loading ? "loading" : library.error ? "error" : "ready",
                saveProtein: async (submission) => {
                  const receipt = await saveCoachProtein(submission);
                  await reloadLibrary();
                  setDiaryRevision((value) => value + 1);
                  return receipt;
                },
                refreshed: () => { void reloadLibrary(); setDiaryRevision((value) => value + 1); },
                viewWarehouse: () => { go("settings"); openSetting("proteinWarehouse"); },
                save: async (submission) => {
                  const meal = await saveCoachMeal(submission);
                  setDiaryRevision((value) => value + 1);
                  return meal;
                },
                view: (date) => { openNutrition(); setNutritionStartDate(date); },
              } : undefined,
              trainingStats: (question, date) => {
                const summary = readActivitySummary(question, date, logs, viewer?.id ?? "");
                if (!summary) return undefined;
                if (!viewer) return "请先登录训练搭子，再查看你的训练统计。";
                if (cloud === "正在连接") return "训练记录还在同步，稍后再问我一次。";
                if (cloud === "云端连接异常" || cloud === signedOut) return "暂时读不到完整的云端训练记录，连接恢复后再问我一次。";
                return summary;
              },
              saveWeight: viewer ? ({ id, date, kg }) => library.save({ kind: "nutrition", id, date, entry: { type: "weight", kg } }, undefined, viewer.id) : undefined,
              saveDraft: viewer ? saveCoachDraft : undefined,
              startWorkout: () => { setCoachSheet(undefined); open({ kind: "launch" }); },
            }}
            saved={() => { void refresh(); void library.load(); go("plans"); }} />
        </CoachSheet>
      </main>
    </div>
    {view !== "nutrition" && <nav aria-label="主导航" className="primary-nav">
      <div className="primary-nav-tabs">{primaryTabs
        .filter(({ id }) => id !== "friends" || display.social)
        .map(({ id, icon: Icon, label }) =>
          <button className={activeTab === id ? "active" : ""} aria-current={id === view ? "page" : id === activeTab ? "location" : undefined}
            key={id} type="button" onClick={() => go(id)}><Icon size={21} aria-hidden="true" /><span>{label}</span></button>)}
      </div>
      <button className={assistantPage || coachSheet ? "primary-nav-coach active" : "primary-nav-coach"} aria-current={assistantPage ? "page" : undefined}
        type="button" aria-label="AI 教练" title="AI 教练" aria-haspopup="dialog" aria-expanded={Boolean(coachSheet)}
        onClick={() => { if (!assistantPage) setAssistantMode("coach"); setCoachSheet("half"); }}>
        <span className="primary-nav-coach-icon"><Sparkles size={21} aria-hidden="true" /></span>
      </button>
    </nav>}
    {overlay?.kind === "editor" && <PlanDialog title={plans.some((plan) => plan.id === overlay.plan.id && plan.owner === me.id) ? "编辑计划" : "新建计划"}
      data={overlay.plan.data} saveLabel="保存计划" busy={busy} warning={warning} signedOut={cloud === signedOut} onClose={close} onSave={() => {
        const item = overlay.plan;
        void act(async () => { await savePlans([item]); setSelected(item.data.date); setOverlay(null); });
      }}>
      <PlanFields value={overlay.plan.data} templates={templates} change={(data) => { setWarning(""); setOverlay({ kind: "editor", plan: { ...overlay.plan, data } }); }} />
    </PlanDialog>}
    {overlay?.kind === "launch" && <TrainingLaunch close={close} start={(kind) => begin(undefined, kind)}
      rest={viewer && !library.loading && !library.error ? () => openScheduleSettings(today) : undefined}
      body={() => { close(); go("body"); }} />}
    {overlay?.kind === "friend-sharing" && <Dialog title="好友分享设置" className="friend-settings-dialog" onClose={close}>
      <div className="dialog-body"><FriendsView enabled={Boolean(viewer)} owner={viewer?.id} today={today} remarks={contactRemarks} sharingOnly onChanged={() => void refresh()} /></div>
    </Dialog>}
    {overlay?.kind === "schedule" && <ScheduleSettings
      settings={overlay.settings} today={today} restDay={overlay.restDay} close={close} save={async (values) => {
      await library.save({ kind: "schedule", values }, overlay.revision); setToast("计划设置已保存");
    }} />}
    {moving && <MovePlan item={moving} settings={schedule} today={today} close={close} inspect={async (choice) => {
      try {
        const response = await post({ action: "previewMove", id: moving.id, from: moving.data.date, revision: moving.updated, ...choice });
        return await response.json() as MovePreview;
      } catch (reason) { void refresh(); throw reason; }
    }} save={async (choice, token) => {
      try {
        const response = await post({ action: "move", id: moving.id, from: moving.data.date, revision: moving.updated, ...choice, token });
        const { moved, date } = await response.json() as { moved: number; date: string };
        await refresh(); setSelected(date); setToast(moved > 1 ? "已顺延 " + moved + " 个计划" : "训练已移动");
      } catch (reason) { void refresh(); throw reason; }
    }} moved={(date) => { close(); setSelected(date); setToast("训练已移动"); }} />}
    {overlay?.kind === "delete" && <Dialog title={overlay.type === "plan" ? "删除训练计划" : "删除训练草稿"} onClose={close}>
      <div className="dialog-body feature-stack"><p>确定删除「{overlay.label}」？{overlay.type === "plan" ? "已打卡的历史仍可查看。" : "这次尚未打卡的组记录会一同删除。"}</p>{warning && <p className="inline-error" role="alert">{warning}</p>}</div>
      <div className="dialog-footer"><button className="button outline" disabled={busy} onClick={close}>取消</button><button className="button primary" disabled={busy} onClick={() => void deleteRecord(overlay.itemId, overlay.type, overlay.revision)}>确认删除</button></div>
    </Dialog>}
    {overlay?.kind === "template" && <PlanDialog title={overlay.editing ? "编辑模板" : "保存训练模板"} data={overlay.item.data} saveLabel="保存模板"
      busy={busy} warning={warning} signedOut={cloud === signedOut} onClose={close} onSave={() => {
        const { id, data } = overlay.item;
        void act(async () => {
          const parsed = cleanPlan(data);
          if (!parsed.success) throw new Error(planProblem(data, parsed.error.issues));
          await library.save({ kind: "template", id, plan: { ...withoutTemplateLink(parsed.data), shared: false } }, overlay.item.revision);
          await refresh();
          setOverlay(null); go("plans"); setPlanTab("个人模板"); setToast("模板已保存");
        });
      }} action={overlay.editing && <button type="button" className="button outline" disabled={busy} onClick={() => {
        if (!confirmRemoveTemplate) { setConfirmRemoveTemplate(true); return; }
        void act(async () => { await library.remove("template", overlay.item.id, overlay.item.revision); await refresh(); setOverlay(null); setToast("模板已删除"); });
      }}>{confirmRemoveTemplate ? "确认删除" : "删除模板"}</button>}>
      <PlanFields template onExercise={setExercise} value={overlay.item.data} change={(data) => setOverlay({ ...overlay, item: { ...overlay.item, data } })} />
    </PlanDialog>}
    {exerciseDialog}
    {planPick && <Dialog title="加入训练计划" onClose={() => setPlanPick(undefined)}>
      <form className="dialog-body form-fields" onSubmit={(event) => { event.preventDefault(); applyPlanExercise(); }}>
        <p>{planPick.choice.name}</p>
        <label>选择训练计划<select value={targetPlan} onChange={(event) => setTargetPlan(event.target.value)}>
          <option value="">新建训练计划</option>
          {plansToExtend.map((item) => <option value={item.id} key={item.id}>{item.data.date} · {item.data.title}</option>)}
        </select></label>
        {plans.some((item) => item.owner === me.id && item.id === targetPlan && item.data.templateId) &&
          <p className="muted">保存这次的动作改动后，这一节会成为独立计划。</p>}
        {warning && <p className="inline-error" role="alert">{warning}</p>}
        <button className="button primary"><Plus size={17} /> 加入并编辑</button>
      </form>
    </Dialog>}
    {overlay?.kind === "log" && (overlay.log.owner === me.id || (overlay.log.owner === partnerWithDetails?.id &&
      logs.some(({ owner, id }) => owner === partnerWithDetails.id && id === overlay.log.id))) && <LogDetail log={shownLog ?? overlay.log} close={close} own={Boolean(viewer && overlay.log.owner === me.id)} whoop={overlay.whoop} today={today} trackProtein={trackProtein}
      proteinProducts={proteinProducts} defaultProteinProductId={defaultProteinProductId}
      sex={(overlay.log.owner === me.id ? me.anatomyVariant : partnerWithDetails?.anatomyVariant) ?? null}
      share={viewer && overlay.log.owner === me.id ? { name: me.name, owner: me.id, logs } : undefined}
      pendingSync={pendingLog} signedOut={cloud === signedOut} syncProblem={queuedLog?.rejected}
      onRetrySync={() => retryCheckin(overlay.log.id)}
      onDiscard={() => { discardQueuedCheckin(overlay.log.id); close(); setToast("这次打卡已删除"); void refresh(); }}
      onEdit={viewer && overlay.log.owner === me.id && !pendingLog ? saveLogEdit : undefined}
      onTemplate={viewer && overlay.log.owner === me.id && !pendingLog ? () => openTemplate(performedPlan((shownLog ?? overlay.log).data)) : undefined} />}
    {overlay?.kind === "invitation" && viewer && partner && <EngagementDialog kind="appointments" title="约下次训练" owner={viewer.id}
      buddy={{ id: partner.id, name: partnerName ?? partner.name }} onClose={close} onChanged={() => void refresh()} />}
    {overlay?.kind === "pair" && <Dialog title="搭子空间" onClose={close}>
      <div className="dialog-body form-fields">
        {viewer && !partner && <p className="muted">双方同意后会连接搭子，可以查看彼此的训练。饮食默认不共享，需要时各自在「设置 → 权限与隐私 → 好友分享设置」打开。</p>}
        {viewer && !partner && <BuddyFinder key={viewer.id} owner={viewer.id} onConnected={() => { void refresh(); setToast("搭子已连接"); }} onChanged={() => void refresh()} />}
        {demo ? <><p className="muted">登录训练搭子后，你可以创建搭子空间，也可以输入对方的邀请码。</p><a className="button primary" href={signInPath()}><LogIn size={18} /> 登录</a></> :
          partner ? <div className="partner-row"><span className="avatar lilac">{avatar(partner.name)}</span><div><strong>{partnerName}</strong><small>可以查看彼此的打卡和训练详情。</small></div><span className="state-tag checked">已连接</span></div> :
          <>{room?.invite
              ? <><p className="muted">把邀请码发给搭子。对方需要先有网站访问权限，再登录并输入邀请码。</p><input aria-label="搭子邀请码" value={room.invite} readOnly onFocus={(e) => e.target.select()} /><button className="button primary" onClick={() => void copy(room.invite!, "已复制邀请码")}><Copy size={17} /> 复制邀请码</button></>
              : <button className="button primary" disabled={busy} onClick={() => void act(async () => { await post({ action: "create" }); await refresh(); })}><Users size={18} /> 创建搭子空间</button>}
            <form className="form-fields join-form" onSubmit={(e) => { e.preventDefault(); void act(async () => { await post({ action: "join", invite: invite.trim().toLowerCase() }); await refresh(); setInvite(""); setToast("搭子已连接"); }); }}><label>{room?.invite ? "或输入搭子发来的邀请码" : "已有邀请码"}<input value={invite} onChange={(e) => setInvite(e.target.value)} placeholder="粘贴搭子的邀请码" autoCapitalize="none" spellCheck={false} /></label><button className="button outline" disabled={busy || !/^[a-fA-F0-9]{32}$/.test(invite.trim())}>加入搭子空间</button></form></>}
        {partner && !demo && <button className="button outline" type="button" onClick={() => { close(); showBuddy(); }}>查看搭子记录</button>}
        {partner && !demo && room?.connectionId && <DisconnectPair key={room.connectionId} name={partnerName ?? partner.name} busy={busy}
          onDisconnect={() => void act(async () => {
            await post({ action: "disconnect", partner: partner.id, connection: room.connectionId });
            refreshId.current++;
            setState((current) => ({ ...current, room: null, entries: current.entries.filter((entry) => entry.owner === me.id && entry.kind !== "cheer") }));
            close();
            setToast("已解除配对");
            await refresh();
          })} />}
        {warning && <p className="inline-error" role="alert">{warning}</p>}
      </div>
    </Dialog>}
    {toastNotice}
  </div></OwnMoves.Provider></AnatomySubject.Provider>;
}
