const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {
  GOAT_TITLE,
  GOAT_POOL_SIZE,
  GOAT_ELIGIBLE_MIN_XP,
  applyEloChange,
  computeTitleFromXp,
  voteConfidence,
  // Was USED but never imported - a latent bug the roast path never hit
  // because `p1.rating ?? STARTING_RATING` short-circuits (rating is always
  // set at signup). Improv's initially-unset improvRating evaluates the
  // right side and threw ReferenceError until this import was added.
  STARTING_RATING,
} = require("./rating");

const VOTE_WINDOW_MS = 24 * 60 * 60 * 1000;

/**
 * Normalise a stored ballot to the per-round shape {weight, picks}.
 *
 * Handles BOTH the new per-round ballots ({picks: {"0": uid, ...}}) and the
 * LEGACY single-vote ballots ({votedForPlayerId}). A legacy ballot is read
 * as picking that player in EVERY round - which makes a fully-legacy match
 * settle identically to the old "most overall votes" rule (every round has
 * the same tally, so the overall leader wins every round), so in-flight
 * matches voted under the old model still finalize correctly.
 */
function ballotToRoundPicks(data, roundCount, player1Id, player2Id) {
  const w = Number(data && data.weight);
  const weight = Number.isFinite(w) && w > 0 ? w : 1;
  if (data && data.picks && typeof data.picks === "object") {
    return {weight, picks: data.picks};
  }
  const picks = {};
  const legacy = data && data.votedForPlayerId;
  if (legacy === player1Id || legacy === player2Id) {
    for (let i = 0; i < roundCount; i++) picks[String(i)] = legacy;
  }
  return {weight, picks};
}

/**
 * When a match's 24-hour voting window starts.
 *
 * Completion, not pairing. Match documents are created at PAIRING time
 * (functions/matchmaking.js), and the gap between pairing and the final
 * verdict is real - a bio reveal of up to a minute, then several rounds.
 * Measuring from creation silently shortened every match's voting window
 * by however long the match itself took, and a match that sat pending
 * while players sorted out a camera permission could lose a large slice of
 * it. Nobody would see an error; the match would just close early with
 * fewer ballots, which under confidence weighting now also means it moves
 * rating less. A quiet unfairness is the worst kind.
 *
 * Falls back to createdAt when there is no completedAt, which is exactly
 * the abandoned-match case: nothing ever completed it, so pairing time is
 * the only sensible clock, and that preserves the hourly sweep's existing
 * behaviour of settling long-dead pending matches.
 */
function voteWindowStartMs(match) {
  return match?.completedAt?.toMillis?.() ?? match?.createdAt?.toMillis?.() ?? 0;
}

/** How long voting lasts, in milliseconds.
 *
 * Stamped on the match at creation, like its round timings, so a match is
 * judged by the rules in force when it was played. Defaults to the
 * standard day for everything that does not say otherwise.
 *
 * A LIVE tournament sets this to about a minute, because the whole point
 * of a live bracket is that the crowd decides and the round moves on. That
 * only works because the audience is already assembled, so a minute of a
 * full room can carry more ballots than a quiet day does.
 *
 * Bounded rather than trusted: this arrives from a document, and a zero
 * would close voting before anyone could vote while a nonsense value could
 * hold a bracket open forever.
 */
function voteWindowMs(match) {
  const raw = Number(match?.voteWindowMs);
  const MIN = 30 * 1000;
  return Number.isFinite(raw) && raw >= MIN && raw <= VOTE_WINDOW_MS ?
    raw : VOTE_WINDOW_MS;
}

/** When voting closes. Single source of truth - the client shows this
 * countdown, castVote enforces it, and finalizeMatch acts on it, so they
 * must not drift apart. */
function voteWindowEndMs(match) {
  return voteWindowStartMs(match) + voteWindowMs(match);
}

/**
 * When the chance to object to a clip closes.
 *
 * DELIBERATELY NOT THE VOTING DEADLINE, and this is the whole reason it
 * exists as a separate function. Those two were the same thing until live
 * tournaments needed voting to close in a minute - at which point tying
 * them together would have given a player SIXTY SECONDS to decide whether
 * a video of themselves may be published, which is the one place in this
 * app where rushing someone is genuinely unfair. It is worse now that
 * withdrawing by preference only works before a clip is public: miss the
 * minute and the only route left is claiming harm.
 *
 * So voting can be as short as a live show needs, and the objection window
 * stays a full day whatever the format. Publishing is gated on THIS, not
 * on the result being known.
 */
function objectionWindowEndMs(match) {
  return voteWindowStartMs(match) + VOTE_WINDOW_MS;
}

/**
 * Tallies a match's ballots, determines the winner (or tie), and applies
 * Elo rating changes - see CLAUDE.md's Ranking System + Judging sections.
 * `force` bypasses the 24h window check, for the debugFinalizeMatch test
 * trigger only (see index.js) - production finalization always waits for
 * the real window via the scheduled trigger.
 */
/**
 * Tells both friends who the crowd picked. The one push a friend battle sends
 * after it ends - the verdict is the reason they played. Best-effort.
 */
async function notifyFriendVerdict(db, matchId, match, winnerId, unjudged = false) {
  // Nobody judged it: there is no verdict to announce, and "the crowd called
  // it a tie" would be false (2026-12-17). My Battles shows UNJUDGED instead.
  if (unjudged) return;
  try {
    const [a, b] = await Promise.all([
      db.collection("users").doc(match.player1Id).get(),
      db.collection("users").doc(match.player2Id).get(),
    ]);
    const name = (snap) => snap.data()?.username ?? "your friend";
    const {sendToUsers} = require("./notifications");
    const send = (uid, title, body) => sendToUsers([uid], {
      title, body, category: "match_found",
      data: {kind: "friend_verdict", matchId},
    });
    if (!winnerId) {
      await Promise.all([
        send(match.player1Id, "The crowd called it a tie",
            `You and ${name(b)} split the judges. Rematch?`),
        send(match.player2Id, "The crowd called it a tie",
            `You and ${name(a)} split the judges. Rematch?`),
      ]);
      return;
    }
    const p1Won = winnerId === match.player1Id;
    await Promise.all([
      send(match.player1Id,
          p1Won ? "🏆 The crowd picked you" : "The crowd picked " + name(b),
          p1Won ? `You beat ${name(b)}. Go remind them.` :
            `${name(b)} won this one. Rematch?`),
      send(match.player2Id,
          !p1Won ? "🏆 The crowd picked you" : "The crowd picked " + name(a),
          !p1Won ? `You beat ${name(a)}. Go remind them.` :
            `${name(a)} won this one. Rematch?`),
    ]);
  } catch (e) {
    console.error(`friend verdict push for ${matchId} failed:`, e.message);
  }
}

async function finalizeMatch(matchId, {force = false} = {}) {
  const db = getFirestore();
  const matchRef = db.collection("matches").doc(matchId);
  const matchSnap = await matchRef.get();
  if (!matchSnap.exists) {
    return {error: "not-found"};
  }
  const match = matchSnap.data();
  if (match.voteFinalized) {
    return {skipped: "already-finalized"};
  }

  // Match documents are created at pairing time now (functions/
  // matchmaking.js), so the hourly sweep also turns up matches that were
  // never played to a verdict - a client crash, a force-quit, a
  // content-violation auto-end. The sweep only looks at documents older
  // than the full 24h vote window, so anything still "pending" by then is
  // genuinely abandoned rather than in progress. Settle it with no winner
  // and no rating change so it stops being reconsidered every hour.
  if (match.status !== "completed") {
    await matchRef.update({voteFinalized: true, winnerId: null, status: "abandoned"});
    return {skipped: "not-completed"};
  }

  // A PRIVATE friend battle (2026-12-17) has no judges: done, no verdict,
  // no "the crowd picked" push. completeMatch already marks it finalized;
  // this is the backstop so a sweep can never tally or retry one.
  if (match.private === true) {
    await matchRef.update({voteFinalized: true, winnerId: null});
    return {skipped: "private"};
  }

  if (match.mode === "exhibition") {
    // Exhibition is never judged: a stakes-free warm-up. Mark finalized so the
    // sweep stops reconsidering it; there is nothing to tally.
    await matchRef.update({voteFinalized: true, winnerId: null});
    return {skipped: match.mode};
  }

  const windowClosed = Date.now() > voteWindowEndMs(match);
  if (!windowClosed && !force) {
    return {skipped: "window-open"};
  }

  // WINNER SOURCE. A MAIN STAGE finals battle is decided by the 5-judge PANEL,
  // not community ballots: the verdict (judgeWinnerId) is written by the
  // judging flow before this is force-called, and finals always move the full
  // Elo (the panel IS the evidence), so no vote-confidence discount. Every
  // other mode is per-round community voting, unchanged.
  let winnerId;
  let roundsWon;
  let player1Weight = 0;
  let player2Weight = 0;
  let judgeWeight = 0;
  let mainStageFullConfidence = false;
  let forfeitFullConfidence = false;
  if (match.forfeitWinnerId) {
    // A ranked battle the opponent abandoned (Leave or crash). The winner is
    // pre-stamped by claimBattleForfeit; a forfeit is a definitive result, so
    // it moves the FULL Elo (no vote-confidence discount) and there are no
    // ballots to tally.
    winnerId = match.forfeitWinnerId;
    roundsWon = null;
    forfeitFullConfidence = true;
  } else if (match.mainStage) {
    winnerId = match.judgeWinnerId ?? null;
    roundsWon = null;
    mainStageFullConfidence = true;
  } else {
    // PER-ROUND VOTING (2026-09-17): the winner is whoever won the MOST
    // ROUNDS, not one overall vote. Each ballot picks a winner per round; a
    // tied round counts for neither, and an equal number of rounds won is an
    // overall tie (winnerId null) - which preserves the existing tie rule.
    const {tallyBallots, matchResultFromRounds} =
        require("./perRoundVoting");
    const ballotsSnap = await db.collection("votes").doc(matchId).collection("ballots").get();
    const roundCount = Math.max(1, Math.trunc(Number(match.settings?.roundCount) || 3));
    const ballots = ballotsSnap.docs.map((doc) =>
      ballotToRoundPicks(doc.data(), roundCount, match.player1Id, match.player2Id));
    const {rounds, totalWeight} =
        tallyBallots(ballots, match.player1Id, match.player2Id, roundCount);
    const result = matchResultFromRounds(rounds, match.player1Id, match.player2Id);
    winnerId = result.winnerId;
    roundsWon = {
      player1: result.roundsWonP1,
      player2: result.roundsWonP2,
      tied: result.roundsTied,
    };
    // Per-player TOTAL round-weight, kept for the margin/share displays
    // (autoRender's voteMargin, watchFeed's verdict). Used only as a ratio, so
    // its absolute scale (roughly roundCount x the judge count) does not matter
    // - the winner and rating magnitude come from the fields above.
    for (const r of rounds) {
      player1Weight += r.p1;
      player2Weight += r.p2;
    }
    // CONFIDENCE is keyed to the JUDGE COUNT (weighted ballots), not the
    // round-weight sum - a match is well-judged when many people judged it,
    // and each person casts one ballot however many rounds it covers. This
    // keeps the confidence magnitude identical to the pre-per-round behaviour.
    judgeWeight = totalWeight;
  }

  // UNJUDGED (2026-12-17): no winner because no weighted ballot landed in the
  // window - not a tie. Lets the client say UNJUDGED instead of DRAW.
  const unjudged = !winnerId && !match.mainStage && judgeWeight <= 0;

  // FRIEND BATTLES GET A VERDICT AND NOTHING ELSE (2026-11-09). The crowd
  // settles who was funnier; that is the whole payoff. No rating, no win
  // points, no quest, no first-win money, no GOAT/rank sync - you pick your
  // own opponent, so anything of value would be farmable.
  if (match.mode === "friend") {
    // Claimed in a transaction so two finalizations racing (the sweep and a
    // forced call) cannot both send the verdict push.
    const claimedFriend = await db.runTransaction(async (tx) => {
      const fresh = await tx.get(matchRef);
      if (fresh.data()?.voteFinalized) return false;
      tx.update(matchRef, {
        voteFinalized: true,
        winnerId: winnerId ?? null,
        roundsWon: roundsWon ?? null,
        player1FinalWeight: player1Weight,
        player2FinalWeight: player2Weight,
        unjudged,
      });
      return true;
    });
    if (!claimedFriend) return {skipped: "already-finalized"};
    await notifyFriendVerdict(db, matchId, match, winnerId, unjudged);
    return {winnerId, player1Weight, player2Weight, friend: true};
  }

  const player1Ref = db.collection("users").doc(match.player1Id);
  const player2Ref = db.collection("users").doc(match.player2Id);

  // THE CLAIM IS INSIDE THE TRANSACTION (2026-12-17 race fix). The
  // voteFinalized check above is a plain read, so two finalizations landing
  // together (overlapping sweeps, a forfeit's forced call racing the sweep)
  // both passed it and both applied Elo, wins and losses. Re-reading the match
  // here makes Firestore retry the loser, which then sees voteFinalized and
  // stops before touching rating or paying anything below.
  const claimed = await db.runTransaction(async (tx) => {
    const [freshMatch, p1Snap, p2Snap] = await Promise.all(
        [tx.get(matchRef), tx.get(player1Ref), tx.get(player2Ref)]);
    if (freshMatch.data()?.voteFinalized) return false;

    // A MISSING USER DOCUMENT MEANS A DELETED ACCOUNT, NOT A BUG, and
    // it must not throw. CCPA deletion deliberately keeps the match
    // document while removing the user, so every deletion used to leave
    // a match that could never finalize - re-examined and re-thrown by
    // the hourly sweep forever, and never recording the result for the
    // opponent who is still here. Found by extracting that sweep so it
    // could actually be run: six real matches, none of them settleable.
    const p1Gone = !p1Snap.exists;
    const p2Gone = !p2Snap.exists;

    const p1 = p1Snap.data() ?? {};
    const p2 = p2Snap.data() ?? {};
    // For a departed player, fall back to the rating stamped on the
    // match at pairing time. Elo is only meaningful relative to a KNOWN
    // opponent, so where no stamp exists (matches predating it) the
    // rating change is skipped rather than computed against a guess - a
    // fabricated opponent rating could hand somebody a large undeserved
    // gain or loss, which is worse than no change at all.
    // IMPROV STATION moves its OWN hidden Elo (improvRating), never roast
    // rating - a separate ladder so the two skills stay honest and improv can
    // never feed the roast leaderboard or Main Stage qualification. Everything
    // below reads/writes the mode-appropriate field; the stamped fallback is
    // the pairing-time rating for THIS mode either way (enterQueue stamps the
    // mode's rating), so a departed player is handled the same.
    const isImprov = match.mode === "improv";
    const p1Stamped = Number(match.player1Rating);
    const p2Stamped = Number(match.player2Rating);
    const p1Current = isImprov ? p1.improvRating : p1.rating;
    const p2Current = isImprov ? p2.improvRating : p2.rating;
    const p1Rating = p1Gone ? p1Stamped : (p1Current ?? STARTING_RATING);
    const p2Rating = p2Gone ? p2Stamped : (p2Current ?? STARTING_RATING);
    const ratable = Number.isFinite(p1Rating) && Number.isFinite(p2Rating);

    let p1NewRating = p1Rating;
    let p2NewRating = p2Rating;
    let p1Wins = (isImprov ? p1.improvWins : p1.wins) ?? 0;
    let p1Losses = (isImprov ? p1.improvLosses : p1.losses) ?? 0;
    let p2Wins = (isImprov ? p2.improvWins : p2.wins) ?? 0;
    let p2Losses = (isImprov ? p2.improvLosses : p2.losses) ?? 0;

    // How much this result should move rating, given how many people
    // actually judged it. A match decided by one friendly vote barely
    // moves anything; a well-judged one moves the full amount. See
    // voteConfidence in rating.js for why this is scaled rather than
    // gated behind a minimum vote count.
    // Read from the settings stamped on this match at pairing time, so a
    // match is judged by the rules that were in force when it was played
    // rather than by whatever the config says a day later. Falls back to
    // the default for matches recorded before this was configurable.
    const confidence = (mainStageFullConfidence || forfeitFullConfidence) ? 1 :
      voteConfidence(
          judgeWeight,
          match.settings?.fullConfidenceVotes,
      );

    if (ratable && winnerId === match.player1Id) {
      p1NewRating = applyEloChange(p1Rating, p2Rating, 1, confidence);
      p2NewRating = applyEloChange(p2Rating, p1Rating, 0, confidence);
      p1Wins += 1;
      p2Losses += 1;
    } else if (ratable && winnerId === match.player2Id) {
      p2NewRating = applyEloChange(p2Rating, p1Rating, 1, confidence);
      p1NewRating = applyEloChange(p1Rating, p2Rating, 0, confidence);
      p2Wins += 1;
      p1Losses += 1;
    }

    const p1Matches = (p1.rankedMatchesPlayed ?? 0) + 1;
    const p2Matches = (p2.rankedMatchesPlayed ?? 0) + 1;
    // The career total, which a season reset preserves while zeroing the
    // season counter above. Seeded from the season counter for accounts
    // that predate it, so nobody's history starts again at the moment
    // this field was introduced.
    const p1Career = (Number.isFinite(Number(p1.careerRankedMatches)) ?
      Number(p1.careerRankedMatches) : (p1.rankedMatchesPlayed ?? 0)) + 1;
    const p2Career = (Number.isFinite(Number(p2.careerRankedMatches)) ?
      Number(p2.careerRankedMatches) : (p2.rankedMatchesPlayed ?? 0)) + 1;

    // NOTE: rankTitle is NOT written here any more. As of the XP ladder
    // (2026-08-25) the visible title is derived from career XP inside
    // awardPoints, not from Elo - the rating updated here is now the HIDDEN
    // matchmaking number. The win bonus (awardPoints below) and the
    // participation award (at completeMatch) are what move the title, and
    // syncGoatTier still overlays GOAT from this hidden rating.
    // IMPROV writes its OWN fields and DELIBERATELY leaves the roast ladder
    // counters (rankedMatchesPlayed / careerRankedMatches) untouched - those
    // gate GOAT eligibility and the new-player carve-out, and improv must not
    // inflate them. It keeps a separate improvWins/improvLosses record.
    if (!p1Gone) {
      tx.update(player1Ref, isImprov ? {
        improvRating: p1NewRating,
        improvWins: p1Wins,
        improvLosses: p1Losses,
      } : {
        rating: p1NewRating,
        wins: p1Wins,
        losses: p1Losses,
        rankedMatchesPlayed: p1Matches,
        careerRankedMatches: p1Career,
        // On the skill ladder from now on: Home, profiles and the Ranks
        // board only rank placed players (2026-12-06). Never reset.
        placed: true,
      });
    }
    if (!p2Gone) {
      tx.update(player2Ref, isImprov ? {
        improvRating: p2NewRating,
        improvWins: p2Wins,
        improvLosses: p2Losses,
      } : {
        rating: p2NewRating,
        wins: p2Wins,
        losses: p2Losses,
        rankedMatchesPlayed: p2Matches,
        careerRankedMatches: p2Career,
        // On the skill ladder from now on: Home, profiles and the Ranks
        // board only rank placed players (2026-12-06). Never reset.
        placed: true,
      });
    }
    // RECORDED HERE, INSIDE THE SAME TRANSACTION, and this is the only
    // chance to do it. A rating update overwrites the previous value, so
    // any history not written at this moment is gone permanently - it can
    // never be backfilled from anything, because nothing else remembers
    // what the rating was before this match.
    //
    // A SUBCOLLECTION rather than an array on the user document: the user
    // doc is read constantly (every entitlement check, every Home load,
    // every matchmaking entry), and an unbounded array of every match a
    // player has ever played would bloat all of them. This is written
    // once and read only when someone actually looks at their history.
    //
    // Keyed by matchId so a retried finalization overwrites rather than
    // duplicating, matching how the points ledger stays idempotent.
    const historyEntry = (before, after, opponentId, won) => ({
      matchId,
      opponentId,
      ratingBefore: before,
      ratingAfter: after,
      delta: after - before,
      won,
      // Stored so a flat result is explicable later - "why did that win
      // barely move me" has an answer in the record itself.
      voteConfidence: confidence,
      mode: match.mode ?? "ranked",
      at: FieldValue.serverTimestamp(),
    });
    // NEVER written under a deleted account. A subcollection write
    // would resurrect personal data beneath a document erased on
    // request, and leave exactly the kind of orphan the deletion flow
    // has already had to be fixed once for missing.
    // ratingHistory is the ROAST rating record (the FormCard, and the raw
    // material the weekly Main Stage qualifier reads). Improv deliberately
    // writes NONE of it - that's the belt half of keeping improv out of roast
    // skill and out of qualification (the other half is the NON_LADDER_MODES
    // denylist).
    if (!isImprov && !p1Gone) {
      tx.set(player1Ref.collection("ratingHistory").doc(matchId),
          historyEntry(p1Rating, p1NewRating, match.player2Id,
              winnerId === match.player1Id));
    }
    if (!isImprov && !p2Gone) {
      tx.set(player2Ref.collection("ratingHistory").doc(matchId),
          historyEntry(p2Rating, p2NewRating, match.player1Id,
              winnerId === match.player2Id));
    }

    tx.update(matchRef, {
      voteFinalized: true,
      winnerId,
      roundsWon,
      player1FinalWeight: player1Weight,
      player2FinalWeight: player2Weight,
      unjudged,
      // Recorded so a thin result is explicable after the fact - "why did
      // that win only move me two points" has an answer on the document.
      voteConfidence: confidence,
    });
    return true;
  });
  if (!claimed) return {skipped: "already-finalized"};

  // DEAD AIR / REPEAT PAIRING (functions/battlePayout.js): a battle that
  // ended in silence, or the third+ paying battle between the same two
  // players in 24h, moves rating as normal but pays no win points, no "wins"
  // quest and no first-win money. Usually stamped at completion; a forfeit
  // win never went through completeMatch, so it is decided here.
  const {decideBattlePayout} = require("./battlePayout");
  const payout = winnerId ? await decideBattlePayout(matchId, {db}) :
    {pays: true};

  // The win bonus, paid once the crowd has actually decided. Keyed by
  // match, so the hourly sweep re-examining a finalized match cannot pay
  // twice. A tie pays nobody - there is no winner to reward - but both
  // players already collected the participation award on completion, so a
  // drawn battle is never worth nothing.
  if (winnerId && payout.pays === false) {
    console.log(`win rewards for ${matchId} withheld (${payout.reason})`);
  } else if (winnerId) {
    try {
      const {awardPoints, pointsSettings, awardAmount} = require("./points");
      const rates = await pointsSettings();
      const multiplier = match.eventWindow?.qualified === true ?
        rates.eventWindowMultiplier : 1;
      await awardPoints(winnerId, {
        reason: "match_won",
        sourceId: matchId,
        amount: awardAmount(rates.matchWon, {multiplier}),
      });
    } catch (e) {
      console.error(`win points for ${matchId} failed:`, e.message);
    }
    try {
      const {recordQuestEvent} = require("./quests");
      await recordQuestEvent(winnerId, "wins", {sourceId: matchId});
    } catch (e) {
      console.error(`quest win event for ${matchId} failed:`, e.message);
    }
    // $5 first ranked win (functions/firstWinReward.js). Runs HERE, after the
    // crowd's verdict is final, by decision - the money is only awarded once
    // voting ends. Ships off; best-effort, never fails a finalization.
    try {
      const {maybeAwardFirstWin} = require("./firstWinReward");
      await maybeAwardFirstWin(matchId, match, winnerId, {db});
    } catch (e) {
      console.error(`first-win reward for ${matchId} failed:`, e.message);
    }
  }

  // A tournament match's result belongs to its structure, not just to the two
  // players' ratings: a Main Stage finals battle advances the weekly bracket.
  // The Main Stage is the one tournament system (the nightly gauntlet and the
  // old async/live brackets were retired), so `mainStage` is the only routing.
  if (match.mode === "tournament" && match.mainStage) {
    try {
      const {recordBattleResult} = require("./mainStageTournament");
      const {tournamentId, roundIdx, matchIdx} = match.mainStage;
      const applied = winnerId ? await recordBattleResult(
          db, tournamentId, roundIdx, matchIdx, winnerId) : {ok: false};
      console.log(`mainstage advance for ${matchId}:`, JSON.stringify(applied));
    } catch (e) {
      // A bracket an admin can fix beats a finalization that failed after
      // already applying rating changes.
      console.error(`tournament result for ${matchId} failed:`, e.message);
    }
  }

  const goat = await syncGoatTier();

  // Announced AFTER the GOAT sync, so a player who moved up a tier and
  // then into the top five is told about the one promotion they actually
  // experienced rather than being pushed twice.
  //
  // Includes anyone the sync DISPLACED, who may not be in this match at
  // all: a sixth player rising pushes someone out of the top five without
  // them losing anything, and they deserve to hear that honestly.
  try {
    const {notifyRankChanges} = require("./rankChange");
    await notifyRankChanges(
        [match.player1Id, match.player2Id, ...(goat?.displaced ?? [])],
        {displacedFromGoat: goat?.displaced ?? []});
  } catch (e) {
    // Never fail a finalization over an announcement - the rating change
    // is the thing that matters and it has already happened.
    console.error(`rank change notifications for ${matchId} failed:`, e.message);
  }

  return {winnerId, player1Weight, player2Weight};
}

/**
 * GOAT (rank 10) is a live top-5-by-rating leaderboard position, not a
 * fixed threshold - the ONE deliberate exception in CLAUDE.md's tier
 * design. Promoting someone into the top 5 can demote whoever just fell
 * out of it, even though THEY didn't lose - that's intentional per
 * CLAUDE.md ("someone else got better", not "you got worse").
 */
async function syncGoatTier() {
  const db = getFirestore();
  const usersRef = db.collection("users");

  // GOAT is the top-5 by HIDDEN Elo - the skill throne, the one title that
  // can be lost (2026-08-25 decision). Ordered by rating, then gated by XP:
  // only players who have earned to the top of the visible ladder are even
  // eligible, so a lucky low-XP account with a hot rating cannot flicker
  // into GOAT. Firestore can't combine a range filter on one field with
  // orderBy on another without a composite index, so fetch a generous
  // top-N by rating and filter for XP eligibility in memory.
  const topRatedSnap = await usersRef.orderBy("rating", "desc").limit(50).get();
  const eligible = topRatedSnap.docs
      .filter((d) => (Number(d.data().points) || 0) >= GOAT_ELIGIBLE_MIN_XP)
      .slice(0, GOAT_POOL_SIZE);
  const newGoatIds = new Set(eligible.map((d) => d.id));

  const currentGoatSnap = await usersRef.where("rankTitle", "==", GOAT_TITLE).get();

  const batch = db.batch();
  let dirty = false;

  for (const doc of eligible) {
    if (doc.data().rankTitle !== GOAT_TITLE) {
      batch.update(doc.ref, {rankTitle: GOAT_TITLE});
      dirty = true;
    }
  }
  // Collected so the notifier can tell these players the truth - that
  // somebody else got better rather than that they got worse. Without
  // this the only honest message in the whole rank-change set could never
  // actually fire.
  const displaced = [];
  for (const doc of currentGoatSnap.docs) {
    if (!newGoatIds.has(doc.id)) {
      const data = doc.data();
      // Dropped back to the title they EARNED and kept, never lower - a
      // displaced GOAT falls to their XP standing, which is theirs
      // permanently.
      batch.update(doc.ref, {
        rankTitle: computeTitleFromXp(Number(data.points) || 0),
      });
      displaced.push(doc.id);
      dirty = true;
    }
  }

  if (dirty) await batch.commit();
  return {displaced};
}

module.exports = {
  finalizeMatch,
  syncGoatTier,
  VOTE_WINDOW_MS,
  voteWindowStartMs,
  voteWindowEndMs,
  voteWindowMs,
  objectionWindowEndMs,
};
