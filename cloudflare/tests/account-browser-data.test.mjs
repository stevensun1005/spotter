import assert from "node:assert/strict";
import { test } from "node:test";
import { clearDeletedAccountBrowserData, signedInAccountKey } from "../features/auth/account-browser-data.ts";
import { accountDeletedPath, keepReturnPath, takeReturnPath } from "../features/auth/paths.ts";

function browserStorage(keys, values = {}) {
  const items = new Set([...keys, ...Object.keys(values)]);
  return {
    getItem: (key) => items.has(key) ? values[key] ?? "" : null,
    keys: () => [...items],
    get length() { return items.size; },
    key: (index) => [...items][index] ?? null,
    removeItem: (key) => items.delete(key),
  };
}

test("deletion clears the target account's data and preserves other accounts and browser preferences", () => {
  const owner = "account@example.com";
  const otherOwner = "account@example.com-other";
  const localKeys = [
    "spotter-drafts:", "spotter:nutrition-cache:", "spotter:workout-reminder:",
    "spotter:workout-reminder-delivered:", "spotter:anthropic-sharing:v1:", "spotter:nutrition-preferences:",
  ];
  const keepLocal = ["spotter:display", "spotter-drafts:demo", ...localKeys.map((key) => key + otherOwner),
    `spotter-checkin:${encodeURIComponent(otherOwner)}:1`, `spotter:account-workout:${encodeURIComponent(otherOwner)}`];
  const keepSession = [`spotter-workout-clocks:${otherOwner}:clock:1`];
  const localStorage = browserStorage([...keepLocal, ...localKeys.map((key) => key + owner),
    `spotter:account-workout:${encodeURIComponent(owner)}`,
    `spotter-checkin:${encodeURIComponent(owner)}:1`, `spotter-checkin:${encodeURIComponent(owner)}:2`]);
  const sessionStorage = browserStorage([...keepSession, `spotter-workout-clocks:${owner}:clock:1`, `spotter-workout-clocks:${owner}:clock:2`]);

  clearDeletedAccountBrowserData(owner, { localStorage, sessionStorage });

  assert.deepEqual(localStorage.keys(), keepLocal);
  assert.deepEqual(sessionStorage.keys(), keepSession);
});

test("deletion removes the shared gym list only when it belongs to the deleted account", () => {
  const remaining = (owner) => {
    const localStorage = browserStorage(["spotter:equipment"], { "spotter:account-workout-owner": JSON.stringify(owner) });
    clearDeletedAccountBrowserData("account", { localStorage, sessionStorage: browserStorage([]) });
    return localStorage.keys();
  };
  assert.deepEqual(remaining("account"), []);
  assert.deepEqual(remaining("another"), ["spotter:equipment", "spotter:account-workout-owner"]);
});

test("deletion forgets who is signed in only for the deleted account", () => {
  const remaining = (owner) => {
    const localStorage = browserStorage([], { [signedInAccountKey]: owner });
    clearDeletedAccountBrowserData("account", { localStorage, sessionStorage: browserStorage([]) });
    return localStorage.keys();
  };
  assert.deepEqual(remaining("account"), []);
  assert.deepEqual(remaining("another"), [signedInAccountKey]);
});

test("a sign-in through another site continues to the page that asked for it, once", () => {
  const items = new Map();
  const storage = { getItem: (key) => items.get(key) ?? null, setItem: (key, value) => items.set(key, value), removeItem: (key) => items.delete(key) };
  const invite = "/#friend-invite=" + "a".repeat(32);
  keepReturnPath(invite, storage);
  assert.equal(takeReturnPath(storage), invite);
  assert.equal(takeReturnPath(storage), "/");
  for (const unsafe of ["https://other.example/", "//other.example", "/api/data", "/sign-in"]) {
    keepReturnPath(invite, storage);
    keepReturnPath(unsafe, storage);
    assert.equal(takeReturnPath(storage), "/");
    items.set("spotter:return-to", unsafe);
    assert.equal(takeReturnPath(storage), "/");
  }
});

test("deletion tolerates blocked browser storage and still clears the available clock data", () => {
  const sessionStorage = browserStorage(["spotter-workout-clocks:account:clock:1"]);
  clearDeletedAccountBrowserData("account", {
    get localStorage() { throw new DOMException("Blocked", "SecurityError"); },
    sessionStorage,
  });
  assert.deepEqual(sessionStorage.keys(), []);
});

test("deletion redirects to sign-in and carries only a fixed confirmation status", () => {
  assert.equal(accountDeletedPath(false), "/sign-in?return_to=%2F&account_deleted=done");
  assert.equal(accountDeletedPath(true), "/sign-in?return_to=%2F&account_deleted=apple");
});
