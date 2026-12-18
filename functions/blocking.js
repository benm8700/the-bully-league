const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {HttpsError} = require("firebase-functions/v2/https");

/**
 * Blocking a specific person.
 *
 * THIS WAS DECIDED LONG AGO AND NEVER REACHABLE. `blockedUserIds` is
 * honoured by matchmaking (two-way, so a block works from either side)
 * and by the player directory, but nothing in the app ever wrote it - so
 * both systems were enforcing a list that could only ever be empty. A
 * safety control that exists only in the data model protects nobody.
 *
 * CLAUDE.md is explicit that this is a PERSONAL PREFERENCE TOOL, not a
 * moderation action: it is separate from reporting, needs no
 * justification, and carries no consequence for the person blocked. It
 * simply means those two are never paired again and cannot find each
 * other.
 *
 * SILENT BY DESIGN. The blocked person is never told. Announcing it
 * invites exactly the retaliation the block exists to prevent, and every
 * mature platform treats it the same way.
 */

/**
 * WHERE THE LIST LIVES (moved 2026-12-17). It used to sit on users/{uid},
 * which every signed-in member can read - so anyone could see who someone
 * had blocked, breaking "they are never told". It now lives on the
 * server-only userPrivate/{uid} doc (same home as the private phone number,
 * see contactMatch.js), which firestore.rules closes to every client.
 *
 * MIGRATION. Accounts that blocked people before the move still carry the
 * old public `blockedUserIds`. Every reader merges the two (mergeBlocked),
 * so an old block keeps working until it is moved; the move itself happens
 * lazily (migrateBlockList: on setBlocked, getBlockedPlayers and the
 * once-per-app-open finalizePhoneSignup), copying the list into userPrivate
 * and deleting the public field in one transaction. migrateAllBlockLists is
 * the one-off sweep for accounts that never come back.
 */

/**
 * A ceiling on the list, for a mundane reason rather than a policy one:
 * the list is read on every queue entry, challenge, directory search and
 * contact match. An unbounded array would make all of those progressively
 * more expensive.
 *
 * High enough that no honest user will ever notice it.
 */
const MAX_BLOCKED = 200;

/**
 * The new block list, given the current one.
 *
 * Pure, so the rules are testable without Firestore. Idempotent in both
 * directions: blocking someone already blocked, or unblocking someone who
 * was not, is a no-op rather than an error - a retried tap must not fail.
 */
function applyBlock(current, targetUid, blocked, {max = MAX_BLOCKED} = {}) {
  const list = Array.isArray(current) ? current.filter(
      (id) => typeof id === "string" && id) : [];
  const has = list.includes(targetUid);

  if (!blocked) {
    return {list: list.filter((id) => id !== targetUid), changed: has};
  }
  if (has) return {list, changed: false};
  if (list.length >= max) {
    return {list, changed: false, reason: "limit-reached"};
  }
  return {list: [...list, targetUid], changed: true};
}

/**
 * The effective block list: the private copy plus any legacy public copy
 * not yet migrated, deduplicated, junk dropped. PURE.
 */
function mergeBlocked(publicData, privateData) {
  const out = [];
  for (const src of [privateData?.blockedUserIds, publicData?.blockedUserIds]) {
    if (!Array.isArray(src)) continue;
    for (const id of src) {
      if (typeof id === "string" && id && !out.includes(id)) out.push(id);
    }
  }
  return out;
}

/**
 * A user's data with `blockedUserIds` set to the effective (merged) list, so
 * the pure visibility rules elsewhere (challengeProblem, isVisibleTo,
 * visibleMatch, visibleIncoming) keep reading one field. PURE. A missing
 * user stays missing.
 */
function withBlocks(userData, privateData) {
  if (!userData) return userData;
  return {...userData, blockedUserIds: mergeBlocked(userData, privateData)};
}

function privateRef(db, uid) {
  return db.collection("userPrivate").doc(uid);
}

/** One user's effective block list (server use only). */
async function blockedIdsFor(db, uid, userData) {
  const priv = await privateRef(db, uid).get();
  return mergeBlocked(userData, priv.data());
}

/**
 * Many users at once: `users` is [{uid, data}], returns the same data with
 * the effective block list merged in, in order. One getAll, not N reads.
 */
async function withBlocksMany(db, users) {
  if (users.length === 0) return [];
  const privs = await db.getAll(...users.map((u) => privateRef(db, u.uid)));
  return users.map((u, i) => withBlocks(u.data, privs[i].data()));
}

/**
 * Moves any legacy public list into userPrivate and deletes the public
 * field, in one transaction. Returns the effective list either way.
 * Idempotent; a no-op write-wise once migrated.
 */
async function migrateBlockList(db, uid) {
  const userRef = db.collection("users").doc(uid);
  const privRef = privateRef(db, uid);
  return db.runTransaction(async (tx) => {
    const [userSnap, privSnap] = await tx.getAll(userRef, privRef);
    const pub = userSnap.data();
    const list = mergeBlocked(pub, privSnap.data());
    if (userSnap.exists && pub && "blockedUserIds" in pub) {
      tx.set(privRef, {blockedUserIds: list}, {merge: true});
      tx.update(userRef, {blockedUserIds: FieldValue.delete()});
    }
    return list;
  });
}

/** One-off sweep: migrates every account still carrying the public list. */
async function migrateAllBlockLists(db = getFirestore()) {
  const snap = await db.collection("users")
      .where("blockedUserIds", "!=", null).get();
  let moved = 0;
  for (const d of snap.docs) {
    // eslint-disable-next-line no-await-in-loop
    await migrateBlockList(db, d.id);
    moved++;
  }
  return {moved};
}

async function setBlocked(auth, data) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const targetUid = data?.userId;
  const blocked = data?.blocked !== false;
  if (typeof targetUid !== "string" || !targetUid) {
    throw new HttpsError("invalid-argument", "userId is required.");
  }
  if (targetUid === auth.uid) {
    throw new HttpsError("invalid-argument", "You can't block yourself.");
  }

  const db = getFirestore();
  const userRef = db.collection("users").doc(auth.uid);
  const privRef = privateRef(db, auth.uid);

  // A transaction so two rapid taps cannot each read the same list and
  // write conflicting versions of it, which with an array would silently
  // drop one of the changes. Written to the PRIVATE doc; any legacy public
  // copy is merged in and deleted in the same write (lazy migration).
  const result = await db.runTransaction(async (tx) => {
    const [userSnap, privSnap] = await tx.getAll(userRef, privRef);
    const pub = userSnap.data();
    const legacy = !!(userSnap.exists && pub && "blockedUserIds" in pub);
    const outcome = applyBlock(
        mergeBlocked(pub, privSnap.data()), targetUid, blocked);
    if (outcome.changed || legacy) {
      tx.set(privRef, {blockedUserIds: outcome.list}, {merge: true});
    }
    if (legacy) {
      tx.update(userRef, {blockedUserIds: FieldValue.delete()});
    }
    return outcome;
  });

  if (result.reason === "limit-reached") {
    throw new HttpsError("resource-exhausted",
        `You can block up to ${MAX_BLOCKED} people.`,
        {reason: "limit-reached"});
  }
  return {blocked, count: result.list.length};
}

/**
 * The caller's block list, with enough about each person to recognise
 * them - otherwise unblocking means picking from a list of raw ids.
 *
 * Deliberately ignores those people's directory opt-out: this is not
 * discovery, it is showing someone a list they built themselves, and
 * hiding an entry would leave a block they could never undo.
 */
async function getBlockedPlayers(auth) {
  if (!auth) throw new HttpsError("unauthenticated", "Must be signed in.");
  const db = getFirestore();
  // Reads the private list, migrating any legacy public copy on the way.
  const ids = await migrateBlockList(db, auth.uid);
  if (ids.length === 0) return {players: []};

  const docs = await Promise.all(ids.map((id) =>
    db.collection("users").doc(id).get()));
  return {
    players: docs.map((d, i) => ({
      uid: ids[i],
      // A deleted account still has to be unblockable, so a missing
      // document degrades to a placeholder rather than vanishing.
      username: d.exists ? (d.data().username ?? "Unknown") : "Deleted account",
    })),
  };
}

module.exports = {
  setBlocked, getBlockedPlayers, applyBlock, MAX_BLOCKED,
  mergeBlocked, withBlocks, blockedIdsFor, withBlocksMany,
  migrateBlockList, migrateAllBlockLists,
};
