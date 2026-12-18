/**
 * Every push maps to exactly one user-facing switch (2026-12-17).
 *
 * Scans functions/*.js for the `category: "..."` each push is sent with and
 * checks (1) the category is in notifications.js CATEGORIES, so
 * sendToUsers / wantsCategory honour a mute, and (2) the bell screen
 * (lib/screens/settings/notification_settings_screen.dart) has a card for
 * it. A push with no switch can only be silenced by blocking the whole app
 * at the OS level.
 *
 * Run: node test/notificationCategories.test.js
 */
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const {CATEGORIES} = require("../notifications");

let checks = 0;
function check(name, fn) {
  fn();
  checks++;
  console.log(`ok - ${name}`);
}

const fnDir = path.join(__dirname, "..");
const sent = new Map(); // category -> [files]
for (const file of fs.readdirSync(fnDir)) {
  if (!file.endsWith(".js") || file === "notifications.js") continue;
  const src = fs.readFileSync(path.join(fnDir, file), "utf8");
  for (const m of src.matchAll(/category:\s*"([a-z_]+)"/g)) {
    if (!sent.has(m[1])) sent.set(m[1], new Set());
    sent.get(m[1]).add(file);
  }
}

const screen = fs.readFileSync(path.join(fnDir, "..", "lib", "screens",
    "settings", "notification_settings_screen.dart"), "utf8");
const screenKeys = new Set(
    [...screen.matchAll(/key:\s*'([a-z_]+)'/g)].map((m) => m[1]));

check("the scan found the pushes", () => {
  assert.ok(sent.size >= 8, `only found ${[...sent.keys()]}`);
});

check("every category a push is sent with is mutable server-side", () => {
  for (const [c, files] of sent) {
    assert.ok(CATEGORIES.includes(c),
        `${c} (${[...files]}) is not in notifications.js CATEGORIES`);
  }
});

check("every category a push is sent with has a card on the bell screen", () => {
  for (const [c, files] of sent) {
    assert.ok(screenKeys.has(c),
        `${c} (${[...files]}) has no toggle in notification_settings_screen.dart`);
  }
});

check("the screen offers no switch for a category nothing sends", () => {
  for (const k of screenKeys) {
    assert.ok(sent.has(k), `toggle '${k}' has no push behind it`);
  }
});

console.log(`\n${checks} checks passed.`);
