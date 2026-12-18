/**
 * Local tests for who may watch a live tournament match
 * (functions/spectator.js). Runs with `node test/spectator.test.js`.
 *
 * THIS IS A RULE ABOUT WATCHING VIDEO OF REAL PEOPLE, so it is worth
 * pinning exactly rather than inferring from behaviour. generateAgoraToken
 * refuses a token for any match the caller is not playing in - a fix made
 * specifically to stop anyone dropping in on a stranger's live battle.
 * Spectating is a second door, and if it is one condition too wide it
 * quietly reopens that hole.
 */

const assert = require("assert");
const {spectateProblem, judgesTableProblem, spectatorUid, MESSAGES} =
  require("../spectator");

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

const liveRunning = {format: "mainstage", status: "live"};
const match = {
  mode: "tournament",
  status: "pending",
  player1Id: "alice",
  player2Id: "bob",
  mainStage: {tournamentId: "ms1", roundIdx: 0, matchIdx: 0},
  channelName: "ms_abc",
};
const ask = (over = {}) => spectateProblem({
  match, tournament: liveRunning, uid: "carol", ...over,
});

// --- the one case that is allowed ----------------------------------------

test("a stranger may watch a running Main Stage battle", () => {
  assert.strictEqual(ask(), null);
});

test("an in_progress match is watchable too, not just a pending one", () => {
  assert.strictEqual(ask({match: {...match, status: "in_progress"}}), null);
});

// --- everything else is refused ------------------------------------------

test("THE RULE THAT MUST NOT WIDEN: an ordinary ranked match is private", () => {
  // This is the whole point. Somebody in a live tournament chose to
  // perform in front of an audience; two strangers paired at random did
  // not, and letting spectators into their channel would undo the fix
  // that closed that hole.
  assert.strictEqual(ask({match: {...match, mode: "ranked"}}),
      "not-a-tournament-match");
});

test("a friend battle is private too", () => {
  assert.strictEqual(ask({match: {...match, mode: "friend"}}),
      "not-a-tournament-match");
});

test("a Main Stage finals battle is watchable (the whole show)", () => {
  // The weekly finals are the event the crowd AND the judges turn up for,
  // so a mainstage battle must be spectatable. It links via `mainStage`
  // (not `tournament`/`climb`) and its tournament runs with status "live".
  const msMatch = {...match, tournament: undefined,
    mainStage: {tournamentId: "ms1", roundIdx: 0, matchIdx: 0}};
  assert.strictEqual(
      ask({match: msMatch, tournament: {format: "mainstage", status: "live"}}),
      null);
});

test("a Main Stage week not yet live is not watchable", () => {
  const msMatch = {...match, tournament: undefined,
    mainStage: {tournamentId: "ms1", roundIdx: 0, matchIdx: 0}};
  // "locked" is the pre-show state; the running word for mainstage is "live".
  assert.strictEqual(
      ask({match: msMatch, tournament: {format: "mainstage", status: "locked"}}),
      "not-running");
  // The only "running" word for a mainstage week is "live"; in_progress is not.
  assert.strictEqual(
      ask({match: msMatch,
        tournament: {format: "mainstage", status: "in_progress"}}),
      "not-running");
});

test("an ASYNC tournament match is not spectatable", () => {
  // Nobody is assembled to watch it, and its players did not sign up for
  // a live audience.
  assert.strictEqual(
      ask({tournament: {format: "async", status: "in_progress"}}),
      "not-a-live-event");
});

test("a live tournament that is not running yet is not watchable", () => {
  assert.strictEqual(ask({tournament: {...liveRunning, status: "open"}}),
      "not-running");
  assert.strictEqual(ask({tournament: {...liveRunning, status: "completed"}}),
      "not-running");
});

test("a finished match is not watchable live", () => {
  // The clip is how you see a finished battle, and that path has its own
  // consent and takedown rules.
  for (const status of ["completed", "abandoned"]) {
    assert.strictEqual(ask({match: {...match, status}}), "already-finished");
  }
});

test("a match with no tournament link is refused", () => {
  assert.strictEqual(ask({match: {...match, mainStage: undefined}}),
      "not-a-tournament-match");
});

test("a missing tournament document is refused rather than assumed live", () => {
  assert.strictEqual(ask({tournament: null}), "tournament-not-found");
});

test("a missing match is refused", () => {
  assert.strictEqual(ask({match: null}), "match-not-found");
});

test("the players themselves are sent to the player path", () => {
  // They need a PUBLISHER token, not this one - handing them a subscriber
  // token would put them in their own match unable to speak.
  assert.strictEqual(ask({uid: "alice"}), "you-are-playing");
  assert.strictEqual(ask({uid: "bob"}), "you-are-playing");
});

test("every refusal has a message a human can read", () => {
  const reasons = ["match-not-found", "you-are-playing",
    "not-a-tournament-match", "tournament-not-found", "not-a-live-event",
    "not-running", "already-finished", "private-battle"];
  for (const r of reasons) {
    assert.ok(MESSAGES[r] && MESSAGES[r].length > 0, `no message for ${r}`);
  }
});

// --- the uid a spectator joins with --------------------------------------

test("spectator uids never collide with the players' fixed 1 and 2", () => {
  // Players join as uid 1 and 2 so the recording layout can name their
  // regions. A spectator landing on either would be composited into the
  // recording as if they were a player.
  for (const id of ["a", "alice", "zzzzzzzzzzzz", "1", "2", ""]) {
    assert.ok(spectatorUid(id) > 2, `uid for ${id} was ${spectatorUid(id)}`);
  }
});

test("the same account always gets the same spectator uid", () => {
  // Otherwise one person reopening the screen accumulates as a crowd of
  // ghosts in the channel - and Agora bills per participant-minute.
  assert.strictEqual(spectatorUid("carol"), spectatorUid("carol"));
  assert.notStrictEqual(spectatorUid("carol"), spectatorUid("dave"));
});

// --- the judges' video table (debate phase) ------------------------------

const msLive = {format: "mainstage", status: "live"};
const debateMatch = {
  status: "completed", // battle over
  player1Id: "alice",
  player2Id: "bob",
  mainStage: {tournamentId: "ms1", roundIdx: 0, matchIdx: 0},
};
const askJT = (over = {}) => judgesTableProblem({
  match: debateMatch, tournament: msLive, ...over,
});

test("the judges' table is watchable once the battle is over, not yet decided", () => {
  assert.strictEqual(askJT(), null);
});

test("the table is NOT watchable while the battle is still being fought", () => {
  assert.strictEqual(
      askJT({match: {...debateMatch, status: "in_progress"}}), "no-debate-yet");
  assert.strictEqual(
      askJT({match: {...debateMatch, status: "pending"}}), "no-debate-yet");
});

test("once the verdict lands, the table is over", () => {
  assert.strictEqual(
      askJT({match: {...debateMatch, judgeWinnerId: "alice"}}), "debate-over");
});

test("the table requires a live mainstage tournament", () => {
  assert.strictEqual(
      askJT({tournament: {format: "async", status: "live"}}), "not-a-live-event");
  assert.strictEqual(
      askJT({tournament: {format: "mainstage", status: "locked"}}), "not-running");
  assert.strictEqual(askJT({tournament: null}), "tournament-not-found");
});

test("a non-Main-Stage match has no judges' table", () => {
  const {mainStage, ...noMs} = debateMatch;
  assert.strictEqual(askJT({match: noMs}), "not-a-tournament-match");
  assert.strictEqual(askJT({match: null}), "match-not-found");
});

test("judgesTableProblem does NOT block battlers (they may watch the panel)", () => {
  // It takes no uid at all - a just-finished battler watching the panel decide
  // their fate is the point, so there is nothing to block on.
  assert.strictEqual(askJT(), null);
});

// --- opt-in "live watch" everyday matches (both players opted in) ---
const liveWatchable = {
  mode: "ranked",
  status: "in_progress",
  player1Id: "alice",
  player2Id: "bob",
  liveWatchable: true,
  channelName: "match_xyz",
};
const askLive = (over = {}) => spectateProblem({
  match: liveWatchable, tournament: null, uid: "carol", ...over,
});

test("an opted-in everyday match IS watchable while in progress", () => {
  assert.strictEqual(askLive(), null);
});

test("an opted-in everyday match is NOT watchable once finished", () => {
  assert.strictEqual(
      askLive({match: {...liveWatchable, status: "completed"}}),
      "already-finished");
});

test("a participant can't spectate their own opted-in match", () => {
  assert.strictEqual(askLive({uid: "alice"}), "you-are-playing");
});

test("an everyday match NOT opted in is still refused (no live audience)", () => {
  assert.strictEqual(
      askLive({match: {...liveWatchable, liveWatchable: false}}),
      "not-a-tournament-match");
});

// "Live now" (getLiveWatchableMatches): only battles genuinely in progress.
{
  const {isLiveNow, LIVE_MAX_AGE_MS, LIVE_NO_HEARTBEAT_GRACE_MS,
    LIVE_HEARTBEAT_STALE_MS} = require("../spectator");
  const now = 1_800_000_000_000;
  const ts = (ms) => ({toMillis: () => ms});
  const base = {
    liveWatchable: true, status: "pending",
    player1Id: "a", player2Id: "b",
    createdAt: ts(now - 5 * 60 * 1000),
    lastSeenAt: {a: now - 5000, b: now - 8000},
  };

  test("a fresh opted-in battle with live heartbeats is live", () => {
    assert.strictEqual(isLiveNow(base, now), true);
  });
  test("in_progress also counts", () => {
    assert.strictEqual(isLiveNow({...base, status: "in_progress"}, now), true);
  });
  test("a finished opted-in match is NOT live (keeps liveWatchable)", () => {
    for (const status of ["completed", "no_contest", "cancelled", undefined]) {
      assert.strictEqual(isLiveNow({...base, status}, now), false, status);
    }
  });
  test("not opted in is never live", () => {
    assert.strictEqual(isLiveNow({...base, liveWatchable: false}, now), false);
    assert.strictEqual(isLiveNow({...base, liveWatchable: undefined}, now), false);
  });
  test("a crashed pending match whose heartbeats went stale is not live", () => {
    const stale = now - LIVE_HEARTBEAT_STALE_MS - 1;
    assert.strictEqual(
        isLiveNow({...base, lastSeenAt: {a: stale, b: stale - 9000}}, now), false);
  });
  test("one phone still beating keeps it live", () => {
    assert.strictEqual(
        isLiveNow({...base, lastSeenAt: {a: now - 10 * 60 * 1000, b: now - 3000}}, now),
        true);
  });
  test("an old pending match is not live even with a heartbeat", () => {
    assert.strictEqual(
        isLiveNow({...base, createdAt: ts(now - LIVE_MAX_AGE_MS - 1)}, now), false);
  });
  test("no heartbeat yet (camera check): live only while young", () => {
    const young = {...base, lastSeenAt: {}, createdAt: ts(now - 60 * 1000)};
    assert.strictEqual(isLiveNow(young, now), true);
    const old = {...young,
      createdAt: ts(now - LIVE_NO_HEARTBEAT_GRACE_MS - 1)};
    assert.strictEqual(isLiveNow(old, now), false);
    assert.strictEqual(isLiveNow({...young, lastSeenAt: undefined}, now), true);
  });
  test("missing createdAt is not live", () => {
    assert.strictEqual(isLiveNow({...base, createdAt: undefined}, now), false);
  });
  test("createdAt as a Date or number works", () => {
    assert.strictEqual(isLiveNow({...base, createdAt: new Date(now - 60000)}, now), true);
    assert.strictEqual(isLiveNow({...base, createdAt: now - 60000}, now), true);
  });
}

console.log(`spectator: ${passed} checks passed`);
