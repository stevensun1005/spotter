import { z } from "zod";
import { dateSchema } from "@/shared/dates";
import { measurements } from "./measurements";

const sample = z.object({
  id: z.string().uuid().transform((value) => value.toLowerCase()),
  date: dateSchema,
  measuredAt: z.string().datetime(),
  metric: z.enum(["weight", "fat"]),
  value: z.number().finite(),
}).refine(({ metric, value }) => value >= measurements[metric].min && value <= measurements[metric].max);

export const bodyHistoryImport = z.object({
  expectedOwner: z.string().min(1).max(120),
  samples: z.array(sample).min(1).max(100),
});

export async function saveAppleHealthBodyHistory(db: D1Database, owner: string, samples: z.infer<typeof sample>[]) {
  const entries = samples.map(({ id, date, measuredAt, metric, value }) => ({
    kind: "nutrition",
    id,
    date,
    appleHealth: { measuredAt },
    entry: metric === "weight" ? { type: "weight", kg: value } : { type: "measurement", metric, value },
  }));
  // An Apple Health UUID is stable across imports, including the older single-record sync path.
  // Ignore conflicts in the insert itself so concurrent imports and edits never replace existing rows.
  const { meta } = await db.prepare(
    "INSERT INTO personal_library (owner, kind, id, day, payload, updated) " +
    "SELECT ?, 'nutrition', json_extract(value, '$.id'), json_extract(value, '$.date'), value, ? " +
    "FROM json_each(?) WHERE 1 ON CONFLICT (owner, kind, id) DO NOTHING"
  ).bind(owner, new Date().toISOString(), JSON.stringify(entries)).run();
  return { saved: meta.changes, skipped: samples.length - meta.changes };
}
