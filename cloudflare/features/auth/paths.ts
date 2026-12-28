export const signInEndpoint = "/api/auth/sign-in";
export const signOutEndpoint = "/api/auth/sign-out";
export const signOutOthersEndpoint = "/api/auth/sign-out-others";
export const deleteAccountEndpoint = "/api/auth/delete-account";
const signInPage = "/sign-in";
const validationOrigin = "https://spotter.invalid";

export function safeReturnPath(value: unknown): string {
  if (typeof value !== "string" || !value.startsWith("/") || value.startsWith("//") ||
      value.length > 1_024 || /[\\\x00-\x1f\x7f]/.test(value)) return "/";
  const url = new URL(value, validationOrigin);
  if (url.origin !== validationOrigin || url.pathname.startsWith("//") || /%(?:2f|5c)/i.test(url.pathname) ||
      url.pathname === signInPage || url.pathname.startsWith(signInPage + "/") ||
      url.pathname === "/api" || url.pathname.startsWith("/api/")) return "/";
  return url.pathname + url.search + url.hash;
}

// Signing in with Apple or Google leaves the site and always comes back to a fixed page. The tab remembers where the
// person was going, for example a friend invite.
const returnPathKey = "spotter:return-to";

export function keepReturnPath(path: string, storage?: Pick<Storage, "setItem" | "removeItem">) {
  const safe = safeReturnPath(path);
  try {
    const target = storage ?? window.sessionStorage;
    if (safe === "/") target.removeItem(returnPathKey);
    else target.setItem(returnPathKey, safe);
  } catch { /* Tab storage may be unavailable. */ }
}

export function takeReturnPath(storage?: Pick<Storage, "getItem" | "removeItem">) {
  try {
    const source = storage ?? window.sessionStorage;
    const path = safeReturnPath(source.getItem(returnPathKey));
    source.removeItem(returnPathKey);
    return path;
  } catch { return "/"; }
}

export function signInPath(returnTo = "/") {
  return signInPage + "?return_to=" + encodeURIComponent(safeReturnPath(returnTo));
}

export function accountDeletedPath(needsAppleRevocation: boolean) {
  return signInPath() + "&account_deleted=" + (needsAppleRevocation ? "apple" : "done");
}

export function appSessionRecoveryPath(requiresSignIn: boolean, status: "expired" | "account-changed", path: string) {
  // A page of the previous account would show and change the data of the one that is signed in now.
  if (status === "account-changed") return "/";
  if (requiresSignIn) return signInPath(path);
}
