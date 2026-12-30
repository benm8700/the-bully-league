/**
 * Local tests for the Riff Off clip overlay (functions/riffStrip.js) and the
 * 'riff' turn log. Plain `node test/riffStrip.test.js`.
 */
const assert = require("assert");
const {buildRiffStripAss, setStates, promptFontFor, RIFF} = require("../riffStrip");
const {sanitiseTurnLog} = require("../clipStrip");

let passed = 0;
function check(name, fn) {
  try {
    fn();
    passed++;
  } catch (e) {
    console.error(`FAIL: ${name}\n  ${e.message}`);
    process.exitCode = 1;
  }
}

const T0 = 1_800_000_000_000;
const log = {v: 1, kind: "riff", turnMs: 15000, turnCount: 3, events: [
  {t: T0 + 3000, n: 0}, {t: T0 + 18000, n: 1}, {t: T0 + 33000, n: 2},
  {t: T0 + 48000, n: 3, o: 1},
]};
const sets = [
  {t0Ms: T0, durationSec: 50, name: "Jordan", hidden: false, hasPhoto: false},
  {t0Ms: T0 + 200, durationSec: 50, name: "Taylor", hidden: false, hasPhoto: true},
];

check("riff turn logs survive sanitising, shifted onto the server clock", () => {
  const now = T0 + 60000;
  const clean = sanitiseTurnLog({...log, sentAt: now - 2000, e: log.events},
      now, ["a", "b"]);
  assert.strictEqual(clean.kind, "riff");
  assert.strictEqual(clean.turnMs, 15000);
  assert.strictEqual(clean.turnCount, 3);
  assert.strictEqual(clean.events[0].t, T0 + 3000 + 2000);
  assert.strictEqual(clean.events[3].o, 1);
});

check("a set's states: get ready, three prompts, then TIME!", () => {
  const st = setStates(log, T0, 50, 50);
  assert.deepStrictEqual(st.map((x) => x.phase),
      ["pre", "prompt", "prompt", "prompt", "over"]);
  assert.strictEqual(st[1].start, 3);
  assert.strictEqual(st[2].n, 1);
  assert.strictEqual(st[4].start, 48);
});

check("no log -> no guessed prompt", () => {
  const st = setStates(null, T0, 50, 50);
  assert.deepStrictEqual(st.map((x) => x.phase), ["none"]);
});

check("the overlay shows each prompt, the card and both plates", () => {
  const out = buildRiffStripAss({log, sets, gapSec: 1.5,
    prompts: ["Self-checkout machines", "Your landlord", "Escape rooms"]});
  const all = out.lines.join("\n");
  assert.ok(all.includes("Self-checkout machines"));
  assert.ok(all.includes("Your landlord"));
  assert.ok(all.includes("RIFF ON · PROMPT 2/3"));
  assert.ok(all.includes("Now: Taylor"));
  assert.ok(all.includes("SET 2 OF 2"));
  assert.ok(all.includes("TIME!"));
  // Set 2 starts after set 1 + the card.
  assert.deepStrictEqual(out.setWindows[1].slice(0, 1), [51.5]);
  // Taylor has a photo: overlaid on the plate and on the card, not drawn.
  const tay = out.avatars.filter((a) => a.set === 1);
  assert.strictEqual(tay.length, 2);
  assert.ok(tay.some((a) => a.d === RIFF.cardAvatarD));
});

check("a blurred player shows no name and no picture", () => {
  const out = buildRiffStripAss({log, gapSec: 1.5, prompts: [],
    sets: [sets[0], {...sets[1], hidden: true}]});
  const all = out.lines.join("\n");
  assert.ok(!all.includes("Taylor"));
  assert.ok(all.includes("Player 2"));
  assert.strictEqual(out.avatars.length, 0);
});

check("long prompts shrink to stay on one line", () => {
  assert.strictEqual(promptFontFor("Your landlord"), RIFF.promptFont);
  assert.ok(promptFontFor("A very long prompt about group chats at 3am") < RIFF.promptFont);
  assert.ok(promptFontFor("x".repeat(200)) >= RIFF.promptMinFont);
});

console.log(`riffStrip: ${passed} checks passed`);
