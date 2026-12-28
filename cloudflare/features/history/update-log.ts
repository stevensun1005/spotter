import { hasCompletedWorkout, type Session } from "@/features/training/model";
import { isPerSideLoad } from "@/features/training/volume";
import { HttpError } from "@/server/http";
import { syncWorkoutProteinMeal } from "@/features/training/protein-nutrition";
import { sameJson } from "@/shared/same-json";

function mergeEdit(prior: Session, next: Session): Session {
  const exercises = prior.plan.exercises.map((item, i) => {
    const name = next.plan.exercises[i].name;
    const move = { ...item, sets: next.rows[i].length };
    if (name === item.name) return move;
    // 每手重量 in the cue doubles the volume. The weights stay as they were logged, so they still count the same way.
    const perSide = isPerSideLoad(item);
    const cue = isPerSideLoad({ name }) !== perSide && isPerSideLoad({ name, cue: item.cue }) === perSide ? item.cue : undefined;
    return { ...move, name, catalogueId: undefined, sourceName: undefined, cue };
  });
  const proteinShake = next.proteinShake ?? prior.proteinShake;
  const proteinProduct = proteinShake ? next.proteinProduct ?? prior.proteinProduct : undefined;
  const data: Session = { ...prior, date: next.date, minutes: next.minutes, note: next.note, rows: next.rows,
    ...(next.cardio && { cardio: next.cardio }),
    proteinShake, plan: { ...prior.plan, title: next.plan.title, exercises } };
  if (proteinProduct) data.proteinProduct = proteinProduct;
  else delete data.proteinProduct;
  return data;
}

export async function updateLog(db: D1Database, owner: string, id: string, revision: string, next: Session, now: string) {
  const existing = await db.prepare("SELECT payload, updated FROM entries WHERE owner = ? AND id = ? AND kind = 'log'")
    .bind(owner, id).first<{ payload: string; updated: string }>();
  const stale = () => new HttpError(409, "记录已在别处更新，请关闭后重新打开。");
  if (!existing) throw stale();
  const prior = JSON.parse(existing.payload) as Session;
  if (existing.updated !== revision) {
    // The same edit is sent again when its answer was lost. It is already stored, so it is not a conflict.
    if (Boolean(next.cardio) === Boolean(prior.cardio) && next.rows.length === prior.plan.exercises.length && sameJson(mergeEdit(prior, next), prior)) {
      return { data: prior, updated: existing.updated };
    }
    throw stale();
  }
  if (Boolean(next.cardio) !== Boolean(prior.cardio)) throw new HttpError(400, "无法更改训练记录类型。");
  if (next.rows.length !== prior.plan.exercises.length) throw new HttpError(400, "请从训练详情编辑相应动作的组数。");
  const data = mergeEdit(prior, next);
  const { proteinProduct } = data;
  if (!hasCompletedWorkout(data)) throw new HttpError(400, data.cardio ? "请记录有氧训练时长。" : "请至少保留一组完成记录。");
  const write = db.prepare("UPDATE entries SET payload = ?, updated = ? WHERE owner = ? AND id = ? AND kind = 'log' AND updated = ?")
    .bind(JSON.stringify(data), now, owner, id, revision);
  const servingChanged = JSON.stringify(prior.proteinProduct) !== JSON.stringify(proteinProduct) ||
    Boolean(proteinProduct && prior.date !== data.date);
  const saved = servingChanged ? (await db.batch([write, syncWorkoutProteinMeal(db, owner, id, data, now)]))[0]
    : await write.run();
  if (!saved.meta.changes) throw stale();
  return { data, updated: now };
}
