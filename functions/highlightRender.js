const os = require("os");
const path = require("path");
const fs = require("fs/promises");
const fssync = require("fs");
const {spawn} = require("child_process");
const {getStorage} = require("firebase-admin/storage");
const {getFirestore, FieldValue} = require("firebase-admin/firestore");

/**
 * Renders a watchable clip from a match's raw per-player recordings
 * (CLAUDE.md's Auto-Editing for Highlights, first pass).
 *
 * Recording captures each player's stream separately and in HLS only (see
 * functions/cloudRecording.js), which means nothing coming out of the
 * recorder is directly watchable or postable. This module is what turns
 * those raw tracks into a single vertical video - which is also what the
 * human review gate needs, since a reviewer can't sensibly approve two
 * unsynchronised HLS playlists.
 *
 * SCOPE OF THIS PASS: composite, align, and mux. Silence trimming,
 * burned-in captions, branded intro/outro and music are all still to come
 * - they are separate passes over the same source and are deliberately not
 * bundled in here.
 *
 * THE HARD PART IS TIME ALIGNMENT, not compositing. Each player's mic is
 * muted during their opponent's turn, so their audio track only covers the
 * stretches where they were unmuted - measured on a real match, 119s of
 * video against 89s and 75s of audio. The two players' tracks also start
 * at slightly different moments. Feeding the audio playlists straight to
 * ffmpeg would concatenate the segments end to end, silently collapsing
 * those gaps and sliding every later line out of sync with the picture.
 *
 * So every segment is placed at its own absolute position instead. Agora
 * embeds a millisecond timestamp in each segment's filename, which is the
 * authoritative source for that - more reliable than playlist arithmetic,
 * which accumulates rounding error across segments.
 */

/**
 * The two shapes a match is rendered into, from one recording.
 *
 * This is the payoff of recording each player separately: the same source
 * serves both without re-recording, and a third shape could be added later
 * without touching any footage.
 *
 * VERTICAL is for TikTok/Reels/Shorts, stacked, because side-by-side in a
 * 9:16 frame gives each player a 540x1920 sliver.
 *
 * LANDSCAPE is for the website, side-by-side, where that arrangement is
 * genuinely good - two portrait sources sit naturally next to each other
 * in a 16:9 frame, and it crops each player less than the vertical stack
 * does (about 37% of height rather than 50%).
 */
const RENDITIONS = {
  vertical: {
    canvas: {width: 1080, height: 1920},
    tile: {width: 1080, height: 960},
    stackFilter: "vstack",
    fileName: "vertical.mp4",
  },
  landscape: {
    canvas: {width: 1920, height: 1080},
    tile: {width: 960, height: 1080},
    stackFilter: "hstack",
    fileName: "landscape.mp4",
  },
};

/** Kept for callers and tests that just want the vertical shape. */
const CANVAS = RENDITIONS.vertical.canvas;
const TILE = RENDITIONS.vertical.tile;
const OUTPUT_FPS = 30;

/**
 * The burned-in brand watermark: the home-page logo (the wordmark), overlaid
 * small in the BOTTOM-RIGHT of every clip.
 *
 * An image OVERLAY of the real logo rather than the old ASS "THE BULLY LEAGUE"
 * text, which read as clunky. `overlay` is a core ffmpeg filter and needs no
 * font, so it carries none of the drawtext font-availability worry.
 *
 * BOTTOM-RIGHT (developer's call, 2026-09-22 - "looks better there"). The
 * in-app reaction strip sits full-width along the bottom-left/centre, so the
 * bottom-right is the clearest corner for the mark in the judge feed.
 * Sized as a fraction of canvas WIDTH so it stays proportionate in both the
 * 1080-wide vertical cut and the 1920-wide landscape one. Slightly transparent
 * so it reads as a mark, not an obstruction. Bundled with the function so it
 * ships to the Cloud Functions runtime.
 *
 * THE RIGHT MARGIN IS LARGE ON PURPOSE. The in-app clip player cover-fits the
 * 9:16 clip to a taller phone screen, which crops roughly 9-12% off EACH side
 * - enough to slice the edge off a 3%-inset watermark (the "you can't see the
 * T" report). So the X inset clears that crop band, while the Y inset stays
 * small so it hugs the bottom rather than riding up into frame.
 */
// The pink neon CROWN (cut from the app icon) stacked above the wordmark
// (developer's pick "1C", 2026-11-09: "slams the branding right there in your
// face"). The PNG is the wordmark's own width, so WIDTH_RATIO keeps the words
// the same size and the crown adds height above them. The plain wordmark is
// still at assets/watermark.png if this is ever reverted.
const WATERMARK_LOGO_PATH =
  path.join(__dirname, "assets", "watermark_crown.png");
// 0.17 -> 0.25 (developer, 2026-11-08: watching a finished clip they said it
// "is not watermarked" - it was, but too small to register). Every shared
// clip is free advertising, so the mark has to be noticed.
const WATERMARK_LOGO_WIDTH_RATIO = 0.25;
// Tightened toward the corner again (developer's call, 2026-10-20 - wants it
// hugging the bottom-right). Still a small inset, not flush: the posted clip -
// the watermark's real job - reads as a clean corner mark, and the inset plus
// the logo PNG's own right-edge padding keeps most of the wordmark inside the
// in-app feed's ~9-12% side-crop. Prioritises the posted/downloaded clip (no
// crop) over the in-app feed look, per the developer.
// 0.05 -> 0.12 (developer, 2026-11-15: in the Judge feed the logo was cut
// off at "THE BULLY LEAGU"). The in-app player cover-fits the 9:16 clip to a
// taller phone, cropping ~9-10% off each side on a 9:20 screen, so a 5%
// inset put the logo's right end inside the crop. 12% clears it with room
// to spare; the posted clip's mark sits a little further from the corner.
const WATERMARK_LOGO_MARGIN_X_RATIO = 0.12;
const WATERMARK_LOGO_MARGIN_Y_RATIO = 0.02;
// TOP-RIGHT now (developer's call, 2026-11-08), replacing bottom-right: on
// TikTok / Reels / Shorts the platform's like-comment-share column and the
// caption/username block cover the BOTTOM-RIGHT, so the mark was hidden
// exactly where clips get watched. The top inset is a fraction of canvas
// HEIGHT, deep enough to clear the platforms' top bar (For You / Following,
// Reels header) on a 9:16 post.
// 0.07 -> 0.03 with the crown (developer, 2026-11-09: "a little bit
// higher"). The inset now measures to the TOP OF THE CROWN, so the words sit
// lower than this. Watch posted clips: TikTok's top bar (For You / search)
// can overlap a mark this high.
const WATERMARK_LOGO_TOP_RATIO = 0.03;
const WATERMARK_LOGO_ALPHA = 0.9;

/**
 * AUDIO LEVELLING (developer, 2026-11-09: "the audio is extremely faint" -
 * the iPhone's own mic track came in ~12 dB quieter one battle than the
 * last, and the renderer passed it through untouched). dynaudnorm evens out
 * speech frame by frame, so a player far from their phone and one close to
 * it end up at similar loudness, and a quiet battle comes up to a normal
 * phone-video level. The gain is capped (m=12, about +21 dB) so dead air is
 * not pumped into hiss, and alimiter stops any boosted shout from clipping.
 */
const AUDIO_LEVELLER = "dynaudnorm=f=200:g=11:p=0.9:m=12,alimiter=limit=0.95";
// Resolved once at load. If the asset ever fails to deploy, this is null and
// renders proceed WITHOUT a watermark rather than failing outright - a missing
// ffmpeg `-i` input would otherwise break every single render.
//
// SWITCHED OFF 2026-11-15 (developer: "remove the watermark"). The corner
// logo is being replaced by the watcher strip (clock + logo + round) burned
// into the seam between the two videos. The overlay code below is kept so
// turning it back on is this one flag.
const WATERMARK_ENABLED = false;
// The same crown + wordmark, placed in the CENTRE of the clip strip instead.
const STRIP_LOGO = fssync.existsSync(WATERMARK_LOGO_PATH) ?
  WATERMARK_LOGO_PATH : null;
const WATERMARK_LOGO = WATERMARK_ENABLED &&
  fssync.existsSync(WATERMARK_LOGO_PATH) ? WATERMARK_LOGO_PATH : null;

/**
 * REACTION-CAM PiP (Layer A of the tournament notable-panelist feature). A
 * celebrity or the founder reacts to the roast on their own camera, recorded as
 * an extra publisher in the battle channel; the render overlays it as a small
 * corner box over the stacked performance so the reaction rides along with the
 * joke. Volunteer judges are never recorded for clips - only "notable" seats -
 * so in practice this is 1-2 cams. Sizing is PROVISIONAL and tunable: width as
 * a fraction of canvas width, a square-ish margin, and a gap when two cams
 * stack down the right edge. See the reaction-cam design note (build-later:
 * the LIVE capture that produces these tracks is not built yet; this is the
 * render side, proven with synthetic footage).
 */
const REACTION_PIP_WIDTH_RATIO = 0.26;
const REACTION_PIP_MARGIN_RATIO = 0.035;
const REACTION_PIP_GAP_RATIO = 0.02;

/** Where rendered clips live. Deliberately a different prefix from the raw
 * `match_recordings/` footage, because the two have different lifetimes:
 * raw footage is purged after 7 days, a published highlight is kept. */
const HIGHLIGHT_PREFIX = "match_highlights";

/**
 * Recovers the absolute start time Agora embedded in a segment filename.
 *
 * Segments are named `..._<uid marker>_<kind>_YYYYMMDDHHMMSSmmm.ts`. Only
 * the deltas between timestamps matter here, so the timezone the recorder
 * used is irrelevant as long as it's consistent - which it is, since every
 * segment in a match is written by the same recorder.
 *
 * Returns null for playlists and anything unparseable, so callers can
 * filter rather than silently mis-place a track at epoch zero.
 */
function parseSegmentTimeMs(fileName) {
  const match = fileName.match(/_(\d{17})\.ts$/);
  if (!match) return null;
  const s = match[1];
  const parts = [
    s.slice(0, 4), s.slice(4, 6), s.slice(6, 8),
    s.slice(8, 10), s.slice(10, 12), s.slice(12, 14), s.slice(14, 17),
  ].map(Number);
  const ms = Date.UTC(parts[0], parts[1] - 1, parts[2], parts[3], parts[4], parts[5], parts[6]);
  return Number.isFinite(ms) ? ms : null;
}

/** Which player and which track a recorded file belongs to. */
function classifyFile(filePath) {
  const name = filePath.split("/").pop() ?? "";
  const uid = name.match(/__uid_s_(\d+)__uid_e/)?.[1] ?? null;
  const kind = name.includes("_audio") ? "audio" : name.includes("_video") ? "video" : null;
  return {name, uid, kind, isPlaylist: name.endsWith(".m3u8")};
}

/**
 * Segments smaller than this are treated as truncated tails and dropped.
 *
 * Stopping a recording can leave a final fragment holding a few
 * milliseconds of data. Seen on a real match: a 0.04-second trailing
 * audio segment that ffmpeg could not even demux ("Could not find codec
 * parameters ... unspecified frame size"), which aborted the entire
 * render. One unusable scrap must not cost the whole clip, and a fragment
 * this small carries nothing worth keeping.
 */
const MIN_SEGMENT_BYTES = 8 * 1024;

/**
 * Total seconds an HLS playlist covers, summed from its #EXTINF lines.
 *
 * Pure, and the cheapest correct source of a clip's duration: the
 * playlists are already downloaded, so this needs no probe, no second
 * decode and no extra dependency. Guessing the duration instead would
 * be worse than useless here - it is what decides whether trailing dead
 * air exists at all, and what the bail-out guard measures against.
 */
function sumExtinfSeconds(playlistText) {
  let total = 0;
  for (const line of String(playlistText ?? "").split(/\r?\n/)) {
    const m = line.match(/^#EXTINF:\s*([0-9.]+)/);
    if (!m) continue;
    const n = Number(m[1]);
    if (Number.isFinite(n) && n > 0) total += n;
  }
  return total;
}

/**
 * Maps each segment's basename to its duration (ms) from an HLS playlist's
 * #EXTINF lines. Used to detect GAPS in a player's video track: a gap means
 * the next segment starts later than the previous one ended, so the stream
 * dropped out (disconnect / backgrounded / screen-locked). Returns a Map so a
 * caller can look up a segment it actually has.
 */
function parsePlaylistDurations(playlistText) {
  const out = new Map();
  let pending = null;
  for (const line of String(playlistText ?? "").split(/\r?\n/)) {
    const m = line.match(/^#EXTINF:\s*([0-9.]+)/);
    if (m) {
      const n = Number(m[1]);
      pending = Number.isFinite(n) ? n : null;
      continue;
    }
    const uri = line.trim();
    if (pending != null && uri && !uri.startsWith("#")) {
      out.set(uri.split("/").pop(), Math.round(pending * 1000));
      pending = null;
    }
  }
  return out;
}

// A hole larger than this between two consecutive video segments is treated as
// a real dropout to be filled with black, not segment-boundary jitter.
const VIDEO_GAP_THRESHOLD_MS = 500;

/**
 * Turns a flat list of recorded files into a time-aligned plan.
 *
 * `t0` is the earliest moment any track started; every offset below is
 * relative to it, so the rendered clip begins the instant the first
 * player's stream did rather than at some arbitrary zero.
 *
 * Accepts either bare paths or `{path, sizeBytes}` objects - sizes are
 * what allow truncated fragments to be filtered out, so callers that have
 * them should pass them.
 */
function buildTimeline(files, {audioLeadMsByUid = {}} = {}) {
  const segments = [];
  const dropped = [];
  for (const entry of files) {
    const p = typeof entry === "string" ? entry : entry.path;
    const sizeBytes = typeof entry === "string" ? null : entry.sizeBytes;
    const {name, uid, kind, isPlaylist} = classifyFile(p);
    if (isPlaylist || !uid || !kind) continue;
    const startMs = parseSegmentTimeMs(name);
    if (startMs === null) continue;
    if (sizeBytes !== null && sizeBytes < MIN_SEGMENT_BYTES) {
      dropped.push({path: p, sizeBytes});
      continue;
    }
    // Lip-sync: a device whose audio lands late (iPhone, see clipSync.js)
    // has its audio placed earlier on the shared timeline.
    const lead = kind === "audio" ? Number(audioLeadMsByUid[uid]) || 0 : 0;
    segments.push({path: p, uid, kind, startMs: startMs - lead});
  }

  if (segments.length === 0) return {t0: null, uids: [], segments: [], dropped};

  const t0 = Math.min(...segments.map((s) => s.startMs));
  for (const s of segments) s.offsetMs = s.startMs - t0;
  segments.sort((a, b) => a.offsetMs - b.offsetMs || a.uid.localeCompare(b.uid));

  // Sorted so the layout is stable: player 1 always renders on top,
  // regardless of who happened to start publishing first.
  const uids = [...new Set(segments.map((s) => s.uid))].sort();
  return {t0, uids, segments, dropped};
}

/**
 * Builds the ffmpeg invocation for a stacked vertical render.
 *
 * Each player's video is scaled to fill its half and cropped rather than
 * letterboxed: a tile is 1080x960, wider than tall, while phones publish
 * portrait, so fitting would pillarbox each player into a narrow strip.
 * Cropping keeps the middle of the frame, which is where the pre-match
 * oval guide trains players to put their face.
 *
 * `tpad` prepends black to a video that started late, and `adelay` pushes
 * each audio segment to its own offset. Together those are what keep
 * picture and sound aligned across the muted stretches.
 */
function buildFfmpegArgs(timeline, localDir, outputPath, options = {}) {
  const rendition = options.rendition ?? RENDITIONS.vertical;
  const canvas = rendition.canvas;
  const tile = rendition.tile;
  const blurUids = options.blurUids ?? [];
  // Uids that are reaction cams (notable panelists), not battlers. These are
  // built as time-aligned tracks like a player's, then overlaid as a corner
  // PiP instead of being stacked, and their audio is dropped (mic muted).
  const reactionUids = (options.reactionUids ?? []).map(String);
  const reactionLabels = [];
  const {uids, segments} = timeline;
  const inputs = [];
  const filters = [];
  const videoLabels = [];
  const audioLabels = [];
  // Counted separately from `inputs.length`, which advances by two per
  // input because it holds the "-i" flag as well as the path. Using the
  // array length gave every filter an index of 0, 2, 4... and ffmpeg
  // rejected the graph with "Stream specifier ':v' matches no streams".
  let inputIndex = 0;

  for (const uid of uids) {
    const videoSegs = segments.filter((s) => s.uid === uid && s.kind === "video");
    if (videoSegs.length === 0) continue;
    // Agora chunks each player's CONTINUOUS video into several ~30-40s .ts
    // segments (ordinary HLS segmentation), so any match longer than one
    // chunk has multiple video segments even with no reconnect. They are
    // contiguous - each starts exactly when the previous ends, and only the
    // AUDIO playlist carries DISCONTINUITY markers (for the muted turns) -
    // so they are concatenated in chronological order. Rendering only the
    // first segment (the old behaviour) dropped every player's footage after
    // ~30s. `segments` is already sorted by offset, so videoSegs is in order.
    //
    // Each segment is scaled/cropped/fps'd to the tile BEFORE concat so the
    // concat inputs are uniform; tpad then positions the whole track at the
    // first segment's offset, which aligns with the audio (both measured
    // from the same t0).
    // Build the track in order, inserting a black clip wherever the stream
    // dropped out (a GAP). Video was previously assumed contiguous, but a
    // player can lose their camera mid-match (disconnect / backgrounded /
    // screen locked); without filling the hole, everything after it plays
    // early and their picture drifts out of sync - visible as both players
    // appearing to talk at once. `durationMs` comes from the playlist; without
    // it, we fall back to the old contiguous concat. format=yuv420p on both the
    // segments and the black keeps the concat inputs uniform.
    const parts = [];
    for (let i = 0; i < videoSegs.length; i++) {
      const seg = videoSegs[i];
      if (i > 0 && videoSegs[i - 1].durationMs != null) {
        const prev = videoSegs[i - 1];
        const gapMs = seg.offsetMs - (prev.offsetMs + prev.durationMs);
        if (gapMs > VIDEO_GAP_THRESHOLD_MS) {
          const glabel = `[gap${uid}_${i}]`;
          filters.push(
              `color=c=black:s=${tile.width}x${tile.height}:r=${OUTPUT_FPS}:` +
            `d=${(gapMs / 1000).toFixed(3)},format=yuv420p,setsar=1${glabel}`,
          );
          parts.push(glabel);
        }
      }
      const index = inputIndex++;
      inputs.push("-i", path.join(localDir, seg.path.split("/").pop()));
      filters.push(
          `[${index}:v]scale=${tile.width}:${tile.height}:force_original_aspect_ratio=increase,` +
        `crop=${tile.width}:${tile.height},setsar=1,fps=${OUTPUT_FPS},format=yuv420p[vp${uid}_${index}]`,
      );
      parts.push(`[vp${uid}_${index}]`);
    }
    const pad = (videoSegs[0].offsetMs / 1000).toFixed(3);
    if (parts.length === 1) {
      filters.push(`${parts[0]}tpad=start_duration=${pad}:color=black[v${uid}]`);
    } else {
      filters.push(`${parts.join("")}concat=n=${parts.length}:v=1:a=0[vc${uid}]`);
      filters.push(`[vc${uid}]tpad=start_duration=${pad}:color=black[v${uid}]`);
    }
    // MARKETING-CONSENT BLUR: a player who opted to "blur me" (keep the clip
    // alive for their opponent, hide their own face) gets their WHOLE panel
    // heavily blurred - no face detection needed because each player is their
    // own panel. Their audio is untouched, so the exchange still plays. Only
    // applied to the marketing/post render, never the in-app judging clip.
    let trackLabel = `[v${uid}]`;
    if (blurUids.includes(uid)) {
      filters.push(`[v${uid}]boxblur=30:2[vb${uid}]`);
      trackLabel = `[vb${uid}]`;
    }
    // A reaction-cam panelist is NOT stacked - set it aside here and overlay
    // it as a PiP after the main composite is built (see the reaction block
    // below), so the celebrity/founder reaction rides in the corner.
    if (reactionUids.includes(uid)) {
      reactionLabels.push(trackLabel);
    } else {
      videoLabels.push(trackLabel);
    }
  }

  // Reaction cams never contribute audio: their mic is muted during the battle,
  // and even if it weren't we would not want a panelist's voice over the roast.
  for (const seg of segments.filter((s) =>
    s.kind === "audio" && !reactionUids.includes(s.uid))) {
    const index = inputIndex++;
    inputs.push("-i", path.join(localDir, seg.path.split("/").pop()));
    const delay = Math.round(seg.offsetMs);
    filters.push(`[${index}:a]adelay=${delay}|${delay}[a${index}]`);
    audioLabels.push(`[a${index}]`);
  }

  if (videoLabels.length === 0) throw new Error("no video track to render");

  // A single player (the opponent never published) still renders, just
  // filling the frame alone rather than stacking.
  // Captions are burned on AFTER stacking, so one subtitle track spans the
  // whole frame rather than being scaled differently inside each tile.
  // Dead-air cuts sit BETWEEN the stack and the subtitles, which is the
  // only correct place for them. Trimming after the burn-in would cut
  // through already-painted text; trimming before the stack would need
  // the same plan applied per input, and the two players' tracks start
  // at different offsets, so one plan could not fit both.
  //
  // The cues handed in are ALREADY remapped onto the trimmed timeline
  // by the caller - see remapCues - so the burn-in lands correctly on
  // the shortened video.
  // The brand-logo overlay is the LAST video stage, so the rest of the chain
  // ends at [vbeforelogo] and the overlay produces the final [vout].
  // When reaction PiPs exist the main composite ends at [vmain] and the PiP
  // overlays below produce the final [vout]; otherwise the main composite IS
  // [vout]. So a clip with no reaction cams is byte-identical to before.
  const hasReactionPip = reactionLabels.length > 0;
  const mainOut = hasReactionPip ? "[vmain]" : "[vout]";
  const stripAvatars = options.stripAvatars || [];
  const applyLogo = !!(options.stripLogo || options.logoPath ||
    stripAvatars.length);
  const vLast = applyLogo ? "[vbeforelogo]" : mainOut;
  const trim = options.trimFilters ?? null;
  const stacked = trim ? "[vstacked]" :
    options.subtitlePath ? "[vpainted]" : vLast;
  if (videoLabels.length === 1) {
    filters.push(`${videoLabels[0]}scale=${canvas.width}:${canvas.height}:` +
      `force_original_aspect_ratio=increase,crop=${canvas.width}:${canvas.height}${stacked}`);
  } else {
    filters.push(
        `${videoLabels.join("")}${rendition.stackFilter}=inputs=${videoLabels.length}${stacked}`,
    );
  }

  // Emitted here rather than later purely for legibility: filter_complex
  // is a graph wired by labels, so ffmpeg does not care about the order
  // of stages in the string - but anybody reading it does, and a graph
  // whose stages run backwards is one nobody can check by eye.
  if (trim) {
    filters.push(`[vstacked]${trim.video}` +
      `${options.subtitlePath ? "[vpainted]" : vLast}`);
  }

  if (options.subtitlePath) {
    // ffmpeg parses the filter graph as a string, so a Windows path's
    // backslashes and drive colon would be read as escapes and option
    // separators. Normalising to forward slashes and escaping the colon
    // is what makes the same code work locally and on Cloud Functions.
    const escaped = options.subtitlePath
        .replace(/\\/g, "/")
        .replace(/:/g, "\\:")
        .replace(/'/g, "\\'");
    filters.push(`[vpainted]subtitles='${escaped}'${vLast}`);
  }

  // Brand watermark: the home-page logo, small and slightly transparent, in
  // the bottom-left of every clip. Overlaid LAST so it sits above captions.
  if (options.stripLogo || stripAvatars.length) {
    // The clip strip's overlays (clipStrip.js), over what the subtitle pass
    // painted: the logo in the centre, then each player's circle picture
    // on its ring. Chained so the last one produces the final output.
    const stages = [];
    if (options.stripLogo) stages.push({logo: options.stripLogo});
    for (const a of stripAvatars) stages.push({avatar: a});
    let cur = "[vbeforelogo]";
    stages.forEach((st, i) => {
      const out = i === stages.length - 1 ? mainOut : `[vov${i}]`;
      const idx = inputIndex++;
      if (st.logo) {
        inputs.push("-i", st.logo.path);
        filters.push(`[${idx}:v]scale=${st.logo.width}:-1,format=rgba[wm]`);
        filters.push(`${cur}[wm]overlay=(W-w)/2:${st.logo.centreY}-h/2${out}`);
      } else {
        inputs.push("-i", st.avatar.path);
        filters.push(`[${idx}:v]format=rgba[av${i}]`);
        filters.push(`${cur}[av${i}]overlay=${st.avatar.x}:${st.avatar.y}${out}`);
      }
      cur = out;
    });
  } else if (applyLogo) {
    const logoIndex = inputIndex++;
    inputs.push("-i", options.logoPath);
    const logoW = Math.round(canvas.width * WATERMARK_LOGO_WIDTH_RATIO);
    const marginX = Math.round(canvas.width * WATERMARK_LOGO_MARGIN_X_RATIO);
    const marginTop = Math.round(canvas.height * WATERMARK_LOGO_TOP_RATIO);
    const marginY = Math.round(canvas.width * WATERMARK_LOGO_MARGIN_Y_RATIO);
    // TOP-RIGHT: x = frame width - logo width - marginX (marginX clears the
    // in-app side-crop); y = marginTop (clears the platforms' top bar).
    // EXCEPT when reaction-cam PiPs are present - they own the top-right
    // corner (below), so the logo falls back to its old bottom-right spot
    // rather than being buried under a judge's face.
    // `W`/`H` are the main frame, `w`/`h` the scaled logo.
    const logoY = hasReactionPip ? `H-h-${marginY}` : `${marginTop}`;
    filters.push(`[${logoIndex}:v]scale=${logoW}:-1,format=rgba,` +
      `colorchannelmixer=aa=${WATERMARK_LOGO_ALPHA}[wm]`);
    filters.push(`[vbeforelogo][wm]overlay=W-w-${marginX}:${logoY}${mainOut}`);
  }

  // REACTION-CAM PiP overlays - the tournament notable-panelist reactions
  // (celebrity / founder), overlaid LAST so they sit above the watermark and
  // captions. Each reaction track is scaled to a small top-right box with a
  // thin border, stacked downward for a second cam. When dead-air trimming is
  // active the SAME cuts are applied to each reaction track first, so it stays
  // in sync with the trimmed roast.
  if (hasReactionPip) {
    const pipW = Math.round(canvas.width * REACTION_PIP_WIDTH_RATIO);
    const margin = Math.round(canvas.width * REACTION_PIP_MARGIN_RATIO);
    const gap = Math.round(canvas.width * REACTION_PIP_GAP_RATIO);
    let prev = mainOut;
    for (let i = 0; i < reactionLabels.length; i++) {
      const scaled = `[rc${i}]`;
      const trimStep = trim ? `${trim.video},` : "";
      filters.push(`${reactionLabels[i]}${trimStep}scale=${pipW}:-2,setsar=1,` +
        `drawbox=0:0:iw:ih:color=white@0.85:t=4${scaled}`);
      const out = i === reactionLabels.length - 1 ? "[vout]" : `[rcov${i}]`;
      filters.push(`${prev}${scaled}overlay=W-w-${margin}:${margin}+${i}*(h+${gap})${out}`);
      prev = out;
    }
  }

  // normalize=0 because the segments do not overlap - normalising would
  // duck each player's volume by the number of inputs for no reason.
  if (audioLabels.length > 0) {
    // Audio is cut with the SAME intervals as the video. Anything else
    // desynchronises the clip, which is a worse outcome than not
    // trimming at all - a silent mismatch nobody would spot until
    // watching the finished file.
    filters.push(`${audioLabels.join("")}amix=inputs=${audioLabels.length}:` +
      `normalize=0:dropout_transition=0[amixed]`);
    const preLevel = trim ? "[atrimmed]" : "[amixed]";
    if (trim) filters.push(`[amixed]${trim.audio}[atrimmed]`);
    filters.push(`${preLevel}${AUDIO_LEVELLER}[aout]`);
  }

  const args = [
    "-y",
    ...inputs,
    "-filter_complex", filters.join(";"),
    "-map", "[vout]",
    ...(audioLabels.length > 0 ? ["-map", "[aout]"] : []),
    // Pinned: the trim's select/setpts drops the stream's frame rate, and
    // the encoder then fell back to 25fps, dropping one frame in six from a
    // 30fps clip (found 2026-11-19 on the first start-on-round-1 render).
    "-r", String(OUTPUT_FPS),
    "-c:v", "libx264",
    "-preset", "veryfast",
    "-crf", "23",
    "-pix_fmt", "yuv420p",
    "-c:a", "aac",
    "-b:a", "128k",
    // Puts the index at the front so the file starts playing before it has
    // fully downloaded - matters for review in a browser and for upload.
    "-movflags", "+faststart",
    outputPath,
  ];
  return args;
}

/**
 * RIFF OFF (improv) renders are a DIFFERENT shape, and must be.
 *
 * A roast battle is two players taking turns, one muted at a time, so the
 * stacked composite above works - both faces on screen, their lines
 * interleaved. A Riff Off is the opposite: both comedians perform the SAME
 * prompts SIMULTANEOUSLY and BLIND to each other, so stacking them plays two
 * people talking over each other at once - unwatchable and, worse,
 * unjudgeable. The crowd has to see one whole set, then the other, to decide
 * who was funnier.
 *
 * So a Riff Off clip is SEQUENTIAL: player 1's full set (red gel border),
 * a short black beat, then player 2's full set (blue gel border). The gel
 * colours are the exact ones the vote UI, live tally and judges' table use
 * (House.gelRed / House.gelBlue), so the border tells a judge whose set they
 * are watching and maps straight onto the red/blue winner buttons.
 *
 * Each performer's set is built on its OWN timeline (rebased to that
 * performer's first segment), then the sets are concatenated. That reuses
 * the same adelay/tpad alignment the composite uses - a performer's audio
 * is padded to their video length (apad) so the next set starts cleanly
 * rather than inheriting a within-set a/v mismatch.
 */
const GEL_RED = "0xC4485E";
const GEL_BLUE = "0x5E93A8";
const IMPROV_BORDER_COLORS = [GEL_RED, GEL_BLUE];
/** A black beat between the two sets, so "set one done, set two now" reads
 * without a caption. */
const IMPROV_GAP_SECONDS = 0.75;
/** With the Riff Off overlay (riffStrip.js) the beat becomes a ~1.5s card
 * saying who is up next, on the app's dark background. */
const IMPROV_CARD_SECONDS = 1.5;
const IMPROV_CARD_COLOR = "0x0D0B10";
/** Border thickness as a fraction of canvas width, so it is proportionate. */
const IMPROV_BORDER_RATIO = 0.012;

/**
 * Splits a flat recording file list into ONE timeline per performer, each
 * rebased to that performer's own first segment (so every set starts at 0).
 *
 * Pure, like buildTimeline, so the whole Riff Off layout can be exercised
 * without ffmpeg or Storage.
 */
function buildImprovTimelines(files, {audioLeadMsByUid = {}} = {}) {
  const byUid = new Map();
  const dropped = [];
  for (const entry of files) {
    const p = typeof entry === "string" ? entry : entry.path;
    const sizeBytes = typeof entry === "string" ? null : entry.sizeBytes;
    const {name, uid, kind, isPlaylist} = classifyFile(p);
    if (isPlaylist || !uid || !kind) continue;
    const startMs = parseSegmentTimeMs(name);
    if (startMs === null) continue;
    if (sizeBytes !== null && sizeBytes < MIN_SEGMENT_BYTES) {
      dropped.push({path: p, sizeBytes});
      continue;
    }
    if (!byUid.has(uid)) byUid.set(uid, []);
    // Lip-sync, same as buildTimeline (see clipSync.js).
    const lead = kind === "audio" ? Number(audioLeadMsByUid[uid]) || 0 : 0;
    byUid.get(uid).push({path: p, uid, kind, startMs: startMs - lead});
  }

  const performers = [];
  for (const uid of [...byUid.keys()].sort()) {
    const segs = byUid.get(uid);
    const t0 = Math.min(...segs.map((s) => s.startMs));
    for (const s of segs) s.offsetMs = s.startMs - t0;
    segs.sort((a, b) => a.offsetMs - b.offsetMs || a.kind.localeCompare(b.kind));
    // t0 = this set's time zero (Agora UTC ms), for placing the prompt log.
    performers.push({uid, segments: segs, t0});
  }
  return {performers, dropped};
}

/**
 * The total video duration of one performer's set, in ms: where their first
 * video segment starts, plus every segment's length, plus any dropout holes
 * filled with black. Needs per-segment durations (from the playlist); returns
 * null without them, and the caller then skips the audio-length padding.
 */
function improvSetVideoDurationMs(performer) {
  const vids = performer.segments
      .filter((s) => s.kind === "video")
      .sort((a, b) => a.offsetMs - b.offsetMs);
  if (vids.length === 0) return 0;
  if (vids.some((s) => s.durationMs == null)) return null;
  let total = vids[0].offsetMs;
  for (let i = 0; i < vids.length; i++) {
    if (i > 0) {
      const gap = vids[i].offsetMs - (vids[i - 1].offsetMs + vids[i - 1].durationMs);
      if (gap > VIDEO_GAP_THRESHOLD_MS) total += gap;
    }
    total += vids[i].durationMs;
  }
  return total;
}

/**
 * Places each performer's caption cues onto the CONCATENATED Riff Off
 * timeline. Each performer is transcribed on their own rebased timeline, so
 * their cues are 0-based within their set; this shifts set i by the cumulative
 * duration of the earlier sets plus the black beat between each, so P2's
 * captions land over P2's set rather than on top of P1's.
 *
 * Pure, so the offset maths - the whole reason captions were deferred on this
 * cut - can be tested without ffmpeg or transcription.
 *
 * `sets` is in play order: [{durationSec, cues:[{uid,start,end,text}]}].
 */
function mergeImprovCues(sets, gapSeconds) {
  const out = [];
  let offset = 0;
  for (const set of sets) {
    for (const c of set.cues || []) {
      out.push({
        uid: c.uid,
        start: c.start + offset,
        end: c.end + offset,
        text: c.text,
      });
    }
    offset += (Number(set.durationSec) || 0) + gapSeconds;
  }
  return out;
}

/**
 * Builds the ffmpeg invocation for a sequential Riff Off render: each
 * performer's full set, full-frame, in their gel colour, concatenated with a
 * black beat between.
 *
 * Pure (no fs, no spawn) so the filter graph can be asserted in a unit test -
 * the same discipline the composite builder follows, and it matters more here
 * because there is no roast-style footage to eyeball until a real 2-device
 * Riff Off is recorded.
 */
function buildImprovFfmpegArgs(performers, localDir, outputPath, options = {}) {
  const canvas = options.canvas ?? RENDITIONS.vertical.canvas;
  const gapSec = options.gapSeconds ?? IMPROV_GAP_SECONDS;
  const gapColor = options.gapColor ?? "black";
  const border = Math.max(2, Math.round(canvas.width * IMPROV_BORDER_RATIO));
  const blurUids = options.blurUids ?? [];
  const inputs = [];
  const filters = [];
  const concatParts = []; // interleaved [v][a] labels, in play order
  let inputIndex = 0;

  performers.forEach((perf, pi) => {
    const color = IMPROV_BORDER_COLORS[pi % IMPROV_BORDER_COLORS.length];
    const vids = perf.segments
        .filter((s) => s.kind === "video")
        .sort((a, b) => a.offsetMs - b.offsetMs);
    if (vids.length === 0) return;

    // Video: each segment filled to the FULL canvas (not a tile), holes
    // filled with black, concatenated in order, positioned at the set's own
    // first-video offset, then bordered in the performer's gel colour.
    const parts = [];
    for (let i = 0; i < vids.length; i++) {
      const seg = vids[i];
      if (i > 0 && vids[i - 1].durationMs != null) {
        const gapMs = seg.offsetMs - (vids[i - 1].offsetMs + vids[i - 1].durationMs);
        if (gapMs > VIDEO_GAP_THRESHOLD_MS) {
          const glabel = `[igap${pi}_${i}]`;
          filters.push(
              `color=c=black:s=${canvas.width}x${canvas.height}:r=${OUTPUT_FPS}:` +
            `d=${(gapMs / 1000).toFixed(3)},format=yuv420p,setsar=1${glabel}`);
          parts.push(glabel);
        }
      }
      const index = inputIndex++;
      inputs.push("-i", path.join(localDir, seg.path.split("/").pop()));
      filters.push(
          `[${index}:v]scale=${canvas.width}:${canvas.height}:force_original_aspect_ratio=increase,` +
        `crop=${canvas.width}:${canvas.height},setsar=1,fps=${OUTPUT_FPS},format=yuv420p[ivp${pi}_${index}]`);
      parts.push(`[ivp${pi}_${index}]`);
    }
    const pad = (vids[0].offsetMs / 1000).toFixed(3);
    if (parts.length === 1) {
      filters.push(`${parts[0]}tpad=start_duration=${pad}:color=black[ivj${pi}]`);
    } else {
      filters.push(`${parts.join("")}concat=n=${parts.length}:v=1:a=0[ivc${pi}]`);
      filters.push(`[ivc${pi}]tpad=start_duration=${pad}:color=black[ivj${pi}]`);
    }
    // MARKETING-CONSENT BLUR: if this performer opted to blur, blur their whole
    // (full-frame) set - audio untouched - before the gel border so the border
    // stays sharp. Riff Off is sequential, so this blurs their SEGMENT in time
    // rather than a spatial panel; same boxblur strength as the composite.
    let gelSrc = `[ivj${pi}]`;
    if (blurUids.includes(perf.uid)) {
      filters.push(`[ivj${pi}]boxblur=30:2[ivbl${pi}]`);
      gelSrc = `[ivbl${pi}]`;
    }
    // The gel border, drawn INSIDE the frame so it never changes the canvas
    // size (concat needs every segment identical).
    filters.push(`${gelSrc}drawbox=x=0:y=0:w=iw:h=ih:color=${color}@1:t=${border}[iv${pi}]`);

    // Audio: each of the performer's audio segments delayed to its own
    // within-set offset, mixed, then PADDED to the video length so the set's
    // audio and video end together - otherwise the next concatenated set
    // would start with the two streams out of step.
    const auds = perf.segments.filter((s) => s.kind === "audio");
    const setDurMs = improvSetVideoDurationMs(perf);
    const setDurSec = setDurMs != null ? (setDurMs / 1000) : null;
    if (auds.length === 0) {
      // A silent set still has to carry an audio stream, or concat (v=1:a=1)
      // cannot line the sets up.
      const d = setDurSec != null ? setDurSec.toFixed(3) : "0.1";
      filters.push(`anullsrc=channel_layout=stereo:sample_rate=44100,` +
        `atrim=duration=${d},asetpts=PTS-STARTPTS[ia${pi}]`);
    } else {
      const aLabels = [];
      for (const seg of auds) {
        const index = inputIndex++;
        inputs.push("-i", path.join(localDir, seg.path.split("/").pop()));
        const delay = Math.round(seg.offsetMs);
        filters.push(`[${index}:a]adelay=${delay}|${delay}[iad${pi}_${index}]`);
        aLabels.push(`[iad${pi}_${index}]`);
      }
      const mix = `[iam${pi}]`;
      filters.push(`${aLabels.join("")}amix=inputs=${aLabels.length}:` +
        `normalize=0:dropout_transition=0${mix}`);
      // aresample+aformat so every set's audio shares one format for concat;
      // apad to the video length when it is known.
      const padTo = setDurSec != null ? `,apad=whole_dur=${setDurSec.toFixed(3)}` : "";
      filters.push(`${mix}aresample=44100,` +
        `aformat=sample_fmts=fltp:channel_layouts=stereo${padTo}[ia${pi}]`);
    }

    concatParts.push(`[iv${pi}]`, `[ia${pi}]`);
    // A black beat between sets (not after the last).
    if (pi < performers.length - 1 && gapSec > 0) {
      filters.push(`color=c=${gapColor}:s=${canvas.width}x${canvas.height}:r=${OUTPUT_FPS}:` +
        `d=${gapSec},format=yuv420p,setsar=1[ibv${pi}]`);
      filters.push(`anullsrc=channel_layout=stereo:sample_rate=44100,` +
        `atrim=duration=${gapSec},asetpts=PTS-STARTPTS,` +
        `aformat=sample_fmts=fltp:channel_layouts=stereo[iba${pi}]`);
      concatParts.push(`[ibv${pi}]`, `[iba${pi}]`);
    }
  });

  if (concatParts.length === 0) throw new Error("no performer set to render");

  const segCount = concatParts.length / 2;
  // Concat always lands in [ivcat]; the optional subtitles stage and the
  // optional watermark are threaded after it, ending at [vout].
  if (segCount === 1) {
    // Only one performer published anything - rename the single pair rather
    // than concat=n=1, which some ffmpeg builds reject.
    filters.push(`${concatParts[0]}null[ivcat]`);
    filters.push(`${concatParts[1]}anull[iacat]`);
  } else {
    filters.push(`${concatParts.join("")}concat=n=${segCount}:v=1:a=1[ivcat][iacat]`);
  }
  filters.push(`[iacat]${AUDIO_LEVELLER}[aout]`);

  // Burned-in captions (posting-only), BEFORE the watermark so the logo sits
  // above the text. Cues are already placed on the concatenated timeline by
  // the caller (P2's set offset past P1's set + the black beat).
  let vlabel = "[ivcat]";
  if (options.subtitlePath) {
    const escaped = options.subtitlePath
        .replace(/\\/g, "/").replace(/:/g, "\\:").replace(/'/g, "\\'");
    filters.push(`${vlabel}subtitles='${escaped}'[ivsub]`);
    vlabel = "[ivsub]";
  }

  // The Riff Off overlay's images (riffStrip.js): the crown logo inside the
  // top box and each player's circle picture, each shown only in its own
  // time windows.
  const riffImages = [];
  if (options.riffLogo) {
    riffImages.push({path: options.riffLogo.path, x: options.riffLogo.x,
      y: options.riffLogo.y, width: options.riffLogo.width,
      windows: options.riffLogo.windows});
  }
  for (const a of options.riffAvatars || []) {
    riffImages.push({path: a.path, x: a.x, y: a.y, windows: [[a.start, a.end]]});
  }
  riffImages.forEach((img, i) => {
    const idx = inputIndex++;
    inputs.push("-i", img.path);
    const scale = img.width ? `scale=${img.width}:-1,` : "";
    filters.push(`[${idx}:v]${scale}format=rgba[rimg${i}]`);
    const enable = (img.windows || [])
        .map(([a, b]) => `between(t,${Number(a).toFixed(3)},${Number(b).toFixed(3)})`)
        .join("+");
    const out = `[vrimg${i}]`;
    filters.push(`${vlabel}[rimg${i}]overlay=${img.x}:${img.y}` +
      `${enable ? `:enable='${enable}'` : ""}${out}`);
    vlabel = out;
  });

  if (options.logoPath) {
    const logoIndex = inputIndex++;
    inputs.push("-i", options.logoPath);
    const logoW = Math.round(canvas.width * WATERMARK_LOGO_WIDTH_RATIO);
    const marginX = Math.round(canvas.width * WATERMARK_LOGO_MARGIN_X_RATIO);
    // TOP-RIGHT, same as the roast clips (see WATERMARK_LOGO_TOP_RATIO).
    const marginTop = Math.round(canvas.height * WATERMARK_LOGO_TOP_RATIO);
    filters.push(`[${logoIndex}:v]scale=${logoW}:-1,format=rgba,` +
      `colorchannelmixer=aa=${WATERMARK_LOGO_ALPHA}[iwm]`);
    filters.push(`${vlabel}[iwm]overlay=W-w-${marginX}:${marginTop}[vout]`);
  } else {
    filters.push(`${vlabel}null[vout]`);
  }

  return [
    "-y",
    ...inputs,
    "-filter_complex", filters.join(";"),
    "-map", "[vout]",
    "-map", "[aout]",
    "-c:v", "libx264",
    "-preset", "veryfast",
    "-crf", "23",
    "-pix_fmt", "yuv420p",
    "-c:a", "aac",
    "-b:a", "128k",
    "-movflags", "+faststart",
    outputPath,
  ];
}

function runFfmpeg(binary, args) {
  return new Promise((resolve, reject) => {
    const proc = spawn(binary, args);
    let stderr = "";
    // ffmpeg reports everything on stderr, including normal progress -
    // keep only the tail so a failure message survives without logging
    // megabytes of progress lines.
    proc.stderr.on("data", (d) => {
      stderr = (stderr + d.toString()).slice(-4000);
    });
    proc.on("error", reject);
    proc.on("close", (code) => {
      if (code === 0) resolve(stderr);
      else reject(new Error(`ffmpeg exited ${code}: ${stderr.slice(-1500)}`));
    });
  });
}

/**
 * Renders a match's raw recordings into one vertical clip and stores it
 * alongside the match.
 *
 * Rendered on demand rather than automatically for every match: most
 * matches never become highlights, and rendering each one would burn
 * compute on clips nobody will post.
 */
/**
 * Enforces a content-scan trip: the match is disqualified (never renders,
 * delivers, or publishes again - see contentGate.js), any rendered output is
 * destroyed, anyone who paid for a clip is refunded, and a report is filed for
 * human review. reportedUserId is the player whose OWN stream tripped (uid 1 ->
 * player1, uid 2 -> player2), so My Battles can say who was disqualified.
 */
async function enforceContentBlock(db, bucket, matchId, match, scan) {
  const {FieldValue} = require("firebase-admin/firestore");
  const reportedUserId =
    scan.reportedUid === "2" ? match.player2Id : match.player1Id;

  // Refund any paid clip grants FIRST, while they're still on the doc.
  try {
    const {refundClipGrants} = require("./clipGrants");
    await refundClipGrants(matchId, match, null);
  } catch (e) {
    console.error("content-block refund failed:", e.message);
  }

  // Destroy any rendered highlight output (the public/deliverable artifacts).
  try {
    const [objs] = await bucket.getFiles(
        {prefix: `match_highlights/${matchId}/`});
    await Promise.all(objs.map((o) => o.delete().catch(() => {})));
  } catch (_) {
    // best-effort
  }

  // Pull it off the Home "Featured" spotlight too, if it was showcased - a
  // disqualified clip must not linger there (its video is now destroyed, so the
  // card would be dead anyway). Best-effort.
  try {
    await db.collection("featured").doc(matchId).delete();
  } catch (_) {
    // best-effort
  }

  // Flag the match: contentGate.isContentBlocked now blocks every clip path.
  await db.collection("matches").doc(matchId).set({
    status: "disqualified",
    disqualifyReason: "inappropriate-content",
    voteFinalized: true,
    contentViolation: {
      kind: "visual",
      reason: scan.reason || "nudity",
      reportedUserId: reportedUserId || null,
      source: "clip-scan",
      detectedLive: false,
      at: FieldValue.serverTimestamp(),
    },
    highlight: {
      destroyedForContent: true,
      captionRequested: false,
      captioned: false,
      published: false,
      renditions: FieldValue.delete(),
      publicUrls: FieldValue.delete(),
    },
    clipGrants: FieldValue.delete(),
  }, {merge: true});

  // File a report for human review (the raw recording stays until the 7-day
  // retention sweep, so a moderator can see it).
  try {
    await db.collection("reports").add({
      reporterId: "system",
      reportedUserId: reportedUserId || null,
      matchId,
      reason: "inappropriate_content",
      details: "Auto-detected by post-match clip content scan.",
      status: "pending",
      source: "clip-scan",
      createdAt: FieldValue.serverTimestamp(),
    });
  } catch (e) {
    console.error("content-block report failed:", e.message);
  }
}

/**
 * Builds the clip strip for a stacked render, or null when it doesn't apply
 * (a player never published video). Reads the two usernames; everything else
 * comes from the match document (`turnLog`, `mainStageShow`).
 */
async function buildClipStrip(match, db, timeline, opts) {
  const battlers = ["1", "2"].filter((u) => timeline.segments.some(
      (s) => s.uid === u && s.kind === "video"));
  if (battlers.length !== 2 || timeline.t0 == null) return null;
  const p1Id = match.player1Id;
  const p2Id = match.player2Id;
  const [u1, u2] = await Promise.all([p1Id, p2Id].map((id) =>
    id ? db.collection("users").doc(id).get().catch(() => null) : null));
  const nameOf = (snap) => {
    const n = snap?.data?.()?.username;
    return typeof n === "string" && n.trim() ? n.trim() : null;
  };
  const show = match.mainStageShow;
  const mainStage = match.mode === "tournament" ? {
    label: typeof show?.round === "string" ? show.round : null,
    seeds: {1: show?.seeds?.[p1Id] ?? null, 2: show?.seeds?.[p2Id] ?? null},
  } : null;
  // Each player's picture (2026-11-17, replaces the burned-in names): the
  // battle-card selfie, made into a circle PNG once here and overlaid on
  // the strip's ring by ffmpeg. Any failure just means an initials disc.
  const {buildStripAss, STRIP} = require("./clipStrip");
  const hidden = {1: opts.blurUids.includes("1"), 2: opts.blurUids.includes("2")};
  const photoPaths = {1: null, 2: null};
  if (opts.workDir && opts.ffmpegPath) {
    await Promise.all([[1, u1], [2, u2]].map(async ([who, snap]) => {
      if (hidden[who]) return;
      const url = photoUrlOf(snap);
      if (!url) return;
      try {
        photoPaths[who] = await circlePhoto(url, path.join(opts.workDir,
            `avatar_${who}`), STRIP.avatarD, opts.ffmpegPath);
      } catch (e) {
        console.warn(`clip strip: no picture for player ${who}: ${e.message}`);
      }
    }));
  }
  const strip = buildStripAss({
    canvas: opts.canvas,
    durationSec: opts.durationSec,
    t0Ms: timeline.t0,
    log: match.turnLog ?? null,
    p1Id,
    p2Id,
    names: {1: nameOf(u1), 2: nameOf(u2)},
    // A player who asked to be blurred gets no picture either.
    hidden,
    photos: {1: !!photoPaths[1], 2: !!photoPaths[2]},
    mainStage,
    keeps: opts.keeps,
  });
  strip.avatarOverlays = [1, 2]
      .filter((who) => strip.avatars[who] && photoPaths[who])
      .map((who) => ({path: photoPaths[who], x: strip.avatars[who].x,
        y: strip.avatars[who].y}));
  return strip;
}

/** The battle-card selfie (face photo first, then the first profile photo). */
function photoUrlOf(snap) {
  const profile = snap?.data?.()?.profile;
  const face = profile?.facePhotoUrl;
  if (typeof face === "string" && face.startsWith("https://")) return face;
  const first = Array.isArray(profile?.photoUrls) ? profile.photoUrls[0] : null;
  return typeof first === "string" && first.startsWith("https://") ? first : null;
}

/**
 * Downloads a photo and writes a d x d circle-cut PNG (transparent outside
 * the circle), centre-cropped. One frame, so the per-pixel geq is cheap.
 */
async function circlePhoto(url, basePath, d, ffmpegPath) {
  const res = await fetch(url);
  if (!res.ok) throw new Error(`photo download ${res.status}`);
  const buf = Buffer.from(await res.arrayBuffer());
  if (buf.length > 15 * 1024 * 1024) throw new Error("photo too large");
  const src = `${basePath}_src`;
  const out = `${basePath}.png`;
  await fs.writeFile(src, buf);
  const r = d / 2;
  await runFfmpeg(ffmpegPath, ["-y", "-i", src, "-frames:v", "1", "-vf",
    `scale=${d}:${d}:force_original_aspect_ratio=increase,crop=${d}:${d},` +
    `format=rgba,geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)':` +
    `a='if(lte(hypot(X-${r - 0.5},Y-${r - 0.5}),${r}),255,0)'`, out]);
  return out;
}

async function renderMatchHighlight(matchId, {captions = true, blurUids = []} = {}) {
  // A BLUR render is a separate, post-only output: it blurs the opted-out
  // player(s)' panel and is stored under highlight.blurRenditions, never
  // touching the normal renditions (in-app judging) or the publish state.
  const isBlur = blurUids.length > 0;
  const db = getFirestore();
  const bucket = getStorage().bucket();
  const matchRef = db.collection("matches").doc(matchId);
  const snap = await matchRef.get();
  if (!snap.exists) throw new Error("Match not found.");
  if (snap.data()?.private === true) {
    throw new Error("Private battle - never recorded, nothing to render.");
  }

  // Riff Off is a different shape (sequential, not stacked) - see
  // buildImprovFfmpegArgs. Delegated whole rather than branched inline so the
  // composite path below stays untouched.
  if (snap.data()?.mode === "improv" || snap.data()?.format === "improv") {
    return renderImprovHighlight(matchId, matchRef, bucket, {captions, blurUids});
  }

  const [objects] = await bucket.getFiles({prefix: `match_recordings/${matchId}/`});
  if (objects.length === 0) throw new Error("No recording found for this match.");

  const {audioLeadByUid, loadClipSync} = require("./clipSync");
  const audioLeadMsByUid = audioLeadByUid(snap.data(),
      await loadClipSync(db));
  if (Object.keys(audioLeadMsByUid).length) {
    console.log("clip lip-sync audio lead (ms by uid):", matchId,
        JSON.stringify(audioLeadMsByUid));
  }
  const timeline = buildTimeline(
      objects.map((o) => ({path: o.name, sizeBytes: Number(o.metadata?.size ?? 0)})),
      {audioLeadMsByUid},
  );
  if (timeline.segments.length === 0) throw new Error("No usable segments in the recording.");

  // Tournament notable-panelist reaction cams (celebrity / founder) record as
  // EXTRA publishers in the battle channel under their own uids; the two
  // battlers are always uids 1 and 2. So any other uid in a TOURNAMENT
  // recording is a reaction cam, overlaid as a corner PiP rather than stacked.
  // For every other mode - and for every recording that exists today, which
  // only has uids 1 and 2 - this is empty and nothing changes. The LIVE capture
  // that produces these extra tracks is not built yet (Layer C); this is the
  // render side, so a real tournament recording simply has none for now.
  const mode = snap.data()?.mode;
  const reactionUids = mode === "tournament" ?
    timeline.uids.filter((u) => u !== "1" && u !== "2") : [];

  const warnings = [];
  if (timeline.dropped.length > 0) {
    warnings.push(`skipped ${timeline.dropped.length} truncated segment(s) too small to decode`);
  }
  for (const uid of timeline.uids) {
    const videoCount = timeline.segments.filter((s) => s.uid === uid && s.kind === "video").length;
    if (videoCount === 0) warnings.push(`player ${uid} published no video`);
  }

  const workDir = await fs.mkdtemp(path.join(os.tmpdir(), `render-${matchId}-`));
  try {
    // Everything lands in one flat directory so the filenames the
    // playlists reference resolve, and so buildFfmpegArgs can address
    // segments by basename.
    await Promise.all(objects.map((o) =>
      bucket.file(o.name).download({destination: path.join(workDir, o.name.split("/").pop())}),
    ));

    // A player's VIDEO can drop out mid-match (disconnect / app backgrounded /
    // screen locked), leaving a hole between segments. Audio gaps were already
    // handled per-segment, but video gaps were not - the segments were
    // concatenated contiguously, so everything after a hole played early and
    // that player's picture drifted out of sync. Read each video playlist's
    // per-segment durations so buildFfmpegArgs can detect the holes and fill
    // them with black. Best-effort: without durations it falls back to the old
    // contiguous behaviour.
    for (const uid of timeline.uids) {
      const plObj = objects.find((o) => o.name.endsWith(".m3u8") &&
          o.name.includes(`__uid_s_${uid}__uid_e_video`));
      if (!plObj) continue;
      try {
        const text = await fs.readFile(
            path.join(workDir, plObj.name.split("/").pop()), "utf8");
        const durByName = parsePlaylistDurations(text);
        for (const s of timeline.segments) {
          if (s.uid === uid && s.kind === "video") {
            const d = durByName.get(s.path.split("/").pop());
            if (d != null) s.durationMs = d;
          }
        }
      } catch (e) {
        warnings.push(`could not read video playlist for player ${uid}`);
      }
    }

    const ffmpegPath = require("ffmpeg-static");

    // CONTENT SAFETY SCAN - captioned (deliverable/postable) renders only, so
    // it costs ~1-2c per REQUESTED clip, never on every battle's stage-1 render.
    // The live in-match sampler can miss a brief flash; this scans the finished
    // recording strictly, per player, before a clip can be delivered or posted.
    // On a trip: disqualify + destroy + refund + report, and abort the render
    // (before the expensive transcription below). Blur renders skip it - they
    // are a re-render of an already-vetted battle.
    if (captions && !isBlur) {
      const {scanRecordingForContent} = require("./clipContentScan");
      const {moderateFrameStrict} = require("./visualModeration");
      let scan = {blocked: false};
      try {
        scan = await scanRecordingForContent(
            timeline, workDir, ffmpegPath, moderateFrameStrict);
      } catch (e) {
        // A scan that can't RUN must not silently pass a clip - but it also
        // must not wedge the pipeline. Record it and let the render proceed;
        // the live filter + human report remain as the other layers.
        warnings.push("content scan could not run: " + e.message);
      }
      if (scan.blocked) {
        await enforceContentBlock(db, bucket, matchId, snap.data(), scan);
        throw new Error(
            "content-blocked: match disqualified for inappropriate content");
      }
    }

    // Transcribed ONCE and reused across both renditions. Speech-to-Text
    // bills per audio minute, so transcribing per rendition would double
    // the cost for identical words.
    let cues = [];
    // Kept alongside the cues because dead-air trimming is driven by the
    // word timings rather than by audio analysis - see trimSilence.js.
    let transcript = {words: [], failures: []};
    if (captions) {
      const {transcribeSegments, groupWordsIntoCues} = require("./captions");
      const audioSegs = timeline.segments.filter((s) => s.kind === "audio");
      const {words, failures} = await transcribeSegments(
          audioSegs, workDir, ffmpegPath, workDir,
      );
      transcript = {words, failures};
      if (failures.length > 0) {
        warnings.push(`${failures.length} audio segment(s) could not be transcribed`);
      }
      cues = groupWordsIntoCues(words);
      if (cues.length === 0) {
        // Rendering without captions beats failing the whole clip - a
        // match with no intelligible speech is unusual but not an error.
        warnings.push("no speech was transcribed, so the clips have no captions");
      }
    }

    // DEAD-AIR TRIMMING. Planned once, here, and applied to every
    // rendition, so the two shapes of the same battle are cut
    // identically - a viewer who sees the vertical clip and then the
    // landscape one must not find them different edits.
    //
    // Only possible when captions ran: the plan is built from word
    // timings. An uncaptioned stage-1 render is left untrimmed, which
    // is the right trade - those exist so the judge feed has something
    // to play, and cutting them would mean trusting an audio-level
    // heuristic to decide what footage to destroy.
    let trimFilters = null;
    let trimKeeps = null;
    let trimmedSeconds = 0;
    // Duration from the playlists themselves, which are already
    // downloaded - the longest player's track, measured from its own
    // offset into the composite timeline. Used by the dead-air trim and
    // by the clip strip (which spans the whole clip).
    let duration = 0;
    for (const uid of timeline.uids) {
      const seg = timeline.segments.find(
          (x) => x.uid === uid && x.kind === "video");
      if (!seg) continue;
      const playlist = objects.find((o) =>
        o.name.endsWith(".m3u8") && o.name.includes(`__uid_s_${uid}__uid_e`) &&
        o.name.includes("_video"));
      if (!playlist) continue;
      const text = await fs.readFile(
          path.join(workDir, playlist.name.split("/").pop()), "utf8")
          .catch(() => "");
      duration = Math.max(duration,
          seg.offsetMs / 1000 + sumExtinfSeconds(text));
    }
    const {planKeeps, remapCues, removedSeconds, buildTrimFilters,
      applyHeadCut} = require("./trimSilence");
    let keeps = null;
    if (captions && transcript.words.length > 0) {
      keeps = planKeeps(transcript.words,
          {duration, failures: transcript.failures});
      if (!buildTrimFilters(keeps, duration) && duration <= 0) {
        warnings.push("clip duration could not be measured, so dead air " +
          "was left in");
      }
    }
    // START ON ROUND 1 (2026-11-19, developer's call). The recording runs a
    // few seconds before the first turn so each phone's camera is warmed up;
    // the clip cuts that lead-in off, so viewers never see the iPhone's
    // start-up stutter or an empty countdown.
    if (duration > 0) {
      const {firstTurnOffsetSec} = require("./clipStrip");
      const head = firstTurnOffsetSec(snap.data().turnLog, timeline.t0);
      if (head != null && head > 0.3) {
        keeps = applyHeadCut(keeps, duration, head);
      }
    }
    if (keeps) {
      trimFilters = buildTrimFilters(keeps, duration);
      if (trimFilters) {
        trimKeeps = keeps;
        trimmedSeconds = removedSeconds(keeps, duration);
        // THE CUES MUST MOVE WITH THE CUTS. Burning captions at their
        // original times onto shortened video drifts them further out
        // of sync with every cut, and a clip whose subtitles lag the
        // mouth looks broken rather than merely unsubtitled.
        cues = remapCues(cues, keeps);
      }
    }

    const {buildAssFile} = require("./captions");
    const outputs = {};

    for (const [name, rendition] of Object.entries(RENDITIONS)) {
      // Captions are burned in rather than shipped as a sidecar track:
      // TikTok, Reels and Shorts don't render an external subtitle file,
      // and most short-form video is watched muted (see CLAUDE.md's
      // Production quality bar), so the text has to be part of the
      // picture. A separate subtitle file per rendition because the font
      // scales to each canvas.
      // ALWAYS written, even with no cues, because the same file carries
      // the burned-in watermark - and CLAUDE.md's decision is that every
      // clip is watermarked, including the uncaptioned stage-1 renders
      // that make up the large majority. `captioned` below stays keyed to
      // real cues rather than to this file existing, or every clip would
      // claim captions it does not have.
      // THE CLIP STRIP (clipStrip.js): vertical only, and only when both
      // players are on screen - it sits on the seam between them. Never
      // fatal: a strip that can't be built just leaves the clip without it.
      let strip = null;
      if (rendition === RENDITIONS.vertical && duration > 0) {
        try {
          strip = await buildClipStrip(snap.data(), db, timeline, {
            canvas: rendition.canvas, durationSec: duration, keeps: trimKeeps,
            blurUids: isBlur ? blurUids : [], workDir, ffmpegPath,
          });
        } catch (e) {
          warnings.push(`clip strip skipped: ${e.message}`);
        }
      }
      const subtitlePath = path.join(workDir, `captions-${name}.ass`);
      await fs.writeFile(subtitlePath,
          buildAssFile(cues, rendition.canvas, undefined, strip), "utf8");

      // A captioned render is written to a SEPARATE file rather than
      // overwriting the uncaptioned stage-1 output. Captions are
      // posting-only (CLAUDE.md, 2026-09-22): the judge/Watch feed plays
      // `renditions[name].path`, so burning captions into that same path
      // would leak them into in-app judging. Keeping the captioned cut
      // beside it also means the untrimmed full clip stays available for
      // judging while the posted/download cut is the trimmed, captioned one.
      const baseName = captions ?
        rendition.fileName.replace(/\.mp4$/, "_captioned.mp4") :
        rendition.fileName;
      const outFileName = isBlur ?
        baseName.replace(/\.mp4$/, "_blurred.mp4") : baseName;
      const outputPath = path.join(workDir, outFileName);
      await runFfmpeg(ffmpegPath, buildFfmpegArgs(timeline, workDir, outputPath, {
        subtitlePath, rendition, trimFilters, logoPath: WATERMARK_LOGO,
        stripLogo: strip && STRIP_LOGO ?
          {path: STRIP_LOGO, ...strip.logo} : undefined,
        stripAvatars: strip?.avatarOverlays ?? [],
        blurUids: isBlur ? blurUids : undefined,
        reactionUids,
      }));

      const destination = isBlur ?
        `${HIGHLIGHT_PREFIX}/${matchId}/blurred/${outFileName}` :
        `${HIGHLIGHT_PREFIX}/${matchId}/${outFileName}`;
      await bucket.upload(outputPath, {destination, metadata: {contentType: "video/mp4"}});
      outputs[name] = {
        path: destination,
        sizeBytes: (await fs.stat(outputPath)).size,
        width: rendition.canvas.width,
        height: rendition.canvas.height,
      };
    }

    if (isBlur) {
      // A post-only blurred cut. Stored under its own key so it NEVER reaches
      // in-app judging (renditions) and never changes reviewStatus/published -
      // publishing/posting the blurred version is still the admin's call.
      await matchRef.set({
        highlight: {
          blurRenditions: outputs,
          blurUids,
          blurRenderedAt: FieldValue.serverTimestamp(),
          ...(warnings.length > 0 ? {blurWarnings: warnings} : {}),
        },
      }, {merge: true});
    } else if (captions) {
      // Record the captioned files ALONGSIDE the uncaptioned renditions,
      // not in place of them. `renditions[name].captionedPath` is deep-
      // merged into each existing rendition, so `.path` (what the judge
      // feed serves) is preserved. reviewStatus/published are deliberately
      // left untouched, so re-captioning never un-publishes an approved clip.
      const renditionMerge = {};
      for (const [name, out] of Object.entries(outputs)) {
        renditionMerge[name] = {
          captionedPath: out.path,
          captionedSizeBytes: out.sizeBytes,
        };
      }
      // POSTING-SIDE slur flag (free: the transcript already exists). NEVER
      // disqualifies a battle or blocks a player's own clip - the in-app policy
      // is free-speech. It ONLY warns the founder before a clip goes to the
      // app's marketing accounts, where TikTok/IG/YT would strike the account.
      // FieldValue.delete() clears a stale flag when a re-render comes back clean.
      const {scanWordsForSlurs} = require("./slurScan");
      // The founder's own flagged-words database (editable in /admin or the
      // Firebase console). extraWords ADD to the built-in slur list;
      // disableBuiltin:true uses ONLY the founder's list. Read at render time so
      // the list changes with no code change. Best-effort - a missing/unreadable
      // config just falls back to the built-in list.
      let modCfg = {};
      try {
        modCfg = (await db.collection("config").doc("moderationWords").get())
            .data() || {};
      } catch (_) {
        // use built-in list
      }
      const slur = scanWordsForSlurs(transcript.words, {
        extraWords: Array.isArray(modCfg.extraWords) ? modCfg.extraWords : [],
        disableBuiltin: modCfg.disableBuiltin === true,
      });
      await matchRef.set({
        highlight: {
          renditions: renditionMerge,
          captioned: cues.length > 0,
          cueCount: cues.length,
          trimmedSeconds: Math.round(trimmedSeconds * 10) / 10,
          captionedRenderedAt: FieldValue.serverTimestamp(),
          languageFlag: slur.detected ?
            {slur: true, terms: slur.terms, at: FieldValue.serverTimestamp()} :
            FieldValue.delete(),
          ...(warnings.length > 0 ? {captionWarnings: warnings} : {}),
        },
      }, {merge: true});
    } else {
      await matchRef.set({
        highlight: {
          // Keyed by rendition so the website and the social pipeline each
          // pick the shape they need from the same match document.
          renditions: outputs,
          renderedAt: FieldValue.serverTimestamp(),
          captioned: cues.length > 0,
          cueCount: cues.length,
          // Recorded so a short clip is explicable after the fact, and so
          // the thresholds can be tuned against what they actually did
          // rather than against a guess.
          trimmedSeconds: Math.round(trimmedSeconds * 10) / 10,
          // Same human gate as the raw recording: rendering something
          // watchable is not the same as approving it for an audience.
          reviewStatus: "pending",
          published: false,
          ...(warnings.length > 0 ? {warnings} : {}),
        },
      }, {merge: true});
    }

    return {rendered: true, renditions: outputs, cueCount: cues.length, warnings};
  } finally {
    await fs.rm(workDir, {recursive: true, force: true}).catch(() => {});
  }
}

/**
 * Builds the Riff Off overlay (riffStrip.js) for a sequential render, or null
 * when it can't be placed (a set length is unknown, so set 2's start can't
 * be). Reads the usernames and pictures; prompt timing comes from the stored
 * `turnLog`. Never fatal - the caller renders without it on any error.
 */
async function buildRiffOverlay(match, performers, opts) {
  const sets = performers.map((perf) => {
    const ms = improvSetVideoDurationMs(perf);
    return {perf, durationSec: ms != null ? ms / 1000 : null};
  });
  if (sets.slice(0, -1).some((x) => x.durationSec == null)) return null;
  const db = getFirestore();
  const idFor = (uid) => (uid === "1" ? match.player1Id :
    uid === "2" ? match.player2Id : null);
  const snaps = await Promise.all(sets.map((x) => {
    const id = idFor(x.perf.uid);
    return id ? db.collection("users").doc(id).get().catch(() => null) : null;
  }));
  const {buildRiffStripAss, RIFF} = require("./riffStrip");
  const blur = opts.blurUids || [];
  const photos = {};
  await Promise.all(sets.map(async (x, i) => {
    if (blur.includes(x.perf.uid)) return;
    const url = photoUrlOf(snaps[i]);
    if (!url || !opts.workDir || !opts.ffmpegPath) return;
    try {
      photos[i] = {
        small: await circlePhoto(url, path.join(opts.workDir, `riff_av_${i}`),
            RIFF.avatarD, opts.ffmpegPath),
        large: i > 0 ? await circlePhoto(url,
            path.join(opts.workDir, `riff_card_${i}`), RIFF.cardAvatarD,
            opts.ffmpegPath) : null,
      };
    } catch (e) {
      console.warn(`riff overlay: no picture for set ${i + 1}: ${e.message}`);
    }
  }));
  const strip = buildRiffStripAss({
    log: match.turnLog ?? null,
    prompts: match.improvPrompts,
    gapSec: IMPROV_CARD_SECONDS,
    sets: sets.map((x, i) => {
      const n = snaps[i]?.data?.()?.username;
      return {
        t0Ms: x.perf.t0,
        durationSec: x.durationSec ?? 0,
        name: typeof n === "string" && n.trim() ? n.trim() : null,
        hidden: blur.includes(x.perf.uid),
        hasPhoto: !!photos[i],
      };
    }),
  });
  strip.images = strip.avatars.map((a) => ({
    path: a.d === RIFF.cardAvatarD ? photos[a.set]?.large : photos[a.set]?.small,
    x: a.x, y: a.y, start: a.start, end: a.end,
  })).filter((a) => a.path);
  // Captions sit just above the player plate, top-aligned, off the face.
  strip.captionTop = 1290;
  return strip;
}

/**
 * Renders a Riff Off (improv) match into one sequential vertical clip: each
 * performer's full set, full-frame, in their gel colour, back to back.
 *
 * Two stages, like the roast path. Stage 1 (captions=false) is the uncaptioned
 * cut the judge feed plays. Stage 2 (captions=true, on request for posting)
 * transcribes each performer separately - free speaker attribution, since
 * improv records per-player - and burns red/blue captions placed onto the
 * concatenated timeline (mergeImprovCues shifts P2's set past P1's + the beat).
 * NO landscape cut: a portrait single-performer sequence has no good 16:9 form.
 */
async function renderImprovHighlight(matchId, matchRef, bucket, {captions = false, blurUids = []} = {}) {
  // A blur render is a post-only, captioned, blurred cut stored under
  // highlight.blurRenditions - never the in-app clip or the publish state.
  const isBlur = blurUids.length > 0;
  const [objects] = await bucket.getFiles({prefix: `match_recordings/${matchId}/`});
  if (objects.length === 0) throw new Error("No recording found for this match.");

  const {audioLeadByUid, loadClipSync} = require("./clipSync");
  const matchData = (await matchRef.get()).data();
  const {performers, dropped} = buildImprovTimelines(
      objects.map((o) => ({path: o.name, sizeBytes: Number(o.metadata?.size ?? 0)})),
      {audioLeadMsByUid: audioLeadByUid(matchData,
          await loadClipSync(getFirestore()))},
  );
  const withVideo = performers.filter((p) =>
    p.segments.some((s) => s.kind === "video"));
  if (withVideo.length === 0) {
    throw new Error("No usable segments in the recording.");
  }

  const warnings = [];
  if (dropped.length > 0) {
    warnings.push(`skipped ${dropped.length} truncated segment(s) too small to decode`);
  }

  const workDir = await fs.mkdtemp(path.join(os.tmpdir(), `improv-${matchId}-`));
  try {
    await Promise.all(objects.map((o) =>
      bucket.file(o.name).download({destination: path.join(workDir, o.name.split("/").pop())}),
    ));

    // Per-segment video durations, so a mid-set camera dropout is filled with
    // black and each set's audio is padded to the right length. Best-effort:
    // without a readable playlist the set still renders, just without the
    // gap-fill / audio pad.
    for (const perf of performers) {
      const plObj = objects.find((o) => o.name.endsWith(".m3u8") &&
          o.name.includes(`__uid_s_${perf.uid}__uid_e_video`));
      if (!plObj) continue;
      try {
        const text = await fs.readFile(
            path.join(workDir, plObj.name.split("/").pop()), "utf8");
        const durByName = parsePlaylistDurations(text);
        for (const s of perf.segments) {
          if (s.kind === "video") {
            const d = durByName.get(s.path.split("/").pop());
            if (d != null) s.durationMs = d;
          }
        }
      } catch (e) {
        warnings.push(`could not read video playlist for player ${perf.uid}`);
      }
    }

    const ffmpegPath = require("ffmpeg-static");
    const rendition = RENDITIONS.vertical;

    // THE RIFF OFF OVERLAY: prompt box, player plate, card between sets.
    let riff = null;
    try {
      riff = await buildRiffOverlay(matchData, withVideo,
          {workDir, ffmpegPath, blurUids: isBlur ? blurUids : []});
      if (!riff) warnings.push("riff overlay skipped: a set length is unknown");
    } catch (e) {
      warnings.push(`riff overlay skipped: ${e.message}`);
      riff = null;
    }
    const riffArgs = riff ? {
      gapSeconds: IMPROV_CARD_SECONDS,
      gapColor: IMPROV_CARD_COLOR,
      riffLogo: STRIP_LOGO ? {path: STRIP_LOGO, ...riff.logo} : undefined,
      riffAvatars: riff.images,
    } : {};
    const gapUsed = riff ? IMPROV_CARD_SECONDS : IMPROV_GAP_SECONDS;

    // STAGE 2: the captioned POSTING cut. Written to a SEPARATE file beside
    // the uncaptioned one (captions are posting-only, like the roast path), so
    // the judge feed keeps playing the uncaptioned `.path` while the posted
    // download is the captioned cut.
    if (captions) {
      const {transcribeSegments, groupWordsIntoCues, buildAssFile} =
        require("./captions");
      // Transcribe each performer SEPARATELY on their own rebased timeline, so
      // every word is attributed to the right player and timed within that
      // player's set; mergeImprovCues then offsets P2's set onto the concat.
      const sets = [];
      for (const perf of withVideo) {
        const audioSegs = perf.segments.filter((s) => s.kind === "audio");
        const {words, failures} = await transcribeSegments(
            audioSegs, workDir, ffmpegPath, workDir);
        if (failures.length > 0) {
          warnings.push(
              `${failures.length} audio segment(s) could not be transcribed`);
        }
        const durMs = improvSetVideoDurationMs(perf);
        sets.push({
          durationSec: durMs != null ? durMs / 1000 : 0,
          cues: groupWordsIntoCues(words),
        });
      }
      const merged = mergeImprovCues(sets, gapUsed);
      if (merged.length === 0) {
        warnings.push("no speech was transcribed, so the clip has no captions");
      }
      const subtitlePath = path.join(workDir, "improv-captions.ass");
      await fs.writeFile(
          subtitlePath, buildAssFile(merged, rendition.canvas, undefined,
              riff ?? null), "utf8");

      const capBase = rendition.fileName.replace(/\.mp4$/, "_captioned.mp4");
      const capName = isBlur ? capBase.replace(/\.mp4$/, "_blurred.mp4") : capBase;
      const capPath = path.join(workDir, capName);
      await runFfmpeg(ffmpegPath, buildImprovFfmpegArgs(withVideo, workDir, capPath, {
        canvas: rendition.canvas,
        logoPath: WATERMARK_LOGO,
        subtitlePath,
        blurUids: isBlur ? blurUids : undefined,
        ...riffArgs,
      }));
      const capDest = isBlur ?
        `${HIGHLIGHT_PREFIX}/${matchId}/blurred/${capName}` :
        `${HIGHLIGHT_PREFIX}/${matchId}/${capName}`;
      await bucket.upload(capPath, {destination: capDest, metadata: {contentType: "video/mp4"}});

      if (isBlur) {
        // Post-only blurred cut -> its own key, never touching renditions or
        // the publish state.
        await matchRef.set({
          highlight: {
            blurRenditions: {
              vertical: {
                path: capDest,
                sizeBytes: (await fs.stat(capPath)).size,
                width: rendition.canvas.width,
                height: rendition.canvas.height,
              },
            },
            blurUids,
            blurRenderedAt: FieldValue.serverTimestamp(),
            ...(warnings.length > 0 ? {blurWarnings: warnings} : {}),
          },
        }, {merge: true});
        return {rendered: true, blurred: true, warnings};
      }

      // Deep-merge the captioned path into the existing vertical rendition so
      // `.path` (what the judge feed serves) is preserved. reviewStatus /
      // published are left untouched, so re-captioning never un-publishes.
      await matchRef.set({
        highlight: {
          renditions: {
            vertical: {
              captionedPath: capDest,
              captionedSizeBytes: (await fs.stat(capPath)).size,
            },
          },
          captioned: merged.length > 0,
          captionedRenderedAt: FieldValue.serverTimestamp(),
          ...(warnings.length > 0 ? {captionWarnings: warnings} : {}),
        },
      }, {merge: true});

      return {rendered: true, captioned: merged.length > 0, warnings};
    }

    // STAGE 1: the uncaptioned cut the judge feed plays. When isBlur (an
    // uncaptioned blur render - the normal posting blur comes captioned via the
    // branch above), this stays the blurred, post-only cut in blurRenditions.
    const stage1Name = isBlur ?
      rendition.fileName.replace(/\.mp4$/, "_blurred.mp4") : rendition.fileName;
    const outputPath = path.join(workDir, stage1Name);
    let stage1Subs;
    if (riff) {
      const {buildAssFile} = require("./captions");
      stage1Subs = path.join(workDir, "improv-overlay.ass");
      await fs.writeFile(stage1Subs, buildAssFile([], rendition.canvas, undefined,
          riff), "utf8");
    }
    await runFfmpeg(ffmpegPath, buildImprovFfmpegArgs(withVideo, workDir, outputPath, {
      canvas: rendition.canvas,
      logoPath: WATERMARK_LOGO,
      subtitlePath: stage1Subs,
      blurUids: isBlur ? blurUids : undefined,
      ...riffArgs,
    }));

    const destination = isBlur ?
      `${HIGHLIGHT_PREFIX}/${matchId}/blurred/${stage1Name}` :
      `${HIGHLIGHT_PREFIX}/${matchId}/${stage1Name}`;
    await bucket.upload(outputPath, {destination, metadata: {contentType: "video/mp4"}});
    const out = {
      vertical: {
        path: destination,
        sizeBytes: (await fs.stat(outputPath)).size,
        width: rendition.canvas.width,
        height: rendition.canvas.height,
      },
    };

    if (isBlur) {
      await matchRef.set({
        highlight: {
          blurRenditions: out,
          blurUids,
          blurRenderedAt: FieldValue.serverTimestamp(),
          ...(warnings.length > 0 ? {blurWarnings: warnings} : {}),
        },
      }, {merge: true});
      return {rendered: true, blurred: true, warnings};
    }

    await matchRef.set({
      highlight: {
        renditions: out,
        // Marks this as the sequential Riff Off cut, so the client and any
        // later tooling know not to treat it as a top/bottom composite.
        layout: "sequential",
        renderedAt: FieldValue.serverTimestamp(),
        captioned: false,
        reviewStatus: "pending",
        published: false,
        ...(warnings.length > 0 ? {warnings} : {}),
      },
    }, {merge: true});

    return {rendered: true, renditions: out, warnings};
  } finally {
    await fs.rm(workDir, {recursive: true, force: true}).catch(() => {});
  }
}

module.exports = {
  AUDIO_LEVELLER,
  parsePlaylistDurations,
  runFfmpeg,
  sumExtinfSeconds,
  renderMatchHighlight,
  renderImprovHighlight,
  buildImprovTimelines,
  buildImprovFfmpegArgs,
  improvSetVideoDurationMs,
  mergeImprovCues,
  parseSegmentTimeMs,
  classifyFile,
  buildTimeline,
  buildFfmpegArgs,
  circlePhoto,
  RENDITIONS,
  CANVAS,
  TILE,
  HIGHLIGHT_PREFIX,
  REACTION_PIP_WIDTH_RATIO,
  REACTION_PIP_MARGIN_RATIO,
};
