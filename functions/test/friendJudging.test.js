const assert = require("assert");
const {isVotableBy} = require("../voteQueue");
const {selectForCaptioning} = require("../autoRender");
const {RECORDED_MODES} = require("../matchmaking");
let passed = 0;
function test(name, fn) { fn(); passed++; }

const now = Date.now();
const friend = {mode: "friend", status: "completed", voteFinalized: false,
  player1Id: "a", player2Id: "b", completedAtMs: now - 60000};

test("friend battles are recorded again (2026-11-09)", () => {
  assert.ok(RECORDED_MODES.includes("friend"));
});
test("a stranger can judge a friend battle; the two friends can't", () => {
  assert.strictEqual(isVotableBy(friend, "judge", now), true);
  assert.strictEqual(isVotableBy(friend, "a", now), false);
});
test("friend battles are never paid-captioned", () => {
  const c = (mode) => ({mode, voteFinalized: true, finalizedAtMs: now - 1000,
    voteCount: 9, player1FinalWeight: 5, player2FinalWeight: 4});
  const picked = selectForCaptioning([c("friend"), c("ranked")], {now});
  assert.deepStrictEqual(picked.map((p) => p.mode), ["ranked"]);
});

// --- "Keep it private" friend battles (2026-12-17) -------------------------
const {matchesWorthNudging} = require("../voteReminder");
const {needsFirstRender} = require("../autoRender");
const {resolveClipGrant, DENY} = require("../clipGrants");
const {spectateProblem, isLiveNow} = require("../spectator");
const priv = {...friend, private: true};

test("a private friend battle never enters the vote queue", () => {
  assert.strictEqual(isVotableBy(priv, "judge", now), false);
});
test("a private friend battle never triggers a vote reminder", () => {
  const m = {...priv, voteCount: 0, windowEndMs: now + 60 * 60 * 1000};
  assert.strictEqual(matchesWorthNudging([m], now).length, 0);
  assert.strictEqual(matchesWorthNudging([{...m, private: false}], now).length, 1);
});
test("a private friend battle is never auto-rendered", () => {
  const m = {...priv, recording: {files: ["x.mp4"]}};
  assert.strictEqual(needsFirstRender(m, now), false);
  assert.strictEqual(needsFirstRender({...m, private: false}, now), true);
});
test("a private friend battle has no clip to grant", () => {
  const v = resolveClipGrant({user: {}, match: {...priv, voteFinalized: true},
    uid: "a", source: "subscription", price: 0,
    entitlement: {state: "subscriber"}, enforced: false});
  assert.strictEqual(v.allowed, false);
  assert.strictEqual(v.reason, DENY.privateBattle);
});
test("a private friend battle is never watchable live", () => {
  const live = {...priv, status: "pending", liveWatchable: true,
    createdAt: now - 1000};
  assert.strictEqual(spectateProblem({match: live, uid: "x"}), "private-battle");
  assert.strictEqual(isLiveNow(live, now), false);
});
console.log(`friendJudging: ${passed} checks passed`);
