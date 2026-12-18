/**
 * Local simulation of the matchmaking pairing rules (functions/
 * matchmaking.js). Runs with plain `node test/matchmaking.test.js` - no
 * emulator, no network, no Firebase credentials, because selectOpponent /
 * applyPairing are pure and take the queue as a plain object.
 *
 * This exists for the same reason the tournament bracket simulation did:
 * the bye-handling bug CLAUDE.md documents was found by a local trial
 * sweep before it ever reached a device, and pairing has the same shape -
 * a handful of interacting rules (two-way blocking, cooldown-as-
 * preference, time-widening tier bands, stale pruning) where the failure
 * is silent and only shows up for particular queue compositions.
 *
 * The concurrency section models what an RTDB transaction on the queue
 * node actually guarantees: the callback may re-run against updated data,
 * and only one writer commits at a time. The property that matters is
 * that no player is ever paired into two different matches at once.
 */

const assert = require("assert");
const {
  selectOpponent,
  applyPairing,
  isOnCooldown,
  utcDayKey,
  TIER_OPEN_ALL_MS,
  TIER_WIDEN_MIN_MS,
  TIER_WIDEN_MAX_MS,
  tierBandFor,
  clampTierOpenAllMs,
  pickRejoinableMatch,
  REJOIN_MAX_AGE_MS,
  REPEAT_OPPONENT_COOLDOWN_MS,
  STALE_ENTRY_MS,
  MAX_SKIPS_PER_DAY,
  applyLeave,
  leaveOutcome,
  battleForfeitDecision,
  BATTLE_FORFEIT_STALE_MS,
  friendBattleBothGone,
  FRIEND_BOTH_GONE_STALE_MS,
} = require("../matchmaking");
const {RANK_TIERS} = require("../rating");

const NOW = 1_700_000_000_000;

function entry(uid, overrides = {}) {
  return {
    uid,
    username: uid,
    rating: 1200,
    tierIndex: 4,
    blockedUserIds: [],
    recentOpponentIds: {},
    joinedAt: NOW,
    status: "waiting",
    canNotify: true,
    ...overrides,
  };
}

function queueOf(...entries) {
  return Object.fromEntries(entries.map((e) => [e.uid, e]));
}

let passed = 0;
function test(name, fn) {
  try {
    fn();
    passed++;
  } catch (e) {
    console.error(`FAIL: ${name}\n  ${e.message}`);
    process.exitCode = 1;
  }
}

// --- Tier proximity and time-based widening -------------------------------

test("same tier pairs immediately", () => {
  const q = queueOf(entry("a"), entry("b"));
  assert.strictEqual(selectOpponent(q, "a", NOW).uid, "b");
});

test("a one-tier gap pairs IMMEDIATELY (your tier +/- one, from t=0)", () => {
  // The revamp (2026-11-01): phase 1 searches your tier and one above and
  // below at once, so an adjacent-tier opponent pairs on the first poll
  // rather than after a 15s widen. This is the fix for the beta's slow pairing.
  const q = queueOf(entry("a", {tierIndex: 4}), entry("b", {tierIndex: 5}));
  assert.strictEqual(selectOpponent(q, "a", NOW).uid, "b");
  const below = queueOf(entry("a", {tierIndex: 4}), entry("c", {tierIndex: 3}));
  assert.strictEqual(selectOpponent(below, "a", NOW).uid, "c");
});

test("a two-tier gap is refused in phase 1, then opens up", () => {
  const q = queueOf(entry("a", {tierIndex: 4}), entry("b", {tierIndex: 6}));
  assert.strictEqual(selectOpponent(q, "a", NOW), null, "two tiers is > band 1");
  // Still refused just before the open-all threshold...
  assert.strictEqual(selectOpponent(q, "a", NOW + TIER_OPEN_ALL_MS - 1), null);
  // ...and accepted once every tier opens.
  assert.strictEqual(selectOpponent(q, "a", NOW + TIER_OPEN_ALL_MS).uid, "b");
});

test("even the widest gap matches once all tiers open", () => {
  const q = queueOf(entry("a", {tierIndex: 0}), entry("b", {tierIndex: 9}));
  assert.strictEqual(selectOpponent(q, "a", NOW), null, "9 tiers is > band 1");
  assert.strictEqual(
      selectOpponent(q, "a", NOW + TIER_OPEN_ALL_MS).uid, "b",
      "nobody should be able to wait forever",
  );
});

test("tierBandFor is 1 before the threshold and all-tiers at/after it", () => {
  assert.strictEqual(tierBandFor(0, 18000), 1);
  assert.strictEqual(tierBandFor(17999, 18000), 1);
  assert.strictEqual(tierBandFor(18000, 18000), RANK_TIERS.length);
  // The all-tiers band must exceed the widest possible gap (tiers 0..len-1).
  assert.ok(tierBandFor(99999, 18000) >= RANK_TIERS.length - 1);
});

test("clampTierOpenAllMs accepts an in-range value and rounds to ms", () => {
  assert.strictEqual(clampTierOpenAllMs(18), 18000);
  assert.strictEqual(clampTierOpenAllMs(5), TIER_WIDEN_MIN_MS);
  assert.strictEqual(clampTierOpenAllMs(120), TIER_WIDEN_MAX_MS);
  assert.strictEqual(clampTierOpenAllMs(12.4), 12000);
});

test("clampTierOpenAllMs rejects out-of-range or non-numeric values", () => {
  // Rejected -> null, so the caller keeps the default rather than pairing on
  // a nonsense threshold a console typo introduced.
  assert.strictEqual(clampTierOpenAllMs(0), null);
  assert.strictEqual(clampTierOpenAllMs(4), null, "below the 5s floor");
  assert.strictEqual(clampTierOpenAllMs(9999), null, "above the 120s ceiling");
  assert.strictEqual(clampTierOpenAllMs(-10), null);
  assert.strictEqual(clampTierOpenAllMs("18"), null, "a string is not a number");
  assert.strictEqual(clampTierOpenAllMs(undefined), null);
  assert.strictEqual(clampTierOpenAllMs(NaN), null);
  assert.strictEqual(clampTierOpenAllMs(Infinity), null);
});

test("a custom (shorter) open-all threshold opens all tiers sooner", () => {
  // The threshold is live-configurable (config/matchSettings.tierOpenAllSeconds),
  // threaded through selectOpponent. A 2-tier gap needs all tiers open: with a
  // 5s threshold that arrives at 5s, where the 18s default would still refuse.
  const q = queueOf(entry("a", {tierIndex: 4}), entry("b", {tierIndex: 6}));
  const at5s = NOW + 5000;
  assert.strictEqual(
      selectOpponent(q, "a", at5s, 5000).uid, "b",
      "a 5s threshold should pair a 2-tier gap at 5s",
  );
  assert.strictEqual(
      selectOpponent(q, "a", at5s, TIER_OPEN_ALL_MS), null,
      "the 18s default should still refuse the same gap at 5s",
  );
});

// --- Self-heal: route a desynced player back into their pending match ------

test("pickRejoinableMatch returns a recent pending match the caller is in", () => {
  const now = NOW;
  const m = {
    id: "m1", status: "pending", mode: "ranked",
    player1Id: "a", player2Id: "b", createdAtMs: now - 60_000,
  };
  assert.strictEqual(pickRejoinableMatch([m], "a", "ranked", now).id, "m1");
  assert.strictEqual(pickRejoinableMatch([m], "b", "ranked", now).id, "m1");
});

test("pickRejoinableMatch ignores settled, wrong-mode, foreign, or stale matches", () => {
  const now = NOW;
  const base = {id: "m", mode: "ranked", player1Id: "a", player2Id: "b", createdAtMs: now};
  assert.strictEqual(
      pickRejoinableMatch([{...base, status: "completed"}], "a", "ranked", now), null,
      "a finished match is not rejoinable");
  assert.strictEqual(
      pickRejoinableMatch([{...base, status: "abandoned"}], "a", "ranked", now), null);
  assert.strictEqual(
      pickRejoinableMatch([{...base, status: "pending", mode: "improv"}], "a", "ranked", now), null,
      "a different mode's match must not be routed into the ranked queue");
  assert.strictEqual(
      pickRejoinableMatch([{...base, status: "pending", player1Id: "x", player2Id: "y"}], "a", "ranked", now),
      null, "not a participant");
  assert.strictEqual(
      pickRejoinableMatch([{...base, status: "pending", createdAtMs: now - REJOIN_MAX_AGE_MS - 1}], "a", "ranked", now),
      null, "an ancient pending doc is not resurrected");
});

test("pickRejoinableMatch prefers the most recent pending match", () => {
  const now = NOW;
  const older = {id: "old", status: "pending", mode: "ranked", player1Id: "a", player2Id: "b", createdAtMs: now - 120_000};
  const newer = {id: "new", status: "pending", mode: "ranked", player1Id: "a", player2Id: "c", createdAtMs: now - 10_000};
  assert.strictEqual(pickRejoinableMatch([older, newer], "a", "ranked", now).id, "new");
});

// --- Blocking -------------------------------------------------------------

test("blocking is honoured in the blocker's direction", () => {
  const q = queueOf(entry("a", {blockedUserIds: ["b"]}), entry("b"));
  assert.strictEqual(selectOpponent(q, "a", NOW), null);
});

test("blocking is honoured in the blocked party's direction too", () => {
  // b blocked a; a must not be served b either, or the block is useless.
  const q = queueOf(entry("a"), entry("b", {blockedUserIds: ["a"]}));
  assert.strictEqual(selectOpponent(q, "a", NOW), null);
});

test("a block never leaks past widening", () => {
  const q = queueOf(entry("a", {blockedUserIds: ["b"]}), entry("b", {tierIndex: 9}));
  const muchLater = NOW + 50 * TIER_OPEN_ALL_MS;
  assert.strictEqual(selectOpponent(q, "a", muchLater), null);
});

// --- Repeat-opponent cooldown --------------------------------------------

test("a recent opponent is skipped when someone else is available", () => {
  const q = queueOf(
      entry("a", {recentOpponentIds: {b: NOW - 1000}}),
      entry("b"),
      entry("c"),
  );
  assert.strictEqual(selectOpponent(q, "a", NOW).uid, "c");
});

test("a recent opponent IS used when they're the only option", () => {
  // CLAUDE.md: availability takes priority over the cooldown when the
  // pool is small - the cooldown is a preference, not a hard filter.
  const q = queueOf(entry("a", {recentOpponentIds: {b: NOW - 1000}}), entry("b"));
  assert.strictEqual(selectOpponent(q, "a", NOW).uid, "b");
});

test("the cooldown expires after its window", () => {
  const old = NOW - REPEAT_OPPONENT_COOLDOWN_MS - 1;
  assert.strictEqual(isOnCooldown(entry("a", {recentOpponentIds: {b: old}}), entry("b"), NOW), false);
});

test("the cooldown applies from either side's record", () => {
  const a = entry("a");
  const b = entry("b", {recentOpponentIds: {a: NOW - 1000}});
  assert.strictEqual(isOnCooldown(a, b, NOW), true);
});

test("the legacy plain-array recentOpponentIds shape is treated as on cooldown", () => {
  // CLAUDE.md's schema documents this field as "[array with timestamps]";
  // nothing wrote it before completeMatch, so tolerate both shapes rather
  // than throwing on an old document.
  const a = entry("a", {recentOpponentIds: ["b"]});
  assert.strictEqual(isOnCooldown(a, entry("b"), NOW), true);
});

// --- Stale entries --------------------------------------------------------

test("an abandoned entry with no device is never paired against", () => {
  // Without a registered device there is nobody to push, so a long wait
  // cannot become a standing challenge - it stays an ordinary wait and is
  // pruned. Pairing against it would cost a live player five minutes
  // waiting on someone who can never be told they were matched.
  const q = queueOf(
      entry("a"),
      entry("b", {joinedAt: NOW - STALE_ENTRY_MS - 1, canNotify: false}),
  );
  assert.strictEqual(selectOpponent(q, "a", NOW), null);
});

test("a long wait becomes a standing challenge instead of being pruned", () => {
  // This used to assert the opposite: an entry older than the stale
  // threshold was dropped and its owner could not pair. That was the whole
  // problem standing challenges exist to fix - queue outside a busy hour,
  // find nobody, and leave with nothing. A wait that long is now a standing
  // challenge, which is exactly what should be pairable.
  const q = queueOf(entry("a", {joinedAt: NOW - STALE_ENTRY_MS - 1}), entry("b"));
  const picked = selectOpponent(q, "a", NOW);
  assert.ok(picked, "a long-waiting player should still be able to pair");
  assert.strictEqual(picked.uid, "b");
  assert.strictEqual(q["a"].status, "standing");
});

test("a standing challenge outlives the app being closed", () => {
  // The entire point: someone queueing hours later matches it instantly.
  const q = queueOf(
      entry("asleep", {joinedAt: NOW - 3 * 60 * 60 * 1000}),
      entry("fresh"),
  );
  const picked = selectOpponent(q, "fresh", NOW);
  assert.ok(picked);
  assert.strictEqual(picked.uid, "asleep");
});

test("a standing challenge is eventually forgotten", () => {
  // A challenge left days ago would pair someone against an opponent who
  // has long since forgotten they queued.
  const q = queueOf(
      entry("ancient", {joinedAt: NOW - 7 * 60 * 60 * 1000}),
      entry("fresh"),
  );
  assert.strictEqual(selectOpponent(q, "fresh", NOW), null);
});

test("a live opponent is always preferred over a standing one", () => {
  // A live player can battle in the next thirty seconds; a standing one
  // has to be woken by a push and may never answer. Pairing against a
  // sleeper while someone live sits in the same queue would make the app
  // feel slowest exactly when it is busiest.
  const q = queueOf(
      entry("me"),
      entry("standing", {joinedAt: NOW - 60 * 60 * 1000, rating: 1200}),
      entry("live", {joinedAt: NOW - 1000, rating: 1400}),
  );
  const picked = selectOpponent(q, "me", NOW);
  // Picked despite being much further away in rating.
  assert.strictEqual(picked.uid, "live");
});

test("an unwakeable player never becomes a standing challenge", () => {
  // However long they wait. Being pushed is the entire mechanism, so an
  // entry that cannot be pushed has nothing to offer the pool.
  const q = queueOf(
      entry("nodevice", {joinedAt: NOW - 5 * 60 * 60 * 1000, canNotify: false}),
      entry("me"),
  );
  assert.strictEqual(selectOpponent(q, "me", NOW), null);
});

test("a standing challenge survives being taken up and released", () => {
  // Releasing an unanswered challenge returns it to the pool rather than
  // deleting it, so a player who was briefly away is not punished for one
  // missed push.
  const q = queueOf(entry("a", {joinedAt: NOW - 2 * 60 * 1000}), entry("b"));
  const first = selectOpponent(q, "b", NOW);
  assert.strictEqual(first.uid, "a");
  // Simulate release: status goes back to standing rather than vanishing.
  q["a"] = {...q["a"], status: "standing"};
  const second = selectOpponent(q, "b", NOW + 1000);
  assert.strictEqual(second.uid, "a");
});

// --- Selection quality ----------------------------------------------------

test("the closest-rated candidate wins", () => {
  const q = queueOf(
      entry("a", {rating: 1200}),
      entry("far", {rating: 1400}),
      entry("near", {rating: 1210}),
  );
  assert.strictEqual(selectOpponent(q, "a", NOW).uid, "near");
});

test("equal ratings break toward whoever waited longest", () => {
  const q = queueOf(
      entry("a"),
      entry("recent", {joinedAt: NOW - 1000}),
      entry("patient", {joinedAt: NOW - 60_000}),
  );
  assert.strictEqual(selectOpponent(q, "a", NOW).uid, "patient");
});

test("an already-matched player is not re-paired", () => {
  const q = queueOf(entry("a"), entry("b", {status: "matched"}));
  assert.strictEqual(selectOpponent(q, "a", NOW), null);
});

test("a player already matched cannot pair again themselves", () => {
  const q = queueOf(entry("a", {status: "matched"}), entry("b"));
  assert.strictEqual(selectOpponent(q, "a", NOW), null);
});

// --- Account status gating ------------------------------------------------

/**
 * Mirrors enterQueue's gate. Kept as a tiny local helper rather than
 * exporting the whole callable, which needs Firestore.
 *
 * Regression: an ABSENT accountStatus must count as active. Accounts
 * created before Build Order step 9 introduced the field have no value,
 * and an earlier version of this check used `!== "active"`, which locked
 * every legacy account out of matchmaking. Caught live on two real
 * pre-step-9 test accounts.
 */
function isQueueEligible(user) {
  return (user.accountStatus ?? "active") === "active";
}

test("an account with no accountStatus field can still queue", () => {
  assert.strictEqual(isQueueEligible({}), true);
  assert.strictEqual(isQueueEligible({accountStatus: undefined}), true);
});

test("an explicitly banned or flagged account cannot queue", () => {
  assert.strictEqual(isQueueEligible({accountStatus: "banned"}), false);
  assert.strictEqual(isQueueEligible({accountStatus: "flagged"}), false);
});

test("an explicitly active account can queue", () => {
  assert.strictEqual(isQueueEligible({accountStatus: "active"}), true);
});

// --- Daily skip allowance -------------------------------------------------

/** Mirrors skipMatch's counter read. The interesting case is the day
 * rollover: a stale skipsResetDate must reset the count rather than
 * carrying yesterday's usage forward. */
function skipsRemaining(user, today) {
  const used = user.skipsResetDate === today ? (user.skipsUsedToday ?? 0) : 0;
  return Math.max(0, MAX_SKIPS_PER_DAY - used);
}

test("the skip allowance stays within CLAUDE.md's stated 2-3 per day", () => {
  assert.ok(
      MAX_SKIPS_PER_DAY >= 2 && MAX_SKIPS_PER_DAY <= 3,
      `MAX_SKIPS_PER_DAY is ${MAX_SKIPS_PER_DAY}, outside the decided 2-3 range`,
  );
});

test("a fresh account has its full skip allowance", () => {
  assert.strictEqual(skipsRemaining({}, "2026-08-13"), MAX_SKIPS_PER_DAY);
});

test("skips used today count against the allowance", () => {
  const user = {skipsUsedToday: 1, skipsResetDate: "2026-08-13"};
  assert.strictEqual(skipsRemaining(user, "2026-08-13"), MAX_SKIPS_PER_DAY - 1);
});

test("yesterday's skips don't carry over", () => {
  const user = {skipsUsedToday: MAX_SKIPS_PER_DAY, skipsResetDate: "2026-08-12"};
  assert.strictEqual(skipsRemaining(user, "2026-08-13"), MAX_SKIPS_PER_DAY);
});

test("an exhausted allowance reports zero, never negative", () => {
  const user = {skipsUsedToday: MAX_SKIPS_PER_DAY + 5, skipsResetDate: "2026-08-13"};
  assert.strictEqual(skipsRemaining(user, "2026-08-13"), 0);
});

test("utcDayKey is a stable YYYY-MM-DD that rolls at UTC midnight", () => {
  assert.strictEqual(utcDayKey(Date.UTC(2026, 7, 13, 23, 59, 59)), "2026-08-13");
  assert.strictEqual(utcDayKey(Date.UTC(2026, 7, 14, 0, 0, 1)), "2026-08-14");
});

// --- Concurrency: the property that actually matters ----------------------

/**
 * Models an RTDB transaction on the queue node: attempts are serialised,
 * and each one re-reads current state before deciding. Two clients polling
 * at the same instant must not both claim the same opponent.
 */
function simulateConcurrentPolls(queue, pollOrder) {
  let matchSeq = 0;
  for (const uid of pollOrder) {
    const opponent = selectOpponent(queue, uid, NOW);
    if (!opponent) continue;
    const matchId = `m${matchSeq++}`;
    applyPairing(queue, uid, opponent.uid, matchId, `match_${matchId}`);
  }
  return queue;
}

function assertQueueConsistent(queue, label) {
  const byMatch = new Map();
  for (const e of Object.values(queue)) {
    if (e.status !== "matched") continue;
    assert.ok(e.matchId, `${label}: matched entry ${e.uid} has no matchId`);
    assert.ok(e.opponentId, `${label}: matched entry ${e.uid} has no opponentId`);
    // The opponent must agree that they're paired with us, in the same match.
    const opp = queue[e.opponentId];
    assert.ok(opp, `${label}: ${e.uid} paired with absent player ${e.opponentId}`);
    assert.strictEqual(opp.opponentId, e.uid, `${label}: pairing is not mutual for ${e.uid}`);
    assert.strictEqual(opp.matchId, e.matchId, `${label}: ${e.uid} and ${opp.uid} disagree on matchId`);
    byMatch.set(e.matchId, (byMatch.get(e.matchId) ?? 0) + 1);
  }
  for (const [matchId, count] of byMatch) {
    assert.strictEqual(count, 2, `${label}: match ${matchId} has ${count} players, expected exactly 2`);
  }
}

test("no player is ever double-booked, across randomised queues", () => {
  // Deterministic PRNG so a failure is reproducible from the seed alone.
  let seed = 12345;
  const rand = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;

  for (let trial = 0; trial < 2000; trial++) {
    const size = 2 + Math.floor(rand() * 9); // 2..10 players
    const ids = Array.from({length: size}, (_, i) => `p${i}`);
    const entries = ids.map((id) =>
      entry(id, {
        rating: 1000 + Math.floor(rand() * 800),
        tierIndex: Math.floor(rand() * 10),
        joinedAt: NOW - Math.floor(rand() * 5 * TIER_OPEN_ALL_MS),
        blockedUserIds: rand() < 0.15 ? [ids[Math.floor(rand() * size)]] : [],
        recentOpponentIds: rand() < 0.2 ?
          {[ids[Math.floor(rand() * size)]]: NOW - Math.floor(rand() * 1000)} :
          {},
      }),
    );
    const q = queueOf(...entries);

    // Poll in a shuffled order, several rounds, as real clients would.
    const order = [];
    for (let round = 0; round < 3; round++) {
      const shuffled = [...ids].sort(() => rand() - 0.5);
      order.push(...shuffled);
    }
    simulateConcurrentPolls(q, order);
    assertQueueConsistent(q, `trial ${trial} (size ${size})`);
  }
});

test("two players polling simultaneously produce one match, not two", () => {
  const q = queueOf(entry("a"), entry("b"));
  simulateConcurrentPolls(q, ["a", "b", "a", "b"]);
  assertQueueConsistent(q, "two-player race");
  assert.strictEqual(q.a.matchId, q.b.matchId, "both players must land in the SAME match");
});

test("an odd player out stays queued rather than being dropped", () => {
  const q = queueOf(entry("a"), entry("b"), entry("c"));
  simulateConcurrentPolls(q, ["a", "b", "c"]);
  const waiting = Object.values(q).filter((e) => e.status === "waiting");
  assert.strictEqual(waiting.length, 1, "exactly one player should be left waiting");
  assertQueueConsistent(q, "odd player out");
});

// --- Judging priority in the pairing tiebreak ----------------------------

test("an active judge is paired ahead of an equal candidate", () => {
  // Both identical in tier and rating, both waiting the same length of
  // time. The only difference is that one of them judged today.
  const q = queueOf(
      entry("me"),
      entry("idle", {joinedAt: NOW - 1000}),
      entry("judge", {joinedAt: NOW - 1000, judgePriorityMs: 60000}),
  );
  assert.strictEqual(selectOpponent(q, "me", NOW).uid, "judge");
});

test("PRIORITY NEVER BEATS A CLOSER RATING - it is the LAST term", () => {
  // The whole point of the ladder is skill-appropriate pairing. A
  // reward that degraded match quality would be a punishment dressed as
  // a perk, for both players.
  const q = queueOf(
      entry("me", {rating: 1200}),
      entry("close", {rating: 1205, joinedAt: NOW}),
      entry("judge", {rating: 1400, joinedAt: NOW, judgePriorityMs: 120000}),
  );
  assert.strictEqual(selectOpponent(q, "me", NOW).uid, "close");
});

test("priority never beats a LIVE opponent for a standing challenge", () => {
  // A live player can battle in thirty seconds; a standing one has to be
  // woken by a push and may never answer. That ordering must survive.
  const q = queueOf(
      entry("me"),
      entry("live", {joinedAt: NOW}),
      entry("sleeper", {status: "standing", joinedAt: NOW - 9999999,
        judgePriorityMs: 120000}),
  );
  assert.strictEqual(selectOpponent(q, "me", NOW).uid, "live");
});

test("A LONG-WAITING NON-JUDGE STILL WINS - nobody is starved", () => {
  // 70 seconds, chosen deliberately: still a LIVE entry (past 90 it
  // becomes a standing challenge and is sorted behind every live waiter
  // anyway, which would make this test pass for the wrong reason), and
  // longer than the maximum bonus can ever be.
  const q = queueOf(
      entry("me"),
      entry("patient", {joinedAt: NOW - 70 * 1000}),
      entry("judge", {joinedAt: NOW, judgePriorityMs: 45 * 1000}),
  );
  assert.strictEqual(selectOpponent(q, "me", NOW).uid, "patient");
});

test("a forged priority cannot exceed the bound", () => {
  // Queue entries are written only by the server, but the value is
  // stored data and clamping it costs nothing. Without the clamp a
  // single bad number would outrank every real player forever.
  const q = queueOf(
      entry("me"),
      entry("patient", {joinedAt: NOW - 70 * 1000}),
      entry("cheat", {joinedAt: NOW, judgePriorityMs: Number.MAX_SAFE_INTEGER}),
  );
  assert.strictEqual(selectOpponent(q, "me", NOW).uid, "patient");
});

test("an entry with no priority field pairs exactly as before", () => {
  // Every queue entry written before this existed.
  const q = queueOf(entry("me"), entry("old", {joinedAt: NOW - 5000}),
      entry("newer", {joinedAt: NOW}));
  assert.strictEqual(selectOpponent(q, "me", NOW).uid, "old");
});

// --- applyLeave: both-exit cancels, one-exit keeps alive ---
const M = {player1Id: "a", player2Id: "b"};

test("one player leaving does NOT abandon the match", () => {
  const r = applyLeave(M, "a");
  assert.deepStrictEqual(r.leftPlayerIds, ["a"]);
  assert.strictEqual(r.abandon, false);
});

test("the SECOND player leaving abandons it", () => {
  const r = applyLeave({...M, leftPlayerIds: ["a"]}, "b");
  assert.strictEqual(r.abandon, true);
  assert.ok(r.leftPlayerIds.includes("a") && r.leftPlayerIds.includes("b"));
});

test("the same player leaving twice never abandons (no phantom second leaver)", () => {
  // A double-tap or a retry must not count one person as both.
  const r = applyLeave({...M, leftPlayerIds: ["a"]}, "a");
  assert.strictEqual(r.abandon, false);
  assert.deepStrictEqual(r.leftPlayerIds, ["a"]);
});

test("a missing leftPlayerIds field is treated as nobody-left-yet", () => {
  const r = applyLeave(M, "a");
  assert.strictEqual(r.abandon, false);
});

// --- leaveOutcome: phase- and mode-aware ---
const FRIEND_SETUP = {player1Id: "a", player2Id: "b", mode: "friend", readyPlayerIds: []};
const FRIEND_LIVE = {player1Id: "a", player2Id: "b", mode: "friend", readyPlayerIds: ["a", "b"]};
const RANKED_LIVE = {player1Id: "a", player2Id: "b", mode: "ranked", readyPlayerIds: ["a", "b"]};

test("friend SETUP: one leaving keeps it alive (can come back)", () => {
  assert.strictEqual(leaveOutcome(FRIEND_SETUP, "a").end, false);
});

test("friend SETUP: both leaving cancels it", () => {
  const r = leaveOutcome({...FRIEND_SETUP, leftPlayerIds: ["a"]}, "b");
  assert.strictEqual(r.end, true);
  assert.strictEqual(r.reason, "both-left");
});

test("friend readied, no round yet (countdown / older app): one leaving ends it", () => {
  const r = leaveOutcome(FRIEND_LIVE, "a");
  assert.strictEqual(r.end, true);
  assert.strictEqual(r.reason, "opponent-left");
});

test("friend battle UNDERWAY (battleStartedAt): one leaving keeps it running", () => {
  const r = leaveOutcome({...FRIEND_LIVE, battleStartedAt: 123}, "a");
  assert.strictEqual(r.end, false);
  assert.deepStrictEqual(r.leftPlayerIds, ["a"]);
});

test("friend battle UNDERWAY: both leaving cancels it (no contest)", () => {
  const r = leaveOutcome({...FRIEND_LIVE, battleStartedAt: 123, leftPlayerIds: ["a"]}, "b");
  assert.strictEqual(r.end, true);
  assert.strictEqual(r.reason, "both-left");
});

test("ranked battle STARTED: one leaving does NOT no-contest it (forfeit is a separate task)", () => {
  assert.strictEqual(leaveOutcome(RANKED_LIVE, "a").end, false);
});

test("ranked battle STARTED: both leaving still cancels", () => {
  const r = leaveOutcome({...RANKED_LIVE, leftPlayerIds: ["a"]}, "b");
  assert.strictEqual(r.end, true);
  assert.strictEqual(r.reason, "both-left");
});

// --- battleForfeitDecision: ranked mid-battle forfeit, server-verified ---
const T0 = 2_000_000_000_000;
const STALE = BATTLE_FORFEIT_STALE_MS + 1000;
function rankedBattle(over = {}) {
  return {
    player1Id: "a", player2Id: "b", mode: "ranked", status: "pending",
    readyPlayerIds: ["a", "b"], battleStartedAt: T0, // round has started
    lastSeenAt: {a: T0, b: T0}, leftPlayerIds: [],
    ...over,
  };
}

test("forfeit: opponent present (fresh heartbeat) -> no forfeit", () => {
  const d = battleForfeitDecision({match: rankedBattle(), uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.ok, false);
  assert.strictEqual(d.reason, "opponent-present");
});

test("forfeit: opponent's heartbeat went stale -> caller wins", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({lastSeenAt: {a: T0 + STALE, b: T0}}),
    uid: "a", nowMs: T0 + STALE});
  assert.strictEqual(d.ok, true);
  assert.strictEqual(d.winnerId, "a");
});

test("forfeit: opponent explicitly left -> caller wins immediately (no wait)", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({leftPlayerIds: ["b"]}), uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.ok, true);
  assert.strictEqual(d.winnerId, "a");
});

test("forfeit: BOTH gone -> no-contest (winnerId null)", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({leftPlayerIds: ["a", "b"]}), uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.ok, true);
  assert.strictEqual(d.winnerId, null);
  assert.strictEqual(d.reason, "both-gone");
});

test("forfeit: a caller cannot fake it - opponent's own fresh heartbeat blocks it", () => {
  // Caller is stale but opponent is fresh: no forfeit (you can't win by going
  // absent yourself, and you can't move the opponent's signal).
  const d = battleForfeitDecision({
    match: rankedBattle({lastSeenAt: {a: T0, b: T0 + STALE}}),
    uid: "a", nowMs: T0 + STALE});
  assert.strictEqual(d.ok, false);
  assert.strictEqual(d.reason, "opponent-present");
});

test("forfeit: only applies to a STARTED battle", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({readyPlayerIds: ["a"], leftPlayerIds: ["b"],
      lastSeenAt: {a: T0}, battleStartedAt: undefined}),
    uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.ok, false);
  assert.strictEqual(d.reason, "not-started");
});

test("forfeit: bio-reveal timer ran out (one ready) but both reached the battle -> settles", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({readyPlayerIds: ["a"], battleStartedAt: undefined,
      lastSeenAt: {a: T0 + STALE, b: T0}}),
    uid: "a", nowMs: T0 + STALE});
  assert.strictEqual(d.ok, true);
  assert.strictEqual(d.winnerId, null);
  assert.strictEqual(d.reason, "warmup-noncontest");
});

test("forfeit: never fires in a friend battle (no rating to forfeit)", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({mode: "friend", leftPlayerIds: ["b"]}),
    uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.ok, false);
  assert.strictEqual(d.reason, "mode");
});

test("forfeit: leaving during WARM-UP (round not started) is a no-contest, not a loss", () => {
  // battleStartedAt absent -> opponent gone settles as no-contest (no winner).
  const d = battleForfeitDecision({
    match: rankedBattle({battleStartedAt: undefined, leftPlayerIds: ["b"]}),
    uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.ok, true);
  assert.strictEqual(d.winnerId, null);
  assert.strictEqual(d.reason, "warmup-noncontest");
});

test("forfeit: once the ROUND has started, the same departure IS a loss", () => {
  const d = battleForfeitDecision({
    match: rankedBattle({battleStartedAt: T0, leftPlayerIds: ["b"]}),
    uid: "a", nowMs: T0 + 1000});
  assert.strictEqual(d.winnerId, "a");
  assert.strictEqual(d.reason, "forfeit");
});

test("forfeit: a missing heartbeat is NOT treated as absence", () => {
  // No lastSeenAt for b at all, and not in leftPlayerIds -> not evidence.
  const d = battleForfeitDecision({
    match: rankedBattle({lastSeenAt: {a: T0}}), uid: "a", nowMs: T0 + STALE});
  assert.strictEqual(d.ok, false);
  assert.strictEqual(d.reason, "opponent-present");
});

// --- friendBattleBothGone: a live friend battle is cancelled only when BOTH are gone ---
const FG = FRIEND_BOTH_GONE_STALE_MS + 1000;
function friendBattle(over = {}) {
  return {
    player1Id: "a", player2Id: "b", mode: "friend", status: "pending",
    readyPlayerIds: ["a", "b"], battleStartedAt: T0,
    lastSeenAt: {a: T0, b: T0}, leftPlayerIds: [],
    ...over,
  };
}

test("friend both-gone: both heartbeats fresh -> keeps going", () => {
  assert.strictEqual(friendBattleBothGone({match: friendBattle(), nowMs: T0 + 5000}), false);
});

test("friend both-gone: ONE heartbeat stale -> keeps going (clock runs, they can rejoin)", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({lastSeenAt: {a: T0 + FG, b: T0}}), nowMs: T0 + FG}), false);
});

test("friend both-gone: one left explicitly, other fresh -> keeps going", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({leftPlayerIds: ["b"], lastSeenAt: {a: T0 + FG, b: T0 + FG}}),
    nowMs: T0 + FG}), false);
});

test("friend both-gone: both heartbeats stale past the grace -> cancel", () => {
  assert.strictEqual(friendBattleBothGone({match: friendBattle(), nowMs: T0 + FG}), true);
});

test("friend both-gone: just inside the grace -> not yet", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle(), nowMs: T0 + FRIEND_BOTH_GONE_STALE_MS - 1}), false);
});

test("friend both-gone: one left + other stale -> cancel", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({leftPlayerIds: ["a"]}), nowMs: T0 + FG}), true);
});

test("friend both-gone: never for a battle with no battleStartedAt (setup / older app)", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({battleStartedAt: undefined}), nowMs: T0 + 10 * FG}), false);
});

test("friend both-gone: never for ranked, or a settled match", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({mode: "ranked"}), nowMs: T0 + FG}), false);
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({status: "completed"}), nowMs: T0 + FG}), false);
});

test("friend both-gone: a missing heartbeat counts from battleStartedAt, not forever fresh", () => {
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({lastSeenAt: {}}), nowMs: T0 + 1000}), false);
  assert.strictEqual(friendBattleBothGone({
    match: friendBattle({lastSeenAt: {}}), nowMs: T0 + FG}), true);
});

console.log(`matchmaking: ${passed} checks passed`);
