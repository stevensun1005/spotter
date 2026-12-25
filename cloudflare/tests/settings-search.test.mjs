import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

const read = (name) => readFileSync(new URL("../features/settings/" + name, import.meta.url), "utf8");

test("the settings search knows every switch and link by the name on its page", () => {
  const hub = read("settings-hub.tsx");
  const names = ["workout-settings.tsx", "display-settings.tsx", "settings-content.tsx", "equipment-settings.tsx", "sign-out-others.tsx"]
    .flatMap((file) => [...read(file).matchAll(/<(?:Toggle|Select|Count|SettingsLink) label="([^"]+)"|<strong>([^<{]+)<\/strong>/g)].map((match) => match[1] ?? match[2]));
  // These lines explain an outside service or show a number.
  const texts = new Set(["Apple Watch 和 Apple 健康", "Garmin", "WHOOP", "iPhone", "Chrome 与 Edge", "今天", "本月", "打开最近一次训练的心率", "训练画面"]);
  const missing = [...new Set(names)].filter((name) => !texts.has(name) && !hub.includes(name));
  assert.ok(names.length > 40, String(names.length));
  assert.deepEqual(missing, []);
});
