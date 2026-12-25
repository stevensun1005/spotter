import { HttpError } from "@/server/http";
import { asDate } from "@/shared/dates";
import { accountName } from "@/features/auth/display-name";
import { blockedBetween } from "@/features/friends/blocks";

export type Membership = { connectionId: string; invite: string; creator: string; partnerId: string | null; partnerName: string | null };

export const activePair = "EXISTS (SELECT 1 FROM members m JOIN members p ON p.room = m.room " +
  "WHERE m.room = ? AND m.user = ? AND p.user = ? AND p.user <> m.user)";

export function membership(db: D1Database, user: string) {
  return db.prepare(
    "SELECT r.id AS connectionId, r.invite, r.owner AS creator, p.user AS partnerId, " + accountName("p.user", "p.name") + " AS partnerName " +
    "FROM members m JOIN rooms r ON r.id = m.room " +
    "LEFT JOIN members p ON p.room = m.room AND p.user <> m.user WHERE m.user = ?"
  ).bind(user).first<Membership>();
}

export async function joinPair(db: D1Database, owner: string, name: string, invite: string) {
  // A room with one person waiting who is neither the caller nor blocked.
  const open = "FROM rooms r WHERE r.invite = ? AND (SELECT COUNT(*) FROM members m WHERE m.room = r.id) = 1 " +
    "AND NOT EXISTS (SELECT 1 FROM members waiting WHERE waiting.room = r.id AND (waiting.user = ? OR " +
    blockedBetween("waiting.user", "?") + "))";
  const openArgs = [invite, owner, owner, owner];
  const [, joined] = await db.batch([
    // The caller may have created a room of their own and still be alone in it.
    db.prepare("DELETE FROM members AS own WHERE own.user = ? " +
      "AND NOT EXISTS (SELECT 1 FROM members peer WHERE peer.room = own.room AND peer.user <> own.user) AND EXISTS (SELECT 1 " + open + ")")
      .bind(owner, ...openArgs),
    db.prepare("INSERT OR IGNORE INTO members (user, room, name, share_nutrition) SELECT ?, r.id, ?, 0 " + open)
      .bind(owner, name, ...openArgs),
    // Meals stay private until each person turns sharing on. Only a new pairing resets the person who was waiting,
    // so this statement has to follow the insert directly.
    db.prepare("UPDATE members SET share_nutrition = 0 WHERE changes() > 0 AND room = (SELECT id FROM rooms WHERE invite = ?)")
      .bind(invite),
    db.prepare("DELETE FROM friend_requests AS request WHERE EXISTS (SELECT 1 FROM members joined " +
      "JOIN members partner ON partner.room = joined.room AND partner.user <> joined.user " +
      "JOIN rooms r ON r.id = joined.room WHERE joined.user = ? AND r.invite = ? " +
      "AND request.first_id = MIN(joined.user, partner.user) AND request.second_id = MAX(joined.user, partner.user))")
      .bind(owner, invite),
    // Requests to become partners are over for both, as when one is accepted.
    db.prepare("DELETE FROM buddy_requests AS request WHERE EXISTS (SELECT 1 FROM members joined " +
      "JOIN members partner ON partner.room = joined.room AND partner.user <> joined.user " +
      "JOIN rooms r ON r.id = joined.room WHERE joined.user = ? AND r.invite = ? " +
      "AND (request.first_id IN (joined.user, partner.user) OR request.second_id IN (joined.user, partner.user)))")
      .bind(owner, invite),
    db.prepare("DELETE FROM rooms WHERE owner = ? AND NOT EXISTS (SELECT 1 FROM members WHERE room = rooms.id)").bind(owner),
  ]);
  if (joined.meta.changes) return;
  // A retry after a lost answer finds the caller already in that room.
  const member = await membership(db, owner);
  if (!member?.partnerId || member.invite !== invite) throw new HttpError(409, "邀请码无效、搭子已满，或你已有训练搭子。");
}

const pairChanged = () => new HttpError(409, "搭子已变更，请刷新后重试。");

export async function disconnectPair(db: D1Database, owner: string, partner: string, connection: string) {
  const [, removed] = await db.batch([
    db.prepare("DELETE FROM friend_links WHERE first_id = MIN(?, ?) AND second_id = MAX(?, ?) AND linked = 0 AND " +
      activePair).bind(owner, partner, owner, partner, connection, owner, partner),
    db.prepare("DELETE FROM members WHERE room = ? AND " + activePair).bind(connection, connection, owner, partner),
    db.prepare("DELETE FROM rooms WHERE id = ? AND NOT EXISTS (SELECT 1 FROM members WHERE room = ?)").bind(connection, connection),
  ]);
  if (!removed.meta.changes) throw pairChanged();
}

export function validTimeZone(value: string) {
  try { new Intl.DateTimeFormat("en-CA", { timeZone: value }); return true; }
  catch { return false; }
}

export async function sendPairCheer(db: D1Database, owner: string, partner: string, connection: string, timeZone: string,
  sentAt = new Date()) {
  const date = asDate(sentAt, timeZone);
  const id = "cheer-" + connection + "-" + date;
  const payload = JSON.stringify({ date, connection, recipient: partner });
  const saved = await db.prepare(
    "INSERT INTO entries (owner, id, kind, payload, updated) SELECT ?, ?, 'cheer', ?, ? WHERE " + activePair +
    " ON CONFLICT(owner, id) DO NOTHING"
  ).bind(owner, id, payload, sentAt.toISOString(), connection, owner, partner).run();
  if (!saved.meta.changes) {
    const current = await db.prepare("SELECT 1 WHERE " + activePair).bind(connection, owner, partner).first();
    if (!current) throw pairChanged();
  }
}
