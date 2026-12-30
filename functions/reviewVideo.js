"use strict";

/**
 * MODERATION REVIEW VIDEO (2026-12-29, developer's request).
 *
 * Raw battle footage is ~20 HLS chunks per battle (.ts), per player, which no
 * browser or the Firebase console can play - reviewing a report meant
 * downloading and stitching files by hand. This builds ONE plain mp4 of the
 * battle (both players stacked, sound on, no captions / watermark / trims, so
 * it shows exactly what happened) that the /admin dashboard plays inline.
 *
 * Stored at match_reviews/{matchId}/review.mp4. storage.rules has no rule for
 * that path, so clients are denied; the admin gets a short-lived signed URL.
 * Deleted with the raw footage by the retention sweep.
 */

const fs = require("fs/promises");
const os = require("os");
const path = require("path");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");
const {getStorage} = require("firebase-admin/storage");

const REVIEW_PREFIX = "match_reviews";
const URL_TTL_MS = 2 * 60 * 60 * 1000;

function tsMs(v) {
  if (v == null) return null;
  if (typeof v === "number") return v;
  if (typeof v.toMillis === "function") return v.toMillis();
  return null;
}

/**
 * Seconds into the review video at which a live content flag fired, or null.
 * The review video's zero is the earliest segment's wall-clock start (t0).
 * Pure so it can be tested.
 */
function flagOffsetSec(match, t0Ms) {
  const at = tsMs(match?.contentViolation?.at);
  if (at == null || t0Ms == null) return null;
  const s = (at - t0Ms) / 1000;
  return s >= 0 ? Math.round(s * 10) / 10 : null;
}

async function signedUrl(bucket, objectPath) {
  const [url] = await bucket.file(objectPath).getSignedUrl({
    action: "read",
    expires: Date.now() + URL_TTL_MS,
  });
  return url;
}

/**
 * Returns {url, flagAtSec, reportedPlayer} for a match's review video,
 * building it first if it doesn't exist yet (or if `rebuild`).
 */
async function prepareReviewVideo(matchId, {rebuild = false} = {}) {
  const db = getFirestore();
  const bucket = getStorage().bucket();
  const ref = db.collection("matches").doc(matchId);
  const snap = await ref.get();
  if (!snap.exists) throw new Error("Match not found.");
  const match = snap.data();
  if (match.private === true) throw new Error("Private battle - it was never recorded.");
  if (match.recording?.purged) throw new Error("This battle's footage was already deleted.");
  if (match.mode === "improv" || match.format === "improv") throw new Error("Face-Off review videos aren't supported yet.");

  const reportedUid = match.contentViolation?.reportedUserId ?? null;
  const reportedPlayer = reportedUid === match.player1Id ? "top" :
    reportedUid === match.player2Id ? "bottom" : null;

  const objectPath = `${REVIEW_PREFIX}/${matchId}/review.mp4`;
  const existing = match.review;
  if (!rebuild && existing?.path === objectPath) {
    const [exists] = await bucket.file(objectPath).exists();
    if (exists) {
      return {url: await signedUrl(bucket, objectPath),
        flagAtSec: flagOffsetSec(match, existing.t0Ms), reportedPlayer};
    }
  }

  const {buildTimeline, buildFfmpegArgs, parsePlaylistDurations, RENDITIONS} =
    require("./highlightRender");
  const [objects] = await bucket.getFiles({prefix: `match_recordings/${matchId}/`});
  if (objects.length === 0) throw new Error("No recording found for this battle.");
  const timeline = buildTimeline(objects.map((o) =>
    ({path: o.name, sizeBytes: Number(o.metadata?.size ?? 0)})));
  if (timeline.segments.length === 0) throw new Error("No usable footage in the recording.");

  const workDir = await fs.mkdtemp(path.join(os.tmpdir(), `review-${matchId}-`));
  try {
    await Promise.all(objects.map((o) => bucket.file(o.name)
        .download({destination: path.join(workDir, o.name.split("/").pop())})));
    // Same video-gap handling as the clip renderer, so a dropped camera
    // shows as black at the right time instead of shifting everything.
    for (const uid of timeline.uids) {
      const pl = objects.find((o) => o.name.endsWith(".m3u8") &&
        o.name.includes(`__uid_s_${uid}__uid_e_video`));
      if (!pl) continue;
      const text = await fs.readFile(path.join(workDir, pl.name.split("/").pop()), "utf8")
          .catch(() => "");
      const dur = parsePlaylistDurations(text);
      for (const s of timeline.segments) {
        if (s.uid === uid && s.kind === "video") {
          const d = dur.get(s.path.split("/").pop());
          if (d != null) s.durationMs = d;
        }
      }
    }
    const out = path.join(workDir, "review.mp4");
    const args = buildFfmpegArgs(timeline, workDir, out, {rendition: RENDITIONS.vertical});
    const {runFfmpeg} = require("./highlightRender");
    await runFfmpeg(require("ffmpeg-static"), args);
    await bucket.upload(out, {destination: objectPath, contentType: "video/mp4"});
  } finally {
    await fs.rm(workDir, {recursive: true, force: true}).catch(() => {});
  }

  await ref.set({review: {path: objectPath, t0Ms: timeline.t0,
    preparedAt: FieldValue.serverTimestamp()}}, {merge: true});
  return {url: await signedUrl(bucket, objectPath),
    flagAtSec: flagOffsetSec(match, timeline.t0), reportedPlayer};
}

/**
 * Report trigger: get the review video ready before the admin opens it.
 * A live auto-report lands a few seconds before the recording has stopped
 * and its files are written, so wait (bounded) for the recording to settle.
 * Best-effort - the dashboard button builds it on demand anyway.
 */
async function prepareForReport(report) {
  const matchId = report?.matchId;
  if (!matchId) return;
  const db = getFirestore();
  for (let i = 0; i < 12; i++) {
    const m = (await db.collection("matches").doc(matchId).get()).data();
    if (!m || m.private === true || m.mode === "improv" ||
        m.format === "improv") return;
    const st = m.recording?.status;
    if (st === "recorded" || st === "stop_failed") break;
    if (!st || st === "start_failed" || st === "unconfigured") return;
    await new Promise((r) => setTimeout(r, 15000));
  }
  // Agora uploads the last chunk just after stopping.
  await new Promise((r) => setTimeout(r, 20000));
  try {
    await prepareReviewVideo(matchId, {rebuild: true});
  } catch (e) {
    console.warn("review video not prepared for", matchId, e.message);
  }
}

/**
 * The three buttons on a report in /admin:
 *  - "ok":     false flag / nothing wrong. Report marked reviewed. Footage is
 *              left to the normal 7-day deletion.
 *  - "remove": delete the battle's footage now (raw recording, any rendered
 *              clip, the review video). Report marked actioned.
 *  - "ban":    ban the reported player AND delete the footage.
 * Footage deletion never touches the match record or its result.
 */
async function resolveReport(adminUid, {reportId, decision} = {}) {
  if (!reportId) throw new Error("reportId is required.");
  if (!["ok", "remove", "ban"].includes(decision)) throw new Error("Unknown decision.");
  const db = getFirestore();
  const repRef = db.collection("reports").doc(reportId);
  const rep = (await repRef.get()).data();
  if (!rep) throw new Error("Report not found.");
  const stamp = {by: adminUid, at: FieldValue.serverTimestamp(), decision};

  if (decision === "ban") {
    if (!rep.reportedUserId) throw new Error("This report doesn't name a player.");
    await db.collection("users").doc(rep.reportedUserId).set({
      accountStatus: "banned",
      moderation: {reason: `report ${reportId}`, by: adminUid,
        at: FieldValue.serverTimestamp()},
    }, {merge: true});
  }
  if ((decision === "remove" || decision === "ban") && rep.matchId) {
    const bucket = getStorage().bucket();
    for (const prefix of ["match_recordings", "match_highlights", REVIEW_PREFIX]) {
      await bucket.deleteFiles({prefix: `${prefix}/${rep.matchId}/`, force: true});
    }
    await db.collection("matches").doc(rep.matchId).set({
      recording: {purged: true, purgedAt: FieldValue.serverTimestamp(),
        removedByModerator: true, files: FieldValue.delete()},
      highlight: {purged: true, renditions: FieldValue.delete()},
      review: FieldValue.delete(),
    }, {merge: true});
  }
  const status = decision === "ok" ? "reviewed" : "actioned";
  await repRef.set({status, review: stamp}, {merge: true});
  return {status, decision};
}

module.exports = {prepareReviewVideo, prepareForReport, resolveReport,
  flagOffsetSec, REVIEW_PREFIX};
