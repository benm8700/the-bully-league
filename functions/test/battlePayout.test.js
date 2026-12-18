/**
 * Pure rules for whether a finished battle pays (functions/battlePayout.js):
 * dead air pays nothing, and only the first N paying battles between the same
 * two players in 24h pay.
 *
 * Run: node test/battlePayout.test.js
 */
const assert = require("assert");
const {
  sanitiseEndReason, pairKey, deadAirFromTurnLog, isDeadAir,
  repeatPairDecision, payoutWithheld, DEFAULT_PAIR_MAX, PAIR_WINDOW_MS,
} = require("../battlePayout");
const {readPointsSettings} = require("../points");

let passed = 0;
function check(name, fn) {
  fn();
  passed++;
  console.log(`  ok - ${name}`);
}

console.log("battlePayout");

const HOUR = 60 * 60 * 1000;

check("end reason: only the engine's known values survive", () => {
  assert.strictEqual(sanitiseEndReason("dead_air"), "dead_air");
  assert.strictEqual(sanitiseEndReason("time"), "time");
  assert.strictEqual(sanitiseEndReason("done"), "done");
  assert.strictEqual(sanitiseEndReason("DEAD AIR"), null);
  assert.strictEqual(sanitiseEndReason({}), null);
  assert.strictEqual(sanitiseEndReason(undefined), null);
});

check("pair key is order-independent", () => {
  assert.strictEqual(pairKey("bob", "alice"), pairKey("alice", "bob"));
  assert.strictEqual(pairKey("alice", "bob"), "alice__bob");
});

const roundsLog = (lastN, o = 1) => ({
  kind: "rounds", turnCount: 6, turnMs: 15000,
  events: [{t: 1, f: "a", n: 1, r: {}, o: 0}, {t: 2, f: null, n: lastN, r: {}, o}],
});

check("turn log: ending before the last turn reads as dead air", () => {
  assert.strictEqual(deadAirFromTurnLog(roundsLog(3)), true);
  assert.strictEqual(deadAirFromTurnLog(roundsLog(5)), true);
});

check("turn log: a full six turns is NOT dead air", () => {
  assert.strictEqual(deadAirFromTurnLog(roundsLog(6)), false);
});

check("turn log: no end marker, chess kind, or nothing at all is NOT dead air", () => {
  assert.strictEqual(deadAirFromTurnLog(roundsLog(3, 0)), false);
  assert.strictEqual(deadAirFromTurnLog({...roundsLog(3), kind: "chess"}), false);
  assert.strictEqual(deadAirFromTurnLog(null), false);
  assert.strictEqual(deadAirFromTurnLog({kind: "rounds", events: []}), false);
});

check("either device reporting dead_air is enough", () => {
  assert.strictEqual(isDeadAir({endReasons: {a: "time", b: "dead_air"}}), true);
  assert.strictEqual(isDeadAir({endReasons: {a: "time", b: "time"}}), false);
  assert.strictEqual(isDeadAir({}), false);
  assert.strictEqual(isDeadAir(), false);
  assert.strictEqual(isDeadAir({endReasons: {a: "time"}, turnLog: roundsLog(3)}), true);
});

check("repeat pair: the first two in 24h pay, the third does not", () => {
  const t0 = 1e12;
  let d = repeatPairDecision([], "m1", t0);
  assert.strictEqual(d.pays, true);
  d = repeatPairDecision(d.entries, "m2", t0 + HOUR);
  assert.strictEqual(d.pays, true);
  const third = repeatPairDecision(d.entries, "m3", t0 + 2 * HOUR);
  assert.strictEqual(third.pays, false);
  assert.strictEqual(third.entries.length, 2, "a refused match uses no slot");
});

check("repeat pair: a slot frees up 24h after the battle that used it", () => {
  const t0 = 1e12;
  const entries = [{matchId: "m1", atMs: t0}, {matchId: "m2", atMs: t0 + HOUR}];
  assert.strictEqual(repeatPairDecision(entries, "m3", t0 + PAIR_WINDOW_MS - 1).pays, false);
  const later = repeatPairDecision(entries, "m3", t0 + PAIR_WINDOW_MS);
  assert.strictEqual(later.pays, true);
  assert.deepStrictEqual(later.entries.map((e) => e.matchId), ["m2", "m3"]);
});

check("repeat pair: deciding the same match twice is idempotent", () => {
  const t0 = 1e12;
  const entries = [{matchId: "m1", atMs: t0}, {matchId: "m2", atMs: t0 + HOUR}];
  const again = repeatPairDecision(entries, "m2", t0 + 2 * HOUR);
  assert.strictEqual(again.pays, true);
  assert.strictEqual(again.duplicate, true);
  assert.strictEqual(again.entries.length, 2);
});

check("repeat pair: the cap is configurable and junk entries are dropped", () => {
  const t0 = 1e12;
  const junk = [null, {matchId: 5, atMs: t0}, {matchId: "x", atMs: "nope"}];
  assert.strictEqual(repeatPairDecision(junk, "m1", t0, {max: 1}).pays, true);
  const one = [{matchId: "m1", atMs: t0}];
  assert.strictEqual(repeatPairDecision(one, "m2", t0, {max: 1}).pays, false);
  assert.strictEqual(repeatPairDecision(one, "m2", t0, {max: 0}).pays, true,
      "a nonsense cap falls back to the default of 2");
});

check("only an explicit pays:false withholds (old matches still pay)", () => {
  assert.strictEqual(payoutWithheld({battlePayout: {pays: false}}), true);
  assert.strictEqual(payoutWithheld({battlePayout: {pays: true}}), false);
  assert.strictEqual(payoutWithheld({}), false);
  assert.strictEqual(payoutWithheld(null), false);
});

check("the repeat-pair cap defaults to 2 and is console-tunable", () => {
  assert.strictEqual(DEFAULT_PAIR_MAX, 2);
  assert.strictEqual(readPointsSettings(null).repeatPairPaidPerDay, 2);
  assert.strictEqual(readPointsSettings({repeatPairPaidPerDay: 3}).repeatPairPaidPerDay, 3);
  assert.strictEqual(readPointsSettings({repeatPairPaidPerDay: 0}).repeatPairPaidPerDay, 2);
});

console.log(`\n${passed} checks passed.`);
