import { z } from "zod";
import { accountName } from "./display-name";

export const sessionCookieName = "__Host-spotter_session";
// A session ends this long after its last renewal. Using it at least once a day keeps moving the end forward.
const sessionSeconds = 7 * 24 * 60 * 60;
const renewalSeconds = 24 * 60 * 60;
// The cookie outlives the session row, so D1 alone decides when a login ends.
const cookieSeconds = 400 * 24 * 60 * 60;
const hex256 = /^[a-f0-9]{64}$/;
const encoder = new TextEncoder();
export const signInInput = z.object({
  email: z.string().trim().toLowerCase().email().max(254),
  accessCode: z.string().trim().regex(/^[A-Za-z0-9_-]{32,128}$/),
});

type Account = { id: string; email: string; display_name: string };

export function readCookie(request: Request, key: string) {
  const matches = request.headers.get("cookie")?.split(";")
    .map((part) => part.trim()).filter((part) => part.startsWith(key + "="));
  return matches?.length === 1 ? matches[0].slice(key.length + 1) : undefined;
}

const nowSeconds = () => Math.floor(Date.now() / 1000);
const toHex = (bytes: Uint8Array) => Array.from(bytes, (byte) => byte.toString(16).padStart(2, "0")).join("");
const hash = async (value: string) => toHex(new Uint8Array(await crypto.subtle.digest("SHA-256", encoder.encode(value))));

export async function sessionTokenHash(token?: string) {
  return token && hex256.test(token) ? hash(token) : undefined;
}

export async function readSession(db: D1Database, token: string) {
  if (!hex256.test(token)) return null;
  const tokenHash = await hash(token);
  const now = nowSeconds();
  const account = await db.prepare(
    "SELECT a.id, a.email, " + accountName("a.id") + " AS display_name, s.expires_at FROM spotter_access_sessions s " +
    "JOIN spotter_access_accounts a ON s.account_id = a.id WHERE s.token_hash = ? AND s.expires_at > ?",
  ).bind(tokenHash, now).first<Account & { expires_at: number }>();
  if (account && account.expires_at - now <= sessionSeconds - renewalSeconds) {
    // Sliding renewal, at most once a day. It only extends a session that is still valid, so a
    // sign-out or an expiry that lands first stays final. A failed write leaves the current end in place.
    try {
      await db.prepare("UPDATE spotter_access_sessions SET expires_at = ? WHERE token_hash = ? AND expires_at > ? AND expires_at < ?")
        .bind(now + sessionSeconds, tokenHash, now, now + sessionSeconds).run();
    } catch {
      console.error("Spotter session renewal failed");
    }
  }
  return account && {
    userId: account.id,
    email: account.email,
    displayName: account.display_name,
    fullName: account.display_name,
  };
}

export async function startSession(db: D1Database, data: z.infer<typeof signInInput>, previous?: string) {
  const account = await db.prepare("SELECT id FROM spotter_access_accounts WHERE email = ? AND access_hash = ?")
    .bind(data.email, await hash(data.accessCode)).first<{ id: string }>();
  if (!account) return null;
  return startAccountSession(db, account.id, previous);
}

export async function startAccountSession(db: D1Database, accountId: string, previous?: string) {
  const token = toHex(crypto.getRandomValues(new Uint8Array(32)));
  const now = nowSeconds();
  const writes = [db.prepare("DELETE FROM spotter_access_sessions WHERE expires_at <= ?").bind(now)];
  const oldHash = await sessionTokenHash(previous);
  if (oldHash) writes.push(db.prepare("DELETE FROM spotter_access_sessions WHERE token_hash = ?").bind(oldHash));
  writes.push(db.prepare("INSERT INTO spotter_access_sessions (token_hash, account_id, expires_at) VALUES (?, ?, ?)")
    .bind(await hash(token), accountId, now + sessionSeconds));
  await db.batch(writes);
  return token;
}

export async function endSession(db: D1Database, token?: string) {
  if (token && hex256.test(token)) {
    await db.prepare("DELETE FROM spotter_access_sessions WHERE token_hash = ?").bind(await hash(token)).run();
  }
}

/** Ends every login of the account except the one making the request. Push registrations end with their login. */
export async function endOtherSessions(db: D1Database, accountId: string, token?: string) {
  const current = await sessionTokenHash(token);
  if (!current) return 0;
  const { meta } = await db.prepare("DELETE FROM spotter_access_sessions WHERE account_id = ? AND token_hash <> ? " +
    "AND EXISTS (SELECT 1 FROM spotter_access_sessions WHERE account_id = ? AND token_hash = ?)")
    .bind(accountId, current, accountId, current).run();
  return meta.changes;
}

export function sessionCookie(token = "") {
  return `${sessionCookieName}=${token}; Max-Age=${token ? cookieSeconds : 0}; Path=/; HttpOnly; Secure; SameSite=Lax`;
}
