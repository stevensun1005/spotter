"use client";

import { useEffect, useState, type FormEvent } from "react";
import { barbellReplacementGear, cableReplacementGear, commonReplacementGear } from "@/features/exercises/replacements";
import { SettingsRows } from "./settings-hub";
import { accountGymChanged, accountWorkoutIsRead, accountWorkoutRead, queueAccountWorkoutPreferences } from "./account-workout-client";

const equipmentKey = "spotter:equipment";
const gear = [...commonReplacementGear, ...cableReplacementGear, ...barbellReplacementGear];
type Profile = { id: string; name: string; gear: string[] };
type GymState = { active: string; profiles: Profile[] };
const example: Profile = { id: "goodlife", name: "GoodLife", gear: [] };
const initial: GymState = { active: example.id, profiles: [example] };

function readProfiles(): GymState {
  try {
    const value = JSON.parse(localStorage.getItem(equipmentKey) ?? "null") as GymState | null;
    if (!value || !Array.isArray(value.profiles)) return initial;
    const profiles = value.profiles.filter((profile) => typeof profile?.id === "string" &&
      typeof profile.name === "string" && Array.isArray(profile.gear)).slice(0, 12)
      .map((profile) => ({ ...profile, gear: profile.gear.filter((key) => gear.some(([known]) => known === key)) }));
    if (!profiles.length) return initial;
    return { profiles, active: profiles.find(({ id }) => id === value.active)?.id ?? profiles[0].id };
  } catch { return initial; }
}

export function readGymEquipment() {
  const state = readProfiles();
  return state.profiles.find(({ id }) => id === state.active)?.gear ?? [];
}

export function EquipmentSettings({ owner = "" }: { owner?: string }) {
  const [state, setState] = useState(initial);
  const [name, setName] = useState("");
  // Ticking a box before the account has answered would store this device's empty example over the saved equipment.
  const [ready, setReady] = useState(true);
  useEffect(() => {
    const refresh = () => { setState(readProfiles()); setReady(accountWorkoutIsRead(owner)); };
    const stored = ({ key }: StorageEvent) => { if (key === null || key === equipmentKey) refresh(); };
    refresh();
    window.addEventListener(accountGymChanged, refresh);
    window.addEventListener(accountWorkoutRead, refresh);
    window.addEventListener("storage", stored);
    return () => {
      window.removeEventListener(accountGymChanged, refresh);
      window.removeEventListener(accountWorkoutRead, refresh);
      window.removeEventListener("storage", stored);
    };
  }, [owner]);
  const active = state.profiles.find(({ id }) => id === state.active) ?? state.profiles[0];
  /** Starts from what is stored now, because another tab may have added a gym since this one was drawn. */
  function save(change: (current: GymState) => GymState) {
    const next = change(readProfiles());
    setState(next);
    try { localStorage.setItem(equipmentKey, JSON.stringify(next)); } catch { /* Current screen remains usable. */ }
    queueAccountWorkoutPreferences(owner, next.profiles.length ? { gyms: next } : {});
  }
  function add(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    const value = name.trim();
    if (!value || state.profiles.length >= 12 || state.profiles.some((profile) => profile.name === value)) return;
    const next = { id: crypto.randomUUID(), name: value, gear: [] };
    save((current) => current.profiles.length >= 12 || current.profiles.some((profile) => profile.name === value) ? current
      : { active: next.id, profiles: [...current.profiles, next] });
    setName("");
  }
  function toggle(key: string, checked: boolean) {
    save((current) => ({ ...current, profiles: current.profiles.map((profile) => profile.id === active.id
      ? { ...profile, gear: [...profile.gear.filter((item) => item !== key), ...(checked ? [key] : [])] } : profile) }));
  }
  return <>
    {!ready && <p className="muted" role="status">正在读取账号里的器械配置，读到后就可以修改。</p>}
    <SettingsRows title="健身房">
      <label className="settings-control"><strong>当前器械配置</strong><select value={active.id} disabled={!ready} onChange={({ target }) => save((current) => ({ ...current, active: target.value }))}>
        {state.profiles.map(({ id, name: label }) => <option key={id} value={id}>{label}</option>)}
      </select></label>
      <form className="settings-control settings-inline-form" onSubmit={add}>
        <label><strong>添加健身房</strong><input aria-label="健身房名称" value={name} maxLength={40} placeholder="名称" onChange={(event) => setName(event.target.value)} /></label>
        <button className="button outline small" disabled={!ready || !name.trim() || state.profiles.length >= 12 || state.profiles.some((profile) => profile.name === name.trim())}>添加</button>
      </form>
    </SettingsRows>
    <SettingsRows title="可用器械">
      <div className="settings-gear">{gear.map(([key, label]) => <label key={key}><input type="checkbox" checked={active.gear.includes(key)} disabled={!ready}
        onChange={(event) => toggle(key, event.target.checked)} />{label}</label>)}</div>
    </SettingsRows>
    <p className="settings-footnote">器械配置随账号同步。替换动作时优先使用当前配置。</p>
  </>;
}
