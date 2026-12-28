export function workoutDraftsKey(owner: string) {
  return `spotter-drafts:${owner}`;
}

export function workoutDraftSyncKey(owner: string) {
  return `spotter-draft-sync:${owner}`;
}

export function workoutClocksKey(owner: string) {
  return `spotter-workout-clocks:${owner}`;
}

export function workoutActivityKey(owner: string) {
  return `spotter-workout-activity:${owner}`;
}

export function seenAppointmentsKey(owner: string) {
  return `spotter-seen-appointments:${owner}`;
}

/** The account that the newest page in this browser is signed in to. All tabs share the login, but each keeps its own page. */
export const signedInAccountKey = "spotter:signed-in-account";

export function rememberSignedInAccount(owner: string) {
  try { if (localStorage.getItem(signedInAccountKey) !== owner) localStorage.setItem(signedInAccountKey, owner); }
  catch { /* Browser storage may be unavailable. */ }
}

export function signedInAccount() {
  try { return localStorage.getItem(signedInAccountKey); } catch { return null; }
}

/** Signing out on purpose is not a login that ran out. */
export function forgetSignedInAccount() {
  try { localStorage.removeItem(signedInAccountKey); } catch { /* Browser storage may be unavailable. */ }
}

export function clearDeletedAccountBrowserData(owner: string, browser: Pick<Window, "localStorage" | "sessionStorage">) {
  if (!owner) return;
  try {
    const local = browser.localStorage;
    const accountKeys = [workoutDraftsKey(owner), workoutDraftSyncKey(owner), workoutActivityKey(owner), seenAppointmentsKey(owner), `spotter:nutrition-cache:${owner}`,
      `spotter:workout-reminder:${owner}`, `spotter:workout-reminder-delivered:${owner}`,
      `spotter:anthropic-sharing:v1:${owner}`, `spotter:nutrition-preferences:${owner}`,
      `spotter:account-workout:${encodeURIComponent(owner)}`];
    for (const key of accountKeys) local.removeItem(key);
    if (local.getItem(signedInAccountKey) === owner) local.removeItem(signedInAccountKey);
    clearKeysWithPrefix(local, `spotter-checkin:${encodeURIComponent(owner)}:`);
    // The gym list on screen belongs to the last account that used this browser. Remove it together with that marker,
    // otherwise the next account to sign in would adopt it.
    if (local.getItem("spotter:account-workout-owner") === JSON.stringify(owner)) {
      for (const key of ["spotter:equipment", "spotter:account-workout-owner"]) local.removeItem(key);
    }
  } catch { /* Browser storage may be unavailable. */ }
  try {
    clearKeysWithPrefix(browser.sessionStorage, `${workoutClocksKey(owner)}:clock:`);
  } catch { /* Tab storage may be unavailable. */ }
}

function clearKeysWithPrefix(storage: Storage, prefix: string) {
  for (let index = storage.length - 1; index >= 0; index--) {
    const key = storage.key(index);
    if (key?.startsWith(prefix)) storage.removeItem(key);
  }
}
