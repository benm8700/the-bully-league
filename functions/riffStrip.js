/**
 * THE RIFF OFF CLIP OVERLAY (2026-12-30, approved mockup "Riff Off clip
 * mockup" v2). A Riff Off clip plays player 1's whole set, a short card, then
 * player 2's whole set (see highlightRender.js buildImprovFfmpegArgs). This
 * draws, as ASS events on that concatenated timeline:
 *
 *  - ONE SLIM BOX at the very top (just under TikTok's tabs, kept small so it
 *    clears faces even when the camera is held high): the crown logo on the
 *    left (overlaid by ffmpeg), "RIFF ON · PROMPT n/3" + dots, the seconds
 *    left on the right, the prompt itself, and a thin cyan bar along the
 *    bottom that drains over the prompt's 15 seconds.
 *  - A PLAYER PLATE bottom-left: picture (overlaid by ffmpeg; initials disc
 *    without one), name, "SET n OF 2", edged in the player's gel colour
 *    (red = set 1, blue = set 2, matching the vote buttons).
 *  - THE CARD between the sets: "RIFF OFF · SET 2 OF 2", the next player's
 *    picture, "Now: <name>", "Same 3 prompts".
 *
 * Prompt timing comes from the HOST phone's log (`turnLog` with kind 'riff':
 * one entry per prompt start, on the server clock) placed against each
 * performer's own recording start. No log = the box shows just the logo and
 * "RIFF OFF" (no prompt, no clock), never a guessed prompt.
 *
 * Everything stays inside x 120..960: the app crops the sides on tall phones,
 * and TikTok's buttons cover the right edge lower down.
 *
 * PURE: no Firestore, no ffmpeg.
 */

const {formatAssTime, escapeAssText} = require("./captions");
const {roundRect, circle, shape} = require("./clipStrip");

/** Held past the last set's measured end (the audio often outlasts the video). */
const TAIL_PAD_SEC = 30;

/** Geometry on the 1080x1920 vertical canvas. */
const RIFF = {
  left: 120,
  right: 960,
  boxTop: 170,
  boxH: 196,
  boxR: 30,
  edge: 3,
  rowY: 218,
  logoX: 144,
  logoW: 120,
  tagX: 284,
  tagFont: 30,
  dotD: 14,
  dotsRight: 834,
  dotGap: 10,
  secsRight: 936,
  secsFont: 46,
  promptX: 144,
  promptY: 296,
  promptFont: 58,
  promptMinFont: 34,
  promptFitChars: 24,
  barH: 10,
  plateX: 120,
  plateTop: 1488,
  plateH: 120,
  plateR: 60,
  avatarD: 96,
  nameFont: 44,
  subFont: 26,
  cardAvatarD: 240,
  cardAvatarCy: 900,
};

// ASS colours are &HBBGGRR&.
const K = {
  cyan: "&HEED322&",
  white: "&HFFFFFF&",
  muted: "&HA6949C&",
  bg: "&H0E070A&",
  dim: "&H6E6872&",
  red: "&H5E48C4&",
  blue: "&HA8935E&",
};
const GELS = [K.red, K.blue];

function initialOf(name) {
  const ch = typeof name === "string" ? name.trim().charAt(0) : "";
  return ch ? ch.toUpperCase() : "?";
}

/** A prompt shrinks to stay on one line inside the box. */
function promptFontFor(text) {
  const n = String(text || "").length;
  if (n <= RIFF.promptFitChars) return RIFF.promptFont;
  return Math.max(RIFF.promptMinFont,
      Math.round(RIFF.promptFont * RIFF.promptFitChars / n));
}

/**
 * One set's timed states, in seconds from that set's own start:
 * [{start, end, phase:'pre'|'prompt'|'over'|'none', n, startMs?}].
 */
function setStates(log, setT0Ms, durationSec, endSec) {
  const events = log && Array.isArray(log.events) ? log.events : [];
  const starts = events.filter((e) => !e.o)
      .map((e) => ({n: e.n, at: (Number(e.t) - setT0Ms) / 1000}))
      .filter((e) => Number.isFinite(e.at))
      .sort((a, b) => a.at - b.at);
  if (!log || log.kind !== "riff" || starts.length === 0 ||
      !Number.isFinite(setT0Ms)) {
    return [{start: 0, end: endSec, phase: "none"}];
  }
  const turnSec = (log.turnMs || 15000) / 1000;
  const endEv = events.find((e) => e.o);
  const overAt = endEv ? (Number(endEv.t) - setT0Ms) / 1000 :
    starts[starts.length - 1].at + turnSec;
  const out = [];
  if (starts[0].at > 0) {
    out.push({start: 0, end: starts[0].at, phase: "pre"});
  }
  starts.forEach((s, i) => {
    const next = starts[i + 1];
    const end = Math.min(next ? next.at : overAt, s.at + turnSec + 1);
    out.push({start: Math.max(0, s.at), end, phase: "prompt", n: s.n});
  });
  out.push({start: Math.max(0, overAt), end: endSec, phase: "over"});
  // Clamp to the set window.
  return out
      .map((x) => ({...x, start: Math.max(0, x.start), end: Math.min(endSec, x.end)}))
      .filter((x) => x.end - x.start >= 0.02);
}

/**
 * The whole overlay as ASS styles + Dialogue lines.
 *
 * opts: {
 *   log,                   // stored turnLog (kind 'riff') or null
 *   prompts: [string],     // match.improvPrompts
 *   sets: [{t0Ms, durationSec, name, hidden, hasPhoto}],  // in play order
 *   gapSec,                // card length between the sets
 * }
 * Returns {style, lines, avatars:[{set, x, y, d, start, end}],
 *   logo:{x, y, width, windows:[[start,end]]}, setWindows:[[start,end]]}.
 */
function buildRiffStripAss(opts) {
  const {log, sets} = opts;
  const prompts = Array.isArray(opts.prompts) ? opts.prompts : [];
  const gapSec = Number(opts.gapSec) || 0;
  const promptCount = log && log.turnCount > 0 ? log.turnCount :
    (prompts.length || 3);
  const turnMs = log && log.turnMs > 0 ? log.turnMs : 15000;
  const lines = [];
  const push = (layer, start, end, text) => {
    if (end - start < 0.02) return;
    lines.push(`Dialogue: ${layer},${formatAssTime(start)},${formatAssTime(end)},` +
      `Riff,,0,0,0,,${text}`);
  };

  const L = RIFF.left;
  const W = RIFF.right - RIFF.left;
  const avatars = [];
  const logoWindows = [];
  const setWindows = [];
  let offset = 0;

  sets.forEach((set, si) => {
    const gel = GELS[si % GELS.length];
    const last = si === sets.length - 1;
    const dur = Math.max(0, Number(set.durationSec) || 0);
    const start = offset;
    const end = offset + dur + (last ? TAIL_PAD_SEC : 0);
    setWindows.push([start, end]);
    logoWindows.push([start, end]);
    const name = set.hidden ? `Player ${si + 1}` : (set.name || `Player ${si + 1}`);

    // --- The box ---
    const top = RIFF.boxTop;
    push(1, start, end, shape(L, top, roundRect(W, RIFF.boxH, RIFF.boxR),
        K.cyan, "\\1a&H80&"));
    push(1, start, end, shape(L + RIFF.edge, top + RIFF.edge,
        roundRect(W - RIFF.edge * 2, RIFF.boxH - RIFF.edge * 2,
            RIFF.boxR - RIFF.edge), K.bg, "\\1a&H22&"));

    const states = setStates(log, set.t0Ms, dur, end - start);
    for (const st of states) {
      const a = start + st.start;
      const b = start + st.end;
      const tag = st.phase === "prompt" ?
        `RIFF ON · PROMPT ${st.n + 1}/${promptCount}` : "RIFF OFF";
      push(3, a, b, `{\\an4\\pos(${RIFF.tagX},${RIFF.rowY})\\b1\\fs${RIFF.tagFont}` +
        `\\bord0\\shad0\\1c${K.cyan}}${escapeAssText(tag)}`);

      // Dots: one per prompt, lit up to the current one.
      if (st.phase === "prompt" || st.phase === "over") {
        const lit = st.phase === "over" ? promptCount : st.n + 1;
        for (let i = 0; i < promptCount; i++) {
          const x = RIFF.dotsRight - (promptCount - i) * RIFF.dotD -
            (promptCount - 1 - i) * RIFF.dotGap;
          push(3, a, b, shape(x, RIFF.rowY - RIFF.dotD / 2, circle(RIFF.dotD),
              i < lit ? K.cyan : K.dim, i < lit ? "" : "\\1a&H60&"));
        }
      }

      // The big line.
      let line;
      let colour = K.white;
      let fs = RIFF.promptFont;
      if (st.phase === "prompt") {
        line = prompts[st.n] || "";
        fs = promptFontFor(line);
      } else if (st.phase === "pre") {
        line = "Get ready...";
        colour = K.muted;
      } else if (st.phase === "over") {
        line = "TIME!";
        colour = K.cyan;
      } else {
        line = "Same prompts, same time";
        colour = K.muted;
        fs = 44;
      }
      if (line) {
        push(3, a, b, `{\\an4\\q2\\pos(${RIFF.promptX},${RIFF.promptY})\\b1` +
          `\\fs${fs}\\bord0\\shad0\\1c${colour}}${escapeAssText(line)}`);
      }

      if (st.phase === "prompt") {
        // Seconds left, one event per shown second.
        const spanMs = Math.round((b - a) * 1000);
        for (let el = 0; el < spanMs; el += 1000) {
          const shown = Math.max(0, Math.ceil((turnMs - el) / 1000));
          const tEnd = Math.min(spanMs, el + 1000);
          push(3, a + el / 1000, a + tEnd / 1000,
              `{\\an6\\pos(${RIFF.secsRight},${RIFF.rowY})\\b1\\fs${RIFF.secsFont}` +
              `\\bord0\\shad0\\1c${K.white}}0:${String(shown).padStart(2, "0")}`);
        }
        // The draining bar along the box's bottom edge.
        const y1 = top + RIFF.boxH - RIFF.edge - RIFF.barH;
        const y2 = y1 + RIFF.barH;
        const x1 = L + RIFF.edge;
        const x2 = L + W - RIFF.edge;
        const drain = Math.min(turnMs, spanMs);
        push(2, a, b, `{\\an7\\pos(${x1},${y1})\\bord0\\shad0\\p1\\1c${K.cyan}` +
          `\\clip(${x1},${y1},${x2},${y2})\\t(0,${drain},\\clip(${x1},${y1},${x1},${y2}))}` +
          `${roundRect(x2 - x1, RIFF.barH, 0)}{\\p0}`);
      }
    }

    // --- The player plate ---
    const pTop = RIFF.plateTop;
    const nameW = Math.max(180, Math.min(520, name.length * 26));
    const pW = RIFF.avatarD + 48 + nameW;
    push(1, start, end, shape(RIFF.plateX, pTop, roundRect(pW, RIFF.plateH, RIFF.plateR),
        gel));
    push(1, start, end, shape(RIFF.plateX + 4, pTop + 4,
        roundRect(pW - 8, RIFF.plateH - 8, RIFF.plateR - 4), K.bg, "\\1a&H28&"));
    const ax = RIFF.plateX + 12;
    const ay = pTop + (RIFF.plateH - RIFF.avatarD) / 2;
    if (set.hasPhoto && !set.hidden) {
      avatars.push({set: si, x: ax, y: ay, d: RIFF.avatarD, start, end});
    } else {
      push(2, start, end, shape(ax, ay, circle(RIFF.avatarD), gel));
      push(3, start, end, `{\\an5\\pos(${ax + RIFF.avatarD / 2},${ay + RIFF.avatarD / 2})` +
        `\\b1\\fs44\\bord0\\shad0\\1c${K.white}}${escapeAssText(initialOf(name))}`);
    }
    const tx = ax + RIFF.avatarD + 20;
    push(3, start, end, `{\\an1\\q2\\pos(${tx},${pTop + 66})\\b1\\fs${RIFF.nameFont}` +
      `\\bord0\\shad0\\1c${K.white}}${escapeAssText(name)}`);
    push(3, start, end, `{\\an7\\pos(${tx},${pTop + 72})\\b1\\fs${RIFF.subFont}` +
      `\\bord0\\shad0\\1c${K.muted}}SET ${si + 1} OF ${sets.length}`);

    offset += dur;

    // --- The card before the next set ---
    if (!last && gapSec > 0) {
      const next = sets[si + 1];
      const nGel = GELS[(si + 1) % GELS.length];
      const nName = next.hidden ? `Player ${si + 2}` :
        (next.name || `Player ${si + 2}`);
      const cA = offset;
      const cB = offset + gapSec;
      const cx = 540;
      push(3, cA, cB, `{\\an5\\pos(${cx},720)\\b1\\fs34\\bord0\\shad0\\1c${K.cyan}}` +
        `RIFF OFF · SET ${si + 2} OF ${sets.length}`);
      const d = RIFF.cardAvatarD;
      const ring = d + 20;
      push(2, cA, cB, shape(cx - ring / 2, RIFF.cardAvatarCy - ring / 2,
          circle(ring), nGel));
      if (next.hasPhoto && !next.hidden) {
        avatars.push({set: si + 1, x: cx - d / 2, y: RIFF.cardAvatarCy - d / 2,
          d, start: cA, end: cB});
      } else {
        push(3, cA, cB, shape(cx - d / 2, RIFF.cardAvatarCy - d / 2, circle(d), nGel));
        push(4, cA, cB, `{\\an5\\pos(${cx},${RIFF.cardAvatarCy})\\b1\\fs110\\bord0` +
          `\\shad0\\1c${K.white}}${escapeAssText(initialOf(nName))}`);
      }
      const nameFs = nName.length > 14 ? Math.max(56, Math.round(96 * 14 / nName.length)) : 96;
      push(3, cA, cB, `{\\an5\\q2\\pos(${cx},1110)\\b1\\fs${nameFs}\\bord0\\shad0` +
        `\\1c${K.white}}${escapeAssText(`Now: ${nName}`)}`);
      push(3, cA, cB, `{\\an5\\pos(${cx},1200)\\b1\\fs40\\bord0\\shad0\\1c${K.muted}}` +
        `Same ${promptCount} prompts`);
      offset += gapSec;
    }
  });

  return {
    style: "Style: Riff,Arial,32,&H00FFFFFF,&H00000000,&H00000000,-1,0,1,0,0,7,0,0,0,1",
    lines,
    avatars,
    logo: {
      x: RIFF.logoX,
      y: Math.round(RIFF.rowY - (RIFF.logoW * 633 / 1081) / 2),
      width: RIFF.logoW,
      windows: logoWindows,
    },
    setWindows,
  };
}

module.exports = {RIFF, buildRiffStripAss, setStates, promptFontFor, TAIL_PAD_SEC};
