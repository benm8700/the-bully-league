/**
 * Local tests for friend-battle challenge rules (functions/friendBattle.js).
 * Runs with plain `node test/friendBattle.test.js`.
 *
 * The interesting rules here are all about who may be put in front of
 * whom. Challenging is the first mechanism in this app that lets one user
 * choose another - every other path pairs strangers - so the safety rules
 * that were implicit in random matchmaking have to be explicit here, and
 * getting one wrong means someone can reach a person who blocked them.
 */

const assert = require("assert");
const {
  challengeProblem, isPending, isExpired, friendMatchId,
  MAX_OUTSTANDING, CHALLENGE_TTL_MS,
  parsePrivateFlag, isPrivateBattle, visibleIncoming,
  countOutstanding, challengeAction, cancelProblem, parseFormat, formatOf,
} = require("../friendBattle");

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

const NOW = 1_700_000_000_000;
const ME = "me";
const THEM = "them";

const problem = (over = {}) => challengeProblem({
  fromUid: ME,
  from: {},
  toUid: THEM,
  to: {accountStatus: "active"},
  outstanding: 0,
  nowMs: NOW,
  ...over,
});

// --- who may be challenged ------------------------------------------------

test("an ordinary player can be challenged", () => {
  assert.strictEqual(problem(), null);
});

test("you cannot challenge yourself", () => {
  assert.ok(problem({toUid: ME}) !== null);
});

test("an unknown username is refused", () => {
  assert.ok(problem({to: null, toUid: null}) !== null);
});

test("a missing accountStatus does NOT block a challenge", () => {
  // Legacy accounts have no accountStatus at all. Treating absent as
  // not-active would make every pre-existing account unchallengeable -
  // the same missing-field trap as accountStatus in enterQueue, which
  // this project has already been bitten by once.
  assert.strictEqual(problem({to: {}}), null);
});

// --- blocking -------------------------------------------------------------

test("someone who blocked me cannot be challenged by me", () => {
  assert.ok(problem({to: {blockedUserIds: [ME]}}) !== null);
});

test("someone I blocked cannot be challenged by me either", () => {
  // Two-way, like matchmaking and the directory. A block that only
  // stopped the blocked party from initiating would be useless.
  assert.ok(problem({from: {blockedUserIds: [THEM]}}) !== null);
});

test("A BLOCK IS NEVER REVEALED - the message is the not-found one", () => {
  // Telling someone "they blocked you" invites exactly the retaliation
  // blocking exists to prevent, which is why blocking is silent
  // everywhere else in the app.
  const blocked = problem({to: {blockedUserIds: [ME]}});
  const missing = problem({to: null, toUid: null});
  assert.strictEqual(blocked, missing);
});

test("a banned account is indistinguishable from a missing one", () => {
  const banned = problem({to: {accountStatus: "banned"}});
  const missing = problem({to: null, toUid: null});
  assert.strictEqual(banned, missing,
      "confirming a named account is banned is none of a stranger's business");
});

// --- spam -----------------------------------------------------------------

test("the outstanding cap is on the SENDER", () => {
  assert.strictEqual(problem({outstanding: MAX_OUTSTANDING - 1}), null);
  assert.ok(problem({outstanding: MAX_OUTSTANDING}) !== null);
  // Capping what you can RECEIVE would let one determined person fill
  // your quota and lock out your actual friends.
});

test("the cap message says what to do about it", () => {
  const msg = problem({outstanding: MAX_OUTSTANDING});
  assert.ok(msg.includes(String(MAX_OUTSTANDING)));
});

// --- lifecycle ------------------------------------------------------------

test("a fresh challenge is pending", () => {
  const c = {status: "pending", expiresAtMs: NOW + CHALLENGE_TTL_MS};
  assert.strictEqual(isPending(c, NOW), true);
  assert.strictEqual(isExpired(c, NOW), false);
});

test("an old challenge is expired even though its status still says pending", () => {
  // Expiry is applied on read rather than by a sweep, so status alone is
  // never enough - anything asking "can this be answered" must ask
  // isPending, not status.
  const c = {status: "pending", expiresAtMs: NOW - 1};
  assert.strictEqual(isExpired(c, NOW), true);
  assert.strictEqual(isPending(c, NOW), false);
});

test("a challenge with no expiry is treated as expired, not as eternal", () => {
  assert.strictEqual(isExpired({status: "pending"}, NOW), true);
});

test("an answered challenge is not pending", () => {
  for (const status of ["accepted", "declined"]) {
    assert.strictEqual(
        isPending({status, expiresAtMs: NOW + 1000}, NOW), false);
  }
});

test("the TTL is an hour - an invitation, not an appointment", () => {
  assert.strictEqual(CHALLENGE_TTL_MS, 60 * 60 * 1000);
});

// --- match id -------------------------------------------------------------

test("the match id is DERIVED from the challenge, not generated", () => {
  // Two taps must not produce two documents for one challenge, which
  // would leave each player alone in a different channel waiting for
  // someone who is never coming. Same reasoning as tournament matches.
  assert.strictEqual(friendMatchId("abc"), friendMatchId("abc"));
  assert.notStrictEqual(friendMatchId("abc"), friendMatchId("abd"));
});

// --- "Keep it private" (2026-12-17) ---------------------------------------

test("private defaults to OFF when the client doesn't send it", () => {
  assert.strictEqual(parsePrivateFlag(undefined), false);
  assert.strictEqual(parsePrivateFlag(null), false);
});

test("private accepts real booleans only", () => {
  assert.strictEqual(parsePrivateFlag(true), true);
  assert.strictEqual(parsePrivateFlag(false), false);
  for (const bad of ["true", 1, 0, "", {}, []]) {
    assert.strictEqual(parsePrivateFlag(bad), null, `accepted ${JSON.stringify(bad)}`);
  }
});

test("only private === true makes a battle private", () => {
  assert.strictEqual(isPrivateBattle({private: true}), true);
  assert.strictEqual(isPrivateBattle({private: "true"}), false);
  assert.strictEqual(isPrivateBattle({}), false);
  assert.strictEqual(isPrivateBattle(null), false);
});

// --- incoming challenges hide blocked senders -----------------------------

test("a challenge from someone I blocked never shows as incoming", () => {
  const list = [{id: "1", fromUid: "pest"}, {id: "2", fromUid: "pal"}];
  const shown = visibleIncoming(list, {blockedUserIds: ["pest"]});
  assert.deepStrictEqual(shown.map((c) => c.id), ["2"]);
});

test("no block list (or no user doc) hides nothing", () => {
  const list = [{id: "1", fromUid: "a"}];
  assert.strictEqual(visibleIncoming(list, {}).length, 1);
  assert.strictEqual(visibleIncoming(list, undefined).length, 1);
});

// --- outstanding slots (TASK 22b) -----------------------------------------

const live = (over = {}) => ({fromUid: ME, toUid: THEM, status: "pending",
  expiresAtMs: NOW + 1000, ...over});

test("only live pending challenges hold a slot", () => {
  const list = [
    live({toUid: "a"}),
    live({toUid: "b", status: "declined"}),
    live({toUid: "c", status: "cancelled"}),
    live({toUid: "d", status: "accepted"}),
    live({toUid: "e", status: "completed"}),
    live({toUid: "f", expiresAtMs: NOW - 1}), // expired, still says pending
  ];
  assert.strictEqual(countOutstanding(list, NOW), 1);
});

test("the challenge already out to this person never blocks re-sending", () => {
  const list = [live({toUid: "a"}), live({toUid: "b"}), live({toUid: "c"})];
  assert.strictEqual(countOutstanding(list, NOW), 3);
  assert.strictEqual(countOutstanding(list, NOW, "b"), 2);
});

test("no challenges, or a null list, is zero", () => {
  assert.strictEqual(countOutstanding([], NOW), 0);
  assert.strictEqual(countOutstanding(undefined, NOW), 0);
});

test("an unknown username is refused before the cap is ever checked", () => {
  // Typos must not look like "you have 3 out" - and nothing is written.
  assert.strictEqual(problem({to: null, outstanding: MAX_OUTSTANDING}),
      "We couldn't find that player.");
});

// --- crossed challenges (TASK 22c) ----------------------------------------

const theirsTo = (over = {}) =>
  ({fromUid: THEM, toUid: ME, status: "pending", expiresAtMs: NOW + 1000,
    private: false, ...over});
const act = (over = {}) => challengeAction({
  mine: null, theirs: null, isPrivate: false, allowMerge: true, nowMs: NOW,
  ...over,
});

test("nothing either way: a fresh challenge", () => {
  assert.strictEqual(act(), "create");
});

test("they already challenged me: accept theirs instead of a second one", () => {
  assert.strictEqual(act({theirs: theirsTo()}), "merge");
});

test("merge wins even if I also have one out to them", () => {
  assert.strictEqual(act({theirs: theirsTo(), mine: live()}), "merge");
});

test("a different private setting is never merged", () => {
  assert.strictEqual(act({theirs: theirsTo({private: true})}), "create");
  assert.strictEqual(
      act({theirs: theirsTo(), isPrivate: true, mine: live()}), "resend");
});

test("matching private settings merge", () => {
  assert.strictEqual(
      act({theirs: theirsTo({private: true}), isPrivate: true}), "merge");
});

test("an old client (no allowMerge) keeps the old two-challenge behaviour", () => {
  assert.strictEqual(act({theirs: theirsTo(), allowMerge: false}), "create");
});

test("their expired or answered challenge is not merged", () => {
  assert.strictEqual(act({theirs: theirsTo({expiresAtMs: NOW - 1})}), "create");
  assert.strictEqual(act({theirs: theirsTo({status: "declined"})}), "create");
});

test("my own live challenge to them is a re-send", () => {
  assert.strictEqual(act({mine: live()}), "resend");
  assert.strictEqual(act({mine: live({expiresAtMs: NOW - 1})}), "create");
});

// --- cancelling (TASK 22a) ------------------------------------------------

test("the sender can cancel their pending challenge", () => {
  assert.strictEqual(cancelProblem(live(), ME, NOW), null);
});

test("nobody else can cancel it - not even the recipient", () => {
  assert.ok(cancelProblem(live(), THEM, NOW));
  assert.ok(cancelProblem(live(), "stranger", NOW));
});

test("an answered or expired challenge cannot be cancelled", () => {
  assert.ok(cancelProblem(live({status: "accepted"}), ME, NOW));
  assert.ok(cancelProblem(live({status: "declined"}), ME, NOW));
  assert.match(cancelProblem(live({expiresAtMs: NOW - 1}), ME, NOW),
      /expired/);
});

test("cancelling twice is harmless", () => {
  assert.strictEqual(cancelProblem(live({status: "cancelled"}), ME, NOW), null);
});

test("a missing challenge is refused", () => {
  assert.ok(cancelProblem(null, ME, NOW));
});

// --- Face-Off challenges (2026-12-29) ---------------------------------------

test("format: missing means roast, improv is accepted, junk is refused", () => {
  assert.strictEqual(parseFormat(undefined), "roast");
  assert.strictEqual(parseFormat(null), "roast");
  assert.strictEqual(parseFormat("roast"), "roast");
  assert.strictEqual(parseFormat("improv"), "improv");
  assert.strictEqual(parseFormat("ranked"), null);
  assert.strictEqual(parseFormat(1), null);
});

test("an older challenge or match with no format reads as roast", () => {
  assert.strictEqual(formatOf({}), "roast");
  assert.strictEqual(formatOf(null), "roast");
  assert.strictEqual(formatOf({format: "improv"}), "improv");
  assert.strictEqual(formatOf({format: "weird"}), "roast");
});

test("crossed challenges only merge when they are the same format", () => {
  assert.strictEqual(act({theirs: theirsTo({format: "improv"}),
    format: "improv"}), "merge");
  assert.strictEqual(act({theirs: theirsTo(), format: "improv"}), "create");
  assert.strictEqual(act({theirs: theirsTo({format: "improv"})}), "create");
});

console.log(`friendBattle: ${passed} checks passed`);
