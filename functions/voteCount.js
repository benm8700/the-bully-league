const {onDocumentCreated} = require("firebase-functions/v2/firestore");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");

/**
 * Maintains two denormalized things whenever a ballot is cast.
 *
 * 1. `voteCount` on the match doc - a RAW count (each ballot = +1), used
 *    only as an engagement/sort signal for the website's Trending feed and
 *    for the needs-votes queue's fewest-first ordering. Never used to
 *    judge a winner.
 *
 * 2. `matches/{matchId}/tally/live` - the running head-to-head split that
 *    powers the live scoreboard.
 *
 * WHY THE TALLY LIVES IN ITS OWN DOCUMENT rather than on the match:
 * visibility differs. The match document has to be readable by everyone
 * for the feed, but the running score must NOT be - seeing who's ahead
 * before you vote biases the vote, and it would tell someone rallying
 * support exactly how many more ballots they need. Splitting it out lets
 * firestore.rules gate the score on its own terms while the match itself
 * stays public.
 *
 * It also can't simply be derived client-side, because clients are
 * deliberately blocked from reading the ballots subcollection - exposing
 * who voted for whom would make brigading trivial to coordinate.
 */
/**
 * Which side of the scoreboard a ballot belongs on, or null if it names
 * neither player.
 *
 * A ballot naming a non-participant should be impossible - castVote
 * rejects one before it is ever written - but the trigger fires on
 * whatever is in the document, so it checks rather than assumes. Guessing
 * would silently credit the wrong player, which is worse than not counting
 * it at all.
 *
 * Pure, so it can be tested without an emulator.
 */
function tallyFieldFor(votedForPlayerId, match) {
  if (!match || !votedForPlayerId) return null;
  if (votedForPlayerId === match.player1Id) return "player1Votes";
  if (votedForPlayerId === match.player2Id) return "player2Votes";
  return null;
}

/**
 * Which player a whole ballot leans toward, for the head-to-head scoreboard.
 *
 * Per-round ballots ({picks: {"0": uid, ...}}) lean to whoever the voter gave
 * more rounds; a tie leans to neither. A legacy single-vote ballot
 * ({votedForPlayerId}) leans to that player. Pure and null-safe.
 */
function ballotLean(ballot, match) {
  if (!ballot || !match) return null;
  if (ballot.picks && typeof ballot.picks === "object") {
    let p1 = 0;
    let p2 = 0;
    for (const pick of Object.values(ballot.picks)) {
      if (pick === match.player1Id) p1 += 1;
      else if (pick === match.player2Id) p2 += 1;
    }
    if (p1 > p2) return match.player1Id;
    if (p2 > p1) return match.player2Id;
    return null;
  }
  return ballot.votedForPlayerId ?? null;
}

/**
 * Whether a ballot still needs counting. The trigger is AT-LEAST-ONCE: a
 * retried or duplicated delivery of the same creation event would otherwise
 * bump voteCount and the live tally twice. The ballot is marked `tallied`
 * in the same transaction that counts it. Pure.
 */
function needsTally(ballot) {
  return !!ballot && ballot.tallied !== true;
}

exports.onVoteCast = onDocumentCreated("votes/{matchId}/ballots/{voterId}", async (event) => {
  const {matchId, voterId} = event.params;
  const db = getFirestore();

  const matchRef = db.collection("matches").doc(matchId);
  const ballotRef = db.collection("votes").doc(matchId)
      .collection("ballots").doc(voterId);
  const tallyRef = matchRef.collection("tally").doc("live");

  await db.runTransaction(async (tx) => {
    const [ballotSnap, matchSnap] =
        await Promise.all([tx.get(ballotRef), tx.get(matchRef)]);
    const ballot = ballotSnap.data();
    if (!needsTally(ballot)) return;
    const match = matchSnap.data();
    if (!match) return;

    tx.update(matchRef, {voteCount: FieldValue.increment(1)});
    tx.update(ballotRef, {tallied: true});

    // Raw per-player counts, not the account-age-weighted tally that
    // actually decides the winner. Raw is what a viewer expects a
    // scoreboard to mean; the weighting exists to blunt burner accounts and
    // only rarely changes the outcome relative to the raw count.
    const field = tallyFieldFor(ballotLean(ballot, match), match);
    if (!field) return;

    tx.set(tallyRef, {
      [field]: FieldValue.increment(1),
      total: FieldValue.increment(1),
      updatedAt: FieldValue.serverTimestamp(),
    }, {merge: true});
  });
});

module.exports.tallyFieldFor = tallyFieldFor;
module.exports.ballotLean = ballotLean;
module.exports.needsTally = needsTally;
