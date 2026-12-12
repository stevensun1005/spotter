import { accountName } from "@/features/auth/display-name";
import { HttpError } from "@/server/http";
import { publicName } from "./public-name";
import type { BlockedPerson, SafetyMutation, SafetyState } from "./safety-model";

const day = 86_400_000;
const dailyReportLimit = 20;
const personMissing = () => new HttpError(404, "找不到这位用户。");
const accounts = "FROM spotter_access_accounts a CROSS JOIN spotter_access_accounts p WHERE a.id = ? AND p.id = ?";

export async function blockedPeople(db: D1Database, owner: string): Promise<BlockedPerson[]> {
  const { results } = await db.prepare(
    "SELECT b.blocked AS id, " + accountName("b.blocked", "'训练好友'") + " AS name, b.created_at AS blockedAt " +
    "FROM social_blocks b WHERE b.owner = ? ORDER BY b.created_at DESC, b.blocked"
  ).bind(owner).all<BlockedPerson>();
  return results.map((person) => ({ ...person, name: publicName(person.name) }));
}

// A request to someone the sender has blocked gets a clear answer. The reverse direction stays indistinguishable
// from an account that cannot be found, so a block is never revealed to the blocked person.
export async function requireNotBlockedByOwner(db: D1Database, owner: string, target: string) {
  const blocked = await db.prepare("SELECT 1 FROM social_blocks WHERE owner = ? AND blocked = ?").bind(owner, target).first();
  if (blocked) throw new HttpError(409, "你已拉黑对方，解除拉黑后才能发送申请。");
}

async function block(db: D1Database, owner: string, target: string, now: Date) {
  if (owner === target) throw new HttpError(400, "不能拉黑自己。");
  const [first, second] = [owner, target].sort();
  // Every cleanup runs only once the block exists, in the same D1 transaction.
  const active = " AND EXISTS (SELECT 1 FROM social_blocks WHERE owner = ? AND blocked = ?)";
  const between = (from: string, to: string) => "((" + from + " = ? AND " + to + " = ?) OR (" + from + " = ? AND " + to + " = ?))";
  const pair = [owner, target, target, owner];
  const stamp = now.toISOString();
  await db.batch([
    db.prepare("INSERT INTO social_blocks (owner, blocked, created_at) SELECT a.id, p.id, ? " + accounts +
      " ON CONFLICT(owner, blocked) DO NOTHING").bind(stamp, owner, target),
    db.prepare("DELETE FROM friend_links WHERE first_id = ? AND second_id = ?" + active).bind(first, second, owner, target),
    db.prepare("DELETE FROM friend_requests WHERE first_id = ? AND second_id = ?" + active).bind(first, second, owner, target),
    db.prepare("DELETE FROM buddy_requests WHERE first_id = ? AND second_id = ?" + active).bind(first, second, owner, target),
    db.prepare("DELETE FROM friend_feed_cheers WHERE " + between("sender", "recipient") + active).bind(...pair, owner, target),
    db.prepare("DELETE FROM notifications WHERE " + between("actor", "recipient") + active).bind(...pair, owner, target),
    // A blocked training buddy is unpaired, like a manual disconnect. Appointments go with the pair space.
    db.prepare("DELETE FROM members WHERE room IN (SELECT m.room FROM members m JOIN members peer ON peer.room = m.room " +
      "WHERE m.user = ? AND peer.user = ?)" + active).bind(owner, target, owner, target),
    db.prepare("DELETE FROM rooms WHERE owner IN (?, ?) AND NOT EXISTS (SELECT 1 FROM members WHERE room = rooms.id)" + active)
      .bind(owner, target, owner, target),
    db.prepare("UPDATE coaching_assignments SET status = 'cancelled' WHERE status = 'pending' AND link_id IN (" +
      "SELECT id FROM coaching_links WHERE ended_at IS NULL AND " + between("coach_id", "student_id") + ")" + active)
      .bind(...pair, owner, target),
    db.prepare("UPDATE coaching_links SET ended_at = ? WHERE ended_at IS NULL AND " + between("coach_id", "student_id") + active)
      .bind(stamp, ...pair, owner, target),
  ]);
  const saved = await db.prepare("SELECT 1 FROM social_blocks WHERE owner = ? AND blocked = ?").bind(owner, target).first();
  if (!saved) throw personMissing();
}

async function report(db: D1Database, owner: string, mutation: Extract<SafetyMutation, { action: "report" }>, now: Date) {
  if (owner === mutation.id) throw new HttpError(400, "不能举报自己。");
  // One open report per person: sending again replaces the earlier reason and details.
  const saved = await db.prepare(
    "INSERT INTO social_reports (id, reporter, reported, reported_name, reason, details, created_at) " +
    "SELECT ?, a.id, p.id, " + accountName("p.id", "'训练好友'") + ", ?, ?, ? " + accounts +
    " AND (SELECT COUNT(*) FROM social_reports r WHERE r.reporter = a.id AND r.created_at > ?) < ? " +
    "ON CONFLICT(reporter, reported) WHERE resolved_at IS NULL DO UPDATE SET reported_name = excluded.reported_name, " +
    "reason = excluded.reason, details = excluded.details, created_at = excluded.created_at RETURNING id"
  ).bind(crypto.randomUUID(), mutation.reason, mutation.details ?? "", now.toISOString(), owner, mutation.id,
    new Date(now.getTime() - day).toISOString(), dailyReportLimit).first();
  if (saved) return;
  const known = await db.prepare("SELECT 1 " + accounts).bind(owner, mutation.id).first();
  if (!known) throw personMissing();
  throw new HttpError(429, "今天的举报次数已达上限，请明天再试。");
}

export async function changeSafety(db: D1Database, owner: string, mutation: SafetyMutation, now = new Date()): Promise<SafetyState> {
  if (mutation.expectedOwner && mutation.expectedOwner !== owner) {
    throw new HttpError(403, "当前登录账号已切换，请重新打开好友页面。");
  }
  if (mutation.action === "unblock") {
    await db.prepare("DELETE FROM social_blocks WHERE owner = ? AND blocked = ?").bind(owner, mutation.id).run();
  } else if (mutation.action === "block") {
    await block(db, owner, mutation.id, now);
  } else {
    await report(db, owner, mutation, now);
    if (mutation.block) await block(db, owner, mutation.id, now);
    return { blocked: await blockedPeople(db, owner), reported: true };
  }
  return { blocked: await blockedPeople(db, owner) };
}
