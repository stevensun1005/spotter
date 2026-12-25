import { matchingSummary, sampleCollection, sourceSummary, timeMismatch, type TimeWindow } from "./model";

export function timeValue(value: string, zone = "") {
  const cleaned = value.trim();
  if (/^\d{10,13}$/.test(cleaned)) return cleaned.length === 10 ? Number(cleaned) * 1000 : Number(cleaned);
  // Spreadsheets drop the seconds and leading zeros and write the date with slashes.
  const match = cleaned.match(/^(\d{4})([-/.])(\d{1,2})\2(\d{1,2})(?:T|\s+)(\d{1,2}):(\d{2})(?::(\d{2})(\.\d+)?)?\s*(Z|(?:UTC|GMT)Z?|(?:UTC|GMT)?[+-]\d{2}:?\d{2})?$/i);
  if (!match) return NaN;
  const [, year, , month, day, hour, minute, second = "00", fraction = "", written = ""] = match;
  const offset = (written || zone.trim()).replace(/^(?:UTC|GMT)(?=[+-])/i, "").replace(/^(?:UTC|GMT)Z?$/i, "Z").replace(/^([+-]\d{2})(\d{2})$/, "$1:$2");
  if (offset && !/^(?:Z|[+-]\d{2}:\d{2})$/i.test(offset)) return NaN;
  return Date.parse([year, month.padStart(2, "0"), day.padStart(2, "0")].join("-") + "T" + hour.padStart(2, "0") + ":" + minute + ":" +
    second + fraction.slice(0, 4) + offset);
}

const entities: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'" };
const plainText = (value: string) => value.replace(/&(?:#(\d+)|#x([\da-f]+)|(\w+));/gi, (all, decimal, hex, name) =>
  name ? entities[name] ?? all : String.fromCodePoint(Math.min(0x10ffff, decimal ? Number(decimal) : parseInt(hex, 16))));

const attributes = {
  startDate: /\bstartDate\s*=\s*(?:"([^"]*)"|'([^']*)')/,
  value: /\bvalue\s*=\s*(?:"([^"]*)"|'([^']*)')/,
  sourceName: /\bsourceName\s*=\s*(?:"([^"]*)"|'([^']*)')/,
  device: /\bdevice\s*=\s*(?:"([^"]*)"|'([^']*)')/,
};

export function appleParser(window: TimeWindow) {
  // A watch and a chest strap can both write to Apple Health. Mixed together they give an average nobody had.
  const devices = new Map<string, { name: string; watch: boolean; samples: ReturnType<typeof sampleCollection> }>();
  const attribute = (tag: string, pattern: RegExp) => { const match = tag.match(pattern); return match?.[1] ?? match?.[2] ?? ""; };
  const decoder = new TextDecoder();
  let tail = "";
  return {
    feed(bytes: Uint8Array, final = false) {
      const input = tail + decoder.decode(bytes, { stream: !final });
      const lastTag = input.lastIndexOf("<");
      const partial = lastTag > input.lastIndexOf(">") && input.length - lastTag < 8192;
      tail = partial ? input.slice(lastTag) : "";
      const text = partial ? input.slice(0, lastTag) : input;
      for (const tag of text.matchAll(/<Record\b([^<>]*)>/g)) {
        if (!/\btype\s*=\s*["']HKQuantityTypeIdentifierHeartRate["']/.test(tag[1])) continue;
        const at = timeValue(attribute(tag[1], attributes.startDate));
        const rate = attribute(tag[1], attributes.value);
        if (!rate || !(at >= window.from && at <= window.to)) continue;
        const source = attribute(tag[1], attributes.sourceName);
        const device = attribute(tag[1], attributes.device);
        const model = device.match(/hardware:([^,&]+)/)?.[1] ?? device.match(/model:([^,&]+)/)?.[1] ?? "";
        const key = source + "\n" + model;
        let found = devices.get(key);
        if (!found) {
          found = { name: plainText(source).replace(/\s+/g, " ").trim().slice(0, 160).trim(), watch: /watch/i.test(source + " " + device),
            samples: sampleCollection(window) };
          devices.set(key, found);
        }
        found.samples.add(at, Number(rate));
      }
    },
    /** One device, chosen as the iPhone app does: an Apple Watch first, then the one with most readings. */
    finish() {
      const [best] = [...devices.values()].sort((a, b) => Number(b.watch) - Number(a.watch) || b.samples.count() - a.samples.count());
      const data = best?.samples.collect("apple");
      if (!data) throw timeMismatch(window);
      return best.name ? { ...data, sourceName: best.name } : data;
    },
  };
}

export function readTcx(text: string, window: TimeWindow) {
  const samples = sampleCollection(window);
  const field = (value: string, name: string) =>
    value.match(new RegExp("<(?:[\\w-]+:)?" + name + "\\b[^>]*>([^<]*)</(?:[\\w-]+:)?" + name + ">"))?.[1]?.trim();
  for (const [, trackpoint] of text.matchAll(/<(?:[\w-]+:)?Trackpoint\b[^>]*>([\s\S]*?)<\/(?:[\w-]+:)?Trackpoint>/g)) {
    const time = field(trackpoint, "Time");
    const heart = trackpoint.match(/<(?:[\w-]+:)?HeartRateBpm\b[^>]*>([\s\S]*?)<\/(?:[\w-]+:)?HeartRateBpm>/)?.[1];
    const value = heart && field(heart, "Value");
    if (time && value) samples.add(timeValue(time), Number(value));
  }
  const data = samples.collect("tcx");
  if (!data) throw timeMismatch(window, samples.outside());
  return data;
}

function* csvRows(text: string) {
  let row: string[] = [];
  let field = "";
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const char = text[i];
    if (quoted) {
      if (char !== '"') field += char;
      else if (text[i + 1] === '"') { field += '"'; i++; }
      else quoted = false;
    } else if (char === '"' && !field) quoted = true;
    else if (char === ",") { row.push(field); field = ""; }
    else if (char === "\n" || char === "\r") {
      if (char === "\r" && text[i + 1] === "\n") i++;
      if (row.length || field) yield [...row, field];
      row = [];
      field = "";
    } else field += char;
  }
  if (quoted) throw new Error("CSV 有未闭合的引号。");
  if (row.length || field) yield [...row, field];
}

/** The file has rows, but none of their times could be read. Asking to check the workout time would mislead. */
function unreadableTime(value: string) {
  return new Error("读不懂文件里的时间「" + value.trim().slice(0, 40) + "」。请改成 2026-12-25 18:05:00 这样的格式再导入。");
}

export function readCsv(text: string, window: TimeWindow) {
  const rows = csvRows(text.replace(/^\uFEFF/, ""));
  const header = rows.next().value?.map((key) => key.trim().toLowerCase().replace(/[^a-z0-9]+/g, "")) ?? [];
  const lookup = (...keys: string[]) => header.findIndex((name) => keys.includes(name));
  const from = header.findIndex((name) => /^(workout|activity)(start|starttime)/.test(name));
  const to = header.findIndex((name) => /^(workout|activity)(end|endtime)/.test(name));
  const average = lookup("averagehr", "averagehrbpm", "averageheartrate", "averageheartratebpm", "avghr", "avghrbpm");
  const maximum = lookup("maxhr", "maxhrbpm", "maxheartrate", "maxheartratebpm", "maximumheartrate", "maximumheartratebpm", "peakhrbpm");
  const zone = lookup("timezone", "workouttimezone", "cycletimezone", "activitytimezone", "timezoneoffset");
  if (from >= 0 && to >= 0 && (average >= 0 || maximum >= 0)) {
    let unread: string | undefined;
    const records = Array.from(rows, (row) => {
      const start = timeValue(row[from] ?? "", row[zone]);
      if (Number.isNaN(start) && row[from]?.trim()) unread ??= row[from] + (zone >= 0 ? " " + row[zone] : "");
      return sourceSummary("whoop", start, timeValue(row[to] ?? "", row[zone]), row[average], row[maximum]);
    });
    if (unread && records.every((record) => Number.isNaN(record.from))) throw unreadableTime(unread);
    const match = matchingSummary(window, records);
    if (!match) throw timeMismatch(window);
    return match;
  }
  const time = lookup("time", "timestamp", "datetime", "date", "startdate");
  const heart = lookup("heartrate", "heartratebpm", "bpm", "hr", "hrbpm", "value");
  if (time < 0 || heart < 0) throw new Error("CSV 需要 time 与 bpm 列，或 WHOOP 的训练起止时间与心率摘要。");
  const samples = sampleCollection(window);
  const dateColumn = lookup("date", "day");
  const timeColumn = lookup("time", "starttime");
  let unread: string | undefined;
  let read = false;
  for (const row of rows) {
    // Some exports keep the day and the time of day in two columns.
    const split = timeColumn >= 0 && dateColumn >= 0 && /^\s*\d{1,2}:\d{2}/.test(row[timeColumn] ?? "");
    const day = (row[dateColumn] ?? "").trim();
    const value = !split ? row[time] ?? "" : /\d:\d{2}/.test(day) ? day : day + " " + row[timeColumn].trim();
    const at = timeValue(value, row[zone]);
    if (!Number.isNaN(at)) read = true;
    else if (value.trim()) unread ??= value;
    samples.add(at, Number(row[heart]));
  }
  if (!read && unread) throw unreadableTime(unread);
  const data = samples.collect("csv");
  if (!data) throw timeMismatch(window, samples.outside());
  return data;
}
