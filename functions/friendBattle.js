const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {HttpsError} = require("firebase-functions/v2/https");
const {normalizeE164} = require("./phoneSignup");

/**
 * Challenge a specific person to a battle (CLAUDE.md's Friend Battles).
 *
 * WHY THIS MATTERS MORE THAN IT LOOKS, and especially now. Every other
 * way into a match pairs you with a stranger, which needs a stranger to
 * be awake and in the app. The private beta is a handful of friends -
 * the one group who emphatically DO want to battle each other on purpose,
 * and for whom random matchmaking is at its thinnest. This is the only
 * path that works reliably with five users.
 *
 * WHAT THE APP ADDS OVER JUST RINGING THEM UP, which is the real question
 * a friend battle has to answer: structure (a timed, mic-muted, judged
 * format rather than two people riffing), an outside verdict, a produced
 * clip, and a route into the feed. A video call gives none of those.
 *
 * THREE CONSTRAINTS, all decided rather than incidental:
 *   - It is FREE, at every tier. CLAUDE.md is explicit that this is not a
 *     premium feature. Challenging by USERNAME rather than through the
 *     player directory is what keeps that true - the directory is the
 *     subscriber feature, and knowing your friend's name is not.
 *   - It never touches rating. You pick your opponent, so counting it
 *     would be the collusion vector the ranked ladder is built to avoid.
 *   - It IS recorded, judged and clipped - the explicit exception to
 *     "exhibition is never recorded".
 */

/** How long an unanswered challenge stands. This is a "battle now?"
 * invitation, not an appointment: the whole design of this app avoids
 * asking two people to agree a time (see CLAUDE.md's Async Matchmaking
 * Revision, where scheduling was considered and rejected). An hour is
 * long enough to notice a push and come back, short enough that accepting
 * one never means walking into a match the other person has forgotten
 * about. */
const CHALLENGE_TTL_MS = 60 * 60 * 1000;

/** Outstanding challenges one person may have out at once.
 *
 * This is the anti-spam limit, and it is on the SENDER rather than the
 * recipient on purpose: capping what you can receive would let one
 * determined person fill your quota and block your actual friends. */
const MAX_OUTSTANDING = 3;

/** A challenge nobody could ever be told about is a challenge that will
 * never be answered - see the standing-challenge rule, where an entry with
 * no registered device turned out to poison the pool. Not fatal here (the
 * app shows incoming challenges on Home), so this is a warning rather than
 * a refusal. */
function isExpired(challenge, nowMs) {
  return nowMs >= (Number(challenge?.expiresAtMs) || 0);
}

/** Whether a challenge is still awaiting an answer at this moment. */
function isPending(challenge, nowMs) {
  return challenge?.status === "pending" && !isExpired(challenge, nowMs);
}

/**
 * Whether this pair may be matched at all.
 *
 * PURE, so the rules are testable without Firestore. Blocks are honoured
 * from EITHER side, exactly as matchmaking and the player directory do -
 * a block that only stopped the blocked person from initiating would be
 * useless, since the whole point is not to be put in front of them.
 */
function challengeProblem({fromUid, from, toUid, to, outstanding, nowMs}) {
  if (!to) return "We couldn't find that player.";
  if (fromUid === toUid) return "You can't challenge yourself.";
  if (to.accountStatus === "banned") {
    // Deliberately the same message as "no such player". Confirming that
    // a named account exists but is banned tells a stranger something
    // about that person which is none of their business.
    return "We couldn't find that player.";
  }
  const blockedByThem = (to.blockedUserIds ?? []).includes(fromUid);
  const blockedByMe = (from?.blockedUserIds ?? []).includes(toUid);
  if (blockedByThem || blockedByMe) {
    // Same message again, for the same reason - and here it matters more:
    // telling someone "they blocked you" invites exactly the retaliation
    // blocking exists to prevent, which is why blocking is silent.
    return "We couldn't find that player.";
  }
  if (outstanding >= MAX_OUTSTANDING) {
    return `You already have ${MAX_OUTSTANDING} challenges out. ` +
      "Wait for one to be answered.";
  }
  return null;
}

/**
 * The challenger's "Keep it private" switch (2026-12-17). A PRIVATE friend
 * battle is just for fun: no recording, no crowd judges, no clip and no
 * verdict - the opposite of the crowd-judged default. Absent means NOT
 * private (every existing client). Anything other than a real boolean is
 * refused rather than coerced, so a stray string can never quietly turn
 * recording on or off. PURE.
 *
 * @return {?boolean} the flag, or null when the input is not a boolean
 */
function parsePrivateFlag(raw) {
  if (raw === undefined || raw === null) return false;
  return typeof raw === "boolean" ? raw : null;
}

/**
 * What a friend challenge is FOR (2026-12-29): "roast" (the turn-taking roast
 * battle, the default and what every older challenge is) or "improv" (a
 * Riff Off: both riff on the same prompts at once). PURE. Anything missing
 * or unknown reads as "roast", so every existing client and challenge keeps
 * working; returns null only for a value that is present but invalid.
 */
const FRIEND_FORMATS = ["roast", "improv"];
function parseFormat(raw) {
  if (raw === undefined || raw === null) return "roast";
  return FRIEND_FORMATS.includes(raw) ? raw : null;
}
function formatOf(doc) {
  return doc?.format === "improv" ? "improv" : "roast";
}

/** Whether a match (or challenge) is a private friend battle. PURE. */
function isPrivateBattle(doc) {
  return doc?.private === true;
}

/**
 * How many of the sender's slots are in use (TASK 22b, 2026-12-17). PURE.
 *
 * Only a REAL, live challenge counts: status "pending" AND not past its
 * expiry. Declined, cancelled, accepted, completed and expired ones never
 * count, and neither do typos - an unknown username or a malformed phone is
 * refused before anything is written, and a number with no account becomes a
 * text invite (phoneChallenges), which is not a slot either.
 *
 * `exceptToUid`: the pending challenge to the person being challenged right
 * now is NOT counted against this send. Re-sending to someone already waiting
 * is a no-op (or flips "Keep it private"), so it must work even at the cap -
 * before this, a fourth tap on someone already in your three said "You
 * already have 3 challenges out".
 *
 * @param {Array<Object>} challenges challenge docs' data, any status
 * @return {number}
 */
function countOutstanding(challenges, nowMs, exceptToUid = null) {
  return (challenges ?? []).filter((c) =>
    isPending(c, nowMs) && (exceptToUid == null || c.toUid !== exceptToUid),
  ).length;
}

/**
 * What a send should do, given the pair's live challenges (TASK 22c). PURE.
 *
 *  - "merge":  they ALREADY challenged me (pending, same "Keep it private"
 *              setting) - accept theirs and go straight into that battle
 *              instead of minting a second, competing challenge. Both people
 *              asked for the same thing; the least surprising result is that
 *              it just starts. Only when the client says it can handle it
 *              (allowMerge), since an older build would show "Challenge sent"
 *              while a battle silently started.
 *              A DIFFERENT private setting is never merged: accepting their
 *              public challenge would record someone who asked for no
 *              recording, and accepting their private one would quietly drop
 *              the judges the sender asked for. Those fall through and both
 *              stand, as before.
 *  - "resend": I already have a live one out to them - return it (no-op).
 *  - "create": a fresh challenge (the only case that needs a free slot).
 *
 * @return {"merge"|"resend"|"create"}
 */
function challengeAction({mine, theirs, isPrivate, allowMerge, nowMs,
  format = "roast"}) {
  // Also never merged across formats: accepting their roast battle when I
  // asked for a Riff Off (or the reverse) would start a battle neither of
  // us asked for.
  if (allowMerge && theirs && isPending(theirs, nowMs) &&
      isPrivateBattle(theirs) === isPrivate &&
      formatOf(theirs) === format) {
    return "merge";
  }
  if (mine && isPending(mine, nowMs)) return "resend";
  return "create";
}

/**
 * Why `uid` may not cancel this challenge, or null if they may (TASK 22a).
 * PURE. Only the SENDER, and only while it is still waiting for an answer -
 * an accepted challenge already has a battle behind it, and an expired or
 * declined one holds no slot anyway.
 */
function cancelProblem(challenge, uid, nowMs) {
  if (!challenge) return "Challenge not found.";
  if (challenge.fromUid !== uid) return "That isn't your challenge.";
  if (challenge.status === "cancelled") return null; // idempotent
  if (!isPending(challenge, nowMs)) {
    return isExpired(challenge, nowMs) && challenge.status === "pending" ?
      "That challenge already expired." :
      "They already answered that challenge.";
  }
  return null;
}

/** The match id a challenge turns into. Derived rather than generated, so
 * two taps cannot produce two documents for one challenge and leave each
 * player alone in a different channel. Same reasoning as tournament
 * matches. */
function friendMatchId(challengeId) {
  return `f_${challengeId}`;
}

/**
 * Challenging a phone number that has no account yet: stash a pending invite
 * keyed by the normalized number, and tell the client to text them a download
 * link. When they sign up and verify that number, finalizePhoneSignup finds
 * this record and mints the real challenge. De-duped per (from, number) so a
 * double-tap doesn't pile up invites.
 */
async function inviteByPhone(db, fromUid, phone, nowMs, isPrivate = false,
    format = "roast") {
  const fromSnap = await db.collection("users").doc(fromUid).get();
  const fromUsername = fromSnap.data()?.username ?? "A player";
  const existing = await db.collection("phoneChallenges")
      .where("fromUid", "==", fromUid)
      .where("phone", "==", phone)
      .where("status", "==", "pending")
      .limit(1).get();
  if (existing.empty) {
    await db.collection("phoneChallenges").add({
      fromUid, fromUsername, phone, status: "pending", createdAtMs: nowMs,
      private: isPrivate, format,
    });
  } else if (existing.docs[0].data().private !== isPrivate ||
      formatOf(existing.docs[0].data()) !== format) {
    // Re-sent with the switch flipped: the latest choice wins.
    await existing.docs[0].ref.update({private: isPrivate, format})
        .catch(() => {});
  }
  return {needsInvite: true, phone, fromUsername};
}

/**
 * The people this user has recently challenged (distinct, newest first), so
 * the challenge screen can offer a tap-to-rechallenge quick-pick instead of
 * making them retype a name every time.
 */
async function getRecentChallengeTargets(auth) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const db = getFirestore();
  const snap = await db.collection("challenges")
      .where("fromUid", "==", auth.uid).get();
  // Sorted in memory by expiry (newest challenge expires latest) to avoid a
  // composite index; distinct target, capped.
  const sorted = snap.docs
      .map((d) => d.data())
      .filter((c) => c.toUid)
      .sort((a, b) => (Number(b.expiresAtMs) || 0) - (Number(a.expiresAtMs) || 0));
  const seen = new Set();
  const uids = [];
  for (const c of sorted) {
    if (seen.has(c.toUid)) continue;
    seen.add(c.toUid);
    uids.push(c.toUid);
    if (uids.length >= 8) break;
  }
  const people = await Promise.all(uids.map(async (id) => {
    const s = await db.collection("users").doc(id).get();
    return s.exists ? {uid: id, username: s.data()?.username ?? "Unknown"} : null;
  }));
  return {recent: people.filter((p) => p !== null)};
}

/**
 * Send a challenge to a player - by username, by uid (rematch), or by phone
 * number (resolving to an account, or falling back to an SMS invite).
 */
async function challengeFriend(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");

  const db = getFirestore();
  const fromUid = auth.uid;
  const nowMs = Date.now();

  const username = typeof data?.username === "string" ? data.username.trim() : "";
  const toUidInput = typeof data?.toUid === "string" ? data.toUid.trim() : "";
  const phoneInput = typeof data?.phone === "string" ? data.phone.trim() : "";
  // Challenging BY EMAIL was removed (2026-12-17): it told anyone whether an
  // address had an account, could be tried endlessly, and ignored the
  // privacy switches. An old client still sending `email` is refused.
  if (data?.email != null && !username && !toUidInput && !phoneInput) {
    throw new HttpsError("invalid-argument",
        "Challenge by username or phone number.");
  }
  if (!username && !toUidInput && !phoneInput) {
    throw new HttpsError("invalid-argument", "Who do you want to challenge?");
  }
  const isPrivate = parsePrivateFlag(data?.private);
  if (isPrivate === null) {
    throw new HttpsError("invalid-argument", "private must be true or false.");
  }
  const format = parseFormat(data?.format);
  if (format === null) {
    throw new HttpsError("invalid-argument", "format must be roast or improv.");
  }

  // Resolve the target three ways:
  //  - toUid: a direct uid (used by Rematch, where we already know the person)
  //  - username: resolved through usernameLower (renames break nothing)
  //  - phone: an account on that number - or, if nobody is here yet, an SMS
  //    invite instead (finalizePhoneSignup turns a pending phoneChallenge into
  //    a real challenge the moment they sign up with that number).
  let target = null;
  if (toUidInput) {
    const snap = await db.collection("users").doc(toUidInput).get();
    target = snap.exists ? snap : null;
  } else if (username) {
    const found = await db.collection("users")
        .where("usernameLower", "==", username.toLowerCase())
        .limit(1).get();
    target = found.empty ? null : found.docs[0];
  } else {
    const phone = normalizeE164(phoneInput);
    if (!phone) {
      throw new HttpsError("invalid-argument",
          "That doesn't look like a valid phone number.");
    }
    const {uidForPhone} = require("./contactMatch");
    const foundUid = await uidForPhone(db, phone);
    if (!foundUid) return inviteByPhone(db, fromUid, phone, nowMs, isPrivate, format);
    const snap = await db.collection("users").doc(foundUid).get();
    // Opted out of being found by number (Settings > Privacy): answer
    // exactly as for a number with no account, so a typed number can't
    // reveal membership either.
    if (!snap.exists || snap.data()?.contactDiscoverable === false) {
      return inviteByPhone(db, fromUid, phone, nowMs, isPrivate, format);
    }
    target = snap;
  }

  const [fromSnap, outstandingSnap, theirPendingSnap] = await Promise.all([
    db.collection("users").doc(fromUid).get(),
    db.collection("challenges")
        .where("fromUid", "==", fromUid)
        .where("status", "==", "pending")
        .get(),
    // Their pending challenges, to spot one already aimed at me (TASK 22c).
    // Same fromUid+status shape as above, so no new index; the toUid filter
    // is applied in code.
    target ?
      db.collection("challenges")
          .where("fromUid", "==", target.id)
          .where("status", "==", "pending")
          .get() :
      Promise.resolve({docs: []}),
  ]);

  // Only live, real challenges hold a slot, and the one already out to this
  // same person never blocks re-sending to them (see countOutstanding).
  const outstanding = countOutstanding(
      outstandingSnap.docs.map((d) => d.data()), nowMs, target?.id ?? null);

  // Block lists are server-only (userPrivate, see blocking.js); merge them
  // in (with any legacy public copy) before the pure check.
  const {withBlocksMany} = require("./blocking");
  const [fromWithBlocks, toWithBlocks] = await withBlocksMany(db, [
    {uid: fromUid, data: fromSnap.data() ?? {}},
    {uid: target?.id ?? fromUid, data: target?.data() ?? null},
  ]);

  // One live challenge per pair, each way.
  const existing = target ? outstandingSnap.docs.find(
      (d) => d.data().toUid === target.id && !isExpired(d.data(), nowMs)) :
    null;
  const theirs = theirPendingSnap.docs.find(
      (d) => d.data().toUid === fromUid && !isExpired(d.data(), nowMs)) ?? null;
  const action = challengeAction({
    mine: existing?.data() ?? null,
    theirs: theirs?.data() ?? null,
    isPrivate,
    allowMerge: data?.allowMerge === true,
    nowMs,
    format,
  });

  const problem = challengeProblem({
    fromUid,
    from: fromWithBlocks,
    toUid: target?.id ?? null,
    to: toWithBlocks ?? null,
    // The cap only guards a NEW challenge: accepting theirs or re-sending
    // mine takes no extra slot.
    outstanding: action === "create" ? outstanding : 0,
    nowMs,
  });
  if (problem) throw new HttpsError("failed-precondition", problem);

  // They already challenged me: accept theirs and start that battle (TASK
  // 22c). If I also had one out to them, it is closed so it can't be
  // accepted into a second battle afterwards.
  if (action === "merge") {
    const result = await acceptPendingChallenge(db, theirs.id, fromUid);
    if (existing) {
      await existing.ref.update({status: "cancelled", cancelledAt: nowMs,
        cancelledReason: "merged"}).catch(() => {});
    }
    return {...result, merged: true, challengeId: theirs.id,
      fromUsername: theirs.data().fromUsername ?? "They"};
  }

  // Re-sending is a no-op that returns the existing one rather than an
  // error - tapping twice because the first did not visibly do anything is
  // normal, and two identical challenges in someone's list is just
  // confusing.
  if (action === "resend") {
    // Re-sent with "Keep it private" flipped: the latest choice wins (it is
    // still unanswered, so nobody has agreed to the other terms yet).
    if ((existing.data().private === true) !== isPrivate ||
        formatOf(existing.data()) !== format) {
      await existing.ref.update({private: isPrivate, format}).catch(() => {});
    }
    return {challengeId: existing.id, alreadySent: true,
      expiresAtMs: existing.data().expiresAtMs, private: isPrivate, format};
  }

  const ref = db.collection("challenges").doc();
  await ref.set({
    fromUid,
    toUid: target.id,
    fromUsername: fromSnap.data()?.username ?? "A player",
    status: "pending",
    createdAt: FieldValue.serverTimestamp(),
    expiresAtMs: nowMs + CHALLENGE_TTL_MS,
    private: isPrivate,
    format,
  });

  // Best-effort, exactly like the match-found push: a challenge that
  // cannot be pushed is still visible on Home, so a failed send must
  // never fail the challenge.
  try {
    const {sendToUsers} = require("./notifications");
    await sendToUsers([target.id], {
      category: "match_found",
      title: `${fromSnap.data()?.username ?? "Someone"} challenged you` +
        (format === "improv" ? " to a Riff Off" : ""),
      body: isPrivate ?
        "A private battle - no recording, no judges. Open the app." :
        format === "improv" ?
          "Same prompts, at the same time. Open the app." :
          "They want to battle you specifically. Open the app.",
      data: {kind: "challenge", challengeId: ref.id},
    });
  } catch (e) {
    console.error("challenge push failed:", e.message);
  }

  return {challengeId: ref.id, alreadySent: false,
    expiresAtMs: nowMs + CHALLENGE_TTL_MS, private: isPrivate, format};
}

/**
 * Ends (no contest) every still-pending friend match between `a` and `b`
 * other than `keepId`. Uses the (player1Id, createdAt) index My Battles
 * already declares; mode/status/opponent are filtered in code.
 */
async function supersedeOldFriendMatches(db, a, b, keepId) {
  const stale = [];
  for (const [field, me, other] of [
    ["player1Id", a, b], ["player1Id", b, a],
  ]) {
    const snap = await db.collection("matches")
        .where(field, "==", me)
        .orderBy("createdAt", "desc")
        .limit(10)
        .get();
    for (const d of snap.docs) {
      const m = d.data();
      if (d.id === keepId) continue;
      if (m.mode !== "friend" || m.status !== "pending") continue;
      if (m.player2Id !== other) continue;
      stale.push(d.ref);
    }
  }
  for (const r of stale) {
    await db.runTransaction(async (tx) => {
      const fresh = await tx.get(r);
      if (!fresh.exists || fresh.data().status !== "pending") return;
      tx.update(r, {
        status: "abandoned",
        voteFinalized: true,
        winnerId: null,
        abandonedReason: "superseded",
        completedAt: new Date(),
      });
    });
  }
  return stale.length;
}

/**
 * Accept or decline a challenge sent to you.
 *
 * Accepting creates the match; declining just closes it. There is no
 * penalty either way and no skip is spent - a skip is for declining a
 * stranger the matchmaker chose for you, and refusing a specific person
 * who asked is a different thing entirely.
 */
async function respondToChallenge(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const {challengeId, accept, cancel} = data || {};
  if (!challengeId) {
    throw new HttpsError("invalid-argument", "challengeId is required.");
  }

  const db = getFirestore();
  const uid = auth.uid;
  // The SENDER withdrawing their own challenge (TASK 22a). Carried by this
  // callable rather than a new one, so it ships with one redeploy and no new
  // function to wire into index.js.
  if (cancel === true) return cancelChallenge(db, uid, challengeId);
  const nowMs = Date.now();
  const ref = db.collection("challenges").doc(challengeId);
  const snap = await ref.get();
  if (!snap.exists) throw new HttpsError("not-found", "Challenge not found.");
  const challenge = snap.data();

  if (challenge.toUid !== uid) {
    throw new HttpsError("permission-denied", "That isn't your challenge.");
  }
  if (!isPending(challenge, nowMs)) {
    throw new HttpsError("failed-precondition",
        isExpired(challenge, nowMs) ?
          "That challenge expired." : "That challenge is already answered.");
  }

  if (accept !== true) {
    await ref.update({status: "declined", respondedAt: nowMs});
    return {accepted: false};
  }

  return acceptPendingChallenge(db, challengeId, uid);
}

/**
 * The sender withdraws a challenge that is still waiting (TASK 22a), which
 * frees one of their MAX_OUTSTANDING slots straight away. Transactional
 * against acceptPendingChallenge, so a cancel and an accept landing together
 * resolve to exactly one of them - never a battle on a cancelled challenge.
 */
async function cancelChallenge(db, uid, challengeId) {
  const ref = db.collection("challenges").doc(challengeId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const c = snap.exists ? snap.data() : null;
    const problem = cancelProblem(c, uid, Date.now());
    if (problem) {
      throw new HttpsError(c && c.fromUid !== uid ? "permission-denied" :
        c ? "failed-precondition" : "not-found", problem);
    }
    if (c.status === "cancelled") return;
    tx.update(ref, {status: "cancelled", cancelledAt: Date.now()});
  });
  return {cancelled: true};
}

/**
 * Turns a pending challenge to `uid` into its battle: creates the match and
 * marks the challenge accepted in ONE transaction (so it can't race a
 * cancel), supersedes any stale battle between the pair, and pushes the
 * challenger. Shared by respondToChallenge (Accept) and challengeFriend's
 * cross-challenge merge.
 */
async function acceptPendingChallenge(db, challengeId, uid) {
  const nowMs = Date.now();
  const ref = db.collection("challenges").doc(challengeId);
  const snap = await ref.get();
  if (!snap.exists) throw new HttpsError("not-found", "Challenge not found.");
  const challenge = snap.data();
  const {getMatchSettings} = require("./matchSettings");
  // A Riff Off challenge runs on Riff Off timings and gets its prompts
  // picked here, server-side, so both phones show the same set - exactly
  // like a ranked Riff Off. Still mode "friend": no rating, no points, no
  // record, same privacy and drop rules as any friend battle.
  let format = formatOf(challenge);
  const settings = await getMatchSettings(format === "improv" ? "improv" : "friend");
  let improvPrompts = null;
  if (format === "improv") {
    const {pickImprovPrompts} = require("./improv");
    improvPrompts = await pickImprovPrompts(db);
  }
  const matchId = friendMatchId(challengeId);
  // Fixed by the CHALLENGER when they sent it; the acceptor sees the tag on
  // the card before tapping Accept, so accepting is agreeing to it. Re-read
  // inside the transaction below (a re-send can flip it while pending).
  let isPrivate = isPrivateBattle(challenge);
  const matchRef = db.collection("matches").doc(matchId);

  await db.runTransaction(async (tx) => {
    const fresh = await tx.get(ref);
    const existing = await tx.get(matchRef);
    if (existing.exists) {
      isPrivate = isPrivateBattle(existing.data());
      format = formatOf(existing.data());
      // Legacy half-state (match made, challenge never marked): close it.
      if (fresh.exists && fresh.data().status === "pending") {
        tx.update(ref, {status: "accepted", respondedAt: nowMs, matchId});
      }
      return;
    }
    const c = fresh.data();
    if (!fresh.exists || c.toUid !== uid || !isPending(c, nowMs)) {
      throw new HttpsError("failed-precondition",
          c?.status === "cancelled" ? "They cancelled that challenge." :
            isExpired(c, nowMs) ? "That challenge expired." :
              "That challenge is already answered.");
    }
    isPrivate = isPrivateBattle(c);
    if (formatOf(c) !== format) {
      // Re-sent with the other format between our read and this one: the
      // prompts were picked for the old answer, so refuse rather than start
      // a battle with the wrong rules. The client just tries again.
      throw new HttpsError("aborted", "That challenge just changed. Try again.");
    }
    tx.update(ref, {status: "accepted", respondedAt: nowMs, matchId});
    tx.set(matchRef, {
      // The challenger is player1, so both clients agree on the fixed
      // Agora uids without negotiating.
      player1Id: challenge.fromUid,
      player2Id: uid,
      mode: "friend",
      format,
      ...(improvPrompts ? {improvPrompts} : {}),
      settings,
      // Never counts toward the daily window bonus: that bonus is for
      // turning up to Sixes and Sevens and battling whoever is there, and
      // a pre-arranged battle with a friend is not that.
      eventWindow: {qualified: false, name: null},
      origin: "challenge",
      challengeId,
      status: "pending",
      channelName: `match_${matchId}`,
      createdAt: FieldValue.serverTimestamp(),
      completedAt: null,
      voteFinalized: false,
      winnerId: null,
      voteCount: 0,
      readyPlayerIds: [],
      // PRIVATE (2026-12-17): never recorded, never watchable live, never in
      // the Judge feed, no clip, and settled with no verdict at completion.
      private: isPrivate,
      ...(isPrivate ? {liveWatchable: false} : {}),
    });
  });

  // A NEW battle between the same two people supersedes any older one that
  // never finished. Found 2026-11-19 (iPhone vs emulator): a battle died
  // after both tapped Ready, so it never got swept (getActiveMatch treats
  // "both ready" as underway), and Home's rejoin banner kept handing the
  // dead one back - each phone sat in a different battle waiting for the
  // other. Two people can't be in two battles with each other at once, so
  // the older one is dead by definition.
  await supersedeOldFriendMatches(db, challenge.fromUid, uid, matchId)
      .catch((e) => console.error("supersede old friend matches:", e.message));

  // Tells the challenger their challenge was taken up, which is the whole
  // point of having sent it - without this they would have to keep
  // checking.
  try {
    const {sendToUsers} = require("./notifications");
    const me = await db.collection("users").doc(uid).get();
    await sendToUsers([challenge.fromUid], {
      category: "match_found",
      title: `${me.data()?.username ?? "They"} accepted`,
      body: "Your battle is ready. Tap to battle.",
      data: {kind: "challenge_accepted", matchId},
    });
  } catch (e) {
    console.error("challenge-accepted push failed:", e.message);
  }

  return {accepted: true, matchId, private: isPrivate, format};
}

/**
 * Incoming challenges minus any from someone the recipient has blocked.
 * PURE. Blocking is silent, so the sender is never told; their challenge
 * simply never surfaces here and expires.
 */
function visibleIncoming(challenges, me) {
  const blocked = new Set(Array.isArray(me?.blockedUserIds) ?
    me.blockedUserIds : []);
  return challenges.filter((c) => !blocked.has(c.fromUid));
}

/**
 * Challenges waiting for me, and the ones I have sent.
 *
 * Expiry is applied on READ rather than by a scheduled sweep. A challenge
 * lives an hour and is only ever looked at by the two people involved, so
 * a sweep would be a job running every few minutes to tidy something
 * nobody can see - the cost of a filter here is nothing by comparison.
 */
async function getMyChallenges(auth) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const db = getFirestore();
  const uid = auth.uid;
  const nowMs = Date.now();

  // A THIRD query for challenges the target has ACCEPTED - without it the
  // challenger never learns their challenge was taken up. Accepting moves
  // the challenge from "pending" to "accepted", so it drops out of the
  // outgoing-pending list entirely; the challenger's "Waiting on X" simply
  // vanishes with no way into the match that was just created for them.
  // This is the client half of getChallengeMatch, which exists precisely so
  // "the acceptor's opponent can join the match they never explicitly
  // started". Same fromUid+status equality shape as the pending query, so
  // it needs no new index. Bounded by isExpired to the last hour, so it does
  // not read every friend battle the user has ever started - fine at beta
  // scale; revisit if a user accumulates many in an hour.
  const [incoming, outgoing, accepted, invited, meSnap] = await Promise.all([
    db.collection("challenges")
        .where("toUid", "==", uid).where("status", "==", "pending").get(),
    db.collection("challenges")
        .where("fromUid", "==", uid).where("status", "==", "pending").get(),
    db.collection("challenges")
        .where("fromUid", "==", uid).where("status", "==", "accepted").get(),
    // Text invites to numbers with no account yet. They have no expiry (the
    // challenge is minted when that person signs up), so show the last week's.
    db.collection("phoneChallenges")
        .where("fromUid", "==", uid).where("status", "==", "pending").get(),
    // For the block filter on incoming challenges below.
    db.collection("users").doc(uid).get(),
  ]);
  const INVITE_SHOW_MS = 7 * 24 * 60 * 60 * 1000;
  const invites = invited.docs
      .map((d) => d.data())
      .filter((c) => nowMs - (Number(c.createdAtMs) || 0) < INVITE_SHOW_MS)
      .sort((a, b) => (Number(b.createdAtMs) || 0) - (Number(a.createdAtMs) || 0))
      .slice(0, 5)
      .map((c) => ({phone: c.phone, createdAtMs: c.createdAtMs}));

  const live = (snap) => snap.docs
      .filter((d) => !isExpired(d.data(), nowMs))
      .map((d) => ({id: d.id, ...d.data()}));

  // ONE challenge per other-person, each direction. Even though a re-send is
  // deduped at creation, a stale state can still leave more than one around -
  // most commonly an "accepted" challenge whose battle is long over sitting
  // alongside a fresh "pending" one, which is the "multiple challenges between
  // the same two users" the developer saw. Keep the latest-expiring (newest).
  const newestPer = (list, keyField) => {
    const byKey = new Map();
    for (const c of list) {
      const prev = byKey.get(c[keyField]);
      if (!prev ||
          (Number(c.expiresAtMs) || 0) > (Number(prev.expiresAtMs) || 0)) {
        byKey.set(c[keyField], c);
      }
    }
    return [...byKey.values()];
  };

  // Someone I have blocked never shows up as "waiting for you", even if
  // their challenge went out before the block (blocking is silent, so the
  // challenge just quietly expires on their side).
  const incomingLive = visibleIncoming(
      newestPer(live(incoming), "fromUid"),
      {blockedUserIds: await require("./blocking")
          .blockedIdsFor(db, uid, meSnap.data())});
  const outgoingLive = newestPer(live(outgoing), "toUid");

  // An accepted challenge stays "accepted" forever on its own - nothing closes
  // it when its match ends. So surface only the ones whose match is STILL
  // joinable, and CLOSE the rest authoritatively: when the battle is over,
  // mark the challenge "completed" so it drops out of the "accepted" query
  // entirely (no dead "Battle now" lingering, and no repeated match read on
  // later calls). This is the single place that covers every settle path -
  // completeMatch, the both-left abandon, a forfeit - because it keys off the
  // match's own status rather than hooking each. Best-effort: a failed close
  // just means it gets filtered on read again next time.
  const acceptedCandidates = newestPer(live(accepted), "toUid");
  const acceptedLive = [];
  await Promise.all(acceptedCandidates.map(async (c) => {
    const mid = c.matchId ?? friendMatchId(c.id);
    const ms = await db.collection("matches").doc(mid).get();
    const status = ms.data()?.status;
    if (status === "pending" || status === "in_progress") {
      acceptedLive.push(c);
    } else {
      await db.collection("challenges").doc(c.id)
          .update({status: "completed", closedAtMs: nowMs})
          .catch(() => {});
    }
  }));

  // Names are resolved here rather than trusted from the challenge, for
  // the outgoing directions at least - the target may have renamed
  // themselves since.
  const names = new Map();
  const uids = [...new Set(
      [...outgoingLive, ...acceptedLive].map((c) => c.toUid))];
  await Promise.all(uids.map(async (id) => {
    const s = await db.collection("users").doc(id).get();
    names.set(id, s.data()?.username ?? "Unknown");
  }));

  return {
    incoming: incomingLive.map((c) => ({
      challengeId: c.id,
      // fromUid lets a client match an incoming challenge to a specific
      // opponent (the rematch flow needs this to know a challenge is from the
      // person it just battled, not some other pending challenge).
      fromUid: c.fromUid,
      fromUsername: c.fromUsername ?? "A player",
      expiresAtMs: c.expiresAtMs,
      private: c.private === true,
      format: formatOf(c),
    })),
    outgoing: outgoingLive.map((c) => ({
      challengeId: c.id,
      toUid: c.toUid,
      toUsername: names.get(c.toUid) ?? "Unknown",
      expiresAtMs: c.expiresAtMs,
      private: c.private === true,
      format: formatOf(c),
    })),
    // The challenger's way into an accepted battle - only while it is live.
    accepted: acceptedLive.map((c) => ({
      challengeId: c.id,
      // toUid so the rematch poll can confirm the accepted battle is against
      // the opponent it is waiting on.
      toUid: c.toUid,
      toUsername: names.get(c.toUid) ?? "Unknown",
      matchId: c.matchId ?? friendMatchId(c.id),
      private: c.private === true,
      format: formatOf(c),
    })),
    invites,
  };
}

/**
 * The pairing shape for a challenge already accepted, so the acceptor's
 * opponent can join the match they never explicitly started.
 */
async function getChallengeMatch(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const {matchId} = data || {};
  if (!matchId) {
    throw new HttpsError("invalid-argument", "matchId is required.");
  }
  const db = getFirestore();
  const snap = await db.collection("matches").doc(matchId).get();
  if (!snap.exists) throw new HttpsError("not-found", "Match not found.");
  const match = snap.data();
  const uid = auth.uid;
  if (match.player1Id !== uid && match.player2Id !== uid) {
    throw new HttpsError("permission-denied", "That isn't your battle.");
  }
  return {
    matchId,
    channelName: match.channelName,
    opponentId: match.player1Id === uid ? match.player2Id : match.player1Id,
    mode: match.mode,
    settings: match.settings,
    agoraUid: match.player1Id === uid ? 1 : 2,
    status: match.status,
    private: isPrivateBattle(match),
    format: formatOf(match),
  };
}

module.exports = {
  challengeFriend,
  respondToChallenge,
  getMyChallenges,
  getChallengeMatch,
  getRecentChallengeTargets,
  // Exported for tests.
  challengeProblem,
  countOutstanding,
  challengeAction,
  cancelProblem,
  parsePrivateFlag,
  isPrivateBattle,
  parseFormat,
  formatOf,
  visibleIncoming,
  isPending,
  isExpired,
  friendMatchId,
  CHALLENGE_TTL_MS,
  MAX_OUTSTANDING,
};
