const {getDatabase} = require("firebase-admin/database");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {getMessaging} = require("firebase-admin/messaging");
const {wantsCategory} = require("./notifications");
const {HttpsError} = require("firebase-functions/v2/https");
const {sanitiseQualityReport} = require("./captureQuality");
const {STARTING_RATING, RANK_TIERS} = require("./rating");
const {getMatchSettings} = require("./matchSettings");
const {readEventWindowConfig, qualifiesForWindow} = require("./eventWindow");
const {readMonetizationConfig, battleEntitlement, toMillis} = require("./entitlement");
const {pickImprovPrompts} = require("./improv");
const {shouldBecomeStanding, isLive} = require("./standingChallenge");
const {stopRecording, writeRecordingState} = require("./cloudRecording");

/** CLAUDE.md's recording scope decision: only ranked and tournament
 * matches are recorded and eligible for the highlight pipeline.
 * Exhibition matches are casual, don't move rating, and are never posted,
 * so they're never recorded - which also keeps the per-match recording
 * cost off the mode people play most casually. */
// "friend" is deliberately NOT here (reversed 2026-10-14, developer's call):
// a recorded + crowd-judged + clippable friend battle can be STAGED - two
// buddies scripting a bit - and that staged clip would pollute the discovery
// feed, the emoji ratings and fame (rating was already safe; friend battles
// never moved it). So friend battles are now PRIVATE: not recorded, not
// judged, not clippable - a casual structured scrimmage. That also removes the
// recording-consent step (nothing is recorded) and simplifies the flow. If a
// crowd verdict or a clip is wanted, that is what ranked is for.
// FRIEND IS BACK (2026-11-09, developer's call): friend battles are recorded
// again so the crowd can judge them - a neutral verdict settles the argument
// between two friends. They still never move rating, pay no points, earn no
// emoji fame and never enter Post Studio/captions/discovery; the clip goes
// only to a SUBSCRIBER who played in it (clipGrants.js).
const RECORDED_MODES = ["ranked", "tournament", "improv", "friend"];

/**
 * Real matchmaking (Build Order step 4's missing half). Replaces the
 * hardcoded "test-channel" both devices used to join - see CLAUDE.md's
 * Build Order step 4 status note, which flagged "no real matchmaking
 * either" as the main gap.
 *
 * WHERE THE QUEUE LIVES: Firebase Realtime Database, per CLAUDE.md's
 * Matchmaking Queue Architecture decision (Firestore stays the store of
 * record for everything durable; RTDB holds only this ephemeral
 * "who's waiting right now" state).
 *
 * HOW CLIENTS INTERACT: only through the three callables below - clients
 * never read or write the queue directly, and RTDB rules deny all client
 * access to it (database.rules.json). That matters because a queue entry
 * carries the player's real rating and tier: if the client wrote its own
 * entry, a modified client could claim any rating it liked and hand-pick
 * its opponents. Same "sensitive writes go through Cloud Functions"
 * pattern as rating/points per CLAUDE.md's Security & Compliance Baseline.
 *
 * WHY POLLING, NOT AN RTDB LISTENER: the client calls pollMatchmaking on
 * an interval rather than subscribing to its own queue node. Two reasons:
 * (a) the tier-widening rule below is time-based, so *something* has to
 * re-attempt pairing periodically regardless - polling makes that the same
 * mechanism instead of a second one; (b) it keeps firebase_database off
 * the Flutter side entirely, which avoids adding another Android
 * dependency to a toolchain CLAUDE.md documents as fragile (the AGP pin,
 * the permission_handler/image_picker conflicts). The tradeoff is one
 * function invocation per waiting client every few seconds - fine at
 * private-beta volume, and the natural upgrade if that ever gets
 * expensive is an RTDB listener on the client's own node for the
 * *notification*, keeping these callables for the pairing itself.
 */

// "improv" = Improv Station (2026-10-15): a recorded, crowd-voted SHOWCASE
// mode with its OWN hidden Elo (improvRating) and its OWN queue, feeding the
// SAME career XP but NOT roast rating / the leaderboard / Main Stage
// qualification. See functions/improv.js.
const MODES = ["exhibition", "ranked", "improv"];

/** TIER SEARCH (revamped 2026-11-01, the developer's call after a thin-pool
 * beta kept pairing too slowly). Two phases, not a slow per-band crawl:
 *
 *   Phase 1 (0 .. TIER_OPEN_ALL_MS): search YOUR tier plus one above and one
 *            below, all at once (band 1). Most pairings land here instantly.
 *   Phase 2 (>= TIER_OPEN_ALL_MS):   open EVERY tier (band = all), because a
 *            match now beats a skill-appropriate wait - a thin pool must never
 *            leave two willing players unpaired for long.
 *
 * The old model widened by ONE tier per interval, so a wide skill gap could
 * sit unpaired for minutes; this caps the wait to a single threshold. This is
 * the DEFAULT; the live value comes from
 * config/matchSettings.tierOpenAllSeconds via getTierOpenAllMs(), so the
 * developer can trade pairing speed against skill-appropriateness from the
 * console without shipping a new app version. */
const TIER_OPEN_ALL_MS = 18 * 1000;
const TIER_WIDEN_MIN_MS = 5 * 1000;
const TIER_WIDEN_MAX_MS = 120 * 1000;
// Cached in-memory per function instance so this costs at most one Firestore
// read per instance per TTL, NOT one per poll - polling happens every few
// seconds per waiting client, and reading config on each would scale a cost
// with exactly the traffic this feature exists to serve (the same reasoning
// that made the online count a scheduled job rather than a per-poll write).
const TIER_WIDEN_TTL_MS = 60 * 1000;
let _tierOpenAllCache = {ms: null, at: 0};

/** Clamps a configured seconds value to a valid ms threshold, or null if it
 * is not a finite number or is out of bounds - in which case the caller keeps
 * the default. Pure, so the bounds rule is unit-testable without Firestore. */
function clampTierOpenAllMs(secs) {
  if (typeof secs !== "number" || !Number.isFinite(secs)) return null;
  const ms = Math.round(secs) * 1000;
  if (ms < TIER_WIDEN_MIN_MS || ms > TIER_WIDEN_MAX_MS) return null;
  return ms;
}

/** The acceptable tier gap for a wait of [waitedMs]. PURE. Band 1 (your tier
 * +/- one) until [openAllMs] has passed, then every tier (RANK_TIERS.length is
 * larger than any possible gap). */
function tierBandFor(waitedMs, openAllMs) {
  return waitedMs >= openAllMs ? RANK_TIERS.length : 1;
}

/** The live "open all tiers after" threshold in ms, read from
 * config/matchSettings.tierOpenAllSeconds and bounds-checked, cached per
 * instance. Never throws - an unreadable or out-of-range value falls back to
 * the default, because failing to read one tuning knob is no reason to stop
 * pairing people. */
async function getTierOpenAllMs() {
  const now = Date.now();
  if (_tierOpenAllCache.ms !== null && now - _tierOpenAllCache.at < TIER_WIDEN_TTL_MS) {
    return _tierOpenAllCache.ms;
  }
  let ms = TIER_OPEN_ALL_MS;
  try {
    const snap = await getFirestore().collection("config").doc("matchSettings").get();
    const clamped = clampTierOpenAllMs(snap.exists ? snap.data().tierOpenAllSeconds : undefined);
    if (clamped !== null) ms = clamped;
  } catch (e) {
    console.error("tierOpenAllSeconds read failed, using default:", e.message);
  }
  _tierOpenAllCache = {ms, at: now};
  return ms;
}

/** CLAUDE.md's repeat-opponent cooldown: 1 day ideal, but "if no other
 * opponent is available, they can still be matched again sooner" -
 * availability takes priority over the cooldown when the pool is small.
 * Implemented as a preference below, not a hard filter. */
const REPEAT_OPPONENT_COOLDOWN_MS = 24 * 60 * 60 * 1000;

/** A client that crashes or is force-killed leaves its entry behind.
 * Anything older than this is treated as abandoned and pruned, so dead
 * entries can't be paired against (which would strand a live player in a
 * match nobody joins). */
const STALE_ENTRY_MS = 10 * 60 * 1000;

/**
 * A skill band for tier-proximity matchmaking, computed from the HIDDEN
 * Elo rating - NOT from the visible rank title.
 *
 * As of the XP ladder (2026-08-25) the title reflects accumulated XP, not
 * skill, so pairing by title would match a dedicated grinder against a
 * genuine expert. Elo is precisely the number kept hidden so it can still
 * run matchmaking, so this bands directly on it using the rating
 * thresholds in RANK_TIERS. GOAT needs no special case: a GOAT is top-5 by
 * rating, so their rating already lands them in the top band.
 */
function tierIndexFor(user) {
  const rating = Number.isFinite(Number(user.rating)) ?
    Number(user.rating) : STARTING_RATING;
  let idx = 0;
  for (let i = 0; i < RANK_TIERS.length; i++) {
    if (rating >= RANK_TIERS[i].minRating) idx = i;
  }
  return idx;
}

function queueRef(mode) {
  return getDatabase().ref(`matchmakingQueue/${mode}`);
}

/**
 * The earlier of the two players' queue-entry times, which is the one the
 * window determination should be judged against. Whoever was waiting first
 * is the one the pairing latency actually cost.
 *
 * Both players always get the same answer, since it's one field on one
 * shared document - a match where one side counted and the other didn't
 * would be indefensible.
 *
 * Pure and exported so the choice is testable without RTDB.
 */
function earliestQueuedAt(pairing) {
  // Only genuine numbers, and only positive ones. Number(null) is 0 and
  // Number("") is 0, both of which are finite - so a coercing filter would
  // let a MISSING opponent time win the Math.min as an epoch timestamp,
  // placing the match in 1970 and silently denying a bonus that was
  // legitimately earned. Caught by a test rather than in production.
  const times = [pairing?.joinedAt, pairing?.opponentJoinedAt]
      .filter((t) => typeof t === "number" && Number.isFinite(t) && t > 0);
  return times.length > 0 ? Math.min(...times) : NaN;
}

/**
 * The prime-time-window determination to stamp on a new match.
 *
 * Best-effort: if the config can't be read, the match proceeds as a
 * non-window match rather than failing the pairing. A missed bonus is a
 * disappointment; a failed pairing is a broken app.
 */
async function resolveEventWindow(pairedAtMs, queuedAtMs) {
  try {
    const snap = await getFirestore().collection("config").doc("eventWindow").get();
    const config = readEventWindowConfig(snap.data());
    const qualified = qualifiesForWindow({
      pairedAtMs,
      queuedAtMs,
      config,
    });
    return {qualified, name: config.name};
  } catch (e) {
    console.error("resolveEventWindow failed:", e.message);
    return {qualified: false, name: null};
  }
}

/**
 * The fixed Agora uid a player joins the match channel with: player1 is
 * always 1, player2 always 2.
 *
 * Clients used to join with the wildcard uid 0 and let Agora assign one
 * dynamically. That has to stop, because the recording layout has to name
 * each player's region by uid and the server has no way of learning a
 * dynamically-assigned one. Confirmed necessary by looking at real output:
 * Agora's "best fit" layout tiles participants side by side regardless of
 * canvas shape, which on a 9:16 canvas gives each player a narrow
 * half-width column instead of the stacked pair short-form video needs.
 *
 * The token is unaffected - it's minted against uid 0, which Agora treats
 * as a wildcard valid for any uid.
 */
const PLAYER1_AGORA_UID = 1;
const PLAYER2_AGORA_UID = 2;

function agoraUidFor(match, uid) {
  if (!match) return null;
  return uid === match.player1Id ? PLAYER1_AGORA_UID : PLAYER2_AGORA_UID;
}

function assertMode(mode) {
  if (!MODES.includes(mode)) {
    throw new HttpsError("invalid-argument", `mode must be one of: ${MODES.join(", ")}`);
  }
}

/**
 * Joins the queue. The entry is built here from the caller's REAL user
 * document rather than from anything the client sent, so rating, tier,
 * and block list can't be spoofed to farm favourable pairings.
 */
async function enterQueue(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const mode = data?.mode;
  assertMode(mode);

  const userSnap = await getFirestore().collection("users").doc(auth.uid).get();
  if (!userSnap.exists) {
    throw new HttpsError("failed-precondition", "No user profile found.");
  }
  const user = userSnap.data();
  // A banned account is already bounced to BannedScreen by the client-side
  // gate, but that gate is a UI convenience - this is the enforcement.
  //
  // An ABSENT accountStatus counts as active, deliberately. Accounts created
  // before Build Order step 9 introduced the field have no value at all, and
  // treating "missing" as "not active" locked those legacy accounts out of
  // matchmaking entirely - found live, with two real pre-step-9 test accounts
  // (PlayerOne/PlayerTwo) refused at the queue while a newer account sailed
  // through. This is the same trap firestore.rules already documents for
  // direct field access on legacy documents, and the same posture the app's
  // own gate takes (lib/app.dart checks `== 'banned'`, not `!= 'active'`):
  // only an explicit non-active value blocks.
  const accountStatus = user.accountStatus ?? "active";
  if (accountStatus !== "active") {
    throw new HttpsError("permission-denied", "This account can't join matches.");
  }

  // MANDATORY intro video for REAL battles (ranked/tournament) - the ammo the
  // opponent studies during the pre-match reveal, so a match where one side
  // has nothing to work with is half the point missing. profile.introVideoUrl
  // is only written after moderateIntroVideo approves the upload, so its mere
  // presence IS the approved flag (same pattern as photoUrls).
  //
  // PRACTICE (exhibition) IS EXEMPT, by decision: it is a low-stakes warm-up
  // and requiring a 60s recording to touch it is the wrong friction - a
  // brand-new player should be able to practise first and record their intro
  // when they are ready to battle for real. Ranked and tournament are never
  // exempt (tournament is gated separately at check-in); friend battles do
  // not run through this function and are exempt too.
  // IMPROV is also exempt: you riff a PROMPT, not the opponent, so there's no
  // ammo to study - a 60s intro recording would be friction for nothing.
  if (mode !== "exhibition" && mode !== "improv") {
    const introVideoUrl = user.profile && user.profile.introVideoUrl;
    if (typeof introVideoUrl !== "string" || introVideoUrl.length === 0) {
      throw new HttpsError(
          "failed-precondition",
          "The Bully League requires an intro video and selfie before " +
          "participating in a public battle.");
    }
    // MANDATORY face selfie: shows in the bio reveal + directory so the
    // opponent sees who they're facing. Written only after moderateFacePhoto
    // approves (safe + a clear face), so its presence IS the approved flag -
    // same pattern as introVideoUrl.
    const facePhotoUrl = user.profile && user.profile.facePhotoUrl;
    if (typeof facePhotoUrl !== "string" || facePhotoUrl.length === 0) {
      throw new HttpsError(
          "failed-precondition",
          "The Bully League requires an intro video and selfie before " +
          "participating in a public battle.");
    }
  }

  // The ranked unlock gate is GONE - Ranked is available immediately. The
  // tutorial already does its job (a real practice round with live turn
  // machinery, mandatory before a first match), and under the monetization
  // model a free player's only battling is ranked during Sixes and Sevens,
  // so a gate demanding practice matches first would lock them out of the
  // one thing they get. See CLAUDE.md's Modes section.
  //
  // What replaces it is the entitlement check: who may battle, in which
  // mode, right now. Enforced here rather than only in the UI - the
  // client's button state is a convenience, this is the actual gate.
  const [monetization, windowConfig] = await Promise.all([
    readMonetizationConfig(),
    // Best-effort, same as resolveEventWindow: an unreadable window config
    // must never stop someone queueing, so it degrades to "no window",
    // which the entitlement check treats as no ranked-only hour.
    getFirestore().collection("config").doc("eventWindow").get()
        .then((snap) => readEventWindowConfig(snap.data()))
        .catch(() => ({enabled: false})),
  ]);
  const entitlement = battleEntitlement({
    user, mode, nowMs: Date.now(), windowConfig, config: monetization,
  });
  if (!entitlement.allowed) {
    throw new HttpsError("failed-precondition", entitlement.message, {
      reason: entitlement.reason,
      state: entitlement.state,
    });
  }

  // recentOpponentIds is documented in CLAUDE.md's user schema as "[array
  // with timestamps]"; tolerate both a plain array of ids and a map of
  // id -> timestamp, since nothing writes it yet (see completeMatch, which
  // starts populating the map form).
  const recent = user.recentOpponentIds ?? {};

  // Band by the rating for THIS mode: improv has its own hidden Elo, so an
  // improv queue entry carries improvRating (and its tier) rather than the
  // roast rating. The queues are separate nodes, so this only affects
  // improv-vs-improv pairing and leaves roast matchmaking untouched.
  const ratingForMode = mode === "improv" ?
    (Number.isFinite(Number(user.improvRating)) ?
      Number(user.improvRating) : STARTING_RATING) :
    (user.rating ?? STARTING_RATING);

  await queueRef(mode).child(auth.uid).set({
    uid: auth.uid,
    username: user.username ?? "Roaster",
    rating: ratingForMode,
    tierIndex: tierIndexFor({rating: ratingForMode}),
    // The block list lives server-only in userPrivate (blocking.js), with a
    // fallback to any legacy public copy not yet migrated. The queue node is
    // closed to clients (database.rules.json), so carrying it here is fine.
    blockedUserIds: await require("./blocking")
        .blockedIdsFor(getFirestore(), auth.uid, user),
    recentOpponentIds: recent,
    joinedAt: Date.now(),
    // An active judge's effective head start, resolved HERE from the
    // user document rather than read during pairing: the pairing
    // transaction sees only the queue node, and reading a user doc per
    // candidate would turn one transaction into a fan-out over the
    // whole queue. Fixed for the life of this queue entry, which is
    // also fairer - judging while already waiting cannot jump you past
    // people who were queued before you.
    judgePriorityMs: judgePriorityFor(user),
    status: "waiting",
    // Whether this player can be woken by a push, which decides whether a
    // long wait may become a STANDING challenge. A standing challenge
    // works by notifying its owner when someone takes it up, so without a
    // registered device it would sit in the pool being paired against and
    // never answered - costing every player who matched it a five-minute
    // wait for nothing. See functions/standingChallenge.js.
    canNotify: Array.isArray(user.fcmTokens) && user.fcmTokens.length > 0,
    // Opt-in to being watched LIVE (everyday matches only). Resolved from the
    // user doc here, carried on the queue entry, and stamped on the match at
    // pairing - a match is only live-watchable if BOTH players opted in. Two
    // random strangers don't get a live audience unless they both chose it.
    liveWatchOptIn: user.liveWatchOptIn === true,
    // Which device owns this search (newest wins) - see sameSearchDevice.
    deviceId: deviceIdFrom(data),
  });

  // Reported so the waiting screen can confirm the reward landed. A perk
  // nobody is told about changes no behaviour, which is the whole reason
  // to surface it at all.
  return {queued: true, mode, judgePriorityMs: judgePriorityFor(user),
    // The waiting screen promises "we'll let you know, close the app" ONLY
    // when this is true - otherwise the entry never becomes standing and is
    // dropped once the app stops polling (2026-12-17).
    canNotify: Array.isArray(user.fcmTokens) && user.fcmTokens.length > 0};
}

/** Leaves the queue. Safe to call when not queued (idempotent) - the
 * client calls this on cancel, on dispose, and after collecting a match,
 * so it must never throw for an already-absent entry. */
async function leaveQueue(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const mode = data?.mode;
  assertMode(mode);
  const device = deviceIdFrom(data);
  if (device === null) {
    await queueRef(mode).child(auth.uid).remove();
    return {left: true};
  }
  // Only remove a search THIS device owns - an older device backing out
  // must not cancel the one the player just started on a newer device.
  let left = false;
  await queueRef(mode).child(auth.uid).transaction((entry) => {
    if (entry === null) return entry;
    if (!sameSearchDevice(entry, device)) return; // abort: not ours
    left = true;
    return null;
  });
  return {left};
}

/**
 * ONE ACCOUNT, TWO DEVICES (2026-11-15, found by the developer: the same
 * account searching on the emulator and the iPhone). The queue is keyed by
 * uid, so both devices shared one entry - it could never be paired with
 * itself, both screens spun forever, and if it HAD been paired both devices
 * would have walked into the same battle. Now each search carries the
 * device's id and the NEWEST device takes over: its enterQueue overwrites
 * the entry, the older device's next poll gets `other_device` and stops, and
 * the older device's leaveQueue can no longer delete the new search.
 *
 * A missing id on either side (an older app build) is treated as a match, so
 * old clients behave exactly as before. PURE.
 */
function sameSearchDevice(entry, device) {
  const owner = entry && typeof entry.deviceId === "string" ?
    entry.deviceId : null;
  const mine = typeof device === "string" && device.length > 0 ? device : null;
  return owner === null || mine === null || owner === mine;
}

function deviceIdFrom(data) {
  const d = data?.device;
  return typeof d === "string" && d.length > 0 ? d.slice(0, 64) : null;
}

function lastPlayedAgainst(entry, opponentId) {
  const recent = entry.recentOpponentIds;
  if (!recent) return null;
  if (Array.isArray(recent)) return recent.includes(opponentId) ? Infinity : null;
  const ts = recent[opponentId];
  return typeof ts === "number" ? ts : null;
}

function isOnCooldown(a, b, now) {
  const t1 = lastPlayedAgainst(a, b.uid);
  const t2 = lastPlayedAgainst(b, a.uid);
  const mostRecent = Math.max(t1 ?? -Infinity, t2 ?? -Infinity);
  if (mostRecent === -Infinity) return false;
  if (mostRecent === Infinity) return true; // legacy array form: no timestamp, assume recent
  return now - mostRecent < REPEAT_OPPONENT_COOLDOWN_MS;
}

/**
 * The pairing DECISION, kept pure and separate from the transaction that
 * applies it so it can be exercised directly - see
 * test/matchmaking.test.js, which runs it over thousands of randomised
 * queues. That split is deliberate: this repo has already had one
 * matchmaking-adjacent bug (tournament byes) that a local simulation
 * caught before it reached a device, and the rules below - two-way
 * blocking, cooldown-as-preference, time-widening tiers - have exactly
 * the shape where an edge case hides.
 *
 * Mutates `queue` only by deleting stale entries. Returns the chosen
 * opponent, or null when nobody is currently compatible.
 */
function selectOpponent(queue, uid, now, openAllMs = TIER_OPEN_ALL_MS) {
  const me = queue[uid];
  // A standing entry can still be paired FROM as well as against - the
  // player may have reopened the app and started polling again, and there
  // is no reason to make them requeue to be matched.
  if (!me || (me.status !== "waiting" && me.status !== "standing")) return null;

  // A search that finds nobody becomes a STANDING challenge rather than
  // failing: it outlives the app being closed, so someone queueing hours
  // later matches it instantly and this player gets pushed. That is the
  // whole point - without it, queueing outside a busy hour returns nothing
  // and the core loop never fires.
  // Applied to EVERY entry, not just the caller's. Whether a wait has
  // become a standing challenge is a fact about how long it has waited,
  // not about who happens to be polling - and only transitioning the
  // caller would strand anyone who queued and closed the app before the
  // threshold, leaving them to be pruned as stale rather than left as the
  // standing challenge they had earned.
  // Note the stored status often stays "waiting" for a while: an
  // unsuccessful poll aborts its transaction, so this mutation is
  // discarded along with the stale-entry deletions above. That is
  // harmless, because standing-ness is DERIVED from age on every pass -
  // the entry is treated as standing by both the candidate filter and the
  // prune rule regardless of what is currently persisted, and the status
  // is written for real the next time a pairing commits. Confirmed live:
  // an entry left behind by a closed app still reads "waiting" in the
  // database while behaving as a standing challenge.
  for (const entry of Object.values(queue)) {
    if (shouldBecomeStanding(entry, now)) entry.status = "standing";
  }

  // Prune entries nobody is behind any more, so a crashed client's
  // leftover cannot be paired against. Two different rules, because the
  // two states mean different things: "waiting" claims someone is in front
  // of the app right now, while "standing" says the opposite and must
  // survive far longer. See functions/standingChallenge.js.
  for (const [id, entry] of Object.entries(queue)) {
    if (!isLive(entry, now, {staleMs: STALE_ENTRY_MS})) delete queue[id];
  }
  // Note: when this call ends up returning null, the transaction aborts
  // and these deletions are discarded along with it. That's intentional -
  // committing on every unsuccessful poll would rewrite the whole queue
  // node constantly. Stale entries are excluded from candidacy on every
  // pass regardless, so leaving them physically present is harmless; they
  // get cleaned up by the next successful pairing, by leaveQueue, or by
  // being overwritten when that user queues again.
  if (!queue[uid]) return null; // our own entry was the stale one

  const band = tierBandFor(now - me.joinedAt, openAllMs);
  const myBlocked = me.blockedUserIds ?? [];

  const candidates = Object.values(queue).filter((o) =>
    o.uid !== uid &&
    // Standing challenges are pairable exactly like live waits. This is
    // the change that makes off-peak work at all: without it, queueing at
    // 2pm and queueing at 8pm never meet.
    (o.status === "waiting" || o.status === "standing") &&
    Math.abs((o.tierIndex ?? 0) - (me.tierIndex ?? 0)) <= band &&
    // Blocking is checked in BOTH directions - CLAUDE.md's blocking
    // decision is a personal preference tool, and it would be useless
    // if the blocked party could still be served the blocker.
    !myBlocked.includes(o.uid) &&
    !(o.blockedUserIds ?? []).includes(uid),
  );
  if (candidates.length === 0) return null;

  // Cooldown is a PREFERENCE, not a filter: prefer someone we haven't
  // just played, but fall back to a repeat rather than leaving both
  // players stuck when they're the only two in the queue.
  const fresh = candidates.filter((o) => !isOnCooldown(me, o, now));
  const pool = fresh.length > 0 ? fresh : candidates;

  // Closest rating first; ties broken by who has waited longest, so
  // nobody starves while equally-good pairings keep appearing.
  // Someone live and waiting beats a standing challenge, always. A live
  // opponent can battle in the next thirty seconds; a standing one has to
  // be woken by a push and may not answer for minutes, or at all. Pairing
  // against a sleeper while a live player sits in the same queue would
  // make the app feel slower precisely when it is busiest.
  //
  // An active judge gets a bounded head start on the LAST of those
  // terms only. Deliberately not on the tier match: widening decides
  // how skill-appropriate a pairing is allowed to be, and rewarding
  // judging with worse-matched opponents would be a punishment dressed
  // as a perk. Nobody is ever excluded, only re-ordered - so this can
  // never starve a non-judge, and when the pool is thick enough for
  // instant pairing it changes nothing at all.
  pool.sort((a, b) =>
    (a.status === "standing" ? 1 : 0) - (b.status === "standing" ? 1 : 0) ||
    Math.abs(a.rating - me.rating) - Math.abs(b.rating - me.rating) ||
    effectiveWaitFrom(a) - effectiveWaitFrom(b),
  );
  return pool[0];
}

/**
 * A queue entry's effective join time, earlier for an active judge.
 *
 * Expressed as wait time so it rides the tiebreak that already exists
 * rather than adding a new axis to matchmaking. A malformed or absent
 * bonus is simply no bonus.
 */
function effectiveWaitFrom(entry) {
  const bonus = Number(entry?.judgePriorityMs);
  const clean = Number.isFinite(bonus) && bonus > 0 ?
    Math.min(bonus, MAX_PRIORITY_MS) : 0;
  return (entry?.joinedAt ?? 0) - clean;
}

/** The caller's judging head start, from their user document. */
function judgePriorityFor(user) {
  const {priorityBonusMs} = require("./judgeRewards");
  return priorityBonusMs(user, utcDayKey(Date.now()));
}

/**
 * Applies a pairing to the queue. Split out alongside selectOpponent so
 * the test suite can drive the exact same mutation the transaction does.
 */
function applyPairing(queue, uid, opponentId, matchId, channelName) {
  // Remembered before the status is overwritten: a match born from a
  // standing challenge has to be treated differently downstream, because
  // one of its players may be asleep. It gets a five-minute acceptance
  // window instead of the bio reveal's short timer, and if nobody answers
  // it is released rather than left pending.
  // Recorded on the entries themselves rather than returned alongside,
  // because the transaction can only commit the queue - and the statuses
  // are about to be overwritten with "matched", losing the distinction.
  const iWasStanding = queue[uid]?.status === "standing";
  const theyWereStanding = queue[opponentId]?.status === "standing";

  queue[uid] = {
    ...queue[uid], status: "matched", matchId, channelName, opponentId,
    wasStanding: iWasStanding,
  };
  queue[opponentId] = {
    ...queue[opponentId],
    status: "matched",
    matchId,
    channelName,
    opponentId: uid,
    wasStanding: theyWereStanding,
  };
  return queue;
}

/**
 * The pairing attempt. Runs as a single RTDB transaction over the whole
 * per-mode queue node so that two clients polling at the same instant
 * can't both claim the same opponent: the loser of the race re-runs
 * against the updated queue, sees its own entry already flipped to
 * "matched", and aborts without pairing again.
 *
 * Transacting on the parent node (rather than per-entry) is what makes
 * the two-sided claim atomic - two separate single-entry transactions
 * could interleave into A-claims-B while C-claims-A. The cost is that
 * every attempt reads and rewrites the whole queue for that mode, which
 * is fine at private-beta volume and is the documented scaling limit
 * here; sharding by tier band is the natural fix if it ever matters.
 */
async function attemptPairing(uid, mode, matchId, channelName, now, openAllMs = TIER_OPEN_ALL_MS) {
  const result = await queueRef(mode).transaction((queue) => {
    if (!queue) return queue;
    const opponent = selectOpponent(queue, uid, now, openAllMs);
    if (!opponent) return; // abort: not queued, already paired, or nobody compatible
    return applyPairing(queue, uid, opponent.uid, matchId, channelName);
  });

  if (!result.committed) return null;
  const queue = result.snapshot.val();
  const mine = queue?.[uid];
  // Only report a pairing if THIS attempt is the one that created it -
  // a commit that merely pruned stale entries also counts as committed.
  if (!mine || mine.status !== "matched" || mine.matchId !== matchId) return null;
  // Carried out so the prime-time-window determination can use the EARLIER
  // of the two players' queue times - see resolveEventWindow.
  return {
    ...mine,
    opponentJoinedAt: queue?.[mine.opponentId]?.joinedAt ?? null,
    opponentWasStanding: queue?.[mine.opponentId]?.wasStanding === true,
    // Carried out so the match can record BOTH ratings as they stood at
    // pairing. This transaction is the only place both are visible at
    // once, and by finalization time either player may have deleted
    // their account - see the missing-user branch in finalizeMatch.
    opponentRating: queue?.[mine.opponentId]?.rating ?? null,
    // The opponent's live-watch opt-in, carried out like opponentRating so the
    // match can be stamped live-watchable only when BOTH players opted in.
    opponentLiveWatchOptIn: queue?.[mine.opponentId]?.liveWatchOptIn === true,
  };
}

/**
 * Tells a player they've been paired, via push.
 *
 * This exists because of how pairing is discovered: the client finds its
 * match by polling, and those timers stall once the app is backgrounded.
 * Whoever's poll made the pairing is demonstrably in the foreground and
 * already knows - it's the OTHER player who may have queued and switched
 * away, and without this they'd sit in a stalled queue entry indefinitely.
 * Their entry stays flagged "matched" server-side until collected, so
 * returning to the app at any point still lands them in the right match.
 *
 * Entirely best-effort: a failed send must never fail the pairing itself,
 * which has already been committed by the time this runs.
 */
async function notifyMatchFound(opponentId, matchId, fromUsername) {
  try {
    const db = getFirestore();
    const snap = await db.collection("users").doc(opponentId).get();
    const tokens = snap.data()?.fcmTokens ?? [];
    if (tokens.length === 0) return;
    // Honour the per-category mute toggle. Match-found is the most useful
    // notification in the app, but forcing it on someone who switched it
    // off is how an app earns a system-level block - which silences every
    // other category too.
    if (!wantsCategory(snap.data(), "match_found")) return;

    const response = await getMessaging().sendEachForMulticast({
      tokens,
      notification: {
        title: "Opponent found",
        body: `${fromUsername || "Someone"} is ready to battle. Tap to start.`,
      },
      // The category is in the payload so that per-category mute settings
      // (CLAUDE.md decides on those, they aren't built) can be honoured
      // here later without changing the client's message handling.
      data: {category: "match_found", matchId},
      android: {priority: "high"},
    });

    // FCM reports permanently-dead tokens (app uninstalled, token rotated
    // on another device). Left in place they accumulate forever and every
    // future send wastes work on them, so prune as we learn about them.
    const dead = [];
    response.responses.forEach((r, i) => {
      const code = r.error?.code;
      if (code === "messaging/registration-token-not-registered" ||
          code === "messaging/invalid-registration-token") {
        dead.push(tokens[i]);
      }
    });
    if (dead.length > 0) {
      await db.collection("users").doc(opponentId)
          .update({fcmTokens: FieldValue.arrayRemove(...dead)});
    }
  } catch (e) {
    console.error(`match-found push to ${opponentId} failed:`, e.message);
  }
}

/**
 * Called on an interval by a waiting client. Returns either the match it
 * has been paired into (whether this call made the pairing or the
 * opponent's poll did) or a "still searching" status carrying enough
 * information for the UI to explain what's happening.
 */
/** How old a pending match may be and still be something to route a searching
 * player back into. Comfortably past any setup + chess-clock battle, so a live
 * match is always recovered, but an ancient stuck/pending doc is not. */
const REJOIN_MAX_AGE_MS = 15 * 60 * 1000;

/** The most recent still-live match this player should be routed back into,
 * from their recent match docs. PURE (plain objects with createdAtMs). Returns
 * the match or null.
 *
 * THE SELF-HEAL. The client can re-enter the queue (a not_queued poll) or have
 * its entry removed by findMatch's finally, while the OTHER player's poll has
 * already locked BOTH into a live pending match. That leaves this player's
 * queue entry out of sync - waiting, or gone - so pollMatchmaking keeps
 * returning "searching"/"not_queued" and NOTHING routes them into the match
 * they are already a participant in. The deadlock seen twice on real devices
 * (2026-11-01): one phone on the ready-up screen, the other searching forever.
 * Being a participant in a recent pending match for this mode is enough to be
 * routed in, independent of the fragile queue-entry flag. */
function pickRejoinableMatch(matches, uid, mode, nowMs, maxAgeMs = REJOIN_MAX_AGE_MS) {
  const live = matches.filter((m) =>
    m && m.status === "pending" && m.mode === mode &&
    (m.player1Id === uid || m.player2Id === uid) &&
    nowMs - (m.createdAtMs ?? 0) <= maxAgeMs,
  );
  if (live.length === 0) return null;
  live.sort((a, b) => (b.createdAtMs ?? 0) - (a.createdAtMs ?? 0));
  return live[0];
}

/** Firestore wrapper over pickRejoinableMatch. Reuses the (playerId, createdAt)
 * indexes My Battles / getActiveMatch already declare, so it needs no new
 * composite index. Queried only on non-matched polls (searching / not_queued),
 * never on a matched poll, so it is bounded to genuinely-searching clients. */
async function findPendingMatchFor(db, uid, mode, nowMs) {
  const docs = [];
  for (const field of ["player1Id", "player2Id"]) {
    const snap = await db.collection("matches")
        .where(field, "==", uid)
        .orderBy("createdAt", "desc")
        .limit(5)
        .get();
    snap.forEach((d) => docs.push({
      id: d.id,
      ...d.data(),
      createdAtMs: d.data().createdAt?.toMillis?.() ?? 0,
    }));
  }
  return pickRejoinableMatch(docs, uid, mode, nowMs);
}

/** Builds the "matched" poll response for a rejoinable match AND repairs the
 * queue entry to "matched", so getActiveMatch and the Home rejoin banner also
 * recover it, and so this player stops being a pairing candidate for anyone
 * else. The repair is best-effort - the response alone already lets the client
 * navigate in. */
async function rejoinResponse(db, mode, uid, m) {
  const opponentId = m.player1Id === uid ? m.player2Id : m.player1Id;
  await queueRef(mode).child(uid).update({
    status: "matched",
    matchId: m.id,
    channelName: m.channelName,
    opponentId,
  }).catch(() => {});
  return {
    status: "matched",
    matchId: m.id,
    channelName: m.channelName,
    opponentId,
    mode,
    settings: m.settings ?? null,
    agoraUid: agoraUidFor(m, uid),
  };
}

/**
 * Whether this waiting entry's owner can be pushed - which decides whether
 * it may become a standing challenge (standingChallenge.js) or is dropped
 * once the app stops polling. Stamped at queue entry from fcmTokens, so a
 * player who turns notifications on WHILE waiting (the waiting screen's
 * "Turn on notifications" button, 2026-12-17) would otherwise stay
 * un-wakeable for the whole search. Re-read only for entries without it,
 * and only near the standing threshold, so ordinary polls cost nothing.
 * Best-effort: any failure just reports the stamped value.
 */
const CAN_NOTIFY_RECHECK_FROM_MS = 60 * 1000;
async function refreshCanNotify(db, mode, uid, entry, waitedMs) {
  if (entry.canNotify === true) return true;
  if (waitedMs < CAN_NOTIFY_RECHECK_FROM_MS) return false;
  try {
    const tokens = (await db.collection("users").doc(uid).get())
        .data()?.fcmTokens;
    if (!Array.isArray(tokens) || tokens.length === 0) return false;
    // A transaction, not child().set(): the entry may have been paired or
    // removed since this poll read it, and a blind set would resurrect a
    // removed entry as a fragment. Returning `cur` unchanged when it is
    // null lets the SDK retry with the real value rather than aborting on
    // an empty local cache.
    await queueRef(mode).child(uid).transaction((cur) => {
      if (!cur || (cur.status !== "waiting" && cur.status !== "standing")) {
        return cur;
      }
      return {...cur, canNotify: true};
    });
    return true;
  } catch (e) {
    console.error(`canNotify refresh for ${uid} failed:`, e.message);
    return false;
  }
}

async function pollMatchmaking(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const mode = data?.mode;
  assertMode(mode);
  const uid = auth.uid;
  const db = getFirestore();

  const snap = await queueRef(mode).child(uid).get();
  const entry = snap.val();

  // The same account started searching on another device, which now owns the
  // search. Tell this one to stop (checked first, so it can never pick up a
  // match meant for the other device).
  if (entry && !sameSearchDevice(entry, data?.device)) {
    return {status: "other_device"};
  }

  // SELF-HEAL (2026-11-01): if our queue entry is out of sync (waiting, or
  // gone) but we are already a participant in a live pending match, route us
  // back into it rather than searching forever. Checked BEFORE pairing so we
  // never create a SECOND match while already in one. See pickRejoinableMatch.
  if (!entry || entry.status !== "matched") {
    const rejoin = await findPendingMatchFor(db, uid, mode, Date.now());
    if (rejoin) return rejoinResponse(db, mode, uid, rejoin);
  }

  if (!entry) return {status: "not_queued"};

  // The opponent's poll may have already paired us. Settings come from the
  // match document rather than being re-resolved, so this side runs exactly
  // what was stamped when the pairing was made - re-reading config here
  // could hand the two players different numbers if it changed in between.
  if (entry.status === "matched") {
    const matchSnap = await db.collection("matches").doc(entry.matchId).get();
    const m = matchSnap.data();
    return {
      status: "matched",
      matchId: entry.matchId,
      channelName: entry.channelName,
      opponentId: entry.opponentId,
      mode,
      settings: m?.settings ?? null,
      agoraUid: agoraUidFor(m, uid),
    };
  }

  const now = Date.now();
  // Reserve the id before the transaction so both entries can carry it,
  // then only write the Firestore document if the pairing actually
  // committed. .doc() allocates an id client-side without a round trip.
  const matchRef = db.collection("matches").doc();
  const channelName = `match_${matchRef.id}`;

  const openAllMs = await getTierOpenAllMs();
  const paired = await attemptPairing(uid, mode, matchRef.id, channelName, now, openAllMs);
  if (!paired) {
    const waitedMs = now - entry.joinedAt;
    return {
      status: "searching",
      waitedMs,
      tierBand: tierBandFor(waitedMs, openAllMs),
      canNotify: await refreshCanNotify(db, mode, uid, entry, waitedMs),
    };
  }

  // Resolved once, here, and stamped onto the match document - so both
  // players run identical timings for this match regardless of when
  // either device last read config. See functions/matchSettings.js.
  const settings = await getMatchSettings(mode);

  // Whether this counts as a prime-time-window match, decided ONCE here and
  // stamped on the document.
  //
  // Judged at the START of the match, never the end: a battle that kicks
  // off at 6:58 and runs past 7:00 qualifies in full. Judging on completion
  // would penalise a long match and, far worse, give players a reason to
  // rush or bail out to beat the clock - the exact opposite of what an hour
  // designed to get people battling should encourage.
  //
  // Stamped rather than recomputed later for the same reason match settings
  // and vote confidence are: the hours are hand-editable in the console, and
  // a match must be judged by the rules in force when it was played, not by
  // whatever the config says afterwards. It also means the answer survives
  // the window being renamed, retimed, or switched off entirely.
  const eventWindow = await resolveEventWindow(now, earliestQueuedAt(paired));

  // Improv picks its shared prompts here, server-side, so BOTH clients show
  // the identical set, stamped on the document like the settings are. The
  // prompt COUNT comes from config (perMatch), NOT settings.roundCount: the
  // match plays N prompts but the crowd casts ONE overall vote, which is why
  // the improv voting roundCount is 1. Null (field omitted) for other modes.
  const improvPrompts = mode === "improv" ?
    await pickImprovPrompts(getFirestore()) :
    null;

  try {
    await matchRef.set({
      player1Id: uid,
      player2Id: paired.opponentId,
      ...(improvPrompts ? {improvPrompts} : {}),
      // Both ratings as they stood at pairing.
      //
      // Recorded because a player can DELETE THEIR ACCOUNT before the
      // voting window closes, and CCPA deletion deliberately keeps the
      // match document while removing the user. Without this stamp the
      // departed player's rating becomes unknowable, and the survivor
      // is silently denied the rating change from a match they really
      // played - which is exactly the history the match document is
      // kept in order to protect.
      player1Rating: paired.rating ?? STARTING_RATING,
      player2Rating: paired.opponentRating ?? STARTING_RATING,
      mode,
      settings,
      eventWindow,
      // Live-watchable ONLY when this is an everyday ranked match AND both
      // players opted in on the recording-consent screen. Everyday strangers
      // never get a live audience unless they both chose it; tournaments have
      // their own (entering = opting in) path, and friend/practice aren't
      // spectatable at all.
      liveWatchable: mode === "ranked" &&
        paired.liveWatchOptIn === true &&
        paired.opponentLiveWatchOptIn === true,
      // Where this pairing came from. A match born of a standing challenge
      // may have a player who is asleep, so it gets a five-minute
      // acceptance window instead of the bio reveal timer, and is released
      // rather than left pending if nobody answers.
      origin: paired.opponentWasStanding || paired.wasStanding ? "standing" : "live",
      challengerId: paired.opponentWasStanding ? paired.opponentId :
        paired.wasStanding ? uid : null,
      // Created at PAIRING time now, not at verdict time - the document is
      // what the two clients agree on (channel name, who the opponent is),
      // so it has to exist before the match rather than after it. Anything
      // downstream that only wants finished matches filters on this status:
      // see finalizeMatch, castVote, and the website feed.
      status: "pending",
      channelName,
      createdAt: FieldValue.serverTimestamp(),
      completedAt: null,
      voteFinalized: false,
      winnerId: null,
      voteCount: 0,
    });
  } catch (e) {
    // Both players are flagged "matched" against a match document that
    // doesn't exist - put them back in the queue rather than stranding
    // them on a channel with no match behind it.
    await Promise.all([
      queueRef(mode).child(uid).update({status: "waiting", matchId: null, channelName: null, opponentId: null}),
      queueRef(mode).child(paired.opponentId).update({status: "waiting", matchId: null, channelName: null, opponentId: null}),
    ]).catch(() => {});
    // Logged with the stack, because this catch swallowed a plain
    // ReferenceError in the object literal above and the only visible
    // symptom was matchmaking quietly never pairing anyone.
    console.error(`match creation failed for ${matchRef.id}:`, e);
    throw new HttpsError("internal", `Could not create the match: ${e.message}`);
  }

  // Awaited so the function doesn't return (and the instance potentially
  // freeze) mid-send, but it can never fail the call - see notifyMatchFound.
  await notifyMatchFound(paired.opponentId, matchRef.id, entry.username);

  return {
    status: "matched",
    matchId: matchRef.id,
    channelName,
    opponentId: paired.opponentId,
    mode,
    settings,
    // This caller created the match, so it is player1 by construction.
    agoraUid: PLAYER1_AGORA_UID,
  };
}

/**
 * Starts recording a match, called once by the host device as the match
 * actually begins (host election requires both players to be in the
 * channel, so this is the first moment there's anything worth recording).
 *
 * Recording only ever covers ranked and tournament matches, per
 * CLAUDE.md's recording scope decision - exhibition matches return
 * `skipped` rather than an error, since not recording them is correct
 * behaviour rather than a failure.
 *
 * Never throws for a recording problem. Two people are about to play a
 * match; losing the footage is bad, but blocking the match on a recording
 * vendor being unreachable is much worse.
 */
/** How long a "starting" recording claim holds before another request may
 * retake it (Agora's start normally answers in a few seconds). */
const STARTING_CLAIM_MS = 45 * 1000;

async function startMatchRecording(auth, data, creds) {
  const {matchRef, match} = await loadPendingMatch(auth, data?.matchId);
  const matchId = data.matchId;

  if (!RECORDED_MODES.includes(match.mode)) {
    return {started: false, reason: "mode-not-recorded"};
  }
  // A PRIVATE friend battle ("Keep it private", 2026-12-17) is never
  // recorded - that is the whole promise of the switch.
  if (match.private === true) {
    return {started: false, reason: "private"};
  }
  if (match.recording?.status === "recording") {
    // The other device raced us, or this is a retry. Not an error.
    return {started: false, reason: "already-recording"};
  }
  // ATOMIC CLAIM (2026-11-12): both phones now ask (a locked host phone used
  // to lose the whole recording), so two requests can arrive together. Only
  // the one that claims "starting" goes on to start a recorder; a claim older
  // than STARTING_CLAIM_MS is treated as a crashed start and can be retaken.
  const claimed = await getFirestore().runTransaction(async (tx) => {
    const fresh = (await tx.get(matchRef)).data() ?? {};
    const rec = fresh.recording ?? {};
    if (rec.status === "recording") return false;
    if (rec.status === "starting" &&
        Date.now() - (rec.claimedAt ?? 0) < STARTING_CLAIM_MS) {
      return false;
    }
    tx.set(matchRef, {
      recording: {status: "starting", claimedAt: Date.now()},
    }, {merge: true});
    return true;
  });
  if (!claimed) return {started: false, reason: "already-recording"};
  const {startRecording, isRecordingConfigured} = require("./cloudRecording");
  if (!isRecordingConfigured(creds)) {
    // Expected while the Agora RESTful credentials are still being set
    // up. Recorded on the document so it's visible that a match went
    // unrecorded for this reason rather than a failure.
    await writeRecordingState(matchId, {status: "unconfigured"});
    return {started: false, reason: "not-configured"};
  }

  const result = await startRecording(matchId, match.channelName, creds);
  if (!result.ok) {
    await writeRecordingState(matchId, {status: "start_failed", error: result.error});
    return {started: false, reason: "start-failed"};
  }

  await matchRef.set({
    recording: {
      status: "recording",
      resourceId: result.resourceId,
      sid: result.sid,
      startedAt: result.startedAt,
      // The human gate CLAUDE.md requires before anything is posted
      // publicly - covering both "is this fit for a public audience" and
      // the separate question of whether it would trip TikTok/Instagram/
      // YouTube's own rules, which are stricter than this app's internal
      // speech policy. Nothing in this pipeline publishes on its own.
      reviewStatus: "pending",
      published: false,
    },
  }, {merge: true});

  return {started: true};
}

/**
 * Finds a match the caller was paired into but never actually collected.
 *
 * This closes a real hole opened by the match-found push. A player can be
 * paired while the app is backgrounded, tap the notification (or just
 * reopen the app later) and — if the process had been killed in between —
 * land on Home with no route back: their queue entry is flagged "matched",
 * the match document is sitting there "pending", and nothing in the UI was
 * looking for either. Matched entries are deliberately never touched by
 * the stale-entry pruning, which is what makes them recoverable here.
 *
 * Checks every mode because the caller's own client no longer knows which
 * queue it was in after a cold start. Also self-heals: if the match has
 * since ended (the opponent skipped, or the sweep abandoned it), the dead
 * queue entry is cleared instead of being handed back.
 */
async function getActiveMatch(auth) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const db = getFirestore();

  // A WAITING/STANDING queue entry (no opponent yet) so Home can show a
  // "you're in the queue" banner. Captured during the matched-entry scan so it
  // costs no extra reads; only reported when no actual match is found below.
  let queued = null;

  for (const mode of MODES) {
    const entry = (await queueRef(mode).child(auth.uid).get()).val();
    if (entry && entry.status !== "matched" &&
        (entry.status === "waiting" || entry.status === "standing")) {
      if (!queued) {
        queued = {mode, joinedAtMs: Number(entry.joinedAt) || Date.now()};
      }
    }
    if (!entry || entry.status !== "matched" || !entry.matchId) continue;

    const snap = await db.collection("matches").doc(entry.matchId).get();
    if (!snap.exists || snap.data().status !== "pending") {
      await queueRef(mode).child(auth.uid).remove();
      continue;
    }

    return {
      found: true,
      matchId: entry.matchId,
      channelName: entry.channelName,
      opponentId: entry.opponentId,
      mode,
      settings: snap.data().settings ?? null,
      // Lets the client say WHY there is a match waiting. Someone who left
      // a standing challenge hours ago has forgotten they queued; "a match
      // is waiting" reads as a bug, while "someone took up your challenge"
      // reads as the thing they asked for.
      origin: snap.data().origin ?? "live",
      challengerId: snap.data().challengerId ?? null,
      agoraUid: agoraUidFor(snap.data(), auth.uid),
    };
  }

  // A FRIEND match is never in the matchmaking queue (friend isn't a queue
  // MODE), so the loop above cannot find one the caller backed out of. Look
  // for a pending friend match they are a participant in, so the same Home
  // "rejoin" banner can bring them back - previously there was no way back
  // into an accepted friend battle for either side. Reuses the
  // (playerId, createdAt) indexes My Battles already declares and filters
  // mode/status in code, so this needs no new composite index.
  // How long without a bio-reveal heartbeat before a player counts as GONE.
  // Matches the client's own opponent-gone threshold so behaviour is
  // consistent, with enough slack past the 20s heartbeat to tolerate a missed
  // beat. Also used as a grace window from creation, so a freshly accepted
  // match (nobody has heartbeat'd yet) is never ended out from under them.
  const FRIEND_PRESENCE_STALE_MS = 75000;
  // A friend match is only "clearly dead" once it is older than any plausible
  // setup + battle. Pre-match camera check (no heartbeat) + bio reveal + warmup
  // + 3 chess-clock rounds runs several minutes, and a player can linger in the
  // camera check; 15 min is comfortably past all of it, so a slow setup or a
  // live battle is never swept, but a genuinely abandoned match still clears.
  const FRIEND_SETUP_GRACE_MS = 15 * 60 * 1000;
  const nowMs = Date.now();

  for (const field of ["player1Id", "player2Id"]) {
    const recent = await db.collection("matches")
        .where(field, "==", auth.uid)
        .orderBy("createdAt", "desc")
        .limit(10)
        .get();
    for (const doc of recent.docs) {
      const m = doc.data();
      if (m.mode !== "friend" || m.status !== "pending") continue;
      const opponentId = m.player1Id === auth.uid ? m.player2Id : m.player1Id;

      // BOTH-OUT ENDS THE BATTLE; ONE-OUT KEEPS IT ALIVE (developer's rule).
      // The caller is on Home polling this, so the CALLER is out.
      //
      // The ONLY safe time to auto-cancel is when the match is CLEARLY DEAD:
      // the battle never started (readyPlayerIds < 2), nobody has heartbeated
      // in a while, AND it is OLD enough that setup cannot still be running.
      // That last clause is the fix for a real bug: the bio reveal is the only
      // thing that heartbeats, so a player lingering in the pre-match camera
      // check sends nothing - and the old 75s grace then read "normal setup in
      // progress" as "both left" and abandoned a battle that was still being
      // set up (seen live: a match ended "both-left" with readyPlayerIds=[] and
      // no heartbeats before either player had even readied). The grace is now
      // generous (longer than any setup + battle), so a slow setup or a live
      // battle is never killed; only a genuinely stale match is swept.
      const ready = Array.isArray(m.readyPlayerIds) ? m.readyPlayerIds : [];
      const battleUnderway = ready.length >= 2;
      const seen = m.lastSeenAt || {};
      const oppLastSeen = Number(seen[opponentId]) || 0;
      const createdMs = m.createdAt?.toMillis?.() ?? 0;
      const oppHeartbeatRecent = nowMs - oppLastSeen < FRIEND_PRESENCE_STALE_MS;
      const stillYoung = nowMs - createdMs < FRIEND_SETUP_GRACE_MS;

      // A battle that is UNDERWAY with BOTH players gone past the grace is
      // called off (no contest) rather than handed back - the caller is on
      // Home, so they are one of the two. One gone (the other still roasting)
      // is handed back below, so they can jump back in mid-battle.
      if (friendBattleBothGone({match: m, nowMs})) {
        await db.runTransaction(async (tx) => {
          const fresh = await tx.get(doc.ref);
          if (fresh.exists &&
              friendBattleBothGone({match: fresh.data(), nowMs: Date.now()})) {
            tx.update(doc.ref, friendBothGoneUpdate());
          }
        }).catch(() => {});
        continue;
      }

      if (!battleUnderway && !oppHeartbeatRecent && !stillYoung) {
        // Guarded in a transaction: two backed-out clients may both poll and
        // reach here, and the match must only be settled once (and never if a
        // battle has meanwhile started).
        await db.runTransaction(async (tx) => {
          const fresh = await tx.get(doc.ref);
          const fm = fresh.data();
          const fready = Array.isArray(fm?.readyPlayerIds) ?
            fm.readyPlayerIds : [];
          if (fresh.exists && fm.status === "pending" && fready.length < 2) {
            tx.update(doc.ref, {
              status: "abandoned",
              voteFinalized: true,
              winnerId: null,
              abandonedReason: "both-left",
              completedAt: new Date(),
            });
          }
        }).catch(() => {});
        continue; // clearly dead - do not hand back
      }

      // Otherwise hand the match back so the caller (who backed out, maybe by
      // accident, or is still setting up) can rejoin.
      return {
        found: true,
        matchId: doc.id,
        channelName: m.channelName,
        opponentId,
        mode: "friend",
        // "improv" = a friend Riff Off, so Home rejoins the Riff Off screen.
        format: m.format === "improv" ? "improv" : "roast",
        settings: m.settings ?? null,
        // Lets the client word the banner for a friend battle rather than a
        // random opponent ("your friend battle is waiting").
        origin: "friend",
        // So a rejoin keeps the private end screen (no "crowd judges it").
        private: m.private === true,
        challengerId: null,
        agoraUid: agoraUidFor(m, auth.uid),
      };
    }
  }

  // No match to rejoin, but the caller may be sitting in a queue with no
  // opponent yet - report it so Home can show the "in the queue" banner.
  return {found: false, queued};
}

/**
 * Records that [uid] has left [match], and decides whether that leaves the
 * match abandoned. PURE so the rule is testable without Firestore.
 *
 * THE RULE (developer's, for a battle that has already started): one person
 * leaving keeps the match alive - the other may still be there or may rejoin -
 * but when BOTH have left there is nothing to keep alive, so it is cancelled.
 * Abandonment here is always a NO-CONTEST: no winner, no rating change, for
 * every mode. That is unconditionally safe - it can never wrongly penalise
 * anyone - unlike a one-sided forfeit, which is a separate decision this does
 * not touch.
 */
function applyLeave(match, uid) {
  const prev = Array.isArray(match.leftPlayerIds) ? match.leftPlayerIds : [];
  const left = new Set(prev);
  left.add(uid);
  const abandon = left.has(match.player1Id) && left.has(match.player2Id);
  return {leftPlayerIds: [...left], abandon};
}

/**
 * Decides what a leave does, by mode and phase. PURE.
 *
 *  - SETUP (not both readied yet): one leaving keeps the match alive so they
 *    can come back; only BOTH leaving cancels it. This is the bio-reveal /
 *    pre-match phase, where there is no live battle state to lose.
 *  - A FRIEND battle whose first round has begun (battleStartedAt, stamped by
 *    the app since 2026-12-17): one leaving does NOT end it (developer's
 *    rule). The clock keeps running, the absent player's turns run out, and
 *    they can rejoin from Home at any point; the battle still finishes and
 *    goes to the crowd. Only BOTH gone cancels it (here, or by stale
 *    heartbeats - see friendBattleBothGone).
 *  - A FRIEND battle that is readied but has no battleStartedAt (the muted
 *    countdown, or an older app that never stamps it): one leaving ends it
 *    as a clean no-contest, as before - nothing is at stake yet, and an old
 *    app has no way to keep the clock going without its host.
 *  - A RANKED battle that has started: NOT handled here. One leaving must be a
 *    FORFEIT (a loss), not a no-contest, or leaving becomes a free escape from
 *    a losing match - that is its own task (battle-presence + forfeit), so a
 *    single ranked leave falls through to the both-left rule for now.
 */
function leaveOutcome(match, uid) {
  const {leftPlayerIds, abandon: bothLeft} = applyLeave(match, uid);
  const ready = Array.isArray(match.readyPlayerIds) ? match.readyPlayerIds : [];
  const battleUnderway = ready.length >= 2;
  const friendCountdown = match.mode === "friend" && battleUnderway &&
    !match.battleStartedAt;
  return {
    leftPlayerIds,
    end: bothLeft || friendCountdown,
    reason: bothLeft ? "both-left" : "opponent-left",
  };
}

/** A FRIEND battle in progress is cancelled once BOTH players have been gone
 * this long (developer's rule: one gone keeps it going, both gone calls it
 * off - never a loss for anyone). 45s: the app heartbeats every 10s, so this
 * is 4+ missed beats - unambiguous, and longer than a quick lock/unlock or a
 * glance at a text - yet only half of a ~90s rapid-rounds battle, so two
 * players who both walked away are not left as a "live" battle for long.
 * The sweep runs every minute, so the cancel lands 45-105s after the second
 * player went. */
const FRIEND_BOTH_GONE_STALE_MS = 45 * 1000;

/**
 * Whether a friend battle that is underway has lost BOTH players. PURE.
 *
 * Only for a battle whose first round has begun (battleStartedAt) - setup
 * keeps its own, much longer rules (getActiveMatch's FRIEND_SETUP_GRACE_MS)
 * and an older app that never stamps battleStartedAt is never swept by this.
 * A player is gone when they explicitly left (leftPlayerIds; rejoining clears
 * it) or their last heartbeat is older than [staleMs]. A missing heartbeat
 * falls back to battleStartedAt, so it is not treated as fresh forever.
 */
function friendBattleBothGone({match, nowMs, staleMs = FRIEND_BOTH_GONE_STALE_MS}) {
  if (!match || match.mode !== "friend" || match.status !== "pending") return false;
  const startedMs = Number(match.battleStartedAt);
  if (!Number.isFinite(startedMs) || startedMs <= 0) return false;
  const left = Array.isArray(match.leftPlayerIds) ? match.leftPlayerIds : [];
  const seen = match.lastSeenAt || {};
  const gone = (id) => {
    if (!id) return true;
    if (left.includes(id)) return true;
    const t = Number(seen[id]);
    const ref = Number.isFinite(t) && t > 0 ? Math.max(t, startedMs) : startedMs;
    return nowMs - ref > staleMs;
  };
  return gone(match.player1Id) && gone(match.player2Id);
}

/** The cancel written when both players have gone from a live friend battle:
 * a no-contest, no winner, never voted on. */
function friendBothGoneUpdate() {
  return {
    status: "abandoned",
    abandonedReason: "both-gone",
    voteFinalized: true,
    winnerId: null,
    completedAt: new Date(),
  };
}

/**
 * Scheduled: cancels friend battles that are underway but that BOTH players
 * have left (closed the app, locked the phone, lost signal). Without it the
 * match stays "pending" with nobody in it - live watchers wait forever and
 * the Home rejoin banner keeps offering a dead battle. A battle with even one
 * player still there is never touched: it keeps running and ends normally.
 * Equality-only query (mode + status), so no composite index is needed.
 */
async function sweepAbandonedFriendBattles(nowMs = Date.now()) {
  const db = getFirestore();
  const snap = await db.collection("matches")
      .where("mode", "==", "friend")
      .where("status", "==", "pending")
      .limit(200)
      .get();
  const cancelled = [];
  for (const doc of snap.docs) {
    if (!friendBattleBothGone({match: doc.data(), nowMs})) continue;
    const done = await db.runTransaction(async (tx) => {
      const fresh = await tx.get(doc.ref);
      if (!fresh.exists ||
          !friendBattleBothGone({match: fresh.data(), nowMs: Date.now()})) {
        return false;
      }
      tx.update(doc.ref, friendBothGoneUpdate());
      return true;
    }).catch((e) => {
      console.error(`friend both-gone sweep ${doc.id} failed:`, e.message);
      return false;
    });
    if (done) cancelled.push(doc.id);
  }
  return {checked: snap.size, cancelled};
}

/**
 * A player deliberately leaves a live match (the confirm-leave path in
 * MatchScreen). Records the leave; if BOTH players have now left, cancels the
 * match as a no-contest so it stops lingering as "pending" (which otherwise
 * waits on the 24h sweep, and which getActiveMatch would keep offering as a
 * rejoinable battle nobody is in).
 *
 * Best-effort from the client's point of view: it fires this and pops
 * regardless, because leaving must never be blocked on a network call. The
 * recording, if any, is left to Agora's maxIdleTime (both players leaving
 * empties the channel) and the runaway-recording watchdog - no explicit stop,
 * so a slow vendor call can never wedge the leave.
 */
async function leaveMatch(auth, data, creds = null) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const matchId = typeof data?.matchId === "string" ? data.matchId : "";
  if (!matchId) {
    throw new HttpsError("invalid-argument", "matchId is required.");
  }
  const db = getFirestore();
  const ref = db.collection("matches").doc(matchId);
  let abandoned = false;
  let ended = null;
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return;
    const m = snap.data();
    ended = m;
    if (m.player1Id !== auth.uid && m.player2Id !== auth.uid) {
      throw new HttpsError("permission-denied", "That isn't your match.");
    }
    // Only a live (pending) match can be left - a completed or already
    // abandoned one is settled, and a normal verdict never routes here.
    if (m.status !== "pending") return;
    // A DELIBERATE pre-battle cancel (e.g. the Leave/X on the bio reveal):
    // end the match as a no-contest for BOTH so neither player is stranded
    // waiting on the other. Only before a round has started - once
    // battleStartedAt is set the battle/forfeit rules apply instead. This is
    // distinct from a crash (which never calls leaveMatch, so the match stays
    // pending and getActiveMatch can recover it).
    if (data?.cancel === true && !m.battleStartedAt) {
      tx.update(ref, {
        status: "abandoned",
        abandonedReason: "cancelled-pre-battle",
        voteFinalized: true,
        winnerId: null,
        completedAt: new Date(),
      });
      abandoned = true;
      return;
    }
    const {leftPlayerIds, end, reason} = leaveOutcome(m, auth.uid);
    if (end) {
      tx.update(ref, {
        leftPlayerIds,
        status: "abandoned",
        abandonedReason: reason,
        voteFinalized: true,
        winnerId: null,
        completedAt: new Date(),
      });
      abandoned = true;
    } else {
      tx.update(ref, {leftPlayerIds});
    }
  });
  // An abandoned match (e.g. a player left during the countdown) may already
  // have its recorder running - it starts a few seconds before the countdown
  // ends. Stop it now, as completeMatch does, rather than leave the record
  // saying "recording" until Agora idles out. After the status write, and a
  // failure never blocks the leave.
  const handle = ended?.recording;
  if (abandoned && creds && handle?.resourceId && handle?.sid &&
      handle.status === "recording") {
    try {
      const result = await stopRecording(matchId, ended.channelName, handle, creds);
      await writeRecordingState(matchId, result.ok ?
        {status: "recorded", files: result.files, stoppedAt: Date.now()} :
        {status: "stop_failed", error: result.error});
    } catch (e) {
      console.error(`leaveMatch: stopping recording for ${matchId} failed:`, e.message);
    }
  }
  return {abandoned};
}

/** Grace before a ranked battle counts an absent player as gone. Short, since
 * there is NO way back into a live battle (returning belongs to setup, not the
 * fight) - so a long delay would just strand the present player on a frozen
 * screen. Still long enough that a 1-2s blip won't trip it, because the server
 * only acts when the opponent's HEARTBEAT actually stopped (an app that's alive
 * and reconnecting keeps beating, ~10s apart, and is never forfeited). */
const BATTLE_FORFEIT_STALE_MS = 15 * 1000;

/**
 * Decides whether the CALLER (the present player) may claim a forfeit in a
 * ranked battle whose opponent has gone - by an explicit Leave OR a crash/
 * force-quit (a stale heartbeat). PURE, so the rule is testable without
 * Firestore or a clock.
 *
 * ABUSE-RESISTANT BY CONSTRUCTION: absence is judged from the OTHER player's
 * OWN signal (their leftPlayerIds entry, or their own heartbeat going stale),
 * which the caller cannot forge - so "my opponent left, I win" is not something
 * a client can fake. A brief RTC blip where their app is still alive keeps
 * their heartbeat fresh, so it never triggers.
 *
 * Deliberately does NOT reuse opponentUnresponsive: that one exempts a player
 * who has readied (correct for the bio reveal), but in a battle BOTH have
 * readied, so it would never fire. Here readiness is not presence.
 *
 * Returns {ok:false, reason} when no forfeit applies, or {ok:true, winnerId}
 * where winnerId is the caller (one gone) or null (BOTH gone -> no-contest).
 */
function battleForfeitDecision({match, uid, nowMs, staleMs = BATTLE_FORFEIT_STALE_MS}) {
  if (!match || match.status !== "pending") return {ok: false, reason: "not-pending"};
  // Only ranked carries a rating to forfeit. Friend ends on one-leave already
  // (leaveOutcome); exhibition/improv/mainstage are out of scope for v1.
  if (match.mode !== "ranked") return {ok: false, reason: "mode"};
  const ready = Array.isArray(match.readyPlayerIds) ? match.readyPlayerIds : [];
  // Reached = both tapped ready, OR the bio-reveal timer ran out and both
  // phones moved on anyway (found 2026-11-13: a player who never tapped ready
  // left the other stuck, unable to settle). Both players heartbeating shows
  // both got at least as far as the bio reveal; without battleStartedAt the
  // outcome below is still only a no-contest, never a loss.
  const seenAll = match.lastSeenAt || {};
  const beat = (id) => Number(seenAll[id]) > 0;
  const inBattle = ready.length >= 2 || (beat(match.player1Id) && beat(match.player2Id));
  if (!inBattle) return {ok: false, reason: "not-started"};
  const oppId = match.player1Id === uid ? match.player2Id :
    match.player2Id === uid ? match.player1Id : null;
  if (!oppId) return {ok: false, reason: "not-participant"};

  const left = Array.isArray(match.leftPlayerIds) ? match.leftPlayerIds : [];
  const seen = match.lastSeenAt || {};
  const gone = (id) => {
    if (left.includes(id)) return true; // explicit Leave
    const t = Number(seen[id]);
    // No heartbeat recorded is NOT evidence of absence (never punish on
    // missing data); only a heartbeat that has gone stale counts.
    if (!Number.isFinite(t) || t <= 0) return false;
    return nowMs - t > staleMs;
  };

  if (!gone(oppId)) return {ok: false, reason: "opponent-present"};
  // Both gone -> no-contest (nobody present to award the win to).
  if (gone(uid)) return {ok: true, winnerId: null, reason: "both-gone"};
  // A forfeit (a LOSS) only attaches once the first ROUND has actually begun.
  // The warm-up is a no-stakes staredown with no roasting, so leaving during it
  // ends the match as a NO-CONTEST (no loss) - matching the documented "before
  // the first roasting turn = no-contest" rule. battleStartedAt is stamped by
  // the host when round 1 starts (markBattleStarted). Either way the match ends
  // here, so the present player is never stranded on a frozen battle.
  if (!match.battleStartedAt) {
    return {ok: true, winnerId: null, reason: "warmup-noncontest"};
  }
  return {ok: true, winnerId: uid, reason: "forfeit"};
}

/**
 * The present player claims a ranked battle their opponent abandoned (Leave or
 * crash). Server-verified via battleForfeitDecision, then settled immediately
 * with the caller as the winner and finalized with FULL rating (a forfeit is a
 * definitive result, not a thin-vote one) - no 24h vote window to wait on.
 * Both-gone settles as a no-contest instead.
 */
async function claimBattleForfeit(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const matchId = typeof data?.matchId === "string" ? data.matchId : "";
  if (!matchId) {
    throw new HttpsError("invalid-argument", "matchId is required.");
  }
  const db = getFirestore();
  const ref = db.collection("matches").doc(matchId);
  let outcome = {ok: false, reason: "race"};
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) {
      outcome = {ok: false, reason: "not-found"};
      return;
    }
    const m = snap.data();
    if (m.player1Id !== auth.uid && m.player2Id !== auth.uid) {
      throw new HttpsError("permission-denied", "That isn't your match.");
    }
    const d = battleForfeitDecision({match: m, uid: auth.uid, nowMs: Date.now()});
    outcome = d;
    if (!d.ok) return;
    if (d.winnerId) {
      // A win by forfeit: stamp the winner and mark completed so finalize
      // applies rating (finalize reads forfeitWinnerId, bypassing votes).
      tx.update(ref, {forfeitWinnerId: d.winnerId, status: "completed",
        completedAt: new Date()});
    } else {
      // No winner (both gone, or a warm-up departure): settle no-contest, no
      // rating. The reason distinguishes the cases for the client/logs.
      tx.update(ref, {status: "abandoned", abandonedReason: d.reason,
        voteFinalized: true, winnerId: null, completedAt: new Date()});
    }
  });
  // Apply rating NOW (outside the transaction), only for a real forfeit win.
  if (outcome.ok && outcome.winnerId) {
    const {finalizeMatch} = require("./matchFinalization");
    await finalizeMatch(matchId, {force: true}).catch((e) => {
      console.error("forfeit finalize failed:", e.message);
    });
  }
  return {settled: outcome.ok, winnerId: outcome.winnerId ?? null,
    reason: outcome.reason};
}

/**
 * Stamps when the first ROUND begins (the host calls this as it leaves the
 * warm-up). It is what turns a mid-battle departure into a forfeit rather than
 * a no-contest - before it is set, leaving is a no-contest (the warm-up is a
 * no-stakes staredown). Idempotent: set once, never overwritten, so the clock
 * reflects the true first-round start even if called again. Participant-only,
 * pending-only.
 */
async function markBattleStarted(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const matchId = typeof data?.matchId === "string" ? data.matchId : "";
  if (!matchId) {
    throw new HttpsError("invalid-argument", "matchId is required.");
  }
  const db = getFirestore();
  const ref = db.collection("matches").doc(matchId);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (!snap.exists) return;
    const m = snap.data();
    if (m.player1Id !== auth.uid && m.player2Id !== auth.uid) {
      throw new HttpsError("permission-denied", "That isn't your match.");
    }
    if (m.status !== "pending" || m.battleStartedAt) return; // once only
    tx.update(ref, {battleStartedAt: Date.now()});
  });
  return {ok: true};
}

/**
 * Marks a paired match finished. Server-side so a client can't mark a
 * match it isn't in as complete (which would push it into the voting
 * pipeline and, for ranked, eventually into real rating changes).
 *
 * outcome "abandoned" is used when the match ended without a real
 * contest - currently the live content-violation auto-end (Build Order
 * step 9a). Those are finalized immediately with no winner so the hourly
 * rating sweep never reconsiders them, matching the previous behaviour
 * where a violation-ended match was simply never written at all.
 */
/**
 * Validates the per-round clip windows the host sends with completeMatch.
 *
 * Rejects the WHOLE array on any malformed entry rather than keeping a
 * partial one - a half-right boundary list would seek the Best Rounds
 * player to the wrong place, which is worse than falling back to the full
 * clip. Each entry is {round, startMs, endMs} with endMs strictly after
 * startMs and everything non-negative; bounded in count so a bad client
 * cannot write an unbounded array onto the match document.
 *
 * Pure and exported for tests.
 * @param {*} raw the client-supplied value
 * @return {?Array<{round:number,startMs:number,endMs:number}>} clean list
 *   or null
 */
function sanitiseRoundBoundaries(raw) {
  if (!Array.isArray(raw) || raw.length === 0 || raw.length > 20) return null;
  const out = [];
  for (const r of raw) {
    if (!r || typeof r !== "object") return null;
    const round = Number(r.round);
    const startMs = Number(r.startMs);
    const endMs = Number(r.endMs);
    if (![round, startMs, endMs].every(Number.isFinite)) return null;
    if (round < 0 || round > 50 || startMs < 0 || endMs <= startMs) return null;
    out.push({
      round: Math.trunc(round),
      startMs: Math.round(startMs),
      endMs: Math.round(endMs),
    });
  }
  return out;
}

async function completeMatch(auth, data, creds = null) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const {matchId, outcome = "completed", quality, roundBoundaries, platform} =
    data || {};
  if (!matchId) throw new HttpsError("invalid-argument", "matchId is required.");
  if (!["completed", "abandoned"].includes(outcome)) {
    throw new HttpsError("invalid-argument", "outcome must be 'completed' or 'abandoned'.");
  }

  const db = getFirestore();
  const matchRef = db.collection("matches").doc(matchId);
  const matchSnap = await matchRef.get();
  if (!matchSnap.exists) throw new HttpsError("not-found", "Match not found.");
  const match = matchSnap.data();

  if (auth.uid !== match.player1Id && auth.uid !== match.player2Id) {
    throw new HttpsError("permission-denied", "Only a participant can complete this match.");
  }

  // The caller's own capture-quality summary, recorded BEFORE the settle
  // claim below and deliberately outside it. Both devices call this and
  // only one wins the claim - so writing the report inside would keep
  // whichever player raced faster and silently discard the other, who is
  // quite often the one who actually had the problem.
  //
  // Keyed by uid because each player reports on their OWN camera and mic;
  // there is no single number for a match. Never fatal: a bad report must
  // not stop a battle being settled.
  const cleanQuality = sanitiseQualityReport(quality);
  // The caller's device platform, for the clip renderer's lip-sync correction
  // (functions/clipSync.js). Same outside-the-claim reasoning: both players'
  // platforms are needed, not just the settle winner's.
  const cleanPlatform = require("./clipSync").sanitisePlatform(platform);
  const reports = {};
  if (cleanQuality) reports["captureQuality." + auth.uid] = cleanQuality;
  if (cleanPlatform) reports["devicePlatform." + auth.uid] = cleanPlatform;
  // How the battle engine ended ("dead_air" = three silent passes in a row),
  // per reporting device, for functions/battlePayout.js. Outside the claim
  // for the same reason: whichever device wins, both reports count.
  const cleanEndReason =
      require("./battlePayout").sanitiseEndReason(data?.endReason);
  if (cleanEndReason) reports["endReasons." + auth.uid] = cleanEndReason;
  if (Object.keys(reports).length) {
    await matchRef.update(reports)
        .catch((e) => console.error("quality report failed:", e.message));
  }

  // Per-round time windows in the recorded clip, sent by the HOST device
  // (the only one that drives the turn timer). Each is [startMs, endMs]
  // measured from when recording started, i.e. offsets into the final
  // clip. They let the Best Rounds board play ONLY the voted-best round
  // instead of the whole battle. Written before the settle and OUTSIDE it,
  // like captureQuality: only the host sends them so there is no race, but
  // keeping it independent means a host that loses the settle race still
  // records them. Never fatal - a bad report must not stop a settle.
  // THE CLIP STRIP's clock (functions/clipStrip.js): the host's log of every
  // turn change, moved onto the server clock here. Same outside-the-claim,
  // never-fatal reasoning as above.
  const cleanTurnLog = require("./clipStrip").sanitiseTurnLog(
      data?.turnLog, Date.now(), [match.player1Id, match.player2Id]);
  if (cleanTurnLog) {
    await matchRef.update({turnLog: cleanTurnLog})
        .catch((e) => console.error("turn log failed:", e.message));
  }

  const cleanBoundaries = sanitiseRoundBoundaries(roundBoundaries);
  if (cleanBoundaries) {
    await matchRef.update({roundBoundaries: cleanBoundaries})
        .catch((e) => console.error("round boundaries failed:", e.message));
  }

  // Claim the settle in a TRANSACTION, not a read-then-write. Both
  // clients call this when they reach the verdict, and a plain check
  // let both pass it before either wrote - so both went on to stop the
  // recording. One stop succeeded and one came back with Agora's "not
  // recording" error, and the loser's error overwrote the winner's file
  // list. Found on a real two-device match; the footage was fine but the
  // record of it wasn't.
  // Live visual-moderation ended this match: the caller's client detected a
  // flash on the OTHER player's feed. Record WHO (the non-caller participant)
  // so My Battles can show who was disqualified, and flag the match so the
  // content gate blocks any clip of it. The client can't name an arbitrary
  // person - the server attributes it to the caller's opponent - and it's a
  // no-contest routed to human review via the report the client also files.
  const isViolation = data?.violation === true ||
    (data?.violation && typeof data.violation === "object");

  const claimed = await db.runTransaction(async (tx) => {
    const fresh = await tx.get(matchRef);
    if (fresh.data().status !== "pending") return false;
    const extra = outcome === "abandoned" ? {voteFinalized: true} : {};
    // A PRIVATE friend battle has no judges and no verdict: settle it as
    // done right here so it never enters the vote queue/feed and the
    // finalize sweep never picks it up (winnerId null + private, which My
    // Battles reads as PRIVATE, never as a draw).
    if (fresh.data().private === true) {
      extra.voteFinalized = true;
      extra.winnerId = null;
    }
    if (isViolation) {
      const f = fresh.data();
      const opp = f.player1Id === auth.uid ? f.player2Id : f.player1Id;
      extra.disqualifyReason = "inappropriate-content";
      extra.contentViolation = {
        kind: "visual",
        reason: "nudity",
        reportedUserId: opp || null,
        source: "live",
        detectedLive: true,
        at: new Date(),
      };
    }
    tx.update(matchRef, {
      status: outcome,
      completedAt: FieldValue.serverTimestamp(),
      ...extra,
    });
    return true;
  });

  if (!claimed) {
    const current = (await matchRef.get()).data();
    // The reporting device may have LOST the settle race to the other device,
    // which abandoned the match without the content flag (it doesn't know who
    // flashed - only the reporter's side detected it). Backfill the attribution
    // so My Battles shows who and the content gate blocks any clip. Only the
    // reporting side sends violation:true.
    if (isViolation && !current.contentViolation) {
      const opp = current.player1Id === auth.uid ?
        current.player2Id : current.player1Id;
      await matchRef.set({
        disqualifyReason: "inappropriate-content",
        contentViolation: {
          kind: "visual",
          reason: "nudity",
          reportedUserId: opp || null,
          source: "live",
          detectedLive: true,
          at: new Date(),
        },
      }, {merge: true}).catch((e) =>
        console.error("violation backfill failed:", e.message));
    }
    return {status: current.status, alreadySettled: true};
  }

  // Stop the recording if one is running. Deliberately after the status
  // write, so a slow or failing Agora call can't leave the match stuck
  // "pending" - the match being settled matters more than the footage.
  // Agora's own maxIdleTime also stops the recording once both players
  // leave, so a failure here costs the file list, not the recording.
  const handle = match.recording;
  if (creds && handle?.resourceId && handle?.sid && handle.status === "recording") {
    const result = await stopRecording(matchId, match.channelName, handle, creds);
    await writeRecordingState(matchId, result.ok ?
      {status: "recorded", files: result.files, stoppedAt: Date.now()} :
      {status: "stop_failed", error: result.error});
  }

  if (outcome === "completed") {
    // DEAD AIR / REPEAT PAIRING (functions/battlePayout.js, 2026-12-17). A
    // ranked/improv battle that ended in silence, or the third+ paying battle
    // between the same two players in 24h, pays no points or XP and does not
    // count for quests, the ranked streak or a referral. Rating is untouched
    // (finalizeMatch applies it as normal). Decided once and stamped on the
    // match, so the later win bonus follows the same answer.
    const {decideBattlePayout} = require("./battlePayout");
    const payout = await decideBattlePayout(matchId, {db});
    const pays = payout.pays !== false;
    if (!pays) console.log(`battle rewards for ${matchId} withheld (${payout.reason})`);

    // Feeds the repeat-opponent cooldown on the next queue entry, and -
    // for exhibition matches - the counter that unlocks Ranked. Counted
    // on completion rather than on pairing so abandoning a match cannot
    // be used to speed-run the unlock.
    const now = Date.now();
    // A referral pays on ACTIVATION, and this is the moment it happens -
    // the referred player has now finished a real battle against a real
    // opponent, which is the bar that makes throwaway accounts not worth
    // farming. Best-effort: it must never fail the match that earned it.
    if (pays) try {
      const {grantReferralIfEarned} = require("./referral");
      await Promise.all([match.player1Id, match.player2Id]
          .map((uid) => grantReferralIfEarned(uid)));
    } catch (e) {
      console.error(`referral check for ${matchId} failed:`, e.message);
    }

    // Daily quests, from the same completion event the referral uses.
    //
    // A FRIEND BATTLE DOES NOT COUNT, for the same reason it pays no
    // participation points: you choose your own opponent, so it would be
    // trivially arrangeable. The daily cap bounds the damage, but a quest
    // exists to pull people into the real loop - the shared queue and,
    // above all, judging - and clearing it against a friend by
    // appointment does none of that.
    if (match.mode !== "friend" && pays) try {
      const {recordQuestEvent} = require("./quests");
      await Promise.all([match.player1Id, match.player2Id]
          .map((uid) => recordQuestEvent(uid, "matches", {sourceId: matchId})));
    } catch (e) {
      console.error(`quest match event for ${matchId} failed:`, e.message);
    }

    const countsTowardUnlock = match.mode === "exhibition";
    await Promise.all([match.player1Id, match.player2Id].map((uid, i) => {
      const opponent = i === 0 ? match.player2Id : match.player1Id;
      return db.collection("users").doc(uid).update({
        [`recentOpponentIds.${opponent}`]: now,
        ...(countsTowardUnlock ?
          {exhibitionMatchesPlayed: FieldValue.increment(1)} : {}),
      }).catch(() => {});
    }));

    // Points for turning up, doubled inside the prime-time window - a
    // POINTS multiplier only, never rating, which would give high-rated
    // players a reason to sit out the very hour it exists to fill.
    //
    // Awarded on COMPLETION and keyed by match, so the two devices racing
    // to settle the same match cannot both pay out; awardPoints is
    // idempotent per source. Failures are swallowed: points are a reward,
    // never a precondition for finishing a battle.
    //
    // NOT PAID FOR A FRIEND BATTLE. finalizeMatch already withholds the
    // rating change and the win bonus there, for a reason that applies
    // just as much here: you CHOOSE your opponent, and no cooldown stops
    // you choosing the same one all evening, so paying per match is a
    // straight farm between two accounts. What a friend battle pays
    // instead is the clip and the crowd's verdict.
    //
    // This was missed when friend battles were built - the mode skipped
    // the rating and the win bonus but still collected the turn-up
    // award on every single match. The live check could not see it
    // because it wrote `status: completed` straight to Firestore rather
    // than calling this function.
    //
    // RANKED AND TOURNAMENT ONLY, as of the XP ladder (2026-08-25). Career
    // points ARE the XP that drives the visible title, and the decision is
    // that only ranked matches earn XP. Exhibition is casual and stakes-
    // free, so it now pays nothing at all (no XP, no clip currency) rather
    // than paying the participation award it used to; friend was already
    // excluded, for the farm reason above. Tournament stays in because it
    // is genuinely competitive, staked play.
    // IMPROV is included: it feeds the SAME career XP (the decided hybrid -
    // playing it climbs your one title ladder), so it earns the participation
    // award like ranked. It just can't be farmed the way a friend battle can,
    // because improv pairs you with a random stranger, not a chosen buddy.
    if (pays && (match.mode === "ranked" || match.mode === "tournament" ||
        match.mode === "improv")) try {
      const {awardPoints, pointsSettings, awardAmount} = require("./points");
      const rates = await pointsSettings();
      const multiplier = match.eventWindow?.qualified === true ?
        rates.eventWindowMultiplier : 1;
      await Promise.all([match.player1Id, match.player2Id].map((uid) =>
        awardPoints(uid, {
          reason: "match_played",
          sourceId: matchId,
          amount: awardAmount(rates.matchPlayed, {multiplier}),
        })));
    } catch (e) {
      console.error(`match points for ${matchId} failed:`, e.message);
    }
    // The weekly RANKED streak (rankedStreak.js). Ranked only - not
    // tournament or improv. Best-effort, never throws.
    if (match.mode === "ranked" && pays) {
      const {recordRankedForStreak} = require("./rankedStreak");
      await Promise.all([match.player1Id, match.player2Id]
          .map((uid) => recordRankedForStreak(uid)));
    }
  }

  return {status: outcome};
}

/**
 * CLAUDE.md's skip/decline decision allows "2-3 skips per day" - enough of
 * an escape hatch for a genuinely bad pairing, few enough that nobody can
 * cherry-pick easy opponents all evening.
 */
const MAX_SKIPS_PER_DAY = 3;

/** Re-declared here so the pairing comparator can clamp a queue entry's
 * stored bonus without requiring judgeRewards on every sort comparison. */
const {MAX_PRIORITY_MS} = require("./judgeRewards");

/** UTC calendar day, used to reset the daily skip allowance. Deliberately
 * UTC rather than the player's local midnight: it needs to agree between
 * the server and every device, and a per-user timezone isn't stored. The
 * practical effect is that the allowance resets at 5pm Pacific rather than
 * local midnight - fine for V1, worth revisiting if players notice. */
function utcDayKey(nowMs) {
  return new Date(nowMs).toISOString().slice(0, 10);
}

async function loadPendingMatch(auth, matchId) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  if (!matchId) throw new HttpsError("invalid-argument", "matchId is required.");
  const matchRef = getFirestore().collection("matches").doc(matchId);
  const snap = await matchRef.get();
  if (!snap.exists) throw new HttpsError("not-found", "Match not found.");
  const match = snap.data();
  if (auth.uid !== match.player1Id && auth.uid !== match.player2Id) {
    throw new HttpsError("permission-denied", "Not a participant in this match.");
  }
  return {matchRef, match};
}

/**
 * Marks the caller ready during the pre-match bio reveal. Both clients
 * watch the match document, so this is how each learns the other is done
 * reading - the bio reveal ends as soon as both are ready, or when its
 * timer runs out, per CLAUDE.md ("up to 1 minute OR until both players tap
 * ready, whichever comes first").
 *
 * Server-side rather than a direct client write because clients can't
 * write the matches collection at all (firestore.rules), and because
 * readiness has to be attributable - a client shouldn't be able to mark
 * its opponent ready.
 */
async function setMatchReady(auth, data) {
  const {matchRef, match} = await loadPendingMatch(auth, data?.matchId);
  if (match.status !== "pending") {
    return {status: match.status, ready: match.readyPlayerIds ?? []};
  }
  const update = {[`lastSeenAt.${auth.uid}`]: Date.now()};
  // Doubles as a heartbeat so the bio reveal can tell "still reading" from
  // "walked away". Readiness alone cannot do that: with a long reveal
  // someone may legitimately sit there for minutes without tapping ready,
  // and ejecting them would silently collapse the window back to seconds.
  if (data?.ready !== false) {
    update.readyPlayerIds = FieldValue.arrayUnion(auth.uid);
  }
  // A FRIEND player who left and has come back (rejoined from Home) is
  // present again: drop their leave, so the other player leaving later is not
  // read as "both left" while this one is still battling.
  if (match.mode === "friend" && Array.isArray(match.leftPlayerIds) &&
      match.leftPlayerIds.includes(auth.uid)) {
    update.leftPlayerIds = FieldValue.arrayRemove(auth.uid);
  }
  await matchRef.update(update);
  const after = (await matchRef.get()).data();
  return {
    status: "pending",
    ready: after.readyPlayerIds ?? [],
    lastSeenAt: after.lastSeenAt ?? {},
  };
}

/** How long without a heartbeat before an opponent counts as gone.
 * Comfortably more than the client's heartbeat interval, so one dropped
 * call or a slow network never ejects someone who is still there. */
const PRESENCE_STALE_MS = 75 * 1000;

/**
 * Whether the caller is stuck waiting on an opponent who has left.
 *
 * THIS IS WHAT MAKES A LONG BIO REVEAL SAFE. The reveal ends as soon as
 * both players tap Ready, so its maximum only ever matters when one of
 * them does not - which means the real cost of a 10-minute window is ten
 * minutes of being held hostage by somebody who walked away, ending in a
 * no-contest. Bounding that by PRESENCE rather than by the clock lets the
 * window be as long as the developer wants without that cost.
 *
 * Judged on heartbeats, deliberately, NOT on readiness: a player thinking
 * hard about their material for five minutes is using the feature exactly
 * as intended and must never be thrown out for it.
 *
 * Pure, so the rule is testable without Firestore or a clock.
 */
function opponentUnresponsive({match, uid, nowMs, staleMs = PRESENCE_STALE_MS}) {
  if (!match || match.status !== "pending") return false;
  const opponentId = match.player1Id === uid ? match.player2Id :
    match.player2Id === uid ? match.player1Id : null;
  if (!opponentId) return false;
  // Never bail on someone who has already committed - at that point the
  // match is about to start regardless.
  if ((match.readyPlayerIds ?? []).includes(opponentId)) return false;
  const seen = Number(match.lastSeenAt?.[opponentId]);
  // No heartbeat at all yet is not evidence of absence until enough time
  // has passed since PAIRING for one to have arrived. createdAt is a
  // Firestore Timestamp, so it has to be converted - reading it as a
  // number would give NaN, fall through to 0, and silently disable the
  // fallback entirely, meaning a player who never sent a single heartbeat
  // could never be released. Exactly the class of bug that only shows up
  // for the case the feature exists to handle.
  const reference = Number.isFinite(seen) && seen > 0 ?
    seen : toMillis(match.createdAt) ?? 0;
  if (reference <= 0) return false;
  return nowMs - reference > staleMs;
}

/**
 * Leaves a match whose opponent has gone, WITHOUT spending a skip.
 *
 * A skip is for declining someone you were offered; this is for someone
 * who never turned up, and charging the daily allowance for their absence
 * would punish the wrong person. Nobody is forfeited either - failing to
 * arrive at a bio reveal is not the broken promise that an accepted-then-
 * abandoned challenge is.
 */
async function releaseUnresponsiveMatch(auth, data) {
  const {matchRef, match} = await loadPendingMatch(auth, data?.matchId);
  if (match.status !== "pending") {
    return {released: false, reason: "already-settled"};
  }
  if (!opponentUnresponsive({match, uid: auth.uid, nowMs: Date.now()})) {
    throw new HttpsError("failed-precondition",
        "Your opponent is still there.");
  }
  await matchRef.update({
    status: "abandoned",
    voteFinalized: true,
    abandonedReason: "opponent-unresponsive",
    completedAt: FieldValue.serverTimestamp(),
  });
  return {released: true};
}

/**
 * Declines a proposed match after seeing the opponent's bio (CLAUDE.md's
 * skip/decline decision). Spends one of the caller's daily skips, settles
 * the match as abandoned so it never reaches voting or rating, and lets
 * the other player find out via their own listener on the document.
 *
 * The counter lives server-side and is protected in firestore.rules for
 * the same reason rating is: a client that could reset its own
 * skipsUsedToday would have unlimited skips, which defeats the entire
 * point of the limit (cherry-picking easy opponents).
 */
async function skipMatch(auth, data) {
  const {matchRef, match} = await loadPendingMatch(auth, data?.matchId);
  if (match.status !== "pending") {
    throw new HttpsError("failed-precondition", "This match can no longer be skipped.");
  }

  const db = getFirestore();
  const userRef = db.collection("users").doc(auth.uid);
  const now = Date.now();
  const today = utcDayKey(now);

  // Transaction so two rapid skips can't both read the same count and
  // each write count+1, spending only one of the allowance.
  const remaining = await db.runTransaction(async (tx) => {
    const snap = await tx.get(userRef);
    const user = snap.data() ?? {};
    const sameDay = user.skipsResetDate === today;
    const used = sameDay ? (user.skipsUsedToday ?? 0) : 0;
    // Base plus whatever today's judging earned, under one hard
    // ceiling. The ceiling is the point: skips are worth MORE to a
    // rating-manipulator than to an honest player, so an uncapped mint
    // would reintroduce the opponent cherry-picking the cap prevents.
    const {skipAllowance} = require("./judgeRewards");
    const allowed = skipAllowance(user, today, MAX_SKIPS_PER_DAY);
    if (used >= allowed) {
      throw new HttpsError(
          "resource-exhausted",
          `You've used all ${allowed} of today's skips.`,
      );
    }
    tx.update(userRef, {skipsUsedToday: used + 1, skipsResetDate: today});
    return allowed - (used + 1);
  });

  await matchRef.update({
    status: "abandoned",
    // Settled immediately so the hourly rating sweep never reconsiders it,
    // and so neither player takes a result from a match nobody played.
    voteFinalized: true,
    completedAt: FieldValue.serverTimestamp(),
    skippedByUserId: auth.uid,
  });

  return {skipped: true, skipsRemaining: remaining};
}

/** Read-only: how many skips the caller has left today, so the UI can show
 * it before they spend one (and hide the button at zero). */
async function getSkipAllowance(auth) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const snap = await getFirestore().collection("users").doc(auth.uid).get();
  const user = snap.data() ?? {};
  const today = utcDayKey(Date.now());
  const used = user.skipsResetDate === today ? (user.skipsUsedToday ?? 0) : 0;
  // Must agree with the transaction above, or the UI offers a skip the
  // server then refuses - or hides one the player has actually earned.
  const {skipAllowance, earnedSkips} = require("./judgeRewards");
  const max = skipAllowance(user, today, MAX_SKIPS_PER_DAY);
  return {
    remaining: Math.max(0, max - used),
    max,
    // Broken out so the client can say WHERE the extra came from. An
    // allowance that silently grows is a reward nobody knows they got.
    earned: earnedSkips(user, today),
  };
}

module.exports = {
  enterQueue,
  leaveQueue,
  sameSearchDevice,
  pollMatchmaking,
  completeMatch,
  startMatchRecording,
  getActiveMatch,
  leaveMatch,
  applyLeave,
  leaveOutcome,
  friendBattleBothGone,
  FRIEND_BOTH_GONE_STALE_MS,
  sweepAbandonedFriendBattles,
  claimBattleForfeit,
  battleForfeitDecision,
  markBattleStarted,
  BATTLE_FORFEIT_STALE_MS,
  RECORDED_MODES,
  sanitiseRoundBoundaries,
  // Every queue that exists, so the online-count publisher (presence.js)
  // sweeps exactly the same set of modes matchmaking uses rather than
  // keeping its own list that could silently drift out of step.
  MODES,
  setMatchReady,
  releaseUnresponsiveMatch,
  opponentUnresponsive,
  PRESENCE_STALE_MS,
  skipMatch,
  getSkipAllowance,
  utcDayKey,
  MAX_SKIPS_PER_DAY,
  // Exported so judging rewards expire on exactly the same boundary
  // the skip allowance resets on - see judgeRewards.js.
  utcDayKey,
  tierIndexFor,
  // Exported for test/matchmaking.test.js - the pairing rules are the part
  // worth exercising directly, independently of RTDB.
  selectOpponent,
  applyPairing,
  isOnCooldown,
  TIER_OPEN_ALL_MS,
  TIER_WIDEN_MIN_MS,
  TIER_WIDEN_MAX_MS,
  tierBandFor,
  getTierOpenAllMs,
  clampTierOpenAllMs,
  // Self-heal for a desynced queue entry - routes a player back into a live
  // pending match they're already in. See pickRejoinableMatch.
  pickRejoinableMatch,
  REJOIN_MAX_AGE_MS,
  REPEAT_OPPONENT_COOLDOWN_MS,
  STALE_ENTRY_MS,
  earliestQueuedAt,
};
