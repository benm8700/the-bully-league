const {getFirestore} = require("firebase-admin/firestore");

/**
 * WHETHER A FINISHED BATTLE PAYS (2026-12-17). Two holes in the points
 * economy, closed in one place so completeMatch (participation points, the
 * "matches" quest, the ranked streak, the referral) and finalizeMatch (win
 * points, the "wins" quest, the $5 first win) agree about every battle:
 *
 *  1. DEAD AIR. A battle that ended because nobody spoke (three silent passes
 *     in a row - `endReason: "dead_air"` in the shared battle state, see
 *     lib/core/main_stage_battle.dart) pays nothing. Otherwise two players
 *     can queue, sit in silence for ~15 seconds and collect points, XP,
 *     quest progress and a streak week. RATING IS UNTOUCHED: the crowd still
 *     judges the clip by the normal rules, and a silent battle is a fair thing
 *     to lose rating over - it is only the rewards that would be free money.
 *
 *  2. REPEAT PAIRINGS. Two friends queueing together on a quiet night get
 *     paired again and again (the 1-day repeat-opponent cooldown deliberately
 *     falls back when nobody else is waiting). Only the first
 *     `repeatPairPaidPerDay` (default 2) PAYING battles between the same two
 *     players in any rolling 24 hours pay; later ones still count for rating
 *     but earn no points, quests or streak. Two is a genuine "run it back"
 *     rematch; the third in a day between the same two people is farming.
 *
 * The decision is made ONCE per match, in a transaction, and stamped on the
 * match as `battlePayout: {pays, reason}`, so the two devices racing to settle
 * and the later finalization all read the same answer. The pair's recent
 * paying battles live in `pairPayouts/{uidA}__{uidB}` (server-only).
 */

/** Modes the rules apply to: the ones that pay and pair strangers. Friend
 * battles already pay nothing; a Main Stage tournament bracket is fixed. */
const PAYOUT_MODES = new Set(["ranked", "improv"]);

const PAIR_WINDOW_MS = 24 * 60 * 60 * 1000;
const DEFAULT_PAIR_MAX = 2;
const MAX_PAIR_ENTRIES = 20;

const END_REASONS = new Set(["dead_air", "time", "done"]);

/** A client-reported engine end reason, or null. Pure. */
function sanitiseEndReason(raw) {
  return typeof raw === "string" && END_REASONS.has(raw) ? raw : null;
}

/** Order-independent id for the pair. Pure. */
function pairKey(a, b) {
  return [String(a), String(b)].sort().join("__");
}

/**
 * Server-side fallback for older app builds that do not report endReason:
 * a RAPID ROUNDS battle whose host log ends ('o') before the final turn can
 * only have ended on dead air (Done only ends the battle on the last turn;
 * a leave never reaches an ended state). A dead-air end ON the final turn
 * is indistinguishable from time running out, so this misses that case -
 * the reported endReason covers it. Pure.
 */
function deadAirFromTurnLog(turnLog) {
  if (!turnLog || turnLog.kind !== "rounds") return false;
  const events = Array.isArray(turnLog.events) ? turnLog.events : [];
  const last = events[events.length - 1];
  const turnCount = Number(turnLog.turnCount);
  if (!last || last.o !== 1 || !(turnCount > 0)) return false;
  const n = Number(last.n);
  return Number.isFinite(n) && n >= 1 && n < turnCount;
}

/**
 * Did this battle end on dead air? Either device's report is enough: both
 * phones hold the same host-broadcast battle state. A modified client could
 * falsely claim dead air, but that only withholds the 10-point turn-up award
 * from both players (itself included) and moves no rating. Pure.
 */
function isDeadAir({endReasons, turnLog} = {}) {
  const reports = endReasons && typeof endReasons === "object" ?
    Object.values(endReasons) : [];
  if (reports.some((r) => r === "dead_air")) return true;
  return deadAirFromTurnLog(turnLog);
}

/**
 * The repeat-pair rule. `entries` are this pair's recent PAYING battles
 * [{matchId, atMs}]. Returns {pays, entries} where entries is the pruned
 * list to store (with this match added when it pays). Idempotent: a match
 * already in the list pays again without being added twice. Pure.
 */
function repeatPairDecision(entries, matchId, atMs, {
  max = DEFAULT_PAIR_MAX, windowMs = PAIR_WINDOW_MS,
} = {}) {
  const list = (Array.isArray(entries) ? entries : []).filter((e) =>
    e && typeof e.matchId === "string" && Number.isFinite(Number(e.atMs)) &&
    Number(e.atMs) > atMs - windowMs);
  if (list.some((e) => e.matchId === matchId)) {
    return {pays: true, entries: list, duplicate: true};
  }
  const cap = Number.isFinite(Number(max)) && Number(max) >= 1 ?
    Math.floor(Number(max)) : DEFAULT_PAIR_MAX;
  if (list.length >= cap) return {pays: false, entries: list};
  return {
    pays: true,
    entries: [...list, {matchId, atMs}].slice(-MAX_PAIR_ENTRIES),
  };
}

/** Whether a stamped decision withholds rewards. Matches settled before this
 * existed (no stamp) pay, as they always did. Pure. */
function payoutWithheld(match) {
  return match?.battlePayout?.pays === false;
}

/**
 * Decides (once) and stamps whether this match pays. Safe to call from every
 * path: a stamped match returns its stamp. Best-effort - on error it pays
 * (the pre-existing behaviour) and leaves no stamp, so a later call retries.
 */
async function decideBattlePayout(matchId, {db = getFirestore(),
  nowMs = Date.now()} = {}) {
  try {
    const {pointsSettings} = require("./points");
    const max = (await pointsSettings()).repeatPairPaidPerDay;
    const matchRef = db.collection("matches").doc(matchId);
    return await db.runTransaction(async (tx) => {
      const snap = await tx.get(matchRef);
      if (!snap.exists) return {pays: true, reason: "missing"};
      const m = snap.data();
      if (m.battlePayout && typeof m.battlePayout.pays === "boolean") {
        return m.battlePayout;
      }
      if (!PAYOUT_MODES.has(m.mode)) return {pays: true, reason: "mode"};
      const pairRef = db.collection("pairPayouts")
          .doc(pairKey(m.player1Id, m.player2Id));
      const pairSnap = await tx.get(pairRef);
      const atMs = m.completedAt?.toMillis?.() ?? nowMs;

      let payout;
      if (isDeadAir({endReasons: m.endReasons, turnLog: m.turnLog})) {
        payout = {pays: false, reason: "dead_air"};
      } else {
        const d = repeatPairDecision(pairSnap.data()?.paid, matchId, atMs, {max});
        if (d.pays) {
          tx.set(pairRef, {
            players: [m.player1Id, m.player2Id].sort(),
            paid: d.entries,
          });
        }
        payout = d.pays ? {pays: true, reason: "ok"} :
          {pays: false, reason: "repeat_pair"};
      }
      tx.update(matchRef, {battlePayout: {...payout, decidedAtMs: nowMs}});
      return payout;
    });
  } catch (e) {
    console.error(`battle payout for ${matchId} failed:`, e.message);
    return {pays: true, reason: "error"};
  }
}

module.exports = {
  PAYOUT_MODES,
  PAIR_WINDOW_MS,
  DEFAULT_PAIR_MAX,
  sanitiseEndReason,
  pairKey,
  deadAirFromTurnLog,
  isDeadAir,
  repeatPairDecision,
  payoutWithheld,
  decideBattlePayout,
};
