# Launch watchlist

Things to check, tune or switch on **once real people are using the app**.
Written 2026-08-17. Everything here is either a guess that needs data, a
switch that ships off, or something that could only ever be verified with
real users.

This file is the canonical list — it lives beside the code so the values
it quotes can't drift out of sync. Tick items off as they're settled.

---

## 0. Before anyone can use it at all

- [ ] **Google Play Developer account** ($25, one-off). Needs your own
      Google account — nobody can create it for you.
- [x] Google Play Developer account + app created (`com.bullyleague.app`,
      2026-11-19). Signed build 10 AAB uploaded to internal testing.
- [ ] **ANDROID IS PARKED UNTIL THE iPHONE LAUNCH IS CLOSE (developer's
      call, 2026-11-19: no Android beta; Android was the main dev/test
      platform all along).** The one required step: Google makes new
      personal accounts run a **closed test with 12 testers for 14 days**
      before production. It is a box-tick, not a beta: text 12 friends one
      opt-in link, they install it and leave it, nobody reports anything.
      **Start it ~2 weeks before the planned iPhone launch** so both stores
      open together. Same window: finish the Play setup tasks (answers are
      ready in `PLAY_LISTING.md`) and upload a fresh AAB. Claude does the
      setup; the developer's part is about 10 minutes.
- [ ] **⚠️ THE MOMENT THE LISTING GOES LIVE: link the website's download
      button.** Set `NEXT_PUBLIC_APP_STORE_URL` to the Play listing URL in
      Vercel → Project Settings → Environment Variables (Production +
      Preview), then redeploy. **No code change and no release — one
      setting.**
      Until it is set, the homepage and the match feed show a greyed-out
      "Coming soon to Android" instead of a link, so nothing is broken in
      the meantime — but every visitor who clicks a shared clip until then
      is a download you didn't get. **This is the single highest-leverage
      item in this file once the app is public, and it takes about thirty
      seconds.**
- [ ] **Cloudflare Stream (or Mux) account** - the only thing blocking live
      tournaments. Everything else about them is built and verified:
      scheduled start, check-in, bracket-from-arrivals, live round windows,
      short vote windows, forfeits. What is missing is the stream itself,
      spectator playback and the audience view. Cloudflare Stream is the
      simpler pick: flat ~$1 per 1,000 delivered minutes, live included, no
      separate encoding bill. Needs an account ID and an API token.
- [x] **iPhone public beta (2026-11-19)**: TestFlight public link
      https://testflight.apple.com/join/pg5V9VhC (External group "Beta").
      The website's download button defaults to it (`website/src/components/
      StoreCta.tsx`, "Join the iPhone beta"), and every friend-invite text
      links to the website, so each invite is also a beta invite. At App
      Store launch set `NEXT_PUBLIC_APP_STORE_URL` in Vercel; it wins.
- [ ] **Delete test accounts before App Store submission**: QA_Visual (qa.visual@example.com, made 2026-12-29 for screen checks), JudgeTestA/B/C,
      timmy, and any other test logins. (InviteTest1 DELETED 2026-12-06
      through the app's own Delete my account - the device test of account
      deletion; auth, profile, private phone, phone index and username claim
      all confirmed gone, its vote kept as the screen promises.)
      NEVER the friend tester (uid npX3HjNEwPWDBzGSzkiiOyGlxJJ2), and NEVER
      BigDog (x4LzZgbbU3a3Odo1xQbz6s24Ied2) - a REAL friend who joined from
      a text invite on 2026-12-06.
- [ ] **Apple reviewer login**: test number +1 650 555 1235 is free again
      (InviteTest1 is gone). Make sure the App Review account still signs in
      with it before submitting.
- [ ] **Real legal review** of the Terms/Privacy page. It is live at
      `/legal` and marked on the page itself as a non-lawyer-reviewed
      placeholder. It is accurate to the product, which is a different
      thing from being sound.
- [ ] **Trademark search on "The Bully League"** before the name gets
      valuable. There is an unrelated `@thebullyleague` Instagram account
      calling itself "TBL Official" — if that is a real business using the
      name in commerce, it may have common-law rights that conflict.

---

## 0b. Audio branding — pick a direction, then buy the asset

**Decided (2026-08-19):** a short sting plays in two places — the last
second of every rendered clip, and the rank-change popup. **No background
music bed** (ruled out, not pending) and **no other in-app sound**, because
every other moment in the app has a hot mic and a sound played there ends
up inside the recording the clip is cut from.

**Nothing is built.** Four directions were synthesised so they could be
heard — regenerate with `node tools/makeStingCandidates.js`, outputs land
in `sting_candidates/` and are gitignored. The producer-tag shape is the
recommendation; **no direction has been chosen**.

**Before launch, in order:**

1. **Listen to the four and pick a direction.** Judge them as an OUTRO, at
   phone-speaker quality, played five times in a row — the one that excites
   on first play is often the one you hate by the fortieth, and you will
   hear this on every clip you ever post.
2. **Get a real asset.** Ship the synthesised sketch (free, and with no
   licensing question at all since it is generated from raw tones),
   commission one (~$50-150, owned outright), or subscribe to Epidemic
   Sound / Artlist (~$15-25/mo, licence usually ends with the
   subscription). **Never use "royalty free" audio pulled from YouTube** —
   that is not a licence, and music is one of the commonest ways a
   marketing account gets muted or struck.
3. **Then the burn-in is a small change** to the render, and the in-app
   half needs an audio dependency de-risked with a real Android build
   first, a mute toggle, and respect for the device silent switch.

**Watch for:** a sting is the kind of thing that seems charming for a week
and grating for a year. If you find yourself muting your own clips, that is
the signal to cut it — the visual watermark is already carrying the
attribution job on its own.

## 1. Switches that ship OFF

Nothing below is live today. Each is a deliberate decision to flip, not an
oversight.

| Switch | Where | Now | What flipping it does |
|---|---|---|---|
| Paywall | `config/monetization.enabled` | `false` | Enforces the whole model: free players get ranked during the window only. **Until this is `true`, nothing else in section 2 can be observed** — everyone already has full access, so day passes, trials and lapsed states are all inert. |
| Day passes | `config/pointsSettings.dayPassEnabled` | `true` | The kill switch. One edit removes the sink if it eats subscriptions. |
| Service notice | `config/serviceStatus.active` | `false` | Your only broadcast channel. See section 5. |

> **The paywall switch is the big one.** Flipping it is the moment the
> economy starts existing. Do it deliberately, and expect to re-read
> section 2 that week.

---

## 2. Numbers that are guesses

All config-tunable without a release. All chosen so the *ratios* feel
right, not because the absolute values are known to be correct.

### Day pass — 500 points
- **Watch:** how often people buy one, and whether buyers ever convert to
  subscribers.
- **Bad sign:** someone buying a pass every few days and never
  subscribing. That's the sink substituting for the product rather than
  sampling it.
- **Do:** raise the price, or pull it with `dayPassEnabled: false`.
- Currently ≈ **3 days** of committed play, or **8 days** of judging alone.
- Deliberately priced high from the start: raising a price later is the
  most damaging pricing move available, lowering one reads as generosity.

### Vote points cap — 10/day
- **Watch both directions.** Too low and honest judges stop being paid for
  real work; too high and it's still farmable.
- **Bad sign (too low):** engaged users regularly hitting the cap.
- **Bad sign (too high):** vote counts far above what the userbase could
  plausibly watch, or clip quality that doesn't track vote counts.
- **Do:** tune `votePointsPerDay`. If farming persists at a sane cap, build
  the **watch-time gate** (below) — it's the second lever and it's designed
  but not built.

### Clip price — 250, first one free
- **Watch:** whether people actually post the clips they get. Clips are
  distribution; a clip nobody posts is a cost with no return.
- **Bad sign:** high grant rate, no social spread.
- **Do:** clips being marketing argues for *cheaper*, not dearer.

### Other economy numbers
| Value | Now |
|---|---|
| Match played / won / vote / daily streak | 10 / 25 / 5 / 15 |
| Referral (battler / spectator) | 100 / 25 |
| Event-window multiplier | 2× |
| Trial length | 14 days |
| Subscription price | $6.99/mo, $39.99/yr — **never tested, no IAP exists** |

### Match format
| Value | Now | Note |
|---|---|---|
| Battle clock | 30s each, chess clock + Yield | (Replaced the old 3×15s rounds.) |
| Opening countdown | 15s, muted | |
| **Silence auto-pass** | **5s** of silence passes the mic (`silenceYieldSeconds` / `firstWordsSeconds`); the last 3s show "Out of material? / Bombing already? Passing mic in 3..." | **CHECK DURING THE BETA (developer asked to be reminded, 2026-11-06).** Built so a floor-holder who goes quiet can't leave everyone in dead air. Watch for: (1) passes firing mid-pause on a comedic beat or for quiet talkers -> raise the seconds (the 3s warning window is a code constant, `_kPassWarningMs`); (2) dead air still happening in loud rooms (bar/music reads as talking, so it never fires); (3) people complaining the floor "got taken". The voice bar is mic level 10/255, the same as the pre-match check. Both numbers are live in `config/matchSettings` (0 disables). **There is no analytics tracking for this yet** - no `firebase_analytics` in the app - so judge it from watching real battles/clips and asking testers, or add a counter of auto-passes per match before the beta if numbers are wanted. |
| Bio reveal | **600s (10 min)** | Long by design; safe because presence heartbeats release an absent opponent. Watch whether people actually use the time or just tap Ready. |
| Event window ("Happy Hour") | 18:00–19:00 Pacific | Name and hours both provisional. |

### Rank thresholds and K-factors
Still explicit placeholders in `functions/rating.js` (`RANK_TIERS`,
`GOAT_POOL_SIZE`, K breakpoints). **These need real rating distribution
data before they mean anything.** Starting rating is 1200 and should land
mid-ladder, not at the bottom — check that it does.

---

## 2b. Beta pass bar — "no hard blockers"

Your call. It's a **floor rather than a bar**: cheap to hit and it tells
you the app works, not that the loop does. Worth being clear-eyed that
clearing it says nothing about whether people come back, whether matches
get judged, or whether anyone shares a clip.

Made concrete so it's tickable:

- [ ] Someone can sign up, complete the tutorial and reach a match without
      help.
- [ ] Two people can complete a full ranked battle on real devices, and it
      settles as `completed`.
- [ ] That battle gets recorded, rendered, and is watchable in the Judge
      tab.
- [ ] A third person can judge it, and the result finalizes with a winner.
- [ ] Rating, wins/losses and points all move as expected afterwards.
- [ ] Nothing on Home, Judge, My Battles, Ranks or Profile errors or
      shows a control that doesn't work.
- [ ] A report submitted from the Judge feed lands in `reports`.
- [ ] Someone can delete their account and it actually goes.
- [ ] **A match survives real-world interruptions (NOT device-tested yet,
      developer flagged 2026-09-23).** Mid-match: exit the app, let the phone
      lock/sleep, or take an incoming call/text. The disconnect rules should
      apply — no-contest if you leave before your first roasting turn, a loss
      if you leave after roasting but before your opponent does (CLAUDE.md's
      Mid-match disconnect/forfeit) — and NEITHER player should end up
      stranded on a dead channel. The peer-to-peer turn state machine
      (host-driven over Agora data streams) is the fragile part here: there is
      no server-authoritative match clock, so a host that vanishes mid-turn is
      exactly the case to watch.
- [ ] **The match-ready recovery works after an interruption.** This IS built:
      queue, then background/kill the app or sit on Home — the match-found
      PUSH fires to the opponent (`notifyMatchFound`) and the Home "Rejoin
      match" banner (`getActiveMatch` + `_ActiveMatchBanner`) surfaces the
      waiting match on return, since a matched queue entry is exempt from
      stale-entry pruning. Verified once via force-stop + relaunch; re-check
      with a real call/text interruption and a genuinely killed process.

> **A path with no live check is a path nobody is checking.** `castVote`
> was found throwing on every call — voting was dead in production —
> because the core-loop regression writes ballots directly to bypass the
> CAPTCHA and therefore never called it. The suite was green throughout.
> When ticking the list above, exercise the real path, not a proxy for it.

---

## 2c. Live tournaments - what to watch on the first real event

Built and verified against the backend, but no live event has ever run.
The failure modes here are all about people not turning up, and none of
them throw an error - the show just quietly does not happen.

- [ ] **Did enough people check in?** The bracket is built from arrivals,
      not entries, and below the minimum it cancels and refunds. If real
      events keep cancelling, the check-in lead (15 min) or the minimum is
      wrong - not the format.
- [ ] **Did the bracket advance between rounds?** Round two opening with a
      24-hour window instead of minutes would end the show after round one
      with the audience still watching, and nothing would error. Verified
      against the backend, but never with real players.
- [ ] **Was 90 seconds enough for the crowd to vote?** Too short and
      results are thin; too long and the show drags. `liveVoteMs` per
      tournament.
- [ ] **Did anyone get forfeited unfairly?** A 10-minute round is not much
      if someone hits a camera-permission prompt. `liveRoundMs`.
- [ ] **Confirm nobody was rushed on the clip decision.** Voting closes in
      about a minute; the objection window is deliberately still a full
      day. If a player says they had no chance to opt out, that split has
      regressed.

All four timings are per-tournament config, so they are tunable between
events without a release.

---

## 3. Never verified with real users

These are not "probably fine" — they are genuinely unknown.

- [ ] **CAPTIONS ON REAL SPEECH.** Every test match transcribed to
      **silence**, because emulators publish no audio. The grouping,
      styling and burn-in are verified with injected cues; the
      transcription itself has never produced a word. **This is the core
      of the flagship paid feature.** One match on two physical devices
      with real microphones settles it.
- [ ] **Watermark legibility on real camera footage.** Only ever seen
      against a bright emulator test pattern. It's white at ~45% opacity
      with a dark outline — needs one look at a real face in real light.
- [ ] **A full two-device match since the recent changes.** Entitlement
      checks, signup ordering, rules and account deletion all moved. The
      server path is regression-tested (`functions/live/coreLoop.js`), but
      two real devices playing a video match end to end has not been
      re-run.
- [ ] **Recording cost at real volume.** ~$0.035 per recorded match. The
      Agora free tier is ~10,000 min/month shared across calling and
      recording ≈ **1,300 recorded matches/month**.
- [ ] **Whether anyone turns up to Sixes and Sevens.** The whole liquidity
      strategy rests on it.

---

## 4. Operational commitments that start on day one

- [ ] **Apple Guideline 1.2: act on reports within 24 hours.** Not a
      guideline — a hard SLA, and repeated failures can get the app pulled.
      The `reports` collection is currently empty; check it **daily** via
      the Firebase console once real users exist. There is no admin
      dashboard by design.
- [ ] **`supportRequests` and `banAppeals`** need the same daily glance.
- [ ] **Profile photos and manual approval are unenforced** (your call for
      the beta). Consequences to expect: bio reveal is text-only, and
      directory cards have no photo. Revisit when signup volume is real —
      manual approval does not scale past what one person can review.

---

## 5. If something breaks

Set `config/serviceStatus`:
```
active: true
severity: "info" | "warning" | "outage"
message: "Video is having a rough time. We know."
updatedAtMs: <current epoch millis>   ← REQUIRED, or nothing shows
```
It appears above every screen. Without `expiresAtMs` it clears itself 24h
after `updatedAtMs`, so a forgotten banner can't become permanent. Also
usable as a broadcast ("no Sixes and Sevens tonight").

---

## 6. Known gaps that only bite with real users

Each is a deliberate accepted limitation, not a bug. Listed so that if it
happens, you know it was foreseen and roughly what the fix is.

| Gap | Fix if it happens |
|---|---|
| No homoglyph defence on usernames (`PIayer` vs `Player`) | Claim a second aggressively-normalised key — costs blocking legitimately distinct names like `Mark`/`M4rk` |
| No "who can challenge me" setting | Blocks + 3-outstanding sender cap + 1h expiry are the current defence |
| A clip published *after* voting closed can't be preference-opted-out — only reported as harm | One config change |
| Daily **skip** allowance resets on UTC midnight (5pm Pacific), unlike everything else | Switch to the Pacific day key the streak and quests already use |
| No watch-time gate before voting | Designed, not built — the second lever against vote farming |
| Push notifications land on FCM's fallback channel, showing as "Miscellaneous" in system settings | Needs native channel creation |
| Matchmaking pairing transacts on the whole per-mode queue node | Shard by tier band when concurrency makes it hurt |
| Tournament entries are points-only | Entry fees carry cash value — re-examine minting them before cash prizes activate |

---

## 7. Cost tripwires

| Meter | Free allowance | Roughly |
|---|---|---|
| Agora (calling + recording, shared) | 10,000 min/month | ~1,300 recorded matches |
| Speech-to-Text | — | ~$0.066 per captioned clip — the dominant clip cost |
| Render (ffmpeg) | — | ~$0.003 per clip |
| Firestore writes | 20k/day | Scheduled jobs are fixed-cost; client polling is not |

Captioning is rationed to a weekly top-10 (hard cap 15) precisely because
it is the expensive stage. **If clip costs spike, look at how many are
being captioned before anything else.**

A viral day of 5,000 recorded matches costs roughly **$175** — the free
tier is small but the paid rate is cheap. That is a very different risk
profile from what the original planning assumed.

**If the friend-challenge loop takes off** (CLAUDE.md, "Friend Challenges as the Growth Engine"): watch Agora call minutes (friend battles are calls only, not recorded), phone-verification SMS spend, and the report queue. Any cash incentive must have a hard budget cap that switches itself off.

---

## 8. First-week questions worth asking deliberately

- Does anyone open the app when there's nobody online — and do they use
  solo practice or leave?
- Do friend challenges get used more than random matchmaking? (With a
  small group they should.)
- Do matches get judged at all, or do they close unjudged? Vote confidence
  means an unjudged match barely counts.
- Does anyone finish a battle and immediately want the clip?
- What's the first thing someone asks you that the app should have
  answered itself?
