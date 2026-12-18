const assert = require("assert");
const {FieldValue} = require("firebase-admin/firestore");
const {
  applyBlock, MAX_BLOCKED, mergeBlocked, withBlocks, migrateBlockList,
} = require("../blocking");

let passed = 0;
function check(name, fn) {
  fn();
  passed++;
  console.log(`  ok - ${name}`);
}

console.log("blocking");

check("blocking adds someone to the list", () => {
  const r = applyBlock([], "them", true);
  assert.deepStrictEqual(r.list, ["them"]);
  assert.strictEqual(r.changed, true);
});

check("unblocking removes them", () => {
  const r = applyBlock(["them", "other"], "them", false);
  assert.deepStrictEqual(r.list, ["other"]);
  assert.strictEqual(r.changed, true);
});

check("IDEMPOTENT both ways - a retried tap never errors", () => {
  const already = applyBlock(["them"], "them", true);
  assert.deepStrictEqual(already.list, ["them"]);
  assert.strictEqual(already.changed, false);

  const never = applyBlock(["other"], "them", false);
  assert.deepStrictEqual(never.list, ["other"]);
  assert.strictEqual(never.changed, false);
});

check("an existing list is preserved, not replaced", () => {
  const r = applyBlock(["a", "b"], "c", true);
  assert.deepStrictEqual(r.list, ["a", "b", "c"]);
});

check("a missing or malformed list degrades to empty", () => {
  for (const current of [undefined, null, "nope", 7]) {
    const r = applyBlock(current, "them", true);
    assert.deepStrictEqual(r.list, ["them"], `current=${current}`);
  }
});

check("junk entries are dropped rather than carried forward", () => {
  const r = applyBlock(["a", null, "", 42, "b"], "c", true);
  assert.deepStrictEqual(r.list, ["a", "b", "c"]);
});

check("THE CAP holds, and refuses rather than silently dropping", () => {
  // The list lives on the user document, which is read on every
  // entitlement check and queue entry - an unbounded array would make all
  // of those progressively more expensive.
  const full = Array.from({length: MAX_BLOCKED}, (_, i) => `u${i}`);
  const r = applyBlock(full, "one-more", true);
  assert.strictEqual(r.changed, false);
  assert.strictEqual(r.reason, "limit-reached");
  assert.strictEqual(r.list.length, MAX_BLOCKED);
});

check("UNBLOCKING STILL WORKS AT THE CAP", () => {
  // Otherwise a full list would be a trap: unable to add, and if unblock
  // were also refused, unable to ever recover.
  const full = Array.from({length: MAX_BLOCKED}, (_, i) => `u${i}`);
  const r = applyBlock(full, "u0", false);
  assert.strictEqual(r.changed, true);
  assert.strictEqual(r.list.length, MAX_BLOCKED - 1);
});

check("the cap is high enough that no honest user meets it", () => {
  assert.ok(MAX_BLOCKED >= 100, `${MAX_BLOCKED} is too low to be invisible`);
});

check("blocking does not disturb order, so the list stays stable", () => {
  const r = applyBlock(["a", "b"], "c", true);
  assert.strictEqual(r.list.indexOf("a"), 0);
  assert.strictEqual(r.list.indexOf("b"), 1);
});

// --- Private storage (2026-12-17): the list moved off the public profile.

check("mergeBlocked: private list + legacy public list, deduped", () => {
  assert.deepStrictEqual(
      mergeBlocked({blockedUserIds: ["b", "c"]}, {blockedUserIds: ["a", "b"]}),
      ["a", "b", "c"]);
});

check("mergeBlocked: either side missing or malformed is fine", () => {
  assert.deepStrictEqual(mergeBlocked(undefined, undefined), []);
  assert.deepStrictEqual(mergeBlocked({blockedUserIds: "x"}, null), []);
  assert.deepStrictEqual(mergeBlocked({}, {blockedUserIds: ["a"]}), ["a"]);
  assert.deepStrictEqual(mergeBlocked({blockedUserIds: ["a"]}, {}), ["a"]);
  assert.deepStrictEqual(
      mergeBlocked({blockedUserIds: [null, "", 3, "a"]}, {}), ["a"]);
});

check("withBlocks: sets the effective list, keeps other fields", () => {
  const u = withBlocks({username: "X", blockedUserIds: ["old"]},
      {blockedUserIds: ["new"]});
  assert.strictEqual(u.username, "X");
  assert.deepStrictEqual(u.blockedUserIds, ["new", "old"]);
});

check("withBlocks: a missing user stays missing", () => {
  assert.strictEqual(withBlocks(null, {blockedUserIds: ["a"]}), null);
  assert.strictEqual(withBlocks(undefined, null), undefined);
});

/** Minimal in-memory Firestore: enough for migrateBlockList. */
function fakeDb(docs) {
  const ref = (path) => ({path});
  const snap = (path) => ({
    exists: docs[path] !== undefined,
    data: () => (docs[path] === undefined ? undefined : {...docs[path]}),
  });
  const writes = [];
  return {
    docs, writes,
    collection: (c) => ({doc: (id) => ref(`${c}/${id}`)}),
    runTransaction: async (fn) => fn({
      getAll: async (...refs) => refs.map((r) => snap(r.path)),
      set: (r, data) => {
        writes.push(["set", r.path]);
        docs[r.path] = {...(docs[r.path] ?? {}), ...data};
      },
      update: (r, data) => {
        writes.push(["update", r.path]);
        const next = {...docs[r.path]};
        for (const [k, v] of Object.entries(data)) {
          if (FieldValue.delete().isEqual(v)) delete next[k];
          else next[k] = v;
        }
        docs[r.path] = next;
      },
    }),
  };
}

(async () => {
  const legacy = fakeDb({
    "users/me": {username: "Me", blockedUserIds: ["a", "b"]},
    "userPrivate/me": {phoneNumber: "+15555550100", blockedUserIds: ["c"]},
  });
  const list = await migrateBlockList(legacy, "me");
  assert.deepStrictEqual(list, ["c", "a", "b"]);
  assert.ok(!("blockedUserIds" in legacy.docs["users/me"]),
      "the public copy is deleted");
  assert.strictEqual(legacy.docs["users/me"].username, "Me");
  assert.deepStrictEqual(legacy.docs["userPrivate/me"].blockedUserIds,
      ["c", "a", "b"]);
  assert.strictEqual(legacy.docs["userPrivate/me"].phoneNumber,
      "+15555550100", "the private number survives the merge");
  passed++;
  console.log("  ok - migrateBlockList moves the public list and deletes it");

  const writesBefore = legacy.writes.length;
  assert.deepStrictEqual(await migrateBlockList(legacy, "me"), ["c", "a", "b"]);
  assert.strictEqual(legacy.writes.length, writesBefore);
  passed++;
  console.log("  ok - migrateBlockList is idempotent (no writes once moved)");

  const fresh = fakeDb({"users/new": {username: "N"}});
  assert.deepStrictEqual(await migrateBlockList(fresh, "new"), []);
  assert.strictEqual(fresh.writes.length, 0);
  passed++;
  console.log("  ok - an account that never blocked anyone writes nothing");

  console.log(`\n${passed} checks passed.`);
})().catch((e) => {
  console.error(e);
  process.exit(1);
});
