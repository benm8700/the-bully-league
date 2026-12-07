// Text invites expire after 7 days; attached challenges last 24h (2026-12-06).
const assert = require("assert");
const {phoneInviteExpired, PHONE_INVITE_TTL_MS, ATTACHED_CHALLENGE_TTL_MS} =
  require("../phoneSignup");

const now = 1_800_000_000_000;
const day = 24 * 60 * 60 * 1000;
let n = 0;
function check(name, fn) { fn(); n++; console.log("  ok  " + name); }

check("an invite from an hour ago is still good", () =>
  assert.strictEqual(phoneInviteExpired({createdAtMs: now - 3600e3}, now), false));
check("an invite from 6 days ago is still good", () =>
  assert.strictEqual(phoneInviteExpired({createdAtMs: now - 6 * day}, now), false));
check("an invite from 8 days ago has expired", () =>
  assert.strictEqual(phoneInviteExpired({createdAtMs: now - 8 * day}, now), true));
check("an invite with no date is not thrown away", () =>
  assert.strictEqual(phoneInviteExpired({}, now), false));
check("invite window is 7 days", () => assert.strictEqual(PHONE_INVITE_TTL_MS, 7 * day));
check("attached challenge lasts 24 hours", () =>
  assert.strictEqual(ATTACHED_CHALLENGE_TTL_MS, day));
console.log(`\n${n} checks passed.`);
