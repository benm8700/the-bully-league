import { getAdminFirestore } from "./firebaseAdmin";

export interface FeedMatch {
  id: string;
  player1Username: string;
  player2Username: string;
  mode: string;
  voteCount: number;
  createdAtMs: number | null;
  /**
   * Playable clip URL, or null when a match has no published highlight.
   *
   * Only ever set for a clip an admin has reviewed and published - the URL
   * carries a Firebase Storage download token that is issued at publish
   * time and revoked on takedown (see functions/publishHighlight.js), so
   * an unreviewed render has no reachable URL to leak even if one were
   * accidentally surfaced here.
   *
   * The LANDSCAPE rendition is used on the website; the vertical one is
   * for TikTok/Reels/Shorts. Falls back to vertical if a match somehow has
   * only that, so an old render still plays rather than showing nothing.
   */
  videoUrl: string | null;
}

async function resolveUsernames(db: FirebaseFirestore.Firestore, uids: string[]) {
  const unique = Array.from(new Set(uids));
  const usernames = new Map<string, string>();
  await Promise.all(
    unique.map(async (uid) => {
      const snap = await db.collection("users").doc(uid).get();
      usernames.set(uid, (snap.data()?.username as string | undefined) ?? "Unknown");
    }),
  );
  return usernames;
}

function toFeedMatches(
  docs: FirebaseFirestore.QueryDocumentSnapshot[],
  usernames: Map<string, string>,
): FeedMatch[] {
  return docs.map((doc) => {
    const data = doc.data();
    const highlight = data.highlight as
      | { published?: boolean; publicUrls?: Record<string, string> }
      | undefined;
    // Gated on `published` as well as on a URL existing. Belt and braces:
    // the URL is only written at publish time anyway, but a feed that
    // showed video purely because a field was present would be one stray
    // write away from surfacing an unreviewed clip.
    const urls = highlight?.published === true ? highlight.publicUrls : undefined;
    return {
      id: doc.id,
      player1Username: usernames.get(data.player1Id as string) ?? "Unknown",
      player2Username: usernames.get(data.player2Id as string) ?? "Unknown",
      mode: (data.mode as string | undefined) ?? "exhibition",
      voteCount: (data.voteCount as number | undefined) ?? 0,
      createdAtMs: data.createdAt?.toMillis?.() ?? null,
      videoUrl: urls?.landscape ?? urls?.vertical ?? null,
    };
  });
}

const FEED_LIMIT = 20;

/**
 * Friend battles (and "Keep it private" ones) never appear on the public
 * website - CLAUDE.md: friend battles are judged in the app but never posted
 * publicly. Filtered in code after over-fetching, so no extra composite
 * index is needed (2026-12-17).
 */
const FETCH_LIMIT = FEED_LIMIT * 3;
function isPublicFeedMatch(doc: FirebaseFirestore.QueryDocumentSnapshot) {
  const d = doc.data();
  return d.mode !== "friend" && d.private !== true;
}

/**
 * Match documents exist from pairing time onward now (see
 * functions/matchmaking.js), so the collection also holds matches that are
 * still being played and ones that were abandoned mid-way. The public feed
 * must show neither: a "pending" match has no result to browse, and an
 * abandoned one (a crash, or a live content-moderation auto-end) is
 * explicitly not content anyone should be pointed at.
 *
 * Both feeds pair this with an orderBy on a different field, which needs a
 * composite index - see firestore.indexes.json.
 */
const COMPLETED = "completed";

/**
 * "Recent" tab (CLAUDE.md's Discovery/feed decision) - most-recent-first,
 * guarantees every match gets visibility during its 24h vote window even
 * with zero votes yet, avoiding the cold-start trap a trending-only feed
 * would have.
 */
export async function getRecentMatches(): Promise<FeedMatch[]> {
  const db = getAdminFirestore();
  const snap = await db
    .collection("matches")
    .where("status", "==", COMPLETED)
    .orderBy("createdAt", "desc")
    .limit(FETCH_LIMIT)
    .get();
  const docs = snap.docs.filter(isPublicFeedMatch).slice(0, FEED_LIMIT);
  const uids = docs.flatMap((d) => [d.data().player1Id, d.data().player2Id]);
  const usernames = await resolveUsernames(db, uids);
  return toFeedMatches(docs, usernames);
}

/**
 * "Trending" tab - sorted by voteCount, a raw count denormalized onto the
 * match doc by the onVoteCast Cloud Function trigger (functions/
 * voteCount.js) whenever a ballot is cast, so this stays a cheap
 * single-field orderBy instead of counting each match's ballots
 * subcollection on every page load. Matches with no votes yet (voteCount
 * field absent) are excluded by Firestore's orderBy semantics - expected,
 * since the Recent tab is what guarantees a brand-new match's visibility.
 */
export async function getTrendingMatches(): Promise<FeedMatch[]> {
  const db = getAdminFirestore();
  const snap = await db
    .collection("matches")
    .where("status", "==", COMPLETED)
    .orderBy("voteCount", "desc")
    .limit(FETCH_LIMIT)
    .get();
  const docs = snap.docs.filter(isPublicFeedMatch).slice(0, FEED_LIMIT);
  const uids = docs.flatMap((d) => [d.data().player1Id, d.data().player2Id]);
  const usernames = await resolveUsernames(db, uids);
  return toFeedMatches(docs, usernames);
}
