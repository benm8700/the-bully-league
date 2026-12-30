# Live Roast Battle App — Project Context

This file gives Claude Code full context on this project. Read this before starting any work.

> **See also `LAUNCH_WATCHLIST.md`** — the post-release checklist: which switches ship OFF, which numbers are guesses and what to watch them for, what has never been verified with real users, and the daily operational commitments (Apple's 24-hour report SLA). Keep it updated as those items are settled; it quotes real config values, so it lives in the repo beside them rather than anywhere they can drift apart.

## ⚠️ CURRENT STATE OF THE APP — READ THIS FIRST (verified from the code, 2026-11-06)

**This section is authoritative and overrides everything below it.** The rest of this file is a long decision history; much of it describes earlier versions (3×15 alternating rounds, "Sixes and Sevens"/"Daily Gauntlet", tournament-only live watching, the Elite League, the gauntlet/climb/swiss tournaments, a mandatory tutorial). Those are GONE. When this section and an older section disagree, this one wins - and when in doubt, **read the code, not this file**, before describing how the app works to the developer. This was rebuilt by reading the code directly after the Windows -> Mac move; keep it current when behaviour changes.

### Live on/off switches (Firestore `config/*`, checked 2026-11-06)
- `config/abilities.enabled` = **false** (power-ups off)
- `config/tournament.enabled` = **false** (Main Stage off; Home shows it as a "CLOSED" room)
- `config/monetization.enabled` = **false** (no paywall; every battle check passes)
- `config/eventWindow`: name **"Happy Hour"**, 6-7pm Pacific, enabled
- `config/improvPrompts.perMatch` = 3

### Platforms
- Android: built and device-tested throughout.
- **iOS: set up 2026-11-06** on the Mac mini (Flutter 3.47.9, Xcode 27.2). Bundle `com.bullyleague.app`, team `MW2XN6UY2K`, Push Notifications capability, APNs key uploaded to Firebase (dev + prod). Build 1.0.0 (1) uploaded to App Store Connect / TestFlight. Firebase test phone numbers `+1 650 555 1234` and `+1 650 555 1235` (code `123456`) exist for testing; the second backs the **AppReviewer** account for Apple's reviewers. Only sign-up/login has been verified on iPhone so far - battles, intro recording, clip playback and pushes are still to test on iOS.
- Debug builds on iPhone must be launched from Xcode/flutter (iOS 14+ rule). `FlutterDeepLinkingEnabled=false` in Info.plist so Flutter never swallows the Firebase reCAPTCHA return link.

- **Android on the Mac (set up 2026-11-07)**: Android SDK installed via Homebrew (`/opt/homebrew/share/android-commandlinetools`, JDK 17 at `/opt/homebrew/opt/openjdk@17`). The Mac's Flutter 3.47.9 refuses AGP below 8.11.1 and Kotlin below 2.2.20, so the pins moved **AGP 8.9.1 -> 8.11.1** and **KGP 2.1.0 -> 2.2.20** (still below AGP 9, the real Agora limit). The debug APK builds and runs on a moto g 2026; the Android age-signals plugin now at least builds. Older notes below quoting 8.9.1 / 2.1.0 are superseded.

### Navigation (rebuilt 2026-11-11, developer's calls)
- **No tab bar.** Home is the only root page (`lib/screens/home/main_shell.dart`). Everything else is a pushed screen with a back arrow: Profile (tap the Home rank card), the Leaderboard (the Leaderboard tile or the card's #rank side), Judge (the JUDGE door; `WatchFeedScreen` draws its own back button), My Battles (inside Profile, "See all").
- A **swipe pager** (Profile <- Home -> Leaderboard) and a **crest bottom bar** were both built and rejected the same day ("too easy to accidentally swipe", "skittish"). The crest bar widget (`lib/widgets/nav/crest_nav_bar.dart`) and `_MyPhotoButton` are kept unmounted. Do not bring back swiping without asking.
- `MainShell.go(i)` / `MainShell.goPage(p)` still exist so old call sites work: they push the screen.
- **The app is locked to portrait (2026-11-12, developer: "no reason to have it go sideways")**: `SystemChrome.setPreferredOrientations` in `lib/main.dart`, `screenOrientation="portrait"` in AndroidManifest, portrait-only in Info.plist (iPad too, with `UIRequiresFullScreen` so Apple accepts a portrait-only iPad app).

### Home, top to bottom (`lib/screens/home/home_screen.dart`, as of 2026-11-11)
1. App bar: centred crown + wordmark, bell (notification settings). No avatar (moved into the rank card).
2. Neon alert strips (slim, `NeonAlertStrip` / `IncomingChallengeStrip` in `lib/widgets/incoming_challenge_card.dart`): battle ready ("BATTLE NOW" pill), in-queue (purple), incoming challenge (ACCEPT pill; tapping the row reopens the challenge pop-up). Then the other self-hiding banners.
3. Three doors: **ROAST A FRIEND** · **RANKED** (Happy Hour strip on top) · **JUDGE**.
4. **MAIN STAGE** marquee (`main_stage_marquee.dart`): shows a **CLOSED** stamp (greyed, comedy-club "room is closed") whenever `config/tournament.enabled` is false OR it is the off-week phase; disabled tap says "The room is closed for now."
5. Shortcut row: Daily Challenges · Free Rewards · **Leaderboard** (replaced the streak tile).
6. **Compact rank card docked at the bottom** (`PlayerStatusCard(compact: true)`): your selfie (gold ring, initials fallback), TITLE + crest, XP bar, "N XP to <next title> · 🔥 judging streak", GLOBAL #rank. The FULL card (big crest, title · numeral, exact XP, points, streak) sits at the top of Profile. The pre-change Home is recorded in memory as a revert point.

### Streaks (built and deployed 2026-11-11)
- **Judging streak, daily** (`functions/voteStreak.js`): one vote a Pacific day. NEW: a day on which the player opens Judge and the SERVER finds nothing to judge keeps (continues, never starts) the streak, no points (`getWatchFeed` -> `keepStreakOnEmptyQueue`).
- **Ranked streak, weekly** (`functions/rankedStreak.js`, hooked in `completeMatch`, ranked only): consecutive Pacific Monday-Sunday weeks with a completed ranked battle. Weekly because a daily ranked streak would break on empty queues. No points.
- Both shown on Profile (tiles); only the judging streak on Home. `voteStreak` and `rankedStreak` are server-only in `firestore.rules` (voteStreak was client-writable before). Client reads them through `lib/core/streaks.dart` (shows 0 once lapsed).

### Visual system v2 - DECIDED + BUILT 2026-12-29 (committed 2026-12-29, checked on the emulator; not yet in a TestFlight build - build 19) (supersedes the neon notes below where they conflict)
After two testers (one a product engineer) said everything glows and competes: calm dark base, ONE main button style, activity colours as signposts. Mockup: claude.ai artifact "Two-accent colour mockup" (Version 2 row + "Which pink?").
- **Brand/action pink = #FF2E9A** (magenta-leaning; replaces #FF2E7E, which read like a dating app). Solid, no pink-to-purple gradients. **No flame icons on buttons** (crown or mic instead).
- **Three button styles everywhere**: main (solid pink, 52px pill, one per screen), secondary (dark grey #17141C, thin #3A3343 outline, 44px), text link. Gold main button only on reward screens.
- **Activity colours = signposts only, never buttons**: Roast a Friend pink, Ranked purple #B64DFF, Judge green #2EE59D, rewards/Main Stage gold #F4C838. Used on a door's icon + coloured edge (developer chose coloured edges over fully grey), battle-type chips, section labels. Blue dropped.
- **Home/Battle doors (revised 2026-12-30, developer's call)**: v2 had shrunk the doors into full-width list rows; they are back to BIG centred doors (116px tall, big icon + big title centred, 2x line on top, subtitle at the bottom, "?" corner) but calm: no glow/gradient, thin coloured edge, icon AND title in the activity colour. Width fills the screen with the same 16px margins as the cards below, so every edge on Home lines up. Titles scale down to fit (two-line titles on the Battle screen).
- **RIFF OFF (renamed from "Face-Off" 2026-12-30, developer's call: a roast battle is also a face-off, so the old name said nothing)**. The game where both players riff on the same surprise prompts at the same time. Every user-facing string says Riff Off / RIFF OFF / Riff Offs, and "Roast Battle" is capitalised everywhere players read it. Dart code names were renamed too (`kRiffOffCyan`, `isRiffOff`, `RiffOffChallengeTag`, `riffOff` board). Kept on purpose because they are stored data or a live switch, and renaming them would break things: mode `improv`, `format: "improv"`, `improvRating` / `improvWins` / `improvLosses`, `improv_match_screen.dart`, and the `config/faceOff` doc (the Riff Off on/off switch). Everything below this line that says Riff Off was written as "Face-Off" at the time.
- **RIFF OFF CLIP OVERLAY - BUILT 2026-12-30 (approved mockup "Riff Off clip mockup" v2), render NOT deployed / not tested on a real Riff Off yet**: `functions/riffStrip.js` burns into the sequential Riff Off clip ONE slim box at the very top (crown logo inside it on the left, RIFF ON · PROMPT n/3 + dots, seconds left, the prompt, a thin draining cyan bar), a player plate bottom-left (picture or initials, name, SET n OF 2, red/blue gel edge), and a ~1.5s card between the sets ("Now: <name>", same 3 prompts) on #0D0B10 instead of the old 0.75s black beat. Captions sit just above the plate. Prompt timing = the HOST phone's `turnLog` kind 'riff' (`improv_match_screen.dart` `_promptLog`, one entry per prompt start + an end entry; `sanitiseTurnLog` accepts it) against each performer's recording start (`performer.t0`). No log (older app / guest-only) = the box shows "Same prompts, same time", never a guessed prompt. A blurred player gets "Player n" and no picture. Developer's picks: keep the card, show names, set 1 always first. Verified with a synthetic ffmpeg render.
- **New-player intro (2026-12-30, developer's wording)**: 3 cards shown once after "Before you roast" - Battle (pink), Judge (green), "Prove yourself. / Become known." (gold, LET'S GO). `BattleRulesScreen(mode: 'intro', onDone)` mounted as a gate in `lib/app.dart`; only for accounts created after `BattleRulesScreen.introCutoff` (2026-12-30 UTC); writes `users.introSeenAt`. Replay: "Quick tour of the app" on How it works. The website homepage carries the developer's sentence (incl. "win money and prizes" - flagged: not live in the app yet).
- **Glow only for moments**: your turn, last word, TIME!, LIVE, a win. Never on cards, borders or menus. Battle screen keeps its neon.
- **Burned-in clip strip uses the new colours** (pink #FF2E9A, Ranked purple #B64DFF in `functions/clipStrip.js`), deployed 2026-12-29; older clips keep the old pink.
- **First-battle rules click-through** (`battle_rules_screen.dart`): 3 big cards before your first ranked and first friend battle (`users.rulesSeen.<mode>`), replayable from a Rules button on the camera check, bio reveal and How it works; the rules are no longer under the countdown, and the turn flash says "ROUND n OF 3 · 15 SECONDS".

### Visual system: "neon" (2026-11-11, developer: "make it all uniform")
- `NeonActionButton` (`lib/widgets/neon_action_button.dart`): the lit pink gradient pill for a screen's ONE main action (Send challenge, Accept). `compact: true` = 52px.
- `NeonDialog` (`lib/widgets/neon_dialog.dart`): drop-in for `AlertDialog`; EVERY stock pop-up now uses it (neon ring + glow, display-font title, FilledButton -> pink pill). `showNeonSheet` wraps `showModalBottomSheet` the same way (`gold: true` for reward surfaces - Free Rewards is all gold). Use these for anything new.
- Big neon back button everywhere (`lib/widgets/big_back_button.dart`, via `ActionIconThemeData` in the theme; AppBar toolbarHeight 64 so the glow isn't clipped).
- Neon switch theme (pink track + check) and neon notification cards (bell screen).
- Colour language: pink = action/battles, gold = rewards/prizes, green = judging, purple = identity/Main Stage, blue = info.
- **Battle screen = a broadcast (2026-11-12, concept A "Fight Night scorebug", developer: "this needs to be a show")**. `lib/widgets/match/battle_scorebug.dart`: a scorebug across the top (your plate left, theirs right, VS + pulsing LIVE), the self-view tight under it on the right, both hugging the top for max video (glows pink while you hold the mic), the neon pass pill beside the self-view (kept at the top for the camera eye line), a purple `WarmupRing` for the warm-up, and an `EndStamp` ("TIME!" / "DEAD AIR") for 1.4s before the verdict. **One timer language**: every countdown is a lit plate with a big display number and a draining bar; colour = moment (purple waiting, pink live, red dead-air warning "PASSING IN 3" on the same plate, gold final word). Mockups: claude.ai artifact "Battle Screen Show Concepts". Used by regular/friend battles AND the Main Stage battle (`main_stage_battle_screen.dart`: same scorebug, ring countdown, TIME! stamp; its one action pill beside the self-view is contextual - Pass the mic while you hold it, Interrupt (orange-red) while they do, Drop the mic (gold) once they're out of time). Riff Off (`improv_match_screen.dart`, locked) not yet converted.
- **WATCHER STRIP - BUILT 2026-11-15 (approved mockups "Watchers · rapid rounds strip" + "A · names on the video" in the Battle Screen Show Concepts canvas), NOT YET DEVICE-VERIFIED.** `lib/widgets/match/watch_strip.dart` on `live_viewer_screen.dart`: a 40px strip in the gap BETWEEN the two stacked videos (never over a face; the middle is also the one area TikTok/IG never cover when a clip is reposted, so it's what gets burned into clips later). Rapid rounds: turn clock (pink, gold + "LAST WORD" on turn 6, purple "STARTS IN" countdown) left, stacked logo centre, ROUND n/3 + dots right. Main Stage: gold edge + glow, both chess clocks (holder's pink). **No names and no arrow in the strip** (developer: long names got cut off; the glow already shows the speaker) - each player's FULL name + Follow sits on their own video beside the strip (top player's at the bottom of their video, bottom player's at the top), glowing pink (gold on the Main Stage) with the video border while they hold the mic; Main Stage rank (#1-#4, from `mainStageShow.seeds`) in gold before the name. Title bar: pulsing dot + "LIVE · RANKED" (purple) / "LIVE · MAIN STAGE · SEMI-FINAL|FINAL" (gold) + watcher count. Fed by the host's `ms_state` (+ `warmup` / `ms_countdown`) over the Agora data stream - `SpectatorService.messages`; that audience members receive it is NOT yet verified on devices. Only ranked battles are live-watchable (`liveWatchable` is set for ranked only).
- **BATTLE-TYPE LABEL (2026-11-15, developer: "so the judges know exactly what type of play they are judging")**: `battleKindLabel`/`battleKindColor` in `watch_strip.dart`, colours matching the Home doors: RANKED purple #B64DFF, ROAST A FRIEND pink-red #FF2E7E, RIFF OFF teal, MAIN STAGE · SEMI-FINAL / FINAL gold. Shown as the Judge feed chip (top-left of the clip while judging, `feed_page.dart` `_kindBadge`) and the live watcher title.
- **CLIP STRIP - BUILT 2026-11-15, DEPLOYED, DEVICE-VERIFIED 2026-11-16 (names version) on a real emulator-vs-Moto friend battle (clock, rounds, lit name, LAST WORD, TIME! all correct; captioned/trimmed cut, Main Stage strip and iPhone not yet tested) (approved mockups "Clip · ranked, reposted on TikTok" + "Clip · Main Stage Final")**: the corner watermark is OFF (`WATERMARK_ENABLED = false` in `functions/highlightRender.js`, deployed 2026-11-15, developer: "remove the watermark"). Replaced by the watcher strip burned into the VERTICAL clip on the seam (`functions/clipStrip.js`, ASS events appended to the caption file + the crown/wordmark overlaid in its centre): turn clock (pink / gold LAST WORD / purple GET READY + TIME!), ROUND n/3 + dots, draining bar, **no names (2026-11-18): each player's selfie in a circle in their video's left corner against the strip** (`avatarSpots`, 100px at x 124; ring glows pink while they talk, gold on the Main Stage; initials disc if no photo; photo circle-cut + overlaid by ffmpeg), the strip held 30s past the measured end (audio outlasts video), Main Stage = gold strip, both chess clocks, "MAIN STAGE · <round>" tag, #seeds. NOT in clips: LIVE, watcher count, Follow, battle type (except Main Stage). Everything sits in a centre column (sides get cropped in-app; TikTok's buttons cover the right from mid-height). A blurred player's name is hidden. Captions moved from the centre to just under the bottom name when the strip is on. The clock comes from the HOST phone's `TurnLog` (`lib/core/turn_log.dart`, every state change with wall-clock ms), sent as `turnLog` with completeMatch, shifted onto the server clock and stored as `match.turnLog`; placed against the recording's Agora UTC segment times. No log (older matches / older app) = strip + logo + names only. Dead-air cuts can make the clock jump ~2s mid-turn (accepted). Landscape and Riff Off renders get no strip and (with the watermark off) no logo. **Judge feed (rebuilt 2026-11-18, device-verified on the emulator)**: no right-hand button column and NO SCRUBBER (it let judges drag to the end to unlock the vote and took space from the faces) - the clip plays once, holds the last frame, and a small replay button shows only at the end; hold anywhere to pause. Each player's picture is drawn exactly over the burned-in one (white ring + red/blue badge, + turns to a check once you follow); tapping it opens a small FOLLOW BUBBLE beside it (name, Follow/Following right there, "View profile"), opening away from the strip. Report = a flag at the strip's right end. Pick = tap a half (coloured outline); the action is a flat "Vote for <name>" pill at the bottom of the PICKED half, greyed until the clip has played to the end. EMOJI RATINGS ARE OPTIONAL (castVote accepts none/one/both, only given ones count): a small "Rate" chip beside each picture fans the emojis out; picking one folds back to the pick. Voting advances to the next clip instantly (ballot sent behind it); judges never see the tally (participants do). Post-vote / status notices are `NeonNote` cards (lib/widgets/neon_note.dart), low on the screen and tap-through so the pictures stay reachable; snackbars app-wide are neon-edged. The clip strip has a turn CARET left of the clock pointing at whoever holds the mic (also on the live watcher strip; ClipScrubber elsewhere now moves smoothly). The renderer change is DEPLOYED 2026-11-18 but no real battle has been rendered with it yet. Battle screen: Done moved to the bottom (thumb). Public profile (`performer_profile_screen.dart`): neon backdrop, gradient-ring hero picture, Followers + Global rank card, no "Study them" heading, bigger name/rank.
- **Main Stage semi-final / Final "make it feel big" - MOCKED UP, NOT BUILT (2026-11-15)**: semi-final gold title card on the countdown ("battle 1 of 2 · winner goes to the Final"), the Final walk-out (gold frame around the whole screen for the whole battle, spotlight, trophy, THE FINAL in gold), ADVANCES / CHAMPION (confetti) end stamps. Awaiting the developer's call.

### Clips + beta, 2026-11-19 (device-tested iPhone vs emulator)
- **Clips start on round 1**: the recording still starts ~4.5s early (camera warm-up; an iPhone's stream stutters then plays ~1s at double speed there), and the renderer cuts everything before the first live turn (`applyHeadCut` in `functions/trimSilence.js`, `firstTurnOffsetSec` in `clipStrip.js`), through the same keeps/trim path as dead-air trimming so captions and the strip move with it. Output pinned to 30fps (`-r`) - trimmed renders had fallen to 25fps.
- **Strip clock freeze fixed**: a turn whose log started at 14999ms froze at 0:15 for the whole turn (float error in `tickSpans`, now integer ms).
- **Friend battles**: accepting a new challenge abandons any older unfinished friend match between the same two people (`supersedeOldFriendMatches`, reason `superseded`) - a dead "both ready" match used to be handed back by Home's rejoin banner forever.
- **iPhone camera/mic permission**: `requestCameraMic()` (`lib/core/camera_mic_permission.dart`) skips the request when already granted and polls status; the plugin's request() can hang on iOS (3-minute spinner on the pre-match check).
- **Public TestFlight beta**: see LAUNCH_WATCHLIST §0. Android: parked until the iPhone launch is close (developer's call); Google requires a 12-tester / 14-day closed test first.

### Friends from contacts + private phone numbers (2026-11-19, build 12)
- **Phone numbers are server-only now**: `userPrivate/{uid}` (number) + `phoneIndex/{sha256(E.164)}` (uid), both closed to clients in firestore.rules. Profiles (`users/{uid}`, readable by every member) used to carry `phoneNumber` - a harvestable leak. `contactMatch.js` (`indexPhone`, `uidForPhone` with a legacy fallback, `phoneForUid`, `forgetPhone` on account deletion). Accounts migrate themselves: the app calls `finalizePhoneSignup` once per account load (lib/app.dart), which indexes the verified token number and strips any copy from the profile.
- **Roast a Friend > "Find friends from contacts"** (`contacts_invite_screen.dart`, package `flutter_contacts`): explainer before the OS prompt, numbers normalised + sha256-hashed ON THE PHONE (`lib/core/contact_hash.dart`, must match the server), `matchContacts` returns findable members and stores nothing; limits 20 calls / 3000 numbers a day per account (`contactMatchLimits`). Members get Challenge, others Invite (same SMS path as typing a number, one at a time from the player's own Messages).
- **Settings > Privacy**: "Let people who have my number find me" (`contactDiscoverable`, absent = on). Off also makes a TYPED number answer as "no account" (challengeFriend).
- Device-tested on the emulator with fake contacts. App Store privacy label needs "Contacts - App Functionality, not linked, no tracking".

### Pop-ups (2026-11-11)
- **Incoming challenge pop-up** (`lib/widgets/challenge_popup.dart`): full neon challenge card, Accept / Not now; once per challenge per session; banner stays as the reminder. Decline lives on the Roast a Friend screen ("No thanks").
- **One pop-up queue** in `MainShell._runPopups`: challenge -> tournament finale -> rank change -> badges -> fame -> feedback. Runs on launch, every return to Home (`RouteAware.didPopNext`), app resume, and when a new challenge arrives - and ONLY while Home is the top route, re-checked before each one. Matters because those pop-ups mark themselves seen on the server when asked; previously they only ran once at launch and could be lost behind a battle.

### Sign-up and first battle
- Sign-up: username, email, password, confirm, mobile number -> SMS code -> email/password account with the phone linked -> `setUsername` + `finalizePhoneSignup` (run in parallel). A "Setting up your account..." screen covers the server tail. One account per phone number; a duplicate number rolls the new account back and shows "That phone number is already on another account." Login is email + password.
- `AuthGate` (`lib/app.dart`) creates its auth stream ONCE and keeps `SignupScreen` mounted while `signupInProgress` is true - both were needed to stop sign-up errors vanishing (fixed 2026-11-06).
- One-time **"Before you roast"** 18+/content acknowledgement (`ContentPolicyScreen`, flag `contentPolicyAcceptedAt`), with a "Read the full rules" link to the How it works screen.
- **No tutorial gate.** The tutorial only runs from How it works -> "Walk me through a battle".
- **Age verification (built 2026-11-06)**: `PlatformAgeVerificationService` (`lib/core/services/age_verification_service.dart`, package `age_range_signals` 0.10.1) asks the store at the start of sign-up with one gate at 18. Google Play Age Signals on Android, Apple Declared Age Range on iOS 26+. Store says **under 18 -> hard block, no account**; **18+ -> allowed**; **no answer** (most US users today: uncovered region, declined, older iOS, sideloaded build, any error) -> allowed, and the person self-attests on "Before you roast"; Android **verificationRequired** -> told to verify in the Play Store and stopped. The outcome is stored as `ageAssurance: 'platform_signal' | 'self_attested'` on the user doc (no birthdate). iOS needs the **Declared Age Range capability** on the App ID (entitlement is in `Runner.entitlements`; without the capability Xcode silently strips it and every iPhone user falls back to self-attestation). Android build with the new plugin NOT yet verified (no Android SDK on the Mac; requirements match the AGP 8.9.1 / KGP 2.1.0 / compileSdk 36 pin).
- **RANKED SETUP + BATTLE CARD (2026-11-14, developer's design)**: the first Ranked tap opens `RankedSetupScreen` (`lib/screens/onboarding/ranked_setup_screen.dart`), one question per screen: name -> where you're from (City & State optional + **Country** picker, `lib/core/countries.dart`, ISO code in `profile.country`, pre-filled from the phone's region) -> selfie -> intro video -> about me (skippable) -> "Setup complete / You may now enter The Bully League" -> straight into the ranked flow. Only missing steps show (`setupStepsNeeded` in `lib/core/battle_card.dart`; `profile.rankedSetupDoneAt` marks the one-time questions done; intro + selfie stay required forever). Username/password stay at sign-up (friend battles need an account). The name/location/about form is OFF the Profile page; it lives in **Settings > Battle card** (`battle_card_screen.dart`): name, city and country can CHANGE once every 30 days (`profile.battleCardChangedAt`), clearing or filling a blank is always allowed (privacy/safety), about me any time. The 30-day lock is client-side only (profile fields are client-writable) - add a rules check if it gets abused. Location shows only to a matched opponent (bio reveal + battle plate).
- Before a ranked/tournament battle you need an approved **60s intro video AND a face selfie** (checked at the PLAY tap and again in `enterQueue`). Then recording consent (with the live-watch toggle) -> camera/mic check -> queue.

### Regular ranked battle (`lib/screens/match/match_screen.dart`, `functions/matchSettings.js`)
- Random stranger, paired close to your hidden Elo (tier band widens while waiting).
- **RAPID ROUNDS format (2026-11-14, developer's call after a real friend test found the 30s chess clock unintuitive and full of dead air)**: **3 rounds of alternating turns, each turn up to 15 seconds** (`roundCount` × 2 turns of `roundLengthSeconds`, both from `config/matchSettings`, stamped at pairing). **Unused time never carries over.** A turn ends on **Done**, on silence (below), or when its 15s run out; the battle ends after the 6th turn (whoever goes second gets the **last word**, shown gold with a "Drop the mic" button). No interrupts, no shot clock. Engine: `turnCount` mode in `lib/core/main_stage_battle.dart` (Dart only; the Main Stage keeps the chess clock with interrupts on its own screen). Regular AND friend battles (both use `match_screen.dart`). One overall crowd vote decides it. **NOTE: abilities' Interrupt/Instant Interrupt do nothing in rapid rounds** - revisit before switching abilities on.
- **Battle HUD (2026-11-14, approved "Final" mockup in the "Battle Screen Show Concepts" artifact)**: ONE plate top-left (`lib/widgets/match/turn_plate.dart`): "YOU · ON THE MIC" / "<USERNAME> · ON THE MIC" / "· LAST WORD", the turn clock, a stack beside it (your turn: "vs <first name or username>"; their turn: first name if set) over city/state over country (blanks dropped), and ROUND n/3 with dots. Selfie in the top-RIGHT corner, Done / "You're up next" under the plate, all hugging the top. Pink = your turn, dark = theirs, red "TALK TO KEEP IT" = mic about to pass, gold = last word. Handoff flash "YOUR MIC · ROUND 2 · GO" / "THEIR MIC" with a buzz + click (local only); last 3 seconds of your turn: bigger glowing number, pulsing edge, a tick per second. The countdown shows the 3 rules under the ring. The old two-clock `BattleScorebug` is now only used by the Main Stage.
- Mics: muted from the moment you join, muted through the opening countdown, then only the floor-holder's mic is open.
- **Silence auto-pass (2026-11-14 rapid rounds: once you've spoken (~0.6s of real voice; the first 0.8s of a turn is ignored so the handoff and speaker bleed don't count), 2s quiet shows "TALK TO KEEP IT" and 3.5s passes the mic - `afterSpeechWarnMs`/`afterSpeechPassMs` in `config/matchSettings` (server-tunable since 2026-12-17, build 16+); never speaking still passes after `firstWordsSeconds` (5). The older text below describes the chess-clock version)**: (built 2026-11-06) while you hold the floor, your own phone listens to your mic; after **5s** of silence it yields for you (`silenceYieldSeconds` once you've spoken, `firstWordsSeconds` if you never start - both 5). The first 2s show nothing (a normal pause); the last 3s turn the Yield button red with a countdown: "Out of material? Passing mic in 3..." or, if they never spoke, "Bombing already? Passing mic in 3...". Talking again cancels it. (Real roast battles have no silence rule - the crowd punishes dead air - so 5s is a judgement call to tune in the beta.) Skipped when the opponent has no time left. Both numbers live in `config/matchSettings` (0 = off). Regular and friend battles only - NOT the Main Stage. On the LAUNCH_WATCHLIST beta check list.
- **Dead-air end (2026-11-12, developer's rule)**: a pass by a holder who made no sound that turn is a "silent pass" (tagged by their own phone). **Three silent passes in a row ends the battle** (A silent, B silent, A silent again) with `endReason: 'dead_air'` and a "Dead air" snackbar, then the normal verdict/judging. Any pass with speech, or an interrupt, resets the count. Counted in the shared battle state (`silentPasses`, `kDeadAirSilences` in `lib/core/main_stage_battle.dart`), client-only - no server change. Before this, two silent players ping-ponged the mic for ~a minute until both clocks drained.
- Opening: a **15-second MUTED countdown** (code name "warmup") that reveals who goes first (coin flip from the matchId; Go First/Go Second abilities override). Both players can mutually skip it; the paid Skip Warm-Up ability ends it on one tap.
- Leaving: before the battle, both leaving cancels it; mid-battle, a player who leaves or whose heartbeat goes stale for 15s forfeits (opponent wins with full rating, no vote). Leaving during the countdown = no contest. No contests show as **NO CONTEST** in My Battles, never "draw".
- **Locked phone / leaving the app (2026-11-13, developer's calls, device-tested)**: locking the phone keeps you in the video call, so it used to go unnoticed (a locked host froze the battle at 0). Now (`match_screen.dart`): **during the countdown, leaving the app ends the match at once as a NO CONTEST** for both (`leaveMatch` cancel; nothing is at stake yet). **During the battle** the phone says `away`, stops its heartbeat, and each phone sends `here` every 2s; the opponent sees "Opponent disconnected" and gets the 15s grace - back in time and the battle carries on, otherwise the usual forfeit loss (never a no contest: that would be a free escape from a losing battle). If the clocks run out first it goes to the judges. A guest also treats the host as gone if its clock broadcasts stop for 5s. The server counts a battle as reached when BOTH phones heartbeat, not only when both tapped "I'm ready" (the bio reveal can time out). Ranked only for the in-battle part; the Main Stage is untouched (below).
- **Main Stage disconnects - DECIDED, NOT BUILT (2026-11-13)**: tournament battles need leeway, unlike ranked (no "just queue again"). Planned: a 60-90s reconnect window with BOTH clocks paused and a "waiting for X" card for watchers, a founder override (wait longer / restart / award), forfeit only when the window runs out. `main_stage_battle_screen.dart` has no disconnect handling today. Build before switching the Main Stage on.
- **Live watching**: an everyday ranked battle can be watched live when BOTH players have the live-watch toggle on (recording consent screen, **default ON**). Watchers find them in "Live now" on the Vote tab. Votes are only accepted after the battle ends.

### Power-ups / abilities (`functions/abilities.js`) - built, switched OFF
Interrupt, Instant Interrupt, Tomato, Fart (opponent's phone only, not recorded), +5s Extend, Go First, Go Second, Skip Warm-Up. Bought with spendable points (150-2000), some free per match for subscribers, rank-gated by career XP, chosen in a loadout on the bio reveal. Free (but still rank-gated) in friend battles. Never allowed on the Main Stage.

### Riff Off rollout + one Battle door - BUILT + DEPLOYED 2026-12-29 (server live, ranked Riff Off ON, build 19 not sent yet)
- **Home = two big doors: BATTLE and JUDGE.** BATTLE opens `BattleChooserScreen` (`lib/screens/battle/battle_chooser_screen.dart`): Roast a Friend (pink, first - growth engine) · Ranked Roast (purple) · Ranked Riff Off (cyan `kRiffOffCyan` #22D3EE). Ranked Riff Off is greyed COMING SOON whenever `config/faceOff.enabled` is false (switched ON 2026-12-29; build 18 shows it in its old Ranked chooser sheet). The old Ranked-door chooser sheet is gone.
- **Friend Riff Off**: the Roast a Friend screen has a Roast Battle | Riff Off switch beside "Keep it private". Stored as `format: "improv"` on the challenge / phoneChallenge / match; the match stays `mode: "friend"` (no rating, points or record; same private/drop rules), gets Riff Off timings (`getMatchSettings("improv")`) and server-picked `improvPrompts`. Crossed challenges only merge when the format matches. Missing format = "roast" everywhere (old clients/challenges). Client: `MatchPairing.format` / `isRiffOff`, `startChallengeMatch(format:)`, PreMatchScreen routes to `ImprovMatchScreen`; RIFF OFF tag on incoming cards; Judge feed / My Battles label "RIFF OFF · FRIEND"; render + review-video treat `format: "improv"` like improv.
- **Rankings**: Riff Off already had its own hidden `improvRating` + `improvWins/Losses` (feeds the title via points, never roast rating, Global rank, GOAT or Main Stage). NEW: a RIFF OFF tab on the Leaderboard (position + Riff Off record only) and the Riff Off record on profiles. Still ONE title.
- Riff Off rules cards (`BattleRulesScreen` mode 'improv', shared by ranked and friend Riff Offs).
- **Riff Off screen uses the roast battle's parts** (developer: keep it all looking the same): the same `TurnPlate` top-left ("RIFF OFF · YOU'RE ON", smooth clock, PROMPT n/3 dots, cyan edge, "vs <name> · ● riffing now" since you can't see them), the prompt as the big card under it, `MicFlash` "PROMPT 2 · GO" with a buzz, the last-3-seconds pulse + haptic ticks, the purple `WarmupRing` countdown, and the TIME! `EndStamp`. Your own camera fills the screen. NOT device-tested.
- 100 prompts in `functions/improv.js` DEFAULT_PROMPTS (also loaded into live `config/improvPrompts` 2026-12-29).

### Riff Off (mode `improv`, `lib/screens/match/improv_match_screen.dart`)
3 prompts × 15 seconds, both players riff on the same prompt **at the same time and blind** (you only see/hear yourself). A **15-second muted countdown** comes first (added 2026-11-06; recording starts 3s before it ends so clips don't open on silence). One overall crowd vote; its clip plays the two sets back to back. Separate hidden `improvRating`; counts toward career XP, never roast rating or the Main Stage. **Locked on Home** for now.
- **FUTURE IDEA (2026-11-07, developer, not a priority): Riff Off prompts written by the judges, or even a live audience**, instead of only the stock `config/improvPrompts` list. Riff Off only, not regular roast battles. Came out of a "Judges' Lounge" brainstorm (a daily one-liner prompt game for when the Vote tab is empty), where the best audience-written prompts could feed Riff Off. Not designed. Things to solve when it's picked up: prompts are user-written text, so they need moderation, a report path and Apple's 24h report SLA; prompts must target situations or made-up people, never real users; and someone (founder or a vote) has to pick which prompts go into a battle.

### Roast a friend (mode `friend`)
Same RAPID ROUNDS format as ranked (3 rounds × 15s turns, since 2026-11-14) against a specific person, challenged by phone number (text invite) or username. **Since 2026-11-09: recorded and crowd-judged** (recording consent shown first; in the Judge feed; both get a verdict push), but **no rating, no points, no emoji fame, never captioned, never in Post Studio**. Clip: **subscribers/trial only** (open to all while monetization is off). Rematch button at the end. Challenges expire after 1 hour; max 3 outstanding.
- **Drops / leaving mid-battle (2026-12-17, developer's spec, NOT yet deployed or device-tested)**: one player dropping (lock, app closed, no signal, or Leave) no longer ends or freezes a friend battle. The clock keeps running and the absent player's turns run out; the other sees a small "<name> dropped — the clock keeps running" pill. The engine moves phones: a phone going to the background hands it over (`away`), and the other takes it when the driver's clock goes quiet for 5s (`_takeOverEngine` in `match_screen.dart`); if both drove at once the further-along state wins. The dropped player can rejoin any time from Home's rejoin banner (bio reveal skips straight in once `battleStartedAt` is set) and follows the running clock. Friend battles now heartbeat and stamp `battleStartedAt` like ranked. **Both gone for 45s = called off as a no contest** (`friendBattleBothGone`, swept every minute by `sweepAbandonedFriendBattles` and on getActiveMatch); a finished battle with one player absent completes normally and goes to the crowd. Leaving in the countdown is still an instant no contest.
- **"Keep it private" switch (2026-12-17, NOT yet deployed or device-tested)**: one row on the challenge screen (default off) applies to every send from there (username, text invite, contacts, recent chips). Sets `private: true` on the challenge (and `phoneChallenges`, carried by finalizePhoneSignup), then on the match; a rematch of a private battle stays private. A private match is never recorded, live-watchable, in the Judge feed / vote queue / vote reminders, votable (castVote refuses), clipped or rendered; completeMatch settles it `voteFinalized: true, winnerId: null` with no verdict push. Recipient sees a PRIVATE tag and skips the recording-consent screen; end screen says "Private battle - no judges. GG!"; My Battles shows PRIVATE. Also: getMyChallenges hides incoming challenges from anyone the recipient blocked.

### Home (2026-11-09) [SUPERSEDED by "Home, top to bottom (as of 2026-11-11)" above]
Three big doors: **ROAST A FRIEND** · **RANKED** (opens Roast battle / Riff Off only while `config/faceOff.enabled`) · **JUDGE**, then a slim **MAIN STAGE** row. The intro/selfie nudge sits below and only talks about ranked. `FirstWinOfferBanner` ($5 first ranked win) shows near the top only while `config/firstWinReward.enabled`.

### Practice
Solo practice only (local camera, no channel, no recording), reached from "Warm up while you wait" in the queue and the entitlement-blocked sheet. No practice-vs-stranger entry point on Home.

### Voting (Vote tab)
Anyone except the two players. 24-hour window after the battle ends. Tap the top/bottom half to pick the winner and tap "Vote for <name>" once the clip has played to the end; emoji ratings (🔥 Fire, 🧠 Clever, 🥱 Boring, 💩 Trash, 🚩 Red Flag) are OPTIONAL since 2026-11-18 (see Judge feed above). Accounts under 24h old vote at half weight. Tie = no rating change.

### Main Stage (built, switched OFF)
- **WEEKLY - decided 2026-11-06, and uniform across code and copy.** Qualifying = weekly hidden-Elo gain (5+ distinct opponents), week closes Wed 11:59pm PT, field locks Thu 4pm, show Thu 6pm PT. (An earlier Home comment said "monthly"; that is gone. Older notes below calling the cadence undecided/"maybe monthly" are superseded.)
- Field of 4: top 3 by skill + a wildcard (points auction if `wildcardAuctionEnabled`, otherwise an engagement lottery). 4 alternates.
- Battle: 15s muted countdown, 60s chess clock each, 2 interrupts each (1.5s grace), no abilities. A 5-seat judge panel (founder hand-picks, rest from the most-active voters) watches, then votes openly in the judges' room; founder breaks ties. Crowd reacts with emoji and a non-binding Crowd Favourite.
- Hub tabs: LOBBY / THE CUT / JUDGES / PRIZE. Flag-off extras: try-out ticket, wildcard auction, judge apply fee.
- **Not built** despite `functions/founder.js` saying so: the founder's exemption from qualifying/the judge lottery.

### Economy
- `points` = lifetime (only rises, drives XP titles); `pointsBalance` = spendable.
- Earn: match played 10, win 25, vote 5 (10 paid votes/day), daily streak 15, referral 100. **Happy Hour (6-7pm PT) doubles** match and vote points.
- Spend: captioned clip 500 (first clip free for everyone), day pass 300, emoji scrub 50, abilities (when on), and the flag-off Main Stage fees.
- No real-money purchases exist yet (no IAP).
- **FUTURE IDEA (2026-11-18, developer, not built): paid profile customisation ("pimp your profile")** - pay real money to dress up your PUBLIC profile: a custom background, a custom/funny photo or banner, to make yourself funnier. Cosmetic only (never rank/rating). Needs IAP, and any uploaded image needs the same moderation + report path as selfies (Apple 1.2).

### Content safety
Live video: only blatant nudity auto-ends a match. Render-time nudity scan can disqualify a match and pull its clip. A slur list only **warns** the founder in the admin dashboard and never blocks anything (founder-editable word list in `config/moderationWords`). Marketing consent per clip: in / blur / out.
- **Live check calibration confirmed on a real case (2026-12-29, developer reviewed the footage)**: friend battle f_ibxThSZ4AKf7doHulchM was auto-ended at 1:05 when a tester took his shirt off and touched his nipple - the developer called it a **correct flag** (sexual in nature, even though male). A man simply shirtless often does NOT trip it, and that is fine (just a shirt off). So the current threshold (`adult == VERY_LIKELY` only) is right as-is - do not loosen or tighten it based on this case.
- **Report review lives in /admin** (built 2026-12-29): Watch the battle (review mp4 built from raw HLS, `functions/reviewVideo.js`), Jump to the flag, then Looks fine / Remove video / Ban (+ remove). Reported battles keep footage until reviewed.

### Who can watch a battle (decided 2026-11-11)
- The two players: their own battle, in My Battles. Judges: in the Judge feed, during the 24h voting window only. Live watchers: only when BOTH players left "watch live" on.
- **Profiles show only "Featured clips"**: clips the founder published in Post Studio (`highlight.published`), after both players' opt-out window. Nobody can browse another player's battles. Friend battles are never shown.
- **Featured clips on a profile are a SUBSCRIBER perk**: a non-subscriber's profile shows no clips section to others (the owner sees "Subscribers can show their featured clips here"). The clips stay published on the website/socials either way. While `config/monetization.enabled` is false, everyone qualifies. Gate is in `performer_profile_screen.dart` (`_ClipsSection`), mirroring `isSubscriber` in functions/entitlement.js.

### Admin (website `/admin`)
Live stats, tournament + monetization switches, flagged words, feedback, Post Studio (rank and curate clips for socials, Showcase, Archive), Editor's Choice (render reel, Showcase), prizes, moderation queues, player search.

### Removed - do not describe these as current
Elite League, Daily Gauntlet (climb/swiss), the old async/live bracket engines, the 3×15 alternating-turn format, "Sixes and Sevens", "The Basement" branding, the mandatory tutorial gate, practice-vs-stranger queue. (Old tournament code is preserved at git tag `pre-gauntlet-cleanup`.)

---

## Branding / App Name — DECIDED
- **App name: "The Bully League."** Chosen over earlier brainstormed candidates (RoastR, Roasted, Torched, Scorched, ClapBack, Cooked, RoastRoulette, Heckle/HeckleHQ). **Domain availability checked (2026-08-13) - all available**: `thebullyleague.com`, `bullyleague.com`, `thebullyleague.app`, `bullyleague.app` (verified via RDAP lookups against Verisign's `.com` registry and Google Registry's `.app` registry, each sanity-checked against a known-registered domain first to confirm the lookup method itself was working - e.g. `google.com`/`google.app` correctly returned as registered before trusting a 404 on the candidate names as genuinely meaning "available" rather than a broken endpoint). `thebullyleague.com` is the natural first choice if/when one is purchased. **Social handles checked (2026-08-13), mixed results**: **`@thebullyleague` is ALREADY TAKEN on Instagram** (a real, unrelated account, "TBL Official") - this is a genuine conflict worth knowing about now, before it's baked into branding/marketing. `@thebullyleague` and `@bullyleague` both appear available on YouTube (verified via the same sanity-check-first methodology as the domain check - `@youtube` correctly showed as taken, two garbage handles correctly showed as not-found, before trusting the candidates' results). Instagram's `@bullyleague` (the shorter variant), TikTok (both variants), and X/Twitter (both variants) could NOT be reliably checked automatically - Instagram began rate-limiting after a few requests, and TikTok/X are built to resist this kind of unauthenticated scraping specifically (an initial X result looked meaningful but failed its own sanity check - even an obviously-fake handle returned the identical result, so it was discarded as unreliable rather than reported as real). Manually checking these three (search the handle directly in-app, or visit the profile URL) takes well under a minute per platform and is the reliable way to close this out.
- **Instagram handle — DECIDED**: `@thebullyleague_official` (developer manually confirmed this is open, after the automated check got rate-limited on this specific one). Rationale: buying/negotiating for the existing `@thebullyleague` wasn't worth pursuing given this project has no traction or revenue yet - the standard, low-friction workaround (an "_official" suffix, easy to revisit later if it ever actually matters) was chosen instead. Every other platform keeps the clean `thebullyleague`/`bullyleague` name where available.
- **Trademark clearance still NOT checked, and likely can't be meaningfully automated**: attempted via USPTO's public trademark search tool - it's a JavaScript-rendered application with no accessible public API found, so no query could actually be run from here (confirmed the failure mode honestly rather than guessing at a result). Even a clean automated name-match search wouldn't be a real substitute for actual clearance, since trademark conflicts turn on "likelihood of confusion" against existing marks in relevant classes, not exact-name matching - this genuinely needs either manual use of USPTO's TESS/search tool or, closer to a real launch, a trademark attorney, consistent with this doc's existing stance elsewhere that legal-risk judgment calls need real counsel, not an AI's best guess.
- The website is currently live at the free `the-bully-league.vercel.app` Vercel subdomain (see Build Order step 10's implementation status) - fine for the current dev/testing phase, but worth moving to a real purchased domain before any public marketing push, per the site's own private-beta-before-marketing-blitz plan.
- **Flagged tension, not yet resolved**: the app's own moderation policy (see Trust & Safety / Moderation Workflow) treats "intentional disruption/bullying NOT in service of comedy" as a bannable offense — naming the app after the behavior it polices is a deliberate irony the developer is aware of, but worth a final gut-check before it's locked into package IDs and store listings, since renaming after publishing is costly.
- Repo/package identifiers use `bullyleague` as the working slug (e.g. `com.bullyleague.app`) — see Tech Stack / Project Folder Structure.

## Marketing — Comedian Promo Stunts — DECIDED
- Original plan: pay professional comedians to promote the app, including secretly roasting unsuspecting regular users as a promo stunt (they don't know in advance, get surprised by a "master" roaster).
- **DECIDED to keep this tactic, WITH two guardrails**:
  1. **Specific post-match consent from the surprised user** before any footage from that particular stunt is posted publicly — separate from standard recording consent, since being used as a marketing prop is a different situation from an ordinary match. If they decline, the clip stays private/unpublished.
  2. **Public disclosure/labeling when posted** — e.g. "Special Guest Battle" or naming the comedian — rather than presenting it as an ordinary random match. Rationale: presenting a staged encounter as fully organic risks deceptive-advertising concerns (same principle behind FTC sponsored-content disclosure rules) — the AUDIENCE watching the posted clip deserves to know it wasn't a random encounter, separate from the participant's own consent.
- **Action item — NEW**: ask William if he would promote the app on Kill Tony, and offer him some money for the promotion.
- **Founder-led commercials — NEW, DECIDED (developer's own idea)**: make ad creative where the DEVELOPER personally battles someone and roasts them hard — the ad IS a real battle, not an actor demonstrating an app. Strong fit for this product for reasons worth recording: (1) it shows the actual product rather than describing it, which is exactly what performs on TikTok, the primary channel; (2) it's the cheapest possible creative — no talent fee, no script, and the existing highlight-render pipeline already produces the vertical clip; (3) it's honest about what the app is, which pre-qualifies installs and matters for an 18+ app with an explicit free-speech content policy; (4) founder-led content is a proven cold-start pattern where the founder is willing to be the face and take the hits.
  - **These are still ADS, so they cross into a different legal regime than in-app content.** The comedian-promo-stunt guardrails already decided above apply here with equal force: **specific consent from the opponent before any footage is published** (being cast in someone's advertising is a materially different ask from playing a match), and **disclosure that this is the app's own promotional material**, not an organically-surfaced random battle — the FTC-disclosure reasoning already recorded for the comedian stunts is, if anything, stronger when the person posting is the owner. Also note these clips face the **platform-policy screening** step (see Auto-Editing for Highlights): a roast that's fine inside the app can still get the marketing account restricted by TikTok/IG/YouTube's own rules, and losing the primary distribution channel to a joke would be a self-inflicted wound.
  - **Natural production slot**: film these during Sixes and Sevens, when the developer is already online seeding matches — same session produces both matchmaking liquidity and ad creative.
  - Not yet designed: how many, cadence, whether opponents are recruited friends or genuinely random, and whether they run as paid spend or organic posts.
- **Paid ambassador/referral push — NEW, DECIDED**: at launch, run a CASH-funded ambassador/referral program (e.g. paying campus or community ambassadors per referral/download+review) — separate from and in addition to the existing in-app points-based referral system. Inspired directly by BeReal's early growth playbook, which paid students per referral and per download-plus-review specifically to seed cold-start growth before organic virality kicked in. Exact payout structure/target communities not yet designed — same "campus/community ambassador" model is a reasonable starting point given target demo (college students) already identified in original marketing notes.

## Marketing — Friend Challenges as the Growth Engine — NEW, DECIDED (2026-11-09, developer's idea)
- **The strategy**: lead with friend battles, not ranked. "Roast your friends" becomes the headline in the app, on the website and in the store listing. The loop: you challenge a friend you want to beat, they install to answer it, then they challenge *their* friends, and so on. Every battle recruits. Ranked is pitched as the next step ("play for real") once people have played their friends.
- **Why it solves cold start**: ranked needs strangers online at the same moment, and the beta doesn't have them. A friend battle only needs two people who already agreed to play, so nobody hits an empty lobby.
- **Already built (verified 2026-11-09)**: friend battles skip the intro video and selfie requirement and the recording consent screen (server and app). "Roast a friend" can challenge a phone number. If that person has no account, a prefilled text goes out, and the challenge is waiting when they sign up with that number (`phoneChallenges`, turned into a real challenge by finalizePhoneSignup). Strangers can be challenged by username but must tap Accept, and blocking is silent.
- **Friend battles get crowd-judged — DECIDED 2026-11-09 (partly reverses the 2026-10-14 "private" call)**: a neutral crowd of strangers decides who was funnier. The point is to settle the argument between friends, and that is the fun. Still no rating change, no points, and no fame or emoji-leaderboard credit, and friend battles never enter the discovery feed, so a staged one can't game anything in the app. **Clips: subscribers only — DECIDED 2026-11-09.** A subscriber (or a trial user) can keep the clip of their friend battle. Free players can't, and there is no points or one-off purchase route. If someone stages a bit and posts it on their own socials, that's on them, and it's watermarked publicity. Each player's right to download is separate. The other player's clip consent choice (in / blur / out) still applies, as in ranked. Reuses clipGrants.js's existing "subscription" source: for mode friend, allow only that source. Required to build it: record friend battles again (add to RECORDED_MODES), let them into the Judge feed (voteQueue.js), finalize the verdict (matchFinalization.js), limit getClipDownload/Post Studio to subscribers for friend mode and keep fame refusing it, and bring back the recording consent screen for friend battles (strangers will watch them). Cost: every friend battle is a recorded match again (~$0.035 each, see LAUNCH_WATCHLIST §7).
- **Planned app changes**: make "Roast a friend" the biggest button at the top of Home, with ranked and Riff Off below as "Play strangers". Put "Text a friend" first on the challenge screen. Only push the intro and selfie for ranked ("Want to play ranked? Add your intro and selfie"). The 18+ screen, content policy and phone verification stay. Apple needs the first two, and the phone check is what makes the invite survive the install.
- **Incentive ideas (NOT decided, see the risks below)**:
  1. In-app points for beating a stranger you challenged.
  2. A cash test: the person who was challenged gets **$5 if they win their first battle**, the same for everyone, until a set total budget is spent. Then judge whether it worked as marketing.
- **Risks the incentives must design around**:
  - *Farming.* Friend battles pay no points on purpose (functions/matchmaking.js: you pick your opponent, so two accounts can trade wins all evening). A "stranger" picked by username is still a chosen opponent, so points there have the same hole. Ranked already pays win points against random opponents. A $5 first win can be farmed: make a second account on a cheap number, challenge it, let it win, collect $5. Phone verification raises the cost, but burner numbers cost less than $5. Safer version: pay the $5 for the new player's **first ranked win** (random opponent, can't be staged), or pay the inviter once the new player completes N ranked battles. Either fits the cash ambassador and referral plan above.
  - *Legal and store rules.* Cash for winning a contest of skill is a prize. Apple guideline 5.3 requires official rules, free entry and a statement that Apple isn't the sponsor. Some US states restrict paid skill contests, and big winners trigger tax reporting. Gift cards (e.g. Tremendous) are simpler than cash. Get the rules checked before launching it.
  - *Budget cap.* Hard-cap the total in config and switch it off automatically at the cap.
- **$5 first-win test — DECIDED and BUILT 2026-11-09, ships OFF (`config/firstWinReward`: enabled, amountUsd 5, budgetUsd 500, windowDays 7)**. Code: functions/firstWinReward.js, called from finalizeMatch after the verdict. The battle must be COMPLETED by signup (Firebase Auth creation time) + 7 days, to the minute. Paid once voting closes, as a `prizeFulfillments` gift_card the winner claims with their email and the admin sends from the dashboard. Forfeit wins never count. A win refused for staging does not use up the chance. Home shows `FirstWinOfferBanner` with the deadline and a draft rules dialog (needs legal review before switching on). Original notes: $5 (gift card) for a new player's **first ranked win, whenever it comes**. A win in the very first battle only would pay ~half of players and punish the other half at the exact moment they might quit. Recommended terms: must win **within 7 days of signup** (adds urgency, caps cost), judged by the crowd as usual, one per verified phone number, total budget hard-capped in config. Anti-staging: two friends could queue at the same moment on a quiet night, get matched in "ranked", and one throws the battle. No payout if the opponent has a challenge or friend-battle history with the winner, or shares a device with them.
- **Brace for viral growth**: see LAUNCH_WATCHLIST.md §7 cost tripwires. What grows with this loop: Agora minutes (10k free/month, and friend battles aren't recorded, so calls only), phone verification texts (Firebase charges per SMS once past the free tier), Firestore reads and writes, and moderation load (the report queue and the profile text filter). Also: the 3-outstanding-challenges cap and the 1-hour challenge expiry stop spam but also slow down a power user. Revisit them with real numbers.

## Support & Launch Strategy — NEW, DECIDED
- **User support channel — DECIDED**: in-app contact/feedback form (not just a plain email) — routes support/help/refund requests through the app itself. Satisfies app store listing requirements for a support contact.
- **Build Order step 9b implementation status**: `SupportScreen` (`lib/screens/support/support_screen.dart`) built and verified live - category dropdown (general question/bug report/refund request/account issue/other) + free-text message, writes to `supportRequests/{requestId}` for console review (same "no client read, admin uses the Firebase console" pattern as reports/banAppeals/tournaments). Reachable from a help icon in `HomeScreen`'s app bar, and separately from `BannedScreen`'s app bar too - a banned account can still reach it (the Firestore rule doesn't check `accountStatus`) since a support need (billing, a genuine account issue) can be unrelated to the ban itself and shouldn't be limited to only the ban-appeal channel.
- **Soft launch — DECIDED**: private beta with a small group (friends, via TestFlight for iOS / Play Console internal testing track for Android) BEFORE the full public marketing blitz — catches bugs and lets core mechanics get real playtesting (round length, points balance, matchmaking, etc.) while the stakes and audience are still small. Marketing spend should not go out until the private beta has validated the core loop works. **DECIDED**: ratings/progress from the beta do NOT carry over — everyone resets to fresh 1200 at public launch (beta is purely for testing/bug-catching, not an early-access head start).

## Product Overview
A mobile app (Flutter, Android-first, iOS later) where users are randomly matched 1-on-1 for live 1v1 video roast battles. Winner is determined by community vote (skill-based, not chance). Competitive ranking system with tiers, tournaments, and prizes. Long-term goal: viral growth to 1M+ users, monetized via paid tournament entry fees.

Developer: solo, no prior backend experience, comfortable with cross-platform frameworks, working on Windows, low/no budget for V1. Based in San Diego, CA.

## Core Match Flow
- **Account creation**: phone number + email + password (encrypted). Age-gated via Google Play Age Signals API (see Age Verification below) — no manual ID verification for V1.
- **[OUTDATED - the tutorial is no longer a gate; see CURRENT STATE]** **Onboarding tutorial — BUILT.** `TutorialScreen` (`lib/screens/onboarding/tutorial_screen.dart`), gated in front of a first match by `_ensureTutorialCompleted` in `home_screen.dart` and recorded via `tutorialCompleted` on the user document.
  - **It is an actual practice round, not slides** — the decision specifies "learn by doing", so it runs the real turn machinery (countdown → a timed turn with a live clock and the End My Turn button → a simulated opponent turn showing the mic muted) rather than describing it. The muting rule gets its own beat because it's the one people most often break in a first real match.
  - **It costs nothing to run.** The camera preview uses the video service's local preview WITHOUT joining a channel — Agora bills per participant-minute in a channel and nobody joins one here. That matters because *every* new user passes through this screen, so a tutorial that burned real video minutes would scale its cost with signups rather than with matches actually played. The opponent is simulated for the same reason, and because a first-timer should never be someone else's opponent while they're still working out which way to hold the phone.
  - **Gated at the moment it's relevant** — checked when starting a match rather than on Home, so someone browsing the leaderboard isn't made to sit through it. **Fails open**: if the flag can't be read, the match proceeds. A transient Firestore read shouldn't stop someone playing, and occasionally skipping the tutorial is far cheaper than blocking matches. Completion is a plain field write, not a Cloud Function — this is a UX gate, not a security boundary; nothing is protected by having watched it.
  - **Verified on device**: the gate fires for an un-onboarded account, the live camera and framing oval render, the practice turn counts down with a working End My Turn, and after completion the flow hands straight off to Recording Consent. Re-running a match afterwards goes **directly** to consent, confirming the one-time gate holds.
  - Original decision: mandatory before a user's first match (covers camera positioning/framing AND ground rules — mic muting, round timing, recording consent). One-time gate only — never replayed for returning users after first completion. **Format — DECIDED**: interactive practice round (not a passive video or slides) — user actually walks through a mock match flow to learn by doing.
- **Pre-match check**: camera preview with face-position guide ("hologram" framing overlay), prompts for good lighting/steady camera/loud enough audio. Both users must pass this before match starts.
  - **Build Order step 3 implementation status**: `PreMatchScreen` built with real camera preview + oval framing guide overlay + a REAL mic-level check (gates the "I'm Ready" button — via Agora's `enableAudioVolumeIndication`, only reports once joined to a channel). Lighting/steadiness/face-visible are advisory-only static prompts, NOT auto-detected. **CORRECTION (found during step 9a video-moderation research)**: this section previously claimed `registerVideoFrameObserver` was an unimplemented stub - that was WRONG, based on reading only the auto-generated binding file (`lib/src/binding/agora_media_engine_impl.dart`, which does contain a literal `throw UnimplementedError`) without checking that `RtcEngine.getMediaEngine()` actually returns a DIFFERENT, hand-written override class (`lib/src/impl/agora_media_engine_impl_override.dart`) with a real, working implementation wired to native code. Confirmed live on-device: registering a `VideoFrameObserver` and calling it before `joinChannel` (per Agora's docs) delivered continuous real `onCaptureVideoFrame` callbacks (3000+ frames, consistent 576×1024 I420 buffers) - this is NOT a blocker. See the Content Policy & Moderation section's step 9a status note for what this unblocks.
  - Recording Consent (see Legal Items below) is a separate screen shown BEFORE the pre-match camera check, per the "distinct affirmative action" legal requirement.
- **Auto quality flags — PARTLY BUILT, and DELIBERATELY DIFFERENT from the original decision.** Original: heuristic detection for too-dark, too-quiet, too-shaky, face-not-visible, mic-muted and connection issues, with flagged matches **auto-cancelled and re-queued** at no score penalty. What exists now is continuous in-match monitoring of the player's OWN camera and mic (`lib/core/services/capture_quality.dart`), which **warns instead of cancelling**.
  - **AUTO-CANCEL IS NOW EXPLICITLY REJECTED — the developer's call (2026-08-17), asked directly.** Warn-only is the decision, not a temporary divergence, and this supersedes the original "flagged matches are auto-cancelled and re-queued" wording above. The accepted cost, stated plainly: someone genuinely filming a black screen still plays the match out, and their opponent spends a turn roasting nothing. That is judged better than the alternatives, for the reasons below. **Do not re-propose auto-cancel without new evidence** — for instance real beta data showing dead-camera matches are common.
  - **WHY NOT AUTO-CANCEL.** Two reasons. A false positive would destroy a real battle somebody was in the middle of, and these are heuristics, not certainties. And a no-penalty auto-cancel is a **free escape from a match that is going badly** — cover the lens, get re-queued — which is exactly the dodge CLAUDE.md's own "Quality-flag abuse safeguard" item worries about. A warning costs nothing when it is wrong and cannot be used to duck an opponent. If auto-cancel is still wanted, the abuse safeguard has to be designed at the same time, not after.
  - **Only TWO of the six signals are implemented, on purpose**: mean frame brightness and audio level. Both are cheap, reliable and unambiguous. **Shake needs frame-to-frame motion analysis and face-visibility needs real face detection** (a new ML dependency against a toolchain this doc documents as fragile) — claiming either from a heuristic would produce confident wrong answers about somebody's match, so they stay unbuilt rather than half-built.
  - **It watches YOUR OWN feed, which required a new local frame stream.** `remoteFrameSamples` existed for content moderation of the person you are watching, but telling someone their opponent is in the dark is information they can do nothing with. `localFrameSamples` (Agora's `onCaptureVideoFrame`, throttled separately so quality and moderation never contend) is the only feed that supports an actionable warning.
  - **Sustained, and said once.** Three consecutive bad samples before anything appears, so the warning describes a state rather than a moment; then silence until the problem clears and recurs. Repeating "your camera is black" every few seconds mid-battle would be worse than never saying it. Shown as a snackbar rather than a dialog, since a modal would take the screen away from someone currently being roasted on camera.
  - **The dark threshold is deliberately low** (mean luma 28/255). It exists to catch a lens cap, a pocket or an unlit room — not to nag someone who is dim but perfectly visible. A warning nobody needs is one people learn to ignore.
  - **15 Dart tests**, including that a padded frame is read by **stride rather than width** (reading by width drifts across the image and averages the wrong pixels), that sampling stays near the true mean on a gradient, that a short buffer is never over-read, and that a dim-but-visible room is not flagged.
  - **THE SUMMARY IS NOW PERSISTED AND USED** (`functions/captureQuality.js`). Each device sends its own `{darkEpisodes, quietEpisodes}` with `completeMatch`, stored as `captureQuality.{uid}` on the match, and `captionScore` multiplies by a quality factor — so a clip nobody could see or hear stops ranking for captions exactly as well as a good one. Captions are the expensive stage (transcription is essentially the whole cost of a clip), which is the point: this is a spending decision.
    - **WRITTEN OUTSIDE THE SETTLE TRANSACTION, which is the part that took thought.** Both devices call `completeMatch` and only one wins the claim, so the natural place to write the report — inside that transaction — would have silently kept whichever player raced faster and discarded the other, **who is quite often the one who actually had the problem**. That failure would look entirely normal from outside: the match settles, a report exists, half the evidence is gone. A live check asserts the loser of the race survives.
    - **IT MAY ONLY AFFECT CAPTION RANKING — never rating, the result, the vote, or any penalty against a player.** The report is self-reported by a client, so it is evidence about a video file and nothing more; acting punitively on a number a modified client chooses would be trivially abusable, and CLAUDE.md's own quality-flag abuse safeguard exists precisely because a quality-triggered consequence is a dodge waiting to be found.
    - **The incentives happen to be safe, which is worth stating rather than assuming**: under-reporting means claiming your capture was fine, which is already the default for anyone who reports nothing, so lying that way gains nothing; over-reporting only demotes your own clip. No direction profits the reporter.
    - **SILENCE IS NOT FAILURE.** A missing report is treated as fine, because every match predating this and every older client reports nothing — reading silence as "their capture was broken" would quietly demote the entire back catalogue out of the ranking, which would look exactly like the ranking working. A malformed report is recorded as **absent**, never as zero episodes: "no information" and "perfect capture" are different claims.
    - **The WORSE player decides, not the sum.** A battle is unwatchable if either end is broken, and summing would rank two mildly glitchy players below one player who was invisible throughout — backwards.
    - **A discount, never a veto**, floored at 0.4: a dark clip with overwhelming votes may still be the best thing that happened all week, and a hard exclusion would let one bad reading silently kill a real highlight. Counts are clamped rather than rejected, so one hostile field never discards the honest half of a report, and a negative can never buy back rank.
    - **`isNotablyBad` exists for the abuse safeguard but is reported, not acted on** — the safeguard's concern is somebody faking bad capture to escape matches, and that pattern is only visible across matches. No single match can prove it.
    - **12 local tests plus 11 live checks** against the deployed backend, including that a non-participant cannot file a report on someone else's match and that a match with no report ranks normally.
  - **STILL NOT BUILT**: the abuse safeguard itself, and the four unimplemented signals (shake, face-visible, mic-muted, connection).
- **Quality-flag abuse safeguard — NOW MOOT, and worth understanding why.** This item exists because a no-penalty disqualification is a free escape from a losing match. With auto-cancel rejected (see above) **nothing in the app cancels a match on a quality signal**, so there is no dodge to guard against — the safeguard was always downstream of the auto-cancel decision rather than independent of it. It becomes live again the moment any automatic no-penalty cancel is introduced, from any cause, so it should be re-read then rather than deleted. Original text follows.
- **SUPERSEDED — original quality-flag abuse safeguard**: since a disqualified match has no rating penalty and simply triggers a rematch, this creates a potential dodge mechanism (deliberately faking bad lighting/audio to escape a match that's going badly). DECIDED: add monitoring/safeguard against this — e.g., track/flag accounts with abnormally high disqualification-triggering rates for review, rather than treating every disqualification as automatically legitimate. Exact detection mechanism/threshold not yet designed — same theme as other abuse-prevention backlog items (vote fraud, multi-account collusion).
- **[OUTDATED - battles are now RAPID ROUNDS (3 rounds × 15s turns, fresh clock each turn, no carry-over); see CURRENT STATE at the top]** **Match structure — DECIDED**: Random 1v1 pairing, same language only (English only for V1). **Standard format: 3 rounds, 15 seconds max per turn, used for BOTH exhibition and ranked modes** (tournament format may differ — TBD, could be longer for higher stakes).
- **Live match configuration — BUILT.** Round count, turn length, countdown and bio-reveal length are read from the `config/matchSettings` Firestore document (`functions/matchSettings.js`), not hardcoded — the developer can retune the format live, without shipping a new app version, which was the explicit requirement.
  - **Chose a Firestore document over Firebase Remote Config**, which this doc's schema explicitly permitted ("Remote Config or Firestore doc"). Three reasons, in order of importance: (1) settings are resolved **server-side once, at pairing time, and stamped onto the match document**, so both players provably run identical timings — with client-side Remote Config two devices can hold different cached values and the two halves of a match would silently disagree about how long a turn lasts, a bug that surfaces as "the timer felt wrong" rather than as an error; (2) no new Flutter dependency, so no risk to the AGP/KGP pin this doc documents as fragile; (3) editing it is the same "admin uses the Firebase console" workflow already used for profile approval, report review and tournament creation.
  - **Bounds are enforced server-side because this config is hand-edited in a console against a live app, with no validation layer in between.** A `roundCount` of 0 would end matches before they began; a `roundLengthSeconds` of 9999 would strand two people in a single turn for nearly three hours. Out-of-range or non-numeric values fall back **per field** — first to the top-level value, then to the documented default — so one bad override never discards the rest of a good configuration.
  - **Verified end-to-end against the deployed backend**: non-default values reach a real pairing and are stamped on the match document; both players receive byte-identical settings; a per-mode override applies to that mode only and leaves others untouched; `roundCount: 0` and `roundLengthSeconds: 9999` are both refused in favour of defaults. Plus 13 local checks on the merge/bounds rules. **Confirmed on a real device**: with `bioRevealSeconds` set to 20, the bio reveal counted down from 20 rather than the 60-second default.
  - `firestore.rules` allows any signed-in client to read `config/**` but **nobody** to write it — a client that could edit this would set its own turn length.
- **In-turn countdown timer — NEW, DECIDED**: a visible countdown timer during each player's turn (counting down the 15-second max). UI requirement: small, unobtrusive — should not take up significant screen space or distract from the video feed itself.
  - **MUST be a remote/backend-configurable value (e.g., Firebase Remote Config), NOT hardcoded** — developer wants to tune round count/length post-launch without shipping a new app version, to test what format performs best.
  - Each round: one player gets up to the max time to roast (can end turn early, no penalty for time used or joke count). Opponent's mic is muted during that turn.
  - Between turns: "Player X, get ready" screen + 5-second countdown, then roles swap.
  - After all rounds: both mics unmute (volume slightly lowered) while verdict is delivered.
  - Round format should be mode-based (exhibition/ranked/tournament each get one standardized format), NOT user-customizable per match — customization would fragment ranking data and complicate matchmaking.
  - **Build Order step 4 implementation status**: `MatchScreen` built with a real round/turn/countdown state machine, tested live across two devices. Key implementation notes:
    - **Live configuration is now BUILT** — round count, turn length, countdown and bio-reveal length all come from `config/matchSettings` rather than hardcoded constants, satisfying the "must be remotely configurable, NOT hardcoded" requirement above. See the dedicated note under the Firestore Data Model's `config/matchSettings` entry.
    - **Real matchmaking IS now built** (see the dedicated Matchmaking Queue Architecture status note below) — the hardcoded "test-channel" both devices used to join is gone, and each match gets its own server-assigned channel derived from a real `matches/{matchId}` document. `MatchScreen` now takes a `MatchPairing` (matchId, channelName, opponentId, mode) rather than assuming a shared test room.
    - **Turn sync is real, not simulated**: one device is elected "host" (lower Agora-assigned uid) and drives the authoritative timer, broadcasting round/turn/phase state to the other over Agora's data-stream messaging (`sendStreamMessage`/`onStreamMessage`) — there's no server-authoritative state (no Firestore match doc yet), so this is a peer-to-peer stopgap. Verified live: both devices showed correctly complementary turn banners ("Your turn coming up" vs. "Opponent's turn coming up") with synced countdown numbers, and both reached the verdict screen simultaneously.
    - **Who goes first each round is always the host** — not a documented product decision, just this implementation's default. Needs a real decision (alternate starting player? coin-flip?) before this is production behavior.
    - **Verdict screen is a placeholder** ("Match complete!" + button back to Home) — community voting (Build Order step 5) isn't built yet.
    - **Known unresolved oddity**: during live testing, the mic mute/unmute log showed 12 state transitions for what should be 13 (12 turn-phase transitions + 1 verdict transition) — the expected mute-state flip going into the final phase didn't show up as a distinct log entry. The visible match behavior (banners, countdowns, both devices reaching verdict together) looked correct, so this weakly suggests a harmless dedup/logging artifact rather than a skipped turn, but this was NOT conclusively root-caused. Worth re-verifying with explicit turnIndex/phase logging before relying on this state machine for real matches.
    - A real bug WAS found and fixed during this work: `AgoraVideoCallService.dispose()` must `leaveChannel()` before `release()`, and the caller (`PreMatchScreen`) must `await` that full dispose BEFORE navigating to the next screen — `State.dispose()` can't be awaited by the Flutter framework, so relying on it to clean up before the next screen's engine joins the same channel is a race that Agora loses with `AgoraRtcException(-17, ERR_JOIN_CHANNEL_REJECTED)`.
- **Pre-match bio reveal — BUILT.** `BioRevealScreen` (`lib/screens/match/bio_reveal_screen.dart`) sits between matchmaking and `MatchScreen`, showing the opponent's profile fields plus their volunteered `ammoText` in its own highlighted card. Rank/rating is deliberately absent, per the decision below. Ends after 60s **or** as soon as both players tap Ready, whichever comes first — readiness goes through a `setMatchReady` Cloud Function (clients can't write the matches collection at all, and readiness has to be attributable so a client can't mark its *opponent* ready), and both devices learn about it by listening to the match document. A player whose profile is empty renders an explicit "left their profile blank, you're on your own" rather than a broken-looking empty screen. **Skip/decline is built alongside it**: `skipMatch` spends one of a documented **3 skips per day**, settles the match as `abandoned` + `voteFinalized` so it's never rated or voted on, and records `skippedByUserId` so the *other* player's listener can tell them their opponent passed. The counter (`skipsUsedToday`/`skipsResetDate`) is protected in `firestore.rules` exactly like `rating` — a client that could reset its own counter would have unlimited skips, which is precisely the opponent-cherry-picking the limit exists to prevent. Reset is keyed to the **UTC** day, not the player's local midnight, since no per-user timezone is stored — practical effect is the allowance resets at 5pm Pacific; fine for V1, worth revisiting if players notice. Verified end-to-end against the deployed backend (readiness accumulates and is idempotent; skipping settles the match, spends exactly one skip, blocks a second skip and any vote; the allowance runs out, refuses further skips, and is per-account), plus 6 more local checks covering the day-rollover reset. **Reveal length is live-configurable** via `config/matchSettings`'s `bioRevealSeconds` (see the Live match configuration note above), resolved server-side at pairing time so both players count down together.
- **Original decision, for reference**: after matchmaking pairs two users, show each user the opponent's profile bio (see User Profile System below) for up to 1 minute OR until both players tap "ready," whichever comes first. This gives roasters concrete material ("ammo") instead of relying purely on improv about a stranger's appearance. Full bio is shown pre-match only — NOT persistently visible during the actual roast (keeps video UI clean; also tests what the roaster actually remembers/uses). Optional future iteration: a small persistent one-line tag (name + profession only) pinned in a corner during the match — not required for V1, worth playtesting first. **DECIDED**: rank/rating is NOT shown during bio reveal — only the profile ammo fields (profession, interests, etc). Keeps focus on comedy material rather than skill intimidation/sandbagging psychology.
- **Skip/decline — BUILT** (see the Pre-match bio reveal entry above for the implementation, since the two ship together). Original decision: users may skip a proposed match after seeing the opponent's bio, before it starts. Limited to 2-3 skips per day (prevents cherry-picking "easy" opponents while still giving an escape hatch for a bad pairing); 3/day was chosen from that range.
  - **Auto-requeue after being skipped — BUILT.** The player who *didn't* skip is now put straight back into the queue for the same mode rather than dumped on Home. Being declined is already a small rejection; making them re-navigate consent and the camera check to try again compounds it for no reason, and they passed those checks moments earlier.
- **Match-found notification — BUILT (push half).** `PushNotificationService` (`lib/core/services/push_notification_service.dart`) requests notification permission, stores this device's FCM token in `users/{uid}.fcmTokens` (an **array**, since one account can be signed in on a phone and a tablet per the Device support decision), keeps it current via `onTokenRefresh`, and removes it on sign-out so the next person on that device doesn't get the previous account's alerts. Registration happens in `_AccountStatusGate`, which is now keyed by uid so switching accounts builds fresh state instead of reusing the old element and never registering. Server-side, `pollMatchmaking` calls `notifyMatchFound` after a pairing commits, sending **only to the opponent** — whoever's poll made the pairing is demonstrably in the foreground and already knows. Dead tokens reported by FCM (`registration-token-not-registered`/`invalid-registration-token`) are pruned as they're discovered, so they don't accumulate forever. The whole path is best-effort by design: a denied permission, a missing Play Services, or a failed send never blocks a pairing or a match.
  - **Why this matters more than it looks**: pairing is discovered by client polling, and those timers stall once the app is backgrounded. Without the push, someone who queues and switches away has no way of ever learning they were paired. Their queue entry stays flagged `matched` server-side until collected, so returning to the app at any point still lands them in the right match.
  - **Verified live end-to-end**: a real device registered its token (confirmed present in Firestore), queued through the app, was **backgrounded**, and a second account's poll paired with it — the device received "Opponent found / MMTestA is ready to battle. Tap to start." in the notification shade, confirmed both in `dumpsys notification` and visually.
  - **Toolchain note**: adding `firebase_messaging` did **not** disturb the pinned AGP 8.9.1 / KGP 2.1.0 setup — checked with a real build before any code was written, given how much trouble `image_picker` and `permission_handler` caused before it. `POST_NOTIFICATIONS` was added to the manifest; without it Android 13+ delivers the message but silently never displays it, which looks exactly like a broken backend.
  - **The cold-start recovery hole this opened is now CLOSED.** Tapping the notification opens the app rather than deep-linking, which is fine while the app is merely backgrounded (the matchmaking screen resumes and its next poll finds the match) — but if the process had been killed, the player landed on Home with a live `matched` queue entry and no UI path to reach it. A new `getActiveMatch` Cloud Function scans every mode's queue for the caller's entry, and a `_ActiveMatchBanner` on `HomeScreen` surfaces "You have a match waiting / Rejoin match" when one exists, rendering nothing otherwise. It re-checks on app resume as well as first build, and self-heals: if the match has since ended (opponent skipped, or the sweep abandoned it) the dead queue entry is cleared rather than handed back. This works precisely because matched entries are exempt from stale-entry pruning. It also serves as the **in-app indicator** half of this decision, though only in the recovery position — a live indicator while actively queueing still isn't built.
    - **Verified live in exactly the scenario it exists for**: the device queued through the app, its process was force-stopped, a second account's poll paired with the now-dead client, and on relaunch Home showed the banner; tapping Rejoin landed in the bio reveal against the right opponent with a fresh timer.
  - **Known gaps**: notifications land on FCM's `fcm_fallback_notification_channel` rather than a properly-named channel (shows as "Miscellaneous" in system settings) — declaring a real one needs native channel creation. Per-category mute toggles are still unbuilt — the category (`match_found`) is already in the message's data payload so a preference check can be added server-side without touching the client.
  - Original decision: both push notification AND in-app indicator when an opponent is found. Important given there's no scheduled "battle window" system — relies on marketing-driven concurrent usage, so users need to be pulled back into the app promptly when a match is ready.
- **[OUTDATED NAME - the window is now "Happy Hour"; see CURRENT STATE]** **Daily "prime time" notification — DECIDED AND NAMED: "Sixes and Sevens," 6:00–7:00pm PACIFIC, one global moment.** Originally a vague "daily optional push nudging concurrent usage at a consistent time," inspired by BeReal's daily-notification habit loop. Now specified, because it turns out to be the single highest-leverage fix for the cold-start liquidity problem (see the Async Matchmaking Revision section below) rather than just a retention nudge. Still NOT a mandatory window — matchmaking stays open 24/7 — but everything points at the hour: the push, the points multiplier, and eventually tournament start times.
  - **Why concentrating demand in time beats matching across time**: with users spread over a week and several timezones, effective concurrency is roughly (active users ÷ 168 hours). Nudging the same people into one nightly hour multiplies that by more than an order of magnitude, for free, with no new matchmaking mechanics. This is the difference between "random pairing works" and "random pairing never finds anyone."
  - **ONE global moment, anchored to Pacific — explicitly NOT each user's local 6-7pm.** Local firing was proposed first (so the "6-7" name would be literally true for everyone) and **rejected by the developer, correctly**: it fragments the pool into a separate small queue per timezone, which defeats the entire purpose of having a window. Uniformity beats locality. 6-7pm Pacific puts the whole continental US in a good evening slot (7-8 Mountain, 8-9 Central, 9-10 Eastern — the East Coast lands on the single best social hour of the day), which covers the beta (San Diego friends) and the stated target demo (US college students).
  - **The honest cost is international**: 2-3am UK, late morning in Australia. Accepted for now — there are no UK/AU users yet. **When a region grows enough to sustain its own pool, add a SECOND anchored window (e.g. "6-7pm GMT"), NOT a rolling local-time roll.** Two or three fixed moments worldwide, each internally uniform, each keeping the 6-7 name. That's the scaling answer; don't re-litigate it as "local time" later.
  - **Naming — "Sixes and Sevens" is the product name, "6-7" is the shorthand.** The time is deliberately coupled to the "6-7" meme because it makes the window *self-explaining* — the hardest part of any scheduled event is getting people to remember when it is, and that number is already lodged in the target demo's head. But the meme is NOT the product name, for two reasons: (1) meme decay — tying a permanent feature to a trend that peaked in late 2025 means it reads as dated within a year; (2) **and this is the serious one — "6-7" is strongly associated with middle schoolers ("6-7 kids" is literally the derisive term for that age group). This app is 18+ hard-gated, and per the App Store Compliance and Random-Stranger-Video-Pairing Design Risk sections, an 18+ random-video-chat app whose flagship daily event is named after a Gen Alpha meme is a genuinely bad look in front of a store reviewer assessing whether it markets to minors.** "Sixes and Sevens" is a real English idiom meaning chaos/disarray, contains the numbers, gets the wink from anyone who knows the trend, and ages fine when the trend dies. The shorthand "6-7" is what goes in TikTok captions and push copy.
  - **Runs a clean 6:00–7:00pm.** A 67-minute window (6:00–7:07pm) was proposed as a community in-joke — an arbitrary precise rule being a better shibboleth than an earnest one — and **the developer rejected it as probably less fun in practice than it sounds on paper.** Agreed: it's the kind of detail that delights the person who invented it and confuses everyone else, and "6-7" is doing the memorability work already. Revisitable, but the clean hour is the default.
  - **BOTH THE NAME AND THE FORMAT ARE PROVISIONAL — the developer explicitly wants to revisit them.** "Sixes and Sevens" is kept for now as a working title, not a final decision; the reasoning behind it (real idiom, ages better than the raw meme, avoids naming an 18+ app after a middle-school trend) is recorded above so the eventual re-decision starts from the actual tradeoffs rather than from scratch. **This is precisely why the name and hours live in Firestore config rather than in code, package IDs or copy** — changing them must never require shipping a new app version.
  - **Store the name and the time as live config** (alongside `config/matchSettings`), never in package IDs, Firestore keys, or anything permanent — so the name can be retired without shipping a new app version. Same reasoning as making round length configurable, and the same lesson this doc already records about renaming things after they're baked into store listings. **Store the time as Pacific wall-clock, not a fixed UTC offset** — otherwise it drifts an hour twice a year at daylight-saving boundaries. Copy should say "6-7 Pacific," not "6-7 PST" (PST is winter-only). **Always show the viewer's local equivalent alongside it** ("6pm PT — 9pm your time") so the canonical name stays 6-7 while nobody has to do timezone math.
  - **Operational bonus, not originally planned**: Pacific is the developer's own timezone, so they can personally be online for every window during the beta — seeding matches when the pool is thin, acting as an opponent, and catching bugs while people are actually playing. It also puts them in the app at a predictable daily time, which is how the Apple 24-hour UGC report SLA (see App Store Compliance) gets met in practice rather than in principle.
  - **How to actually get people there** (ranked by expected effect, none built yet): (1) **show the live online count** — the objection is never "I don't want to roast," it's "nobody will be there," and a real number kills that objection directly; (2) **schedule tournaments exclusively inside the window**, so the real stakes only exist then; (3) **pre-commitment** (**BUILT**) — let people tap "I am in tonight" earlier in the day, which both raises follow-through and produces a predictable pool size; (4) **a Sixes and Sevens streak**, same loss-aversion mechanic as the daily voting streak; (5) **a 2x POINTS multiplier** (see the note below on why this must not be a rating multiplier); (6) **a morning-after artifact** — last night's top roast, in-app and on TikTok, captioned with the time, so every clip recruits for tomorrow.
  - **Cult-building specifics**: a cosmetic earnable ONLY inside the window (scarcity that can't be bought is the strongest in-group marker available, and the points economy already supports it), and a verb people can use with each other ("did you make it to Sixes?").
  - **BUILD STATUS — the countdown is BUILT and verified on a device.** `EventWindowBanner` (`lib/widgets/event_window_banner.dart`) sits on `HomeScreen` and shows either "Starts in 17h 28m" or a highlighted "**{name} is LIVE** — 27m left, most people are online now", with the canonical "6pm-7pm Pacific" plus the viewer's local equivalent. The local suffix **suppresses itself for viewers already on Pacific** rather than saying the same thing twice. Config lives in `config/eventWindow` (name, `startHourPacific`, `endHourPacific`, `enabled`), readable by any signed-in client and writable by nobody, same as `config/matchSettings`.
    - **The countdown is deliberately the first piece built, ahead of the push.** A notification is one moment that can be missed, muted, or denied at the permission prompt; a countdown on Home sets the rhythm every time the app is opened, works for everyone regardless of notification permission, and needs no backend at all.
    - **Pacific time is computed in pure Dart rather than via a timezone package** (`lib/core/services/event_window.dart`) — the US daylight-saving rule is fixed by statute and short to express, and this project's Android toolchain has a documented history of dependency conflicts. **20 Dart tests** (`test/event_window_test.dart`) cover it, including both transition days, a month whose 1st is itself the target weekday, and the case where the offset at "now" differs from the offset at the window instant (computing from "now" would put the window an hour out for that entire day). This is tested heavily because the failure mode is invisible: a countdown silently an hour wrong for a few weeks a year looks completely normal, and the symptom is people arriving when nobody else does — which reads as "the app is dead," not "the clock is off."
    - **Config parsing is bounds-checked per field** for the same reason match settings are: the document is hand-edited in the Firebase console with no validation in between, and a `startHourPacific` of 47 would count down to a moment that never arrives. An end at or before the start falls back too. One bad field never discards the rest of a good config, and a disabled or unreadable config renders **nothing** — a broken promo must never be the reason Home looks wrong.
    - **Verified live on an emulator against the deployed config**: the banner showed "Sixes and Sevens / Starts in 17h 28m / 6pm-7pm Pacific"; changing the Firestore document to a different name and an hour covering the current time flipped the **running app** to "Roast Hour is LIVE / 27m left" with no rebuild, proving the live-config path works exactly as intended for a name and format the developer has explicitly said are provisional.
  - **LIVE ONLINE COUNT — BUILT.** `publishOnlineCount` (`functions/presence.js`, scheduled every minute) counts people **waiting in a matchmaking queue plus people already mid-match** and publishes the total to `stats/presence`; `EventWindowBanner` renders it as "N roasters online now". It counts both states because someone mid-battle is emphatically *here* — excluding them would make the app look emptiest at exactly the moment it's busiest — and it counts nobody else, because someone idly browsing the leaderboard isn't available to battle and including them would inflate the number into a lie.
    - **The number's only value is being TRUE**, so every ambiguous case renders **nothing** rather than a guess: zero, stale (older than 5 minutes), unreadable, or missing all collapse to an empty widget. A "0 roasters online" label is an argument *against* opening the app, and a frozen number from an hour ago costs the counter its credibility the first time someone queues against it and finds an empty room. Ghost entries from crashed clients are excluded using the **same staleness threshold the pairing logic uses**, pinned by a test, so the count can never advertise players the matchmaker has already written off.
    - **A scheduled job rather than a callable or an activity-driven write**, for cost reasons that matter given this doc's repeated viral-spike concerns: a callable costs one invocation per client per poll (scaling with the traffic this feature exists to create), and writing from `pollMatchmaking` would fire every 3s per waiting client — roughly 576k Firestore writes/day for 20 people queueing, against a 20k/day free tier. A fixed once-a-minute job costs 1,440 writes/day whatever the user count, every client reads it through one cheap listener, and it has **no staleness hole**: when everyone closes the app the next tick still publishes zero.
    - **`stats/{document}` is readable by any signed-in client and writable by nobody** — a client that could write it could fake a busy app.
    - **A real bug was caught by verifying the output rather than trusting the deploy.** `MODES` was never in `matchmaking.js`'s exports, so `publishOnlineCount` threw "MODES is not iterable" on every single run. The deploy reported success, the function's own try/catch swallowed the error, and the only symptom was a `stats/presence` document that silently never appeared. The pure counting helper's 12 tests could never have caught it — the break was in the *seam between two modules* — so a test now asserts the import contract itself. Worth remembering as a general lesson: a green deploy says nothing about whether a scheduled function actually works.
    - **Verified live end-to-end**: with a synthetic queue entry present the document read `{waiting: 1, total: 1}` and a real device rendered "1 roaster online now"; removing the entry returned it to zero within one tick, confirming departures are tracked and not just arrivals.
  - **Quiet-queue nudge — BUILT.** After ~25 seconds of fruitless searching, `MatchmakingScreen` surfaces the window ("It's quiet right now — {name} is the busiest hour of the day, 6pm-7pm Pacific"), or "a few people are around, hang tight" when the count says otherwise. Held back for the first stretch so a pairing that arrives in ten seconds isn't preceded by an apology, and suppressed entirely *during* the window, where there's nothing better to promise. This is the highest-conversion place in the app to mention the window: someone staring at a spinner has just discovered the exact problem it exists to solve.
  - **DAILY PUSH — BUILT** (`functions/eventWindowPush.js`, scheduled). Sends "**{name} starts now**" when the window opens and a "**Last call for {name}**" 15 minutes before it closes, quoting the live online count when there is one ("7 roasters are already on. Come get someone.") and falling back to count-free copy when there isn't — the number is only persuasive while it's true.
    - **POLLED every 5 minutes rather than pinned to a 6pm cron.** The hours live in Firestore and are explicitly provisional, so a cron fixed at deploy time would silently keep firing at the old hour after the developer retuned the window from the console. Polling costs a few hundred no-op invocations a day, which is nothing, and keeps one source of truth.
    - **Idempotency is the property that matters**, and it's enforced by a `stats/eventWindowPush` marker keyed by **Pacific day** plus which kinds have already gone out. Because this runs on a timer, without that marker it would re-send on every tick — and nothing gets an app muted faster than the same notification twice, which at the OS level costs you *every* future category too. The marker is **claimed BEFORE sending**, deliberately: missing a push costs one quiet evening, duplicating one can cost a user permanently.
    - **A late recovery sends the last call, not a stale "starting now."** If the job is down through 6pm and recovers at 6:50, announcing the window "starts now" would be actively false — so past the lead point the last call supersedes it rather than both firing back to back.
    - **Pacific time is read via `Intl` / the real IANA database here**, not the hand-rolled daylight-saving rule the Dart client uses. Node ships full ICU, so there's no reason to reimplement the rule server-side and two chances to get it wrong. A test asserts the server and client agree on the default hours, since they are two implementations of one window — if they drift, the app counts down to one time and notifies at another.
    - **PER-CATEGORY MUTE TOGGLES — BUILT**, closing a gap open since push notifications were first added. `notificationPrefs` on the user document, five categories (`match_found`, `event_window`, `vote_reminder`, `tournament`, `rank_change`), honoured server-side in `functions/notifications.js` and editable in `NotificationSettingsScreen` (bell icon on Home). **`notifyMatchFound` now respects it too.** Match-found is included in the mutable set on purpose: it's the most useful notification in the app, but forcing it on someone who switched it off is how an app earns a system-level block, which silences everything and can't be undone or even detected from inside the app. **Absent preferences mean opted IN** — every existing account has no preferences map, and treating absent as opted-out would have silently switched notifications off for the entire userbase, the same trap as the missing-`accountStatus` bug. Only an explicit `false` opts out, pinned by tests.
    - **The marker records the send result** (`lastResult: {sent, failed, recipients}`) so a scheduled push's outcome is inspectable without Cloud Logging access. A scheduled job has no user watching it fail, so "silently sent to nobody" is otherwise indistinguishable from "worked" — which is exactly how the `MODES` export bug hid.
    - **Verified live end-to-end**: with the window armed to cover the current minute, the scheduled function fired, recorded `sentKinds: ["start"]`, reported `{recipients: 2, sent: 2, failed: 0}`, and a real backgrounded device showed "**Sixes and Sevens starts now / The busiest hour of the day. Come get someone.**" in its notification shade. A subsequent tick sent nothing, confirming the idempotency marker holds. 25 local tests cover the schedule, the Pacific clock, the copy, and the preference rules.
    - **Known gap, unchanged**: notifications still land on FCM's `fcm_fallback_notification_channel` (shows as "Miscellaneous" in system settings) rather than a properly named channel, which needs native channel creation.
  - **WHAT COUNTS AS A WINDOW MATCH — DECIDED AND BUILT, before any reward was attached to it.** Qualification is judged at the **START** of a match, never at the end: a battle that kicks off at 6:58 and runs past 7:00 qualifies in full. Judging on completion would penalise people for playing a long match and, far worse, give them a reason to rush or abandon one to beat the clock - the exact opposite of what an hour designed to get people battling should encourage. There is deliberately **no partial credit and no proration**.
    - **Queue-entry time counts too, within a bounded grace** (10 minutes): queue at 6:58 during a thin pool, get paired at 7:02, still qualified. Matchmaking latency is not the player's fault, and losing a bonus to it is the kind of arbitrary penalty that makes a reward feel rigged. The grace is **bounded rather than open-ended** specifically because the planned standing-challenge design lets queue entries live for hours - without a cap, a challenge left at 6:59pm would still be minting bonuses at midnight.
    - **The determination is stamped on the match document at pairing time** (`eventWindow: {qualified, name}`), not recomputed later - same principle as the stamped match settings and vote confidence. A match is judged by the rules in force when it was played, so retiming, renaming or disabling the window from the console never retroactively rewrites history. It also means anything built later (the 2x points multiplier, a streak, window-only cosmetics) reads one boolean instead of each re-deriving a timezone rule.
    - **Both players always get the same answer**, since it is one field on one shared document, and it is resolved from the **earlier** of the two players' queue times - whoever was waiting first is the one the latency actually cost.
    - **Config and the Pacific clock now live in one shared server module** (`functions/eventWindow.js`), used by both the push scheduler and this, so the two cannot drift into disagreeing about when the window is.
    - **A real bug was caught by these tests**: `Number(null)` is `0` and finite, so a coercing filter let a MISSING opponent queue time win the `Math.min` as an epoch timestamp - placing the match in 1970 and silently denying a legitimately earned bonus. Exactly the failure mode this whole section exists to prevent, found before it could reach anyone.
    - **Verified against the deployed backend** with two real accounts through the real callables: a pairing made with the window open is stamped `qualified: true`, and one made with it shut is stamped `false`. Plus 19 local tests, including explicit assertions that the rule never consults completion time.
  - **PRE-COMMITMENT — BUILT.** An "I'm in tonight" button on the Home banner, shown only ahead of the window (once it's running, "I'm in tonight" is a worse call to action than simply battling, which is already one tap away), plus "N in tonight" beside it. Tapping again withdraws.
    - **Two payoffs, and the second is the one people underrate**: stating an intention measurably raises follow-through, and it produces a **predictable pool size** — matchmaking currently just hopes enough people turn up at once, and this turns that hope into a number visible *before* the window opens. That both reassures whoever is deciding whether to bother and tells the developer whether tonight is worth being online to seed.
    - **Keyed by the Pacific day of the upcoming window, not the calendar date or the viewer's local date.** Two separate reasons, both load-bearing: a commitment made at 8pm must book **tomorrow** rather than an evening that has already happened, and a viewer in Sydney whose local calendar already reads tomorrow must still commit to the same night as everyone else — otherwise the count splits across two keys and both look emptier than the truth. Implemented on both sides (`upcomingWindowDayKey` in `functions/eventWindow.js` and `lib/core/services/event_window.dart`) with **one-for-one mirrored tests**, because if they drift someone commits to one night and is counted for another and nothing would surface it.
    - **The count piggybacks on the existing once-a-minute presence publisher** rather than getting its own job: it writes to the same `stats/presence` document clients already listen to, so a second number costs no extra write, no extra listener, and no extra scheduled job. It uses an aggregation `count()` rather than reading the matching documents, which stays cheap precisely as the number grows. Same honesty rule as the live online count — **"0 in tonight" is never rendered**, since it's an argument against showing up.
    - **The commitment is a plain client write** to a non-protected field, not a Cloud Function. There's nothing to protect: the only thing a modified client could do is commit itself, which it can do legitimately anyway, and the count can't be inflated beyond one per account. Keeping it a direct write means the button responds instantly with no cold start.
    - **Verified end-to-end**: committing raises the published count by exactly one, the published key matches tonight, a commitment for a *different* night is correctly excluded, and withdrawing returns the count to baseline — then on a real device the button flipped to "You're in tonight", "1 in tonight" appeared beside it after the next publish, and tapping again withdrew. The count lags by up to a minute by design, since it's a once-a-minute aggregate.
    - **Committed users now get DISTINCT PUSH COPY** ("You said you would be here. So are 4 others." / "You said you were in. 3 roasters still on - one more battle?"). This is the mechanism pre-commitment actually relies on: an intention only raises follow-through if something reminds you that you made it. Sending the generic broadcast to someone who deliberately opted in would waste the strongest signal the app has about who intends to show up. Costs one extra send, split by the same day key. Tested for plural agreement too, since "So are 1 others" is the kind of thing that makes an app feel unfinished.
  - **TUTORIAL LINE — BUILT.** The closing panel of the onboarding tutorial now reads "{name} is the busiest hour of the day - 6pm-7pm Pacific. That is when you will find people fastest." Said once, there, because the hardest part of a scheduled event is getting people to remember when it is and that panel is the one screen every new player is guaranteed to read. Pulled from live config rather than hardcoded, since the name and hours are provisional; it is read **once** rather than watched (a banner changing mid-sentence would be stranger than a slightly stale one) and starts at the documented defaults, so an unreadable config still prints a correct sentence and never blocks onboarding. Verified on a device by resetting the tutorial flag and clicking the whole flow through.
  - **Where it gets communicated**: one line in the tutorial (**BUILT**); a permanent countdown on Home (**BUILT**, above); the daily push plus a last-call nudge; every TikTok caption; and — highest leverage — **the empty-queue state**, where someone who queues off-peak and finds nothing should be told "quiet right now, Sixes and Sevens is at 6pm Pacific, N people are in — want a reminder?" That converts a matchmaking failure into a scheduling nudge at the moment the user is most receptive.
  - **Guard against making off-peak feel punished**: multiplier, never a penalty. The standing-challenge mechanic (see Async Matchmaking Revision) is what keeps off-peak productive rather than broken.
  - **RANKED ONLY DURING THE WINDOW — DECIDED, and BUILT** in `battleEntitlement` (`functions/entitlement.js`), where it binds **every tier including subscribers** — it is a liquidity rule, not a paid perk, so buying a subscription must not let someone split the pool. The new-player carve-out is implemented as `rankedMatchesPlayed === 0`. Like the rest of that policy it is live only when `config/monetization.enabled` is true, which it currently is not. Practice is unavailable during Sixes and Sevens; everyone plays Ranked. Two reasons: it stops the pool splitting into two thinner queues during the single hour designed to make it ONE crowd, and it makes the hour mean something — *the hour when everything counts*. It also lines up with the monetization model, where free players' one hour is ranked-only anyway, so Practice has no reason to exist then.
    - **One carve-out is REQUIRED or this backfires**: allow Practice during the window for players who have not yet played a ranked match. The daily push fires at 6pm, so the window brings the most fresh installs of the day, and a brand-new user must never find every mode unavailable on their first session. (With the ranked unlock gate removed this is a much smaller hole than it would have been, but the nudge-to-practice path still needs somewhere to go.)
    - **Store it as a flag on `config/eventWindow`**, not in code — same reasoning as the name and the hours. This is exactly the kind of rule worth trying both ways during the beta.
  - **The free-battler carve-out is what makes the whole monetization model work.** Lapsed trial users keep ranked battling during this hour forever (see Monetization Model). It converts the window from a retention nudge into the load-bearing fix for the model's one structural weakness — a trial population expires where a freemium tier accumulates, so without this the battler pool would drain whenever acquisition slowed. It also concentrates free players into exactly the hour where concentration is wanted, and it means the subscription sells **convenience** ("battle whenever") rather than power, which is the shape that does not corrupt a competitive ladder.
  - **SHORT JUDGING WINDOW FOR WINDOW MATCHES — considered, DEFERRED (not rejected).** The developer proposed that matches played during the hour must be judged in a much shorter window than the standard 24 hours, so results land live while the crowd is still online. The instinct is right — the judges already exist during that hour and a 24-hour window spends them on nothing — but two problems stopped it being built now:
    1. **It could make the hour count for LESS, inverting the intent.** Rating scales by how much judgement a match actually received, so a 30-minute window only beats 24 hours if half an hour of Sixes and Sevens out-produces a quiet day. At beta volume it very likely will not, which would make the matches most meant to matter the thinnest-judged in the app.
    2. **It collapses the clip opt-out window to minutes.** The takedown deadline is deliberately tied to voting closing (see Clip Takedown & Participant Objection), so someone decides before knowing the result. Half an hour is not long enough for a considered decision about whether a video of yourself goes public, and that is the one place rushing a user is genuinely unfair.
    - **The recommended alternative, if this is revisited: close a match EARLY once it reaches full vote confidence**, leaving the 24-hour window as the fallback. Same live-event effect during the hour, no thin-result risk, self-adjusting as the userbase grows, and it is one rule rather than a special case for window matches. Pair it with a **"2 more votes and this is decided"** indicator in the Judge feed instead of a countdown — it makes a single judge feel decisive and, unlike a timer, cannot manufacture a thin verdict.
    - **The appointment half of the idea is worth keeping separately**: a scheduled moment when results drop is a real retention mechanic, but it belongs in a next-morning recap (which also feeds the planned morning-after clip), not in the finalisation rule. Nobody's rating should be on a stopwatch.

- **The Sixes and Sevens bonus is a POINTS multiplier, NOT a rating multiplier — decided explicitly, after the question was raised.** Points and rating are separate systems (see Ranking System): points only ever increase and buy cosmetics, rating goes up and down and drives rank. Doubling points during the window is pure carrot with no downside risk. **Doubling RATING during the window was considered and rejected**, for reasons worth recording so it isn't revisited:
  - **It would deter exactly the people the window needs.** A rating multiplier cuts both ways, so at high rating the correct play becomes "don't battle during Sixes and Sevens, protect your rank" — the best roasters get a mathematical reason to sit out the hour whose whole purpose is to have them in it.
  - **It breaks what Elo is for.** K-factor is calibrated to how fast a skill estimate should converge; scaling it by time-of-day means two equally skilled players diverge based on their work schedule, contradicting this doc's "skill-based, not chance" premise. Someone who works evenings shouldn't be locked out of the fast lane.
  - **It would muddy the vote-confidence multiplier** (see functions/rating.js), which scales K by *evidence*. Stacking an arbitrary time-based multiplier on top of an evidence-based one makes K stop meaning anything.
  - **The desired effect happens anyway, honestly**: more people online during the window means more people voting, which means matches reach full vote confidence instead of being discounted. Playing during Sixes and Sevens genuinely does move rating more — not via a bonus, but because the result is actually being judged. Ungameable, and needs no new code.
  - **Related correction worth recording**: vote confidence is a *discount for thin evidence, capped at full* — never an amplifier. At the configured threshold and above you get the NORMAL rating change; below it you get a reduced one. Nobody ever gets more than standard K. Off-peak matches are therefore not "safer," just less-evidenced, and that discount disappears as volume grows.
  - **The 2x should apply to JUDGING during the window too, not just battling.** Votes are the scarce resource, and this closes the loop: more judges during Sixes and Sevens means more full-confidence results, which makes the window the place where rating actually moves.
- **Push notification categories — DECIDED**: beyond match-found, also send push notifications for vote reminders (encouraging voting during the 24-hour window — ties into the voting-incentive backlog goal), tournament alerts (start/results), and rank-up/rank-down changes. **Vote reminder frequency — DECIDED**: periodic nudges throughout the 24-hour voting window (not just a single reminder) — exact cadence/count not yet specified. **Notification settings — DECIDED, and now BUILT**: per-category toggles in settings (not one global on/off switch) — users can mute vote reminders while keeping match-found alerts on, for example. See the Sixes and Sevens push status note for the implementation (`notificationPrefs` on the user doc, enforced server-side in `functions/notifications.js`, edited in `NotificationSettingsScreen`). **VOTE REMINDERS — BUILT** (`functions/voteReminder.js`, `voteReminders` scheduled every 120 minutes). Votes are the scarce resource the ladder runs on: an unjudged battle is not merely unwatched, it is a match that barely counted for the two people who played it.
- **THE RISK HERE IS FATIGUE, NOT UNDER-SENDING**, so the design is deliberately conservative: at most **one reminder per person per day**; nothing at all when nothing is genuinely urgent; **never during Sixes and Sevens**, where the event push already fired and people are battling rather than scrolling; and a cap of 200 recipients per run so a bug is discovered at that size rather than at userbase size. CLAUDE.md's "periodic nudges throughout the window" is satisfied by the SWEEP being periodic, not by any one person being pushed repeatedly.
- **Only under-judged matches CLOSING SOON qualify** (fewer than 8 votes, inside 6 hours of the deadline). A well-judged battle needs no rescuing and one with a full day left can be rescued later, so neither justifies spending someone's attention.
- **Participants get reciprocal framing** ("Your battle is being judged - return the favour"), which is both more persuasive and more honest. That variant states **no count**, deliberately: one multicast carries one body, but each participant's true number differs since they cannot judge their own battle, so a shared figure would be subtly wrong.
- **Three bugs were caught before this shipped, two of them the same trap this project keeps hitting:**
  1. The recipient query filtered on `notificationPrefs.vote_reminder != false`. A Firestore `!=` matches only documents where the field **exists**, so it would have silently excluded every account with no preferences map — the majority, and the ones `notifications.js` documents as opted IN. **The fourth time this project has hit the missing-field trap**, after `accountStatus`, `createdAt` and `pointsBalance`. Removed; `sendToUsers` already honours the preference where it is correct.
  2. The day record used `FieldValue.increment(1)` alongside a new day key, so yesterday's count carried into today and anyone reminded once yesterday would be blocked all of today. Now written absolutely, pinned by a regression test.
  3. **The query needed a composite index that did not exist**, and would have thrown on every run — swallowed by the scheduler's own try/catch, showing up as a job that silently did nothing. Exactly how the `MODES` export bug hid. Fixed by ordering explicitly so it reuses the existing `status`+`completedAt` index rather than adding one.
- **Verified by running the real sweep against real Firestore** (which is what caught the index bug — a green deploy proves nothing for a scheduled function): nothing sent when nothing is urgent, a real urgent match triggers a run with real recipients, the day record is written, a second sweep does not re-remind, the sweep stands down inside the event window, and a finalized match stops being a reason to interrupt anyone. **7 live checks plus 18 local tests.**
- **NOT verified: the deployed scheduler actually invoking it.** Forcing a run was attempted and refused — the Admin service account lacks `cloudscheduler.jobs.list`. The function is registered as `scheduled` alongside the other working jobs, and the local run exercised the same require-and-destructure that broke last time, but the first real firing is worth a glance at the logs.

**Still unbuilt: the tournament send** — its category exists and is already mutable, but nothing emits it yet.
- **Mature content consent at signup — DECIDED**: ALL account tiers (Spectator AND Battler) see a general "this app contains mature/offensive content" consent screen at signup. This is separate from and in addition to the Battler-only Recording Consent screen (which applies specifically before an actual match, not at signup).
- **Mid-match disconnect/forfeit — DECIDED**: if a user disconnects before their first roasting turn completes, treat as no-contest (no rating change, both requeued). If a user disconnects AFTER roasting their opponent but BEFORE their opponent gets to roast back, count it as a loss for the person who left (prevents rage-quitting to dodge a response).
- **Tie votes — DECIDED**: a tied vote results in no rating change for either player (counted as neither a win nor a loss) — simplest and hardest to game, avoids needing a coin-flip or sudden-death tiebreaker mechanic.
- **Blocking — DECIDED and now BUILT** (`functions/blocking.js`, `setBlocked` / `getBlockedPlayers`, plus a "Block this player" option on each battle in My Battles and a `BlockedPlayersScreen` on the profile). Users can permanently block a specific opponent after a match, preventing future pairing. Separate from reporting/banning — a personal preference tool, not a moderation action.
  - **IT WAS DECIDED LONG AGO AND WAS UNREACHABLE UNTIL NOW, which is the part worth remembering.** `blockedUserIds` was already honoured by matchmaking (two-way) and, once built, by the player directory — but **nothing in the app ever wrote it**, so both systems were faithfully enforcing a list that could only ever be empty. A safety control that exists only in the data model protects nobody. Found by asking "can a user actually do this?" rather than by anything failing.
  - **Silent by design**: the blocked person is never told. Announcing it invites exactly the retaliation the block exists to prevent.
  - **Reversible, and that is not optional.** Matchmaking and the directory both honour the list, so without an unblock screen a mistaken block would permanently and invisibly shrink someone's opponent pool with no way back — a control you cannot reverse is a trap, not a preference. The list is served with usernames so unblocking is not a matter of picking from raw uids, and a **deleted account still appears** (as "Deleted account") so it can never become unremovable.
  - **Confirmed rather than instant**, because the consequence is invisible — nothing afterwards tells you the pool got smaller. The dialog says plainly that it is private and reversible, since the fear that stops people blocking is usually that the other person will find out.
  - **Capped at 200**, for a mundane reason rather than a policy one: the list lives on the user document, which is read on every entitlement check, every queue entry and every Home load, so an unbounded array would make all of those progressively more expensive. **Unblocking still works at the cap** — otherwise a full list would be a trap in both directions.
  - Written in a **transaction**, so two rapid taps cannot each read the same array and write conflicting versions, silently dropping one.
  - **Private storage (2026-12-17, NOT yet deployed)**: the list moved from the public `users/{uid}.blockedUserIds` (readable by every member) to server-only `userPrivate/{uid}.blockedUserIds`. Every server reader merges private + any legacy public copy (`blocking.js` `mergeBlocked` / `withBlocks` / `blockedIdsFor` / `withBlocksMany`); `migrateBlockList` moves + deletes the public field lazily on setBlocked, getBlockedPlayers and finalizePhoneSignup (once per app open); `migrateAllBlockLists` is an unwired one-off sweep. firestore.rules now freezes the public field (create + update). Challenge-by-email was removed at the same time (leaked account existence): username or phone only.
  - **Verified end to end against the deployed backend**: before blocking the opponent is findable; blocking writes the list; the directory then hides them from me **and me from them**; **matchmaking refuses to pair the two**; blocking twice is a no-op; self-blocking is refused; the list names who is on it; and unblocking makes them findable again. **11 live checks plus 10 local tests.**
- **Repeat-opponent cooldown — DECIDED**: ideally a 1-day cooldown before the same two people can be re-matched — but if no other opponent is available, they can still be matched again sooner (falls back like the tier-expansion matchmaking logic, availability takes priority over the cooldown when the pool is small). Serves two purposes: keeps matchups varied/interesting, and helps mitigate the collusion/rating-manipulation concern (two accounts repeatedly battling each other on purpose to farm rating).
- **Rate limiting — DECIDED: no limit for V1, revisit later**: developer decided not to impose a daily match cap right now. Flagged as a backlog item to revisit if bot/spam farming actually becomes a problem in practice.
- **Judging**: Community vote ONLY for V1 (no AI judging). Registered + CAPTCHA-verified users get a 24-hour window to vote on winner. Vote count determines winner. **Voting eligibility — DECIDED**: the phone verification already completed at signup is sufficient — no separate re-verification step at the moment of voting. Combined with the CAPTCHA gate, this is treated as sufficient layered anti-fraud defense; extra friction at voting time would hurt participation without a clear fraud-prevention benefit. Revisit only if vote manipulation is actually observed.
  - **Build Order step 5 implementation status**: `castVote` Cloud Function + `VoteScreen`/`VoteEntryScreen` built and verified live end-to-end (real vote written to Firestore, live tally updated). Key implementation notes:
    - **CAPTCHA provider switched from Google reCAPTCHA v2 to Cloudflare Turnstile** after live testing showed reCAPTCHA's image-grid challenges (crosswalks, buses, etc.) are high-friction for real users — worth knowing this was PARTLY an artifact of testing via scripted ADB taps, which read as bot-like and escalated reCAPTCHA to harder challenges more than a real user would typically see, but the friction concern is legitimate regardless. Turnstile's "Managed" mode is usually a single click or fully invisible. Both providers were wired the same way (self-authored WebView + HTML page, not a third-party wrapper package), so the swap only touched ~4 files and one Cloud Function URL — see `lib/widgets/turnstile_challenge.dart`, `assets/turnstile.html`.
    - **No discovery feed exists yet** (see Discovery/feed section) — `VoteEntryScreen` is a manual matchId-paste placeholder for testing, not the real entry point.
    - **Sensitive logic is entirely server-side** in `functions/index.js`'s `castVote`: Turnstile verification (secret key never touches the client), 24h window enforcement, one-vote-per-account (ballot doc ID = voter uid), match-participant exclusion (can't vote on your own match), and account-age vote-weight (< 24h old account = 0.5 weight, matching the Spectator Accounts section's V1 baseline) — confirmed live, a sub-24h-old test account correctly got weight 0.5.
    - **Firestore schema note**: ballots live at `votes/{matchId}/ballots/{voterId}` per the documented schema (not nested under `matches`). Firestore rules block all direct client writes to `votes/**` — only the Cloud Function (Admin SDK) can write ballots.
    - **Three real infrastructure bugs hit and fixed during this work**, worth knowing about if touching Cloud Functions again:
      1. `firebase-functions-test` (dev-only, unused) had a peer-dependency conflict with `firebase-admin` v14+ — removed it rather than pinning `firebase-admin` down.
      2. **A fresh 2nd-gen Cloud Function's "allow public invocation" IAM binding did not apply automatically on deploy** (`firebase deploy` normally handles this) — got a Cloud Run-level 401 ("access token could not be verified") for every call, even correctly-authenticated ones, until manually setting the Cloud Run service to "Allow public access" in the GCP console (Cloud Run → castvote → Security/Permissions). This is the Cloud Run infrastructure layer rejecting the request before it ever reaches Firebase's own `request.auth` check inside the function — the two are different security boundaries. If a future Cloud Function mysteriously 401s despite correct client auth, check this first. This setting is service-level and should survive future deploys.
      3. **`firebase-admin` v14's classic namespaced API (`admin.firestore()`, `admin.auth()`) throws `TypeError: ... is not a function`** when only `require("firebase-admin")` is used — needs the modular API instead (`require("firebase-admin/firestore")` → `getFirestore()`, etc., as used in `functions/index.js` now). Not caught by local testing since there wasn't any — a real gap, worth adding basic Cloud Function smoke tests before this grows further.
    - **SUPERSEDED**: this note previously said match participants' Firestore UIDs were exchanged peer-to-peer over the Agora data channel, and that `MatchScreen` wrote the `matches/{matchId}` doc directly from the client at verdict time. Both are now false — the match document is created server-side at pairing time and both players' identities come from the pairing itself. See the Matchmaking Queue Architecture status note below.
- **Username impersonation (celebrities/public figures)**: not a V1 concern per developer — no dedicated reserved-name/impersonation check planned for now.
- **Modes**: Exhibition (casual, doesn't affect ranking), Ranked (affects rating), Tournament (bracketed, prizes).
- **Ranked unlock gate — DECIDED: REMOVE IT ENTIRELY** (built, now to be torn out). Ranked becomes available immediately on signup.
  - **The tutorial already does the gate's job, and does it better.** The gate existed so nobody entered a rated match without knowing the mechanics — but the tutorial is a real practice round with live turn machinery, a working clock and the muting rule, and it is already mandatory before a first match. The gate was largely redundant with it.
  - **It actively fights the new monetization model.** Free players' one hour is ranked-only (see Sixes and Sevens), so a gate that locks Ranked behind practice matches would lock free users out of the only battling they get. During the window it would be worse than redundant — the daily push fires at 6pm, so that hour brings the most fresh installs, and a new arrival would find practice blocked *and* ranked locked, i.e. locked out of the entire app on their first session at the busiest moment of the day.
  - **Liquidity is the binding constraint**, and every gate taxes a pool that is already too thin. Ranked is also where all the value is — content, votes, rating, prizes — so funnelling people there faster is the goal.
  - **A new player in Ranked is fine**: the high K-factor for new accounts settles them to their real level within a handful of matches, and vote confidence already discounts thin early results.
  - **Replaced by a one-time SOFT NUDGE** ("Want a practice round first?") with a Skip button — same guidance, no lockout.
  - **Knock-on effect, accepted**: Practice becomes close to vestigial, a warm-up mode people rarely touch. Consistent with renaming it and demoting it to a quiet secondary, and it makes the free-tier practice cap largely moot as a monetization lever — the real levers are now the trial and the window.
  - **Code to remove**: the `enterQueue` server-side check, the `exhibitionMatchesPlayed` counter increment in `completeMatch`, the grandfathering regression test, and the Home progress copy.
- **SUPERSEDED — original gate implementation, kept for context.** Ranked stayed locked until **3 exhibition matches** were completed (a placeholder inside the "a few" the decision left open, wanting tuning like the rank thresholds). Enforced server-side in `enterQueue` — the client's button state is a convenience, the callable is the actual gate. `exhibitionMatchesPlayed` increments in `completeMatch` **on completion, not on pairing**, so abandoning matches can't speed-run the unlock. Home shows real progress ("2 more exhibition matches to unlock Ranked") rather than a silent lock, per the decision that the progress be visible; a disabled button with no explanation reads as a bug.
  - **Anyone who has already played a ranked match is grandfathered in.** Without that, introducing the gate would have retroactively locked out every existing account — their exhibition counter has never been written, so it reads as zero even for someone who has been playing ranked for weeks. Exactly the same class of trap as the missing-`accountStatus` bug that locked pre-existing accounts out of matchmaking entirely, and pinned by a regression test.
  - Verified against the deployed backend: a new account is locked with a helpful message ("Play 3 more exhibition matches to unlock Ranked"), Exhibition still queues normally while locked, and 4 local tests cover the boundary and the grandfathering.
- **Discovery/feed — DECIDED**: completed ranked (and tournament) matches are visible/browsable to ALL users in an in-app discovery feed, not just the two players and voters. Ties in with the existing "top-5 roasters" website homepage concept — worth an in-app equivalent feed for engagement. **Sort order — DECIDED**: two-tab approach — default "Recent" tab (most recent first, guarantees every match gets visibility during its 24-hour vote window) plus a secondary "Trending" tab (sorted by vote count) for browsing top content. Avoids the cold-start trap of a trending-only feed (zero-vote matches never surface, so never get voted on). **DECIDED**: paid/promotional comedian matches (see Marketing — Comedian Promo Stunts) get their own separate "Featured" spotlight, distinct from Top 5 and Trending — makes sense given they're a distinct, curated content type rather than organic community content.
- **Username content filter — DECIDED**: usernames are filtered for slurs/offensive content at creation (basic profanity/slur word-list check, or reuse the moderation API already planned elsewhere). Distinct from the in-battle free-speech policy — usernames are permanent, unavoidable, and publicly displayed (leaderboard, website, hall of fame) to people who never opted into the battle format, and persistent public identifiers are something app stores actively review even for otherwise permissive apps.
- **Username changes — REVERSED IN THE UI (2026-09-14, developer's call): the change-username control is pulled from the Profile screen; usernames are effectively set-once at signup.** The developer decided a profile is where you SEE who you are, not where you are nudged to rename yourself, so the username now renders as a read-only heading at the top of `ProfileScreen` (via `_IdentityHeader`) and the editable `UsernameCard` is no longer mounted. **This is a UI-only removal, deliberately reversible**: the `setUsername`/`checkUsername`/`getUsernameState` backend and its 30-day cooldown, uniqueness claim and content filter are all untouched (still used at signup), and the `UsernameCard` widget still exists in `form_card.dart` — re-mounting it restores changes in one line. Original decision follows, kept because it is what the backend still implements and what a future re-enable would use.
- **SUPERSEDED — original decision**: allowed, but with a cooldown (e.g. once every 30-60 days, exact interval TBD) to prevent using frequent changes to dodge recognition after bad behavior or cycle around moderation. Same content filter applies on every change, not just at initial signup.
- **BOTH OF THE ABOVE ARE NOW BUILT** (`functions/username.js`, `checkUsername`/`setUsername`/`getUsernameState`), along with a third gap the audit turned up that neither decision mentions: **usernames were not unique**. Two accounts could both be "TheGOAT", which on a leaderboard, in a block list, in a report queue and in the referral field are the same person to every reader. Uniqueness is enforced by a `usernames/{lowercasedName}` claim collection, claimed and released inside the same transaction that writes the name — a read-then-write would let two people submitting the same name in the same second both through, and the loser would only discover it when someone else's name appeared on their profile.
  - **THE RULE IS WHAT MAKES ANY OF IT REAL.** `firestore.rules` now refuses the client `username`, `usernameLower` and `usernameChangedAt` on **create as well as update** — previously the client wrote its own username at signup and could rewrite it at any time afterwards, so a filter would have inconvenienced nobody but the honest. Signup therefore creates the user document **without** a name and then calls `setUsername`; the create rule asserts the field is absent, because allowing it at create would leave the filter bypassable at the exact moment the name is chosen. The claim collection is closed to clients for read as well as write, being a complete name-to-account map.
  - **WHAT THE FILTER TARGETS, and what it deliberately does not.** Hate and impersonation, not profanity — this app permits offensive comedy by design, so a filter that rejects "DamnGood" is enforcing a rule this product does not have. Names are matched after mapping confusables (`n1gg3r` and `nigger` are one string by the time the list is consulted), in two tiers: long unambiguous terms by **substring**, short ones that live inside ordinary words (`spic`, `coon`, `admin`, `cock`) as **whole tokens only**, split on separators, digits and capitalisation so `Ben_Admin` and `BenAdmin` both surface `admin`. Platform and staff names are reserved, since "Support" in a report queue is a phishing primitive rather than a joke.
  - **A REAL TRAP AVOIDED, worth keeping written down.** The obvious way to defeat padded evasion ("niiiice") is to collapse repeated letters to one — which also turns **Nigeria** into a string containing a slur, so a Nigerian flag in a username would be refused as hate speech. Runs collapse to **two**, which kills the padding trick and leaves real words and real place names intact. Roughly half the local tests exist to assert that ordinary names PASS: Nigeria, Scunthorpe, Despicable, Raccoon, Badminton, Cockburn, Dickinson. Those are the ones to keep when the word lists are next edited.
  - **The refusal never names the term that matched** ("That username isn't available"). Quoting it back is a free lesson in what to type instead, and the message is true either way.
  - **The cooldown is 30 days and starts at the first CHANGE, not at signup** — someone who typos their name during onboarding should be able to fix it, and the behaviour being guarded against needs at least one change to begin. Re-submitting the same name, or only its capitalisation, is not a change and does not spend it. Both the interval and an `extraBlocked` list are read from `config/usernamePolicy`, bounds-checked per field, so the first false positive reported in the beta is a console edit rather than a deploy.
  - **A BACKFILL WAS REQUIRED AND HAS BEEN RUN** (`functions/live/backfillUsernameClaims.js`, 8 accounts, idempotent). Every account predating this had a name but no claim, so until it ran those names read as **free** — meaning adding the protection would itself have introduced the impersonation it exists to prevent. **Account deletion now releases the claim too**, or every deleted account's name would be reserved forever and the claim would outlive an erasure request as a record tying a name to a uid.
  - **Verified**: 27 checks against the deployed backend (including a **control** asserting the same REST write path CAN set an unprotected field, so the two rule checks cannot pass merely because the request was malformed, and an end-to-end replay of the real signup sequence as a CLIENT rather than through the Admin SDK, since every other check bypasses the create rule signup actually hits) plus 24 local tests. **Verified on a device end to end**: signing up as "Admin" is refused in the form with "That username isn't available", and the same email then signs up successfully as "SoloProbe" - which Firebase would have rejected as already-in-use had the refused attempt created an account, so the check provably runs BEFORE the account exists. The claim and both name fields are in Firestore; `usernames/admin` was never created. The first live run failed on a cold start straight after deploy, and two checks "passed" only because the call was erroring — the whole set was re-run after, rather than trusted, per the note this file already makes about that trap.
  - **KNOWN GAP, accepted**: no homoglyph defence ("PIayer" against "Player"). Closing it means claiming a second aggressively-normalised key, which also blocks legitimately distinct names like "Mark" and "M4rk". Not worth the collateral until someone actually does it.
- **Solo practice mode — DECIDED, and BUILT** (`SoloPracticeScreen`, `lib/screens/practice/solo_practice_screen.dart`, reached from "Warm up solo" on Home). Original decision: a solo practice mode — record yourself with no opponent, just to warm up/rehearse before a real match.
  - **Its real job is the EMPTY POOL, which is the single biggest threat to the beta.** An app that can only be used when a stranger happens to be awake gets deleted after the second empty queue. This gives that person something genuinely useful rather than a consolation prize: the hard part of the format is not finding an opponent, it is landing a joke inside fifteen seconds, three times, without freezing — and that is rehearsable alone, which is how comedians rehearse anyway.
  - **It costs NOTHING to run, which is what makes it safe to offer at every tier.** Like the tutorial it uses the local camera preview **without joining a channel**, and Agora bills per participant-minute in a channel. So it is free for a lapsed account outside the window where every other mode is closed — and it is offered from the entitlement-blocked sheet for exactly that reason, so a paywall is never a dead end.
  - **The format is read from `config/matchSettings`**, bounds-checked per field client-side the same way the server does it, so rehearsal always matches whatever a real battle currently is. A practice mode drilling last month's round length would be worse than none.
  - **The gap where the opponent would be roasting is KEPT.** In a real battle that is the only time you get to think of your next line while being insulted; drilling the turns without it teaches a rhythm that does not exist.
  - **IT DELIBERATELY DOES NOT CAPTURE VIDEO**, which is a narrowing of "record yourself" worth being explicit about. Uploading rehearsal footage would create a retention obligation, a consent question and a storage bill for material with no audience and no votes. A local-only file with playback is the honest middle ground and would be better, but it needs a capture dependency this project does not have, against a toolchain this doc documents as fragile. Worth revisiting; it was not worth blocking this on.
  - **The only feedback it gives is the clock**, because that is the only thing it can honestly judge — seconds used per round, and one line reading the pattern ("you used every second of every round, so land the joke earlier than feels natural"). Nobody is scoring the jokes and it does not pretend to.
  - **Also offered from the standing-challenge screen** ("Warm up while you wait"), which is the best moment in the app for it: the player has just been told nobody is around and that leaving is safe. It **stands the challenge down rather than cancelling it**, exactly like the button beside it, so a real opponent can still take it up while they rehearse.
  - **Verified on a device**: the intro reads the live config (3 rounds, 15 seconds), the camera starts, the countdown runs per round, the turn ends early on the button and expires on the clock, the opponent gap shows no button, and the summary listed 15s/15s/1s with the "Mixed" line. Its three copy branches are chosen from the real per-round numbers.
- **Device support — DECIDED**: phone + tablet support (not phone-only).
- **Video/streaming**: NO live external streaming for V1 (no YouTube live). **Recording scope — DECIDED**: only ranked and tournament matches are recorded and eligible for the website/Instagram highlight pipeline. Exhibition matches are NOT recorded/posted (casual, no ranking impact, no content-pipeline use).

## XP-earned monotonic titles — DECIDED AND BUILT (2026-08-25)

**The one-line version: the visible title ladder is now driven by XP that
only ever rises and is KEPT; Elo still exists but is HIDDEN and only runs
matchmaking; GOAT is the one title you can lose.** This replaces the old
Elo-driven title ladder. All three forks were the developer's explicit
call.

**What was decided:**
- **XP is the career-points total, reused** (not a new number). It already
  only rises and already comes from ranked/tournament play + the win bonus
  + capped judging - exactly the XP rule. Fewer numbers, and it does NOT
  violate the one-status-ladder rule because it REPLACES the Elo-title
  rather than adding a second ladder. `points` (lifetime, drives titles) and
  `pointsBalance` (spendable, buys clips/day-pass) keep their existing split
  - spending never pulls the title down.
- **Judging progresses your title**, capped at `votePointsPerDay` paid votes
  a day (the existing cap), so nobody grinds titles purely by voting. The
  developer explicitly confirmed this is intended.
- **"Ranked only" is enforced by gating match XP to ranked + tournament.**
  Exhibition now earns NOTHING (no XP, no clip currency), matching its
  stakes-free role; friend and practice already earned nothing.
- **Elo is hidden everywhere.** It is no longer shown on Home, the profile,
  the leaderboard, or the form card. It still updates on every ranked match
  and drives (a) matchmaking bands and (b) GOAT.
- **New players start at the bottom (Average Joe, 0 XP) and climb**, instead
  of starting mid-ladder - because XP only moves upward.
- **GOAT stays a live top-5 by HIDDEN Elo** - the skill throne, and the one
  title that can be lost (displacement), which is the everyday "title fight."
  A displaced GOAT drops to their EARNED XP title, never lower. GOAT
  eligibility is now "earned to the top of the XP ladder" (career points ≥
  the Hall of Famer XP threshold) rather than a match count.

**Where it lives in code:**
- `functions/rating.js`: `XP_TIERS` (9 earned titles, same title strings and
  order as the old `RANK_TIERS` so all downstream copy/ordering is unchanged)
  + `computeTitleFromXp(xp)` + `GOAT_ELIGIBLE_MIN_XP`. Elo functions
  (`applyEloChange`, `kFactorForRating`, `RANK_TIERS`) all stay - Elo is
  hidden, not gone. **XP thresholds (50/150/350/700/1200/2000/3200/5000) are
  PLACEHOLDERS** and steepen deliberately; they want tuning against real
  earning rates, same as the Elo thresholds and point rates.
- `functions/points.js`: `awardPoints` is the single XP chokepoint, so the
  title is derived THERE after every award (new career total →
  `computeTitleFromXp`), and it **never demotes a live GOAT** (that is
  syncGoatTier's job). Because XP only rises, the title can only rise - no
  down transition among the earned ranks.
- `functions/matchFinalization.js`: no longer writes rankTitle from Elo (the
  title comes from XP via awardPoints); `syncGoatTier` orders by hidden Elo,
  gates by XP eligibility, and drops a displaced GOAT to
  `computeTitleFromXp(points)`.
- `functions/matchmaking.js`: `tierIndexFor` bands by the HIDDEN Elo rating,
  NOT the XP title - pairing by title would match a grinder against an
  expert. Match-play XP gated to ranked + tournament.
- `functions/laughMeter.js`: fills toward the next XP tier from career
  points (single dimension now - no rating/matches binding), still leaks no
  numbers. Hall of Famer points at GOAT; GOAT shows a full "hold the slot"
  bar.
- `functions/seasonReset.js`: re-places the hidden Elo but PRESERVES the
  earned title (titles are never reset) - so a reset no longer demotes the
  userbase, and the rank-change suppression is now belt-and-suspenders.
- Client: `leaderboard_screen.dart` — **the Ranks board orders by ELO
  (skill), not XP (2026-08-26 refinement).** The developer's point: nobody
  cares who has ground the most XP; the board must answer "who is actually
  best." So the board ranks on the hidden Elo, but shows only POSITION -
  the raw Elo number stays hidden. This is deliberately DIFFERENT from the
  XP title, which is the never-falling earned identity on Home/profile: the
  board is the competition (position moves), the title is the progression
  (only climbs). The XP title is NOT shown on a board row (a #3 with a lower
  title than a #5 would look broken); rows are position · username · W-L,
  with the GOAT flame on the top five - who, because GOAT is itself top-5 by
  Elo, genuinely ARE the GOATs. `form_card.dart` drops every Elo figure
  (current, peak, per-match delta), keeping the Elo-free
  trend/streak/recent-results. `home_screen.dart` already used the Laugh
  Meter (no raw Elo). NOTE: the two axes now split cleanly - **titles = XP
  (earned, kept, your identity); the board = Elo (skill, who's best).**

**Rank-change copy needed NO change** - it already keys on the 9 shared
title strings in the same order, and since XP is monotonic only the "up"
lines fire for the earned ranks; "down" only via GOAT displacement, which it
already handles honestly ("someone else got better").

**Still open / follow-ups:**
- **The XP threshold numbers are placeholders** - the first real thing to
  tune once there is earning data. Earning rates today: ranked match = 10 XP
  (+25 for a win), judging = 5/vote capped at 10/day. So Open Micer (50 XP)
  is a few matches; Hall of Famer (5000) is a long grind.
- **Tournament "title fights" — BUILT (2026-10-04) as THE BELT + a permanent
  Champion badge.** See the dedicated section below. The snag it had to solve:
  the visible XP titles only ever RISE (never fall), so a "title fight" needed
  its own losable thing to stake - that is THE BELT (a single scarce title held
  by the reigning Daily Gauntlet champion, like GOAT, not a second ladder).
  Separately, ever winning ANY tournament now earns a permanent "Champion"
  award badge in the profile Awards case.
- **The form card is still Elo-history under the hood** (just not shown);
  re-centring it on XP/results is a natural later pass.
- **NOT yet deployed or live-verified.** All 47 local suites pass and the
  client analyzes clean; the live checks (`coreLoop.js`, `laughMeterChecks.js`,
  `rankPositionChecks.js`) were updated to the new behavior and are ready to
  run against the deployed backend. Per this project's own discipline, the
  seam between awardPoints, finalize and syncGoatTier wants a real coreLoop
  run before it is trusted.

## Title fights — THE BELT + permanent Champion badge — BUILT (2026-10-04)

**The one-line version: there is ONE belt platform-wide, held by whoever most
recently won the Daily Gauntlet - win it and take it, win it again and you
DEFEND it, lose it when someone else wins. And ever winning ANY tournament
earns a permanent "Champion" award badge.** This is the "title fight" the
backlog wanted, built as two linked pieces (both the developer's call this
session).

**THE SNAG IT SOLVES, worth keeping written down.** The visible XP titles
(Average Joe → Featured Talent) are MONOTONIC - they only ever rise, never
fall (the one-status-ladder + "your rank only climbs" rules). So "put a title
on the line" has nothing among the normal titles to lose. The only losable
title was GOAT (a live top-5 Elo spot). THE BELT is a SECOND losable title of
the same shape as GOAT: a single scarce honour, not a new ladder - which is why
it does not break one-status-ladder.

**THE BELT (losable, nightly).**
- Lives at `stats/belt` (client-readable, server-write-only - a client that
  could write it would crown itself). Written ONLY by the `onTournamentCompleted`
  Firestore trigger (`functions/belt.js`).
- **A FORMAT-AGNOSTIC trigger** on the tournament doc's `status -> "completed"`
  transition, so it catches the climb sweep, the swiss sweep, and any future
  format in ONE place without touching each crowning site. Only the Daily
  Gauntlet (`createdBy === "auto"`) contests the belt; a manually-created
  special tournament carries its own prizes and never moves this title.
- **Transition logic is PURE + tested** (`beltTransition`, 8 checks in
  `functions/test/belt.test.js`): a different champion TAKES it (defenseCount
  resets to 0, records previousHolderUid); the SAME champion winning again
  DEFENDS (defenseCount++); a cancelled gauntlet (no winner) leaves it
  unchanged; and - the idempotency guard - the SAME tournament can never award
  it twice (so an at-least-once trigger re-fire never double-counts a defense).
- **Surfaces (all read `stats/belt` via `BeltService` / `BeltFlair`):**
  1. **Ranks screen** - a gold "🏆 REIGNING CHAMPION · {name} · Defended ×N"
     banner above all three boards (the belt is the top prize of the whole
     competition). Taps through to the holder's fame page. Renders nothing until
     someone holds it.
  2. **Home Player Status card** - a small 🏆 before the holder's rank title
     (one glyph, only the ~1 champion sees it; keeps Home lean).
  3. **Profile** (own + performer) - a "🏆 Reigning Champion · ×N" pill under
     the identity header (reusable `lib/widgets/belt_flair.dart`).
  4. **Pre-match bio reveal** - if your OPPONENT holds the belt, "🏆 Reigning
     Champion" shows on their card ("you're facing the champ"). A deliberate,
     reversible exception to the hide-opponent-rank rule, justified because the
     belt is PUBLIC (unlike hidden Elo) - easy to pull if it feels like too much.

**PERMANENT CHAMPION BADGE (earned-and-kept).**
- The same trigger increments a lifetime `tournamentWins` on the champion of
  EVERY tournament (gauntlet, special, bracket - not just the gauntlet), via
  `recordTournamentWin`, idempotent through a `championRecorded` flag on the
  tournament doc. `tournamentWins` is server-only in `firestore.rules`
  (create-denylist + update-immutability, like `votesCast`).
- A standalone `tournament_champion` badge (`kBadges`, `BadgeMetric.tournamentWins`,
  threshold 1) earns at the first win and is KEPT. Rendered as a GOLD 🏆 glyph
  medallion (no PNG - `badge_art.dart`'s `_emojiMedallion` now treats 🏆 as a
  gold honour alongside 🔥/🧠). It is earned ONLY from the server `tournamentWins`
  field, never the client-writable `badges.earned` set (added to the new
  `kServerAwardIds` strip, same protection as the emoji superlative awards), so
  a modified client cannot inject it.

**Deployed and DEVICE-VERIFIED on the Moto (2026-10-04)** by priming a holder:
the Champion badge-earned popup fired on launch, Home showed 🏆 before the
rank title, the Ranks banner showed "REIGNING CHAMPION · MedalMoto · Defended
×2", and the profile showed the belt pill + the gold Champion badge in the
Awards case. Primed data cleaned up afterwards.

**Still open / not built:** the "challenger match" variant (a dedicated
champion-vs-#1 title match, deferred as a future special-event layer); belt
lineage/history beyond `previousHolderUid`; and a "you won/lost The Belt"
popup (the Champion BADGE popup already fires; a belt-change popup would mirror
the rank-change/fame-milestone ones).

### GOAT throne defence — Option 1 (the drama layer) — BUILT (2026-10-04)

**The ask: a GOAT should feel the fight to RETAIN their status against an
up-and-comer.** The key realisation: GOAT is ALREADY losable to a rising
player - it is the top-5 by hidden rating among XP-eligible players, so an
up-and-comer who out-rates the lowest GOAT bumps them out (`syncGoatTier`), and
the rank-change popups already nail the MOMENT (GOAT up: "...if a challenger
surpasses you, you'll have to defend it in a title fight"; GOAT displaced:
"you've been bested... return, and take your status back"). What was missing
was the DRAMA BEFORE it happens - a warning. The developer chose **Option 3**:
build the drama layer now (Option 1), with the literal **direct challenge
duel (Option 2)** deferred to a future scheduled special event.

**BUILT - `functions/goatThrone.js`, the `watchGoatThrone` scheduled job
(every 6 hours).**
- **Pure, tested `throneThreat` (8 checks)** MIRRORS `syncGoatTier` exactly so
  it never warns about a bump that cannot happen: the GOAT pool is the top
  `GOAT_POOL_SIZE` XP-eligible players, a threat exists only when the pool is
  FULL (an open slot means a challenger would JOIN, not displace), and the
  challenger must ALSO be XP-eligible (an XP-ineligible hot-rating account can
  never take GOAT, so it is never a threat - explicitly tested). Threat =
  lowest GOAT's rating minus the top eligible non-GOAT's rating ≤
  `THRONE_MARGIN_RATING` (75, a placeholder; the rating gap is NEVER surfaced,
  only the FACT of a threat).
- Publishes the current threat to **`stats/goatThrone`** (client-readable,
  server-write-only via the existing `stats/{document}` rule - no rules change)
  which drives the in-app banner, and pushes a ONE-TIME warning to each side
  when the pairing is NEW (keyed by `notifiedPair`, claimed before sending, so
  a persistent threat never re-pushes - fatigue is how an app earns an OS
  mute). Reuses the `rank_change` notification category (muting rank changes
  mutes this too). Best-effort; a failed push never throws.
- **In-app `GoatThroneBanner`** on Home (`lib/widgets/home/goat_throne_banner.dart`),
  shown ONLY to the vulnerable GOAT ("Your throne is under threat - {challenger}
  is closing in") or the challenger ("A GOAT throne is in reach - you're closing
  in on {goat}"), crimson (a warning, distinct from the gold belt banner).
  Renders nothing for everyone else and when no throne is under threat.
- **Live-verified**: the real sweep ran against live Firestore (`underThreat:
  false` and `stats/goatThrone` written - correct, since nobody is at the 5000
  XP GOAT-eligibility threshold in the beta yet, so there is no throne). Added
  to `scheduledJobScan.js`'s coverage. The Home banner is device-verified by
  priming `stats/goatThrone`.
- **Does NOT change how GOAT is won/lost** - purely a warning layer over the
  existing passive displacement. **Option 2 (the direct GOAT challenge duel -
  a #1 contender formally battles a specific GOAT head-to-head for the throne)
  remains the future special-event build**, same scheduling constraint as the
  belt's challenger-match variant.

## Audience Emoji Ratings — the emoji ecosystem — BUILT (2026-09-23)

**The one-line version: after a battle, every judge rates BOTH roasters with one
emoji (🔥 Fire / 🧠 Clever / 🥱 Boring / 💩 Trash); those pile up per player and
become a second identity axis — profile flair, an auto-nickname, a "Hottest"
board, and (later) badges.** This REPLACES three things at once: the Best-Round
feature, the freeform per-clip reactions, and the never-built throw-tomatoes /
heckle-purchase economy. The developer's explicit call: "too many emoji-related
things that are better hooks than that."

**THE FOUR EMOJIS AND THEIR MEANINGS (developer-fixed).** 🔥 Fire = overall
great performance; 🧠 Clever = smart/original material; 🥱 Boring = didn't
entertain me; 💩 Trash = overall bad performance. Two to CHASE (fire, clever),
two to AVOID (boring, trash). Defined once in `functions/emojiRatings.js` and
mirrored in `lib/core/emoji_ratings.dart` — the two MUST stay in step (the
server validates the ballot and is the authority; the client mirrors the set,
the nickname logic and its thresholds).

**COLLECTION — "Option 1 refined" (developer's call after weighing two designs).**
The two options were: (1) rate DURING the battle on persistent per-player bars,
or (2) rate at the END bundled with the vote. Option 1 won because it is ONE
system that also serves future live tournaments (tap an emoji on a player's
video, TikTok-live style) rather than needing a second live-reaction mechanism.
As built in the Judge feed (`feed_page.dart`): a small emoji bar sits on each
half of the stacked clip (top = player 1, bottom = player 2); you rate a roaster
any time while watching and can CHANGE it until you submit; the end-of-clip step
is just the winner pick, and Submit is gated on both players being rated. The
rating is still ONE per judge per player and is sent WITH the ballot, so the
server (`castVote`) did NOT change shape between the two designs — Option 1 was
purely a client relocation of the picker from an end-panel to on-video bars.
- **The load-bearing cap: one changeable rating per judge, not unlimited spam.**
  If judges could tap unlimited emojis (raw TikTok-live), the counts would become
  a VOLUME metric — one hyped viewer inflating a player, and the nicknames /
  badges / Hottest board built on those counts turning into gameable noise. So
  the count that feeds identity is one-per-judge-per-player. A future live-hype
  layer can still splash unlimited tap animations for the crowd feel, but only
  the final per-viewer emoji counts toward identity — hype and rating stay
  separate WITHOUT being two data systems.
- The vote-queue screen (`vote_screen.dart`) and the live-tournament panel
  (`live_vote_panel.dart`) also require the emoji, but via inline "rate both"
  rows (`EmojiRateRow`) rather than on-video bars — their layouts are a page and
  a below-video panel, not a full-screen video overlay. Functionally identical;
  the on-video bars are the feed's treatment.

**SERVER (`functions/index.js` castVote + `functions/emojiRatings.js`).**
`castVote` now REQUIRES `emojiRatings: {player1Id: key, player2Id: key}` with
both valid, and TALLIES them live: in one atomic batch it writes the ballot
(carrying `emojiRatings`), the voter's rate-limit stamp, and a
`FieldValue.increment(1)` onto each rated player's `users/{uid}.emojiCounts.<key>`.
Incrementing at vote time (not at finalize) makes the feedback land as judges
vote; the one-ballot-per-voter guard means each judge contributes exactly one
increment per player. `emojiCounts` is server-only in `firestore.rules` (create
denylist + update immutability guard), so a client can never crown itself —
these are a player's public identity.

**SURFACES (all reading the same `emojiCounts`):**
- **Home rank card** (`player_status_card.dart`): a percentage pill under the XP
  bar — "🔥 61% · 🧠 24% · 🥱 9% · 💩 6%", TAP to flip to raw counts
  ("🔥 61k · …"). Hidden entirely until the player has been rated (a row of 0%
  is noise). This deliberately continues the softening of the hidden-criteria
  rule (numbers shown, developer's call).
- **Profiles** (own `profile_screen.dart` + others `performer_profile_screen.dart`):
  a "Crowd read" card (`EmojiStatsCard`) with the four counts, their percentages,
  and the **auto-nickname**.
- **Nicknames** (`emojiNicknameOf`, mirrors server `nicknameFor`): a fun derived
  title from a player's emoji mix, e.g. fire+clever → *The Headliner*,
  clever+boring → *Too Smart for the Room*, fire+trash → *Love / Hate*, mostly 💩
  → *The Stinker*. Null until enough signal (12 ratings) so it means something.
- **Ranks → APPLAUSE board** (`leaderboard_screen.dart`): the third tab (replaced
  BEST ROUNDS) ranking players by emoji received, mirroring the Fame board's
  pattern (single-field `where('emojiCounts.<key>', >0).orderBy(...)`, no
  composite index). **Now a 🔥/🧠 TOGGLE, not fire-only (2026-10-01).** A
  segmented control ("🔥 On Fire" / "🧠 Clever", `_EmojiBoard`/`_EmojiToggle`/
  `_EmojiList`) swaps the ranked emoji live - 🔥 Fire (orange accent) or 🧠
  Clever (cyan accent), each its own single-field query. The negatives (🥱/💩)
  deliberately stay OFF a public board (a "most boring" leaderboard is a bigger
  call than the own-profile badges; that is the separate "biggest shit bag"
  superlative backlog idea). **Tab label "APPLAUSE" is a provisional working
  name** (developer's pick, 2026-10-01, over the earlier "HOTTEST"/"CROWD"); it
  is neutral so it covers both emojis, and swapping it is a one-string change.
  - **Also this session (2026-10-01): the Ranks tabs layout was tightened.** The
    title-less AppBar toolbar was collapsed (embedded `toolbarHeight: 18`, a
    small gap below the status bar rather than the empty 56px band), and the list
    top padding was cut to a small gap - `extendBodyBehindAppBar` already makes
    the Scaffold inject the app-bar height into the body padding, so the SafeArea
    ALREADY clears the tabs; the old `kToolbarHeight + kTextTabBarHeight`
    padding was double-counting it and left a dead ~one-row band. First row now
    sits directly under the tabs (~15 rows fit, was 11). The general trap worth
    remembering: with `extendBodyBehindAppBar`, do NOT also pad the body by the
    app-bar height - the injected SafeArea inset covers it.

**GUARDRAILS KNOWINGLY OVERRIDDEN — the developer's explicit call, recorded so
it is not "corrected" later.** This is a SECOND status axis beside the skill
rank (one-status-ladder) AND it makes the NEGATIVE counts (💩/🥱) public
(no-public-negatives welfare rule). Both guardrails were flagged; the developer
chose to override them for the emoji system. Do not silently re-impose them.
The positive emojis remain the primary chase; the negatives are played for
self-aware comedy (see the biggest-shit-bag backlog idea).

**EMOJI BADGES OF HONOUR — BUILT (2026-09-28), as GLYPH MEDALS (no art
dependency).** The developer's call: ship the badges now rendered from the
emoji glyph itself rather than waiting on illustrated crests. `EmojiBadges`
(`lib/widgets/emoji_badges.dart`) shows one medal per emoji track — the glyph
in the same medallion `badge_art.dart` draws, so glyph badges and the
illustrated achievement badges read as one system. Earned = accent rim + glow;
locked = dimmed with the threshold to chase ("Earn at 10"); earned-not-maxed
shows progress ("72 / 150"); top tier reads "Top tier".
- **ALL FOUR emojis now earn badges, not just the good ones** (developer's
  call, 2026-09-28: "I want all the badges in the profile not just the good
  ones"). You CHASE 🔥/🧠 and DODGE 🥱/💩. The two positives render in the
  GOLD medallion (a warm gold-brown disc); the two negatives render TARNISHED
  (a neutral grey disc, grey rim/glow, grey "Top tier" line) so a 💩 medal
  never reads as a gold honour — they are marks worn for self-aware comedy,
  consistent with the emoji system's deliberate override of the
  no-public-negatives guardrail. Positive titles are Spark/Blaze/Inferno and
  Bright/Brainiac/Mastermind; negatives are Snoozer/Sleeper/Comatose and
  Rotten/Dumpster/Biohazard. `emojiIsPositive(key)` in `emoji_ratings.dart`
  drives the gold-vs-tarnished split.
- Client tiers live in `kEmojiBadgeTiers` + `emojiBadgeSlots`
  (`lib/core/emoji_ratings.dart`), a **mirror of the server `BADGE_TIERS`**
  (all four at 10/50/150), pinned by `test/emoji_badges_test.dart` (8 checks
  incl. the mirror guard and the polarity split). Mounted on the profile
  under the "Crowd read" card: the own profile shows all four tracks (locked
  ones to chase); the performer/public profile shows **earned honours only**
  and hides the section when none are earned. **Profile order (2026-09-28,
  developer's call): the crowd/emoji pair (Crowd read + Crowd badges) sits
  ABOVE the achievements card, which was renamed from "Badges" to "Awards"**
  (`badge_case.dart` title + subtitle; `BadgeCase` is profile-only).
- **The server `BADGE_TIERS`/`earnedEmojiBadges` is a PURE module referenced
  only by itself and its test — no deployed callable consumes it yet** (the
  client computes badge display straight from `emojiCounts`), so this stays a
  no-deploy change; the server tiers gained boring/trash purely to keep the
  mirror honest for whenever a function does read them.
- **DEVICE-VERIFIED (2026-09-28, positives) on the Pixel_9 emulator and the
  Moto**: the locked state (fresh account → "Earn at 10") and, after priming
  `emojiCounts` via the Admin SDK, the earned state render correctly, alongside
  the Crowd-read counts, the "The Headliner" nickname, and the Home rank-card
  percentage pill. Real PNG art can later replace the glyph with no logic
  change, since the medal is a drop-in.
- **EMULATOR NOTE (worth keeping): the "emulator can't reach Firebase" wall
  from prior sessions is a broken-DNS issue, not a dead end.** The Pixel_9 AVD
  boots with Android Private DNS in automatic (DoT) mode, which fails in this
  host/emulator combo and breaks ALL hostname resolution (raw-IP pings work,
  `firestore.googleapis.com` does not). Fix once per boot:
  `adb -s emulator-5554 shell settings put global private_dns_mode off` — after
  that, Auth, Firestore and callables all work. Don't conclude the emulator is
  unusable; disable Private DNS first.
- **Superlative leader titles** (most 💩 → "biggest shit bag", etc.) — a backlog
  item; see "Problems To Solve Later".
- **Live-tournament on-video bars + a hype-splash layer** — the same gesture is
  designed to extend there; not built.

**TESTS:** `functions/test/emojiRatings.test.js` (8 pure checks: the set, count
tolerance, nicknames incl. polarizing, badge tiers). The Best-Round removal kept
`perRoundVoting`'s winner logic and dropped only `funniestRound` (11 checks
still pass). **NOW re-verified live (2026-09-28)**: `functions/live/voteGateChecks.js`
casts real emoji ballots through the deployed `castVote` and asserts each rated
player's `emojiCounts.<key>` incremented (fire=2 / clever=2 after two votes) -
which also **fixed a stale check**: voteGateChecks had been failing since the
2026-09-23 emoji requirement because it called `castVote` without the now-
mandatory `emojiRatings`. It also now cleans up the two participant docs
`castVote` creates via the emojiCounts merge, so the check leaves no orphans.

## Profile career-record strip — BUILT (2026-09-28)

A compact "homebase" stat row under the Profile identity header
(`_CareerStats` in `profile_screen.dart`): **Record (W–L) · Win rate (gold) ·
Judged**. The developer asked whether adding wins/losses to the Profile would
be too repetitive; the answer was NO, because these are the numbers that live
**nowhere else** — Home's Player Status card shows XP + rank (deliberately not
W–L), the badges show milestones (not a clean total), and W–L was only a tiny
Ranks-row suffix. So the strip complements rather than repeats: it shows the
career totals, and deliberately does NOT re-show XP or rank.
- **Free / ungated** — W–L is already public on the Ranks board, so there is
  no competitive-intel reason to hide it (unlike the subscriber-gated FormCard
  form analytics). It is a record, not a second status ladder, so it does not
  touch the one-status-ladder rule.
- **Hidden for a brand-new account** (all-zero renders nothing), like the
  emoji badges, so a fresh profile stays clean.
- **`votesCast` — a NEW lifetime "battles judged" counter.** There was no
  lifetime votes-cast field (the judging badge only tracks streak DAYS), so
  `castVote` now increments `users/{voter}.votesCast` inside its existing
  atomic batch (piggybacked on the `lastVoteAtMs` write — zero extra writes),
  once per (voter, match) thanks to the one-ballot-per-voter guard. **Protected
  in `firestore.rules`** (create-denylist + update-immutability, server-only)
  like the other public identity numbers. It is **forward-counting**: existing
  accounts start at 0 and count up from this deploy (honest degradation, same
  as any late-added counter). Deployed; coreLoop 22/22 green after the castVote
  change.
- **A REAL BLANK-SCREEN BUG, fixed — the documented unbounded-constraint trap
  again.** The first version put `crossAxisAlignment: CrossAxisAlignment.stretch`
  on the strip's `Row` (for full-height dividers) inside the profile's vertical
  `SingleChildScrollView`. That hands the Row an **unbounded vertical
  constraint**, so the whole ProfileScreen subtree failed to lay out
  **SILENTLY — no red error widget, no Dart exception in logcat, just a black
  screen** (both the Profile tab and the pushed route). This is the exact class
  CLAUDE.md's "House Lights Down" section records for the Home screen
  (`Size.fromHeight` → infinite minWidth). **Wrapping the Row in
  `IntrinsicHeight` bounds it** and the profile renders. The lesson, paid for
  twice now: a silently-blank screen with NO exception is almost always an
  unbounded-constraint layout failure — reach for IntrinsicHeight / a bounded
  size, don't hunt for a thrown error.
- **Device-verified on the Moto**: after the fix the strip shows
  "24–11 / 69% / 137" under MedalMoto, above the badges, with the rest of the
  profile intact.

### Full live-check suite run (2026-09-28)

Ran every `functions/live/*Checks.js` suite plus the permanent scans, to catch
checks that had drifted stale under schema changes (the way coreLoop once did).
**Everything passes; TWO stale checks were found and fixed**, both the same
class - a probe setup that no longer satisfies a gate added later:
- **`voteGateChecks.js`** called `castVote` without the `emojiRatings` required
  since 2026-09-23, so 4/5 failed. Fixed (see the emoji TESTS note above); now
  also live-verifies `votesCast` + `emojiCounts` and cleans up participant docs.
- **`judgeRewardChecks.js`** created queueing probes without an approved
  `profile.introVideoUrl`, so `enterQueue`'s intro-video gate (2026-08-31)
  refused them - 6/16 failed. Fixed by adding the same placeholder intro URL
  coreLoop uses. Now 16/16.
- **The general lesson, paid for a third time** (after coreLoop's intro gate
  and voteGate's emoji requirement): **any new gate on `enterQueue` /
  `castVote` / `completeMatch` silently breaks the live checks whose probe
  setup predates it.** When adding such a gate, grep `functions/live/` for
  every check that exercises that callable and update its probe setup in the
  same change.
- **Green tally**: captureQuality 11, climb 16, climbForfeit 7, climbTie 11,
  dayPass 20, deletedPlayer 11, directoryChallenge 8, friendBattle 29,
  judgeReward 16, laughMeter 9, liveAdvance 8, liveSettle 9, liveTournament 14,
  rankPosition 5, seasonReset 8, spectator 12, swiss 22, username 27, voteGate
  7 - plus coreLoop 22, rulesAudit 11, callableHealth 62, scheduledJob 16.
- **No orphan accounts left behind** (purgeTestData dry run shows ACCOUNTS
  empty). It does list 3 moderation reports to mark reviewed - left for the
  developer, since clearing the Apple-1.2 report queue is a moderation call,
  not a cleanup.

## Ranking System
- **Rating — DECIDED**: Chess-style Elo-like numerical rating system, used as the underlying math (not shown directly to users — see Laugh Meter below). Everyone starts at a flat **1200**. No hard ceiling (unbounded). Soft floor at ~100 (prevents demoralizing bottomless losing spirals).
- **K-factor — DECIDED (variable, not flat)**: use a VARIABLE K-factor rather than one flat rate for all players — modeled on how real chess federations (USCF/FIDE) handle this. Lower/newer-tier players (roughly ranks 1-4) get a HIGH K-factor — bigger rating swings per match, faster early climbing, quick gratification, forgiving of an early loss or two. Higher-tier players (roughly Headliner and up, especially near the GOAT top-5 cutoff) get a LOW K-factor — smaller swings, rating only moves with sustained real performance, every win at the top genuinely has to be earned. Chosen over a hard "different system above X rank" split specifically because a single continuously-scaling K-factor achieves the same early-gratification-then-real-competition FEEL without a jarring rule-change moment a player could hit and feel blindsided by. Exact K-factor values per tier band not yet set — needs real tuning once analytics data exists (see Firebase Analytics decision).
- **Points/currency — DECIDED, separate system from rating**: a second currency that only ever increases (earned via participation, more for wins) — deliberately structured to never go down, unlike rating, so players on a losing streak still have something accumulating (retention/engagement reasoning). Spent on cosmetic-only unlocks (profile borders/frames, badge flair, alternate UI themes) — nothing that affects gameplay/matchmaking.
  - **Real-money purchase — DECIDED: earn-only for V1, revisit for V2**: recommendation was to eventually allow buying points via Apple/Google IAP (low legal risk since it's cosmetic-only, no prize/chance element unlike tournament entry fees) but NOT build this for V1 — validate that the cosmetic-unlock system actually drives engagement with earn-only points first, before investing in payment infrastructure for something unproven.
- **GOAT-tier exclusive perks — NEW, DECIDED (concept only)**: the top rank should unlock something beyond just the badge/title (special cosmetics, priority matchmaking, and/or access to exclusive GOAT-only tournaments) — ties back to original vision of "prestigious status, cool unlocks." Developer has not yet decided WHICH specific perks — still needs its own design pass/brainstorm.
- **Tier system — REVAMPED, DECIDED (single ladder, not nested leagues)**: originally considered separate "leagues" (Novice/Intermediate/Professional) each containing sub-ranks — simplified to ONE ordered ladder of 10 titles instead, since two coordinate systems (league + rank) is more confusing for users than one clear ladder. Each title implies its own tier — no separate league label needed.
  - **The 10 ranks (lowest to highest) — DECIDED**:
    1. Average Joe
    2. Open Micer
    3. Class Clown
    4. The Funny Friend
    5. Door Guy
    6. Regular
    7. Headliner
    8. Legend
    9. Featured Talent  (RENAMED from "Hall of Famer" on 2026-09-14 so the tier title matches the illustrated badge art in assets/ranks/; the rename is applied in functions/rating.js's XP_TIERS + RANK_TIERS and functions/rankChange.js's copy. No account was at this tier, so no migration was needed. Fits the "Talent" showbiz framing. NOTE the badge-number wrinkle: rank_08_featured_talent.png sits below rank_09_legend.png in file order, but Featured Talent is ABOVE Legend on the ladder - the filename numbering does not match tier order, kept as-is per the developer.)
    10. GOAT
  - **Bottom tier — DECIDED**: no 11th tier added below Average Joe. Average Joe remains the floor of the ladder.
  - **Promotion mechanic — DECIDED**: each tier requires BOTH a rating threshold AND a minimum number of ranked matches played to unlock (prevents a lucky early win streak from vaulting a low-sample-size account into a high tier — same logic as "placement matches" in games like League of Legends). Exact thresholds/match minimums not yet set — needs starting placement (1200) to land somewhere in the middle of the ladder, not at the bottom, so new players can move in either direction.
  - **GOAT tier — IMPORTANT EXCEPTION, DECIDED**: unlike ranks 1-9 (fixed rating thresholds), GOAT (rank 10) is capped at strictly the TOP 5 rated players platform-wide at any given time — a live leaderboard position, not a threshold. This is the ONE deliberate exception to the "fixed thresholds, not live percentiles" design principle used for every other rank — chosen specifically because exclusivity/scarcity fits GOAT's role as the single most prestigious tier (being bumped out by someone else's rise is part of what makes it meaningful, same as "#1 in the world" in real competitive systems). Practical implication: a GOAT-tier player can be demoted purely because a 6th player's rating surpassed theirs, even with no loss of their own — this should be reflected honestly in the rank-down popup messaging for this specific case if possible (a demotion here isn't necessarily "you got worse," it's "someone else got better"). Resolves the earlier "separate #1/Champion badge" question — the whole GOAT tier now IS that exclusive recognition, no separate badge needed.
  - **Hidden criteria — DECIDED**: exact rating/match thresholds for each tier are NOT shown to users (keeps it mysterious/motivating, same pattern as Overwatch/League rank systems). Still show a partial progress indicator (e.g., the laugh meter visually filling toward next tier) even without exposing precise numbers. Note: GOAT's top-5 cutoff is inherently visible/comparative by nature (it's a leaderboard position), so "hidden criteria" mainly applies to ranks 1-9.
  - **Matchmaking — DECIDED**: pair users within the same tier first; if no match found, expand to ±1 tier. **Fallback — DECIDED**: if still no match, gradually widen the tier search range further over time (e.g., every 30 seconds expand the range) rather than waiting indefinitely or falling back to a truly unrestricted match — keeps matches reasonably skill-appropriate even during low-liquidity periods (early days, off-peak times) while still guaranteeing a match eventually.
  - **Season reset — BUILT** (`functions/seasonReset.js`, the admin-only `runSeasonReset` callable). Ratings are pulled halfway back toward 1200 (1400 becomes 1300, 1000 becomes 1100), which compresses the spread without discarding what a season of play established — and because the pull is proportional, **skill ORDER survives**, which is the whole difference between a soft reset and a hard one.
    - **ADMIN-TRIGGERED, NEVER SCHEDULED, and it demands the season number it is closing.** Seasons have no defined length here, and a cron that silently rewrites every player's rating on a timer is the single most destructive thing this codebase could contain. Naming the season makes running it twice by accident impossible rather than merely unlikely.
    - **It ARCHIVES BEFORE it touches anything.** `seasons/{n}` gets the final standings and the champion, written first — so if that write fails nothing has been reset and the season can simply be closed again. The archive doubles as the guard: a closed season cannot be closed twice, which is what stops a repeated call pulling every rating toward the centre a second time.
    - **TWO SILENT DISASTERS WERE CAUGHT AT DESIGN TIME, both of which would have looked like the reset working.**
      1. **It would have pushed a demotion roast to the entire userbase at once.** A reset moves almost everyone down a tier simultaneously, so the next rank-change sweep would have fired sixty roast lines about people getting worse, on the one day that says nothing about how they played. Both `lastNotifiedRankTitle` and `lastSeenRankTitle` are stamped to the new title, suppressing the push and the in-app popup separately.
      2. **It would have handed the new-player carve-out to everyone.** Zeroing `rankedMatchesPlayed` is what creates the placement period — but the entitlement rule that lets a genuinely new player practise during Sixes and Sevens reads that same counter, so a reset would have quietly suspended the window's ranked-only rule for the whole userbase. A separate `careerRankedMatches` now accumulates alongside it and `entitlement.js` reads that instead, with a fallback for accounts predating the field.
    - **`dryRun` reports what it would change and writes nothing**, which is the only responsible way to approach a call that rewrites every account in one go.
    - **Wins, losses, points and the points balance are untouched.** The reset is about the ladder, not about erasing what somebody did.
    - **13 local tests plus 8 live checks** against the deployed backend, weighted toward what it REFUSES: a non-admin cannot reset the ladder, a missing or nonsense season number is refused, a dry run creates no season document, and an already-closed season cannot be closed again. The live checks deliberately never run a real reset against the live userbase.
    - **Not built**: seasonal cosmetics, which are moot — cosmetics are ruled out for this product (see the points-economy note).
  - **Season reset — original decision, now BUILT**: soft reset, not hard reset — pull all ratings partway back toward the center (e.g., 50% of the distance back to 1200) at the start of each season/trial period, rather than resetting everyone to 1200 flat. Preserves skill differential while compressing early-farming advantage. Combined with the per-tier minimum-matches requirement, this naturally re-gates everyone through a mini placement period each season. **DECIDED**: each season should also come with exclusive seasonal cosmetics (limited-time items tied to that season, not permanently available) — proven retention pattern (Fortnite/League/Overwatch-style), pairs naturally with the reset as both a competitive fresh-start AND a content reason to return. Build as an evolution of the base cosmetic store, not a separate system.
- **Display — DECIDED: "Laugh Meter" concept**: underlying Elo number is invisible plumbing; user-facing display is a themed visual gauge/meter (e.g., a heat gauge from "cold" to "on fire" to a top-tier glow) that fills and shifts as rating changes, with the current rank title as the primary label. Raw number can still be exposed in a detailed stats view for players who want precision.
- **Rank-up/rank-down popup — NEW, DECIDED**: when a user's tier changes (up OR down), show a celebratory/roast-style popup on next login — cool visual treatment + a funny, on-brand line specific to that rank transition (not generic). Direction-specific tone: rank-UP messages should feel earned/cocky-but-fun, rank-DOWN messages should be a playful roast rather than purely discouraging. This is a real content-writing task (10 ranks × 2 directions, ideally with multiple variants per transition to avoid repetition) — NOT yet fully written, treat as its own to-do. Seed examples generated during planning, for tone reference only:
    - Average Joe → Open Micer (up): "You bombed less than usual. Welcome to Open Mic Night."
    - Regular → Headliner (up): "Congrats, you're the main event now."
    - Hall of Famer → GOAT (up): "Don't let this get to your head, but you're funnier than everyone else."
    - Open Micer → Average Joe (down): "Wow, you're awful. Maybe it's time to find a new hobby."
    - GOAT → Hall of Famer (down): "Even legends have off nights. Get back in there."
- Profile shows ranked win/loss record (e.g. "5 wins, 3 losses") plus current rank title. Needs `wins` and `losses` counters on the user model (incremented on ranked match completion), separate from exhibition matches which don't affect this.
- **Build Order step 6 implementation status**: Elo + tier logic (`functions/rating.js`), `finalizeMatch`/`syncGoatTier` (`functions/matchFinalization.js`), a scheduled `finalizeExpiredMatches` (hourly, real 24h window) + a dev-only `debugFinalizeMatch` callable (force-finalizes immediately, bypasses the window), Firestore rules locking `rating`/`rankTitle`/`rankedMatchesPlayed`/`wins`/`losses` to Cloud-Function-only writes, and a `_RankBadge` display on `HomeScreen` are all built, deployed, and verified end-to-end on a real ranked match: PlayerOne (loser) 1200→1186, PlayerTwo (winner) 1200→1214, matching the K=28 formula for equal-rated players exactly; wins/losses/rankedMatchesPlayed all incremented correctly. All rank/match thresholds in `functions/rating.js` (`RANK_TIERS`, `GOAT_POOL_SIZE`, K-factor breakpoints) are still explicit placeholders needing real tuning, per the Open/Not-Yet-Decided list below.
  - **Real bug found and fixed**: `AgoraVideoCallService.joinChannel()`'s Dart `Future` resolved as soon as the join *request* was accepted, not once `onJoinChannelSuccess` actually fired — but `createDataStream()` (needed before `sendMatchMessage` can work) was only called inside that later event. Callers that used the channel immediately after `joinChannel()` returned (MatchScreen's host/guest identity exchange) could call `sendMatchMessage` before `_dataStreamId` was set, which silently no-ops — this caused real, intermittently-reproducing match-save failures ("missing player identity"). Fixed with a `Completer` that `joinChannel()` now awaits, only completing after both `onJoinChannelSuccess` and `createDataStream` finish. Verified fixed via a real two-device match saving successfully.
  - **Real gap found and fixed**: the app had no `LoginScreen` at all — only `SignupScreen`, wired as `AuthGate`'s "signed out" state. There was no way to sign back into an existing account after signing out. Added `lib/screens/auth/login_screen.dart` plus a toggle link on both screens.
  - **Real bug found and fixed, twice**: the Signup↔Login toggle links initially used `Navigator.pushReplacement`, which **replaces the root route that hosts `AuthGate`'s auth-state `StreamBuilder`** — so after that navigation, there was no `AuthGate` left anywhere in the tree to react to sign-in/sign-up succeeding, and the app would get stuck showing the login/signup screen forever no matter what Firebase Auth did (confirmed live: `signInWithEmailAndPassword` succeeded and persisted a session, but the UI never advanced — only a full app relaunch, which rebuilds `AuthGate` fresh from `main()`, picked the session back up). Fixed two ways together: (1) changed `pushReplacement` to `push` so `AuthGate` stays mounted underneath as a real root route, and (2) added `Navigator.of(context).popUntil((route) => route.isFirst)` after a successful sign-in/sign-up so the pushed Login/Signup route gets popped and `AuthGate`'s already-updated `HomeScreen` becomes visible. Both parts are necessary — either alone still leaves the app stuck.

## User Profile System — NEW, DECIDED
Goal: give roasters concrete material about a stranger instead of relying purely on appearance-based improv. Appearance-roasting is still allowed (free speech stance applies), just not actively encouraged via required fields. Filled out at signup, editable later.
- **Required fields** (kept short to minimize signup drop-off): profession, education, hometown/location, interests.
- **Optional fields** (more sensitive — user chooses whether to disclose): relationship status, pets, favorite food. (Weight explicitly EXCLUDED per developer decision — common vector for harm beyond comedy, combined with no real-time speech moderation.)
- **Free-text ammo field** (optional): one open field where users can share something embarrassing or anything else they want opponents to have material on. Framed to encourage voluntary, consensual ammo rather than relying purely on things they didn't choose to share.
- **PHOTOS AND MANUAL APPROVAL STAY UNENFORCED FOR THE PRIVATE BETA — the developer's call (2026-08-17), asked directly.** Neither the 5-photo rule nor the approval gate is enforced today, and neither will be before the beta. Accepted consequences, so they are not discovered as bugs: the **bio reveal is text-only** (opponents get profession/education/hometown/interests and the ammo field, no face), and the **player directory shows no photo** on its cards. Rationale: signup friction is the wrong thing to add when the hard problem is getting a handful of friends installed and battling, and manual approval is a **daily operational commitment** — every new tester would wait on the developer personally before playing, including during Sixes and Sevens, which is exactly when new installs arrive. The automated nudity screening is already built and stays ready; the gate is what is deferred. Revisit when signup volume is real, which is also when the "does not scale" caveat below starts to bite. Original decision follows.
- **Photos — DECIDED**: minimum 5 photos required at signup. Photos must pass through the SAME automated visual content moderation used for live matches (nudity/inappropriate content detection — see Content Policy & Moderation) before being accepted, not just the live video stream. **DECIDED**: at least ONE of the 5 must be a clear, unobstructed face photo (specifically required, not just any 5) — helps both the profile/bio-reveal experience and catfishing/impersonation prevention.
- **Honesty**: cannot be enforced (self-reported/unverifiable). Frame in UI as "funnier if it's true" (self-interest framing) rather than a compliance request.
- **Manual profile approval — DECIDED FOR V1, FLAGGED AS NOT SCALABLE**: developer will manually review and approve each profile before the user can access the platform, intended to catch obvious lies/dishonesty. IMPORTANT CAVEAT surfaced during planning: manual review realistically can only catch spam accounts, fake/stolen photos, and obviously fake/offensive profiles — it CANNOT verify claims like actual profession or education without a much bigger identity-verification system. Also flagged: this does not scale past what one person can personally review, which is in direct tension with the stated goal of rapid viral growth via marketing blitz. Treat this as a temporary V1-only measure to revisit (options: automated photo/liveness checks, or switch to approve-by-default + post-hoc reporting) once signup volume exceeds what's manually reviewable.
  - **Re-review on edit — DECIDED**: editing profile text fields alone does NOT trigger re-review (one-time gate for those). Uploading NEW photos DOES trigger another manual review pass — consistent with manual review's real value being photo/spam/impersonation screening rather than fact-checking text claims.
- **Referral/invite system — DECIDED and now BUILT** (`functions/referral.js`, `setReferrer`, plus a `ReferrerField` on the profile). Bonus points for successful referrals, built into the points economy.
  - **It was in the schema and the config and had no implementation.** `referredByUserId` and `referralRewardGranted` were documented from the start, and a `referral` rate sat in `pointsSettings` beside the streak rate - nothing wrote either field or paid the rate.
  - **THE ANTI-ABUSE RULE IS THE FEATURE**: the reward pays on ACTIVATION, never on signup. Paying at signup makes throwaway accounts directly profitable, which is the one thing a referral programme must not do. Requiring a **completed match** means an abuser has to play a real battle against a real opponent for every fake account, which is far more effort than the reward is worth. Profile approval is not part of the bar because approval is not enforced today; a finished match is.
  - **Attribution is captured once, before the first battle, and can never be re-pointed.** Allowing it later would let someone attach a referrer retroactively once they knew it paid, and there is no legitimate reason to change who invited you. Self-referral is refused both at entry and again at payment, so a hand-edited document cannot pay someone for inviting themselves.
  - **Resolved by username through the same `usernameLower` field the player directory added**, so a referrer renaming themselves later (allowed, with a cooldown) breaks nothing - only the resolved uid is stored.
  - **Idempotent twice over**: the `referralRewardGranted` flag, claimed in a transaction, and the points ledger keyed by the REFERRED player, so even a lost flag cannot pay one invite twice.
  - **Verified against the deployed backend**: naming an inviter records it and pays nothing; an explicit check before any match refuses; playing a battle pays the inviter into both points numbers; a second check pays nothing; self-referral, re-pointing, retroactive attachment and an unknown username are all refused; and the ledger keys the award by who was referred. **12 live checks plus 9 local tests.**
  - **BOTH TIERS ARE NOW BUILT.** A referred friend casting their **first vote** pays the smaller SPECTATOR reward (default 25); playing their **first match** pays the full BATTLER reward (default 100).
    - **They are ADDITIVE milestones, not alternatives**, because they measure different things. Paying the second instead of the first would mean a friend who watched and judged for a month earned their referrer less than one who played once and vanished — and votes are the scarce resource. Each tier has its own flag and its own ledger key, so one being paid never blocks the other.
    - Spectator activation is judged on `voteStreak` having been written, which is the cheapest honest proof the account has actually judged something.
    - **7 live checks**: an unactivated friend pays nothing, a first vote pays the smaller amount once, and playing later still pays the full one on top, with separate ledger entries and both flags set.
  - **INVITE SHARING — BUILT, but deliberately not a deep link.** `InviteCard` on the profile copies a ready-made line naming the player's username as the one to enter. Without it the system is barely usable: attribution is by username, so inviting someone meant them being told a name, remembering it through an install, and typing it correctly.
    - **A real deep link is a project, not a detail** — Firebase Dynamic Links is gone, so it needs link infrastructure plus install-time attribution. A copyable line works today in whatever app people already talk to their friends in. Worth revisiting before any paid acquisition push, where attribution accuracy starts to matter.
    - The copy states the condition honestly rather than implying the reward lands on signup — it deliberately does not.
- **Pre-match reveal mechanic**: see Match Structure above — bios shown for up to 1 min or until both ready, not persistently visible during the roast itself.
- **Build Order step 7 implementation status**: `ProfileScreen` (`lib/screens/profile/profile_screen.dart`) built and verified live — loads/edits the four required text fields plus the three optional fields plus ammo text, writing to `users/{uid}.profile` via a plain `.update()`. Photos (5 required, face-photo requirement, visual-moderation gate) and manual approval are explicitly DEFERRED to step 9a per a scope-check decision — everyone stays a full Battler for now, no Spectator/Battler split yet, no `approvalStatus`/`photoUrls` fields written. A `LeaderboardScreen` (`lib/screens/leaderboard/leaderboard_screen.dart`) was also built — single-field `orderBy('rating', descending: true)` query (no composite index needed), verified live showing PlayerTwo/SeventhVoter/PlayerOne in correct rating order.
  - **Real bug found and fixed**: the `users/{userId}` Firestore rule's `allow update` compared fields via direct access (`resource.data.rating == ...`) rather than `.get(field, default)`. On a document where that field is entirely absent, direct access throws a rules-evaluation error rather than just failing the comparison — and that error denies the WHOLE write, including completely unrelated fields like `profile`. This is real, not just theoretical: a legacy test account (`SeventhVoter`, created before the step 6 signup change started writing `rating`/`rankTitle`/etc. at account creation) had no Firestore doc at all, so every profile save failed with `permission-denied` no matter what the write actually contained. Fixed by switching all five protected-field comparisons in `firestore.rules` to `.get(field, null)` so a missing field degrades to a normal (still-protected) comparison instead of a hard rule error. Backfilled the one affected legacy test account by hand; going forward every account gets these fields atomically at signup, so this should only ever matter for further schema migrations, not new signups.
  - **Real bug found (client-side, not a rules issue)**: after fixing the rule and confirming an identical write succeeds via a raw authenticated REST call, the Flutter app's `.update()` call kept failing with the exact same `permission-denied` for two more retries in the SAME running app process — Firestore's `WriteStream` appears to cache a rejected-write state that doesn't clear just because the underlying document changed externally. Only a full app restart (which resets the Firestore SDK's local state) picked up the fix. Worth knowing if a similar "the rule is right but the client keeps failing anyway" symptom shows up again — try a fresh app process before assuming the rule/data fix didn't work.
  - Model classes (`lib/models/user_model.dart` etc., per the Project Folder Structure section) still don't exist — screens read/write Firestore documents as raw `Map<String, dynamic>` throughout, including this step's new screens. Not blocking so far, but worth a pass once enough screens touch the same shapes that drift becomes a real risk.

## Content Policy & Moderation
- **Free speech stance (explicit developer decision)**: offensive language, slurs, and no-holds-barred content are ALLOWED by design — this is a comedy platform, not a censored one. Users consent to this on signup.
- **NO real-time automated content moderation** (no auto-mute/auto-end on detected slurs) — explicitly rejected by developer to preserve free speech. This applies to CONTENT only.
- **Moderation model**: reactive only — human moderators review user-submitted reports after the fact. Bannable offense = intentional disruption/bullying NOT in service of comedy (admin discretion).
- **Technical quality flags (lighting/audio/camera) are separate from content moderation** — those are automated and do not touch what users say.
- **Visual content moderation (nudity/inappropriate physical actions) — DECIDED, separate from speech policy**: automated real-time detection for nudity/explicit physical acts during video, using an off-the-shelf visual moderation API (e.g., AWS Rekognition, Google Cloud Vision SafeSearch, Azure Content Moderator, or specialized providers like Hive/Sightengine). On detection: auto-blur video feed and/or auto-end the match. This is VISUAL/ACTION moderation only — it does not touch audio, speech, or language, and does not conflict with the free-speech content policy above. Treat as its own module (e.g., `visual_moderation_service.dart`) wrapped behind an interface like the other external dependencies, so the provider can be swapped later.
- **Build Order step 9a implementation status**: provider chosen is **Google Cloud Vision SafeSearch** — picked over AWS Rekognition/Azure/Hive/Sightengine specifically because it lives in the same GCP project as everything else (no new vendor account, shares billing/auth with Firebase), which matters given the "solo dev, no backend experience, low/no budget" constraints stated throughout this doc. `VisualModerationService` (`lib/core/services/visual_moderation_service.dart`) + `CloudVisionModerationService` implementation + `moderatePhoto` Cloud Function (`functions/visualModeration.js`) are built, deployed, and verified live: a real uploaded image was correctly approved end-to-end through the app (upload to Storage → moderate → save to `profile.photoUrls` → UI updates), and removal was verified too. Rejects at SafeSearch's LIKELY/VERY_LIKELY bands for adult, racy, or violent content.
  - **This covers PROFILE PHOTOS.** Live in-match video moderation is now ALSO built, tested live on a real two-device match, and working: `AgoraVideoCallService` registers a `VideoFrameObserver` before `joinChannel` (confirmed live this DOES work - the earlier "unimplemented stub" claim was a misdiagnosis, see Build Order step 3's corrected status note) and exposes a throttled `remoteFrameSamples` stream (one sample roughly every 4 seconds per device, via `onRenderVideoFrame`) through the `VideoCallService` interface as a provider-agnostic `RawVideoFrame`. `MatchScreen` converts each sample from raw I420/YUV420 to JPEG off the UI thread (`lib/core/services/yuv_to_jpeg.dart`, run via `compute()`), then calls the new `checkImageBytes` method on `VisualModerationService` (implemented by `CloudVisionModerationService`, hitting the new `moderateMatchFrame` Cloud Function - SafeSearch on inline base64 bytes, no Storage upload, since a passing frame has no reason to be kept anywhere). **Response on detection, per an explicit developer decision**: auto-end the match immediately (not just auto-blur, which the frame-observer API can't do - see below) AND auto-file a report into the SAME `reports` collection/admin-review pipeline used for human-submitted reports (Build Order step 9) - this is deliberately NOT an automatic ban/suspend, consistent with the case-by-case admin-discretion moderation model elsewhere in this doc. Both participants see an explanatory end-of-match screen (different copy for the reporting device vs. the other participant, who's notified via the existing Agora data-stream messaging).
    - **A real race-condition bug was found and fixed during live testing**: frame sampling must not start until the opponent's Firebase uid is known (exchanged asynchronously via the existing `'identity'` data-stream message), because `_handleContentViolation`'s report-filing is guarded on having a `reportedUserId` to file against. The original code started sampling right after `joinChannel()` succeeded, which could race ahead of the identity exchange - proven live with a deliberately-instant forced-rejection test double, which silently produced NO Firestore report despite the UI looking correct (the failure was swallowed into a `debugPrint`, not surfaced to the user). Fixed by moving the `remoteFrameSamples` subscription into the `'identity'` message handler; re-verified live afterward with a full two-device run confirming the report now persists correctly, and that both the reporting device's and the other participant's end-of-match UI render correctly.
    - **Known scope gaps, not built as part of this feature**: no post-hoc/recorded-match moderation pass (this only covers the live stream during the match itself), no manual in-match "flag this" button for participants (only the automated detector can trigger the auto-end path), and `onRenderVideoFrame`'s remote-frame delivery, while confirmed working live end-to-end via the full pipeline above, was not independently isolated/logged the way the local `onCaptureVideoFrame` callback was during the original API investigation.
    - Frame sampling cadence (4s), the reuse of the profile-photo SafeSearch thresholds, and "auto-end + auto-file-report" (not auto-blur, which Agora's frame-observer callbacks don't support sending processed video back through) are the concrete implementation choices — real engineering work, not just a scoping note anymore.
  - **Real toolchain conflict found and fixed**: adding `image_picker` (needed for photo selection) pulled in AndroidX transitive dependencies (`androidx.activity:activity:1.12.4`, `androidx.core:core-ktx:1.18.0`, etc.) requiring AGP 8.9.1+, which the project's AGP 8.7.3 pin (see Tech Stack's Agora toolchain notes) didn't satisfy — a hard build failure (`checkDebugAarMetadata`), not a warning. Fixed by bumping AGP to **8.9.1** and confirming live that this does NOT reintroduce the Agora manifest-namespace collision the original 8.7.3 pin existed to avoid — the actual constraint is "below AGP 9.x," not "exactly 8.7.3," so there was room to move. Kotlin Gradle Plugin stayed at 2.1.0 (no conflict there). See Tech Stack section for the updated pin rationale.
  - **Firebase Storage had to be enabled via a one-time console step** (`console.firebase.google.com/project/the-bully-league/storage` → "Get Started"), same as Firestore needed earlier — this doesn't happen automatically via `firebase deploy`. Storage's region was chosen independently of Firestore's (`nam5`) and Cloud Functions' (`us-central1`) — a US-west region — which is fine functionally (all Firebase/GCP services talk to each other regardless of region) but is a real, permanent choice: neither a Firestore database's location nor a Storage bucket's location can be changed after creation without deleting and recreating.
  - **Cloud Vision API needed a separate one-time enable** from the Cloud Functions APIs that `firebase deploy` auto-enables — confirmed live via a real `PERMISSION_DENIED` error ("Cloud Vision API has not been used in project... or it is disabled") until enabled manually at `console.developers.google.com/apis/api/vision.googleapis.com`. Worth remembering if another GCP API (not already used by Firebase itself) is ever added: `firebase deploy` only auto-enables APIs it already knows about, not arbitrary GCP APIs a Cloud Function happens to call.
  - `storage.rules` restricts writes to `profile_photos/{userId}/...` to that user only (size- and content-type-limited), mirroring the Firestore rules pattern; `moderatePhoto` independently re-checks the same ownership boundary server-side as defense in depth.

## Age Verification — DECIDED: Option 2
- Using **Google Play Age Signals API** (beta) to get age bracket (0-12/13-15/16-17/18+) at account creation, gating access until 18+ signal confirmed.
- **Under-18 handling — DECIDED**: hard block. If the age signal returns anything under 18, account creation is blocked entirely — no account, no limited/junior mode.
- Will add **Apple's Declared Age Range API** when iOS version is built.
- Rationale: free/low-cost, leans on store-level infrastructure already being built for 2026 state law compliance (Texas, Utah, Louisiana app-store age verification laws), doesn't conflict with the free-speech content policy since it governs WHO can access the app, not what they can say.
- Do NOT store actual birthdate — only store a boolean `ageVerified` flag / bracket signal, per data minimization best practice.

## Prize & Tournament Legal Structure
- **Classification**: Paid-entry + skill-judged winner (community vote on comedic performance) = legally a **skill contest**, not a sweepstakes/lottery. This allows charging entry fees (unlike a sweepstakes, which cannot require payment).
- **V1**: NO real cash prizes — points/in-app rewards only. Framework must be built to support cash prizes being flipped on later without restructuring.
- **Entry fees**: YES, paid tournaments will require an entry fee (developer decision).
- **Geofencing plan for future cash prizes**: launch cash-eligible states = most of the US, EXCLUDING the commonly-restricted skill-gaming states: Arizona, Arkansas, Connecticut, Delaware, Louisiana, Montana, South Carolina, South Dakota, Tennessee (and treat Indiana, Iowa, Maine, Florida as "needs individual legal review" rather than auto-included). This list is NOT static — must be stored as configurable data, not hardcoded logic, since state law changes over time.
- **Compliance notes for later**: Florida/New York have registration/bonding thresholds once prize pools cross certain dollar amounts. Winners of prizes over $2,000 require a 1099 tax form. A sweepstakes/contest attorney should review before real money is activated — this is not a DIY legal area.
- **International**: default to points-only outside the US until each country's contest/gambling law is separately reviewed (UK, Canada, Australia each have their own regimes).

## Legal Items Beyond Prize Structure (identified in later planning pass)

### Recording Consent — IMPORTANT, needs a dedicated UI step
- California (and CT, DE, FL, IL, MD, MA, MI, MT, NV, NH, OR, PA, VT, WA) require ALL-PARTY consent before recording a conversation, and this explicitly covers video calls, not just phone calls. Penalties in CA reach $2,500 criminal fine + $5,000 civil damages per violation.
- Current plan (camera/lighting pre-match agreement) does NOT satisfy this — need a distinct, explicit, unmissable consent step before each match confirming (a) the match will be recorded and (b) it may be posted publicly. This should be a separate affirmative action, not just buried in Terms of Service.
- **Implemented (Build Order step 3)**: `RecordingConsentScreen`, shown before the camera/lighting pre-match check, as its own distinct affirmative-action step (checkbox + explicit "I Agree", not buried in ToS). **Copy is a functional placeholder, NOT yet lawyer-reviewed** — needs real legal review before launch, same as the rest of the ToS/Privacy Policy per the item below.

### Random-Stranger-Video-Pairing Design Risk — read before loosening age verification
- Omegle (the best-known random-stranger video chat platform) shut down in 2023 after years of lawsuits alleging the CORE DESIGN — randomly pairing strangers including minors with adults, with minimal age verification — was itself legally defective, independent of what was said/done on any call.
- A court rejected Omegle's Section 230 defense in one case specifically because the claim targeted the product's design (matching mechanism), not the content exchanged. This directly parallels the 2026 CA/MA "negligent design" rulings noted elsewhere in this doc.
- Implication: this app's core mechanic (random stranger video pairing) is the same fundamental risk pattern, even though content differs (comedy vs. the abuse Omegle enabled). The Google Play Age Signals decision is doing real legal/safety work, not just a compliance checkbox — treat any future decision to weaken or bypass it as a serious risk, not a minor product tweak.

### Terms of Service + Privacy Policy — required before app store submission
- **DRAFTED AND LIVE**: a combined ToS/Privacy Policy document is published at **https://the-bully-league.vercel.app/legal**, with `/privacy` and `/terms` redirecting to it (`website/src/app/legal/page.tsx`, `website/next.config.ts`) since app stores specifically ask for those conventional URL shapes. Linked from a footer on every website page. Covers: age/eligibility (18+ via Play Age Signals, no birthdate stored), account tiers, the free-speech/mature-content stance and what's actually bannable, recording consent, the footage-usage license for ranked/tournament highlights, points/ranking/prize disclosures (skill-contest framing, no active cash prizes), subscriptions, third-party services used (Firebase, Agora, Turnstile, Cloud Vision), CCPA/UK GDPR deletion rights (including the already-decided "posted highlights aren't retroactively unpublished" exception), and children's privacy. **Explicitly marked on the page itself as a functional placeholder, NOT lawyer-reviewed** - published now specifically because Play Console requires a working privacy policy URL before even internal-testing app listings can be approved (see Build Order step 12's status note), not because it's considered launch-ready. Real legal review is still needed before any public launch.
- **BROUGHT BACK IN LINE WITH THE PRODUCT (2026-08-17).** Two sections had become **actively false** as the product moved, which is worse than being incomplete — a published legal page that misdescribes what you sell is the one document a store reviewer or a regulator reads literally. §6 said points buy "cosmetic items" (ruled out by the developer months earlier) and §7 said a subscription unlocks "unwatermarked clip downloads" (everything is watermarked for everyone now, deliberately, because the watermark is the distribution). Both rewritten to the real model, plus:
  - **A new "Removing a clip" section in the Terms**, stating the two-channel takedown design in the user's own terms — preference (deadline, small monthly cap) versus harm ("**No deadline, no limit, and no friction, ever**"). Also states the two things people otherwise discover unpleasantly: **removing a clip does not change the result**, and **a copy the other player already downloaded cannot be recalled**. That last line is the honest limit of any takedown anywhere, and it belongs in the terms rather than in a support reply.
  - **The footage license now says what it does NOT grant**: a license to use your footage does not oblige us to hand you a produced copy — with the UK GDPR right-of-access carve-out written in explicitly, since that request must always be honoured regardless of what is or isn't bought.
  - **A new Privacy section, "What other people can see"**, which the document never had. It states that rating and rank are deliberately hidden from an opponent pre-match, that the directory shows only a limited card and can be opted out of, and that **ballots are private from everyone including the two players**.
  - **The data inventory caught up with roughly a dozen things added since it was written**: match transcripts (captioning), rating history, the points ledger, streak and quest state, block lists, directory opt-out, referral attribution, and push tokens. **Google Cloud Speech-to-Text was missing from the processor list entirely** — an undisclosed processor handling the audio of recorded people is exactly the kind of omission that matters.
  - **The deletion section now describes what deletion actually does**, itemised both ways (what goes, what survives and why), matching `accountDeletion.js` rather than the vaguer promise it made before. It also points at the clip-removal process for the published-highlight case rather than leaving that as a bare exception.
  - Verified by building the site and inspecting the prerendered HTML — 20 correctly-numbered sections, no lingering "cosmetic" reference. Still marked a non-lawyer-reviewed placeholder.
- Must include: recording/all-party-consent disclosure, data collection practices (phone/email storage), age-gating disclosure. *(covered above)*

### Content/Footage Usage Rights — needed for the marketing plan
- ToS must explicitly grant the platform rights to use, clip, and redistribute recorded match footage (Instagram highlights, website features, etc.) — this is legally separate from the right to record it in the first place. Both need explicit user consent. *(covered in the published ToS/Privacy Policy above, Section 5)*

### Payment Processor Restrictions (later-stage, when cash prizes activate)
- Mainstream processors (Stripe, PayPal, etc.) often independently flag/restrict "skill contest"/prize-money platforms as higher-risk merchant categories, separate from state law legality. Budget time to find a processor that explicitly supports this category when activating entry fees — don't assume the first choice will onboard the business.

### Intellectual Property — patents vs. trademark — NEW, ASSESSED
**Question raised by the developer**: should patents be pursued for a roasting app?

**Recommendation: no patents. Do the trademark instead.** Reasoning, recorded so it isn't re-opened without new information:
- **Software/business-method patents are largely unavailable for this.** Since *Alice Corp. v. CLS Bank* (2014), abstract ideas implemented on a computer are generally unpatentable. "Randomly pair two users for a video comedy contest judged by community vote" is a strong candidate for rejection under §101 — matching people, running a contest and tallying votes are all things done long before computers.
- **The prior art is dense.** Chatroulette and Omegle (random stranger video pairing, 2009-2010), rap-battle and karaoke-battle apps, vote-judged competition formats on Twitch, the "Roast Me" subreddit, and televised roast-battle formats all predate this. The specific combination is fresh; the individual pieces are not.
- **Cost is disproportionate.** A US utility patent runs roughly $10-20k through an attorney over 2-4 years — a large fraction of this project's stated low/no budget, spent on something unlikely to issue and narrow if it did.
- **Enforcement is the real barrier, and it's decisive.** Patent litigation costs six to seven figures. A solo developer cannot realistically enforce one against a funded copycat, so even a granted patent would mostly be decorative. Patents protect parties who can afford to sue.
- **A provisional patent** (~$130-320 at micro/small entity rates, 12 months of "patent pending") is the cheap middle option, but for a business-method app it's mostly investor optics and it starts a 12-month clock that forces the expensive decision anyway. Skip unless fundraising makes the label worth something.

**What actually protects this business, in priority order:**
1. **Trademark on "The Bully League"** — cheaper (~$250-350 per class in government fees, $1-2k with an attorney), far more enforceable, and it protects the thing that actually accrues value: the name people search for. This upgrades the existing unresolved trademark-clearance item from "eventually" to "the main IP action worth taking," ideally **before** a public launch makes the name valuable and before someone else files.
   - **Specific reason for urgency, connecting to an existing finding**: the Branding section records that `@thebullyleague` on Instagram is **already taken by a real, unrelated account calling itself "TBL Official."** If that account represents a business genuinely using the name in commerce, it could establish common-law trademark rights that conflict with this project's — which is exactly the kind of thing a clearance search exists to surface. That's a concrete, known reason to do the search rather than a generic precaution.
2. **Copyright** — automatic on the code, brand assets and produced clips, no filing required (registration only matters for statutory damages if suing).
3. **The actual moat: network effects, the accumulated content library, and the audience.** A competitor can clone the mechanic in a month; they cannot clone the users, the match archive, or the TikTok following. Speed and brand are the defensible assets here, not legal exclusivity over the idea.

**Defensive angle** (could someone else's patent block this?): practically low risk — random video chat has existed for 15+ years without patent trolls shutting the category down. If the app ever grows enough to be a target, that's a good problem and it will come with the budget for real counsel.

**Caveat worth noting**: if something genuinely novel and non-obvious gets invented on the *technical* side, that's more patentable than the product concept. Nothing built so far qualifies — the audio/video timeline alignment, for instance, uses timestamps Agora already documents, which is competent engineering rather than invention.

### Business Entity Formation — DECIDED: deferred, not a V1 blocker
- **DECIDED**: entity formation is explicitly DEFERRED until the app is actually about to process real money (i.e., real tournament entry-fee payments go live) — NOT needed for V1 build/launch itself. Rationale: V1 does not process real payments at all (the `entryFee`/`prizeType` schema fields exist for future readiness, per the "build the framework now, activate later" pattern — see Prize & Tournament Legal Structure), and the app's product-design risk factors (age verification, content moderation, recording consent, etc.) are mitigated by the product decisions themselves, not by which legal entity sits behind the app. No reason to take on new LLC formation/maintenance overhead before there's any real traction to justify it.
- Developer has an existing LLC (unrelated to this app, tied to real estate) and, for now, is not forming a new one or restructuring around this project.
- **Revisit trigger — DECIDED**: the actual decision point to revisit entity structure (new dedicated LLC vs. using the existing one vs. other options) is the moment real entry-fee payment processing is about to go live — not before. At that point, worth a real conversation with whoever handles business/legal matters — using the existing unrelated LLC at that stage would mean the two ventures share liability exposure (a lawsuit against one could reach the other's assets), which is the tradeoff to weigh then, not now.
- **Business/company name**: not yet decided — not currently blocking, since no entity/App-Store-submission work is happening yet either.

## Trust & Safety / Moderation Workflow — DECIDED
- **Report-to-ban decisions**: case-by-case, no fixed graduated-consequence tiers (no automatic warning → temp ban → permanent ban ladder). Admin/moderator discretion per report, consistent with the original "banned for any reason at any time if admin so chooses" stance.
- **Report categories — DECIDED**: reporter picks from categorized reasons (e.g. harassment, hate speech, technical/quality issue, inappropriate content, impersonation) rather than one generic report button — helps route/prioritize reports for review.
- **Ban appeal — DECIDED**: a simple appeal/dispute button/flow should exist for banned users, even though the underlying ban decision remains admin-discretion. Gives banned users recourse to contest a decision without guaranteeing reversal.
- **Report-category framing — REINFORCED**: this is a roast-battle platform with an explicit free-speech stance (see Content Policy & Moderation) — a WIDE range of comedic insults, offensive jokes, and hard-hitting material is allowed and expected. The report flow's copy must not read as if any harsh roast is reportable; it should make clear that reporting is for things outside the comedy format entirely (deliberate hate/bigotry used to demean, not comedic wordplay; sustained targeted bullying beyond the roast itself; technical/content problems) — same standard as the existing "bannable offense = intentional disruption/bullying NOT in service of comedy" line above, just made explicit in the UI itself so users don't misuse the report button against normal roasting.
- **Build Order step 9 implementation status**: `ReportScreen` (`lib/screens/moderation/report_screen.dart`) built and verified live — category picker (harassment/hate speech/technical-quality/inappropriate-content/impersonation) with copy reflecting the free-speech-but-no-hate framing above, optional details field, writes to `reports/{reportId}` for console review (no custom admin UI, same pattern as profile approval and tournament creation). Wired into `VoteScreen` as "Report Player 1/2" buttons, available even to match participants (unlike voting) since reporting covers things outside the roast format itself. `BannedScreen` (`lib/screens/moderation/banned_screen.dart`) + a ban-check gate in `AuthGate` (`lib/app.dart`'s `_AccountStatusGate`) built and verified live: banning a real test account via direct Firestore write immediately swapped its running session from `HomeScreen` to `BannedScreen` (no relaunch needed - the gate is a live Firestore listener), the appeal form correctly wrote to `banAppeals/{appealId}`, and unbanning restored normal access on next launch.
  - `accountStatus` (active/banned/flagged) is now set at signup and protected by `firestore.rules` exactly like the rating fields (client can create it only as `'active'`, can never change it afterward) - otherwise a banned client could simply write itself back to `'active'`.
  - **Real security tradeoff worth flagging**: testing the ban flow required actually flipping a real account's `accountStatus`, which by design nothing in the client can do - there's no admin/service-account credential available in this environment, only ID-token-scoped REST calls bound by the same rules as the app. Rather than build a broad "set anyone's status" backdoor Cloud Function (which would also let a real banned user un-ban themselves, since Cloud Functions execution doesn't check the caller's current status), a narrowly-scoped self-only `debugSetOwnAccountStatus` function was deployed for this one test and then DELETED immediately afterward (not just left in place with a "remove before launch" comment, unlike the other `debug*` functions) - it was judged too dangerous to leave live even during ongoing development, since a real ban could be self-reverted through it at any time. If ban-flow testing is needed again later, prefer a real Firebase Admin SDK service-account credential over recreating this function.
  - `reports/{reportId}` has no client read rule at all (by design, matching "admin reviews via console"), so a submitted report can only be confirmed via the absence of a client-side error - the app already surfaces write failures (`FirebaseFirestoreException` would show as "Failed to submit report: ..."), so a clean "Report submitted" message is real confirmation, not just an optimistic UI state.

## Compliance / Account Management — NEW NOTE
- **CCPA data deletion — BUILT.** `functions/accountDeletion.js` + the `deleteMyAccount` callable + `DeleteAccountScreen`, reachable from the profile screen. Original requirement: since developer is California-based with California users, need a user-facing "delete my account / delete my data" flow in account settings from V1 — required under CCPA, cheaper to build in from the start than retrofit once support requests start coming in.
  - **The hard part is that a match has TWO people in it.** One person asking to be erased must not destroy the other's footage or rating history. So everything genuinely *theirs* is deleted, while shared records survive but no longer point at a person.
  - **Recording each player separately turns out to matter here.** Because raw footage is per-player files rather than one baked composite, a deleting user's own video is removed while their opponent's survives. Under the previous composite recording that would have been impossible — the only options would have been destroying the opponent's footage too, or keeping video of someone who asked to be erased. That wasn't a consideration when individual mode was chosen; it's a second payoff.
  - **Deleted**: the user document (profile, ammo text, hometown, interests, push tokens), profile photos, their own raw match footage, unpublished rendered highlights (a composite necessarily contains them), any matchmaking queue entry, and the Firebase Auth account itself.
  - **Deliberately kept**: highlights already published (CLAUDE.md's existing position — consented under the ToS at the time, already publicly distributed); match documents and results, because the opponent's rating history depends on them and the website feed already renders an unresolvable player as "Unknown"; ballots they cast, since deleting those would retroactively change other people's outcomes; and moderation reports, because otherwise someone could erase their own history by deleting and re-registering, which is exactly the abuse the report system exists to catch.
  - **Ordering matters**: queue entries go first so a half-finished deletion can never leave someone pairable, and the auth account goes last so an earlier failure leaves an account that can still sign in and retry rather than an orphaned identity.
  - A `deletedAccounts/{uid}` record is written as compliance evidence. It holds no personal data — once the user document and auth account are gone, the uid maps to nobody.
  - **The screen states plainly what survives**, which is both the honest thing and the safer one: a user who discovered the retained published clips afterwards would rightly feel misled, and an app store reviewer asking "what does delete actually delete?" gets the answer on the screen. Guarded by typing DELETE plus a confirmation dialog.
  - **Verified end-to-end against the deployed backend**: a throwaway account paired with a surviving opponent, played a match, then deleted — its document is gone, it can no longer sign in, and the opponent's account, the shared match record and its result all survive intact. 10 local tests pin the policy, including that only an explicit `published === true` spares a highlight (anything ambiguous falls to deletion, since keeping someone's video after they asked to be erased is the worse mistake).
  - **SUBCOLLECTIONS ARE NOW PURGED TOO — a real compliance bug, found and fixed.** Deleting a Firestore document does **not** touch its subcollections: they survive as orphans, reachable by anyone who knows the uid and invisible in the console because the parent is gone. This flow was written and verified before `pointsLedger` and `ratingHistory` existed, so by the time both did, a CCPA deletion was leaving behind what a user earned and spent with dates, and every rated match with its date and their opponent id. Now uses `recursiveDelete` on the user document.
    - **Recursion deliberately, rather than naming the two known subcollections.** A hardcoded list is exactly what went stale here, and would go stale again the next time one is added. The `deletedAccounts` record now carries `subcollectionsPurged`, so the sweep having run is evidenced rather than assumed.
    - **Falls back to deleting the document alone** if the recursive sweep fails — leaving the whole profile in place because a subcollection sweep errored would be far worse.
    - **Verified against the deployed backend**: an account with real entries in both subcollections is deleted, both come back empty, the compliance record confirms the sweep ran, and the opponent survives untouched. 7 live checks.
    - **The general lesson worth carrying: adding a subcollection under `users/{uid}` silently creates a deletion gap.** Anything added there in future has to be checked against this flow.
  - **Known gaps**: no re-authentication is required before deletion, so a stolen session could trigger it — the typed confirmation is friction, not security. There is also no grace period or undo; deletion is immediate and irreversible.

## Cost Planning — RESOLVED (real numbers calculated)
- **Agora video minutes vs. marketing plan tension**: Agora's free tier (~10,000 min/month) sounds generous but a single 3-round match (including bio reveal, countdowns, verdict) runs roughly 2-3 minutes of video. A moderate-sized viral spike (e.g. 5,000 matches in a single day, small for a real marketing blitz) would exceed the ENTIRE monthly free tier in a single day.
- **ACTION ITEM CLOSED — cost-per-match calculated from Agora's published 2026 rates** (video calling `agora.io/en/pricing/video-calling/`, recording `agora.io/en/pricing/recording/`; free tier is **10,000 minutes/month shared across RTC *and* recording**, not separate allowances):
  - Video calling: **$3.99 per 1,000 min** at HD (Full HD $8.99, 2K $15.99, 2K+ $35.99; audio-only $0.99). Billed **per participant**, so a 2.5-minute match with two players is **5 billable minutes**.
  - Cloud Recording: **$5.99 per 1,000 min** at HD, **$13.49** at Full HD. Billed on the *aggregate* resolution of what's recorded, and composite mode costs no more than individual mode — the charge depends on streams, duration and total resolution either way. A composite of two ~640×360 tiles lands in the HD band; two 720p tiles would push it to Full HD, so **tile size is a real cost lever**, not just a quality choice.
  - **Per ranked match (recorded): roughly $0.035** — about $0.020 of call plus $0.015 of recording. Exhibition matches aren't recorded (existing decision), so they cost only the ~$0.020 of call.
  - **Free tier covers roughly 1,300 recorded matches/month** (~7.5 min consumed per match across both meters).
- **The tension this section was opened for is milder than it looked.** The "5,000 matches in a day" scenario does blow through a whole month's free minutes in one day — but that day costs about **$175**, not thousands. The free tier is small; the paid rate is cheap. That's a very different risk profile from what this section originally assumed, and it means recording can be switched on without waiting for revenue.
- **Still worth watching**: these are list prices for the HD band. Anything that raises recording resolution (bigger composite canvas, higher-quality tiles) moves it to the Full HD band and more than doubles the recording line. Re-check rates before any real marketing spend, since they're vendor-set and can change.

## Clip Takedown & Participant Objection — DECIDED AND BUILT

**TAKEDOWN SHEET REDESIGNED (2026-08-31) into a GATED 3-STEP HARM FLOW +
narrowed grounds.** The developer wanted fewer options and a speed bump so
the casual "delete my loss" impulse stops before the harm channel even
appears (`ClipTakedownSheet`, `clip_takedown_sheet.dart`):
1. **Gate** - "Is this clip causing you harm?" with the load-bearing line
   (taking it down does not change the result; getting roasted is the point).
   Yes -> step 2; "No, never mind" closes. No harm options are shown yet.
2. **Comedy reminder** - "The Bully League is a comedy platform. Making fun of
   people - even brutally - is the entire purpose, and a joke at your expense,
   however harsh, is not harm." Continue -> step 3.
3. **Narrowed grounds** - "Does the clip do one of these?" Four SERIOUS
   grounds only (harassment beyond the roast, doxxing, a false factual claim,
   sexual/threatening/minor). The vaguer "brigading" and catch-all "other"
   were removed; selecting one files the same `requestTakedown` harm channel.
- **It is a SPEED BUMP, not an obstruction** - deliberately, because the harm
  channel must stay accessible (Apple 1.2, GDPR consent-withdrawal). Two taps
  is not obstruction; it just filters frivolous deletes. The broad Apple-1.2
  flag mechanism is the general report button on every clip, untouched.
- **Every button in the flow is PLAIN and neutral** (outlined, neutral
  colour for actions; muted text for cancel) - NO highlighted pink CTA
  anywhere. A prominent "report" button reads as the app inviting reports,
  which is the opposite of the intent (`_plainAction` / `_plainCancel`).
- **The pre-publication PREFERENCE opt-out survives but is now a quiet
  secondary link** on the gate screen (only while unpublished + allowance
  left) - clips are distribution, so removal is no longer promoted (the
  developer separately had the "you can remove your own clip" line pulled
  from the Rules screen for the same reason).
- Verified on device through all three steps; the backend (`getTakedownOptions`
  / `requestTakedown`) is unchanged.

Original decision follows.

Raised by the developer: what protects someone who is unhappy that their match footage is public — because they were offended, feel defamed, or are receiving hate. Audit found the **takedown machinery exists but no user-facing path to it does**: `publishHighlight` genuinely revokes access (clearing the Storage token makes every issued URL fail), but report categories are all about the opponent's *conduct*, support categories are billing/bug/account, nothing checks for an objection before publishing, and **nobody is told when their clip goes public** — so they cannot object to something they don't know exists.

**TWO CHANNELS, deliberately behaving differently.** This split is the core of the design and everything else follows from it:
- **"I'd rather this wasn't posted"** — preference. Deadline applies, cap applies, friction is acceptable.
- **"This is harming me"** — harassment, brigading, doxxing, a factual claim dressed as a joke. **No deadline, no cap, no friction, ever.** Harm surfaces weeks later precisely *because* a clip spread. Apple's Guideline 1.2 requires an accessible flagging mechanism and GDPR consent-withdrawal cannot be gated, so obstructing this channel is both a compliance problem and the wrong thing.

**DECIDED:**
- **Takedown of your own footage is UNCONDITIONAL**, not at admin discretion. It costs one clip, and it is a strong trust signal for an app whose premise is letting a stranger humiliate you on camera. It is also a far better answer to a store reviewer than "case by case."
- **The opt-out deadline is when the voting period ends.** The developer's own idea and a good one: deciding *before* the result is known means the choice is made on "am I comfortable with this being public" rather than "I lost, delete it." Needs no new clock — voting already closes 24h after completion — and nobody can time it against a result.
- **Cap: 2 preference-based requests per month**, published openly like the skip cap rather than hidden friction. **FLAGGED BY THE DEVELOPER TO REVISIT AS MONETIZATION** — extra takedowns as a subscription perk or purchasable with points.
  - **If that is built, the guardrails are not optional.** It is a *different shape* from the pay-to-remove model already rejected (see below), and only stays different if: (1) **the harm channel is always free and uncapped** — someone being harassed must never meet a paywall; (2) the cap and any monetization apply **only** to preference requests; (3) it is never framed as "pay to remove," because selling extra convenience is defensible and selling relief from distress is not; (4) **GDPR erasure/consent-withdrawal can never be paywalled**, so a UK user's removal request is always free regardless of cap.
- **Anti-abuse of the harm channel — honour first, enforce after.** The developer asked for abuse protection here, and the honest answer is that it cannot be pre-filtered without breaking the channel. So: no gate at the point of request; require a specific harm reason (harassment / doxxing / false factual claim / brigading), which is *routing* rather than friction and makes bad-faith use visible; log every request against the account; and treat demonstrated repeated bad-faith use as its own actionable behaviour under the existing moderation model. This is how mature platforms handle urgent takedowns.

**PREFERENCE IS NOW PRE-PUBLICATION ONLY — the developer's decision (2026-08-18).** Withdrawing by preference can stop a clip going out; it can never pull one that is already public. Harm is untouched: no deadline, no cap, and it DOES revoke a live clip.
- **The reasoning**: stopping a clip before it is seen is the part that earns trust; pulling one after it has been seen destroys content that cost real money to make, and most such requests are really about a result the person did not like — which the "removing a clip does not change the result" line already answers.
- **THIS WAS ALREADY THE EFFECTIVE BEHAVIOUR, but only by accident**, and that is the part worth recording. Publishing is refused while the objection window is open, and that window IS the preference deadline — so the two states could never overlap and preference could never reach a published clip. It was **emergent from two separate rules composing**, stated nowhere, and the day someone relaxed `publishBlockedReason` it would have silently come back. It is now an explicit refusal in `requestTakedown`, revocation is explicitly harm-only, and **a test walks the full 48-hour lifetime asserting the two windows never both open** — a narrow overlap at one boundary is exactly the shape this would fail in.
- **THE UK CARVE-OUT IS NOT OPTIONAL.** UK GDPR Article 7(3) requires withdrawing consent to be as easy as giving it, the UK is a stated launch geography, and the ToS frames the footage licence as consent. So the deadline and the cap **do not bind a UK withdrawal request** — it is handled through the support form instead, which is slower and attributable but exists. Removing the route entirely would have been a straight Article 7(3) problem.
- **A design consequence worth watching**: the two channels exist partly so the serious one stays serious. Narrowing preference pushes some people toward claiming harm, which is uncapped, has no deadline, and lands in the report queue carrying Apple's 24-hour SLA. If harm requests climb after this, that is the cause.
- Terms updated to match (§6), including that harm is the route that takes down something already public, and the UK carve-out.

**BUILT AND VERIFIED.** Enforcement lives in publishHighlight itself rather than in a note an admin might miss: a participant objection blocks publication outright, and publication is refused while the objection window is still open, so nothing reaches a public audience before both players have had their full chance to opt out. An existing publication is REVOKED immediately on request - a takedown that only stopped future posting would do nothing for the person whose clip is already out, which is exactly when someone asks. Both players are now notified when a clip goes public, without which every safeguard here is theoretical: you cannot object to something you do not know exists. The client flow is ClipTakedownSheet, reachable from My Battles, and its most important line is that removing a clip does NOT change the result - most delete requests are really attempts to erase a loss, and saying the loss stands removes the motive without obstructing anyone. Harm requests route into the existing reports queue AFTER the takedown has already happened. Verified with 17 local tests and 7 against the deployed backend. KNOWN GAP, accepted by the developer rather than built: a clip published after voting closed cannot be opted out of by preference, only reported as harm - one config change if that is revisited.

**Related decision, already settled: NO CHARGING FOR TAKEDOWN.** The developer asked whether removal could be charged for, given posting costs money. Answer was no, and the reasoning is recorded so it is not revisited: it matches the mugshot-removal business model that drew FTC/state-AG enforcement and extortion charges; it destroys the consent defence by documenting that the person objects and the clip stayed up for money; **GDPR Article 7(3) requires withdrawing consent to be as easy as giving it**, so it is a straight violation for the UK launch; app stores would treat it as an abusive practice; and the headline writes itself. The economics also do not justify it — a render costs roughly $0.10. **The real fix is ordering, not billing**: collect the objection *before* rendering, so the money is never spent on footage that cannot be used.

## Video Retention Policy — DECIDED, and now ENFORCED
- **BUILT**: `purgeExpiredRecordings` (`functions/recordingRetention.js`, scheduled daily) deletes raw footage for matches older than 7 days, keeping anything marked `recording.published`. Deletion sweeps the whole `match_recordings/{matchId}/` storage prefix rather than the file list stored on the document — a recording that failed to stop cleanly can leave files behind that were never recorded anywhere, and those are exactly the ones that would otherwise linger past the retention promise. The purge decision is a pure function (`purgeDecision`) with 9 local tests, because it irreversibly deletes video of real people and the line between "purge" and "keep" is a promise made in the published Privacy Policy: a bug one way leaks footage past its window, a bug the other way destroys an unrecoverable published highlight. Only an explicit `published === true` counts as published; anything ambiguous falls to purge.
- Only "posted" highlight clips (the auto-edited, publicly shared versions — see Auto-Editing for Highlights) are retained. Raw/unposted match recordings are deleted after **7 days** — long enough to cover the 24-hour vote window plus reasonable report/moderation review time, short enough to control storage cost. This also bounds how long the recording-consent applies (see Recording Consent legal item).

### Website — Account & Tournament Rules — DECIDED
- **Hall of Fame — DECIDED: DROPPED**, not building this as a separate feature. Rationale: the GOAT tier (top-5 leaderboard position) already serves the "fame/prestige" purpose the Hall of Fame concept was meant to provide — a separate feature would be redundant/confusing alongside it.
- **Website homepage — DECIDED**: feature the current Top 5 ranked roasters on the homepage (this was already part of the original plan). CONFIRMED: this must auto-update dynamically — as soon as someone's ranking changes such that they enter/exit the top 5, the homepage feature swaps automatically. No manual curation needed; this is a live query against current ratings, not a static/admin-curated list.
- **Shared login**: website uses the SAME account/login as the app (single Firebase Auth identity across both), not a separate signup.
- **Tournament minimum-entrants threshold ("golden parachute")**: if a tournament doesn't hit its minimum entrant count, it is cancelled and all entry fees already paid are refunded.
- **Async bracket no-show/forfeit — RECOMMENDED DEFAULT (confirm or override)**: if a player misses their match window, it counts as an auto-loss/forfeit and the opponent advances by default — consistent with the mid-match disconnect rule (a no-show shouldn't get a free refund, or entering-and-never-playing becomes a risk-free way to get a fee back). If BOTH players in a bracket match miss the window, both are eliminated with no refund. Flagged as a recommendation applying existing logic, not yet explicitly confirmed by developer.
- **Multiple concurrent tournament entries — DECIDED**: allowed, no restriction. Since brackets are async/rolling (not scheduled live events), there's no real scheduling conflict forcing a one-at-a-time rule — a user can play multiple async tournament matches on their own time. Restricting would just cost entry-fee revenue with no real benefit.
- **Bracket seeding — DECIDED**: random seeding (chosen as most fair over rating-based seeding). Note: since seeding is random, mismatched-rating pairings will happen often in tournaments — the existing standard Elo bonus (beating a higher-rated opponent gains more rating than beating an equally-rated one, see Rating System) ALREADY covers the developer's request that "beating a much higher rank person should give a rating bonus" — no new mechanic needed, just confirming it applies to tournament matches too, not only regular ranked ones.
- **Bracket size — DECIDED**: flexible, any number of entrants (not restricted to fixed power-of-2 sizes like 8/16/32/64). TECHNICAL NOTE: this means bracket logic must handle BYES (some players automatically advancing a round without playing) when the entrant count doesn't divide evenly — a real implementation detail to account for, not just a UI/rules matter.
- **Tournament withdrawal — DECIDED**: a user CAN withdraw from a tournament and get refunded, as long as it's before the bracket actually starts. Separate from the "tournament cancelled due to insufficient entrants" refund rule already decided — this is a voluntary individual withdrawal, not a tournament-wide cancellation.
- **Build Order step 8 implementation status**: per a scope-check decision, this covers the core points-based loop only — real entry fees/cash stay schema-only (`entryFee`, `prizeType`, `eligibleStates` exist on the doc but nothing collects or enforces them), since there's no payment processor yet and CLAUDE.md's own Payment Processor / Business Entity Formation sections already defer that trigger to when real money is actually about to go live. Real tournament *creation* is meant to go through the Firebase console (same pattern as profile approval/report review), not a custom admin UI. What's built and verified live end-to-end: `TournamentListScreen`/`TournamentDetailScreen` (join/withdraw, live entrant count via Firestore listeners, bracket display), `functions/tournament.js`'s `generateBracket` (random seeding + bye handling, "golden parachute" cancellation below `minEntrants`) and `debugAdvanceRound` (round-by-round advancement to a single winner), plus a `debugCreateTournament` function that exists PURELY because no admin-console access was available for testing in this environment — real admin use should just create Firestore docs directly in the console per the established pattern, this function should be removed or admin-gated before launch (same caveat as the other `debug*` functions).
  - **Real bug found and fixed**: the first bracket-generation approach shuffled real entrants and null "bye" placeholders together into one flat list before pairing sequentially. That can randomly land two bye placeholders in the same matchup (both players null) — a matchup with no one to advance, silently breaking that entire tournament. Caught by a 2,400-trial local simulation (200 trials each across 12 entrant counts, asserting a valid single winner every time) before ever touching a device — the naive version failed 4 of 12 sizes (5, 9, 17, 1 entrants). Fixed by peeling the correct number of byes off the shuffled entrant list FIRST (which is always possible byeCount is always less than half the bracket size by construction), giving each one its own matchup, then pairing the remainder — guarantees at most one bye per matchup regardless of entrant count. Confirmed live on an emulator with a real 3-entrant tournament (1 bye) advancing correctly to a real winner, not just in the local simulation.
  - **REAL RESULTS NOW DRIVE THE BRACKET — BUILT.** `applyResultToBracket` + `recordTournamentResult` (`functions/tournament.js`), called from `finalizeMatch` whenever a `mode: "tournament"` match settles. A match carries its slot as `tournament: {tournamentId, roundNumber, matchupIndex}`, its real `winnerId` fills that matchup, and the round advances the moment every matchup in it is settled — completing the tournament when one winner remains. **This replaces `Math.random()`**, which was the single most obviously-wrong thing in the codebase: a bracket decided by coin flip is a simulator, not a competition, and prizes will eventually ride on it. `debugAdvanceRound` stays for testing the mechanics.
    - **The winner must be one of the two players in that matchup**, or the result is refused. A mis-stamped match could otherwise advance somebody who was never in the tournament, and a bracket is exactly where that must not happen.
    - **Idempotent**, because finalization is retryable: a settled matchup is left alone, so a repeat neither overwrites a result nor appends a duplicate round. A test covers re-applying the *final* result specifically, since that is the case that would have added a phantom round.
    - **A late result for an EARLIER round fills its gap without rebuilding rounds already under way**, and the pure function never mutates its argument — the caller decides what to persist.
    - **Best-effort**: a bracket that fails to advance is recoverable by an admin, whereas throwing would fail a finalization that had already applied real rating changes.
    - **Verified against the deployed backend** with a real 4-entrant bracket driven entirely by real ballots: a match settles its matchup, the round holds while another is open, it advances and pairs the two real winners, the final completes the tournament with the right winner, and no phantom round is appended. **9 live checks plus 12 local tests.**
  - **PLAYING A TOURNAMENT MATCH — BUILT** (`functions/tournamentPlay.js`, `startTournamentMatch`). This was the missing half: ordinary matchmaking pairs two people out of a queue, but a bracket matchup is two **named** players who must face each other, so none of the queue machinery applies.
    - **The match id is DERIVED from the bracket slot** (`t_{tournamentId}_r{round}_m{index}`) rather than generated. Two players tapping start at the same instant would otherwise create two documents for one matchup and each sit alone in a different channel waiting for someone who is never coming. A deterministic id plus a transaction makes that impossible by construction.
    - Returns the **same pairing shape** the matchmaking flow hands back, so the client reuses the whole existing match path rather than growing a second one. Bracket order decides player1/player2, so both clients agree on the fixed Agora uids without negotiating.
    - **Arrival is recorded** (`arrivedAt`) the moment someone starts, because that — not completion — is what forfeits are judged on. Somebody who turned up and whose opponent never did must not be punished for the match being unplayable.
  - **ASYNC ROUND WINDOWS AND FORFEITS — BUILT.** Every round now carries `windowStartMs`/`windowEndMs` (24h default, per-tournament overridable, bounds-checked), set when round 1 is generated and when each later round is built. `tournamentForfeits` sweeps every 30 minutes.
    - **Without the sweep the window would be decoration**, and an async bracket stalls the first time one entrant loses interest, holding up everyone behind them.
    - **CLAUDE.md's rule, implemented**: a no-show is an auto-loss and the opponent advances — otherwise entering and never playing would be a risk-free way to get an entry fee back. If **both** miss it, both are eliminated and **nobody** advances, rather than handing a free pass to someone who also failed to turn up.
    - A forfeit is routed through the **same `applyResultToBracket`** a played result uses, so the two advance a bracket identically.
    - **Emptied slots propagate correctly**: whoever faces one advances unopposed like a round-1 bye, and two empty slots meeting are marked `isDead` — an unsettleable matchup would otherwise block its round from ever advancing. A final round where everyone no-showed cancels the tournament rather than leaving it running with no possible winner.
    - **The sweep is guarded against a malformed bracket**, found when a test corrupted one: brackets are hand-editable in the Firebase console (the documented admin tool), and one bad tournament must not stop the sweep settling the others.
    - **Worth remembering: Firestore cannot address array elements by dotted field path.** `bracket.rounds.1.windowEndMs` does not update the second round — it writes a nested map and corrupts the array. Read-modify-write the whole array instead.
    - **Verified against the deployed backend** with four real accounts: a player starts their matchup, the opponent lands in **the same** match with a complementary Agora uid and can see the first arrived, the match links back for the result pipeline, an outsider is refused, a no-show forfeits and the survivor advances into a real final with its own fresh window, and a both-no-show final cancels the tournament. **13 live checks plus 17 local tests.**
  - **CLIENT UI — BUILT and verified on a device.** `TournamentDetailScreen` gained a **"Play your match"** button, shown only when this player genuinely has a matchup to play — never for a bye, someone already knocked out, or a closed round, since the server refuses all three and offering an action certain to fail reads as a bug. Those cases get a plain statement instead ("You have a bye", "You are out of this tournament").
    - **Routed through recording consent and the camera check**, exactly like an ordinary match. Consent is not optional — a tournament match is recorded and highlight-eligible — and the camera check matters *more* here, since a bracket match cannot simply be requeued if the setup is bad. `PreMatchScreen` gained an optional `tournamentId` and sends the player to the lobby instead of the queue.
    - **`TournamentLobbyScreen` replaces the bio reveal for tournaments, deliberately.** The bio reveal assumes both players are present and counts down; a tournament round is **async by design**, so the honest state is "you are checked in, they have not arrived yet" with no countdown pretending otherwise. It offers **no skip and no requeue** — you cannot decline your bracket opponent and there is no queue to return to. Both sides watch the match document, so whoever arrives second starts the battle for both.
    - **It says plainly that leaving is safe** ("You can leave and come back before the round closes. If they never turn up, the win is yours"), because otherwise checking out feels like forfeiting when checking IN is exactly what protects you.
    - **Verified on a device end to end**: the button appears for an entrant, consent and the camera check run, and the lobby shows "vs SeventhVoter / You are checked in / Round closes in about 5h". Probe tournament deleted afterwards.
    - **Small finding while testing**: the tournament list orders by `createdAt`, so a hand-seeded tournament without that field is invisible in the app while existing perfectly well in Firestore. Worth knowing when creating tournaments by hand in the console, which is the documented admin path.
  - **TOURNAMENT NOTIFICATIONS — BUILT** (`functions/tournamentNotify.js`, `tournamentNotifications` scheduled every 30 minutes). Two per round: **your round is open**, and a **warning two hours before it closes**.
    - **This earns a second notification where vote reminders get one a day.** Every other notification in the app is an invitation - miss it and you missed a battle. Missing an async round window is a **forfeit**: out of a tournament you paid to enter, without ever playing. A round that opens silently is a trap.
    - **The closing warning goes ONLY to people who have not checked in**, read from the same `arrivedAt` signal the forfeit sweep judges on. Someone who already turned up is in no danger, and chasing them is pure noise.
    - **A late recovery warns rather than announcing an opening.** If the job is down through the start of a round and recovers inside the last two hours, "your round is open" is technically true and practically useless - what they need is "play now or forfeit". The copy says the consequence out loud for the same reason.
    - **Byes and decided matchups are skipped**, and the marker lives on the round itself, claimed BEFORE sending - missing one announcement costs a round, repeating it is how an app earns an OS-level mute.
    - **Verified by running the real sweep against real Firestore**: an open round is announced to both players and marked on the bracket, a second sweep says nothing, near the deadline only the absentee is warned, nobody is chased once both have checked in, and closed or decided rounds send nothing. **7 live checks plus 15 local tests.**

## Problems To Solve Later (Backlog — flagged during planning, not yet designed)
- **PRE-MATCH MIC-CHECK PRANK - IDEA, NOT BUILT (2026-11-19, developer's idea, parked)**: after "Say THE BULLY LEAGUE" passes, occasionally show a second prompt that tricks the player into saying something embarrassing, then flip the text to a punchline once the mic hears them ("GOT YOU." / "Ha. Loser." / "Noted." / "We heard that."). Sets the roast tone before the battle. Agreed guardrails if built: self-roast lines ONLY ("I'm a loser", "I still sleep with a nightlight", "My mom does my laundry", "I peaked in high school", "I cry at Pixar movies", "I've never won an argument") - NOT identity lines like "I'm gay" (reads as homophobic, review/press risk, clashes with the hate-speech rule); ~1 in 4 battles, never on a player's first battle; only AFTER the real mic check passes and it can never block or fail it; ~3s total so the opponent isn't kept waiting; the pre-match check is not recorded, so nothing is kept. Mic can only detect sound, not the exact words (fine for the gag). Lines in a config list so they can be edited live. ~1 hour to build.
- **PITCH DECK — comedian partnerships + investors — NEW, flagged to build
  later (2026-11-03, developer's explicit ask to track).** The developer wants
  a pitch deck to (a) recruit comedians into partnering with the app (the
  comedian-promo / guest-judge / "Talent" plan — see Marketing — Comedian Promo
  Stunts and the Main Stage guest-judge seat) and (b) show potential investors.
  Likely ONE deck with two framings or two cuts of a shared core, since the
  story overlaps (the product, the clip-flywheel growth loop, the fame/creator
  moat, the tournament/Main Stage format). Lots of material already exists to
  draw on: the Cost Planning numbers, the Monetization Model, the creator-economy
  /gifting plan, Distribution (TikTok-first), and the founder-led-commercial
  idea. **Ties into [[blitzkrieg-rollout-plan]]** (the coordinated launch push —
  financing + marketing). Not yet designed: audience split (comedian vs investor
  slides), what traction/numbers to show (the beta hasn't run), and format
  (likely a real Slides deck). Capture for now; build when there's early traction
  worth putting in front of money, and real clips/metrics to anchor it.
- **SEAMLESS / AUTOMATIC POSTING OF CLIPS TO SOCIALS — NEW, flagged to build
  later (2026-10-11, developer's explicit ask to track).** The developer wants a
  seamless way to post — and eventually AUTO-post — published highlight clips to
  socials (TikTok is the primary channel, with Instagram Reels + YouTube Shorts
  cross-posted, per the Distribution decision). TODAY this does NOT exist:
  `publishBattle` / the /admin Publish button only make a clip public on our OWN
  surfaces (the website discovery feed, downloads, the Home Featured spotlight) —
  getting a clip onto socials is still a manual, out-of-app step. It builds
  directly on what's already here: the render pipeline produces the vertical 9:16
  cut with burned-in captions + the "THE BULLY LEAGUE" watermark (exactly what
  short-form socials want), and the /admin Publish action is the natural
  trigger/approval point to hang this off.
  - **UPDATE (2026-10-20): the CURATION / AUTO-SURFACE half is BUILT — the
    "Post Studio" in /admin** (`website/src/app/admin/page.tsx` PostStudio +
    `postStudioClips` in `adminMetrics.ts` + markClipPosted/setAsideClip/
    restoreClip in the admin action route; curation state is a server-only
    `postStudio` map on the match doc). It ranks finalized, rendered clips
    BEST-FIRST by votes + 🔥/🧠 positive emoji, with per-clip preview, ⬇
    download-the-vertical-cut, Publish-to-site (reusing the objection-gated
    `publishBattle`), per-platform TikTok/IG/YT "mark posted" tracking, and
    Posted / Set-aside archives with move-back. It is **auto-surface,
    human-decide.** What's STILL not built is the literal one-click AUTO-post
    to the platforms (needs each platform's posting API + OAuth + TikTok
    approval) — once wired, real posting drops onto the same "Mark posted"
    control; until then the flow is download → upload → mark posted.
  - **UPDATE (2026-10-29): PHASE 1 (make the manual daily post effortless) is
    BUILT.** The Post Studio now leads with a **"🏆 Top pick to post"** card (the
    single best clip ready right now — NOT time-windowed to "last night", since a
    regular match only finalizes ~24h after it's played, so "last night" shows
    nothing in the morning), and every clip has **per-platform caption templates**
    (TikTok/IG/YT, matchup filled in, one-click Copy). A scheduled
    **`morningClipReminder`** (deployed) nudges ADMINS each morning Pacific when a
    clip is ready ("fresh roasts ready to post") — a founder tool, admins-only,
    idempotent, stands down when nothing's ready; it needs the admin account
    signed into the app (fcmTokens) to land. The developer DECIDED to **park
    Phase 2** (the social-posting API integration + account/app setup) until the
    full app build + design tweaks are done. **Phase-2 setup checklist lives at
    `SOCIAL_POSTING_SETUP.md`** (repo root) — the brand accounts, each platform's
    dev-app + OAuth + approval steps (TikTok is the long pole), and the
    integration build, all sequenced. See [[clip-flywheel-phase1-built]].
  - **MARKETING-USE CONSENT MODEL — DECIDED + BUILT (2026-10-20, iterated hard
    with the developer).** A per-clip OPT-IN was built first and rightly called
    over-built; then default-in opt-out; the FINAL model is **blanket consent
    UPFRONT + a per-clip THREE-WAY choice: in / blur / out.**
    - **Upfront:** the recording-consent screen explicitly grants The Bully
      League may use/post the recording in its promos/marketing incl. social
      media - so promo use is okayed before anyone plays (the legal basis).
    - **Per clip, in My Battles** (`marketing_consent_sheet.dart`): `in`
      (default), **`blur`** (the EASY opt-out - their opponent's clip still runs
      but the opted-out player's whole PANEL is blurred in any posted cut, face
      hidden, audio kept), or **`out`** (a quiet, SECONDARY but still one-tap
      full pull - not posted at all). The "Remove it entirely" link fires the
      developer's honest-upside confirm ("You don't have to win to go viral... /
      Make me famous / Keep me off the stage"). Full withdrawal stays easy
      (GDPR 7(3)); blur is the low-friction default most people accept. Caveat
      kept on record: blur hides the FACE but the VOICE is still an identifier,
      so "out" is the clean answer for anyone who wants fully out.
    - **The blur render** (`highlightRender.js` `buildFfmpegArgs` `blurUids`):
      because each player is their OWN panel (individual recording), blurring is
      one `boxblur=30:2` filter on that panel - NO face detection (strength
      30:2 chosen by the developer after comparing 40:3 / 20:2 / 30:2 on real
      frames). Stored as a POST-ONLY `highlight.blurRenditions` (verified on a
      real frame: opted-out panel unrecognizable, opponent crisp, audio +
      watermark intact), never touching the in-app `renditions` (judging) or
      publish state. **Riff Off (improv) is covered too** (`buildImprovFfmpegArgs`
      blurs the opted-out performer's full-frame SET before the gel border, since
      that cut is sequential-in-time not a spatial panel; same 30:2; verified on
      a real Riff Off recording - blurred performer's blue-border set smeared,
      the other performer's red-border set crisp). Rendered on demand by the
      admin `renderBlurredClip` callable (maps blur-consent -> the "1"/"2" panel
      uids via `blurPanelUidsFor`). `previewClip` serves the blurred cut with
      `{blurred:true}`. NOTE the admin `adminMetrics.RECORDED_MODES` now includes
      `improv`, so Riff Off clips appear in the Post Studio at all.
    - **Post Studio** shows the clip-level status (`clipConsentStatus`): `ok`
      (no badge, post normally), **`blur`** (👤 badge; "Prepare blurred cut"
      button if not yet rendered, then preview/download serve the BLURRED
      version; Publish-to-site is withheld so the unblurred face never goes
      public on our own surfaces), **`out`** (🚫 pulled; Mark-posted warns). A
      posted clip whose consent later changes flags "take down from socials".
    - Stored at `match.marketingConsent.{uid}={mode,at}` via
      `setMatchMarketingConsent` (participant-only; match docs write:false so it
      is the only writer). Absent = `in`. The surprise comedian-STUNT still
      wants its OWN specific consent - separate guardrail, not the normal flow.
  - **OFFICIAL-POST COMPLIANCE RULES — decided (2026-10-20).** External posts go
    out ONLY from the company's own marketing accounts, curated + human-reviewed
    by the developer (not users' personal accounts; the developer explicitly
    does not care about liability on user self-posts). Whoever posts is the
    PUBLISHER and owns that post's liability; Section 230's shield is weak/gone
    for the company's own first-party curated posts, so official posts carry
    real publisher exposure (defamation if a roast states a false FACT; right-of-
    publicity for using a real face in an ad; platform strikes). GREEN-LIGHT to
    post: both 18+ (gated) AND promo use consented (the default-in model above,
    i.e. NOT opted out); pure comedy that passes the "stranger with zero context
    laughs" test. RED-LIGHT (never): slurs/anything targeting a protected group
    even "ironically" (#1 account-killer), anything reading as real harassment, a
    false factual claim stated as fact, sexual/nudity/threats/doxxing, any 18+
    doubt, or a clip a battler opted out of. The safeguard: the developer's own
    eyes applying the PLATFORM's standard (not the app's free-speech one) on
    every post. Not legal advice; the ToS footage-license/consent docs still want
    counsel before go-live.
  - **NON-NEGOTIABLE CONSTRAINT, already decided: a HUMAN platform-policy review
    gate must sit in front of any social post.** External platforms enforce
    stricter rules than this app's free-speech policy, so a clip that's fine
    in-app can get the marketing account restricted/struck/banned — which would
    lose the primary distribution channel to a joke. So "automatic" means
    **auto-post AFTER approval, never un-reviewed** (see Auto-Editing for
    Highlights → "Platform-policy screening" + "Human review before public
    posting"). The founder-led-commercial and comedian-promo guardrails
    (consent + disclosure) also apply to anything posted as the app's own
    marketing.
  - **Likely approach (not chosen):** each platform's posting API — TikTok
    Content Posting API, Instagram Graph API (Reels), YouTube Data API — each
    needing its own app registration, OAuth to the marketing account, and (TikTok
    especially) posting-API approval; or a third-party social scheduler as a
    stopgap. Marketing-account tokens/secrets go in server config, never the
    client (same pattern as every other secret).
  - **Open / not designed:** fully-automatic vs one-click-post-after-review; a
    posting queue + schedule (ties naturally to the "morning-after artifact"
    recap idea — last night's top roast posted with the Sixes/Daily-Gauntlet
    caption); per-platform caption/hashtag templating; tracking which clips were
    posted where (so nothing double-posts); and which platforms to wire first
    (TikTok first per Distribution). Capture for now; design when there's real
    content worth posting and a marketing push is near.
- **INTERRUPTS IN REGULAR ROAST-A-STRANGER / QUALIFIER MATCHES, GATED BY POINTS —
  NEW IDEA (2026-10-10, developer).** The Main Stage chess-clock "interrupt"
  mechanic (cut in on the person holding the floor; see the Tournament model
  decision record + `main_stage_battle.dart`) is fun enough that the developer
  wants it in ordinary ranked/qualifier battles too — BUT as a SCARCE, EARNED
  resource, not free: **subscribers get X free interrupts per match; free users
  must UNLOCK them with points** (the spendable `pointsBalance`, not lifetime
  XP). This is attractive because it finally gives interrupts a monetization/
  points-sink role AND it is pay-for-convenience, not pay-to-win — an interrupt
  buys you the floor, not the verdict (the crowd still judges who was funnier),
  so it stays on the right side of the one-status-ladder / no-pay-to-win line
  the monetization model protects. Open design questions, NOT yet decided:
  (1) how many free interrupts a subscriber gets and the points price per
  interrupt for free users (advisor-review economy numbers — see
  [[economy-needs-advisor-review]]); (2) whether the normal 3×15s turn format
  even has "a floor to cut into" the way the chess-clock format does, or whether
  adopting interrupts means adopting (some of) the chess-clock format for ranked
  too — a real format question, since today ranked turns are fixed and
  alternating with the opponent HARD-muted, so there is literally nothing to
  interrupt; (3) how it interacts with the 1.5s interrupt-grace + cue being
  built now for the Main Stage. Capture only; design later with the economy pass.
- **EMOJI STUFF IS NOW PROFILE-ONLY; HOME SIMPLIFIED (2026-10-03, developer's
  call, superseding the earlier Option-1 de-dup).** The developer decided the
  emoji ratings make Home "clunky", so **the emoji pill was REMOVED from the
  Home `PlayerStatusCard` entirely** - Home is now just the rank crest + title
  + XP bar + global rank. All emoji identity lives ONLY on the Profile "Crowd
  read" card (`EmojiStatsCard`), on both the own and performer profiles.
  - **The Profile card gained the TAP-TO-TOGGLE the Home pill used to have.**
    `EmojiStatsCard` is now stateful: the per-emoji primary number flips
    between each emoji's SHARE (%) and the raw TOTAL received on a tap of the
    card, defaulting to the share (same default Home had). No "tap to..." hint
    text (developer removed it 2026-10-03 as too obvious); the toggle is just
    discoverable by tapping. The medals + earned-tier names + auto-nickname are
    unchanged. Totals abbreviate (`_abbrevCount`:
    142 -> "142", 61000 -> "61k") so a big number never overflows the narrow
    column.
  - Files: `lib/widgets/home/player_status_card.dart` (dropped `_emojiPill`,
    `_emojiCounts`, `_showEmojiCounts`, the emoji read in `_loadRank`, the
    `emoji_ratings.dart` import and the now-unused `_abbrev`); and
    `lib/widgets/emoji_stats_card.dart` (StatelessWidget -> StatefulWidget with
    the toggle). Analyzer clean.
  - **Device-verified on the Moto (MedalMoto)**: Home shows no emoji row (just
    rank/XP/#5); Profile shows the medals with 55%/34%/7%/4% + "The Headliner"
    + "Tap to show totals", and tapping flips to 142/88/17/9 + "Tap to show
    share %".
  - **STILL OPEN**: the developer wanted to revisit the whole Home rank-card
    design later (a full overhaul or further tweaks); that larger pass is
    unchanged by this.
- **APP LAUNCHER ICON — DONE (~2026-10-03; this note was stale until
  2026-10-09).** The launcher icon IS designed and wired: `pubspec.yaml`
  carries a `flutter_launcher_icons` config (source: the developer's 1024x1024
  head-to-head image), and the generated Android adaptive-icon set is in the
  tree (`ic_launcher_foreground.png` across all drawable densities,
  `mipmap-anydpi-v26/ic_launcher.xml`, `ic_launcher.png` across all mipmaps,
  dated Oct 3). Brand art also present: `assets/branding/bully_league_header.png`
  and `bully_league_wordmark.png`. **(The original 2026-09-28 "NOT DESIGNED /
  still Flutter default" note was never updated when the icon was made — a
  reminder that CLAUDE.md can drift from reality; verify against the tree.)**
  Still open for a designer: illustrated emoji/badge art (currently glyphs) and
  the clip intro/outro card + audio sting.
- **EMOJI SUPERLATIVE AWARDS — BUILT (2026-10-01).** The per-player emoji
  ratings (🔥 Fire / 🧠 Clever / 🥱 Boring / 💩 Trash) now grow four
  platform-wide superlative AWARDS: The Inferno (most 🔥), The Mastermind
  (most 🧠), The Snooze (most 🥱), Biggest Shit Bag (most 💩) - the developer's
  "biggest shit bag" idea. **The two open questions were resolved by the
  developer: EARNED-AND-KEPT (not a live crown), and they live in the AWARDS
  section** (the profile BadgeCase), not as a separate strip.
  - **Why earned-and-kept, not a live "#1 right now" crown**: the developer's
    own objection - a single live title per emoji is only ever held by 4 people
    at once, so in a 5,000-user app it "doesn't go around." A PERMANENT award
    (you were #1 at some point → it is yours forever) accumulates holders as the
    lead changes hands, which scales. It is #1-ONLY for now (the developer's
    pick over "top 5"); easy to widen later.
  - **Server** (`functions/emojiTopAwards.js`, scheduled `awardEmojiTopAwards`
    every 6 hours): finds the current #1 holder of each emoji (the same
    single-field `where('emojiCounts.<key>','>',0).orderBy(desc).limit(1)` the
    APPLAUSE board uses - no composite index) and permanently stamps
    `emojiTopAwards.<key> = true`. Idempotent (skips an account that already
    holds it). `emojiTopAwards` is SERVER-ONLY in firestore.rules (create
    denylist + update immutability), because it is derived from the server-only
    emojiCounts - a client must not crown itself.
  - **Client** (`lib/core/badges/badges.dart` + `badge_art.dart`): four new
    standalone badges in `kBadges` (ids `emoji_top_fire`/`_clever`/`_boring`/
    `_trash`), keyed off the flag via new `BadgeMetric.top*` (value 1/0,
    threshold 1). They render as GLYPH medallions (no PNG art needed) - gold
    disc for the chase emojis 🔥/🧠, tarnished grey for 🥱/💩 so a 💩 trophy
    never reads as a gold honour (same polarity split as the emoji medals).
    `resolveEarnedIds` grants them ONLY from the flag (strips them from the
    client-writable `badges.earned` via `kEmojiAwardIds`), so they cannot be
    self-injected. **Shown on the OWN profile Awards case ONLY - the developer
    decided (2026-10-01) these should NOT appear on public/performer profiles**
    (the performer profile deliberately renders no BadgeCase). Do not "fix"
    this later as a missing follow-up; it is a decision.
  - **Verified**: 5 pure tests (`functions/test/emojiTopAwards.test.js`); the
    real sweep run against live Firestore (stamped the current #1, idempotent
    on a second run); rules + function deployed; and device-verified on the
    Moto - all four awards render correctly (Inferno/Mastermind gold-earned,
    Snooze/Shit Bag tarnished-earned) after priming a test account.
  - **Still open / knowingly overridden**: this makes the NEGATIVE awards
    public (no-public-negatives welfare rule), consistent with the emoji
    system's existing deliberate override. Widening from #1-only to top-N is an
    easy follow-up if wanted. (Public-profile display was considered and
    DECLINED - these stay own-profile-only, see above.)
- **SPEND POINTS TO REMOVE BAD EMOJIS — BUILT (2026-10-03).** Players can spend
  points to shave down their NEGATIVE emoji counts (🥱 Boring / 💩 Trash) - a
  points sink that softens the sting of the public negatives the emoji system
  deliberately exposes.
  - **Server** (`functions/emojiScrub.js`, callables `scrubEmojiRating` +
    `getEmojiScrubState`): `emojiCounts` is server-only in `firestore.rules`, so
    this is the ONLY write path. A transaction reads the user, clamps the
    removal four ways (requested / current count / daily cap / what the balance
    affords), decrements `emojiCounts.<key>` (merge, so only that key changes)
    and `pointsBalance`, bumps a daily counter `emojiScrub:{day,count}`, and
    writes an idempotent `pointsLedger/emojiScrub_<requestId>` entry (a
    client-supplied nonce makes a network retry a no-op). The pure `scrubPlan`
    clamp is unit-tested (9 checks, `functions/test/emojiScrub.test.js`).
  - **EXTENSIBLE, per the developer's explicit ask**: "which emojis are
    removable" is DERIVED from the shared `RATINGS` - any rating whose `positive`
    flag is false (`removableEmojiKeys()` server, `kRemovableEmojiRatings`
    client). Add a new negative emoji to `emojiRatings.js` + its client mirror
    and it becomes removable everywhere automatically, no change to the scrub
    code or the UI.
  - **The honesty guardrail is a DAILY CAP + a per-emoji PRICE**, both live
    config in `config/pointsSettings` (`emojiScrubPrice` default **50 per
    single removal** - the client removes ONE at a time so each is a deliberate,
    costly choice; `emojiScrubMaxPerDay` default 25, `emojiScrubEnabled` kill
    switch) and bounds-checked like the rest - PLACEHOLDER numbers for the
    advisor economy review. The price is UNIFORM across every removable emoji
    (one setting), so both 🥱 and 💩 (and any future negative) cost the same.
    This is the chosen answer to the flagged "capped / decay / marked"
    question: capped by price, not buyable-to-zero-instantly (at 50 each, ~a
    quarter of a day's earnings per removal, the daily cap is now just a
    backstop). Already-earned superlative
    awards are earned-and-kept, so scrubbing never removes an award you hold; it
    only lowers your live count (which can let you dodge NEWLY earning Biggest
    Shit Bag before the sweep - acceptable).
  - **`emojiScrub` is protected in `firestore.rules`** (create denylist + update
    immutability) - a client that could reset the daily counter would bypass the
    cap.
  - **Client**: a quiet "Clean up bad ratings" TextButton on the OWN profile
    under the Crowd-read card (shown only when a negative count > 0), opening
    `EmojiScrubSheet` - one row per negative emoji with its count and a
    "Remove N · M pts" button that re-clamps live. `EmojiScrubService` wraps the
    callables. Not on the performer/public profile (own-profile action only).
  - **Device-verified on the Moto (MedalMoto)**: both negative rows read
    "Remove 1 · 50 pts"; an earlier run at the interim 10-for-5 pricing removed
    5 Trash (balance 500→450, Trash 9→4) and the Crowd-read card reflected it
    (💩 4%→2%) on sheet close. **Not run: coreLoop** - the
    `points.js` change is additive config only (new DEFAULTS/LIMITS keys +
    `emojiScrubEnabled` handling), `awardPoints` itself untouched.
- **ELITE TOP-TIER LEAGUE (rank 9 + GOAT only) — BUILT (2026-09-18).** A
  rank-gated showcase mode only Featured Talent and GOAT may enter, mimicking
  ranked (recorded, clippable, moves the hidden Elo, finalizes normally) but
  with a punchier, more-watchable format. Reuses the whole existing match
  machinery - it is a new queue MODE (`elite`), not a new pipeline.
  - **Format lives in `config/matchSettings` perMode.elite** (2 rounds x 20s,
    30s bio reveal, 20s warmup, 3s countdown), stamped server-side at pairing
    like every other timing, so it retunes from the console with no release.
    `resolveSettings` is generic over mode, so no code change was needed there.
  - **The gate is by RANK, not by the monetization tier.** `enterQueue`
    (matchmaking.js) refuses `elite` unless `rankTitle` is in
    `ELITE_RANK_TITLES = ["Featured Talent", "GOAT"]`; `battleEntitlement`
    (entitlement.js) `allow()`s elite unconditionally so a player who ground
    to the top is never also told the window is closed. `elite` is in `MODES`
    and `RECORDED_MODES`; it is NOT exhibition/friend (so it moves rating) and
    NOT tournament (so no bracket advancement) - it falls through finalize as
    ranked-like automatically. Recording consent is NOT skipped (all-party
    consent is legal, not friction); the tutorial gate is naturally already
    satisfied for anyone at this rank.
  - **The "charming empty-state flex" is the `EliteLeagueScreen`**
    (`lib/screens/elite/elite_league_screen.dart`): "you made it to the top...
    almost nobody has, so the arena is quiet - you're early to the most
    exclusive room." A gold `_EliteLeagueCard` on Home is shown ONLY to
    eligible players (streams the user doc's `rankTitle`) and renders NOTHING
    for everyone else, like FeaturedSection - so it appears the day you reach
    the top rather than teasing a lock. Enter -> recording consent ->
    pre-match -> the `elite` matchmaking queue (standing-challenge mechanic
    covers the empty pool).
  - **Liquidity is terrible and that is ACCEPTED** - nobody is at 5000 XP yet,
    so the queue is empty; the flex framing is the whole point.
  - **Verified**: 8 live checks against the deployed backend (ineligible
    refused; two eligible players pair into an elite match stamped 2 rounds /
    20s / 30s reveal) plus on-device (the card shows for a primed Featured
    Talent account, the screen renders, and the card vanishes live when the
    rank is restored). **Still provisional / not built**: any prize or reward
    for the elite league (advisor pass), and elite-specific quiet-queue copy
    (it currently shows the generic Sixes-and-Sevens nudge).
  - Natural fit for the deferred GOAT-tier perks bucket. Prizes/rewards here
    are provisional (advisor pass).
- **PER-ROUND VOTING + "BEST ROUND(S)" BOARD — BUILT (2026-09-18).** Both
  linked pieces shipped and are device-verified. (Renamed from "Funniest" to
  "Best round(s)" at the developer's request — the board tab reads "BEST
  ROUNDS", the vote-surface flame prompt reads "Best round?"; the Firestore
  fields keep the `funniest*` names, which is harmless internal plumbing.)
  - **Per-round voting — BUILT.** A ballot now carries `picks` ({roundIndex:
    winnerUid}) instead of one overall `votedForPlayerId`, plus an OPTIONAL
    `funniestRound` (0-based, validated `< roundCount`, shown as round N+1).
    `castVote` (index.js) accepts and validates both; `matchFinalization.js`
    normalises legacy single-vote ballots into per-round picks (so old ballots
    still count), tallies per round via `perRoundVoting.js`
    (`tallyBallots`/`matchResultFromRounds`), and the match winner is **most
    rounds won**. The best-round flame is aggregated at finalize into
    `funniestRound` + `funniestRoundVotes` on the match doc. The UI stays ONE
    TAP per round across all three vote surfaces (vote screen, live vote panel,
    feed page), so it does not undo the "voting takes too long" fix. Note this
    changed what vote-confidence reads (rounds-won rather than one tally).
  - **Best Rounds board — BUILT** (`functions/funniestRounds.js`,
    `getFunniestRounds`; `FunniestRoundsTab` under Ranks). Orders completed,
    finalized battles by `funniestRoundVotes` (a single-field range+order, no
    composite index; `voteFinalized` filtered in code). It is a CONTENT board —
    a hall of fame for moments — and never touches rating or the rank titles,
    per the one-status-ladder rule. **It differs from the original "rank by
    most-rewatched" idea**: it ranks by the judges' explicit best-round flame
    votes, which is a cheaper and more direct signal than rewatch counts and
    needs no view-tracking.
  - **Best-round-ONLY playback — BUILT** (the developer's explicit ask: "only
    the round that is voted best shows up and not the entire battle"). The HOST
    device captures each turn's start/end as clip-relative offsets (from when
    recording began), pairs them into per-round windows, and sends them with
    `completeMatch`. `sanitiseRoundBoundaries` (matchmaking.js) validates the
    array — rejecting the WHOLE thing on any bad entry (a half-right list would
    seek to the wrong place, worse than the full-clip fallback), bounded in
    count — and stores it as `roundBoundaries` OUTSIDE the settle transaction,
    like `captureQuality`, so a host that loses the settle race still records
    it. `getFunniestRounds` returns the best round's `startMs`/`endMs`;
    `MatchClipPlayer` (given both) seeks there on load and LOOPS within that
    window instead of the whole clip. **Verified on the S22**: the board player
    opens at the round start and loops within the round window, never reaching
    the clip end. **KNOWN LIMITS**: (1) boundaries are host wall-clock offsets
    and do NOT account for dead-air trimming in the render pipeline — currently
    a non-issue because trimming is a no-op (emulator silence → no transcript →
    no cut), but if real speech ever gets transcribed and trimmed, the windows
    will drift and need remapping through the same trim plan; (2) the
    lead-in/lead-out buffer (1500ms/800ms) absorbs Agora spin-up latency and
    wants tuning against real footage; (3) only battles played AFTER this ships
    record boundaries — older ones fall back to the full clip, which is the
    honest degradation.
  - **Guardrail (one-status-ladder), still honoured:** the Best Rounds board is
    a content/"hall of fame for moments" surface, never a second skill rank.
- **SUBSCRIPTION vs THE LADDER - RESOLVED (2026-09-17), do not re-litigate.**
  The developer wanted "you basically need a subscription to climb / reach the
  top." This is ALREADY satisfied cleanly by the existing model and must NOT be
  implemented by rigging XP: free players battle ranked ONLY in the daily
  window while subscribers battle any time, so subscribers play far more
  matches and climb far faster - same XP per match for everyone (convenience,
  not pay-to-win). A stubborn free player can still crawl to the top in windows
  (a celebrated story). "Ranks should be hard/slow" is just XP-threshold tuning
  (advisor pass). Never make XP-per-match or rank thresholds depend on
  subscription - that turns the STATUS ladder pay-to-win, which every
  monetization decision protects against.
- **EARNABLE BADGES / ACHIEVEMENTS — BUILT (doc caught up 2026-09-18).** Give
  players badges they can earn for doing different things - milestones and
  one-off accomplishments (e.g. first win, a win streak, judging a lot of
  battles, playing during Sixes and Sevens, winning a tournament, a comeback
  after being down, etc.). A collectible layer of recognition on top of the
  daily quests, shown on the profile. **Now built and live**: `kBadges` in
  `lib/core/badges/badges.dart` (families: wins, battles-played, plus a
  judging-VOLUME "Juror" family - Juror/Magistrate/Chief Justice at 10/100/500
  off the lifetime `votesCast` counter, added 2026-10-04 - and one-offs like
  First Blood, Loyal Juror (a judging STREAK, distinct from the volume family),
  and the Champion award for winning a tournament), rendered on the Profile as
  an "Awards" case, earned off the same metrics the quests/points ledger already
  track. Device-verified showing real progress (e.g. "Contender 14/50").
  **NO feature/pin mechanism (removed 2026-09-29, developer's call)** - badges
  are just displayed; the old tap-to-feature pin, the featured-badge pill at
  the profile top, and the opponent's featured badge in the bio reveal are all
  gone (`storedFeaturedId`/`bestEarnedBadge`/`featuredBadge` and the
  `FeaturedBadge` widget were deleted). **Naming rule learned the hard way (2026-09-18 bug scan): a badge
  title must not reuse a RANK TIER name** - the battles-played level-1 badge
  was titled "Regular" and sat directly under the "Regular" rank on the
  profile, reading as a duplicate; renamed to "Road Dog" (id `battles_regular`
  kept stable so earned badges are not orphaned). Any new badge title must
  avoid the ten tier names (Average Joe ... GOAT).
  - **THE GUARDRAIL, because of the one-status-ladder rule (see the memory /
    the ONE STATUS LADDER note): rank is the single STATUS ladder, and badges
    must not become a second one.** Badges are ACHIEVEMENTS (many small
    parallel yes/no accomplishments), not a competing title/level ladder -
    they mark "you did X," never "you rank above Y." They must not be
    orderable into a rival prestige track, and they should not drive
    matchmaking, rating, or a second leaderboard. Fine to display on the
    profile as a case/wall; keep them off surfaces where they'd read as a
    competing rank.
  - **Reuse what exists rather than building a parallel economy**: the quest
    system already tracks per-day metrics off events that fire (castVote,
    completeMatch, finalizeMatch), and the points ledger records lifetime
    battles/wins/votes with timestamps - a lot of badge criteria can ride the
    same signals. A `badges`/`earnedBadges` field on the user doc (earned +
    kept, like the XP titles and unlocked skins) is the natural shape.
  - **Not yet designed**: the actual badge list and criteria, the art, whether
    any are secret/rare, whether a few are cosmetic-unlock or purely earned
    (this project rules out cosmetic PURCHASES but earned recognition is fine),
    and exactly where they surface. Capture for now; design later.
- **VISUAL-MODERATION FALSE-FIRE (2026-09-14) — TRIAGED AND CLOSED, verified
  2026-09-29.** The bug: the developer said "cunt" on camera and the match
  auto-ended with a screen reading "reported by the other person." It was NOT
  the word - the content policy is free-speech with NO real-time speech
  moderation - it was the VISUAL detector (Cloud Vision SafeSearch on sampled
  frames) false-firing on an ordinary lit face / dark room. All three concerns
  are resolved in code:
  1. **Sensitivity - FIXED the same day.** `functions/visualModeration.js`
     splits into two named policies: `liveFrameVerdict` (live in-match frames)
     rejects ONLY blatant nudity (`adult == VERY_LIKELY`), drops racy/violence
     entirely, and FAILS OPEN on an unreadable frame; `prepublishVerdict`
     (photos/intro) keeps the strict LIKELY-or-above gate across all three
     categories and FAILS CLOSED. Dropping racy/violence live removes the whole
     false-positive class (a lit face, a lunge, a dim room).
  2. **End-screen copy - FIXED.** `match_screen.dart`'s `_buildViolationEndedUi`
     tells the other participant "The automated visual check flagged something
     on camera... This was NOT your opponent reporting you... never about
     anything said - only video." No misattribution to the opponent.
  3. **No live speech path - CONFIRMED.** `moderateMatchFrame` calls only
     `moderateImageContent` (visual); captioning/Speech-to-Text runs only in
     the post-match render pipeline and never files a report. Nothing spoken
     can trigger a live report or auto-end.
  **The one gap that remained was a test** - the loosened live rule was
  unprotected, so a future re-tightening would silently reintroduce the exact
  false-fire. Now pinned by `functions/test/visualModeration.test.js` (12
  pure checks): a LIKELY-adult / VERY_LIKELY-racy / VERY_LIKELY-violence frame
  is APPROVED live, only VERY_LIKELY-adult is rejected live, a missing frame
  fails OPEN live and CLOSED pre-publish, and the two policies provably differ.
- **FOLLOW YOUR FAVOURITE COMEDIANS — NEW IDEA (2026-09-12, developer).** Let a
  user FOLLOW comedians/roasters from inside the app. A followed comedian's
  profile surfaces (a) LINKS to their stuff (socials, tickets, YouTube/TikTok,
  their own site), and (b) TIMELY info pushed to the follower: when they are
  roasting/performing next (in-app battles, the nightly gauntlet, live
  tournaments, or real-world shows) and when a new video/clip drops. Effectively
  a fan-follow + creator-broadcast layer on top of the existing player profiles.
  - **Fits the direction already set**: it is the natural home for the "Talent"
    framing (performers as showbiz talent) and the fandom-not-tipping gifting
    model — following IS the relationship gifting monetises, and it gives the
    creator moat something to compound (a following that follows you here).
  - **Reuses pieces that exist**: the player directory (searchable profiles),
    the notification-category system (a new `followed_performer` category,
    mutable, absent-means-opted-in), and the push infra. A `follows/{followerUid}
    /{targetUid}` (or a `followerUids`/`followingUids` pair) is the shape.
  - **Design questions, not yet answered**: is following one-way (like) or does
    it need consent; does a followed performer get a follower count / is it
    shown (careful — that is popularity, a different axis from the skill rank,
    and must not become a competing status ladder per the one-status-ladder
    rule); how "performing next" is known for real-world shows (self-entered
    by the performer? a schedule field?); external-link moderation/safety (links
    leave the app to unvetted places — an 18+ UGC app pointing at arbitrary
    external URLs is a store-review and safety surface); and how much of this is
    a subscriber/creator feature vs free. Capture for now; design later.
- **Desktop/PC client — NEW, V2 IDEA**: eventually let users join matches from a computer with a webcam, not just the mobile app. Not designed — would need its own client (likely a web client using Agora's Web SDK, given `VideoCallService` already abstracts the video provider) and raises open questions not yet explored: does desktop join ranked/tournament matches on equal footing with mobile, any framing/UX differences for a webcam vs. phone camera, etc. Flagged for V2, not blocking V1 mobile-first launch.
- **Cosmetic store — RULED OUT by the developer**, in their words "stupid" for this product: "people aren't coming here to make cool profiles and have fun skins." The motivations are comedy skill, status, and real prizes. Points were re-pointed from a currency toward progression as a result; see the points-economy entry in the Open Items list for where that stands. The original draft is kept below only as a record of what was rejected.
- **SUPERSEDED — original cosmetic store / reward economy design**: what points can be spent on (draft categories discussed: profile borders/frames, badge flair, alternate UI themes, match entrance effects, username styling) and what earns points (participation, wins, voting, streaks, referrals, rank-ups) — deferred, needs real playtesting to balance actual values. Basic structural approach discussed: a `cosmeticItems` collection + `ownedItemIds`/`equippedItems` on the user model, no payment processor needed since V1 stays earn-only.
- **Weekly recap notification — BUILT** (`functions/weeklyRecap.js`), Sunday evening Pacific, shortly before the daily window opens so the nudge has somewhere to send people.
  - **THE RULE THAT SHAPES IT: an empty recap is never sent.** "0 battles, 0 wins" is not a summary, it is a notification telling somebody they were absent - a reason to mute the app rather than open it, and muting is unrecoverable from inside the app and takes every other category with it. So it only goes to people who did something. That costs reach and buys the only thing that matters: every recap anyone receives is worth receiving.
  - **Judging alone counts as a real week.** Votes are the scarce resource the ladder runs on, so a recap that only recognised battling would tell the app's most useful people they did nothing. The copy leads with whatever they actually did rather than a fixed template with zeroes in it - a judge hears about judging, a player hears about battling.
  - **Built on the POINTS LEDGER**, which already records every battle, win, vote and award with a timestamp because it exists to make awards idempotent. That makes a recap one query per person instead of several. **Spends are excluded from "earned"**, or a week of buying things would be reported as a week of achievement.
  - Keyed and made idempotent by **Pacific week** (identified by its Sunday), claimed before sending, capped at 200 recipients per run, and the outcome recorded on the marker so a scheduled send is inspectable without log access.
  - New `weekly_recap` notification category, mutable like the rest, absent-means-opted-in.
- **SUPERSEDED — original weekly recap decision** : send a weekly summary push/email (match count, rank progress, top-voted clip, etc.) to re-engage users. Content/design not yet detailed.
- **Voting incentive mechanism — REVISITED, DECIDED (structure set)**: want to incentivize ranked members and spectators to vote on matches they weren't part of, so vote counts aren't just the two competitors' friends. Structure decided:
  - Points reward per vote cast (using existing points currency) — naturally self-limiting since it's one vote per account per match, so no farming risk from voting itself.
  - **Daily voting streak — BUILT** (`functions/voteStreak.js`). Bonus points for consecutive days with at least one vote cast.
    - **IT WAS CONFIGURED BUT UNEARNABLE.** `pointsSettings` has carried a `dailyStreak` rate, bounds-checked and console-tunable, since the points economy was built - and no code path ever awarded it. Only `match_played`, `match_won` and `vote_cast` were ever granted. A `referral` rate is in the same position and remains unearnable.
    - **One vote a day keeps it alive, deliberately not a quota.** A streak demanding volume punishes a busy day, and the goal is a habit rather than labour. `vote_cast` already pays per vote; this pays for the habit.
    - **The LEDGER is what guarantees once-per-day**, not the streak field: awards are keyed `vote_streak_{pacificDay}`, so even a tampered-with or double-written streak record cannot pay twice. Confirmed live - a test that faked "yesterday" without clearing the ledger was correctly refused a second payment for the same real day.
    - **Pacific day keys**, matching the event window, the daily push and the vote reminders. A streak rolling over at 5pm local would break for exactly the people Sixes and Sevens gathers. (The daily SKIP allowance still uses UTC, which CLAUDE.md already flags as worth revisiting.)
    - **The window multiplier applies to it too**, so judging during Sixes and Sevens is worth double here as well.
    - **Surfaced where it lands**: the vote snackbar leads with the run ("5 day streak - +20 points") on the day it pays, and falls back to the plain per-vote line otherwise - a run is the motivating number and it only arrives once a day.
    - **9 live checks plus 11 local tests**, covering the day boundary either side of Pacific midnight and a month rollover.
  - **NEW IDEA — a separate "Judge" progression track for voters**: mirroring the Battler rank/title ladder, give active voters/spectators their own light prestige track (e.g. rising through judge-specific titles) separate from Battler ranks. Gives Spectators their own reason to stay engaged and return daily, not just points — same psychological hook (status/prestige climbing) that works for Battlers, applied to the voting audience. Titles/thresholds not yet designed.
  - **NON-POINTS REWARDS FOR VOTING — NEW, DECIDED (developer request): judging other people's matches must earn a player something USEFUL, not only cosmetic currency.** Rationale: points buy profile borders and badge flair, which is a weak motivator for exactly the competitive players whose votes matter most — they care about the ladder, not about frames. A utility reward makes voting worth doing for someone who will never spend a point. Concrete candidates, not yet chosen or designed:
    - **Extra skips** (the developer's own suggestion, and the most directly valuable). **CRITICAL CONSTRAINT if this is built**: skips exist to be scarce — the 3/day cap is what stops opponent cherry-picking, which corrupts ranked and is a collusion-avoidance vector (see Multi-Account / Collusion Prevention). If voting can mint skips without a ceiling, a determined user votes ten times and gets effectively unlimited skips, reintroducing precisely the problem the cap prevents. Worse, **skips are worth MORE to a rating-manipulator than to an honest player** — someone farming rating specifically wants to dodge strong opponents. So earned skips need a hard total daily ceiling (e.g. never more than 5/day however many votes are cast), and they must expire with the daily reset rather than banking up.
    - **Priority matchmaking** — paired first, or ahead of the queue, especially during Sixes and Sevens. Probably the best option of the three: it has essentially no abuse surface, and it rewards the people who keep the ecosystem alive with faster access to the thing they want. It also directly helps the liquidity problem rather than merely not hurting it.
    - **The "Judge" progression track** below is the natural home for all of this — the reward for judging should ladder, not just accumulate.
    - **Explicitly flagged as dangerous, do NOT do casually: increasing a frequent voter's VOTE WEIGHT.** It's the obvious-sounding reward and it's the wrong one — it concentrates influence over match outcomes in a small group and is straightforwardly gameable. This doc already files reputation-weighted voting under V2 vote-integrity work for the same reason; it should not sneak in through the incentives door.
    - **Tournament entries as a voting reward** are tempting but carry a real economic cost once entry fees are live (see Prize & Tournament Legal Structure) — minting them via voting means giving away something with cash value. Fine while entries are points-only; revisit before cash activates.
  - Exact point values and streak bonus amounts still need real playtesting to balance — structure decided, numbers not yet set.
  - **Daily quest system — BUILT** (functions/quests.js, DailyQuests on Home). Three quests a day, rewarded from the existing points currency.
    - **WHY THESE EARN THEIR PLACE when a career-title ladder did not**: quests feed the economy that already exists rather than standing beside it as a second scoreboard - no new title, no new rank, nothing extra to track. What they add is DIRECTION. The app already answers "am I any good" (rank) and "how am I doing lately" (form), but never **what should I do right now**, and an app opened with no obvious next action becomes a thirty-second visit.
    - **Every day has a JUDGING quest, guaranteed by a test.** Votes are the scarce resource the ladder runs on and the thing players are least naturally inclined to do. Battling needs no encouragement; judging somebody else does.
    - **The same three for everyone each day**, chosen deterministically from the Pacific day key. It gives players something to compare, and makes the days difficulty one knowable thing rather than a per-user lottery nobody can support. A fixed three-slot shape stops a day being all-judging or all-winning.
    - **Rewards are modest on purpose** - a quest should nudge you toward what you were going to do anyway, not become a second job that out-earns playing. A test pins that no quest pays more than winning a battle. Numbers are placeholders in the same sense as the rank thresholds.
    - **Progress rides on events that already fire** (castVote, completeMatch, finalizeMatch), so nothing new has to be tracked, and awards go through the same idempotent ledger keyed by day and quest - a retry cannot double-pay.
    - **Completion is announced once**, not re-detected on every later event, so a fourth vote never re-pays a three-vote quest.
    - **17 local tests plus 6 live checks** against real Firestore, including that a new day resets progress, that finished quests never read "5 / 3", and that yesterday-s progress does not show against today-s quests.
- **Voting guardrails — DESIGNED AND LARGELY BUILT** (was: flagged by the developer for a dedicated design conversation; that conversation happened). What shipped:
  - **Confidence-weighted rating, chosen over a minimum-vote threshold.** `voteConfidence` in `functions/rating.js` scales the K-factor by total vote weight, capped at 1.0, so a thinly-judged match moves rating proportionally less while a well-judged one moves the full normal amount. **Nobody ever gets MORE than standard K — it is a discount for thin evidence, never an amplifier.** The threshold is `fullConfidenceVotes` in `config/matchSettings` (default 10), so it is live-configurable as volume grows, and is read from the settings **stamped on the match at pairing time** — a match is judged by the rules in force when it was played, not by whatever the config says a day later. `finalizeMatch` records the resulting `voteConfidence` on the match document so a thin result is explicable after the fact.
    - **Why not a minimum-vote threshold**, which was the obvious answer: a threshold creates a cliff — below it nothing happens, above it the full swing — so there's an incentive to farm exactly enough votes and no reason to care beyond that. Worse, at private-beta volume most matches would close *under* the threshold, nobody's rating would move, and the prestige loop the whole ranking system exists to drive would never start. That's protecting the ladder by switching it off.
    - **Concrete effect on the collusion problem this was opened for**: at the time of writing a single friendly vote moved 14 points at 1200 rating, and 29 such wins reached the Headliner threshold. Under this curve the same climb needs roughly ten times as many matches. 11 local tests in `functions/test/rating.test.js` pin exactly this, including that one vote moves 1–3 points and that full confidence is a no-op.
  - **Cold-start liquidity — the needs-votes queue.** `getMatchesNeedingVotes` (`functions/voteQueue.js`) + `VoteQueueScreen` surface open matches **fewest votes first**, not most recent. A recency feed sends everyone to the same newest match while older ones close unjudged; ordering by need means one ballot on a zero-vote match does far more for the ladder than the eleventh on a popular one. It runs server-side because ballots are deliberately not client-readable. The ask is made at the **end of a match** — the highest-intent moment in the app, where the framing is plainly reciprocal ("judge a few while yours is being judged") rather than extractive — and from Home as "Judge a Battle".
    - **The queue now serves the clip the SAME way the Judge feed does (2026-09-18), reusing `watchFeed.clipUrl`.** Previously it returned a `videoUrl` only for a **published** highlight — and publishing needs the 24h objection window closed while the queue only lists **open-window** matches, so in practice VoteScreen (the queue's judging screen) showed *no clip at all*, making queue-judging blind. `clipUrl` returns a published clip's public URL and otherwise a short-lived **signed** URL for the unpublished render, so a signed-in in-app voter can watch and judge; external posting still keeps the human-review gate (`storage.rules` denies clients direct read either way). Verified live: the deployed callable returns a working signed URL for an unpublished render that fetches real bytes.
  - **Live scoreboard — BUILT, and gated.** `onVoteCast` (`functions/voteCount.js`) now writes `matches/{matchId}/tally/live` with per-player counts alongside the existing raw `voteCount`. `LiveTally` (`lib/widgets/live_tally.dart`) renders it as a live Firestore listener, used on the vote screen and on a new `MyBattlesScreen` ("Watch the votes come in" from the verdict screen, "My Battles" from Home). This is the frantic-refresh experience the developer asked for, and it matters most around tournaments where a bracket place rides on the count.
    - **The tally is HIDDEN until you vote — per an explicit developer decision** ("full live scoreboard but don't show anyone the tally until after they vote"). Seeing who is ahead before judging biases the judgement, and it would tell someone rallying support exactly how many more ballots they need. **Participants are the deliberate exception**: they cannot vote on their own match at all, so there is no judgement of theirs left to bias, and watching your own result arrive is the entire point of the feature.
    - **It lives in a subcollection specifically so it can be gated differently from the match document**, which must stay readable by everyone for the feed.
    - **This forced a related tightening: ballot reads were locked down to your own ballot only.** `votes/{matchId}/ballots/{voterId}` was previously readable by any signed-in user so the client could sum the tally itself — which would have made the new gate pure decoration, since any client could add the ballots up and see the score anyway. Ballots also name who voted for whom, which is the raw material for coordinating a brigade. Reading your own is still allowed because the client legitimately needs to know whether you have already judged a match.
    - **Verified against the deployed backend** with three real accounts: the trigger writes the tally and credits the right player, a signed-in non-voter is refused (403), a user who has voted can read it, a participant can read their own match, and one user cannot read another's ballot. 11 checks, plus 6 local tests on the pure tally-attribution helper.
  - **RESOLVED (this note was stale).** The 24-hour vote window is measured from `completedAt`, with `createdAt` only as a fallback for a document that somehow lacks one - see `voteWindowStartMs` in `functions/matchFinalization.js`, which is the single source the client countdown, `castVote` and `finalizeMatch` all read. A match that sat pending no longer loses part of its voting window.
  - **Can't vote on yourself — ALREADY BUILT.** Two distinct server-side checks in `castVote`, easy to conflate:
    - **Who may vote**: any signed-in account EXCEPT the match's two participants ("Match participants can't vote on their own match"). This is the only restriction on who can cast a ballot — voting is deliberately open to the whole userbase, which is the entire point of the Spectator tier.
    - **Who may be voted FOR**: the `votedForPlayerId` must be one of that match's two players. This blocks a ballot naming a third party or a fabricated uid; it says nothing about who is allowed to vote.
    Kept in this list only so it isn't re-litigated as missing.
  - **Cold-start voting liquidity — PARTLY ADDRESSED, still worth watching.** Incentives assume there are users to incentivise; with very few accounts a match can close its window with near-zero ballots. The needs-votes queue and the post-match reciprocal ask above are the built response, and confidence weighting means a thin result now quietly counts for less rather than settling a rating change on one friend's vote. Still available if it isn't enough: seeding votes from the beta group as an explicit early-phase measure, or extending the window while the pool is small. **Sixes and Sevens helps here too** — concentrating players in time concentrates judges in time.
  - **Why these had to be designed together**: a minimum-vote threshold is only safe *if* liquidity is solved, otherwise it stalls the ladder rather than protecting it. Scaling by confidence sidesteps that dependency entirely, which is the main reason it won over a threshold.
- **Vote integrity — advanced layer (V2+)**: device/IP fingerprinting to catch multiple accounts voting from the same device (needs to be signal-weighted, not a hard block, since legitimate device/network sharing happens), reputation-weighted voting (established accounts' votes count more than brand-new ones), and anomaly detection for suspicious vote spikes routed to manual review. These are beyond V1 scope/infrastructure.

## In-App Navigation — NEW, BUILT
- **A five-tab bottom navigation bar** (`lib/screens/home/main_shell.dart`): **Battle / Judge / My Battles / Ranks / Profile**. Replaces a Home screen that had grown into eight near-identical stacked buttons; four of those are now tabs and have been removed from Home so there aren't two routes to the same place.
- **Judging is a permanent destination, and that is the point of the change.** Votes are the scarce resource in this app — rating only moves as far as a match is actually judged — so the ladder's credibility depends on people voting on battles they weren't in. Sitting as the fourth of eight identical buttons, below the fold on a small screen, that read as optional. A tab makes it a place you can be, one tap from anywhere.
- Tabs use an `IndexedStack` so switching away doesn't tear down the vote queue's fetch or the live tallies' Firestore listeners. Each tab screen takes an `embedded` flag that suppresses the back arrow, since they're still pushed as ordinary routes from elsewhere (the post-match prompt, for instance).
- Less-frequent surfaces (tournaments, support, notification settings, account deletion) stay nested rather than competing for one of the five slots.

## In-App Clip Playback — NEW, BUILT (and a gap it exposes)
- **Until this, the app could not play video at all.** No player dependency existed, `VoteScreen` had no player, and `getMatchesNeedingVotes` didn't even return a clip URL — so in-app judging meant reading two usernames and picking one. That makes a vote noise rather than judgement, and it quietly undermines the vote-confidence weighting, which assumes more votes means a better-judged match. The website played clips; the app did not.
- `MatchClipPlayer` (`lib/widgets/match_clip_player.dart`, using `video_player`) now sits at the TOP of the vote screen, above the winner choice. It prefers the **vertical** rendition (this is a phone; the landscape cut is a letterboxed strip), loops (judges often want a second look at a line), and uses tap-to-pause with no chrome over the faces.
- **The dependency was de-risked before any code was written**, following the pattern that worked for `firebase_messaging`: added it and ran a real build first, given this project's documented AGP/KGP fragility. `video_player` builds clean against the pinned AGP 8.9.1 / KGP 2.1.0.
- **GAP NOW CLOSED — both halves are built, deployed and verified on real data (2026-10-13), despite this bullet's original "not yet resolved" wording.** `autoRenderHighlights` (`functions/autoRender.js`, scheduled every 5 min) stage-1 renders EVERY recorded match automatically — no admin click — and `storage.rules` already lets any signed-in user read `match_highlights/**`, so `getWatchFeed` / `getMatchesNeedingVotes` serve the clip (a published clip's public URL, else a 6h signed URL via `watchFeed.clipUrl`). Confirmed against the live backend: every completed match that actually has a recording (4/4) is rendered, 0 pending / 0 failed; the in-app feed only looks empty because there are no recent REAL recorded matches yet (no users / beta), NOT because of a code gap. The two sub-points below are both DONE; original wording kept for history:
  1. **✅ Auto-render every recorded match** — done via the scheduled sweep. (Cost is ~$0.003 per render; transcription is the pricey part and is now caption-only and on-request, so stage-1 renders stay cheap.)
  2. **✅ Serve unreviewed renders to voters in-app** — done: `storage.rules` `match_highlights/**` now `allow read: if request.auth != null`, exactly the **in-app vs external split** described (in-app visibility for signed-in 18+ consented users with a report button + the Apple 1.2 24h commitment; external posting still gated by `publishHighlight`).
- **PLAYBACK IN THE JUDGE FEED — RESOLVED, verified on a device.** `getWatchFeed` hands the client a URL two different ways, and both now work:
  - **A PUBLISHED clip uses its permanent public URL.** Publishing already mints one via a Firebase Storage download token, so the feed prefers `highlight.publicUrls` when `published === true` — no signing call at all.
  - **An UNPUBLISHED render gets a 6-hour SIGNED URL**, precisely because it has *not* passed human review and must not become permanently public. The two paths are complementary rather than redundant; keep both.
  - **Signing was broken at first, and the diagnosis is the part worth keeping.** Every clip came back null with `Permission 'iam.serviceAccounts.signBlob' denied`. Cloud Functions run as the compute service account (`283010814552-compute@developer.gserviceaccount.com`), which has **no private key of its own** and must call the IAM signBlob API to sign anything — a permission it lacks by default. Fixed by a one-time console grant of **`Service Account Token Creator`** to that account (IAM & Admin → IAM; tick "Include Google-provided role grants" or the account is hidden). Same class of one-time console step as enabling Cloud Vision, Speech-to-Text, Storage and the Realtime Database before it.
  - **The fix genuinely could not be automated — verified by attempt.** The Admin SDK service account was used to try reading and then setting the project IAM policy; both were refused with "The caller does not have permission". A service account cannot grant itself IAM roles, by design.
  - **A genuinely misleading class of bug worth remembering**: signing was probed *successfully* from this machine before deploying, using the **website's Admin SDK service-account key** — which holds a private key and therefore signs **locally**, never touching IAM. Local success says nothing about whether a deployed function can sign. Verify signing from inside the function.
  - **IAM grants do not take effect instantly.** The first check after the grant still failed, which looked like the wrong principal had been granted; it simply had not propagated. When a permission fix appears not to have worked, re-check a minute later before re-diagnosing. The runtime identity was confirmed the reliable way — a temporary log of the metadata server's `service-accounts/default/email` from inside the function, since Cloud Run's config is not readable with the credentials available here.

## Spectator Accounts — NEW, DECIDED
- **Two-tier account system**: split account creation into a lightweight **Spectator** tier and the full **Battler** tier.
  - **Spectator account**: lightweight signup (phone/email verification only). Can browse the in-app discovery feed, watch matches, and vote. Skips photos, bio/profile fields, tutorial, and manual approval entirely — those are only required for the Battler tier.
  - **Battler profile**: the full existing flow (5 photos, bio fields, tutorial, manual approval) — only required once/if a Spectator decides they want to queue for an actual match. A user can upgrade from Spectator to Battler at any time.
  - Rationale: forcing every download through the full battler onboarding (photos + manual approval + tutorial) creates unnecessary friction for someone who just wants to watch/vote after seeing a shared clip — costly for a growth-focused launch. Spectators also become a natural, low-friction pool of voters for the voting-incentive idea above.
- **Voting integrity for Spectators — DECIDED (V1 baseline)**: since spectator accounts skip manual approval, voting-fraud defenses lean more on automated signals:
  1. Phone verification required (already standard for all accounts) — block VOIP/virtual numbers specifically at signup (most phone verification providers, including Firebase's, can detect and reject these) to prevent cheap mass burner-account creation.
  2. CAPTCHA at the moment of voting (already decided elsewhere).
  3. One vote per account per match (already implicit in data model).
  4. **NEW**: account-age gating on vote weight — an account must exist for a minimum period (e.g. 24-48 hours, exact number TBD) before its vote counts at full weight, specifically to defeat "spin up many accounts right before a vote closes" attacks.
  - Advanced defenses (fingerprinting, reputation weighting, anomaly detection) are backlog items — see Problems To Solve Later above.

## Website & Data Deletion — NEW, DECIDED
- **Website age gating**: NOT full login/age-API verification just to watch (would kill the viral sharing loop — someone clicking a shared clip shouldn't hit a login wall). Instead, a lightweight self-attestation click-through content warning ("mature content, confirm 18+") for anonymous viewing, no login required. Full verification stays required for account creation and voting (already decided) — passive viewing carries a different (lower) risk profile than the app's active stranger-pairing mechanic, which is what drove the stronger verification requirement there.
- **CCPA deletion vs. already-posted highlights**: on account deletion, KEEP highlight clips already publicly posted before the request (consented under ToS at time of posting, already publicly distributed — deleting an account doesn't unpublish an already-live Instagram post). DO delete/scrub profile data, unposted raw footage, and stop future use of their identity. Flagged as a working answer, not guaranteed-compliant — worth a real legal check on CCPA mechanics for already-published content specifically.
- **Referral reward tiers — DECIDED**: smaller reward for a referred friend becoming an ACTIVE Spectator (e.g., casts first vote — same anti-abuse "activation not just signup" logic as before), full/larger reward reserved for Battler activation (profile approval + first match, as originally decided). Reinforces the voting-incentive backlog goal too.

## App Store Compliance — IMPORTANT, TIME-SENSITIVE
- **Comments feature — REVERSED, DECIDED: NO COMMENT SECTIONS ANYWHERE.** Not in the app, not on the website, not under posted clips. **The developer's reason is welfare, not engineering: they do not want comments affecting the roasters' mental state.** This overrides the earlier "planning a comments feature" position recorded below, and was stated after comments had been proposed twice as an engagement mechanism — do not re-propose one.
  - **RECORDED EXCEPTION — the GAUNTLET LOBBY CHAT (shipped 2026-10-07; documented here 2026-10-09 after an audit found it undocumented).** A live, ephemeral lobby chat for the Daily Gauntlet IS built and IS a chat surface, so it knowingly reopens this otherwise-firm rule — the developer chose it deliberately for event hype/engagement. Code: `functions/lobby.js` (`postLobbyMessage` callable + `onGauntletEnded` trigger that WIPES the chat when the gauntlet ends), `lib/core/services/lobby_service.dart`, `lib/screens/tournament/gauntlet_chat.dart` + `gauntlet_lobby_screen.dart`, wired into the climb/gauntlet/tournament screens; `functions/test/lobby.test.js`; `firestore.rules` has `lobbyChat` (read signed-in, write server-only via the moderated callable) + `lobbyRate`.
  - **Why it is judged a NARROW exception rather than a reversal:** it is GROUP + EPHEMERAL (purged when the gauntlet ends, fresh daily) + MODERATED (server `contentProblem` filter) + rate-limited + reportable, and it lives ONLY in the tournament lobby. That is different in kind from the thing the rule forbids — permanent, one-sided, anonymous text attached to one roaster's face under their clip/profile. **The general rule still stands: NO comments under clips, on profiles, on the website, or anywhere persistent, and do NOT generalise the lobby chat into broader comments.**
  - **WELFARE TENSION TO WATCH (flagged, not resolved):** a group chat can still pile onto one roaster. The protections above (ephemeral, moderated, reportable, in service of comedy per the moderation line) are the mitigation; if roaster welfare in chat ever looks like a problem, revisit whether the lobby can target a specific performer. See the `no-comments-protect-roasters` memory, which carries this exception.
  - **The principle generalises, and is the part to carry forward**: the psychological welfare of the person being roasted outweighs engagement gains. The app already asks a lot of participants — they consent to being insulted on camera by a stranger and to that footage being posted. That consent is *bounded*: a mutual, time-boxed, skill-framed contest against one opponent. A comment section is one-sided, unbounded, permanent, and from strangers who agreed to nothing. Stacking the second on the first isn't a fair trade for retention.
  - **What to build instead when engagement around clips is wanted**: mechanisms with no harassment surface — **reactions rather than text**, **autoplay-next rather than discussion threads**, share buttons. These give a visitor something to do and give the feed a popularity signal without attaching anonymous text to a real person's face.
  - **A related trap worth keeping written down**: had comments ever been added, keeping them OFF the in-app feed would have been essential, because Apple's Guideline 1.2 24-hour SLA switches on the moment third-party text renders inside the reviewed app. Easy to cross by accident later via "why does the app show less than the site?" Now moot, but the reasoning is why the app/website split matters for other content types too.
  - The superseded analysis is kept below for its Apple/Meta/Section 230 reasoning, which still applies to other surfaces:
- **SUPERSEDED — original comments analysis**: planning a comments/replies feature on posted highlight clips (website and/or Instagram). CORRECTION from earlier planning: Apple's Guideline 1.2 24-hour SLA applies only to content INSIDE the reviewed app itself — it does NOT reach the separate website or Instagram. If comments only live on the website/Instagram (not inside the app), Apple's rule does not apply to them. What DOES still apply, for different reasons: (1) Instagram comments are governed by Meta's own community guidelines — Meta can restrict/suspend the account independent of Apple, a real risk to the marketing channel but not an App Store issue; (2) website comments carry general platform liability/Section 230 considerations (see Legal Items section) but not Apple's specific SLA. Apple's 24-hour rule would only become directly relevant here if a comment section is ever added INSIDE the app itself (e.g. commenting on a clip within the in-app discovery feed) — not decided/planned currently. Recommended moderation approach regardless of platform: automated text moderation (e.g. Google Perspective API, OpenAI moderation endpoint, or similar) PLUS a report/flag button — text is more tractable to auto-moderate than live speech. Rationale for moderating comments differently from battle speech: comments are permanent, public, and read by non-consenting visitors, same reasoning already applied to the username filter and the pre-publish highlight review gate.
- **Apple Guideline 1.2 (User-Generated Content) — app is explicitly covered**: as of Feb 2026, Apple clarified that random/anonymous chat apps fall under Guideline 1.2 UGC moderation rules — this names your core mechanic directly. Requirements: a method for filtering objectionable content, a mechanism for users to flag objectionable content, AND the developer must act on objectionable content reports WITHIN 24 HOURS by removing the content and ejecting the offending user. This is a hard SLA, not a vague policy statement — as a solo developer, this needs to be a real operational commitment (checking/acting on reports daily, every day, indefinitely), not just a line in the ToS. Repeated failures to comply can get the app pulled from the App Store entirely. Google Play has an equivalent (if differently enforced) UGC moderation expectation for the Android launch too.
- Apple has also added stricter age-verification language for creator/UGC apps as of late 2025/early 2026 — supports and reinforces the Play Age Signals decision already made.
- **THE FLAGGING MECHANISM WAS EFFECTIVELY MISSING, and is now on the main content surface.** Guideline 1.2 requires "a mechanism for users to flag objectionable content". `ReportScreen` existed and worked, but was reachable **only** from `VoteScreen`, which is reachable only from the vote queue, which is reachable only from the post-match prompt. So reporting required *finishing a battle first* — a spectator scrolling the Judge feed, which is the app's primary content surface and one of five bottom-nav tabs, had **no way to report anything**. A reviewer opening that tab and finding no report control is a rejection, and the feature looked complete from the code because the screen existed.
  - **NOW A NEUTRAL ⋮ OVERFLOW MENU, not a standalone flag (2026-09-29, developer's call).** The report used to be a flag icon in the feed's top-right corner (the first, most-noticed control) plus two prominent "Report [player]" buttons on the vote screen. The developer's concern: a visible flag *invites* reporting and makes people trigger-happy when they simply dislike a roaster. So the flag is gone; reporting now lives inside a `⋮` (`more_vert`) menu - feed: `PopupMenuButton` → "Report this clip" (which then asks **which of the two players**); vote screen: a right-aligned `⋮` → "Report [player1]" / "Report [player2]". Two deliberate taps, no "report someone" affordance on sight. **This still satisfies Apple 1.2** - the mechanism must EXIST and be findable, not be front-and-centre; a report tucked in a ⋮ is the universal pattern (Instagram/TikTok/YouTube). It also can't nuke a battle: reports go to human review (admin discretion), never auto-action. Device-verified on the Moto: the feed's ⋮ opens to a single "Report this clip".
  - The report flow's own copy remains careful that harsh roasting is *expected and not reportable* - findable, not inviting.
  - **A real legibility bug was caught on a device**: as a bare white icon it was invisible against a bright clip. It now sits on a dark scrim like the header. A report control nobody can see is the same as not having one, so this mattered rather than being cosmetic.
  - **Verified on a device**: flag → "Who are you reporting?" → the report form with its free-speech-aware category copy.
  - **The general lesson, and it is the third instance this session**: a feature can be fully built, tested and documented and still be unreachable. Account deletion left subcollections behind, blocking was never writable, and reporting could not be reached from the surface people actually use. Worth periodically asking of any decided feature: **can a user actually get to this from where they are?**

## Multi-Account / Collusion Prevention — DECIDED
- **Primary defense (already in place via existing decisions)**: phone-number-based login (Firebase Auth) natively enforces one account per verified phone number — prevents the simple/cheap version of multi-accounting automatically, no extra work needed.
- **Secondary signal (V1, lightweight)**: log/flag when the same device ID is associated with multiple accounts, without necessarily blocking it outright.
- **Harder enforcement (backlog, V2+)**: device fingerprinting and pattern detection on suspiciously repeated match-ups between the same two accounts (rating manipulation/collusion) — grouped with the same infrastructure as the vote-integrity fingerprinting/anomaly-detection backlog item, since it's a related problem.

## Security & Compliance Baseline — NEW, DECIDED (developer requested security be baked into design generally)
**Covered by existing stack choices, just confirm/enable:**
- Encryption in transit (HTTPS/TLS) and at rest — default via Firebase and Agora.
- Password security — handled entirely by Firebase Auth, raw passwords never touched by app code.
- PCI-DSS avoidance — using Apple/Google IAP and a reputable processor for future cash prizes means raw card numbers are never stored, keeping mostly out of PCI-DSS scope.

**Needs deliberate action:**
- **Firestore/Realtime Database security rules audit** — sensitive fields (rating, wins/losses, points balance) must NOT be directly client-writable, or a modified/hacked client could fake wins or grant itself points. Route those specific writes through Cloud Functions (server-side logic) instead of direct client writes.
  - **Progress**: the `matches/{matchId}` collection was closed off during the matchmaking work — it went from "either participant may create" to `allow write: if false`, with creation and completion both moving into Cloud Functions. That mattered because declaring a match finished is the entry point to the voting pipeline and, for ranked, to real Elo changes. The Realtime Database queue introduced at the same time is denied to clients entirely at its root. See the Matchmaking Queue Architecture status note.
- **Firebase App Check** — verifies requests actually come from the real app, not a bot/script hitting the backend directly. Worth enabling given growth goals will make the app a bigger target over time.
- **Secrets management** — API keys (Agora, moderation APIs, etc.) go in environment config, never hardcoded or committed to the repo.
- **UK GDPR check** — since launch geography explicitly includes English-speaking countries including the UK, UK GDPR (distinct from but similar to EU GDPR) likely applies alongside CCPA — needs a specific check during the privacy policy pass. **DECIDED**: one single ToS/Privacy Policy document covering all launch regions (not separate region-specific versions) — must incorporate both CCPA and UK GDPR requirements in the single document rather than maintaining multiple versions.
- **FLAGGED FOR LATER REVIEW, not yet done**: developer wants confirmation that manually setting Cloud Run's "Allow public access" (needed for essentially every callable Cloud Function deployed this build - castVote, debugFinalizeMatch, generateTournamentBracket, debugAdvanceTournamentRound, debugCreateTournament, moderatePhoto, moderateMatchFrame, generateAgoraToken, and likely every future one) doesn't introduce a security hole. Working understanding, worth a real second look rather than taking at face value: this setting only controls the Cloud Run/IAM layer (whether Google Cloud rejects a request before it ever reaches the function), NOT application-level authorization - every one of these functions independently checks `request.auth` (Firebase's own ID-token verification) and throws `unauthenticated` if it's missing, which is the actual gate. This "allUsers can invoke, but the function itself still demands a valid Firebase Auth token" pattern is the standard, expected configuration for Firebase callable functions - `firebase deploy` is supposed to set this binding automatically, and the manual fix has only been needed because that automatic step has been silently failing in this environment.
- **RESOLVED**: the narrower, separately-flagged risk above (`debugFinalizeMatch`, `generateTournamentBracket`, `debugAdvanceTournamentRound`, `debugCreateTournament` only checked "is someone signed in," not "is this admin") is now fixed. `users/{uid}` gained an `isAdmin` boolean field (defaults to `false` at signup, protected by `firestore.rules` exactly like `accountStatus` - client can create it only as `false`, can never change it afterward, so flipping it to `true` requires a manual Firebase console edit, consistent with the "admin uses the console" pattern used throughout this doc). A shared `requireAdmin(auth)` helper in `functions/index.js` checks the caller's own `isAdmin` field and throws `permission-denied` otherwise; all four functions above now call it before doing anything else. Verified live both directions: a non-admin test account got `PERMISSION_DENIED`/"Admin only.", and the same account succeeded once `isAdmin: true` was set by hand via the console.

## Service Status & Reliability — DECIDED, and BUILT
- Original decision: if Agora/Firebase experiences an outage, show an in-app notice rather than letting the app silently fail and appear broken. As simple as a status check + banner; no public status page needed for V1.
- **BUILT**: `ServiceStatusBanner` (`lib/widgets/service_status_banner.dart`), driven by a hand-edited `config/serviceStatus` document — the same console-is-the-admin-UI pattern used for profile approval, report review and tournament creation.
  - **WHY IT MATTERS MORE THAN IT LOOKS.** The app has two hard third-party dependencies, and when either is down the app does not *report* an outage, it just fails: matchmaking finds nobody, a match will not connect, the feed is empty. To a tester that is indistinguishable from a broken app, and the rational response to a broken app is to stop opening it. One line saying "we know, it is us" is the difference between a bad evening and a lost user — and in a private beta with a handful of friends, each one is a meaningful fraction of the whole userbase. It doubles as the app's **only broadcast channel** ("no Sixes and Sevens tonight"), which otherwise means texting people individually.
  - **Placed above the bottom-nav tabs, not on Home.** An outage affects every screen, and someone sitting on the Judge tab watching nothing load is exactly who needs telling. Costs a zero-height widget when there is no notice.
  - **THE REAL FAILURE MODE OF A MANUAL BANNER IS FORGETTING TO SWITCH IT OFF**, and a stale "we are having problems" notice is worse than none: it makes a working app look broken, and it teaches people to ignore the banner, which costs you the one occasion it matters. So a notice **expires on its own** — 24 hours after `updatedAtMs`, or at an explicit `expiresAtMs`. Switching it off is the console edit you might forget; expiring is the one you cannot. **A notice with no timestamp at all is never shown**, since undateable means unexpirable.
  - **Renders nothing whenever anything is ambiguous** — missing, disabled, unreadable, empty message, expired — the same honesty rule as the live online count. A typo in `severity` falls back to `info` rather than suppressing the notice, because the message is the part that matters. An overlong message is truncated rather than pushing the app off a small screen.
  - **Verified on a device against the real config**: an `outage` notice appeared above the tabs and was still there after switching to the Judge tab; backdating `updatedAtMs` by two days made it **disappear live while still marked `active`**, which is the auto-expiry working; switching it off returned Home to normal. Plus **14 Dart tests** covering the parse and expiry rules.
  - `config/serviceStatus` is readable by any signed-in client and writable by nobody, like every other config document.

## Async Matchmaking Revision — DECIDED AND BUILT
**The problem, raised by the developer**: with a small user base spread across timezones, live 1v1 random pairing is close to impossible — two people have to be awake AND in the app in the same minute. This is the single biggest threat to the private beta, since the core loop simply won't fire.

**Developer's original proposal**: pressing matchmaking pairs you with whoever queued most recently (even hours earlier), like a backlogged lobby; both players get a push with the opponent's profile, accept or decline, then agree on a time to battle within the next ~6 hours.

**Critique of that proposal, and what was changed:**
- **Scheduling defers the simultaneity problem rather than removing it.** The battle itself still needs both people live at the same moment. Committing in advance moves the failure mode from "never matched" to "cleared my evening, they didn't show," which is worse for morale. Correspondence formats (chess, Words with Friends) work async because the *gameplay* is async — a roast battle can't be.
- **LIFO ("whoever queued last") is backwards** — it starves the longest-waiting player, who gets skipped forever as fresher entries arrive. Closest-rating-first with longest-waiting as the tiebreak is correct, and is already what `pollMatchmaking` does.
- **Accept/decline on every pairing is a free skip**, which makes the 3/day skip cap meaningless and re-opens opponent cherry-picking.
- **Multi-step flows compound drop-off**: queue → notify → view profile → accept → propose times → confirm → wait hours → both show up. Even at generous per-step completion rates, very few queues would produce an actual battle.

**DECIDED design — three layers:**
1. **Sixes and Sevens is the primary fix** (see the Daily "prime time" notification entry in Core Match Flow). Concentrating demand in time beats matching across time, costs nothing, and needs no new matchmaking mechanics.
2. **Standing challenges — the developer's idea, minus the calendar.** Queue as now; if nothing matches within ~90 seconds you don't fail, you leave a **standing challenge that outlives the app being closed**. Someone queueing hours later matches it instantly. Both players get the push with the opponent's profile, exactly as proposed. Then, instead of negotiating a time: **"X accepted — battle now?"** Both tap ready and the match starts; if either doesn't respond within ~5 minutes the challenge returns to the pool for someone else. This gives the backlogged-lobby feel without anyone opening a calendar. **Scheduling is reserved for tournaments**, where an entry fee and a bracket justify the coordination cost — a casual ranked match doesn't.
3. **Availability stated once, not per match.** A coarse "usually free: evenings / late night" field on the profile, which matchmaking prefers to overlap. No per-pairing time negotiation UI, and no drop-off from one.

**BUILT AND VERIFIED END TO END.** A wait that finds no live opponent now becomes a standing challenge that outlives the app being closed; someone queueing hours later matches it instantly and the challenger is woken by push. Verified against the deployed backend — an entry left 45 minutes earlier, its client long since stopped polling, was paired by a fresh queuer (11 live checks), plus 19 local tests on the rules and 39 on pairing.
- **Three rules stop this feeling worse than an empty queue.** A live opponent ALWAYS outranks a standing one, since a live player can battle in thirty seconds while a sleeper may take minutes or never answer. A challenge expires after roughly an evening, so nobody is paired against someone who has forgotten they queued. And — the one the tests forced out — **a player with no registered device NEVER becomes standing**: being pushed is the entire mechanism, so an unwakeable entry would sit in the pool being matched and never answered, costing everyone who took it up a five-minute wait for nothing. A pool of ghosts is worse than an empty pool, because the app feels *broken* rather than quiet.
- **Unanswered challenges are released** by a two-minute sweep. Without it, one sleeping player quietly removes a *willing* player from the pool: the match sits pending forever and their queue entry stays flagged `matched`, so they cannot be paired with anyone else either. Nobody is forfeited — a forfeit is for accepting and then not turning up, a promise broken rather than one never made — so the absentee keeps their challenge and the player who showed goes straight back to searching, with a push telling them why.
- **Client side**: past 90 seconds the matchmaking screen stops implying you must wait and offers leaving instead ("Your challenge is out there... you can close the app"), with Cancel still surrendering the place. A back gesture **stands down rather than cancelling**, so swiping away no longer destroys the challenge — `findMatch` gained a `standDown` future for exactly this, since its `finally` previously left the queue unconditionally. The returning banner reads "Someone took up your challenge" for standing-origin matches, because "a match is waiting" reads as a bug to someone who queued hours ago and forgot.
- **Two existing tests asserted the OLD behaviour** — that a long wait was pruned and its owner could not pair. That was exactly the problem being fixed, so they now assert the opposite. A deliberate reversal, not a regression.
- **Fixed along the way**: `PreMatchScreen`'s documented 28px overflow. On a short device the Ready button fell off the bottom entirely, stranding someone one tap short of a match with no way to reach it. The panel now scrolls (and its `Spacer` became a `SizedBox`, since a Spacer inside a scroll view has no bounded height to divide).

**Why this was a smaller build than it sounded**: the RTDB queue, the pairing rules (same-tier first, ±1 tier widening every 30s, two-way blocking, repeat-opponent cooldown, closest-rating selection) and the match-found push all already exist. Two things are missing: **queue entries must persist rather than being pruned when the client stops polling**, and **pairing must be discoverable by push hours later** rather than only by an active poll. Note that matched entries are already exempt from stale-entry pruning and `getActiveMatch` + `_ActiveMatchBanner` already handle cold-start recovery, so a good deal of the persistence machinery is in place.

**Guardrails to carry over when building this**: a **declined challenge must cost a skip** (so the existing 3/day cap keeps doing its job), and **accepted-then-no-show must count as a forfeit** — the rule already written for async tournament rounds.

**Interaction worth remembering**: the vote-confidence weighting (see functions/rating.js) means thin early matches move rating proportionally less, so the cold-start period won't bake a garbage ladder in before there's enough volume to judge properly.

## Reachability audit (2026-08-18) — TWO REAL BUGS, one of them serious

A systematic "can a user actually reach this, and does it actually work" sweep, comparing every deployed callable against what the client calls, in both directions. No client called a name that does not exist. Two genuine failures turned up, and neither would ever have logged an error.

- **THE SERIOUS ONE: `finalizeExpiredMatches` has been throwing on EVERY run since it was written.** Its query (`createdAt <= cutoff` + `voteFinalized == false`) needs a composite index on `voteFinalized` + `createdAt` that **was never declared in `firestore.indexes.json`**. The failure is swallowed by the function's own try/catch, so the deploy is green, the schedule fires, and nothing happens. **This is the production path that settles every ranked match** - so in production no match has ever been finalized by the sweep, no rating has ever moved, and no voting window has ever actually closed. Every rating change this project has demonstrated came from `debugFinalizeMatch`, the admin-forced path, which bypasses the query entirely and therefore never touched the bug.
  - **This is the THIRD time a missing composite index has silently disabled a scheduled function here**, after `voteReminders` and the `MODES` export. The pattern is identical every time: a scheduled job, a try/catch, a green deploy, and a job that does nothing. Index added and deployed.
  - **The general lesson, now paid for three times: a scheduled function's query must be RUN against real Firestore before it is trusted.** Neither a unit test nor a successful deploy can see this class of failure.
- **THE LIVE-FORMAT ONE: nothing settled live tournament matches at all.** `finalizeExpiredMatches` only looks at matches older than 24 hours, so a battle played five minutes ago is invisible to it for a day; the per-minute live sweep started tournaments and forfeited rounds but never settled one; and `settleLiveMatch` existed but **the client never called it**. The consequence was not a slow result - no winner would ever be recorded, so `recordTournamentResult` would never fire, so the bracket would never advance and **an event would stall after its first match with the audience watching**.
  - Fixed in both halves: the per-minute sweep now settles finished live matches whose short vote window has closed (the reliable backstop, bounded to the handful of running tournaments), and the vote panel nudges `settleLiveMatch` the moment its countdown hits zero so a watching crowd is not left waiting up to a minute. The server re-checks the window either way, so asking early cannot rush a verdict.
  - **Verified against the deployed backend** (`functions/live/liveSettleChecks.js`): two finished live matches are settled by one sweep, both get real winners from real ballots, a second round appears pairing the two winners with a live-length window, and a repeat sweep settles nothing.
- **A harness lesson worth keeping**: the first run of that check printed "0 passed, 0 failed" and exited zero, because the `finally` block's `process.exit` ran before the outer catch could report the thrown error. A live-check harness that can swallow its own exception is worse than none - it reports success for a run that never happened. It now catches and counts the throw.

## `sendToUsers` took snapshots, and three callers passed uids (2026-08-18)

**The friend-challenge push had never once fired.** `sendToUsers` expected user document snapshots; `friendBattle.js` passed uid strings in both places, so it threw "doc.data is not a function" inside the caller's own try/catch and the notification silently never arrived. The person being challenged could only ever find out by opening the app and noticing the banner - in the feature specifically built because a five-person beta cannot rely on random matchmaking.

- **Found by forcing the new weekly recap to actually send**, rather than by reading the code. The live checks for friend battles asserted the challenge was created and never that the push was delivered, which is exactly the gap that let it through.
- **Fixed at the API rather than at the three call sites.** Three independent callers made the same mistake, which makes it the signature's fault: `sendToUsers` now accepts uids or snapshots and resolves them, and skips malformed recipients rather than letting one bad entry stop a batch.
- **The general shape, again**: a `catch` that logs and continues turns a hard failure into an invisible one. Every notification path in this project is best-effort by design - correctly, since a failed push must never fail a match - but that same choice means nothing will ever tell you the push is broken.

## Full bug scan (2026-08-18) — five axes, and two permanent tools

A deliberate sweep across the classes of failure this project has actually had, rather than a reread of the code. **The headline: after the two bugs fixed earlier the same day, nothing else of that class remains.** Recorded because a clean result is only worth anything if what was checked is written down.

1. **Every scheduled job, executed against real Firestore** — 11 of 11 work. This is the axis that has bitten three times, so it now has a permanent tool: `functions/live/scheduledJobScan.js`.
   - **One false positive, correctly identified rather than reported**: `purgeExpiredRecordings` failed with "bucket name not specified", which was the SCAN's own initialisation missing `storageBucket` - Cloud Functions supplies it automatically from `FIREBASE_CONFIG`. Fixed the harness, re-ran, clean. Worth noting because reporting it as a production bug would have sent the developer chasing nothing.
2. **Every deployed callable probed for a broken Cloud Run binding** — 52 of 52 reachable. Permanent tool: `functions/live/callableHealthScan.js`. It distinguishes a healthy callable's own JSON 401 from Cloud Run's HTML 401 by response **shape**, not status code, because both are 401.
3. **Fields read but never written** — the class that hid `blockedUserIds` and `usernameLower`. Nothing genuine; every hit was a shorthand property, a computed key (`player1Votes`), or a Flutter/Firebase API name.
4. **Client writes against the fields `firestore.rules` protects** — three apparent collisions (`rating`, `rankTitle`, `rankedMatchesPlayed`), all of them the signup CREATE, which the rules explicitly require at exact defaults. No update path touches a protected field.
5. **Client reads against collections the rules deny** — correct throughout. `reports`, `supportRequests` and `banAppeals` are written and never read; the only ballot read is the client's own, which is what unlocks the scoreboard; `challenges` and `usernames` are never touched directly.

**The one real find was operational rather than code**: leftover probe data from live-check scripts that had thrown before their cleanup ran. Three orphan tournaments, six matches and fifteen accounts - and `tournamentNotifications` had picked them up and sent real pushes about a probe event. Cleaned, with a reusable prefix-matched sweep. **A live check that dies mid-run leaves production data behind, and the scheduled jobs will act on it.**


## Visual identity — "House Lights Down" (2026-08-24)

**THEME DECIDED (2026-08-26): CARD is the base; NEON is preserved as the
earmarked unlockable prestige skin.** After building a swappable theme
system (10 explorations, then narrowed to two finalists on the emulator),
the developer chose **Card** — the collectible-card look (a framed panel
around the rank + a solid gauge). Reasoning: retention is the harder
problem for a competitive app, and the card doubles as a shareable "player
card" trophy and the natural home for an earned skin. **REFINED
(2026-08-28): the base Card now wears the "Aurora" look** — the developer
explored two extra variants of each finalist (Card→Aurora/Sapphire,
Neon→Solid/Synthwave) on the emulator and picked **Aurora** as the base:
a brighter holographic **cyan** accent, a cooler glassier slate surface,
rounder corners, and a **mint→cyan** gauge (softer than the original teal
foil + violet→teal gauge, which is in git history). The exploration
variants were removed after the pick; only `card` (Aurora) and `neon`
remain in `kThemeIds`.
**Neon** (glowing title, segmented power bar, glowing button) is NOT
discarded - it is kept in `app_theme.dart` and earmarked as the **future
unlockable prestige skin** (a strong "GOAT edition" candidate). **Its purple
was refined (2026-08-28): the developer compared five purple shades and
chose "Indigo"** - a cooler, blue-leaning periwinkle-violet on a blue-black
night, with a mono-purple segmented bar (replacing the original violet +
lime two-tone, in git history). This
converges neatly with the earned-skins decision: Card = base everyone gets,
Neon = a skin you unlock. The dev palette toggle stays for now because the
developer may switch the base to Neon later. `kThemeIds = ['card','neon']`;
the other 8 builders remain and can be restored by adding an id.

**EARNED-SKIN SYSTEM — BUILT AND VERIFIED ON DEVICE (2026-08-26).** The
proof-of-concept for unlockable prestige skins is live: an **Appearance
screen** (`lib/screens/settings/appearance_screen.dart`, reached from
Profile) lists each skin previewed in its OWN colours, with Card as the
always-available base and Neon locked behind "Reach GOAT". Two user-doc
fields drive it, both plain client writes (a skin is pure presentation, so a
hacked skin harms nobody - no server guard needed): **`equippedSkin`** (the
active skin, restored at launch so it follows the account across devices)
and **`unlockedSkins`** (what's been earned - Neon is added the moment
`rankTitle == 'GOAT'` is seen, so it stays unlocked even after dropping out
of the top five: earned and KEPT, like the XP titles). The theme is restored
in `_AccountStatusGate` (which already streams the user doc) via a
post-frame callback, applied ONCE per account load so an in-session change
isn't clobbered by a later snapshot. **Verified end-to-end on a device**:
Neon shows locked; setting the account to GOAT unlocks it LIVE; equipping
turns the whole app Neon instantly; and a full force-stop + relaunch comes
back in Neon from the persisted field. **KNOWN follow-ups**: the auto-unlock
is a fire-and-forget Firestore write from inside the stream builder (guarded
idempotent, fine for a POC, worth moving out later); the dev palette toggle
on Home still exists and is now superseded by this screen (gate behind
AdminOnly or remove); the real unlock grant could later move server-side
into `syncGoatTier` for tamper-resistance, though cosmetics don't strictly
need it. NEXT: take Card to full polish across every screen (feed cards,
vote screen, the collectible-card language).

## Flippable player card on Home — DECIDED AND BUILT (2026-09-01), then RETIRED (2026-09-14)

**SUPERSEDED by the Home overhaul (2026-09-14): the tap-to-flip card was
REPLACED by the horizontal Player Status card (see "Home screen overhaul"
below).** The developer chose this directly when asked, to match the overhaul
reference. `_FlipRankCard` and `_RankCardBack` were deleted from
`home_screen.dart`; the trophy-back stats (record, win rate, career points)
are gone from Home for now (still on the profile FormCard / My Battles). The
flip metaphor and the guardrail below (never flip OTHER people's cards to
reveal private stats) are kept on record in case a collectible card returns.
Original decision follows.

The Home rank card is now a **tap-to-flip collectible player card**: tap it
and it rotates around its vertical axis to a **trophy back** showing the
username, the earned title, and the three stats worth screenshotting -
**record, win rate, career points**. Tap again to flip back. This is the
payoff of choosing the Card look in the first place (a shareable "player
card" trophy), so the flip makes the metaphor real rather than decorative.
- **Built** in `lib/screens/home/home_screen.dart`: `_FlipRankCard` (a
  `Transform`/`rotateY` flip with both faces kept mounted in a Stack sized to
  the front, so the layout never jumps mid-flip - the swap happens at 90°
  when the card is edge-on and invisible) and `_RankCardBack` (the trophy
  face, matching the LaughMeter's framed panel so it reads as the same card
  turned over). A quiet flip icon sits in the front card's top-right corner
  as the affordance; a `FittedBox(scaleDown)` guards the back against overflow
  since the front's height varies with the rank title and gauge state.
- **Only the framed skins get the flip** (`context.palette.signature ==
  'frame'`, which the Comedy Night base is); plainer skins show the meter as
  before. Verified on a device: tap flips to the trophy back, tap flips back,
  no overflow.
- **DELIBERATELY YOUR OWN CARD ONLY.** The developer asked whether other
  people's cards should flip the same way to reveal their bio/stats. They
  should NOT, at least not to reveal the same things: opponent rank/rating is
  hidden pre-match by design (anti-sandbagging), and the player directory
  deliberately exposes only name/face/rank - NOT hometown/profession/interests
  /ammo - for harassment/privacy reasons. So for OTHERS, a card back should be
  a **public trophy view** (username, record, and title/rank where it is
  already shown), never the private profile - the one exception being the
  **pre-match bio reveal**, where showing their "ammo" side is the whole
  point and is consented. Not built for other people's cards; this is the
  guardrail for whenever it is.

## Brand + Home restructure (2026-08-31) — DECIDED AND BUILT

A batch of the developer's decisions, mostly built and verified on device.

**BASE BRAND IS NOW "COMEDY NIGHT," NOT AURORA/CARD.** After a five-way
brand-theme exploration (a temporary dev-only Theme Preview menu on Home,
`kBrandPreviewIds` in `app_theme.dart`), the developer chose the **Comedy
Night** direction as the everyday base: neutral charcoal, a **toned-down
crimson / hot-pink** primary CTA (the developer's tweak - moved off coral
toward hot-pink but not neon: `#EA4C6D`), purple secondary, gold reward.
`live` stays a TRUE red (`#FF3B47`) so "live/hot" and "primary action" read
as two distinct signals rather than one. `kBaseSkin = 'comedyNight'` in
`app.dart`; `kThemeIds = ['comedyNight','neon']`.
- **The other explorations are SAVED, not deleted** (developer's call -
  "maybe we will use in the future"): Card/Aurora, Electric Violet, Comedy
  Club, and The Spotlight all remain as builders in `app_theme.dart`, still
  reachable from the dev preview menu (`kBrandPreviewIds`). A legacy account
  that had `equippedSkin: 'card'` now falls back to the base, because
  `kEquippableSkins = {comedyNight, neon}` and anything else degrades to the
  base rather than rendering a retired skin.
- **Neon stays the earned GOAT prestige unlock**, unchanged.
- **Semantic colour tokens added to `AppPalette`**: `live` / `reward` /
  `currency` / `winner`, so colours have JOBS rather than one hue smeared
  everywhere. The Home wallet bar (`currency`) and the event banner's live
  fire icon (`live`) and 2x bolt (`reward`) now read from tokens.

**NIGHTLIFE IS THE AUTOMATIC SIXES AND SEVENS SKIN — "the lights change at
6."** During the window the WHOLE app switches to the Premium Nightlife
look (navy-black, violet, champagne gold) for **everyone including
spectators**, then reverts at 7. This is the developer's idea and it turns
the one theme that was wrong as a permanent base (too Twitch/Discord as an
everyday identity) into a perfect *event* signal - the app visibly becomes
"the show" during prime time, reinforcing the ritual/scarcity the window is
built on.
- **It overrides EVERY skin, including an equipped prestige skin** - the
  developer was explicit that everyone sees the same shift, so it is not a
  per-user setting and the earned skin is only your *everyday* base.
- **Built** as `kWindowSkin = 'nightlife'` plus `kEquippedSkin` (the user's
  chosen skin) and `kWindowLive` notifiers, with `kActiveTheme` DERIVED:
  `windowLive ? kWindowSkin : kEquippedSkin` (`wireActiveTheme()` in
  `app.dart`). `WindowSkinController` (`lib/widgets/window_skin_controller.dart`),
  mounted high in the signed-in tree, streams `config/eventWindow` and ticks
  every 30s to keep `kWindowLive` current - the window is a wall-clock event
  so a purely event-driven check would miss the 6pm boundary for someone on
  an idle screen. A disabled/unreadable config never repaints the app.
  **VERIFIED LIVE ON DEVICE**: temporarily forcing `config/eventWindow` open
  (start 0, end 24) flipped the RUNNING app to Nightlife with no rebuild -
  violet CTA, violet->magenta gauge, champagne-gold wallet, "Sixes and
  Sevens is LIVE" banner - and restoring the real 18-19 hours reverted it to
  Comedy Night within seconds, all driven by the config stream.

**"TALENT" — DECIDED (verbiage, NOT a rank).** The developer wants the
performing users to feel special, referred to as "Talent" the way the film
industry calls actors "the Talent." It is a **role/showbiz flavour word,
never a ladder rung** (that would break the one-status-ladder rule). Use it
in the *performance* surfaces where the showbiz framing lands - "Tonight's
Talent" (tournament lineup / spectator view), how the app addresses a
performer, and the gifting/support copy ("support the Talent") - not
everywhere the plumbing says "battler." NOT yet threaded into copy.

**SIXES AND SEVENS IS THE DAILY TOURNAMENT — DECIDED, supersedes the
"weekends only" live-tournament timing.** The nightly window becomes the
daily tournament slot: putting the tournament where the crowd already is
(peak concurrency) is exactly right, and it collapses two appointments into
one (the developer's "not too many modes" instinct). **The tournament is the
HEADLINE act, but one-off ranked stays available** - the developer's Q&A
answer: "encourage everyone to join the tournament first and foremost, but
allow people to find a ranked match if they want to, and make that less
stressed in the design so people don't click on it." So the tournament
becomes the prominent primary CTA on Home and **"Find Opponent" drops to a
quiet secondary** - NOT YET BUILT, because there is no tournament CTA on
Home yet and demoting the only battle button would leave Home with no
prominent action. It happens in the tournament-at-window build. Occasional
BIGGER special events (real cash) can still be scheduled on top later.
- **Prizes: optional, developer's choice, none required at first.** Points
  or coins prizes are legally clean today (skill contest, no cash regime);
  cash ($1000 etc.) is the future switch that turns on the
  geofencing/tax/processor machinery already documented. A daily FREE
  tournament with a points prize (or no prize) is the shippable v1.
- **PRIZE IDEA (developer's, worth keeping): the "best man" fly-out.** Find
  a real-world roast-battle event, guarantee a top player a spot in the
  physical battle, and **fly them out + hotel** - like sending our champion
  to represent the app. Builds real loyalty to the app that made them. A
  standout non-cash prize that doubles as marketing (a comedian the app sent
  to a real stage is a story and a clip).
- **MORE PRIZE / REWARD IDEAS (developer, 2026-09-15) - capture only, NOT
  decided or costed:** a concert ticket, a Comedy Store ticket, a flight to
  LA, and a PS5. These are the same "standout physical/experiential prize"
  vein as the best-man fly-out - aspirational, story-worthy, and legally
  clean while tournaments stay skill-contests (a fixed non-cash prize is not
  the sweepstakes/1099/geofencing regime that cash triggers). The LA flight
  and Comedy Store ticket also double as marketing (send our champion to the
  real comedy world) and pair naturally with the fly-out idea. **All prize/
  reward economics here are PROVISIONAL - the developer intends to review the
  whole rewards/monetization/XP model with an advisor before finalizing, so
  treat these as a candidate list to price and choose from later, not a
  commitment.**
- **This whole path depends on the live-tournament + spectator plumbing,
  which has NEVER run with real people on real devices** - built and tested
  against the backend, not battle-tested live. Do a controlled dry run
  (developer + a couple of beta friends) before it is the nightly headline.

**TOURNAMENT MECHANICS - ANSWERED (2026-08-31):**
- **NO bracket size cap** (any entrant count). When byes are needed (count
  not a power of two), the **highest-Elo player(s) get the bye(s)**; ties
  broken deterministically ("just pick one"). **BUILT**: `buildFirstRound`
  in `functions/tournament.js` now takes `[{id, rating}]` and seeds byes by
  rating (remaining players still paired RANDOMLY); a `ratingsFor` helper
  fetches Elo for both the async (`generateBracket`) and live
  (`sweepLiveTournaments` start) paths, missing users falling back to 1200.
  Deployed. 6 tests in `test/bracketByes.test.js`; bare-string entrants
  still build a valid bracket (back-compat, rating 0), and the existing
  tournament suites (12+20+17) stay green.
- **Auto-created daily** (developer: "automatically").
- **Prize v1: points prize or none** to start (subs get little from a points
  prize, accepted); cash is the future switch.
- **Dry run FIRST**, and for the first few beta nights a looser "start when
  enough are here" grace rather than the hard 6:15 cutoff.
- **Ranked ready-up is DELIBERATE - BUILT.** Readying up ends the reveal
  early and forgoes the rest of the intro-study time, so a confirmation
  dialog ("The battle starts the moment you are both ready... you will not
  get more time to watch their intro") now stands between the "I'm Ready"
  button and starting - it must be hard to skip your prep by accident
  (`_confirmReady` in `bio_reveal_screen.dart`).
- **Intro-video gate: friends EXEMPT** (friend battles do not go through
  `enterQueue`, so already exempt); **tournaments REQUIRE it** - add the gate
  at tournament join/check-in during the tournament build (NOT yet wired).
- **"Best man" fly-out prize = FUTURE to-do only**, do not build now (recorded
  above under prize ideas).

**DAILY AUTO-TOURNAMENT - BACKEND BUILT + DEPLOYED (2026-08-31).**
`functions/dailyTournament.js` auto-creates tonight's LIVE tournament ahead
of the window so check-in opens at 6:00 and the bracket kicks off at 6:15.
- **`createDailyTournament`** (scheduled every 15 min) polls rather than
  using a 6pm cron, because the window hours live in Firestore and are
  provisional - a fixed cron would keep firing at the old hour after a
  retune. Idempotent via a Pacific-day marker (`stats/dailyTournament`,
  claimed in a transaction before creating), so the extra polls are no-ops.
- **`dailyTournamentPlan(nowMs, config)` is PURE and unit-tested** (8 tests
  in `test/dailyTournament.test.js`, incl. the PST/PDT boundary): it computes
  `startsAtMs` = 6:15pm Pacific of tonight's window day, only creates within
  ~3h before check-in and before kickoff. Uses new shared helpers
  `pacificOffsetMs` / `pacificWallClockToUtcMs` in `eventWindow.js` (ICU
  longOffset, two-pass like the Dart client) so the wall-clock->UTC maths has
  one definition.
- **The created tournament**: `format:"live"`, `status:"open"`, `startsAtMs`,
  `minEntrants: 2` (the FIRST-NIGHTS GRACE - runs as soon as ~2 are checked
  in rather than demanding a full field; raise once there is volume),
  `prizeType:"points"`, `prizeValue:0` (developer sets per night; 0 = no
  prize), `createdBy:"auto"`, `eventDayKey`, and `createdAt` (so it is
  visible in the client tournament list, which orders by it).
- **Reuses the existing live-tournament machinery unchanged**: check-in
  (`checkInToTournament`), the 6:15 bracket build with **Elo-bye seeding**
  (already done), the per-minute `advanceLiveTournaments` sweep, live voting,
  spectating. Nothing new there.
- **INTRO-VIDEO GATE ADDED AT CHECK-IN** (`checkInToTournament`): no approved
  intro -> refused. Check-in is where it belongs because the bracket is built
  from who checked in. Friends stay exempt.
- **VERIFIED**: 8 local plan tests + `ensureDailyTournament` run against real
  Firestore off-window (returns `{created:false, reason:"too-early"}`, reads
  config, no throw - the scheduled-job-throws bug class checked). Added to
  `live/scheduledJobScan.js`'s coverage list.
- **HOME TOURNAMENT HEADLINE - BUILT + device-verified.** The Sixes and
  Sevens banner is now the Home HEADLINE (moved above the battle buttons),
  reworded "The nightly tournament - win prestige & prizes" (reward-gold
  tagline) and made tappable straight to the tournament list where check-in
  lives. "Find Opponent" is DEMOTED to a quiet OUTLINED secondary labelled
  "Find a one-on-one now" below it (the developer's "make ranked less
  stressed so people don't click on it"); Practice stays quieter still.
  Verified on device: banner leads, one-on-one is secondary, and the banner
  taps through to Tournaments ("No tournaments yet" OFF the 3-6:15pm
  auto-create window, a real tournament with check-in during it).
- **COPY POLISH DONE:** the battle button under the tournament headline is a
  solid **"Find Opponent"** FilledButton (brand pink) - after iterating: the
  plain outlined version was too dark, the soft-tonal "Battle one-on-one" was
  still too unnoticeable, so it landed on a solid noticeable button labelled
  "Find Opponent". The tournament CARD above stays the headline by position +
  size + gold tagline; this is the clear "battle now" action below it. The tutorial closing
  line now calls Sixes and Sevens "the nightly tournament ... where the
  prizes and prestige are". The daily push copy (`eventWindowPush.js`) frames
  it as the tournament ("The nightly tournament is on/starting...", "The
  tournament closes soon...") - deployed, 29 push tests still green. The
  empty-tournaments state points at the Home countdown + "I'm in tonight"
  instead of a bare "No tournaments yet".
- **STILL TO DO:** the full live flow (create -> check-in -> bracket ->
  battle with the 30s warmup -> live vote -> advance) has NEVER run with real
  people - do the dry run before it is the nightly headline.

**HOME DECLUTTERED (developer's call - "why do we need these things?").**
`FilledButton` label **"Find Ranked Match" -> "Find Opponent"** (warmer,
person-first; "ranked" is de-emphasised now the unlock gate is gone and
rating is hidden). Removed from Home: the **"Unranked, and never recorded"**
subtitle under Practice ("pointless and ugly"), **"Warm up solo"** (its real
job is the empty-queue moment, where the matchmaking screen still offers
"Warm up solo instead" - the feature is untouched), and **"Find a Player"**
(the searchable directory duplicates "Battle a friend" at beta scale, and
browsing a directory of a few people is pointless; `PlayerSearchScreen`
stays in the codebase for when the directory is a real subscriber feature).
Home's battle actions are now just: **Find Opponent -> Practice instead ->
Battle a friend -> Tournaments.** The **"I'm in tonight"** pre-commit box was
tinted with the `reward` (gold) token + a star icon to make the window a
captivating hook, distinct from the one true primary accent.

**THE DEV THEME-PREVIEW MENU IS REMOVED** (the palette icon on Home) now
that the lineup is decided. The real skin selector stays: Profile ->
Appearance, offering Comedy Night (base) + Neon (GOAT-locked prestige). The
saved brand explorations are `kSavedBrandThemes` in `app_theme.dart` -
retained builders, no longer surfaced anywhere.

**"TALENT" - FIRST THREADING DONE.** The live spectator lineup header
(`WatchLiveList`) now reads **"Tonight's Talent"** - the strongest showbiz
spot, since it is literally who is performing live. More surfaces to come
(addressing a performer, the gifting/support copy once gifting is built).
The live "on air" dot there now uses the `live` token, and the live vote
panel's winner line uses the `winner` (green) token - part of giving colours
jobs rather than one hue everywhere.

## Pre-match redesign: mandatory intro video + warmup round (2026-08-31)

A redesign of the pre-match ammo/warm-up flow, driven by cost and safety.
The long version of the reasoning: a live 5-minute stranger video chat was
considered (great for comedy authenticity) and **rejected** on two grounds -
Agora bills per participant-minute, so a 5-min 2-person video chat is ~10
billable minutes (roughly tripling per-match cost), and a private unrecorded
1:1 stranger video channel is the exact Omegle-style exposure risk this
project treats as its core legal exposure. Both problems are solved by
splitting the flow into a **pre-recorded intro** (ammo) and a **short live
warmup inside the battle channel** (energy).

**MANDATORY 60-SECOND INTRO VIDEO - BUILT AND VERIFIED ON DEVICE.** Every
battler records a 60s "tell me about yourself"; the opponent watches it
(rewatchable, on a loop, sound on) during the pre-match reveal to build ammo.
- **Cheap and safe by design.** A stored file joins NO Agora channel (no
  per-minute billing, just storage/bandwidth - same trick as the tutorial's
  local preview) and is screened frame-by-frame **at upload, before anyone
  sees it** - far more reliable than sampling a live feed and hoping to catch
  a flash between samples. This is the whole reason a recorded intro beats a
  live chat.
- **Pipeline:** client records via `image_picker`'s `pickVideo(camera,
  maxDuration: 60s)` (already a dependency, no new toolchain risk) -> uploads
  to `profile_videos/{uid}/` (new `storage.rules` block, own-folder write,
  100MB cap, video content-type) -> `moderateIntroVideo` callable
  (`functions/index.js`, 1GiB/120s) downloads it, samples frames with ffmpeg
  (`fps=1/10:round=up` - round=up guarantees at least one frame so a SHORT
  clip is not wrongly reported unreadable, a real bug caught on device with a
  4s test clip that produced zero frames) and runs each through the SAME
  SafeSearch used for photos; the FIRST bad frame rejects the whole video.
  `profile.introVideoUrl` is written only on approval, so its presence IS the
  approved flag (same pattern as `photoUrls`).
- **MANDATORY gate in `enterQueue`**: no approved intro -> refused with
  "Record your intro video before you battle." This **reverses the beta's
  photos/approval-deferred stance for the video specifically** (developer's
  explicit call) and **blocks every existing account until it records one** -
  intended. Friend-battle and tournament-start paths still need the same gate
  added (TODO).
- **Client:** `IntroVideoCard` (`lib/screens/profile/intro_video_card.dart`)
  on the profile - Required badge, record/re-record, upload+moderate, preview
  via the new reusable `LoopingVideo` widget (`lib/widgets/looping_video.dart`,
  built on `video_player`). `bio_reveal_screen` now leads with the opponent's
  intro (sound on) above the text fields. **Verified end-to-end on the
  emulator**: recorded through the system camera, uploaded, moderated
  (approved), stored, and the looping preview rendered.

**30-SECOND WARMUP ROUND - BUILT (analyze-clean + tests; NOT yet 2-device
verified).** The live warm-up the intro video can't give: the first beat of
the battle sequence (both players connected) is a ~30s "Warmup Round" with
**both mics open** (unlike the turns, where one is muted) - open banter /
staredown, then straight into round 1. **Cheap** because it reuses the
battle channel already joined (~1 extra participant-minute, ~$0.004).
**RECORDED and shown to spectators** (developer's call) - pre-fight tension
is good content, both players already consented to the battle recording, and
it runs the same nudity moderation.
- **Implementation:** a new `_Phase.warmup` in `MatchScreen`'s state machine,
  emitted by the host as the first beat of `_runHostSequence` (before the
  turn loop) and synced to the guest over the existing data-stream messaging.
  Mic handling opens BOTH mics for the warmup (`muteLocalAudio(false)`),
  unlike the countdown (both muted) and turns (only the active player). The
  overlay is a NON-blocking top banner ("Warmup Round · Ns · both mics are
  open"), deliberately not the countdown's full-screen blackout, since both
  players are live on camera for the staredown.
- **`warmupSeconds` is live config** in `config/matchSettings` (default 30,
  bounds 0-120; 0 disables it), resolved server-side and stamped on the
  match exactly like the other timings, so both players run the same clock.
  Added to `functions/matchSettings.js` DEFAULTS/LIMITS and the client
  `MatchSettings`. Deployed to the match-creating callables (pollMatchmaking,
  respondToChallenge, startTournamentMatch).
- **Spectators** see the raw warmup video (the banter/staredown) via the
  existing live-viewer flow; the "Warmup Round" banner itself is a
  player-only UI cue (a spectator-side indicator could be added later).
- This deliberately differs from the earlier "private, not recorded"
  instinct, which was for the ammo-digging chat the intro video now replaces;
  the warmup is about energy, not digging.
- **STILL TO VERIFY at the dry run:** the warmup actually rendering on both
  devices, both mics genuinely open during it, and the recording/spectator
  capture including it.

**The unified pre-match flow this produces:**
- **Ranked (Find Opponent):** paired -> watch opponent's intro video + card,
  up to 5 min or until both ready up -> 30s warmup (both mics) -> battle.
- **Tournament (Sixes and Sevens):** join 6:00-6:15 -> bracket forms at 6:15
  -> each round: see intro + card -> 30s warmup -> battle. Auto-created
  daily. Late joiners miss the bracket but can still play ranked. Mechanics
  (join window, bracket size cap, prizes) still being finalised.

## Type + Home tweaks (2026-08-31, later)

- **DISPLAY FONT CHANGED TO FRAUNCES** (elegant high-contrast serif), on the
  developer's ask for "a more professional / elegant font". Bundled as
  `assets/fonts/Fraunces-Variable.ttf` (OFL, fetched from Google Fonts'
  repo) + a pubspec `Fraunces` family - NOT via `google_fonts`, keeping the
  no-runtime-download / no-fragile-dependency rule. It is the DISPLAY face
  only (rank title, headlines, app bar, and - because the button themes use
  `disp()` - button labels); body stays Inter. Optical sizing is wired
  properly: `FontVariation('opsz', size)` scales opsz with the point size in
  both `displayStyle` and the `_build` `disp()` helper (Archivo has no opsz
  axis and ignores it harmlessly). Applied to **Comedy Night only** so far
  (the base skin); Neon/others still use Archivo - unify later if the
  serif is kept. displayWeight dropped 760->600 (a serif wants less weight
  than the wide Archivo). NOTE: buttons render in the serif too since they
  use the display face; switch the button `textStyle` to `bodyFont` if a
  cleaner sans button is wanted (the developer likes the serif buttons).
  **UNIFIED across ALL 15 skin builders** (2026-08-31): the developer loved
  it, so every builder now uses `display: 'Fraunces', displayWeight: 600,
  displayWidth: 100` (Fraunces has no width axis; the old per-skin condensed/
  wide Archivo distinctions are gone). Trailing `// condensed` etc. comments
  on a few builders are now stale but harmless.
- **PRIMARY CTA relabelled "Roast Someone Now"** (was "Find Ranked Match" ->
  "Find Opponent" -> this). "Find" read like browsing a list; this says what
  the tap does (go roast a stranger), puts the app's identity on its main
  button, and the "Now" gives it a dare-like urgency. Chosen from a shortlist
  (Battle Now / Enter the Roast / Roast Someone / ...) - the developer landed
  on adding "Now" to "Roast Someone".
- **HOME "Practice" restyled + regrouped.** It was a plain text "Practice
  instead" tucked under the primary Find Opponent button and looked orphaned.
  Now it is an OutlinedButton.icon (dumbbell) sitting in the group WITH
  "Battle a friend" and "Rules" below the divider, relabelled just "Practice".
  Find Opponent is the sole prominent battle button above the divider; the
  three outlined options form a consistent group below it.
- **HOME: XP/points bar moved above the fold.** The tournament headline card
  had pushed the daily quests + points/clip bar below the fold. The quests +
  `_PointsBalanceForUser` now sit directly under the tournament banner,
  ABOVE the Find Opponent / Practice buttons, so the "XP bar" is visible
  without scrolling.
- **"Tournaments" button REMOVED from Home** (redundant - Sixes and Sevens IS
  the tournament, and its banner already taps to the tournament list). In its
  place, a **"Rules" button** -> new `RulesScreen`
  (`lib/screens/info/rules_screen.dart`), a friendly non-legal "how to play"
  list: the battle format, how you win (crowd vote), the intro video, Sixes
  and Sevens, what flies / what doesn't (comedy yes, hate/harassment/explicit
  no), and recording/clips. Device-verified.

## Tab polish sweep (2026-08-31, later) + Hall of Fame flag

Audited the non-Home bottom-nav tabs on device. The global font/colour
changes already carry to every tab (theme-level), so they are consistent;
what needed work was per-screen:
- **Judge empty state** upgraded from a bare line of grey text to an icon
  (gavel) + serif title "Nothing to judge right now" + motivating copy
  ("judging earns you points ... most show up during Sixes and Sevens").
- **"My battles" -> "My Battles"** (title-case, matches the nav label).

**HALL OF FAME TAB REMOVED (developer's call) - honours the dropped
decision.** The Ranks screen is now a single list; the "Hall of Fame" tab
and the `HallOfFameTab` widget (`hall_of_fame_tab.dart`, deleted) are gone.
**ORPHANED BACKEND, still to clean up: the `rebuildHallOfFame` scheduled job
(functions) still runs and writes a `hallOfFame` doc nothing reads** - it
should be removed from `index.js` + `scheduledJobScan.js` and un-deployed,
but that is a backend deploy left for a follow-up.

**RANKS BOARD polish (2026-08-31):**
- Rows are now DENSE single lines (position/marker · name · W-L on the
  trailing edge, `dense` + `visualDensity(-3)` + `minVerticalPadding: 4`),
  so ~26 fit without scrolling (was ~5 oversized rows). "At least the top
  25 visible" is the target.
- The GOAT marker is now a 🐐 emoji (was 🔥), shown on the top FIVE by
  position (the board is Elo-ordered, so its top five ARE the GOAT slots -
  CLAUDE.md's own note). The viewer's own row always shows their position
  number instead of the 🐐 so they can find themselves. (Considered gating
  the badge on the actual GOAT title/XP-eligibility, but that left the top
  five unbadged for low-XP test accounts and contradicted the "top five =
  GOATs" board framing - reverted to position-based.)
- Titles are deliberately NOT shown on rows (asked): the board ranks by
  hidden Elo/position, and a #3 with a lower XP title than a #5 would look
  broken. Titles are the earned identity on Home/Profile; the board is the
  competition.

**MY BATTLES polish:** the 0-vote tally bar is now a single NEUTRAL track
(was a 50/50 pink/purple split that read like a real tied result);
`LiveTally` gained a `compact` mode (drops its inner Card, smaller numbers)
used here so more battles fit per page; title fixed to "My Battles".

**RANKS shows EVERYONE'S position number** (asked): every row carries its
position, and the top five - the GOAT slots - additionally show the 🐐, so
they read "1 🐐", "2 🐐", ... through "5 🐐"; everyone below is just their
number. (Earlier iterations badged only the top five with a bare 🐐, then
showed the number only on the self row - the developer wanted the number on
all rows.)

**EMPTY STATES STANDARDISED** (developer's call): a reusable `EmptyState`
widget (`lib/widgets/empty_state.dart`) - icon + serif title + one line of
orienting/motivating copy - now used everywhere a screen has "nothing here
yet", replacing bare centered sentences: the Judge feed, the vote queue, My
Battles, the leaderboard, blocked players, and the tournament list all use
it. The rule going forward: never a bare sentence floating in a black screen.

**SETTINGS SCREENS AUDITED (2026-08-31), all consistent, no changes needed:**
Notification settings (clear per-category toggles + a good "don't block us in
phone settings" footer), the Home help menu (How a battle works / Support &
feedback), and the Appearance skin selector all inherit the serif/theme and
read well. The deeper flow screens (the vote screen, the live match screen,
tournament detail/lobby) need live data / two devices / the window to render,
so they are left for the controlled dry run.

## Contradiction sweep resolutions (2026-08-31)

A logic/rules/mechanics audit after the "window = tournament" pivot surfaced
seven tensions; the developer ruled on each. What changed:

- **GOAT flame is title-driven again, NOT position-driven.** The Ranks board
  marks the 🐐 only on accounts whose authoritative `rankTitle == 'GOAT'`
  (top-five Elo AND career-XP eligible), not merely whoever sits in the top
  five rows. So a top-five player who is not yet a GOAT shows their position
  number and no flame - "if they aren't GOATs they don't get the goat." This
  reverses the brief position-based marker and makes the board and the
  profile title always agree on who a GOAT is. GOAT stays top-five Elo gated
  by XP; the board still shows every player's position number. Accepted cost:
  with the placeholder 5000-XP gate, no current account holds the title, so
  no flame shows yet - intended.
- **Practice is EXEMPT from the mandatory intro video; ranked and tournament
  never are.** The intro-video gate in `enterQueue` now skips `exhibition`
  mode - a low-stakes warm-up should not require a 60-second recording, and a
  brand-new player should be able to practise first and record their intro
  when they are ready to battle for real. Friend battles were already exempt
  (they never call `enterQueue`).
- **Practice-vs-a-stranger is COLLAPSED into solo practice.** The
  `exhibition` matchmaking button is gone from Home (less is better; funnel to
  the tournament and Roast Someone Now). Solo practice still lives where it is
  wanted - the matchmaking screen's "Warm up solo instead" for the
  empty-queue case. The `exhibition` mode and its entitlement rules remain in
  the backend, just unreachable from Home.
- **Stale "ranked / the window" copy swept to the tournament framing** (no
  logic changed): the tutorial recording line, the recording-consent bullet,
  the form-card and leaderboard empty states, the matchmaking screen title
  ("Finding an Opponent"), and the `entitlement.js` fallback messages. The
  subscription-perk copy that legitimately means "ranked" was left alone.
- **Tournament prizes stay empty for now, by decision.** "Win prestige &
  prizes" does not claim a prize every night, so a points/cash prize can be
  switched on whenever (the developer floated a bigger cash prize on, e.g.,
  Fridays). No change.
- **The "one crowd" goal vs. two queues during the window** (tournament +
  casual Roast Someone Now): keep both open. Casual is the escape valve for
  people who miss the 6:15 bracket cutoff or do not want a bracket; closing it
  would strand latecomers during the exact hour meant for battling. The
  tournament stays the headline (top card, the push, the prominent Join), so
  the split is healthy rather than fragmenting. No change.
- **STREAMLINED TOURNAMENT JOIN - BUILT (2026-08-31).** The confusing
  enter-then-check-in two-step is collapsed into ONE "Join tonight's
  tournament" button. `checkInToTournament` (functions/liveTournament.js) now
  ENTERS and CHECKS IN in a single call for a FREE live tournament: it
  validates the window first, then the intro-video gate, then auto-creates the
  entrant doc (with `checkedInAtMs`) if missing. A PAID tournament still
  refuses a non-entrant (fee must be collected first - the paid-entry flow is
  separate/future); an existing entrant is simply checked in. Client
  (`LiveCheckIn`) is now the single "Join tonight's tournament" button, shown
  when the window is open (~15 min before start); the async Join/Withdraw
  button is hidden for live tournaments (`tournament_detail_screen.dart`), so
  there is no second "Join". The bracket still locks at the start and is built
  from whoever joined. NO auto-check-in - the player taps Join. The T-15min
  reminder is already served by the existing `eventWindowPush` firing at
  window open (6:00), with distinct copy for committed ("I'm in tonight")
  users. Analyze clean; 20 live-tournament pure tests green; the
  `liveTournamentChecks.js` live check was updated to prove the one-tap
  enter+check-in and that a no-intro account is refused. **The full live flow
  (join -> bracket -> warmup -> battle -> vote -> advance) still needs a real
  dry run with people on real devices** - built and backend-tested, never run
  live end to end.
- **No-show penalty - DEFERRED, by decision (2026-08-31).** The proposed
  penalty (commit via "I'm in tonight" then fail to join = lose points) is
  held until the beta shows real no-show volume, so commits stay frictionless
  while the pool is fragile. When/if built, it MUST come from the spendable
  `pointsBalance` and NEVER the career/XP `points` total (which only ever
  rises and drives the never-falling title), fire only when the tournament
  actually ran (not when it was cancelled for low turnout), and be small and
  disclosed on the commit button.

## Real-device dry run (2026-08-31) — two bugs, one fixed live

First-ever run on a physical phone (Samsung Galaxy S22, SM-S901U) alongside
the emulator. Signup, the real camera, and the theme all render correctly on
real hardware, and the run surfaced two genuine bugs the backend checks
could never see.

- **FRIEND-BATTLE CHALLENGER COULD NOT JOIN THE ACCEPTED MATCH — FOUND AND
  FIXED, verified end-to-end on two devices.** When the target accepted, the
  match was created and the TARGET went into it (respondToChallenge returns
  the matchId and the client navigates) - but the CHALLENGER's "Sent /
  Waiting on X" was a static hourglass with no listener and no navigation, so
  they were stranded forever with no path into the match that already existed
  for them. `getMyChallenges` only returned PENDING challenges, so on
  acceptance the challenge (now status "accepted") dropped out of the
  challenger's list entirely and their "Waiting" line just vanished. The
  backend already had every piece (respondToChallenge sets status "accepted"
  + matchId and pushes the challenger; `getChallengeMatch` exists precisely
  so "the acceptor's opponent can join the match they never explicitly
  started") - only the client half was missing. This is the same "backend
  verified, client path missing" gap this project keeps hitting (the report
  button reachable only after a match, the unwritable block list): the 28
  friend-battle backend checks never exercised the challenger's client
  navigation. **Fix:** `getMyChallenges` now returns an `accepted` list
  (fromUid+status=="accepted", bounded by isExpired, no new index - same
  shape as the pending query), and `ChallengeScreen` polls every 4s and shows
  a "Ready to battle / X accepted your challenge / Battle now" card that
  routes the challenger through the normal consent -> camera -> match flow via
  `startChallengeMatch`. Verified live: phone (challenger) sent, emulator
  (target) accepted, the phone's poll surfaced "Battle now" within seconds,
  and tapping it took the challenger into the same match. 16 friend-battle
  pure tests still green; deployed.
- **KNOWN GAP, NOT fixed: no re-entry into an accepted friend match for
  EITHER side.** Once accepted, the challenge is no longer "pending", so it
  shows in neither player's incoming list; `getActiveMatch`/the Home
  active-match banner only cover matchmaking-queue matches, not friend
  matches. So if either player drops out (backgrounded, crash, timeout) after
  acceptance, there is no path back into the match - they must re-challenge.
  Fine for the beta; the natural fix is a Home active-match banner that also
  covers friend matches.
- **NIGHTLIFE AUTO-SKIN DID NOT APPLY ON A COLD START INSIDE THE WINDOW —
  FOUND, root-caused, FIXED.** During the live window, an app already running
  when 6pm hit correctly flips to Nightlife, but an app LAUNCHED fresh while
  the window was already live came up on the base Comedy Night skin and never
  switched (reproduced on both the phone and the emulator at ~6:24pm with the
  window live). The failure is invisible - the app looks fine, just
  wrong-skinned - and it defeats the whole "the lights change at 6" effect
  for exactly the people the 6pm push brings in.
  - **ROOT CAUSE (subtle, and my first guess - "edge-triggered" - was
    wrong; the code is level-triggered and looked correct).**
    `WindowSkinController.initState` called `_recompute()` SYNCHRONOUSLY, and
    initState runs during the parent StreamBuilder's build. On a cold start
    inside the window that set `kWindowLive` true right then, whose listener
    updates `kActiveTheme` - which is listened to by an ANCESTOR (the
    MaterialApp). Marking an ancestor dirty mid-build is illegal, so Flutter
    dropped the theme change. Then the guard `if (kWindowLive.value != live)`
    saw kWindowLive was ALREADY true, so the later config-snapshot and 30s
    timer recomputes were no-ops and never re-fired the listener - stuck on
    the base skin forever. The transition case works because the flip happens
    in a timer/snapshot callback, OUTSIDE build.
  - **FIX**: defer the initial `_recompute()` to a post-frame callback (same
    pattern `_AccountStatusGate` already uses to restore the equipped skin),
    so the first liveness evaluation runs after the frame and its kActiveTheme
    mutation is legal. The config listener and timer already ran outside
    build, so only the first pass needed it.
  - **The general lesson, again**: a ValueNotifier an ancestor listens to must
    not be mutated during a descendant's build. This is the second time this
    exact shape has bitten the theme system (the first was the equipped-skin
    restore, already post-framed). Verified on a device by relaunching inside
    the live window.

## Nightlife dropped as auto-skin; LIVE cue + Home CTA fix (2026-08-31)

Follow-ups from the real-device dry run, all the developer's calls.

- **THE AUTOMATIC NIGHTLIFE SKIN SWAP IS DROPPED.** During the dry run the
  developer saw the app stay on Comedy Night through the window and decided
  the full app-wide palette swap is the wrong idea regardless: swapping the
  entire look for an hour risks reading as a DIFFERENT APP to anyone opening
  fresh during the window, and it undercuts the Comedy Night brand identity
  they just committed to. So `wireActiveTheme` no longer branches on
  `kWindowLive` - the app always wears the user's equipped skin. (The subtle
  cold-start bug fixed earlier is now moot for THEMING, but the fix still
  matters because the live cue below depends on `kWindowLive` being correct
  on a cold start.)
- **NIGHTLIFE IS SAVED AS AN UNLOCKABLE PRESTIGE SKIN** (the developer's
  favourite second look), listed in the Appearance screen alongside Neon,
  gated on `unlockedSkins.contains('nightlife')` with a "premium look -
  unlock coming soon" hint (no unlock mechanism ships yet). Added to
  `kEquippableSkins`. **NOTE FOR LATER (developer's idea): all skins may
  become PAID unlocks** - a monetization lever to design when IAP exists.
- **IDEA TO PONDER (2026-09-09, developer): new skin designs unlockable by
  WINNING TOURNAMENTS.** A competitive earn path for skins alongside (or
  instead of) the paid-unlock and GOAT-locked routes - win a tournament, earn
  a skin. Fits the "real stakes, status, prizes" motivation. Not yet designed:
  which tournaments (the nightly gauntlet, or only bigger/special ones?),
  whether skins are per-event/seasonal or permanent, and how it interacts with
  the paid-unlock lever. Just capture for now.
- **NEW APP-WIDE LIVE CUE replaces the skin swap** (`WindowLiveBar`,
  `lib/widgets/window_live_bar.dart`), mounted in `MainShell` above the tabs
  next to the service-status banner, so it shows on every tab during the
  window and nothing the rest of the day. `kWindowName` was added (maintained
  by WindowSkinController) so the cue names the window from live config. **A
  real layout bug was caught and fixed on the device**: the strip drew UNDER
  the system status bar (edge-to-edge app), so it now pads content down by
  `MediaQuery.padding.top` and extends the tint up behind the status bar.
  - **DELIBERATELY LOUD (the developer's call - the first quiet version was
    "not flashy enough").** It is a solid vivid-red gradient bar (the `live`
    token, distinct from the pink primary) with an animated **shine sweep**
    glinting across it, a blinking **"● LIVE"** badge, a **"{NAME} · 2X
    POINTS"** hook, and a white **JOIN pill**. The job is to GRAB and pull
    people into the tournament, not to whisper. Verified on both devices with
    the window forced open, on top of the unchanged Comedy Night base.
- **TOURNAMENT BANNER GETS TWO CTAs DURING THE WINDOW** (`EventWindowBanner`).
  Previously the live banner was a tappable card with no visible button - a
  weak affordance nobody knows to tap. Now:
  - **"Join Tournament"** - a small, custom **metallic GOLD gradient** button
    (pale-gold -> vivid gold -> deep gold) with a thin earthy-brown OUTLINE
    (0xFF7A5A12) that follows the rounded pill. It first had a gold glow, but
    the glow's soft square halo bled past the rounded corners and looked
    messy, so it was swapped for the clean outline. Gold because it should
    feel like "win money/prizes"; deliberately a different colour from the
    pink primary so the two never read as the same action. A plain
    FilledButton can't gradient, so it is a custom Ink button.
  - **"Watch"** - a filled PURPLE (secondary) button beside it, the SPECTATOR
    entry, deliberately COLOURED (not a quiet outline) to actively pull people
    into watching + judging - votes are the scarce resource the ladder runs
    on, so it is worth encouraging, not just offering. Distinct from the gold
    Join and the pink primary. Both go to the tournament, where check-in AND
    the live watch/vote list live.
  - The gold/outlined pairing also resolves the earlier "two identical pink
    buttons" concern without having to demote the primary CTA.
  - **The gold button is now on the PRE-WINDOW banner too** (extracted to a
    reusable `_goldTournamentButton(context, label)` helper) - labelled
    "Tonight's Tournament", leading to tonight's tournament, sitting above the
    kept "I'm in tonight" pre-commit. The developer loved the gold look and
    wanted it in both states.
- **PRIMARY CTA RENAMED "Roast a Stranger"** (was "Roast Someone Now", was
  "Find Opponent"). The developer's call - it names exactly what the app is
  (you roast a random stranger), which reads better for the app's identity.
- **HOME PRIMARY CTA MUST BE ABOVE THE FOLD - fixed.** On the real S22 (the
  layout was tuned on a taller emulator) "Roast Someone Now" was cut off /
  needed scrolling, made worse by the live bar pushing content down. Fix:
  moved the CTA to sit DIRECTLY under the tournament headline, and moved the
  quests + points/XP bar BELOW it. This reverses the emulator-era "XP bar
  above the fold" decision on purpose - the primary action being visible
  without scrolling is the stronger requirement, and the rank card + tournament
  headline (the two things the developer most wanted prominent) stay above it.
  The rank card was deliberately NOT shrunk (the developer wants the rank
  identity to carry the size).

## Live watcher count ("N watching") — BUILT (2026-08-31)

Spectators (and, later, performers) can now see how many people are watching
a live battle - social proof that "this is where the action is," and the
crowd energy that makes a live roast feel live (and the hook the gifting/
heckle economy builds on). Shown in the live viewer's app bar as "N watching".
- **Heartbeat-based, client-driven, no Cloud Function.** The viewer writes
  its OWN doc at `liveWatch/{matchId}/viewers/{uid}` with a `lastSeenMs`,
  refreshed every 15s, and deletes it on leave. The count is a live listener
  over that subcollection, counting only docs with a heartbeat inside the last
  30s - so a viewer who crashed out is not counted forever.
- **The rule is own-write-only** (`request.auth.uid == userId`, read for any
  signed-in user), mirroring the existing `matches/.../reactions/{userId}`
  pattern, so the number reflects DISTINCT ACCOUNTS and a modified client
  cannot inflate it by writing other people's docs. It is vanity/ephemeral -
  nothing downstream trusts it for rating, money, or moderation - so
  own-write is enough. Deployed.
- **Performer-facing count is deferred to the gifting/heckle work**, where
  the design already says performers should feel aggregate CROWD ENERGY, not
  exact numbers. Spectators get the exact count now.
- **NOT device-verified** - it needs a real live tournament with a
  broadcasting match and multiple spectators (the same dry-run gap as the
  rest of the live-tournament flow). Analyze-clean; rule deployed and mirrors
  a verified pattern. Known cost note: at 100 watchers the 15s heartbeat is
  ~24k writes/hour during an event - negligible at beta scale, worth a
  scheduled prune of stale docs if it ever grows.

## USER-FACING NAME: "the gauntlet", not "the climb" (2026-09-01)

**The player never sees the word "climb" or "climber" — the format is branded
"the gauntlet" in all UI copy.** The developer disliked "climb/climber"
verbiage, so `climb_screen.dart` and `tournament_detail_screen.dart` now read
"You're in the gauntlet", "Win to advance. Lose once and you're out.",
"Finding your next match - N opponents left.", "Enter the gauntlet", "You beat
everyone tonight", etc. **The CODE and the Firestore format id are STILL
`climb`** (functions, `format: "climb"`, `climb.climbers`, `climbPoll`,
`ClimbScreen`) - only the user-visible strings changed. Don't rename the
format id or the internal fields; do keep any NEW user-facing copy in the
"gauntlet / opponents / advance" voice, never "climb/climber". (The rank-ladder
"climb the ranks" in the Rules screen and the "Climbing" form-trend label are
DIFFERENT metaphors and were left as-is.)
- **Known small nit, offered but not yet applied**: the waiting screen's
  "N opponents left" uses `activeCount`, which INCLUDES you - so a field of 3
  reads "3 opponents left" when only 2 are really opponents. Fix is to show
  `activeCount - 1` (and fall back to the count-free "Finding your next
  match..." when you're the only one left).

## Nightly "climb" tournament format — DECIDED (2026-08-31), Phase 1 BUILT

The nightly Sixes and Sevens event is moving from a fixed pre-seeded bracket
to a **rolling single-elimination "climb"** (the developer's design, refined
over several rounds). The fixed bracket engine is KEPT for occasional
marquee/cash tournaments where a pre-seeded bracket makes sense; the nightly
event becomes the climb.

**THE FORMAT (locked):**
- **Join any time during the window** - you enter at **0 wins**. No punishing
  6:15 lock (which stranded latecomers and needed a critical mass at one
  instant - fatal for a thin pool).
- **You are only ever paired with someone who has the SAME number of wins.**
  Win -> climb a tier (wins+1), back to waiting. **Lose once -> out** (single
  elimination), but you can still watch/vote/gift.
- **Anti-cheese is STRUCTURAL, not a rule.** Because every match is against an
  equally-proven opponent, a latecomer cannot leapfrog to the final off one
  win - they must climb 0->1->2->... beating a winner each step. And the later
  they join, the fewer fresh same-tier opponents exist to climb through, so
  "join at 6:58 and win it all" is impossible by construction. No hard cutoff
  needed; new entries just naturally stop near the end when there is no viable
  pool, and latecomers are pointed to watch the finals.
- **Champion = last one standing.** When the field narrows and no same-count
  pair remains, the top survivors are force-paired (highest wins first) so the
  event converges on a clear winner instead of stalling ("the last two fight
  no matter what"). At window end, the highest-win active climber takes it.
- **While waiting** for a same-tier challenger, a climber is dropped into the
  **watch/vote** view (spectate + judge the live battles) - idle time becomes
  engagement, and it uses the spectator + watcher-count pieces already built.
- **Pair unbattled-first** falls out naturally (unbattled = the 0-win bucket,
  paired every pass, never starved).

**PHASE 1 - THE PURE ENGINE - BUILT AND TESTED.** `functions/climbTournament.js`
holds the whole format as pure functions - `planPairings` (same-win-count
pairs, plus a top-down force-resolve for the endgame), `applyResult` (winner
climbs, loser out), `markInMatch`, `resolveChampion`, `standingFor` - with no
Firestore, clock, or randomness. `test/climbTournament.test.js`: 19 unit
checks + **1,080 randomised rolling-join simulations**, each asserting a single
champion emerges in exactly N-1 matches (single-elim invariant), no tier is
ever skipped, an eliminated climber is never re-paired, and a latecomer is
never handed a match above their tier. This is the same simulate-before-device
approach that caught the bracket bye collision.

**PHASE 2 - BACKEND WIRING - BUILT AND VERIFIED** (`functions/climbPlay.js`).
Climbers live as an ARRAY on the tournament doc (`climb.climbers`), exactly
like the bracket's `bracket.rounds`, so a pairing is a single-doc transaction
that can never double-book. `joinClimb` (enter at 0 wins, intro-gate + window
checks, eliminated players cannot re-enter), `climbPoll` (client-polled, pairs
a same-win-count opponent and creates a derived-id match - the race where both
poll at once is resolved by re-reading the fresh state), `applyClimbResult`
(called from `finalizeMatch` when a match carries a `climb` field - winner
climbs and returns to waiting, loser eliminated; idempotent via a
currentMatchId guard), and `sweepClimb` (every minute: settles played matches
whose short vote window closed - NOTHING ELSE does, since the live-settle sweep
is format:"live"-only and the 24h sweep is far too slow - forfeits stale
unplayed matches so one no-show cannot freeze the ladder, force-resolves the
endgame, and crowns the champion at window end). Climb matches are mode
"tournament" (so they get rating/recording/clips) with a short 90s vote window
and `eventWindow.qualified: true` (the climb IS the free Sixes and Sevens
event, so it earns the 2x window bonus). `finalizeMatch` routes on the `climb`
field so a climb match never falls into the bracket path. Deployed;
`functions/live/climbChecks.js` drives four players up a real ladder to a
champion - **16 live checks, all green** (join, intro-gate, same-tier pairing,
result-routing, the final, sweep-without-throw, completion). Added to
`scheduledJobScan.js`'s coverage.

**PHASE 3 - CLIENT - BUILT** (`lib/screens/tournament/climb_screen.dart`).
`ClimbScreen` joins the climb, then polls `climbPoll` (same poll-to-be-paired
shape as matchmaking): a `waiting` response shows your standing ("2 wins in -
3 climbers left") plus the OTHER live battles to watch/vote on (read straight
off the tournament doc's `climb.climbers`, so waiting time becomes judging
time); `in_match` routes into the real match flow (`PreMatchScreen` gained a
`climbPairing` param that goes straight to the bio reveal, then the warmup +
battle); `eliminated` and `done` (champion) render their own states.
`spectator.js` was broadened so climb matches are watchable (they carry the
tournament id under `climb`, and the format gate now accepts "climb" as well
as "live"). Wired into `TournamentDetailScreen`: a climb tournament shows one
"Join the climb" button, with all the bracket/check-in/entrant UI guarded off.
**Verified on a device**: joining put the account in the climb and rendered
the waiting state correctly.

**A REAL BUG THE DEVICE CHECK CAUGHT AND FIXED**: `resolveChampion` treated an
EMPTY field as "done", so `sweepClimb` completed a freshly-created climb before
anyone had joined. Fixed - an empty field is only "over" once the window has
ended (and then it cancels rather than crowns nobody). Pinned by two new
engine tests.

**PHASE 4 - DAILY FLIP - BUILT** (`dailyTournament.js`). The nightly
auto-tournament now creates `format: "climb"` with `windowStartMs`/
`windowEndMs` (the 6-7pm bounds) and `climb: {climbers: []}`, instead of a
pre-seeded bracket. Deployed.

**REAL 2-DEVICE DRY RUN DONE (2026-09-01) — emulator + physical S22 over
Wi-Fi adb.** The whole climb flow was driven end to end on two real clients:
login → join the climb → PAIRING across two independent devices → recording
consent → camera/mic → pre-match → bio reveal → ready-up → **a real battle
with bidirectional video flowing, the 30s warmup ("both mics open"), and all
3 rounds of the turn machinery** → "Match complete!". This is the first time
the live-tournament/climb stack has run with real devices in a real battle,
and it surfaced THREE genuine bugs:

- **CLIMB CHANNEL NAME EXCEEDED AGORA'S 64-BYTE LIMIT — FOUND AND FIXED AND
  VERIFIED LIVE.** `climbMatchId` was `c_${tournamentId}_${uidA}_${uidB}`,
  concatenating two 28-char Firebase UIDs → an ~80-char matchId and a
  `match_`-prefixed Agora channel of ~86 chars, over Agora's 64-byte channel
  cap. Every other match type uses a short auto-id, so only the climb hit it.
  Symptom: **both devices failed to join the battle with
  `AgoraRtcException(-102)` (ERR_INVALID_APP_ID)** at the exact moment the
  battle should start. Fixed by hashing `${tournamentId}_${x}_${y}` to a
  24-hex-char id (`c_<hash>`, 26 chars → 32-char channel), deterministic and
  order-independent. Deployed; re-verified live — after the fix both devices
  joined the same channel and real video flowed both ways. Server path
  re-checked (climbChecks 16/16).

- **THE FORFEIT SWEEP ABANDONED AN ACTIVELY-PLAYED BATTLE — FOUND, ROOT-CAUSED,
  AND FIXED (2026-09-01), deployed and live-verified.** `_sweepOne`'s forfeit
  path (`climbPlay.js`) forfeited any climb match still `status:"pending"` past
  `MATCH_TIMEOUT_MS` (8 min) measured from match CREATION, and read `arrivedAt`
  to pick who advances. But **climb matches never populate `arrivedAt`**
  (unlike bracket matches, where `startTournamentMatch` records it), so both
  read as no-shows → `winnerId` null → BOTH eliminated. And a real battle stays
  `pending` for its ENTIRE duration (bio-reveal study up to ~10 min + warmup +
  3 rounds ≈ up to ~14 min); `completeMatch` only flips it to `completed` at
  the very end. So a legitimate battle that ran past the 8-minute mark got
  **force-abandoned mid-fight, both players eliminated, and the cloud recording
  orphaned** (left `status:"recording"` — a cost leak, though
  `stopRunawayRecordings` eventually stops it). Observed exactly this: the match
  played fully but came out `status:"abandoned"`, `winnerId:null`, recording
  still `"recording"`, and `completeMatch` threw
  `[firebase_functions/internal] INTERNAL` (its
  settle transaction racing the sweep's abandon-write).
  - **THE FIX (server-only, isolated to the sweep):** the "battle has started"
    signal is **`readyPlayerIds`** — once BOTH players ready in the bio reveal,
    the battle is underway (and heartbeats stop, since the battle is
    peer-to-peer). A new pure `climbForfeitDecision(match, nowMs, opts)` in
    `climbTournament.js` replaces the `arrivedAt` logic: (1) **both readied →
    WAIT** until a long crash-safety window (`BATTLE_ABANDON_MS` = 25 min),
    then abandon as a no-contest — so a live battle is never killed; (2)
    **pre-battle, both still present** (readied or a fresh `lastSeenAt`
    heartbeat within 75s) → wait (mid bio-reveal); (3) not both present and
    past the 8-min no-show timeout → **whoever is present wins the forfeit**,
    or a genuine double no-show eliminates both. This also fixes a second bug
    the `arrivedAt` path had: a real one-sided no-show used to eliminate BOTH;
    now the present player advances. No client change — chose `readyPlayerIds`
    (already written by `setMatchReady`) over adding a `battleStartedAt`, to
    keep the change contained to the sweep. **30 pure checks** (incl. the
    regression: both-readied at 9 min → wait), **7 live checks**
    (`functions/live/climbForfeitChecks.js`, against real Firestore: a
    both-readied aged battle is NOT abandoned, a no-show pair is, a one-sided
    no-show advances the present player), climbChecks 16/16 and the scheduled
    scan 15/15 confirm no regression. Deployed. The `completeMatch` INTERNAL
    was a symptom of the abandon-write race and is resolved by not abandoning
    live battles.

- **PRE-MATCH MIC GATE can strand a real user, and the CONSENT / SKIP-MIC /
  READY buttons are occluded by the gesture-nav bar on the S22.** Two
  device-only UX findings: (1) on the pre-match check the level meter visibly
  responds to speech but "I'm Ready" never unlocks if the reported level does
  not cross the 15/255 threshold — with NO feedback telling the user to speak
  louder or where the bar needs to reach; a real user got stuck here. The
  threshold may be miscalibrated per device/room, and the screen needs
  "louder"/target feedback. (2) On the S22's gesture navigation, the Recording
  Consent Decline/"I Agree" buttons and the pre-match Skip-mic button sit
  under the system gesture zone with no bottom `SafeArea` — taps land on the
  nav/home gesture instead. Add bottom safe-area padding to those screens.

- **A minor copy nit**: the pre-match ready button reads "Find an Opponent"
  even in a climb/tournament pre-match, where you already have an opponent.
- **A minor UX nit already noted**: the climb bio reveal shows matchmaking-
  style "Skip this opponent" / "Opponent left" options, which do not fit the
  single-elimination climb (no requeue) — suppress them for climb pairings
  like the tournament lobby does.

**2-DEVICE DRY RUN OF THE FIX — DONE (2026-09-01), PASSED.** Emulator
(MicDropMike) + physical S22 (DryRunB) ran a full climb battle end to end:
join → pair → consent → pre-match → bio reveal → ready → **warmup + all 3
rounds with video flowing** → **a clean "Match complete!"** screen with **NO
`completeMatch` INTERNAL error** (the previous run showed exactly that error
on this screen). The match doc settled `status:"completed"`,
`voteFinalized:true`, `ready:[both]` - i.e. the both-readied battle the old
sweep would have force-abandoned instead completed cleanly. Fix confirmed on
real devices.

**STILL OPEN:**
- **NEW edge case the dry run surfaced (separate from the forfeit bug): a TIED
  climb match strands its climbers.** With 2 players and no spectators the
  match got zero votes → a tie (`winnerId:null`), and a climb has no
  tie-break, so `applyClimbResult` advances/eliminates nobody and both
  climbers sit `in_match` on a `completed`+`voteFinalized` match forever (the
  sweep skips finalized matches). Rare in a real event (there are voters), but
  a possible tie needs a rule - e.g. tie → both eliminated, or a coin-flip
  advance, or a re-battle. Not the forfeit bug; a genuine follow-up.
- **S22 gesture-nav button occlusion — FIXED (2026-09-01), verified on the
  phone.** It was systemic: bottom action buttons sat inside the home-gesture
  inset (no bottom `SafeArea`), so taps hit the launcher. Turned out to affect
  the tutorial ("Start"/"Got it"/"End My Turn"), recording consent
  ("I Agree"), pre-match (skip-mic/ready), and the bio reveal ("I'm Ready"/
  skip/decline). Fix: add the system bottom inset to each bottom block
  (`SafeArea(top:false)` on consent; `MediaQuery.of(context).padding.bottom`
  folded into the bottom padding on the others). Verified on the real S22 -
  the tutorial "Start" now sits clear of the gesture bar and taps advance
  correctly. **Any NEW screen with a bottom button needs the same bottom
  inset** - this pattern was missing app-wide, so other non-match screens may
  still have it; worth a sweep.
- **Pre-match mic gate — FIXED (2026-09-01), verified on the phone.** The
  complaint: talking moved the meter but "I'm Ready" never unlocked, with no
  guidance. Root causes, all fixed in `pre_match_screen.dart`: (1) threshold
  was 15/255 - too high for a quieter room / phone-at-arm's-length; lowered to
  10 (still well above the ~2-3 idle floor, so a dead/muted mic still won't
  pass); (2) verification is now **peak-held** (`_micPeak`) rather than judged
  on the instantaneous value, so one clear syllable passes and stays passed;
  (3) the meter filled `level/255`, so speech (~10-40) moved it only a few
  percent and it looked frozen - now `level/45` so it visibly responds, with a
  **target marker** line showing how far to fill; (4) the prompt now reads
  "Almost - a little louder" when it's registering but below the line. Verified
  on the real S22: it tripped from ambient room noise alone (button went to
  "Find an Opponent") - the exact thing that used to fail.
- **"N opponents left" off-by-one - FIXED.** The waiting header now shows
  `activeCount - 1` (opponents excludes you) and drops the count entirely
  ("Finding your next match...") when you're the last one standing.
- **Occlusion sweep extended (2026-09-01).** Beyond the match flow
  (tutorial/consent/pre-match/bio-reveal, all fixed + phone-verified), the
  scrollable form screens report / support / banned-appeal also got the bottom
  gesture inset added to their body padding. `match_screen` was checked and is
  fine (its buttons - End My Turn, verdict actions - sit mid-screen, not
  pinned to the bottom edge). Remaining low-risk candidates can take the same
  `MediaQuery.of(context).padding.bottom` treatment if a full pass is wanted.
- Left alone deliberately: the rank-ladder "climb the ranks" (Rules screen)
  and the "Climbing" form-trend label - different metaphors from the gauntlet.
- **RESOLVED (2026-09-01): GAUNTLET WINS MOVE HIDDEN ELO.** The developer's
  call ("gauntlet wins should definitely move hidden elo"). It turned out they
  ALREADY did for present players - finalizeMatch's rating transaction runs for
  any non-exhibition/non-friend match with a winner, reading LIVE ratings, so a
  climb match (mode "tournament") was never excluded; the earlier "created
  without a rating stamp -> no rating change" note was WRONG (the stamp is only
  the DEPARTED-player fallback, not the gate). Made it robust + explicit anyway
  by STAMPING `player1Rating`/`player2Rating` on the climb match at creation
  (`_createClimbMatch`, reading both users' Elo in the pairing transaction), so
  a win still counts if the opponent deletes their account before finalize -
  same pattern as ranked. A TIE moves no Elo (winnerId null -> no rating change,
  the standard tie rule). Verified: winner UP, loser DOWN on a real gauntlet win.
- **GAUNTLET TIE = BOTH ADVANCE - BUILT (2026-09-01, the developer's call).**
  A drawn (or zero-vote) climb match now advances BOTH climbers a tier and
  eliminates neither, instead of stranding them. Pure `applyTie` in
  `climbTournament.js`; `applyClimbTie` in `climbPlay.js`; and finalizeMatch's
  tournament routing now moves the gauntlet on a tie too (`winnerId ?
  applyClimbResult : applyClimbTie`) - previously the `&& winnerId` guard meant
  a tie never touched the ladder, so both climbers sat `in_match` on a settled
  match forever (the exact bug the dry run hit on a zero-vote finish). The
  tournament still always crowns a champion (resolveChampion picks the
  highest-win active climber at 7pm). Bracket ties are unchanged (a bracket slot
  still needs a decisive winner; a bracket tie is left to the endgame sweep).
- **A REAL REMATCH BUG THE TIE RULE EXPOSED, found by the live check and fixed.**
  `climbMatchId` was DETERMINISTIC per (tournament, pair), which was fine under
  single-elimination (two players never meet twice). But "both advance" lets the
  same two players meet AGAIN at a higher tier - and the deterministic id then
  collided with their earlier match's already-finalized doc, so re-pairing put
  them `in_match` on a doc that could never be re-finalized -> stuck. Fixed by
  giving each climb match a UNIQUE (nonce) id (`c_${randomBytes}`) and having the
  result functions (`applyClimbResult`/`applyClimbTie`) take the actual match id
  rather than re-deriving it. Double-creation is still prevented by the
  transaction on the tournament doc (the loser of the pairing race sees both
  `in_match` and aborts), so determinism was not needed for that. `climbMatchId`
  is kept only for the forfeit live check's deterministic seeding.
- **Verified: 34 pure engine checks (incl. `applyTie`), and live -
  `climbTieChecks.js` (11: stamp present, tie advances both + no Elo, rematch
  works, win advances one + moves Elo), `climbChecks.js` (16, champion path),
  `climbForfeitChecks.js` (7), and `coreLoop.js` (22) all green.**
- **The looping-video background-audio bug that alarmed the developer on their
  phone is FIXED (2026-09-01).** A real device kept playing an intro clip's audio
  in a loop after the app was backgrounded. Both looping players
  (`LoopingVideo`, `MatchClipPlayer`) now implement `WidgetsBindingObserver` and
  PAUSE on any non-resumed lifecycle state, resuming only if they were playing
  when the app left the foreground. Analyze clean.

## Device bug scan (2026-09-01) — the USERNAME RACE, found and fixed

A full-app scan on the physical S22 (fresh release build, fresh signup, drive
every tab while capturing logcat). The logcat was otherwise clean - NO Flutter
exceptions, NO RenderFlex overflow, NO assertions, NO ANRs across signup, Home
(incl. the tap-to-flip rank card, verified working), Judge, My Battles, Ranks,
Profile. Two things surfaced:

- **REAL BUG, FIXED: the Profile showed "You have not picked one yet / Pick a
  username" for an account that HAD a username** (it rendered correctly as
  SCANRUN7289 on Home and the Ranks board). Root-caused rather than guessed:
  `getUsernameState` returns the name correctly (probed: HTTP 200,
  `username:"ScanRun7289"`), so the backend was fine. The bug is client-side and
  subtle. `UsernameCard` (`form_card.dart`) loads the name once in `initState`
  and renders `SizedBox.shrink()` while `_state` is null - but the section DID
  render with a null name, meaning the call SUCCEEDED with `username:null`. That
  is a **race**: the Profile tab lives in MainShell's `IndexedStack`, which builds
  ALL tabs EAGERLY at login/signup (not when a tab is first opened), so
  `getUsernameState` fired right after signup and won a race against
  `setUsername` - returning null before the name was written - and the null was
  then cached for the whole session because an IndexedStack child never re-inits.
  A relaunch fixed it (name long-written by then), which confirmed the diagnosis.
  **Impact:** a brand-new user, right after signup (exactly when this races),
  opens Profile and is told they have no username with a "Pick a username" button.
  **Fix:** `_load()` now retries (5 attempts, 500ms->4s backoff) while the call
  errors OR returns a null/empty name, committing a null-name state only after
  the retries are exhausted (the genuine legacy account) - so the false control
  never shows and there is no flicker. Verified on-device: a fresh signup opened
  straight to Profile now shows the real username + "Change username". Analyze
  clean. **The general lesson: a widget inside an IndexedStack is built once at
  shell creation and never re-inits, so any one-shot `initState` load that can
  fail or return stale data is cached for the whole session - it needs a retry
  or a visibility-triggered reload, not a silent swallow.**
- **NOT a bug (artifact): the Judge feed showed "This clip could not be loaded."**
  ExoPlayer got a 404 on the clip URL. Cause: the dry-run match's render file was
  among the recordings deleted during the earlier audio-loop incident, but the
  match is still inside its 24h vote window so it still appears in the feed. The
  app degrades gracefully (message shown, no crash, vote buttons still work). In
  normal operation a match leaves the vote window (24h) well before its render is
  purged (7d), so this does not occur; it was purely an artifact of the manual
  bulk deletion. A transient `Firebase Installations Service unavailable` also
  appeared once at cold start (unrelated, self-heals).

Original "House Lights Down" exploration notes follow.

The app was stock Material 3 on the default purple seed - a Flutter
starter look, and a bad match for a product whose premise is being loud.
Three directions were proposed; the developer chose the club.

**THE TOKENS** (`lib/theme/house_theme.dart`, mirrored in the website's
`globals.css` - if one moves, move both): `house` #12100F the room with
the lights down, warm-cast rather than true black because #000 reads as
an OLED tech product and this is a venue; `curtain` #4A1220 deep velvet,
a SURFACE and never an accent; `spot` #F5E6C8 the pool of light and
therefore the primary text; `brass` #C98A2B **the one accent, meaning
exactly one thing - live, lit, yours**; `smoke` #6E6A66 everything not
currently lit.

**TYPE IS ARCHIVO PUSHED WIDE** on its variable width axis, over Inter
for body. Every competitive app reaches for a condensed face; going the
other way reads loud and is far rarer. **Bundled as assets, not via
`google_fonts`** - no new dependency against a toolchain this doc
documents as fragile, and no runtime download on a new player's first
session. De-risked with a real release build before any theme code was
written.

**THE SIGNATURE WAS PROPOSED AND THEN DROPPED, which is worth recording
so it is not re-proposed.** The idea was a spotlight following the
performer - the lit player talking, the muted one in shadow, turning the
format's own rule into something felt rather than read. The developer
asked what it actually was, and checking the code killed it on two
counts: **the match screen is FaceTime-style PiP**, not a split (line 523
of `match_screen.dart` puts the opponent full-frame and the local view in
a 100x140 inset), so "light the performer" means lighting a thumbnail
for the most important moment; and **recording captures the raw camera
streams server-side, so no UI effect ever reaches a clip** - the
signature would be invisible in the thing that actually spreads. The
stacked split is the RENDER layout only. **The identity stands on palette
and type; it does not need a signature element, and any future one should
live in the clips, where reach happens.**

**STAGE GELS - how two players are told apart.** `gelRed` #C4485E and
`gelBlue` #5E93A8, warm against cool so the pair survives common colour
blindness, and **neither is brass**. Needed because several surfaces show
both players at once with NEITHER performing: the vote screen, the live
tally, feed cards, and the captions burned into a clip. This was found as
a real bug rather than designed in the abstract - the tally shipped with
player one on `Colors.amber` and player two on `colorScheme.primary`, and
**the moment primary became brass the two bars were the same colour and
the scoreboard stopped being readable**.

**DARK ONLY, committed.** "House lights down" is a room with the lights
off; a light version is a different room, not an inverted palette. The
website's old light-mode block flipped the background to white and left
the accent untouched, producing a combination nobody designed - removed.

**THE WEBSITE CARRIES THE PALETTE AND THE DISPLAY FACE, not a re-skin.**
It is the landing pad for every shared clip, and it was running stock
Next.js Geist fonts and a purple accent - so an ad and its destination
looked like different products. Layout untouched; the existing
`text-accent` / `bg-accent` classes inherit brass automatically. Verified
in the built CSS: the new values are present and the old purple is gone.

**A THEME RULE BLANKED THE ENTIRE HOME SCREEN, and the lesson generalises.**
`minimumSize: Size.fromHeight(52)` in the FilledButton theme sets
minWidth to INFINITY. Harmless for a full-width button, fatal for one
inside a Row - it forces infinite width and the whole subtree fails to
lay out. Home rendered its app bar and nothing else, with no visible
error. **A single global theme rule can silently kill every widget on a
screen**, and screenshots could not explain it; attaching `flutter run`
and reading the real exception could. Use `Size(0, h)`.

**A SECOND BUG WAS ONLY VISIBLE IN DEBUG.** The Laugh Meter's gauge used
`LayoutBuilder` + `OverflowBox`, which triggers a layout during layout.
That assertion fires only in debug builds, so release rendered it fine
while every debug build failed. Rewritten with a `CustomClipper`, which
needs no second layout pass. **Release builds silently tolerate layout
errors that debug builds refuse** - worth remembering, since this project
does most of its device testing in release.

**Also corrected during this pass**: the Laugh Meter's cold-blue-to-orange
heat gradient is gone. It was the templated answer for a roast app, said
"spicy" and nothing else, and fought the identity. The bar now fills
with brass. And Home's hierarchy was inverted - the greeting was the
largest thing on screen, above the player's own rank; the rank is the
identity and now carries the size.

**STILL OPEN**: the branded intro/outro card and the audio sting both
still need a brand mark, which does not exist yet. Custom iconography was
considered and dropped - the nav already pairs outlined and filled
Material icons correctly, so there was nothing to fix.

## Rankings board and friend-battle rewards (2026-08-23)

**FRIEND BATTLES NOW REALLY DO MOVE NOTHING.** The developer asked to confirm the mode is unranked. It already skipped rating, wins/losses and the win bonus - but `completeMatch` still paid the **turn-up award** and advanced the **daily play quest** for every mode including friend. Both are farmable there in a way they are not in ranked: you choose your own opponent and no cooldown stops you choosing the same one all evening. The quest is worse than it looks despite its daily cap, because a quest exists to pull people into the shared queue and into judging, and clearing it against a friend by appointment does neither.
  - **THE LIVE CHECK COULD NOT SEE EITHER, AND THAT IS THE LESSON.** `friendBattleChecks.js` wrote `status: "completed"` straight to Firestore instead of calling `completeMatch` - so it exercised finalization only, and proved exactly the half that was already correct. It now settles through the real callable.
  - **The check also reports WHICH ledger entry paid** when it fails. The first failure read `{a:15}`, which says nothing; with reasons it read `quest_2026-08-23_play1=15` and named the culprit immediately.
  - Unchanged and still deliberate: a friend battle IS recorded, judged and clippable. That is the whole answer to "why not just FaceTime", and it is separate from the rating question.

**THE RANKS BOARD NOW SHOWS THE VIEWER THEIR OWN POSITION** (`leaderboard_screen.dart`). Top 100 rather than 50, the viewer's row highlighted when they are on it, and when they are not, their real position appended after the hundredth under a "YOU" divider - `387  User5  Door Guy · 12-9`.
  - **A scoreboard you cannot find yourself on is a list of other people.** That is the whole point of the change, and it is what makes a Rankings entry worth putting on Home at all.
  - **COUNTED, NOT PAGED TO.** Finding position 387 by reading 387 documents would be absurd, so it is one aggregation query - how many players out-rate me, plus one. That is standard competition ranking, so tied players share a position rather than being ordered arbitrarily.
  - **The aggregation runs on the DEVICE and is therefore subject to `firestore.rules`**, which is exactly the kind of thing that fails silently: a refused count would leave the board looking perfectly normal with the self row simply never appearing. `functions/live/rankPositionChecks.js` runs the real `runAggregationQuery` as a CLIENT, cross-checks the number against the truth computed with the Admin SDK, and confirms an unauthenticated caller cannot count the userbase. 5 checks.
  - **A player with no rating gets NO row rather than a made-up one.** The board is not where somebody should learn they are unranked.
  - **The break above the self row is visible on purpose.** That row is not the 101st player, it is a jump of unknown distance, and running it straight on from the board would misrepresent where they stand.

**A RECORDED DECISION WAS DELIBERATELY OVERRIDDEN, on request — THEN REVERSED (2026-08-26).** Home briefly gained a **Rankings** button even though the Ranks bottom-nav tab already reaches the same screen; the justification was that the board is a personal question ("where am I?"). The developer later called the duplicate out and had it **removed**, restoring the nav redesign's "there aren't two routes to the same place" principle. So Home no longer links to the board — the Ranks tab is the single route. (Kept written down because the personal-question argument was real; if it comes back, it comes back as one considered exception, not by accident.)

**KNOWN GAP, not fixed**: the board does not exclude banned accounts, so a banned player could sit on the public ladder. Harmless at current scale and easy to filter, but it is a public surface.

**NOT verified on a device.** The change is ordinary `ListTile` rows rather than custom painting, so the layout risk is far lower than the Laugh Meter's - but this project has already had one gauge that only looked wrong when looked at.

## Rules audit (2026-08-23) — TWO REAL SECURITY HOLES, one of them mine

A bug sweep over the axes that have actually caught things here. The scheduled jobs (13/13), the callables (54/54), the core loop (22) and every local suite were clean. **The security rules were not.**

**THE SHAPE OF THE BUG: `firestore.rules`'s `users` update rule is an IMMUTABILITY LIST, so any field it does not name is freely writable by the client.** Adding a field that grants something and forgetting to list it is therefore silent, and nothing fails - the app works perfectly, and so does the exploit.

1. **`judgeVotesToday` / `judgeDayKey` were unprotected — mine, from the judging rewards built days earlier.** A modified client could write `judgeVotesToday: 9999` and mint itself the maximum earned skips and the maximum matchmaking head start without judging anything. That defeats the entire ceiling design, and it matters because **skips are worth more to a rating manipulator than to an honest player** — the cap exists to stop opponent cherry-picking.
2. **`careerRankedMatches` was unprotected** — writing zero grants the new-player carve-out, i.e. Practice during Sixes and Sevens forever, when that hour is deliberately ranked-only for everyone including subscribers.
3. **PRE-EXISTING AND WORSE: every protected field could be SEEDED AT SIGNUP.** The create rule pinned a handful of values and forbade the username, but said nothing about the rest — so a modified client could create its own user document with `subscription.active: true`, a million points, or a full day of judging it never did. **The update rule would then FREEZE those forged values in place.** Immutable-but-attacker-chosen is strictly worse than mutable. Confirmed live: the forged create returned 200 before the fix.

**Fixed** by naming the three fields in the update rule and adding a `keys().hasAny([...])` guard to create that refuses every grant-field outright. Checked against `signup_screen.dart` first — it writes only rating, rankTitle, rankedMatchesPlayed, wins, losses, accountStatus, isAdmin and createdAt, so forbidding the rest costs a real signup nothing.

**`functions/live/rulesAuditChecks.js` is the permanent tool**, run as a real CLIENT over REST rather than through the Admin SDK, which bypasses rules entirely. 11 checks. Two properties make it trustworthy:
  - **A CONTROL WRITE** proves an ordinary field IS writable on the same request path, so a refusal cannot pass merely because the request was malformed.
  - **A SIGNUP CONTROL** writes exactly what signup writes and asserts it still succeeds. Tightening a create rule is worthless if it also breaks account creation, and that failure would not show up until a real new user tried.

**TWO OF MY OWN CHECKS FIRST PASSED FOR THE WRONG REASON**, which is the lesson worth carrying: the rule pins fields by IMMUTABILITY, so re-writing the SAME value is legitimately allowed. Writing `accountStatus: 'active'` onto a doc already reading `active`, and `careerRankedMatches: 0` onto a zero, both returned 200 and looked like holes; and conversely a check that writes an unchanged value would "pass" against a completely unprotected field. **Every refusal check must write a CHANGED value.**

**A scan with the wrong path reports whatever you fear.** The read-but-never-written pass initially reported every new field as never written — because the glob was `functions/*.js` while already inside `functions/`. Re-run correctly, all fields have real read and write paths. `captureQuality` still shows as unwritten and is a false positive: it is written with a computed key (`["captureQuality." + uid]`) that a `field:` regex cannot match, the same shape the previous sweep hit with `player1Votes`.

**One leftover probe account** (`lm-mt0skyg3`) from a Laugh Meter check that threw before its cleanup ran, removed. A live check that dies mid-run leaves production data behind and the scheduled jobs will act on it — that has already happened once here.

## The finalize sweep, extracted (2026-08-18) — and the bug it immediately found

`finalizeExpiredMatches` is the production path that settles every ranked match, and it has the worst track record in this project: its query needed a composite index that was never declared, so it threw on every run for the project's entire life, swallowed by the scheduler's own try/catch.

**The scan built specifically to catch that class of failure could not see it.** `functions/live/scheduledJobScan.js` invokes each job by requiring its module — and this job's body lived **inline in `index.js`**, so it had no module to require and was simply absent from the list. Twelve jobs reported working while the thirteenth, the one that motivated the tool, had never been run by anything.

- **Extracted to `functions/finalizeSweep.js`** so it can be RUN rather than merely deployed. This is not a tidiness argument: a scheduled job that cannot be invoked outside its schedule is a job that will only ever be tested in production, by nobody.
- **The scan now asserts its own coverage** — it reads every `exports.X = onSchedule` out of `index.js` and fails on anything missing from its list. Without that, the scan quietly shrinks every time a job is added, while continuing to print an all-clear. **A scanner that cannot tell you what it is NOT looking at is worse than no scanner.**

**Running it for the first time immediately surfaced a real production bug: 6 matches examined, 0 finalized, 6 throwing.** `finalizeMatch` threw `Missing user doc` whenever either player's account had been deleted.

- **This is not a test artifact — it is the documented CCPA behaviour.** Account deletion deliberately KEEPS the match document while removing the user, precisely so the surviving opponent's rating history is not destroyed by somebody else's erasure request. So **every account deletion permanently jammed the sweep**: the match could never settle, was re-examined and re-thrown every hour forever, and the result was never recorded for the player still here. The document was being kept to protect a history that was then never written.
- **Fixed in two halves.** Pairing now stamps `player1Rating`/`player2Rating` on the match, because by finalization time either player may be gone and their rating is otherwise unknowable — and finalization treats a missing user document as a deleted account rather than an error, writing to whoever survives.
- **No rating is fabricated.** Elo is only meaningful relative to a KNOWN opponent, so a match with no stamp (everything predating this) still finalizes and records its result but applies **no** rating change. A guessed opponent rating could hand somebody a large undeserved gain or loss, which is worse than no change.
- **Nothing is written under the deleted account**, including `ratingHistory` — a subcollection write would resurrect personal data beneath a document erased on request, which is exactly the orphan class the deletion flow already had to be fixed once for missing.
- **A REGRESSION I INTRODUCED AND THE REGRESSION SUITE CAUGHT**: the first version of the stamp referenced a `user` variable not in `pollMatchmaking`'s scope, and read `paired.rating` for the *opponent* when `paired` is a spread of the CALLER's own queue entry. Pairing broke completely — and the symptom was only "no pairing", because the `catch` around the match write reports `e.message` without the stack. `attemptPairing` now carries `opponentRating` out of the queue transaction (the one place both ratings are visible at once), and that catch now logs the error itself.
- **Verified**: 11 live checks in `functions/live/deletedPlayerChecks.js` covering both the stamped and unstamped cases, the six real jammed matches now settling, and the core-loop regression extended to pin the stamp (22 checks, green).
- **One check initially failed for the wrong reason** and was corrected rather than the code: a survivor beating a departed 1600-rated opponent gained 8 points, which looked low until it was recognised as the vote-confidence discount (3 ballots against a threshold of 10) doing exactly its job. The assertion now compares against what an equal-rated opponent would pay, rather than a hardcoded number that was silently testing the confidence curve.

## Live Tournaments — DECIDED (2026-08-18), build in progress
- **Format**: tournaments become **LIVE** — everyone online at once, matches played in real time, **live voting** with the result landing in about a minute, and the bracket advancing immediately. The existing **async** format stays in the code and keeps working; live is a second format, not a replacement.
- **Streaming — DECIDED**: matches are watchable **in-app** via a proper CDN (Cloudflare Stream or Mux), and **YouTube gets the edited highlights afterwards**, not the live feed. Rationale: a public live broadcast removes all three of the safeguards that currently exist — the pre-publication human review gate, the platform-policy screening step, and the takedown window — and a live moment cannot be unpublished. In-app viewers are signed-in, age-verified and have consented to the content policy, so the live-event energy is kept without broadcasting unscreened content to the open internet. A public live stream can be revisited once there is real experience of what comes out of people's mouths.
  - **Do NOT put spectators in the Agora channel as audience members.** Agora bills per participant-minute, so viewers scale the bill linearly — 500 viewers on a 30-minute final is roughly $60. One encode pushed to a CDN bills the push, not the watchers.
  - **Blocked on the developer creating a CDN account** (Cloudflare Stream is the simpler of the two: flat per-delivered-minute pricing, live included, no separate encoding bill). Everything not touching the stream is buildable meanwhile.
- **Schedule — DECIDED**: live tournaments get **their own scheduled slot (weekends)**, not the Sixes and Sevens hour. Bigger, rarer, promotable as an event; the tradeoff accepted is turnout risk, since it asks people to show up at a time they are not already showing up.
- **Live voting is a genuine STRENGTH rather than a compromise**, and it is worth understanding why. Judging liquidity is this app's hardest problem everywhere else — a match closes with few ballots and vote confidence discounts the result. A live tournament has the audience *already assembled*, so a minute of a full room can carry more ballots than a quiet day does.
- **THE TRAP THIS OPENED, found and closed before building anything on it**: the objection window was defined as "until voting closes". A one-minute live vote window would therefore have given a player **sixty seconds** to decide whether video of themselves may be published — the one place in this app where rushing someone is genuinely unfair, and worse now that withdrawing by preference only works before a clip goes public, because missing the minute leaves claiming harm as the only route.
  - **Fixed by splitting the two clocks.** `voteWindowMs` is now stamped per match (bounded, defaulting to the standard day) and `objectionWindowEndMs` is a **separate function that always returns a full day** regardless of the stamp. Voting can be as short as a live show needs; the chance to stop a clip cannot shrink with it. Publishing, takedown and clip delivery are all gated on the objection window; the judge feed's countdown and the vote reminders correctly still use the voting one.
  - Pinned by tests asserting the objection window ignores the stamp entirely, and that a nonsense stamp falls back rather than holding a live round open forever.
- **Money — DECIDED**: subscription stays on Play Billing (a recurring digital subscription is unambiguously a digital good; IAP is mandatory and the 15% is not optional). **Entry fees go through the developer's own processor** (~3% rather than 15%), which is how cash-prize contest apps normally operate — conditional on the app being classified as a real-money contest app, which is an approval process with Google plus geo-restrictions, and which does not bite while prizes are points-only.
- **SERVER CORE BUILT (`functions/liveTournament.js`)**: scheduled start, check-in, golden-parachute cancellation, and a once-a-minute sweep that starts tournaments whose time has come. Deployed and verified against the real backend (14 live checks, 20 local).
  - **THE BRACKET IS BUILT FROM WHO CHECKED IN, not from who entered.** Building from all entrants and forfeiting the absentees would produce a first round largely of walkovers - not a show, and a waste of the time of the people who actually turned up. Verified live: five entrants, four check in, the bracket contains exactly those four and the absentee simply is not in it.
  - **The golden parachute is reused unchanged**, just counted on arrivals rather than entries: too few present cancels and refunds. Someone who paid and did not appear is already covered by the existing no-show rule.
  - **Check-in opens 15 minutes before and closes exactly at the start**, because it has to mean "I am here now" rather than "I was here at some point this afternoon". Both boundaries are pinned by tests - a window that opens a minute late costs a player their place in a bracket built from arrivals, and nobody would see an error.
  - **Live rounds are measured in MINUTES (10 by default), not the async format's hours.** A live bracket that waits an hour for one person has stopped being live for everyone else. Every timing is a bounded per-tournament override, since these documents are hand-edited in the console - a zero-length round would forfeit the whole bracket the instant it opened.
  - **Settlement is client-nudged and server-verified.** The once-a-minute sweep is the backstop, but a live audience watching a countdown hit zero should not then wait up to a minute - so the client asks the moment its timer expires and the server independently re-checks the window before acting. Nobody can rush a result by asking early.
  - **The async format is untouched.** `format: "live"` selects the new path; everything else keeps the 24-hour windows it had.
  - **ROUND ADVANCEMENT IS NOW FORMAT-AWARE, and this was the failure that would only have appeared on the night.** Round one would start with its ten-minute window, everyone would play, and round two would open with the ASYNC format's twenty-four-hour window - so the show would simply stop after the first round with the audience still sitting there. Nothing errors; the bracket just waits until tomorrow. `applyResultToBracket` now takes an optional millisecond window and `recordTournamentResult` passes it only for live tournaments, so the async path is byte-for-byte unchanged. Verified live: a live bracket's round two opens with a minute-scale window while an async one still opens with its full day.
  - **A live match stamps its own short `voteWindowMs` at creation**, so the crowd's verdict lands in about ninety seconds. The objection window is untouched by this and stays a full day.
  - **The per-minute sweep also forfeits expired live rounds.** The existing forfeit sweep is generic over `windowEndMs` so it already handled live rounds correctly - but it runs every thirty minutes, and a ten-minute round cannot wait that long for a no-show. Both are idempotent, so running it from two schedules costs a duplicate read at worst.
  - **CLIENT: `LiveCheckIn`** on the tournament detail screen - a countdown, a check-in button that unlocks fifteen minutes before the start, and one line saying the consequence *before* it happens ("the bracket is built from whoever has checked in when it starts - miss it and you are not in it"). Renders nothing at all for an async tournament. The fifteen-minute lead is mirrored from the server constant, because a screen offering a button the server refuses reads as broken rather than as early.
  - **VERIFIED ON A DEVICE.** All four states of the check-in card were walked through against real seeded tournaments: too early (plain card, "Check-in opens 15 minutes before"), open but not entered, open and entered (live countdown ticking, consequence line, enabled button), and checked in ("You are checked in"). Check-in wrote through to Firestore via the real callable.
    - **One flaw found only by looking at it**: when check-in was open but the viewer had not joined, the card said "Check in now" while the only button on screen said Join. A small contradiction, and small contradictions are what make an app feel unfinished. A non-entrant is now told "Join, then check in to play" instead.
- **SPECTATING — DECIDED AND BUILT ON AGORA, NOT A CDN (2026-08-18), reversing the earlier CDN choice.** The developer tried to set up Cloudflare Stream and could not find the token screen; the walkthrough was written from memory rather than checked, which wasted their time. The right response turned out not to be better instructions but **removing the dependency**: Agora is already integrated, needs no vendor account, no card and no API token, and costs roughly $6 for a tournament with fifty viewers. The saving from a CDN was pennies on events that do not exist yet.
  - **The swap is made cheap in advance rather than deferred.** Playback sits behind a `SpectatorService` interface (`lib/core/services/spectator_service.dart`) with `AgoraSpectatorService` as the only implementation - the same pattern, and the same reason, as `VideoCallService` wrapping Agora. Moving to Cloudflare Stream or Mux later is one new class, not a rewrite of any screen. **Revisit it when a real event draws a few hundred concurrent viewers**, since Agora bills every participant including audience and a CDN bills per delivered minute.
  - **SPECTATING IS A NARROWER DOOR THAN THE PLAYER TOKEN PATH, deliberately.** `generateAgoraToken` refuses a token for any match the caller is not playing in - a fix made specifically to stop anyone dropping in on a stranger's live battle - and spectating must not reopen it. Three conditions, all required: the match belongs to a tournament, that tournament is `format: "live"`, and it is `in_progress` right now. An ordinary ranked match, a friend battle and an async tournament match are all refused. Someone who entered a live tournament chose to perform in front of an audience; nobody else did.
  - **The token is a SUBSCRIBER token, and that is the enforcement rather than a detail** - a publisher token would let a "spectator" broadcast their own camera into somebody else's bracket match. The client also sets the audience role and explicitly publishes nothing, but the token is what Agora actually enforces against a modified client.
  - **Spectator Agora uids are derived from the account uid and start at 1000**, so they can never collide with the players' fixed 1 and 2 (which the recording layout names by uid) and one person reopening the screen rejoins as the same participant rather than accumulating a crowd of ghosts - which would be billed.
  - `liveMatchesFor` lists what is actually playable to watch in the current round, so the client offers a list rather than requiring somebody to know a match id.
  - **Verified**: 12 checks against the deployed backend, including that an ordinary ranked match between the same two players is still refused, and 14 local tests. **NOT yet verified on a device** - the viewer screen is built and analyzes clean but no real stream has been watched.
  - **THE WAY IN — `WatchLiveList` on the tournament screen.** Without it every other piece of live tournaments could be perfect and nobody would watch a single battle, because the only route to a viewer was already knowing a match id. Same class of gap as the report button that could only be reached after finishing a match, and the block list nothing could write to: built, tested, unreachable. It polls every fifteen seconds rather than opening a Firestore listener per matchup, since the list changes a handful of times a round and viewers keep the screen open for an hour. It distinguishes "Battling now" from "Waiting for players", because tapping into a waiting room feels broken if you expected a fight.
  - **LIVE VOTING — `LiveVotePanel`, and this is the payoff of the whole format.** It appears by itself under the video the moment a battle ends, counts the short window down second by second, and moves through ballot -> counting -> verdict. Judging liquidity is the app's hardest problem everywhere else; here the crowd is already assembled and has just watched the thing, so ninety seconds of a full room can carry more ballots than a quiet day does.
    - **The tally stays hidden until you have voted**, exactly as on the ordinary vote screen - seeing who is ahead before judging biases the judgement.
    - **A tie says "Draw - nobody took it"** rather than showing nothing, because the tie rule is a real outcome (no rating change) rather than a missing result.
    - **The vote session covers the whole event.** One CAPTCHA buys twenty-five votes for twenty minutes, so a viewer solves it once on the Judge tab and then votes through a bracket uninterrupted - a checkbox between every battle would be fatal to a live show. If the session is missing the panel says exactly that rather than showing a generic failure.
    - The four-second minimum gap between votes is comfortably clear of a live bracket's pace, so it never bites a genuine spectator.
  - **VERIFIED ON A DEVICE, end to end bar the video itself.** With a real live tournament staged on the backend: the "On now" list showed "PlayerOne vs PlayerTwo - Battling now", tapping it opened the viewer and joined the channel as audience, ending the match made the ballot appear by itself with a live countdown ("Who won? 167s left"), a vote landed, the tally unlocked and updated live to 1-0 ("1 person has judged this"), and finalizing produced "PlayerOne takes it." The same finalize advanced and completed the bracket off that real ballot.
    - Not verified: the video pixels. That needs two devices publishing into the channel and a third watching, which one emulator cannot stage. The rendering path is the same `AgoraVideoView` machinery already proven in ordinary matches.
    - **A REAL GAP THE TEST EXPOSED, now fixed.** Watching the placeholder screen, there was no way to tell "two players have not started yet" from "Agora rejected the token" - because joining succeeds locally and is accepted or rejected ASYNCHRONOUSLY, and nothing surfaced the rejection. The viewer would have waited forever on a stream that was never coming. `SpectatorService` now exposes a `failure` channel, the Agora implementation reports invalid and expired tokens through `onError`/`onRequestToken`, and the viewer shows that instead of an eternal "waiting". Exactly the silent-failure class this project keeps meeting, caught only by looking at the screen and asking which of the two states it was.
  - **STILL TO BUILD**: nothing blocking. The remaining unknown is a real event with real people - two devices publishing while a third watches, which is on the first-live-event checklist in LAUNCH_WATCHLIST.md.
- **ENTRANT COUNTS ARE HIDDEN FROM PLAYERS — DECIDED (the developer's proposal) AND BUILT.** The tournament screen no longer shows "Entrants: 3 (min 4)". Players get a phrase instead: "Filling up" or "Ready to run", and the developer sees the real number behind `AdminOnly`.
  - **The reason is cold start.** "3 entrants" reads as dead and stops the fourth person entering, which is exactly the tournament that then cancels for want of them. With a **fixed** prize nobody needs the number to know what they are playing for - every raffle and contest works this way.
  - **THE CONDITION THIS DEPENDS ON, and it is load-bearing: the prize must be FIXED.** The moment a prize becomes a share of the pool, hiding the entrant count means entrants genuinely cannot evaluate what they are buying, which stops being quiet and starts being deceptive. If prizes ever go pari-mutuel, the count has to come back.
  - **What is deliberately NOT hidden is the cancellation risk**, which is the entrant's real exposure - it is stated in words ("this only runs if enough people enter, and if it does not, entry is refunded") rather than implied by a number.
  - Only two open-state phrases exist, so nobody can infer the exact count by watching the wording change as people join.
- **STILL OPEN**: entry pricing (members first free then $5, non-members $15 was proposed) and the prize model - both blocked on a payment processor rather than on a decision. **The per-round prize math was corrected**: a single-elimination bracket of N players has N−1 matchups, so paying P per round won costs `P × (N−1)` against revenue `F × N` — profit is `N(F−P) + P`. At $5 entry and $5 per round that is **$5 total whatever the size**, not half; taking half requires the per-round prize to be half the entry fee. Free entries plus per-round cash prizes is a guaranteed loss and is exploitable.

## Matchmaking Queue Architecture — DECIDED
- Firestore (the primary planned database) is not well-suited to real-time "who's currently waiting to be matched" queue logic — it's built for document storage, not low-latency ephemeral state.
- **DECIDED**: use **Firebase Realtime Database** (a separate, complementary Firebase product optimized for live/ephemeral state) specifically for the matchmaking queue, while everything else (user profiles, matches, tournaments, etc.) stays in Firestore as originally planned.
- **IMPLEMENTATION STATUS — BUILT, deployed, and verified end-to-end against the real backend.** This closes the largest remaining functional gap in the app: before this, there was no way to be paired with a stranger at all, since every match joined a single hardcoded `'test-channel'`.
  - **The RTDB instance had to be created out-of-band.** `firebase database:instances:create` refuses until a default instance exists, and `firebase init database` is interactive, so it was created via the Firebase Database Management REST API (`POST firebasedatabase.googleapis.com/v1beta/projects/{p}/locations/us-central1/instances`) using the website's existing Admin service-account key. That first required a **one-time manual enable of the Realtime Database Management API** in the GCP console — the developer had to click it, since the service account lacks `serviceusage.services.enable`. Same class of one-time console step as Firestore, Storage, and Cloud Vision before it. Instance URL: `https://the-bully-league-default-rtdb.firebaseio.com`, region `us-central1`.
  - **Queue shape**: `matchmakingQueue/{mode}/{uid}` — one queue per mode, so an exhibition player is never paired into a rated match. `database.rules.json` **denies all client access to the entire tree**; only the Cloud Functions (Admin SDK, which bypasses rules) ever touch it. That's deliberate and load-bearing: a queue entry carries the player's real rating, tier, and block list, so a client-written entry would let a modified client claim any rating it liked and hand-pick opponents.
  - **Three callables drive it** (`functions/matchmaking.js`, exported from `index.js`): `enterMatchmakingQueue` (builds the entry from the caller's real Firestore user doc, refuses non-`active` accounts), `pollMatchmaking` (the pairing attempt), `leaveMatchmakingQueue` (idempotent).
  - **The client POLLS rather than subscribing to RTDB** — an explicit design choice, not an oversight. The tier-widening rule is time-based, so something has to re-attempt pairing on a timer regardless; polling makes that the same mechanism instead of a second one. It also keeps `firebase_database` off the Flutter side entirely, avoiding another Android dependency in a toolchain this doc documents as fragile (the AGP pin, the `permission_handler`/`image_picker` conflicts). Cost is one invocation per waiting client every 3s — fine at private-beta volume; the upgrade path if that ever matters is an RTDB listener for the *notification* only, keeping these callables for the pairing itself.
  - **Pairing runs as a single RTDB transaction over the whole per-mode queue node.** Transacting on the parent (rather than per-entry) is what makes the two-sided claim atomic — two separate single-entry transactions could interleave into A-claims-B while C-claims-A. The documented scaling limit is that every attempt reads and rewrites that node; sharding by tier band is the natural fix later.
  - **Rules implemented, matching the decisions already in this doc**: same-tier first, widening by ±1 tier per 30s of waiting so nobody waits forever; two-way blocking (a block is honoured from *either* side, or it would be useless); repeat-opponent cooldown as a **preference, not a filter** (falls back to a repeat rather than stranding the only two people in the queue, per the existing decision that availability takes priority); closest-rating selection with longest-waiting as the tie-break; and pruning of entries abandoned by a crashed client so they can't be paired against.
  - **`recentOpponentIds` is now actually written** (by `completeMatch`, as a `{opponentUid: timestampMs}` map), which is what makes the cooldown real rather than schema-only. The code tolerates the legacy plain-array shape too.
  - **Match documents moved server-side, and this is a real security tightening.** They're now created by `pollMatchmaking` at *pairing* time with `status: 'pending'`, and flipped to `completed` by a new `completeMatch` callable. `firestore.rules` for `matches/{matchId}` went from "either participant may create" to **`allow write: if false`**. The old arrangement let a modified client invent a match between arbitrary players and declare it finished — which is the entry point to the voting pipeline and, for ranked, to real Elo changes, i.e. exactly the class of sensitive write the Security & Compliance Baseline says belongs behind a Cloud Function.
  - **Because match docs now exist before a match is played, everything downstream had to learn about the lifecycle**: `castVote` refuses anything not `completed`; `finalizeMatch` settles a still-`pending` match found by the hourly sweep as `abandoned` with no winner and no rating change (safe, because the sweep only looks at documents already older than the full 24h vote window, so nothing in progress can be caught); and the website's Recent/Trending feeds filter to `status == 'completed'` so in-progress and abandoned matches never surface publicly. The two feed queries needed new composite indexes (`firestore.indexes.json`, previously empty).
  - **`generateAgoraToken` now validates the channel**, closing a gap its own doc comment had flagged as acceptable only while every match shared a test room. Exactly two shapes mint: `precheck_{callerUid}` (the caller's own solo pre-match camera/mic check) and `match_{matchId}` where the caller is one of that match's two players and it hasn't ended. Without this, any signed-in user could mint a token for any channel name and **drop in on a stranger's live match uninvited** — a real eavesdropping hole the moment channels stopped being a shared test room.
  - **The pre-match check now joins its own solo `precheck_{uid}` channel** rather than the real match channel, and runs BEFORE queueing rather than after. Both orderings satisfy "both users must pass this before the match starts"; doing it first means someone sorting out their lighting or a denied permission isn't burning an already-paired opponent's time.
  - **A race fix from step 9a became structurally unnecessary.** Live in-match frame sampling previously couldn't start until an `'identity'` data-channel message delivered the opponent's Firebase uid, because the auto-filed content-violation report needs someone to file against. The pairing now supplies that uid before `MatchScreen` is even built, so sampling starts at join and the race is impossible by construction rather than merely ordered around. The `'identity'` and `'matchSaved'` messages are gone. Violation-ended matches now also settle explicitly as `abandoned` (and the auto-filed report finally carries a real `matchId`, which used to be `null` because nothing was written until verdict time — which a violation never reached).
  - **Testing — two layers, both real.** (1) `functions/test/matchmaking.test.js` runs the pairing rules as pure functions with no emulator or credentials (21 checks, including **2,000 randomised concurrent-queue trials** asserting no player is ever double-booked and every match has exactly two mutually-agreeing participants). This deliberately repeats the approach that caught the tournament bye bug before it reached a device. Run with `node test/matchmaking.test.js` from `functions/`. (2) A scripted end-to-end run against the **deployed** backend with two genuine signed-in accounts confirmed the whole loop: one player queues and correctly stays searching; the second queues and pairs; the first's next poll finds the *same* match rather than creating a second; the document exists as `pending` with both players; token minting succeeds for one's own channels and is **refused** for another user's pre-check channel, for the old `test-channel`, and for a finished match; voting is refused mid-match; `completeMatch` settles it and a duplicate call is a no-op; and the cooldown record is written.
  - **Real bug found by live testing and fixed**: `enterQueue` originally rejected anyone whose user document didn't say `accountStatus === "active"`, which **locked every pre-Build-Order-step-9 account out of matchmaking entirely** — accounts created before that step introduced the field have no value at all. Caught on a real device: `PlayerTwo` (a legacy test account, `accountStatus` genuinely `undefined` in Firestore) hit "This account can't join matches right now" at the queue, while the newer `SeventhVoter` sailed through. This is the exact same trap `firestore.rules` already documents for direct field access on legacy documents, and it was also inconsistent with the app's own ban gate (`lib/app.dart` checks `== 'banned'`, not `!= 'active'`). Fixed so an **absent** status counts as active and only an explicit non-active value blocks; a banned account is still refused because its status is explicitly `'banned'`. Covered by three regression checks in the test file.
  - **Live app verification — COMPLETE, two real devices, whole loop.** Two emulators signed in as genuinely different accounts (`SeventhVoter` 1200 and `PlayerTwo` 1214, both Average Joe so same tier) each went Home → recording consent → pre-match check → queue, and **paired with each other**. Confirmed at every stage: the pre-match check joins its own solo `precheck_{uid}` channel with a real server-minted token (Agora logged `connectionChangedJoinSuccess` on `precheck_ZwqzgXjtme…`, direct proof the tightened `generateAgoraToken` accepts a legitimate pre-check channel); the matchmaking screen polls with the tier-widening message updating live as the wait grows; each device then showed the *other* player's bio reveal (PlayerTwo's device rendered SeventhVoter's real profession/education/hometown/interests; SeventhVoter's device correctly rendered the empty-profile fallback copy, since PlayerTwo has no profile); tapping Ready flipped that device to "Ready - waiting for opponent"; and both landed in `MatchScreen` **on the same `match_{matchId}` channel with bidirectional video actually flowing** — each screen showed the other's camera feed with its own as picture-in-picture, and the "End My Turn" button appeared only on the device whose turn it was. The match then played to its verdict and the client settled it server-side: the document came out `status: 'completed'`, `readyPlayerIds: [SeventhVoter, PlayerTwo]`, `completedAt` set.
  - **A testing trap worth remembering**: one earlier run looked like a real bug — one device sat in the bio reveal while the other jumped straight into the match. The cause was that an `adb install` inside a polling loop had silently not taken, leaving that device on the **previous build** (which had no bio reveal). Confirmed by comparing `dumpsys package … lastUpdateTime` across both devices, which differed by a day. When two devices behave inconsistently, check the installed build timestamps before debugging the code.
  - **Minor UI issue seen and left alone**: `PreMatchScreen` overflows by 28px on a 320×640 screen (Flutter's yellow-and-black overflow banner). Only reproduced on an unusually small emulator, and the debug-only "Skip mic check" button is part of what pushes it over, so it likely won't appear on a real device or in a release build — but it's a real layout fragility worth a look.
  - **Notable deviation from this doc's own expectations**: the four new 2nd-gen functions did **not** need the manual Cloud Run "Allow public access" fix that every previously-deployed callable required. Verified rather than assumed — an unauthenticated POST to each returned the function's own `{"status":"UNAUTHENTICATED","message":"Must be signed in."}` (the app-level `request.auth` gate) rather than a Cloud Run-level 401. So `firebase deploy` set the IAM binding correctly this time. Worth checking the same way rather than reflexively applying the manual fix on future deploys.
  - **Built immediately after, in follow-up passes**: the **pre-match bio reveal**, **skip/decline**, and the **match-found push notification** — see the Core Match Flow section for each one's status. Still NOT built: the gate requiring a few exhibition matches before Ranked unlocks (there's no `exhibitionMatchesPlayed` counter to gate on). Ranked and Exhibition are both selectable from Home right now with no unlock requirement.

## Tech Stack (Decided)
- **Frontend**: Flutter (cross-platform, Android-first build, iOS later). Chosen over React Native for native performance (important for video) and Windows-friendly Android tooling.
- **Backend**: Firebase — Auth (phone/email/password), Firestore (database), **Realtime Database (specifically for the live matchmaking queue — see Matchmaking Queue Architecture above)**, Cloud Functions (server-side logic — also used to guard sensitive writes like rating/points, see Security & Compliance Baseline), Cloud Storage (recorded videos, avatars), Cloud Messaging (push notifications), **Firebase Analytics (DECIDED — free, built into existing stack, tracks usage data needed to actually tune the many "adjust later based on real data" decisions throughout this plan: round length, points balance, tier thresholds, etc.)**. Chosen specifically because developer has no backend experience — removes need to run/manage own servers.
- **Live video**: Agora (agora_rtc_engine Flutter SDK). Chosen over LiveKit for better beginner tutorials/examples and generous free tier (~10,000 min/month).
  - **IMPORTANT ARCHITECTURE RULE**: Video provider logic MUST be isolated behind an abstract `VideoCallService` interface (see Architecture below) so Agora can be swapped for LiveKit or another provider later without touching UI/match-flow/ranking code. Do not call Agora SDK directly from UI widgets — always go through the service interface.
  - **Agora project is token-secured (confirmed via testing), NOT App-ID-only** — `joinChannel` with an empty token silently never completes (no success, no error callback — just hangs). **RESOLVED**: real server-side token generation is now built and live — `functions/agoraToken.js` uses the `agora-token` npm package's `RtcTokenBuilder.buildTokenWithUid` (uid 0 = wildcard, matching the client's `joinChannel(uid: 0)` calls) to mint a real, signed RTC token per join, exposed via the `generateAgoraToken` Cloud Function (App Certificate stored as the `AGORA_APP_CERTIFICATE` Firebase secret, never shipped to the client — same pattern as `castVote`'s Turnstile secret). `PreMatchScreen` and `MatchScreen` both call a small `fetchAgoraToken(channelName)` helper (`lib/core/services/agora_token_service.dart`) instead of using a hardcoded temp token. Verified live end-to-end after fixing two real issues:
    1. **The first deploy used the wrong Agora project.** The App ID hardcoded in `agora_config.dart` and `agoraToken.js` (`9d645e46aae346dda7cf6485eb74ca75`) turned out to belong to Agora's auto-created "Default Project," not the intentionally-named "The Bully League" project — the App Certificate initially provided was for the latter, so every generated token failed client-side with `ErrorCodeType.errInvalidToken` even though the token-building code itself was verified correct (decoded a generated token locally and confirmed it round-trips through `agora-token`'s own `AccessToken2` parser with the right App ID/channel/privileges, matching the package's own test vectors byte-for-byte). **Decision**: switched the app to "The Bully League" project (App ID `e5f9f9c0aa48408289d9e91456905955`) rather than hunt down the Default Project's certificate — functionally the two are interchangeable, but the properly-named project is less confusing going forward. Both `agora_config.dart`'s `agoraAppId` and `agoraToken.js`'s hardcoded `AGORA_APP_ID` were updated together (they must always match, by design — see the security note in `agoraToken.js`).
    2. The new `generateAgoraToken` function needed the same Cloud Run "Allow public access" manual fix as every other 2nd-gen function deployed this project (see the Security & Compliance Baseline note below on why this is expected/safe).
    - **RESOLVED/REMOVED**: the old hardcoded `agoraTestChannelToken` in `agora_config.dart` and the orphaned, unreachable `CallTestScreen` from Build Order step 2 (its only reference) have both been deleted. They were already dead code, and the matchmaking work made them definitively non-functional — `generateAgoraToken` now refuses to mint a token for `test-channel` at all, so that screen could no longer have worked even if it were reachable.
  - **Android toolchain is PINNED below the project's Flutter-default versions specifically for Agora compatibility** — do not "helpfully" upgrade these without re-testing Agora:
    - AGP (`com.android.application`) pinned to **8.9.1** (bumped from the original 8.7.3 at Build Order step 9a - `image_picker_android`'s AndroidX transitive deps, e.g. `androidx.activity:activity:1.12.4`, require AGP 8.9.1+, which 8.7.3 didn't satisfy). Confirmed live that 8.9.1 does NOT reintroduce the Agora manifest-namespace collision described below - the constraint is specifically "below AGP 9.x," not "exactly 8.7.3," so there's room to move within the 8.x line if a future dependency needs it. AGP 9.x's stricter manifest-namespace enforcement makes `agora_rtc_engine` 6.6.3's own dependencies (`iris-rtc` vs `agora-special-full`, both declaring the same `io.agora.rtc` manifest package) a hard build failure. AGP 8.x only warns.
    - Kotlin Gradle Plugin pinned to **2.1.0** (paired with the AGP downgrade).
    - `compileSdk` pinned to **36** (plain int), not 37 — this SDK environment only ships API 37 under the new `android-37.0`/`android-37.1` minor-version naming, which AGP 8.7.3 (predates that scheme) cannot resolve in any form (tried both integer and string `compileSdkVersion` overrides).
    - `permission_handler` was originally **removed** as a dependency — `permission_handler_android` 14.0.0 hardcoded `compileSdk = 37`, incompatible with the AGP 8.7.3 pin that existed at the time. **RESOLVED**: re-added (`permission_handler: ^12.0.1`) after the AGP bump to 8.9.1 (Build Order step 9a, for `image_picker`) changed what `flutter pub get` resolves — it now pulls `permission_handler_android` 13.0.1 instead of 14.0.0, which only needs Android SDK Platform 35 (auto-installed by the build), not the problematic 37. `PreMatchScreen` now requests `Permission.camera`/`Permission.microphone` via `[...].request()` before `VideoCallService.initialize()` acquires the camera/mic, and shows a distinct error UI with an "Open App Settings" button (`openAppSettings()`) if either is denied, rather than silently failing. Verified live on a real (non-emulator-pre-granted) permission flow: revoked both permissions via `adb shell pm revoke`, confirmed the real OS prompts appear correctly branded ("Allow The Bully League to take pictures and record video?" / "...to record audio?"), and that granting both correctly proceeds into the normal camera-preview/mic-check UI. The denial path (error text + "Open App Settings" button) was verified by code inspection rather than a second live repro, after the same emulator that had earlier OOM-killed a foreground process (see the visual-moderation testing notes) started taking 60+ seconds on cold starts mid-session — not worth fighting further given the underlying permission-request mechanism was already proven live.
- **State management — DECIDED: Provider.** Chosen over Riverpod specifically to avoid stacking a fourth new paradigm on top of Flutter/Firebase/Agora, all being learned simultaneously — Provider has a gentler learning curve and is officially sufficient for an app of this complexity per Flutter's own docs. Migrating to Riverpod later, if ever needed, is a contained refactor, not a costly foundational change like the framework/backend picks.
- **Crash reporting — DECIDED**: Firebase Crashlytics (free, integrates with existing stack) — automatic crash detection/reporting.
- **Theming — DECIDED**: support both dark and light mode, DEFAULT to dark mode (fits social/entertainment app conventions — TikTok/Instagram/Discord all lean dark-first — and suits video-heavy content).

## Project Folder Structure
```
lib/
  main.dart
  app.dart                    // root widget, routing setup

  core/
    services/
      video_call_service.dart       // ABSTRACT interface — UI talks only to this
      agora_video_service.dart      // Agora implementation of the interface
      auth_service.dart
      age_verification_service.dart // Play Age Signals wrapper

  models/
    user_model.dart
    match_model.dart
    tournament_model.dart

  screens/
    auth/
      signup_screen.dart
      login_screen.dart
    home/
      home_screen.dart
    match/
      pre_match_screen.dart   // camera guide, lighting/audio checks
      match_screen.dart       // the actual roast battle UI, round timer, mic mute logic
      voting_screen.dart
    profile/
      profile_screen.dart
    tournament/
      tournament_list_screen.dart

  widgets/
    (reusable UI components)
```

**Design principle applied throughout**: any risky/replaceable external dependency (video provider, and eventually payment processor, push notifications, etc.) should be wrapped behind an abstract interface in `core/services/`, with screens only ever talking to the interface — never directly to a third-party SDK. This is what makes providers swappable later without a rewrite.

## Firestore Data Model (starting schema, not final)
```
users/{userId}
  - username, email, phoneNumber
  - accountTier: "spectator" | "battler"  // spectator = lightweight signup; battler = full profile/approval flow
  - ageVerified: bool (from Play Age Signals — do NOT store actual birthdate)
  - createdAt  // also used for account-age vote-weight gating (min 24-48h before full-weight votes)
  - rating: number (chess-style Elo rating, invisible plumbing — see Laugh Meter)
  - rankTitle: string (one of the 10 ranks: Average Joe...GOAT — computed from rating threshold + rankedMatchesPlayed)
  - rankedMatchesPlayed: number (used for the "minimum matches per tier" gate, separate from rating)
  - lastSeenRankTitle: string (used to detect rank-up/rank-down since last login, to trigger the popup)
  - wins: number, losses: number (ranked matches only)
  - points: number (cosmetic-unlock currency, only ever increases — separate from rating)
  - skipsUsedToday: number (resets daily, max 2-3 skips/day)
  - blockedUserIds: [array]
  - referredByUserId: string | null (who referred this user, if any)
  - referralRewardGranted: bool (prevents double-granting the referral bonus — set true only once referred friend completes approval + first match)
  - tutorialCompleted: bool (one-time onboarding gate)
  - knownDeviceIds: [array] (logged for multi-account collusion detection — see Multi-Account/Collusion Prevention; flagging only for V1, not auto-blocking)
  - recentOpponentIds: [array with timestamps] (used for repeat-opponent matchmaking cooldown)
  - isPremiumSubscriber: bool
  - freeTournamentEntriesRemainingThisMonth: number (premium perk, resets monthly)
  - avatarUrl
  - accountStatus: active/banned/flagged
  - profile: {
      profession, education, hometown, interests   // required at signup
      relationshipStatus, pets, favoriteFood         // optional
      ammoText                                       // optional free-text: embarrassing/shareable info
      photoUrls: [array, min 5 required]             // each must pass visual moderation before acceptance
    }
  - approvalStatus: pending/approved/rejected  // manual review gate for V1, see User Profile System notes

config/matchSettings  — BUILT, as a Firestore doc (see note below)
  - roundCount: number (default 3)
  - roundLengthSeconds: number (default 15)
  - countdownSeconds: number (default 5)
  - bioRevealSeconds: number (default 60)
  - perMode: { exhibition: {...}, ranked: {...}, tournament: {...} }

matches/{matchId}
  - player1Id, player2Id
  - mode: exhibition/ranked/tournament
  - status: pending/in_progress/completed/disqualified
  - rounds: [ { playerTurnId, videoClipUrl, startTime } ]  // 5 entries
  - disqualifyReason: null/lighting/audio/etc (TECHNICAL quality only, not content)
  - createdAt, completedAt

votes/{matchId}/ballots/{voterId}
  - votedForPlayerId
  - timestamp
  - write-locked after 24hr voting window closes

tournaments/{tournamentId}
  - name, description
  - entryFee: number | null  // DECIDED: default/starting entry fee around $5, but must be adjustable per-tournament (admin sets fee at creation, not a fixed platform-wide constant)
  - prizeType: "points" | "cash"   // cash disabled/inactive until legally activated per state
  - prizeValue: number
  - eligibleStates: [array of state codes]  // geofencing list, must be editable config not hardcoded
  - bracketStructure, startDate, status

reports/{reportId}
  - reporterId, reportedUserId, matchId
  - reason, status: pending/reviewed/actioned
  - moderatorNotes

tournaments/{tournamentId} (extended)
  - format: "async" // rolling bracket — DECIDED, players complete their match anytime within a window, not a scheduled live event
  - bracketType: "single_elimination" // DECIDED for V1 — simpler logic, faster completion, matches async format. Double elimination flagged as a possible V2 enhancement.
  - seeding: "random" // DECIDED — chosen as most fair; means byes must be handled for non-power-of-2 entrant counts since bracket size is flexible, not fixed
  - withdrawalAllowedBeforeStart: true // DECIDED — user can withdraw + get refunded before the bracket actually starts
  - windowStart, windowEnd  // per-round deadline for async bracket play
```

## Testing — two layers, and why both exist
- **`functions/test/*.test.js` — pure, no emulator, no credentials.** Policy and arithmetic extracted into pure functions and exercised with plain `node`. This is what caught the tournament bye collision, the standing-challenge ghost entry, and the `Number(null)` epoch bug before any of them reached a device.
- **`functions/live/*.js` — the real deployed backend and real Firestore.** Run manually. They create throwaway accounts, exercise the real callables, assert the real effects, and delete everything they made in a `finally` block so a mid-run failure still cleans up.
- **Both are needed, and the reason is specific: this project keeps getting bitten in the SEAM between things, where a pure test cannot see.**
  - `publishOnlineCount` threw on every run because `MODES` was never exported — its pure helper had 12 passing tests, and the break was in the import.
  - `voteReminders` needed a composite index that did not exist. It would have thrown every run and been swallowed by the scheduler's own try/catch, appearing as a job that silently did nothing.
  - `FieldValue` was used but never imported in `matchFinalization.js`. `require()` succeeded because the reference is only reached at runtime inside a transaction, so every ranked finalization would have thrown.
  - **A green deploy proves none of this. Only running the thing does.**
- **`functions/live/coreLoop.js` is the critical-path regression**: queue → pair → complete → vote → finalize, then rating, wins/losses, both points numbers, rating history, rank change, entitlement, clip eligibility and the judge feed. **Run it after touching `enterQueue`, `pollMatchmaking`, `completeMatch`, `finalizeMatch` or `awardPoints`** — each is depended on by several features, and a regression there breaks the whole app regardless of what is built on top. 22 checks; last run green (2026-09-01).
  - **Its probe accounts now carry a placeholder `profile.introVideoUrl`, and they MUST**: the mandatory intro-video gate added to `enterQueue` (ranked/tournament) refuses any account without an approved intro, so without it the harness fails at STEP 1 before anything else runs. This actually happened — the gate silently broke the whole regression until the probe setup was updated. Any NEW gate on `enterQueue`/`completeMatch`/`finalizeMatch` has to be satisfied in the harness setup the same way, or the critical-path guard goes dark.

## Build Order (de-risking hardest/least-familiar parts first)
1. Skeleton app + Firebase Auth (phone/email/password) + Play Age Signals check on signup.
2. Agora video call integration — bare-bones 1:1 call working between two devices, behind the VideoCallService interface. Prove this works before building anything on top.
3. Pre-match camera guide + technical quality checks (lighting/audio/framing) + explicit recording consent screen (separate step, see Legal Items section).
4. Match flow logic — round timer, per-turn mic mute/unmute, 5-second countdown transitions.
5. Community voting — 24-hour window, CAPTCHA gate, vote tally.
6. Ranking/rating system — percentile tiers, rating calculation, badge display.
7. Profile + leaderboard screens.
8. Tournament framework — admin tournament creation, prizeType field (points now, cash-ready schema), eligibleStates gating.
9. Reporting/moderation tools — in-app report button, moderator review queue.
9a. Visual content moderation — integrate nudity/explicit-action detection API (see Content Policy & Moderation section), wrapped behind its own service interface.
9b. In-app support/feedback form (see Support & Launch Strategy) — needed before any app store submission.
10. Website (separate track, can be built in parallel — doesn't block app dev).
  - **Implementation status**: scaffolded at `website/` (same repo, per an explicit developer decision to keep one repo/one CLAUDE.md context rather than split into a second repo) — Next.js 16 (App Router, TypeScript, Tailwind, `src/` dir), matching the Website tech stack decision below. First milestone built and verified live: the homepage's Top 5 Roasters leaderboard (`website/src/app/page.tsx`, `website/src/lib/leaderboard.ts`), pulling real ratings from Firestore and correctly sorted (verified against real test-account data: PlayerTwo 1214 → SeventhVoter 1200 → PlayerOne 1186).
  - **Server-side Firestore access, not client SDK**: reads go through the Firebase Admin SDK (`website/src/lib/firebaseAdmin.ts`) in a Next.js Server Component, not the client Firestore SDK. Deliberate choice: `firestore.rules` currently requires `request.auth != null` on every `users/{userId}` read, and the homepage must be visible to anonymous visitors (same reasoning as the Website age-gating decision - a public marketing/discovery surface, not an authenticated area). Loosening the rule for public reads would expose full profile docs (ammoText, hometown, etc.) to the internet; going through server-side Admin SDK code instead avoids touching `firestore.rules` at all, consistent with the "sensitive access goes through server-side code" pattern used everywhere else in this project (Cloud Functions for rating/points writes, etc.). Requires a Firebase service-account key, stored in `website/.env.local` (gitignored; `.env.local.example` is the committed template) - generated once via the Firebase console, same "developer provides credentials I can't generate myself" pattern as the Agora App Certificate.
  - **Auto-updating without hammering Firestore**: the homepage uses Next.js's `revalidate = 60` (ISR) rather than `force-dynamic` - satisfies the "must auto-update dynamically, no manual curation" requirement (a stale reload is at most 60s old) while still being served from a cached static render most of the time. Chosen specifically to avoid the same "viral spike vs. low/no budget" cost tension already flagged for Agora video minutes (see Cost Planning) applying to Firestore reads too, if a marketing spike sends a burst of anonymous traffic to the homepage.
  - **Shared login built**: a Web app was registered in the same Firebase project via `firebase apps:create web` (App ID `1:283010814552:web:2b8261bb67ae0bbbf9702d`) rather than asking the developer to click through the console - its config lives in `website/src/lib/firebaseClient.ts`, committed (not a secret, same treatment as the Flutter app's `lib/firebase_options.dart`). `website/src/lib/AuthProvider.tsx` wraps `onAuthStateChanged` in a React context; `website/src/app/login/page.tsx` is a plain email/password sign-in form (no signup - accounts are still created in the app only, per the Core Match Flow section) calling `signInWithEmailAndPassword` against the SAME Firebase Auth project as the app, so an existing account's credentials work on either. `SiteHeader` (`website/src/components/SiteHeader.tsx`) shows Sign In/Sign Out + the signed-in email across every page. **Scope note**: auth state is client-only (no session cookie/SSR plumbing built), so the header shows nothing until client-side hydration resolves `onAuthStateChanged` - acceptable for now since nothing server-rendered depends on auth state yet. **CORRECTION - the earlier-flagged verification gap is resolved**: this doc previously said the sign-in click-through wasn't verified against a real browser (no headless-browser tool available). That's no longer true - Playwright + a real Chromium browser were installed (`npx playwright install chromium`; `npm install --no-save playwright` so it isn't a committed project dependency, just an ad-hoc verification tool available for future website checks too) and used to drive an actual sign-in against `seventh@example.com`, confirming the redirect to `/` and the header correctly showing the signed-in email.
  - **THE WEBSITE IS NOW A SHOP WINDOW — BROWSER VOTING REMOVED (2026-08-17, the developer's call).** `/vote/[matchId]` and the Turnstile component are deleted, feed cards no longer link anywhere, `/vote/:matchId` redirects to `/matches` so already-shared links do not 404, and a `StoreCta` sits on the homepage and the feed.
    - **The reason is sharper than "push the app".** Browser voting **required sign-in, and accounts can only be created in the app** — so the visitor the site exists for, the one who clicked a shared clip, could never vote no matter how much they wanted to. Anyone who *could* vote already had the app, where the Judge feed is better. It was a prominent path almost nobody could use, sitting exactly where the download call-to-action should have been. The real gap was that **no download CTA existed anywhere on the site at all**.
    - **The CTA link is `NEXT_PUBLIC_APP_STORE_URL`, an env var**, because there is no Play listing yet and a button that goes nowhere in front of real traffic is worse than no button. Unset, it renders a greyed "Coming soon to Android"; set, it becomes the real link. **Activating it is one Vercel setting, no code change and no deploy of the app** — recorded as a checklist item in `LAUNCH_WATCHLIST.md` §0 because it is easy to forget and every unconverted clip click until then is a lost install.
    - **Header Sign In was removed too**, for the same reason the admin buttons were hidden: nothing on the site needs an account any more, and a Sign In that leads to a form that leads back to an identical page is a control that exists and does nothing. Sign **Out** is still shown to anyone holding an existing session, and `/login` plus the auth plumbing are kept, just unlinked, so it is one line to restore.
    - **Turnstile is still used by the APP** (vote sessions), so the Privacy Policy's mention of it stays accurate.
  - **SUPERSEDED — Recent/Trending discovery feed + voting built**: `/matches` (`website/src/app/matches/page.tsx`) shows both tabs client-side-toggled (`MatchFeedTabs`) over server-fetched data (`website/src/lib/matches.ts`, same Admin SDK/anonymous-friendly pattern as the leaderboard). Recent is `orderBy(createdAt desc)`; Trending is `orderBy(voteCount desc)` against a NEW denormalized `voteCount` field on the match doc, kept in sync by a new Firestore-triggered Cloud Function, `onVoteCast` (`functions/voteCount.js`, `onDocumentCreated` on `votes/{matchId}/ballots/{voterId}`, `FieldValue.increment(1)`) - a raw engagement count, not the account-age-weighted tally `castVote` uses to actually judge the winner. This was the project's first-ever Firestore-triggered (not onCall/onSchedule) Cloud Function; the first deploy attempt failed with an Eventarc Service Agent permission-propagation error, which is expected/one-time for a project's first trigger function - a retry a few minutes later succeeded. **Verified live** (not just by inspection): wrote a real ballot document directly via a one-off Admin-SDK script (bypassing Turnstile, which can't be scripted without a real browser) and confirmed `voteCount` incremented from 0 to 1 within the 5s polling window, then reverted both the test ballot and the increment so no test data was left behind. Each match card in the feed links to `/vote/[matchId]` (`website/src/app/vote/[matchId]/page.tsx`) - a real voting page requiring sign-in, blocking match participants from voting on their own match (client-side check backed by the server-side one `castVote` already enforces), and gating the vote behind a real Cloudflare Turnstile widget (`website/src/components/Turnstile.tsx`, same public site key as the Flutter app's `turnstile_config.dart`, using Turnstile's explicit-render JS API rather than the WebView/global-callback approach the Flutter version needed) before calling the SAME `castVote` Cloud Function the app uses.
    - **One pre-existing data quirk surfaced, not a website bug**: one real match in the feed renders "Unknown vs Unknown" - a leftover test match from earlier sessions whose `player1Id`/`player2Id` don't resolve to any current `users/{uid}` doc. Harmless (the feed handles a missing username gracefully rather than crashing), just worth knowing the cause if it's seen again.
  - **Anonymous mature-content click-through gate built**: `AgeGate` (`website/src/components/AgeGate.tsx`), mounted site-wide in the root layout above `SiteHeader`. A full-screen overlay blocks the page (no login, no age-API call - matches CLAUDE.md's Website age gating decision exactly: "lightweight self-attestation click-through... no login required, would kill the viral sharing loop") until the visitor clicks "I'm 18 or older - Continue", which is remembered in `localStorage` indefinitely (no re-prompt on later visits, same one-time-gate pattern as the app's own tutorial gate). Verified live end-to-end via Playwright: gate shows on a fresh browser context, dismisses on click, and correctly stays dismissed after a reload.
  - **Real browser verification tooling now available**: Playwright + Chromium were installed specifically to close the login verification gap (see above) and were reused for the age gate and discovery-feed/vote-page checks in the same pass. Notable finding, not a bug: attempting to script a full vote submission (selecting a player, waiting for Turnstile, clicking Cast Vote) through Playwright never got a solvable challenge - Turnstile's bot detection correctly identified the automated browser and declined to render one. This is Turnstile working as intended, not a defect; the actual Turnstile-to-`castVote` path was already proven working by a real human in an earlier session (see the Judging/CAPTCHA-gate Build Order step 5 status note), and this page calls the exact same Cloud Function with the same token shape.
  - **Deployed live**: the site is deployed to Vercel (Root Directory set to `website` in the project's Vercel settings, since this is a monorepo) at **https://the-bully-league.vercel.app** - the real public URL to use anywhere the site needs to be linked. The three Firebase Admin env vars (`FIREBASE_PROJECT_ID`, `FIREBASE_CLIENT_EMAIL`, `FIREBASE_PRIVATE_KEY`) are set in Vercel's project settings, scoped to Production and Preview (not Development, since local dev already reads `.env.local` directly - no need for `vercel env pull`). Verified live post-deploy: `/`, `/matches`, and `/login` all return 200 with correct real content (leaderboard, feed, login form). **Note for later, not urgent now**: Preview deployments (auto-created for branches/PRs) share the same Firestore Admin credentials as Production - fine for a solo private repo, but worth revisiting if this repo ever accepts outside contributors, since a PR-triggered preview build would then also get that same access. Deployment-specific URLs (the ones with a random hash, e.g. `the-bully-league-<hash>-the-bully-league.vercel.app`) are behind Vercel's own SSO wall by default and return a redirect instead of the page - expected Vercel behavior, not a bug; only the aliased production domain above is meant to be public.
  - **The discovery feed now plays actual video** for matches whose highlight has been published. `FeedMatch.videoUrl` carries the **landscape** rendition (falling back to vertical), and the card renders a `<video>` with `preload="metadata"` — a feed of twenty cards each eagerly buffering a clip would be a slow page and a real bandwidth bill on a project already watching per-match video costs. Unpublished matches still render as metadata with a "clip not published yet" note, so the feed degrades rather than breaking.
  - **Publishing is the enforcement point for the human review gate** (`functions/publishHighlight.js`, admin-only via the `publishHighlight` callable). A render exists as soon as a match is rendered but is unreachable by anyone until an admin publishes it; nothing in the pipeline publishes on its own.
    - **Access is granted by setting a Firebase Storage download token, not by copying files or loosening bucket rules.** Probed against this bucket first to confirm: with a token the file fetches unauthenticated (HTTP 200), without one it's refused (403). The decisive advantage is that **un-publishing genuinely REVOKES** — clearing the token makes every previously-issued URL start failing, which is what a takedown has to mean. Copying to a "public" folder would leave the copy behind and make revocation a second, forgettable step. It also works whether the bucket uses uniform access or per-object ACLs, so a later change to that setting can't silently break publishing or, worse, silently expose everything.
    - **Verified end-to-end**: a non-admin is refused; an admin publishes and the clip fetches with no credentials as `video/mp4`; the match document exposes it to the feed; and after takedown **the same URL returns 403**.
    - **Publish and takedown are ONE callable with a `published` flag, and that's partly forced.** A separately-deployed `unpublishHighlight` could not be granted its Cloud Run invoker binding from this environment — every call returned a Cloud Run 401, and neither a redeploy nor a delete-and-recreate reconciled it, unlike every other function here. Folding it into an endpoint with a working binding sidesteps that, and a takedown is far too important to leave depending on a console step someone might not have done. **Worth remembering as a general workaround** when a new callable can't get its IAM binding.
    - Deliberately different from the CCPA position on account deletion, where an already-published clip is retained: that rule is about a user erasing themselves, this is a moderator removing content, and it has to be able to actually remove it.
11. Marketing automation (Instagram auto-posting of top roasts) — last, depends on having real match content. See "Auto-Editing for Highlights" note below — this needs to be built before/alongside this step, not as a separate afterthought.
12. **Private beta / soft launch** (see Support & Launch Strategy) — small group via TestFlight/Play Console internal testing, BEFORE any marketing spend goes out. Validate the core loop actually works before step 11's content pipeline needs to produce anything public-facing.
  - **Real release signing set up**: release builds were signed with the debug key up to this point (fine for local `flutter run --release` testing, NOT acceptable for a real Play Console upload). Generated a real upload keystore (`android/app/upload-keystore.jks`, RSA 2048, valid to 2053) and `android/key.properties` (both gitignored - `android/.gitignore` already covered `key.properties`/`*.jks` via Flutter's default template, and the root `.gitignore` now redundantly covers them too as defense in depth). `android/app/build.gradle.kts` now defines a real `release` signingConfig sourced from `key.properties`, falling back to the debug key only if that file is absent (so a fresh checkout without the real keystore doesn't hard-fail local dev). Verified live: built both a release AAB and a release APK, and confirmed via `apksigner verify --print-certs` that the APK's actual signing certificate SHA-256 digest matches the generated keystore's certificate exactly - not the debug key.
    - **Real risk, worth understanding correctly**: losing this keystore/its password is NOT the old-model "catastrophic, app is bricked forever" scenario, because new Play Console apps use Google Play App Signing by default - Google holds the actual signing key, and this upload keystore only authenticates you to Google as the legitimate uploader. If it's lost, Google has a documented account-recovery process (identity verification via Play Console support) to reset the upload key without losing the app listing. Still worth treating as a real secret and not losing carelessly - the recovery process takes real time and isn't instant - but it's a recoverable inconvenience, not a permanent loss.
  - **Privacy Policy/Terms of Service drafted and live** - see the dedicated Legal Items section for the full status note; published specifically to unblock this step, since Play Console requires a working privacy policy URL before approving even an internal-testing listing.
  - **Not yet done**: a Google Play Developer account (needs the developer's own $25 one-time fee and Google account - can't be created on their behalf), and the actual Play Console app listing/internal testing track setup (creating the listing, filling out the content rating questionnaire and data safety section, uploading the signed AAB, inviting testers by email - all dashboard steps only the developer can do). TestFlight/iOS equivalent is not relevant yet - this project is Android-first, "iOS later" per the Tech Stack section, no iOS release build work has been done.

## Economy Model — LOCKED (2026-11-03)

**This supersedes the "Monetization Model", "Gifting economy + points spend scale", "Pay-Per-Clip" and the scattered per-feature economy notes below WHEREVER THEY CONFLICT.** The developer approved the model in a focused design pass; these POLICY calls are now decided. Only the NUMBERS stay provisional (still the advisor's territory — point rates, spend prices, fees, XP thresholds, subscription price — see `economy-needs-advisor-review`). Per that same directive: BUILD the mechanisms now behind config flags with placeholder numbers; nothing flips on until there is real liquidity.

**The one-loop model: grind / streak / play → points → spend on everything fun; skill alone decides who makes the show; the subscription skips the grind.** Nothing in the loop is pay-to-win.

Locked decisions:
- **No paywall at launch.** Grow users first; the paid machinery ships built-but-OFF and flips on once the rooms are full (a paywall on a marketplace at zero users kills supply — it is a harvesting move, not a starting one).
- **Points are the ONE currency you spend on everything** — props, abilities, clips, tickets, panel seats, the wildcard. Earned by playing; the subscription skips the grind. The existing `points` (lifetime, drives titles, only rises) vs `pointsBalance` (spendable) split is unchanged — spending never pulls the title down.
- **The subscription sells convenience, never power** (battle anytime, skip the grind). It is the main recurring revenue.
- **Everyday judging stays FREE and keeps PAYING.** Votes are the scarcest resource in the app; this is the one thing never charged for. Supersedes any "charge to judge" idea — only the show-PANEL seat costs (below).
- **A show-panel judge seat is NOT bought — it's a fixed, NON-REFUNDABLE points fee to APPLY for the panel (developer's correction, 2026-11-04).** Selection stays 100% merit (founder/celebrity hand-picks + the most-judged applicants); paying only enters you for that week, and the fee is spent WIN OR LOSE the seat. Active judges earn points easily, so it's a trivial unlock for them and a real one for a drive-by — a pure points sink that keeps people earning for the next one. It is reframed as **"Apply to be a judge"** (a coveted try-out), NOT a bought seat, NOT an auction (the wildcard is the auction), and NEVER a pay-for-odds raffle. The earlier seat-reservation reading (minority-capped bought seats, first-come, conflict-of-interest refunds) was **wrong and reverted** — do not reinstate it.
  - **APPLY FEE — BUILT (2026-11-04, flag-off), commit f189852.** (The wrong seat-reservation build `374f571` was reverted in `22a1872`.) The fee rides the EXISTING apply opt-in — nothing about panel selection changed. `hubJudges.volunteerToJudge` charges a fixed non-refundable fee on opt-IN (idempotent on the ledger key, so withdraw + re-apply in the same period never double-charges; the insufficient check is the authoritative gate before the application lands); withdraw never refunds. **CADENCE-NEUTRAL:** the fee keys off `qualifyingWeek().cutoffDayKey` — the single "current qualifying period" definition the applicant collection and the snapshot also use — so it is **one fee per period whatever the cadence** (weekly now, monthly later) with no change to the fee code; the copy avoids a time unit too. Nothing about the fee assumes a week; "week" in names/ids is cosmetic. `resolveApplyFee` gates on `config/tournament.enabled` AND `judgeApplyFeeEnabled` (both off → applying is FREE, today's behaviour); `judgeApplyFee` default **50**, a placeholder. Client: the Judges tab renamed **"Apply to be a judge"**, the button shows the fee ("Apply · N pts"), a confirm spells out it's non-refundable, withdraw warns the points don't return, and an unaffordable state shows "N more"; "volunteers" → "applicants" here and in the Main Stage banner + screen. Internal ids (`judgeVolunteers` / `volunteerToJudge` / the `volunteers` field) unchanged, like climb/gauntlet. 3 pure tests (`judgeApply.test.js`); Flutter analyze clean; deployed flag-off. **STILL TO BUILD:** a live check (needs the flag flipped briefly). **REVISIT WHEN THE CADENCE IS SET (developer's call 2026-11-04, kept as-is for now):** the apply FEE is cadence-neutral, but the broader tournament SCHEDULE copy elsewhere — the Home countdown ("Finals in Nd"), the "weekly" standings framing, the Wed-11:59pm-PST → Thursday qualifying math itself, and any "Thursday 4pm" references — still reflects the current WEEKLY default. That is the schedule, not the fee; when the real cadence is chosen (it may start monthly), that one schedule definition (+ `qualifyingWeek`'s period math and the lock/show constants) changes and the fee just follows. Deliberately NOT neutralized now, since there is no point rewording for a timeline that isn't decided.
- **A cheap try-out TICKET into the qualifying**, priced so a few days of play / a login streak affords it (a medium gate that rewards playing, not a barrier). You may buy into the QUALIFYING, **never onto the FINALS** — skill alone decides who performs on the show, or it stops being "the best" and loses its pull. **HINGE DECIDED (2026-11-04): the ticket is the weekly ENTRY PASS** (the developer's framing: "if you want to be in the tournament you've got to buy a ticket; you can still compete in regular ranked play, you're just not going to get picked up without one; get it by the Wednesday-night deadline"). Holding a ticket for the period is what makes your weekly-Elo eligible to be picked up for the field; among ticket-holders, pure skill still picks the top-4. NOT a separate buy-in bracket (that would reopen the locked weekly-Elo decision and need synchronized play). It also doubles as the intent signal — ticket-holders are the people who actually mean to compete.
- **Skill qualifies you for the show; grinding earns points for everything else.** This resolves the skill-vs-engagement fork: engagement is rewarded with PURCHASING POWER, skill with the SHOW. Qualification stays pure weekly-Elo, never engagement-weighted.
- **Clips: the first captioned clip is free for every account, then points (or a subscription) for each one after — winners included.** Winners-clips-free was recommended and then REVERSED by the developer (2026-11-03): the first-clip-free already seeds distribution, and charging winners keeps the points sink intact. Nothing was deployed — `clipGrants.js` keeps its original first-clip-free + points/subscription logic.
- **Two currencies, separate rails — the money-printer wall:** `points` (earned, in-app only, NEVER cash out) and `coins` (bought with cash, the only thing that can pay a creator real money). Earned points must never become another user's cash, or you pay real cash out for free-to-earn currency.
- **Free emoji reactions everywhere; paid throwables (tomatoes) only in the live show** — paid participation the house keeps 100% (no payout, no money-printer), NOT tips. Keep the free reaction and the paid throw separate so the free one never dries up the paid one.
- **Abilities and props are convenience/flavor only, NEVER match outcome** — or they become pay-to-win the day points are cash-buyable. An interrupt buys the floor, not the verdict.
- **Gifting money to roasters is DEPRIORITIZED — OUT of the launch money model.** Tipping a random amateur is not a thing people do; it only makes sense LATER, layered on the fame/following system (the creator moat), and even then it splits into two features: paid crowd participation (tomatoes, house keeps) vs tipping a specific FOLLOWED roaster (coins, needs an established following first).

**THE WILDCARD — NEW, DECIDED ("for sure going to do").** One extra Main Stage seat, on top of the skill qualifiers, won by a **fixed-fee points AUCTION** — so dedicated grinders have a reachable path onto the show (the 99% who will never be top-4 by skill). Mechanic: to bid you must meet the normal entry gate (active, min games, not banned, **intro video AND profile photo done**); everyone who bids pays a single FIXED entry fee; each submits a sealed bid of any size; the highest bidder wins the seat and pays their bid, everyone else keeps the rest. **THE SEAT BUYS A SHOT, NEVER A WIN** — the wildcard still has to out-roast the real qualifiers live, judged by the panel, so the champion is still the best performer that night. Clean because: deterministic (highest bid wins, no chance → an auction, not a lottery) and a single FIXED disclosed fee (→ a buy-in, never an escalating "penny auction," which drew real FTC heat). It is also the single biggest points SINK in the economy and the reachable aspiration that makes the grind mean something. When cash prizes eventually turn on, a bought wildcard = paid contest entry → inherits the geofencing + attorney treatment of any entry fee.
- **BRACKET SHAPE DECIDED + BACKEND BUILT (2026-11-03), flag-off.** Wildcard = the 4th seat (top-3 by skill + the wildcard) — which the Main Stage ALREADY implemented: the 4th seat already existed, selected by an engagement LOTTERY (`wildCard.js`, tickets from playing + judging). The auction now REPLACES that selection, with the lottery kept as the **fallback** when nobody bids (so the seat is never empty and judging still buys a shot). Built and deployed: the pure resolver (`wildcardAuction.js` — deterministic highest-bid winner, tie-break by who committed first, insolvency fallback, 21 tests), the wiring (`wildcardAuctionPlay.js` — `placeWildcardBid` charges a FIXED entry fee once + records a raisable sealed bid; the winner is charged at the weekly cutoff inside the snapshot sweep, idempotently), `buildField` prefers the auction winner over the lottery, `firestore.rules` for `wildcardBids/**` (server-write, read-own-bid), and the `placeWildcardBid`/`getWildcardAuctionState` callables. Eligibility to bid mirrors the real battle gate (active + approved intro video + face photo + min games) AND requires qualifying that week (the 5-distinct-opponent floor), checked at the cutoff. Gated behind `config/tournament.enabled` AND a new `wildcardAuctionEnabled` flag — BOTH default OFF, so it is inert and the lottery is untouched until flipped. Console numbers in `config/tournament`: `wildcardEntryFee` (default 100), `wildcardBidFloor` (50), `wildcardMinGames` (5) — placeholders, advisor's to tune.

- **CLIENT BUILT (2026-11-04, flag-off), commit df5821d.** The bid UI and its two discoverable entry points, all self-gating on `getWildcardAuctionState.enabled` so every surface renders NOTHING (zero footprint) until both flags flip — the seat is never teased before it can be bid on. `WildcardAuctionService` (wraps the two callables; `state()` fails quiet to hide the surfaces, `placeBid()` throws so the sheet shows the reason); `wildcard_bid_sheet.dart` (the bid screen: explainer, one-time entry fee, balance, your current/raisable bid, the eligibility-gate message when you can't bid yet, a closed state when off); and — **the two surfaces the developer asked for, quiet and found-not-shoved** — `WildcardStrip` (a gold-outlined row in the Main Stage hub, under the countdown header) and `WildcardSpendTile` (a card in the Rewards redeem list). Plus one line in the "How it works" screen's "Battle your way to the Main Stage" rule (three finals spots earned by climbing, the fourth is the wildcard anyone can bid for). Flutter analyze clean; NOT device-verifiable while flag-off. **STILL TO BUILD:** a live check (needs the flag flipped briefly); and verify the two callables' Cloud Run invoker binding on first switch-on (the documented 401 trap).

- **TRY-OUT TICKET — BUILT (2026-11-04, flag-off).** The weekly entry pass (hinge decided above). `functions/tournamentTicket.js`: `secureTournamentTicket` (charges points, or free for a member = subscriber OR trial, via `isSubscriber`/`isInTrial`; idempotent per period on the ledger key + a holder-doc short-circuit) + `getTournamentTicketState` (drives the Home banner, fails to "hidden"). **THE GATE BITES AT THE CUTOFF SNAPSHOT ONLY, never the live board** — the board stays the full Elo race (an empty early-week board reads as a dead tournament, the cold-start trap this project fights), and `weeklyTournament.js` filters the *frozen field* (skill seats + alternates + lottery wildcard) to ticket-holders via `eligibleStandings`. **The wildcard auction BYPASSES it** — the auction resolver still gets the UNFILTERED standings, because the auction's entry fee is that bidder's ticket (no double-charge). **Members CLAIM it free (a tap)** rather than being auto-entered, because the claim is the intent signal — an auto-entered subscriber who isn't trying this week would clog the field; and claiming keeps the snapshot cheap (one holders read, no per-user sub check at the costly stage). **CADENCE-NEUTRAL** (keys off `qualifyingWeek().cutoffDayKey`, the one period definition — one ticket per period whatever the cadence; the DEADLINE is that cutoff, and buying after it rolls to the next period, so a closed week can't be bought into retroactively). Gated on `config/tournament.enabled` AND `tryoutTicketEnabled` (both off → open eligibility, today's behaviour — a graceful ramp: run the tournament with open eligibility first, add the gate later); `tryoutTicketPrice` default **200**, placeholder. `tournamentTickets/{weekKey}/holders/{uid}` is server-write / read-own in `firestore.rules`. Client: `TournamentTicketService` + `TournamentTicketBanner` on Home (self-gating: hides when off, unreachable, or already held; a persistent banner, deliberately not a forced modal). The live board doc now carries `ticketGate` so the board screen can note "a ticket is needed to be picked up". 17 pure tests, analyze clean, deployed flag-off; both callables' Cloud Run invoker binding verified (app-level JSON 401, not a Cloud Run 401). **STILL TO BUILD:** a live check (needs the flag flipped briefly).

**MONEY PLAN — DECIDED (2026-11-11, developer).** Considered "everything free, ad-supported" vs subscription. Rough industry ranges at 100k MAU / ~20k DAU: subscription ~$10-20k/mo (2-4% at $6.99, after store cut) vs ads ~$10-45k/mo IF ads run normally. **Ads have a specific problem here: the content policy allows slurs/offensive language, and AdMob-style networks ban ads next to hate speech, while brands pay less for or avoid unsafe content - expect cheap inventory or a suspended ad account.** So the plan, in order:
1. **Everything free at launch** (unchanged - `config/monetization.enabled` stays false).
2. **Opt-in REWARDED ads, later**: "watch a ~30s ad, earn N points". N must be appropriate - a small, capped trickle (daily cap) so it never beats playing or makes the subscription pointless. NOT built; no ad SDK yet. When built, check the ad network's policy against our content first.
3. **Keep the subscription for people who don't want to grind - and keep the grind REAL.** Points must take genuine dedication to earn, so subscribing is the attractive option for anyone who isn't hardcore. When the advisor sets the numbers (earn rates, day-pass price, etc.), tune them to that goal; today's placeholders (match 10 / win 25 / vote 5 / streak 15; day pass 300) have not been checked against it.
4. **Sell Main Stage sponsorship** ("Thursday Night Main Stage, presented by ___") without scaring players away - the event is the most brand-friendly part of the app. **BUILT (slot only):** set `config/tournament.sponsorName` and the Home Main Stage card shows "presented by ___" (only while the tournament is enabled); empty = nothing shown.
- **Trial (reminder, unchanged):** 14 days full access; afterwards ranked is free during Happy Hour (6-7pm PT) every day, and any other time needs a subscription or a 300-point day pass. Watching, judging and friend battles stay free. Developer kept this 2026-11-11 (did not block lapsed players from ranked - they are the matchmaking supply). **Featured clips on your profile are PAYING subscribers only (not trial).**

**STILL OPEN:** the NUMBERS (point rates, spend prices, the try-out/wildcard fees, XP thresholds, subscription price). The try-out-ticket design hinge is now DECIDED (entry pass — above).

**CODE-ALIGNMENT NOTE (verified 2026-11-03):** `enterQueue` ALREADY requires BOTH an approved intro video AND a face selfie (`profile.facePhotoUrl`) for ranked/tournament (exempting exhibition and improv), and the `functions/live/` probe setups already set both — so the normal battle path is aligned, nothing to change. The WILDCARD's own bid gate must enforce the same pair when built. (Main Stage check-in does not re-check these, but finalists reach it only via ranked, which already gated them.)

The full decision worksheet lives in the "Advisor Review — Open Questions" Claude Doc.

## Monetization Model — REVISED AND DECIDED (supersedes the original Premium Subscription plan below)

**The one-line version, and it should stay this legible in the product too: "Free to watch. Free to battle ranked at 6pm. Subscribe to battle whenever."**

### REFINEMENT (2026-10-09): battling is a metered resource OUTSIDE the window; points are the currency; engagement earns it

A brainstorm pass harmonised monetization with the tournament-is-the-heart model. The **shape** below is DECIDED; the **numbers** (exchange rate, free allowance, price, when to tighten) are explicitly the developer's advisor-review territory - see [[economy-needs-advisor-review]]. Updated one-liner: **"Watch & judge free always. Battle free 6-7pm. Battle any other time: spend points or subscribe."**

- **Watch + judge: free and UNLIMITED, forever.** Non-negotiable guardrail - they are the vote supply, the audience, AND the earn-your-battles loop. Only *battling* is ever metered.
- **Battle free during the 6-7pm window** (developer's call 2026-10-09, kept over full metering). This preserves the window's real job - **liquidity concentration** (a thin userbase forced online together so the queue is full) and a genuine free path - and crucially means **charging never starves the peak-time pool** (the marketplace-supply trap that full metering would spring). Free users are told plainly: *"Your free battles are 6-7pm Pacific; to battle other times, spend points or subscribe."*
- **Battle ANY OTHER time = spend points, or subscribe for unlimited anytime.** This is the new monetization lever, and it lives OUTSIDE the window on purpose.
- **"Points" is the ONE spendable currency already in the model** (the spendable `pointsBalance`, not lifetime XP). No new "battle point" currency - a battle outside the window simply costs points. **This finally gives points a clear primary sink**, answering the long-open "what are points for": the loop is **judge + dailies + play -> earn points -> spend on battles -> battles make clips, feed the ladder, generate votes -> repeat**, with subscription short-cutting it. Spending draws down the wallet, never the lifetime-XP title (consistent with the existing points/pointsBalance split and [[one-status-ladder]]).
- **Earning:** judging is the biggest earner (it feeds the scarce resource - votes), dailies a steady trickle, playing gives a little back - so an active free player keeps a slow battle rhythm but judging is the fast lane. Rates = advisor dial.
- **LAUNCH GENEROUS, TIGHTEN WHEN LIQUID** (behind the config flag). A meter on a dead app kills the clips->installs cold-start loop (a paywall is a *harvesting* move, wrong at zero users); a meter on a busy app converts. So launch loose and tighten the outside-window cost once there's a real crowd.
- **Qualification is UNCHANGED and stays pure weekly-Elo (skill).** Engagement does not grind you a finals spot (that would deflate the Main Stage); it feeds qualification *naturally* through battle volume - more battles (free window + points-funded + subscriber-unlimited) = more chances to gain weekly Elo. Finals therefore tilt toward subscribers, accepted, but a great free player can still occasionally carry in on window + earned battles.

The developer's stated goal for this pass was explicit and reframes everything: **maximum profit, and/or an acquisition in the low millions.** The earlier plan (subscription for side features, everything core free forever) was re-opened against that goal and deliberately made harder.

### The model
- **Everyone starts on a 14-day full-access free trial. No card at signup.**
- **When the trial ends you keep two things forever**: full **Spectator** access (watch, judge, vote, the whole feed), and the ability to **battle RANKED during Sixes and Sevens** — the daily 6-7pm Pacific window.
- **The subscription buys battling OUTSIDE the window**, plus the feature bundle below.
- **Price**: start at **$6.99/mo, $39.99/yr**, and treat both as tunable. 2026 benchmarks put the median monthly subscription at **$6.68** and $9.99 in the *top quartile*, not the middle; Gaming's annual median is **$20.55**. The target demo is college-age, so pricing at or under the median is the right starting point.

### Why NOT a hard paywall — the reasoning, so it is not re-litigated
The developer asked directly whether a hard paywall could work, given published data that hard paywalls convert roughly **5x** better than freemium (freemium free-to-paid runs **2-5%**; social networking is the **worst-converting iOS category at 9.8%**). The answer is no, for one structural reason:

- **This app is a MARKETPLACE, not a tool.** A meditation app or a photo editor delivers value to one person sitting alone, so a paywall merely filters customers and the product still works for whoever pays. The Bully League delivers nothing without an opponent *and* an audience. A paywall there does not tax demand, it destroys supply. The "5x better" figure is measured on products that work fine for a solo buyer.
- **The decisive specific: a hard paywall kills the JUDGES.** Rating only moves as far as a match is actually judged, and participants cannot vote on their own match. If every user is a paying battler, judges must come from other subscribers — who are busy battling. Vote confidence would sit permanently low, every result would be discounted, and **subscribers would be paying for a ladder that barely moves.** Any paywall design must answer "who votes?" first.
- **Sequencing, not principle — the Xbox Live lesson.** Console multiplayer IS hard-paywalled and hugely profitable, but Xbox Live launched into an install base of millions of consoles. **A paywall on a multiplayer product is a harvesting mechanism, not a starting one.** Revisit once liquidity exists; it is wrong at zero users.
- **It also points away from the acquisition goal.** At "a few million," subscription apps trade around **3-8x ARR** ($3M ≈ $500K-1M ARR ≈ 6-12k subscribers). Social apps get bought on **users and engagement**, and the assets that make this acquirable — the network, the match archive, the TikTok following — are exactly what a paywall suppresses.

### Two developer proposals considered and REJECTED, with reasons
- **"Free users get practice only; paid users on Ranked get paired into free users' practice, rated for the payer only."** Clever — it keeps free users as opponent supply rather than deleting them. Rejected because **asymmetric stakes corrupt the exact thing being sold**: a player with nothing on the line behaves differently (less prepared, quicker to quit), so subscribers' ratings would be built largely on matches against unmotivated opponents, making the ladder noise. It also cheapens the win at the emotional peak for both sides, and it makes throwaway free accounts *useful* as a farming input where today they are worthless.
- **"5 free practice rounds, then subscribe."** A metered trial rather than a free tier. Rejected for launch because **it kills the cold start**: the growth loop is clips → TikTok → install → battle → more clips, and a 5-round meter means almost no early matches, so almost no clips, so the loop never spins up. It also kills word of mouth, since "come roast me" does not survive a friend hitting a paywall. Viable *later*, not at launch.
- **Why TIME-based beat USAGE-based**, which is the key insight: a usage meter punishes the most engaged users **fastest** — they hit the wall in one sitting, before any habit forms. A time trial does the opposite: the wall arrives *after* the habit exists. For a product built on a daily ritual, that is the right shape.
- **Why NO CARD at signup**, despite card-gated trials converting at **48.8%** against **18.2%** for no-card. Per 100 installs the revenue lands in a similar place, but no-card leaves roughly **80 active battlers instead of 25**. In an app where free users are infrastructure, that difference is the whole game — and asking a TikTok click-through for a card before their first roast poisons the cheapest acquisition channel there is.
- **The known structural risk of this model, accepted with eyes open**: a trial population **expires** where a freemium free tier **accumulates**. That makes battler liquidity a function of acquisition rate rather than a compounding reservoir. **The Sixes and Sevens carve-out is the specific mitigation** — it gives lapsed users a permanent reason to battle, concentrated into the hour where concentration is wanted anyway.

### Why the free hour is RANKED, not unranked
- **The window exists to make ONE crowd at ONE time.** Free-unranked plus paid-ranked would split the pool into two thinner queues during the single hour designed to unsplit it — matchmaking would get *worse* at peak.
- **You convert people who have something at stake, not people who have nothing.** A free player sitting at 1340 with a rank title has something to protect and a ladder to climb. Nothing-at-stake is a churn condition, not a conversion condition — which is precisely what sank the rejected proposal above.
- A dedicated free player could in principle reach the top on one hour a day. **That is allowed**: a free player in the GOAT five is a story, and they would be the most motivated subscriber in the app the moment their spot was threatened. The **prize** ceiling stays paid regardless, since tournaments are where money lives.

### The window is now the TOURNAMENT — reconciliation (2026-08-31, DECIDED)
The model above says "free players battle RANKED during Sixes and Sevens,"
but the window is now the **nightly tournament** (see the daily-tournament
build). The developer asked whether to charge free players to enter it -
floated **$19.99**. **DECIDED AGAINST charging entry on the DAILY tournament**,
for reasons that follow directly from the transaction-led model:
- **An entry fee taxes the thing that makes the money.** Revenue is gifting /
  heckles / coins, which only happen when a **crowd** is watching a live
  tournament. A gate guts the crowd, which guts the gifting - charging
  admission to the room you earn inside. The tournament wants to be FULL.
- **It kills the liquidity the window exists for** - the one hour designed to
  gather a crowd would sit behind the biggest gate, fatal in a thin beta.
- **$19.99 for a POINTS prize is nonsense** - entry fees only work against a
  real (cash) prize pool, which also trips the deferred payment-processor /
  geofencing / 1099 / entity machinery. Not a switch.
- It is the **hard-paywall-on-a-marketplace** mistake this section already
  rejected (kills supply, not just demand).

**So the resolution:**
- The **daily** tournament stays **free to enter** (points prize or none).
  Free players (post-trial) can join it free and battle in the window;
  subscription still sells **battle any time** (the window is one hour/day).
- Monetise the tournament through the **CROWD inside it** - gifting, heckles,
  coins - and through the **gifting creator-hook** (a free roaster showered
  with gifts sees "you got $X of support - subscribe to keep it"), which is a
  far stronger convert than a $20 gate.
- **Paid entry fees belong ONLY on occasional BIGGER cash-prize special
  tournaments** (the "$1000 night"), where the prize justifies the buy-in and
  subscribers get free/discounted entries. The daily one is never gated.
- **Copy updated** accordingly: the free-tier window lines on Home now read
  "Join the nightly Sixes and Sevens tournament free, every night" instead of
  "Ranked is free during the window" (still only visible when the paywall is
  switched on, which it is not yet).

### The tiers
| Tier | Gets |
|---|---|
| **Spectator** (free, forever) | Watch everything, judge, vote, full feed |
| **Free Battler** (post-trial) | **Ranked** battles during Sixes and Sevens only; 3 skips/day; pay-per-clip |
| **Subscriber** | Battle **any time**; every ranked match auto-rendered; stats; player directory; tournament economics; 6 skips/day |

### Feature decisions
- **WATERMARK EVERYTHING — reverses the earlier "paid gets the unwatermarked clip" decision.** TikTok is the primary growth channel and the whole content strategy depends on clips spreading **with attribution**. Selling watermark removal means paying your most engaged, most-likely-to-post users to strip your branding — charging money to weaken your own distribution. Keep the mark tasteful and sell *access to the clip*, never attribution.
- **Auto-rendered clips are the flagship paid feature.** Rendering costs roughly **$0.10** a match and is currently admin-only, so most players cannot see or share their own battles. It is the ideal paid feature because it **genuinely costs money to provide** (recovering real spend rather than inventing scarcity), serves **status and sharing** which is what this audience is actually here for, has **zero competitive impact**, and **feeds growth** because subscribers post their clips.
  - **The distinction is AUTOMATIC vs REQUESTED, not free vs paid.** Auto-rendering every free match would cost roughly **$156k/year** at 10k users; renders people actually asked for cost a few thousand. So subscribers get **every** ranked match rendered without thinking about it; everyone else buys or earns individual renders.
- **Stats/analytics** — rating history, win rate by opponent tier, head-to-head, round-level breakdowns. Serves skill improvement, which is a real motivation for this audience.
- **Tournament economics** — reduced entry fees, a set number of free entries per month, members-only tournaments and giveaways. Ties the subscription to the prize motivation and to the entry-fee revenue stream rather than competing with it.
- **Player directory** — search and browse players, see a thumbnail and limited profile, challenge specific people (**exhibition only**, per the Friend Battles constraint). **REQUIRED alongside it: a "don't list me" opt-out, and the directory MUST respect blocks.** A searchable database of photos in an app whose premise is insulting strangers is a harassment surface — someone can find a specific person and repeatedly challenge them. Cheap now, awkward to retrofit after the first complaint.
- **Skips: 3/day free, 6/day subscriber, hard-capped, never in tournaments.** Note the reason, because an earlier loss-aversion argument for this was **wrong and the developer correctly rejected it** — nothing has launched, so nothing is being taken away. The real reason skips stay scarce for *everyone* including subscribers is that **every skip costs the other player**, who queued, got paired, sat through a bio reveal and got declined. In a thin pool that is expensive. The competitive-integrity angle is secondary: Elo is self-correcting, so dodging strong opponents mostly avoids losses rather than inflating rating.
- **Opponent rating/rank stays HIDDEN pre-match for everyone, including subscribers.** Selling it was proposed and rejected: it reverses a deliberate design decision, creates **asymmetric information inside a rated match**, and is concretely gameable — knowing an opponent's rank tells you exactly when to spend a skip, so combined with a skip perk it would amount to selling rating manipulation. The industry converged on cosmetics-and-convenience-only precisely because power purchases break competitive integrity, and research finds the people most likely to buy an edge are **low-to-mid win-rate players** — i.e. exactly the cohort whose rank would become fictional.
- **THE RULE THAT GOVERNS ALL FUTURE PAID FEATURES: nothing between pairing and verdict is ever different between tiers.** The pre-match ammo reveal in particular is identical for both — it IS the core mechanic, and a paid player with ammo against a free player without is not a comedy contest, it is a purchase.
- **Practice matches are capped for free users** outside the window (exact number still open, and largely moot now that the ranked unlock gate is removed — see below). Practice costs about **$0.02** a match in Agora and produces no clip, no votes and no content, so the cap's job is funnelling into Ranked, not cost control.

### BUILD STATUS — the entitlement layer is BUILT and verified live, shipped SWITCHED OFF
`functions/entitlement.js` + `config/monetization` decide who may battle, in which mode, right now. Enforced server-side in `enterQueue`, because the client's button state is a convenience and the callable is the actual gate.
- **It ships with `enabled: false`, deliberately.** There is no payment processor, no Play Console account and nothing to buy, so a live paywall could only lock real players out of an app nobody can pay for. Building the enforcement now and switching it on later is the whole point of "decide the boundary now, charge later" — the policy is deployed and provably correct long before a single charge exists. Every check passes while the flag is off.
- **The policy is a PURE function** (`battleEntitlement`), so the whole model is testable without Firestore, an emulator or a clock — the same approach that caught the tournament bye bug and the standing-challenge ghost-entry bug before either reached a device. **20 local tests**, including that the trial boundary is exact, that an expired subscription is not a subscription, and that `active` must be literally `true`.
- **FAILS OPEN on a missing `createdAt`, and this is load-bearing rather than defensive habit.** An account with no signup date has an unknowable trial state, and reading that as "trial long expired" would lock people out the moment enforcement was switched on. **Confirmed against real data: 5 of 8 existing accounts have no `createdAt` at all** (legacy test accounts predating the field). Signup *does* write it, so new accounts track properly — but this is the third time this project has met the missing-field trap, after `accountStatus` and the `firestore.rules` direct-access bug, and it is now pinned by a regression test.
- **Tournament matches are never blocked** by this, whatever the tier or the hour — an entry fee already bought that match.
- **Verified against the deployed backend** with a throwaway account genuinely 60 days old with genuine ranked history, so neither the trial nor the newcomer carve-out could mask the lapsed path: with enforcement off the queue still works; with it on and the window shut a lapsed account is refused both modes; with the window open the same account is admitted to **ranked** and refused **practice**; a subscriber plays both outside the window; and a player who has never ranked may still practice during it. 8 live checks, probe account deleted afterwards.
- **The ranked unlock gate is GONE** — `rankedUnlockState`, `EXHIBITION_MATCHES_TO_UNLOCK_RANKED`, the `getRankedUnlock` callable (deleted from the deployed project), its Dart client and the Home progress UI are all removed. Home now shows a plain "Find Ranked Match".
- **Kept deliberately**: the `exhibitionMatchesPlayed` counter still increments. Nothing gates on it any more, but it is free analytics of exactly the kind CLAUDE.md's Firebase Analytics decision calls for, and deleting a counter is churn with no benefit.
- **THE CLIENT NOW KNOWS ITS OWN STATE — BUILT.** `getMyEntitlement` + `EntitlementService` + a `_TrialStatus` line on Home.
  - **The important part is WHERE the check happens.** Previously a lapsed player would tap Ranked, sit through the tutorial gate, the recording consent screen and the entire camera-and-mic check, and only *then* be turned away by `enterQueue`. That is the worst possible moment to say no — real effort has been spent, and the refusal reads as a bug rather than a price. `_startMatch` now asks first, so it becomes an offer instead of a late rejection. The server still enforces; the client check is a convenience and never a boundary.
  - **The blocked sheet is never a dead end.** Practice-closed-during-window points at Ranked, which is free for everyone right then; lapsed-outside-window points at the window, free tonight. Both are real alternatives available today rather than a bare subscribe button — a paywall with no free path is how an app teaches people to close it. It does **not** promise a purchase flow, because there is no IAP to send anyone to.
  - **The trial countdown is the conversion mechanism, not decoration**: a trial only converts if people know it is ending. Equally, a lapsed player is told what they still *have* (ranked, free, every night) rather than just losing access and guessing why.
  - **Renders NOTHING while enforcement is off**, which is the current state — counting down a trial that expires into no restriction at all would be a threat the app has no intention of carrying out.
  - **Fails OPEN**: an unreachable check reports full access, so a network blip can never look like a paywall.
  - **7 live checks** against the deployed backend across trial, lapsed, in-window and out-of-window states.
- **A REAL LIMITATION FOUND AND FIXED WHILE TESTING: the event window could not cover the last hour of the day.** Hours were bounds-checked to 0-23 on both sides, but the window is the half-open range `[start, end)`, so a start of 23 had **no legal end** — an 11pm-midnight window silently fell back to the default and read as closed. Surfaced because a verification run happened to execute at 23:00 Pacific and the window would not arm. The END may now be **24**, meaning midnight. Irrelevant to 6-7pm, but it was a silent wrong answer rather than an error.
  - **Mirrored in `lib/core/services/event_window.dart` in the same change**, because these are two implementations of one window: if they drift the app counts down to one time while the server notifies at another, and nothing would surface it. 28 Dart tests still pass.
  - The window still cannot **wrap** past midnight; a late-night window would need a second range, which nothing has asked for.
- **NOT built yet**: any IAP or subscription purchase flow, and the `subscription` field being written by anything other than a hand edit. The server will honour `subscription.active` the moment something sets it.

### When to switch charging on
**Decide the boundary now, charge later.** The "subscriptions from day one" advice the developer received is really about deciding what is free *before habits form*, because clawing back a free feature is the most damaging pricing move available. That part is done here. But today the paid tier would be: search a directory with no players, reduced fees on tournaments that do not run, and members-only events with no members. **Switch on billing once the beta proves the loop and the tournament economy actually exists.**

- **Legal note (unchanged)**: a feature-access subscription is NOT a sweepstakes/contest-law question like tournament entry fees are — it is a standard SaaS-style subscription, cleanly handled via Apple/Google's built-in subscription APIs.

## What Is Actually Being Sold — CORRECTION, then BUILT
**An earlier cost estimate in this conversation was wrong, and the correction changes the product.** The claim was that auto-rendering every free user's match would cost roughly **$156k/year** at 10k users, at ~$0.10 a render. That is not what the pipeline does. `functions/autoRender.js` already renders **every** recorded match, and that stage costs about **$0.003** — the ~$0.066 is **transcription**, which is why captions are already rationed to a weekly top-N. Universal basic rendering therefore costs closer to **$4.7k/year** at that scale, and it is already happening, because in-app judging needs something to watch.

**So the scarce, expensive, genuinely valuable artifact is the CAPTIONED clip, not the clip.** That is also exactly what makes a clip work on TikTok, Reels and Shorts, where most viewing is muted — the Production Quality Bar section already says so. Selling captions is honest: it is the part that costs real money and the part worth posting. Withholding the cheap uncaptioned render would be artificial scarcity **and would break judging**.

- **Free**: every ranked match gets a clip, watchable in-app.
- **Entitled**: the **captioned, downloadable** version — via subscription, points, or (later) purchase.

**BUILT AND VERIFIED — `functions/clipGrants.js` + the `requestMatchClip` callable.** Three ways to become entitled, one code path, so "is this person a subscriber" has exactly one definition (it reuses `battleEntitlement`).
- **POINTS BUY A CAPTIONED CLIP — this is the points economy's first real sink, and it answers the open "what do points buy" question.** It satisfies the principle that a sink must be something people genuinely want AND something that costs the platform real money, or the currency is monopoly money. It is also the **free-tier on-ramp to the flagship paid feature**, so whoever grinds for it is a pre-qualified subscriber. Default price **250 points**, in `config/pointsSettings.clipPrice` and bounds-checked, since CLAUDE.md is explicit that economy numbers need playtesting.
- **TWO NUMBERS, and the split is what makes spending compatible with the existing design.** `points` is the **career total and still only ever rises** — the progression ladder, and the property `points.js` exists to guarantee. `pointsBalance` is what is left to spend. Without the split, spending would quietly turn points into a second rating, which is the one thing they were designed not to be.
  - **A missing `pointsBalance` inherits the career total**, because an account predating spending has by definition spent nothing. Reading it as zero would confiscate every point earned so far — the same missing-field trap as `accountStatus` and `createdAt`, now met for the fourth time and pinned by tests on both the award and spend paths. Both write the balance **absolutely rather than by increment** for exactly this reason.
- **Granted clips jump the weekly caption ranking** via the `highlight.captionRequested` flag `autoRender` already honours. Someone who paid must never depend on a popularity contest.
- **Delivery is deferred past the objection window**, per the developer's own solution: buy at the end of the match when the feeling is strongest, receive once the other player's chance to object has closed. Nothing revocable is ever delivered, so there is **no refund problem to solve** — which matters because the refund support category was deliberately removed, Apple and Google owning that process. `clipDeliverable` reports `refundable: true` only for an actual objection, distinguishing "something went wrong, make them whole" from "it is simply not time yet".
- **Participants only** — enforced as a safety boundary, not a pricing one.
- **Repeat taps are idempotent**, returning "already yours" rather than charging again. Spending goes through a deterministic ledger entry inside a transaction, mirroring `awardPoints`, because a double charge is far worse than a double credit.
- **`firestore.rules` now also protects `pointsBalance` and `subscription`** — a client that could write either would mint itself unlimited captioned clips or simply grant itself the paid tier.
- **Verified against the deployed backend** with three real accounts and a real match: an outsider is refused, a lapsed participant cannot claim the subscriber perk, purchase is refused explicitly rather than silently treated as free, points buy the clip and draw the balance down by exactly the price while the career total is untouched, captions are requested, a repeat tap charges nothing, the other participant is told the price, a subscriber gets it at zero cost, a purchase inside an open objection window returns `deliverable: false` with a time, and a direct client write to `pointsBalance` is refused 403. **13 live checks plus 20 local tests.**
- **Hit the documented Cloud Run 401 on the newly-created callable; a plain redeploy fixed it**, exactly as CLAUDE.md's earlier note predicted.
- **REFUND-TO-CREDIT — BUILT and verified.** `refundClipGrants` runs inside `requestTakedown`: if an objection kills a clip somebody paid for, points go straight back to the spendable balance and a (future) purchase becomes a `clipCredits` token. **An in-app credit, never a store refund** — the refund support category was deliberately removed because Apple and Google own that process, so a refund path here could only route someone somewhere we cannot help. The **objector is never refunded**, or objecting would become a way to get clips free. Idempotent on the ledger id and marked with `refundedAt`, so a repeated takedown never pays twice, and **best-effort**: a refund failure must never block a takedown, which is the urgent, rights-affecting half. 9 live checks against the deployed backend, including that the career total is untouched throughout and that a second takedown refunds nothing.
- **CLIENT UI — BUILT.** `GetClipSheet` (`lib/screens/battles/get_clip_sheet.dart`), reached from a film icon on each completed recorded battle in My Battles — the screen already showing your own battles, and already the home of the takedown flow. Shows the points price against your live balance, or "Included with your subscription", and states plainly that a clip bought before voting closes is held until the opponent's chance to object has passed ("that is the same protection you get"). Offered only for recorded modes, since Practice produces no footage and promising a clip there would be a lie.
  - **The copy says "the captioned cut", never "your clip"** — every ranked battle already gets a clip, so claiming to sell one would read as a con the first time somebody spotted their own battle in the feed. It sells what is actually scarce, and explains why captions matter ("most people watch with the sound off").
  - The sheet mirrors `spendableBalance`'s legacy rule client-side, falling back to the career total when no balance field exists, so an older account is never told it is broke when it is not.
- **DELIVERY ENDPOINT — BUILT and verified.** `getClipDownload` hands over a **1-hour signed URL** per rendition, with `promptSaveAs` so it saves rather than streams. A Download button appears in `GetClipSheet` once a clip is owned; it prefers the **vertical** cut, since that is what people post and the landscape one is a letterboxed strip on a phone.
  - **The objection check on this path is the point, not a formality.** `publishHighlight` already refuses while an objection stands, but a self-serve download would have walked straight around it and let someone post a clip their opponent had explicitly objected to. **The gate has to sit on every path that hands over bytes**, and this is one.
  - **Signed URLs rather than a Firebase download token**, deliberately: a token mints a PERMANENT public URL, so for an unreviewed clip anyone it was forwarded to would have it forever. Signing keeps `storage.rules` denying clients all read on `match_highlights/**` and makes this callable the only door.
  - **A real UX bug was caught by the live test.** After a refund the grant is marked `refundedAt`, and the endpoint lumped that in with "no grant" — so a buyer whose clip had been taken down was told "You haven't got this clip yet", which reads as the purchase having silently failed. It now reports `refunded` with the actual reason and the fact that they were already made whole. The test initially asserted the *blocking*, which passed for the wrong reason; the message is what needed fixing.
  - **10 live checks against the deployed backend**, using a real object in Storage so the URL was genuinely fetched: no grant is refused, buying then downloading works, the signed URL returns the real bytes **with no credentials**, it arrives as an attachment, a non-participant is refused, an objection blocks it and the buyer is refunded, and a clip still awaiting captions is refused.
  - **`url_launcher` was added and de-risked with a real Android build before being relied on**, per this project's documented AGP/KGP fragility. Builds clean against the pinned AGP 8.9.1 / KGP 2.1.0.
- **WATERMARK — BUILT and verified on the DEPLOYED runtime.** "THE BULLY LEAGUE" is burned into every rendition, top-left, sized as a fraction of canvas height so it is proportionate in both the 1920-tall vertical cut and the 1080-tall landscape one. This closes the gap the download endpoint opened: that endpoint hands people the exact file they will post to TikTok, and an unbranded clip is free distribution for somebody else's feed.
  - **Implemented as an ASS event alongside the captions, NOT as ffmpeg `drawtext`.** drawtext is the obvious answer and it is the risky one: it needs a font file, and a missing font fails the whole render — a cosmetic mark would take the entire clip pipeline down with it. Riding along with libass reuses the text path the pipeline already had.
  - **The subtitle file is now written ALWAYS, not only when there are cues**, since it carries the mark. `captioned` stays keyed to real cues rather than to the file existing, or every clip would claim captions it does not have.
  - **Top-left deliberately**: the bottom and right of a short-form frame are where TikTok, Reels and Shorts stack their own UI, and the vertical centre is where captions sit on a stacked composite. Drawn on ASS layer 1 so it is never buried under a caption.
  - **A FINDING THAT MATTERS BEYOND THE WATERMARK: libass had NEVER rendered text on the deployed runtime before this.** Captions were only ever verified locally, and a query over every match confirmed **2 rendered, 0 captioned, 0 with any cues** — every test match transcribed to silence, so the `subtitles` filter had never actually drawn anything in production. The "safe because captions already work there" reasoning was therefore resting on a false premise, and this watermark was the first thing to test it. It passed, which **also de-risks captions** for whenever real speech is finally transcribed.
  - **Verified the only way that settles it**: a real match re-rendered through the deployed `renderMatchHighlight`, the output pulled from Storage, and a frame extracted and looked at — "THE BULLY LEAGUE" is legibly in the picture. The render also succeeded with **zero cues**, proving the now-unconditional subtitles filter does not break the large majority of clips.
  - **Legibility on real footage is NOT yet confirmed** — the only available source is an emulator test pattern, which is very bright. The mark is white at ~45% opacity with a dark outline, which held up there, but it wants a look on real camera footage.
  - **Unrelated but worth recording**: match `6caX71o7xygcXhjryIKX` cannot be rendered at all ("No usable segments in the recording"). Its files include a stray `_0.mp4`, i.e. leftovers from the old composite-mode recording that the individual-mode pipeline cannot read. Not a regression; skip it when testing renders.
- **NOT built**: IAP.

## Gifting economy + points spend scale — DIRECTION SET (2026-08-26), mostly UNBUILT

A deep-dive on "make a lot of money" reframed the whole economy. The goal:
hook users into subscribing AND give points real purchasing power. The
strategic reframe the developer accepted: **the money is in the LOOP, not
the sinks.** Earned points create engagement, never revenue; the revenue
comes from a cash faucet (buy currency with money) draining into spending
ON OTHER PEOPLE (gifting), TikTok/Twitch-style, with the platform taking a
cut. This app is live, competitive, status-driven and creator-ish, which is
exactly that model's home turf.

**TWO CURRENCIES — DECIDED IN PRINCIPLE, UNBUILT.** Splitting the economy is
mandatory to close a fraud hole: if earned points could be gifted AND gifts
paid out cash, players would farm free points, gift a buddy, and cash out =
a money printer. So, mirroring TikTok (coins→diamonds) and Twitch (bits):
- **Points** — EARNED by playing/judging. Buy your own utility, and send
  *status* gifts ("props") that give a roaster prestige. **Never cash out.**
- **Coins** — BOUGHT with real money (IAP). Used to gift roasters during
  battles; these are the only thing that can become real creator earnings.

**Q1–Q4 answered by the developer:**
- **Q1 (gifting is the centerpiece): YES.** The biggest money lever and the
  best fit for a live-battle app; it also fixes the dead subscriber sink.
- **Q2 (allow buying points/coins with cash): YES**, sequenced — prove the
  loop in beta first, same "decide now, charge later" discipline as the sub.
- **Q3 (creator payouts): PHASED, and DESIGNED AROUND RECIRCULATION —
  DECIDED (2026-08-26).** ⏳ **BUILD-LATER MARKER: Phase 1 ships first;
  Phase 2 (real cash payouts + the conversion-bonus and tournament-buy-in
  recirculation sinks) is a DELIBERATE LATER BUILD, not part of the initial
  launch. TRIGGER TO BUILD PHASE 2: gifting has proven real volume in the
  beta/early launch. WHAT PHASE 2 ENTAILS when its time comes: Stripe
  Connect (or PayPal) payout rails, a diamonds→cash ledger with a payout
  threshold, 1099 tax reporting, the cash-out-vs-convert-to-in-app-credit
  choice with its bonus, and wiring roaster earnings into tournament
  buy-ins. Until then, Phase 1 keeps 100% and needs none of that
  machinery.** Phase 1 at launch — coins are bought with cash,
  gifts splash on-screen and pay the roaster prestige + points, NO cash
  payout yet (platform keeps 100% minus the store's 30% IAP cut), which
  proves people will gift with zero payout/tax/legal machinery. Phase 2 once
  gifting has volume — switch on real cash payouts via Stripe Connect /
  PayPal (roaster "diamonds" → cash, platform cut ~30-50%, 1099 over
  $600/yr). ONLY cash-bought coins ever convert to cash.

  **THE PAYOUT STRATEGY: "cashout is the promise, recirculation is the
  design, tournament buy-ins are the primary loop."** The mental model is
  NOT "trap the money in-app" — it is MAXIMISE LOOPS BEFORE IT LEAVES. Money
  that comes in and immediately cashes out is cut once; money that loops
  three times is cut three times, so the goal is to make recirculating the
  rational choice for anyone staying anyway.
  - **In-app sinks for roaster earnings, best first:** (1) **tournament
    buy-ins** — a roaster spends earnings entering a cash-prize tournament,
    which feeds the prize pool, whose winner earns and spends again: the
    money circles the competitive loop and the platform cuts every lap, AND
    it reinforces exactly what the app is about. This IS the cash-tournament
    system already on the roadmap. (2) **pay for their own subscription with
    earnings** — they get the sub, the platform keeps the value, nothing
    cashes out. (3) **gift OTHER roasters** — pure community recirculation,
    the way Twitch streamers gift subs to chat. (4) **exclusive
    access/merch** — GOAT-only events, branded gear fulfilled at cost.
  - **The lever that keeps money in without being sleazy: a conversion
    bonus.** Offer the choice — cash out $100 to the bank, OR convert to
    ~$120 of in-app credit. The bonus makes recirculating rational for
    anyone staying; it is the proven gift-card tactic (Amazon/Steam). Pair
    with frictionless in-app spend vs a cashout threshold/processing delay.
  - **THE GUARDRAIL, non-negotiable: keep the cashout REAL.** The whole
    reason payouts matter is the MOAT — comedians stay because a following
    becomes real income. The moment "earnings" cannot actually become money
    they are Monopoly money and the best talent leaves for TikTok/Twitch. So
    cashout is a genuine, accessible promise; in-app spend is merely made
    more attractive. Win on the ones who loop it, never by locking the door
    (that is the same predatory shape as the rejected pay-to-remove-clip
    model).
  - **Two bonuses:** recirculation is **legally/operationally lighter** than
    cashouts (every cashout means 1099s, payout processing, money-transmitter
    questions; in-app credit that loops avoids most of it) — so it is cheaper
    to run AND higher-margin. And it **sequences perfectly with the phasing**:
    Phase 1 already keeps 100%, so real payouts arrive in Phase 2 WITH the
    conversion-bonus and tournament-buy-in sinks layered on top — there is
    never a phase whose only exit is withdrawal.
- **Q4 (raffles): NO** — a chance-based draw is a gambling regime that would
  muddy the clean skill-contest framing; skill-based tournaments give the
  same "real stakes" hook without the sweepstakes lawyer. Tournaments come
  EARLY: the engine is already built (brackets/byes/async+live/forfeits/
  notifications), so points-entry tournaments can launch day one with zero
  payment processor, upgrading to cash entry/prizes when the money infra and
  entity are ready.

**THE POINTS SPEND SCALE — DECIDED (2026-08-26), tuned for retention.** The
developer's brief: "just hard enough to earn so people keep playing and
earn things, not get frustrated and quit" — i.e. retention-first for
launch, tighten monetization later. Against an active free player's
~150-250 points/day:
- 🎟️ **Day pass — 300** (was 500). **LIVE in config now.** ~1.5-2 days;
  a frequently-achievable retention reward. **Cheap is SAFE here (verified
  in code, the developer's point):** a day pass grants ONLY anytime-battling
  (state "daypass"), NOT the subscription's other perks - free clips, stats
  and the directory all gate on subscriber/trial, which a pass is not. So it
  is an a-la-carte "battle anytime" slice, never a mini-subscription; the
  sub keeps its clips+stats+directory+(planned) coin/gift value. Residual
  risk is only the narrow "wants nothing but anytime-battling" case, covered
  by the kill switch.
- 🎬 **Captioned clip — 500** (was 250). **LIVE in config now.** ~2-3 days;
  the aspirational trophy. Pricing it high is revenue-smart — it makes the
  $1.99 direct buy attractive, driving clip SALES, while "first clip free"
  still seeds virality regardless of price.
- ⏭️ **Extra skip — 100.** Above the 50/day earnable from judging (so no
  judge-farming skips) and hard-capped at 5 total skips/day. NOT BUILT (no
  skip-purchase feature yet) — recorded value.
- 🏆 **Points-entry tournament buy-in — 1000.** A staked event should cost
  something meaningful (~4-6 days), which keeps points-tournaments from
  being spammed and makes cash entry attractive by comparison. NOT BUILT
  (tournament entry fees are schema-only) — recorded value.
- 🧊 **Streak freeze — ~100**, 🎁 **gift-a-friend — item cost +~20%**,
  👏 **props to a roaster — 25-50**: proposed, NOT BUILT.

**COIN BUNDLES (bought, IAP) — proposed, UNBUILT**: 100/$1.99, 550/$9.99,
1200/$19.99, 3000/$49.99 (bonus scales up). **Live gift tiers**: 🥊 Jab 10,
🔥 Fire 50, 👑 Crown 200, 💎 Diamond 1000 - animated on the battle screen,
named ("BigMike sent 🔥 to PlayerTwo").

### Gifting UX — DESIGNED (2026-08-26), UNBUILT

- **IT LIVES WHERE THERE IS AN AUDIENCE: the live-tournament spectator
  view.** Gifting needs people watching, and the only consented live
  audience is live tournaments (a regular ranked match has no live audience,
  and its players never agreed to perform for one - "someone who entered a
  live tournament chose to perform in front of an audience; nobody else
  did"). So gifting rides the existing spectator machinery
  (`AgoraSpectatorService`, `WatchLiveList`, `LiveVotePanel`). **The growth
  lever later is creating MORE consented-live-audience moments** (e.g. an
  opt-in "battle live" mode); that is a follow-on, not launch.
- **The flow**: a persistent Support/🎁 button on the spectator screen → a
  tray with the tiers, the viewer's coin balance and a "Get coins" (IAP)
  button → pick a gift → pick which roaster → send (tap-and-hold to
  combo-send). Every gift **splashes on the battle for all viewers**, scaled
  by size (Jab = small floating icon; 💎 = full-screen takeover with the
  sender's name big). The public recognition is the product - people pay to
  be SEEN supporting.
- **Q1 — CROWD ENERGY IS VISIBLE, THE TALLY IS NOT (the developer's call,
  and a good one).** In live comedy the crowd is part of the act - a hyped
  room spreads laughter contagiously, and a comedian who is landing
  genuinely earns more crowd energy, which is authentic signal, not
  corruption. So **live gift splashes stay VISIBLE to everyone including
  voters**, but the **aggregate per-roaster gift total is HIDDEN until you
  cast your vote** (then revealed, like the vote tally). Gifts NEVER count
  toward the verdict. **A lovely emergent safeguard: the splash names the
  sender**, so one whale spamming 💎 visibly reads as ONE superfan while
  fifty people each sending 🥊 reads as genuine crowd love - the design
  itself distinguishes manufactured hype from a real room, so a single
  wallet cannot fake the crowd or buy the vote.
- **Q2 — CROWD FAVOURITE, a second honour distinct from the WINNER.** Each
  battle crowns a **Crowd Favourite** (most gifts received) alongside the
  **Winner** (most votes) - two axes, skill and popularity. The per-battle
  Crowd Favourite is a public moment; the **career "Crowd Favourite" count
  lives in the subscriber stats section** (the FormCard, already a
  subscriber feature). **This is a STAT, NOT a second title ladder** - it
  measures popularity, a different axis from the skill title, so it does not
  violate the one-status-ladder rule; it must never become a competing
  TITLE people chase instead of rank.
- **Q3 — POST-BATTLE "SHOW SUPPORT FOR YOUR FAVOURITE", never "tip".** The
  seconds after a battle are the emotional peak, so a brief prompt catches
  spending intent there (same reason the clip-buy sits on the post-match
  screen) - but framed as **fandom, not tipping**: "show some love for your
  favourite comedian", and crucially it lets you support **EITHER roaster,
  not just the winner** (you back who was funniest to you, even if they
  lost). The whole feature's tone is supporting comedians you love, not
  transactional tipping - which decouples support from the verdict again and
  fits comedy-scene culture. Avoid the word "tip" throughout.

- **IDEA TO PONDER (2026-09-09, developer): the tournament WINNER earns
  heckle/gift items as a prize** - a stash of the buyable in-battle items
  (tomatoes 🍅 etc.) awarded for winning a tournament, so the champion gets to
  use them for free in future battles/events. Pairs with the skins-by-
  tournament idea above as a "tournament rewards" theme. Not yet designed: how
  many, which items, expiry, and how it squares with those items being a paid
  (coins) revenue stream - free-won items must not cannibalise that. Capture
  for now.
- **HECKLES ARE PAID TOO, AND THE PLATFORM KEEPS 100% OF THEM — DECIDED
  (2026-08-26).** You can pay to heckle as well as support (throw a 🍅 that
  splats on the target's face, a 👻 that pops up and goes "boo"). Unlike
  support, a heckle credits NO roaster - the platform keeps it all (minus
  the store cut). Two revenue streams with different jobs: **support** is
  shared with the performer (the creator moat), **heckles** are 100% margin
  with zero fraud/cashout surface (nothing to pay out). Heckles never count
  toward the verdict or the Crowd Favourite; they are pure live crowd fun.
- **HECKLE/CHEER GRAPHICS ARE LIVE-ONLY AND NEVER RECORDED - and this IS the
  welfare safeguard, not just a clean-clip nicety.** Recordings are the raw
  camera streams captured server-side; the graphics render client-side on
  the live view, so they PHYSICALLY cannot reach a recording or a highlight
  clip (satisfied by the existing architecture, near-zero effort).
  Ephemerality is what separates "fun club energy" from "monetised
  bullying": a tomato that splats and vanishes is a moment; a permanent clip
  of someone buried in garbage is lasting humiliation. This is the exact
  line the no-comments-protect-roasters welfare rule draws, honoured.
- **COMPETITORS SEE THE CROWD LIVE - DECIDED (2026-08-26) - because reading
  and working the room is THE comedy skill and the best content** (the
  tomato-then-devastating-comeback is the viral clip). The integrity risk is
  narrow and specific: money must not be able to CONCENTRATE heckling to
  snipe one competitor at one moment (indirect pay-to-win via a manufactured
  meltdown). **The fix: the competitor sees AGGREGATE "room energy", not
  individual purchases** - decouple what the competitor feels from each
  gift. **Spectators** see granular named splashes ("BigMike 🍅 -> PlayerA",
  the flex); **the competitor** feels an ambient boo/cheer intensity driven
  by the CROWD, capped four ways, all server-computed and tunable:
  1. **PEOPLE-WEIGHTED, NOT DOLLAR-WEIGHTED (anti-whale):** each sender's
     contribution to the competitor-facing meter is capped per window, so
     the room reflects how many DISTINCT people are heckling, not how much
     one wallet spent. One whale ≈ one person; a hostile room is fifty
     people, not one rich hater.
  2. **SMOOTHED + LAGGED (anti-sniper):** a rolling average over a few
     seconds, never an instant per-gift trigger, so nothing can be timed to
     detonate on a punchline - it reads as "the room got rowdier".
  3. **HARD VISUAL CEILING (anti-burial):** the competitor-facing intensity
     maxes out at "loud rowdy room" and cannot exceed it however much is
     spent; a huge burst just pins the meter.
  4. **DISTINCT-PEOPLE FLOOR:** it takes a real crowd to move the meter at
     all - one lone heckler barely registers to the performer.
  The turn structure helps: only one player performs at a time (opponent
  muted), so heckles during a turn are unambiguously the room reacting to
  THAT set - legitimate feedback, correctly scoped. Everyone who paid still
  gets charged, still gets their named splash to spectators, and still feeds
  the aggregate - they just cannot single-handedly break a performer. **Net
  principle: money buys crowd ENERGY, never one person's MELTDOWN.** The vote
  stays fully separate, so the only way a heckle affects the result is
  through the performer's actual response, which is a real skill test.
- **Residual guardrails to build in (not blockers):** keep heckles punchy
  and fast-clearing (a moment, not a five-minute burial); keep it "in
  service of comedy" per the existing moderation line, watching the
  dogpile-on-the-underdog case; put "the live crowd can cheer AND heckle
  you" in the tournament-entry consent copy so no roaster is surprised; and
  keep the framing (18+, consensual, comedic, ephemeral) tight for store
  review, since "pay to throw things at people" reads twice. **Optional heel
  angle**: let a roaster lean into being booed (wrestling-villain style, a
  "most-heckled" flex) so exposure becomes a CHOSEN persona - funnier and
  safer.

**Where the SUBSCRIPTION sits: ON TOP of gifting, not competing.** The
answer to the earlier framing question is TRANSACTION-LED with subscription
as the floor (TikTok-shaped) — **CONFIRMED by the developer (2026-08-26)** —
which for a live creator app is where the explosive money is. (Also decided
2026-08-26: leave the Home wallet/points bar visible to everyone for now
rather than hiding it from subscribers — enforcement is off so everyone
reads as full-access anyway, making the hide moot until billing is live;
revisit then.)

**SUBSCRIPTION PERK SHEET — FINALIZED (2026-08-26).** In a transaction-led
model the sub is the FLOOR, not the primary revenue, so it must not gate
core value behind a paywall. Its three jobs: (1) remove friction for the
most engaged players, (2) PRIME THE GIFTING PUMP, (3) HOOK CREATORS. Price
stays a starting point ($6.99/mo, $39.99/yr); everything is tunable config.
- **Utility/convenience perks** (already built into `entitlement.js` as the
  subscriber/trial state): battle ANYTIME (free tier is window-only), every
  ranked match auto-captioned/rendered, stats (the FormCard — form, streaks,
  and now the career Crowd-Favourite count), the player directory, and 6
  skips/day vs 3 free.
- **Monthly coin allowance — ~200 coins (~$4)**, the strategically important
  perk: over half the sub's value returns as gifting currency, which makes
  the sub feel like a steal AND seeds the gifting economy every month
  (subscribers are the most active gifters, so this primes the pump). NEW,
  UNBUILT.
- **EARNING FROM GIFTS REQUIRES SUBSCRIBER-OR-TRIAL — the creator hook, and
  the strongest one (DECIDED 2026-08-26, the developer's idea).** Gating
  monetisation behind a paid tier is exactly the YouTube/Twitch model (you
  must be a partner/affiliate to earn), and BINARY beats graduated: "**earn
  from your fans, or don't**" converts far harder than "earn a slightly
  bigger share". So **only subscribers and TRIAL users earn from support
  gifts they receive; free/lapsed roasters earn 0% and the platform keeps
  100%.**
  - **Gated at FULL ACCESS (subscriber OR trial), not subscriber-only, on
    purpose:** the trial's job is to hook people on the full experience, so
    a trial user EARNS - then the end-of-trial pitch is "keep earning"
    (something they felt) rather than "start earning" (abstract). Experienced
    value converts better than promised value.
  - **THE MANDATORY SAFEGUARD: show free/lapsed roasters what they are
    missing, do NOT pocket it silently.** When an un-monetised roaster gets
    gifts, surface it as a claimable carrot - "You got $14 of support this
    battle 🔥 - subscribe to start keeping it." Visible-and-dangling PULLS
    them into subscribing; silent pocketing is how a rising comedian feels
    robbed and leaves for TikTok. The whole difference between predatory and
    motivating is whether they can SEE what they are missing.
  - **Bonuses:** pure margin on all free/lapsed gift revenue, a smaller
    payout population (simpler ops, fewer 1099s), and it makes the "free
    player claws to GOAT" narrative the best subscription ad there is - a
    famous free roaster showered with gifts they cannot touch is the most
    compelling "subscribe now" moment imaginable. NEW, UNBUILT. (This
    supersedes the earlier "graduated 60% vs 50% share" idea.)
- **Tournament economics — 2 free entries/month + ~50% off entry fees +
  members-only tournaments/giveaways.** Ties the sub to the prize/competition
  motivation. NEW numbers, UNBUILT (tournament fees are schema-only).
- **Earned prestige skins stay EARNED, never a sub perk** — the sub sells
  convenience + creator upside, never status.
- All perk NUMBERS (coin allowance, gift-share/multiplier, free entries, fee
  discount) are PLACEHOLDERS to tune against real data.

The money model is now DESIGN-COMPLETE. Everything monetization-related
from here is BLOCKED on infrastructure (IAP → a Play Console account +
entity + payment processor), so it is correctly parked as design; the next
valuable work is concrete/shippable (visual identity, real-device testing of
the core loop), not more monetization paper.

**BUILT so far: only the two live price changes** (clip 500, day pass 300 in
`config/pointsSettings`, defaults synced in `points.js`/`clipGrants.js` and
the client wallet-bar fallbacks). Everything else here - Coins, gifting,
creator payouts, streak freeze, gift-a-friend, points tournament entry - is
DIRECTION, not code.

## Pay-Per-Clip — DECIDED; entitlement and delivery BUILT, the IAP purchase path is not
**$1.99 per produced clip** (price still tunable), sold to free users as a one-off consumable IAP, with the buy button on the **post-match screen** — the highest-intent moment in the app.

- **Why it is worth building alongside the subscription**: it monetises the roughly 90% who will never subscribe, which raises blended LTV and therefore how much can be spent on acquisition — directly serving the profit goal. Margin is strong (about $1.39 net after a 30% store fee, against a ~$0.10 render). It needs no new infrastructure beyond the IAP plumbing the subscription already requires. And it doubles as an **upsell ladder**: at $6.99/mo, four purchases exceed the subscription.
- **It gates the RENDER, not the download.** The produced clip — captions burned in, both angles cut together, properly framed — is a genuinely different artifact from what a screen recording during a match would capture (the raw two-panel layout, one POV). **The developer's position, and it is correct**: the ToS grants the platform a license to use the footage and promises no produced copy in return.
  - **One compliance carve-out, not a moral objection**: UK GDPR gives users a right of *data access*, and video of a person is personal data, so a UK user can request a copy and must receive something within a month. A manual, unpolished data-access export is a completely different thing from a produced shareable clip, so this does not threaten the model — but the ToS should be worded with the carve-out rather than absolutely.
- **PARTICIPANTS ONLY.** Only the two players in a match may buy that match's clip. Explicitly confirmed by the developer. Letting spectators buy clips of other people's battles would be a materially different and much riskier product — selling video of person X to person Y is a real safety problem in an app where somebody might fixate on a specific person.
- **Purchased at the end of the match, DELIVERED once the 24-hour objection window closes.** This is the developer's own solution to the revocation problem and it is a clean one: nothing revocable is ever delivered, so the refund problem disappears entirely. It also preserves the impulse purchase at peak emotion, and the wait adds a little anticipation.
  - **If the opponent objects before delivery, the purchase converts to an in-app RENDER CREDIT** usable on a future match — never a store refund. This matters because the refund support category was deliberately removed (Apple and Google own that process), so an in-app credit is the only path that makes someone whole immediately without routing them somewhere we cannot help.
  - **A sale is blocked outright if an objection already exists** at purchase time.
  - **State the revocation possibility in one line at purchase**, so the credit conversion reads as fair rather than arbitrary.
- **The third-party limit goes in the ToS explicitly**: *"Clips downloaded by the other participant before your removal request may remain in their possession."* The position is correct and standard — once someone holds a file it cannot be recalled — but it must be a known term rather than an unpleasant discovery during a takedown request. Note this is the honest limit of ANY takedown, including a harm-channel one.
- **IMPLEMENTATION CATCH, cheaper to close before the feature exists**: a download path must be gated by the **participant-objection check**, not just `publishHighlight`. Today objections are enforced at publication; a self-serve download would walk straight around it and let someone post a clip their opponent had explicitly objected to.
- **RESOLVED AND BUILT — "FIRST CLIP FREE", then 250 points** (the developer's call, 2026-08-17). Every account's first captioned clip costs nothing; every one after it costs the configured price.
  - **It is a DISTRIBUTION decision, not a generous one.** Every clip a player posts is acquisition nobody paid for, and at 250 points almost nobody in a private beta ever reaches one — so without a free clip the app would produce almost no posted clips and **learn nothing about whether clips spread at all**, which is the entire growth thesis. Everyone gets to experience having a clip and posting it once; that is what creates the desire to buy the next. Costs roughly $0.07 per user, once.
  - **It is granted, never requested.** `"free"` is deliberately absent from the sources a client may ask for — the server decides. Checked **after** the subscription branch, so a subscriber or trial user (who gets every clip included anyway) never silently burns theirs on something that was already free.
  - **Claimed in a transaction**, or two taps on two different battles in the same instant would each see an unused free clip and both take it. If the claim loses, the request is re-decided as an ordinary purchase rather than handing out a second.
  - **A refund gives it BACK.** Losing your one free clip to somebody else's objection — having never received anything — is exactly the unfairness the refund path exists to prevent, and it would land on a new player at the first battle they ever tried to keep.
  - **`freeClipUsed` and `clipCredits` are protected in `firestore.rules`.** Captions cost real transcription money per clip, so a client that could reset either would mint them without limit — the same class of write as `pointsBalance`, and *cheaper* to abuse since it needs no points at all.
  - **A missing `freeClipUsed` means UNUSED**, pinned by a test. Reading it as used would have silently denied the free clip to every existing account — the fourth time this project has hit the missing-field trap, after `accountStatus`, `createdAt` and `pointsBalance`.
  - **Verified against the deployed backend** inside the core-loop regression (21 checks, green): a brand-new player's first clip is granted at zero cost with source `free`, the flag is recorded, and their opponent gets their own independently. Plus 30 local tests, including that the free clip never bypasses the participants-only boundary.
  - **Still open**: the $1.99 pay-per-clip price, which is blocked on IAP and therefore on a Play Console account.
- **SUPERSEDED — the original open question**: the exact price, and whether any renders stay free. The argument for keeping a free path (1/week, or simply the first one ever) is that clips are **distribution, not a perk** — every user-posted clip is acquisition nobody paid for, and restricting them to subscribers cuts organic reach to roughly 10% of the userbase. "First clip free" is the cheapest version: everyone experiences having a clip and posting it once, which is what creates the desire to buy the next.

## Premium Subscription — SUPERSEDED by the Monetization Model section above
Kept for its reasoning, which still holds where it does not conflict. **Two of its decisions are explicitly reversed**: clip downloads are now watermarked for *everyone* (not unwatermarked for subscribers), and ranked play IS now gated outside Sixes and Sevens (this section had rejected paywalling ranked). The rejection of **pay-for-visibility** stands unchanged and still governs — including for points, since grind-for-visibility undermines "the funniest content rises" exactly as buying it would.
- Original framing: recurring subscription for FEATURES layered on top of the free core loop, NOT gating the core ranked/exhibition gameplay itself (ranked mode, titles, and rating stay fully free — preserves the viral prestige-chasing hook the whole ranking system was designed around). Guiding principle reaffirmed by developer: keep the app authentic, focused on giving comedians an easy platform to showcase talent — explicitly rejected pay-for-visibility (boosting a match's discovery-feed placement) as undermining that authenticity.
- **Clip download — REVERSED**: originally free tier gets a WATERMARKED highlight clip while premium subscribers get the FULL, unwatermarked download. Now everything is watermarked; see the Monetization Model section for why.
- **Stats/analytics dashboard — DECIDED, unchanged**: premium subscription feature. Deeper competitive data (rating history over time, win rate by opponent tier, head-to-head records, round-level breakdowns) — appeals directly to the same competitive-minded users already engaged by the ranking system.
  - **RATING HISTORY IS NOW BEING RECORDED — built ahead of the dashboard, deliberately, because it is the one part that cannot be added later.** A rating update overwrites the previous value, so an entry not written at finalization time is gone permanently; nothing else in the system remembers what a rating was before a match. Every day this went unbuilt was a day of beta history that could never be recovered. The dashboard itself can be built whenever.
  - `users/{uid}/ratingHistory/{matchId}` gets one entry per player per rated match — before, after, delta, opponent, won, and the **vote confidence**, so a flat result stays explicable later ("why did that win barely move me" has an answer in the record).
  - **Written inside the SAME transaction as the rating change**, so the history can never disagree with the rating it describes. **Keyed by matchId**, so a retried finalization overwrites rather than duplicating — the same idempotence trick the points ledger uses.
  - **A subcollection, not an array on the user document.** The user doc is read constantly (every entitlement check, every Home load, every queue entry) and an unbounded array of every match ever played would bloat all of them. History is written once and read only when someone looks.
  - **`firestore.rules` allows read-own, write-never** — a forgeable history would make every stat built on it meaningless, exactly as for `rating` itself.
  - `getMyRatingHistory` serves **your own history only**: someone else's trend is competitive information, and CLAUDE.md deliberately hides opponent rating, so serving a stranger's form would walk straight around that. The summary describes **form** (climbing/sliding over a bounded recent window) rather than totals, since wins and losses are already on the profile and what a player cannot otherwise see is whether they are currently climbing.
  - **A draw breaks a streak** rather than extending either kind — neither player won, so counting it inside a winning run would be a plain lie.
  - **A real bug was caught before deploying**: `FieldValue` was used for the entry timestamp but never imported in `matchFinalization.js`. A module-load check passed because the reference is only reached at runtime *inside the transaction* — so every ranked finalization would have thrown, taking rating changes down with it. Found by checking the import rather than trusting `require()` to succeed.
  - **Verified against the deployed backend**: a real ranked match writes an entry for both players from their own side, the stored rating matches the user document exactly, the read path returns form and a streak, a retried finalization does not duplicate, and another player is refused a 403 on someone else's history. **12 live checks plus 10 local tests.**
  - **THE SURFACE — `FormCard` on the Profile screen, BUILT and seen on a device.** Shows form ("Climbing — up 21 over your last 5"), the current streak, peak rating, and the last five results with their per-match delta.
    - **Form rather than totals, deliberately.** Wins and losses are already on the profile and a career total answers a question nobody asks. What a competitive player cannot see anywhere else is whether they are *currently* climbing or sliding, which is the question the ladder provokes and the reason they opened the screen.
    - **A list rather than a chart.** On a phone, five rows each naming a real result say more than a sparkline a centimetre tall, and the per-match delta is the thing people actually want to query.
    - **Placed ABOVE the profile fields**, since a returning player opens this screen for their standing; the profile itself is filled in once and rarely touched again.
    - **GATED FROM THE START rather than added free and restricted later**, because clawing back something people already have is the most damaging pricing move available. Trial and subscriber see it; a lapsed account gets an honest line saying their battles are still being recorded and it will be waiting. While enforcement is off everyone reads as trial, so nobody is currently shut out — the boundary is simply already in the right place.
    - **Fails quiet**: a stats failure renders nothing rather than making the profile look broken.
- **Tournament entries — DECIDED, unchanged**: premium subscribers get a set number of free tournament entries per month (exact number TBD); non-subscribers pay the standard per-tournament entry fee. Ties the subscription and entry-fee revenue streams together rather than having them compete for the same dollar.
- **Originally rejected**: paywalling ranked mode itself (undercuts viral growth hook + cold-start problem) and paying for discovery-feed visibility boosts. The first is now overtaken by the trial-plus-window model, which keeps ranked reachable free *every day* rather than making it a paid mode; the second stands.

## Friend Battles — BUILT  [OUTDATED - friend battles are now private: not recorded or voted; see CURRENT STATE] (`functions/friendBattle.js`, `ChallengeScreen`)
- **THE INVITE MECHANISM IS A USERNAME, not a link or a code — and that choice is what keeps this free.** CLAUDE.md left this "not yet designed" and assumed an invite link. A real deep link is a project rather than a detail (Firebase Dynamic Links is gone, so it needs link infrastructure plus install-time attribution — the same conclusion the referral system reached). Challenging by username needs none of it, reuses the `usernameLower` field the directory and referrals already query, and sidesteps a tension in the monetization model: the **searchable player directory is a subscriber feature**, but knowing your friend's name is not. So challenging stays free at every tier, exactly as decided, without the directory having to be.
- **WHY THIS IS THE MOST USEFUL THING FOR THE BETA SPECIFICALLY.** Every other route into a match needs a stranger to be awake and in the app at the same moment, which is precisely what a five-person private beta cannot supply. The beta group is a handful of friends — the one population that emphatically *wants* to battle each other on purpose. This is the only path that works reliably at that size.
- **A new mode, `friend`, rather than reusing `exhibition`.** It had to be its own mode because the two questions have different answers: it moves **no rating** (CLAUDE.md's collusion constraint) but it **is recorded, judged and clippable** (the explicit exception). `exhibition` short-circuits finalization with no winner at all, so a friend battle routed through it would never get the community verdict that is the entire reason to use the app instead of a video call. `RECORDED_MODES` now includes it, so auto-render and the clip pipeline pick it up unchanged.
- **NO POINTS EITHER, which extends the decision rather than contradicting it.** CLAUDE.md only ruled out rating. But the same argument goes one step further: ranked participation pays because you cannot choose who you meet and a cooldown stops you meeting them twice — here you can pick the same person all evening, so paying per match would be a straight farm between two friends. What a friend battle pays instead is the clip and the crowd's verdict, which is what the feature is for.
- **Safety rules, all enforced server-side**: blocks honoured from **either** side; a banned account, a blocked account and a nonexistent one all return the **same** message, because confirming "that person blocked you" invites exactly the retaliation blocking exists to prevent (and blocking is silent everywhere else in the app); no self-challenge; and a **cap of 3 outstanding challenges on the SENDER**, deliberately not on the recipient — capping what you can receive would let one determined person fill your quota and lock out your actual friends.
- **An hour to answer, expiring on read rather than by a sweep.** It is a "battle now?" invitation, not an appointment — CLAUDE.md's Async Matchmaking Revision already considered and rejected asking two people to agree a time. A challenge is only ever looked at by the two people involved, so a scheduled sweep would be a job running forever to tidy something nobody can see.
- **The match id is DERIVED from the challenge id** (`f_{challengeId}`) and created in a transaction, so two taps cannot produce two documents for one challenge and leave each player alone in a different channel. Same reasoning as tournament matches, which is where the pattern came from.
- **Declining costs no skip.** A skip is for escaping a stranger the matchmaker chose; refusing a specific person who asked for you is a different thing, and there is no queue to be returned to. The bio reveal hides its Skip button entirely in this mode for the same reason.
- **Reachable from Home two ways**: a "Battle a friend" button beside the battle actions, and an **incoming-challenge banner**, which matters because a challenge expires in an hour and the push can be missed, muted or denied at the permission prompt.
- `challenges/**` is closed to clients in both directions — writable would let anyone forge a challenge from someone else or conjure a match; readable would let a blocked person observe that their challenges exist but are never delivered, defeating the silence.
- **Verified**: **28 checks against the deployed backend** — including that a winner IS recorded while rating, wins/losses and points all stay exactly where they were, that a blocked challenger's refusal is byte-identical to a missing player's, that both players get complementary Agora uids, and that answering twice cannot make a second match — plus **16 local tests**.
- **Known gap**: no "who can challenge me" setting. Blocks plus the sender cap plus expiry are the current defence; a preference is the natural next step if it is ever abused.

## SUPERSEDED — original Friend Battles backlog entry
- Idea: let users battle a SPECIFIC friend directly (bypass random matchmaking) via an invite link/code. DECIDED: this should be FREE, not a premium feature.
- **The hook (why use this over just FaceTiming a friend)**, worked out during planning: the app provides STRUCTURE (round format/timer/mic-muting — a real judged battle, not just riffing), JUDGMENT (optional community voting gives real external "who won" validation), PRODUCTION (automatic recording + auto-edited highlight clip, vs. nothing from a plain video call), and DISTRIBUTION (a battle through the app can land in the discovery feed and plug into the platform's growth ecosystem — a private FaceTime call has zero audience by definition).
- **IMPORTANT constraint — DECIDED**: friend battles must be EXHIBITION-ONLY (not counted toward ranked rating) — otherwise this directly opens the collusion/rating-manipulation door already flagged elsewhere (two friends farming easy wins against each other for rating).
- **Community judging — DECIDED (resolves prior open question)**: friend battles SHOULD be recorded and go through community voting, same as ranked/tournament matches — this is now an explicit EXCEPTION to the general exhibition-matches-aren't-recorded rule. Rationale: community judgment is core to the "why use this app instead of FaceTime" hook (external validation), so friend battles need the recording+voting pipeline even though they stay exhibition-only for RATING purposes. Two separate things: (1) does it affect rating — no; (2) does it get recorded/voted/eligible for discovery feed — yes.
- Not yet designed: invite link/code mechanism.

## Match Recording — BUILT (the prerequisite the whole content pipeline was blocked on)
Until this, nothing anywhere captured any footage — the discovery feed showed metadata only, and every highlight/TikTok plan below was blocked on there being video at all.
- **Agora Cloud Recording, INDIVIDUAL mode (server-side), writing into the project's existing Cloud Storage bucket** (`functions/cloudRecording.js`). Server-side rather than on-device because it survives a client crash, a backgrounded app, or a player force-quitting — exactly the matches most worth reviewing — and costs players no upload bandwidth or battery on mobile data.
- **Individual (per-player) rather than composite, and this reversed an earlier decision.** Composite mode was built first and worked, but it bakes one layout choice into an asset that can never be recaptured: match footage is unrepeatable, so a later discovery about what performs on short-form video would strand every match recorded before it. Individual mode records each player's stream untouched and defers every framing decision to the editing pipeline, where it can be changed and re-rendered freely.
  - **It also allows different renditions from one recording**, which a single composite forbids: a **9:16 vertical stacked** cut for TikTok/Reels/Shorts trimmed to the strongest 15-60s, and a **landscape side-by-side** full-length version for the website. (Side-by-side is genuinely good in landscape and genuinely bad in vertical, where it gives each player a 540×1920 sliver — worth remembering, since it's a natural-sounding idea that fails on geometry.)
  - **Both players stay visible in both renditions, deliberately.** Speaker-only framing was considered and rejected: in roast content the listener's reaction is frequently funnier than the line.
  - **Cost is unchanged by the switch.** Agora bills on aggregate resolution across recorded streams, so two 720×1280 streams total 1,843,200 px — the same Full HD band as a single 1080×1920 composite, at the same ~$0.034 per match. Two 1080×1920 streams would total 4,147,200 px and jump to the 2K+ band at roughly four times the price, which is why the client encoder is pinned to 720×1280 (also TikTok's stated minimum, so nothing is lost in the delivered clip).
  - **Three constraints of individual mode, all found by hitting them:**
    1. `subscribeUidGroup` is **required** — omitting it is a hard 400 ("subscribeUidGroup type mismatch or missing under single mode"), not a default. `0` covers 1-2 uids.
    2. **MP4 is not supported** — "mp4, mp3, fmp4 or hls-fmp4 in avFileType is not supported by individual mode". Output is HLS only: an `.m3u8` playlist plus `.ts` segments per player, per track. This makes the editing pipeline **mandatory** rather than optional, since no directly postable file comes out of the recorder. ffmpeg reads `.m3u8` as an input, so it costs a build step, not capability.
    3. Files are named with the publisher's uid embedded (`__uid_s_1__uid_e`), which is how `uidFromFileName` attributes each file to a player.
  - **IMPORTANT for the editing pipeline: the audio tracks have GAPS.** Each player's mic is muted during their opponent's turn (by design — see the Match Structure section), so their audio track only covers the time they were actually unmuted. Measured on a real match: video covered 119.5s per player while audio covered 89.3s and 75.4s respectively. **Audio must be aligned to video using the absolute `#EXT-X-AGORA-TRACK-EVENT ... TIME=` markers in the playlists, not by assuming the tracks are contiguous or the same length.** Concatenating audio segments naively would desynchronise everything.
  - **AND VIDEO CAN HAVE GAPS TOO — FIXED (2026-10-11), after a real report.** The render originally ASSUMED each player's VIDEO was contiguous (only audio gapped, from the muting) and concatenated the video segments back-to-back. That is false: a player can lose their CAMERA mid-match (RTC disconnect, app backgrounded, screen locked), leaving a real hole between video segments. The contiguous concat ignored the hole, so everything after it played EARLY and that player's picture drifted out of sync — visible as both players appearing to talk at once. Found on a real recording where one phone's video dropped out for 19.16s. **Fix (`highlightRender.js`):** read each video playlist's per-segment `#EXTINF` durations, detect holes (>0.5s) between consecutive segments, and fill them with black (`color=c=black…format=yuv420p`, matching the segments so the concat stays uniform); falls back to the old contiguous concat when durations are unavailable. Verified by re-rendering the offending clip — the dropped player's panel is black during the gap instead of drifted content. Pinned by two tests. **The general lesson: do NOT assume a recorded media track is contiguous — any stream (audio OR video) can drop out, and the render must place each segment at its true offset.**
  - **Verified end-to-end on two real devices**: 18 files for a completed match, cleanly split into uid 1 audio/video and uid 2 audio/video, with `WIDTH=720,HEIGHT=1280,ROTATE=0` confirmed in the video playlists — so the client encoder configuration is landing exactly as set.
- **Scope honours the existing decision**: ranked and tournament only. Exhibition matches return `mode-not-recorded` — not an error, since not recording them is correct behaviour, and it keeps recording cost off the mode people play most casually.
- **Started by the host device at host-election time**, which is the first moment both players are provably in the channel. Starting at pairing would record an empty room while the second player finished their bio reveal, and Agora bills by duration. Only the host asks, so the two devices don't race; a duplicate is a no-op.
- **Recording can never block a match.** Every failure path — vendor unreachable, credentials missing, start or stop failing — is caught, recorded on the match document (`unconfigured` / `start_failed` / `stop_failed`), and the match proceeds. Stopping happens *after* the match status write for the same reason, so a slow Agora call can't strand a match as `pending`. Agora's own `maxIdleTime` also stops a recording once both players leave, so a failed stop costs the file list, not the footage.
- **SUPERSEDED by the individual-mode switch above** — the composite framing notes below are kept because the reasoning still governs how the *editing pipeline* should render its output, but no compositing happens at record time any more.
- **The composite was 1080×1920 (9:16 vertical) — CORRECTED from an earlier mistake worth recording.** It was originally 960×360, an 8:3 ultra-wide strip chosen to sit inside Agora's cheap HD billing band. That was wrong for this product: dropped into a 9:16 frame that occupies about a fifth of the screen height with the rest empty, and there is no vertical picture information to recover by cropping — it would have produced unusable clips for the exact channel (TikTok/Reels/Shorts) the entire content strategy depends on. Researched properly: TikTok's documented standard is **1080×1920 at 9:16**, minimum 720×1280.
  - **The cost step turns out to be unavoidable, which makes the decision easy.** Agora bills on aggregate resolution, and *any* genuinely vertical format at or above TikTok's minimum already lands in the Full HD band (921,600–2,073,600 px). The only vertical shape that stays in the HD band is roughly 540×960, which is *below* TikTok's stated minimum. And once you're in the Full HD band, 720×1280 and 1080×1920 cost exactly the same — so full 1080×1920 is simply the best value available. Recording goes from ~$0.015 to ~$0.034 per match (~$19 more per 1,000 recorded matches), which is negligible against the Production quality bar this doc sets elsewhere.
  - **Frame rate and bitrate were raised for free**: Agora bills on resolution and duration only, not fps or bitrate, so 15fps/800kbps (tuned for the tiny old canvas, and blocky at 1080×1920) became **30fps/2500kbps** at zero billing cost.
  - **Verified on a real match**: the produced mp4's own track header reads exactly **1080×1920, ratio 0.5625** — parsed out of the MP4 box structure directly, since no ffmpeg is available in this environment.
  - **Stacking VISUALLY CONFIRMED** by watching the produced file — the two players appear one above the other, full width. Worth remembering how this was caught: the mp4 header reported a correct 1080×1920 under *both* layouts, so automated inspection said "fine" while the arrangement inside the frame was wrong. Composite layout can only be verified by actually watching the output.
  - **Layout is an explicit stack (`mixedVideoLayout: 3` + `layoutConfig`), after "best fit" was tried and proved wrong.** Best fit (`1`) tiles participants **side by side regardless of canvas shape**, so on a 9:16 canvas each player got a narrow half-width column with dead space above and below — caught only by actually watching the output file, since the header reports the correct 1080×1920 either way. Player 1 now occupies `y_axis` 0.0–0.5 and player 2 0.5–1.0, each full width.
  - **This forced a related change: players now join with FIXED Agora uids (1 and 2) instead of the wildcard 0.** A customized layout has to name each region's occupant by uid, and the server has no way to learn a dynamically-assigned one. The uid is decided server-side at pairing (player1→1, player2→2) and carried on the pairing. The token is unaffected — it's minted against uid 0, which Agora treats as a wildcard valid for any uid. Side effect: host election (`myUid < oppUid`) is now deterministic, so **player1 always hosts** rather than it depending on whichever uid Agora happened to assign.
  - **`render_mode: 0` (crop) on both regions**, not fit. Each tile is 1080×960 — wider than tall — while phones publish portrait, so "fit" would pillarbox each player into a narrow strip with black either side. Crop fills the tile and keeps the middle of the frame, which is where the pre-match oval guide already trains players to put their face.
  - **Worth considering later**: since only one player speaks per turn in this format, switching the layout per turn (Agora supports updating layout mid-recording) to full-screen the active speaker would give each roaster the whole 1080×1920 with no cropping at all — much stronger short-form content than a static split.
- **The human review gate exists in the schema from day one**: recordings start `reviewStatus: 'pending'`, `published: false`, and nothing in this pipeline publishes anything on its own — matching the requirement below that a human approve a clip AND separately confirm it won't trip TikTok/Instagram/YouTube's rules, which are stricter than this app's internal speech policy.
- **`storage.rules` denies clients BOTH read and write on `match_recordings/**`.** Write, because nothing in the app uploads footage so any write would be forged. Read, because this is raw unreviewed video of two people — a readable path would route straight around the review gate, letting anyone who could guess a match id pull unreviewed footage of strangers. Agora writes with its own HMAC credentials, which bypass rules exactly as the Admin SDK does.
- **Credentials needed to actually switch it on** (server-side secrets, never shipped to the client): `AGORA_CUSTOMER_ID` and `AGORA_CUSTOMER_SECRET` (Agora's RESTful API pair, **separate** from the App ID/App Certificate already in use — generate in Agora Console → RESTful API), plus `RECORDING_STORAGE_ACCESS_KEY`/`RECORDING_STORAGE_SECRET_KEY` (a Cloud Storage HMAC key pair, from GCP Console → Cloud Storage → Settings → Interoperability, so Agora can write into the bucket). All four are currently set to the placeholder `unset`.
- **Runaway-recording watchdog — BUILT** (`stopRunawayRecordings`, scheduled every 10 minutes). This closes the project's only genuinely unbounded cost path. Agora's `maxIdleTime` stops a recording shortly after the channel empties, but does nothing while clients are still connected — so a wedged state machine or a client that never leaves would bill recording minutes indefinitely with nothing to notice. **A billing alert would only report that after the money was spent; this prevents the spend.** The cap is *derived per match* from the settings stamped on that match rather than being a fixed number, because timings are live-configurable: a flat cap generous enough for a 10-round/120-second format would be far too slack for the 3-round default, and one tight enough for the default would cut off a legitimate tournament format and destroy real footage. 7 local tests pin this across the entire configurable range.
  - **A real design flaw was caught by writing those tests**: the first version used 5 minutes of slack, which meant a *wedged* recording (~8 min) cost more than double a *real* match (~3 min) — the backstop was worse than the thing it guarded. Slack is now 2 minutes. The tests assert on **cost** rather than seconds, since that's the property actually being protected, and note that the 10-minute poll interval dominates anyway, so tuning slack below a couple of minutes buys nothing. Worst case at the most extreme legal configuration stays under $1; the everyday case is a few cents.
- **CONFIRMED WORKING END-TO-END on two real devices.** Credentials are set and a real ranked match produced a real recording: a **3.3 MB composited `.mp4`** of both players side by side, plus 8 HLS `.ts` segments and an `.m3u8` playlist, all under `match_recordings/{matchId}/`. The match document's `recording.files` lists all ten with sizes and content types, and flags the composite mp4 via `isComposite`. Also verified earlier with credentials still unset (the safety property): exhibition correctly skipped, ranked recorded `unconfigured` and started nothing, both completed normally.
  - **Two real bugs were found by that live test, both now fixed** — neither was reachable by the scripted tests, because both needed two genuine clients:
    1. **`completeMatch` had a read-then-write race.** Both devices call it on reaching the verdict; both could pass the `status === 'pending'` check before either wrote, so **both** went on to stop the recording. One stop succeeded and the other came back with Agora's "not recording" error — and the loser's error overwrote the winner's file list, leaving the document claiming zero files for a recording that had produced ten objects. The settle is now claimed in a **transaction**, so exactly one caller proceeds.
    2. **The file list trusted Agora's stop response.** That response only exists when *our* stop request is the one that ended the recording — but Agora's own `maxIdleTime` ends it once the channel empties, and the watchdog can end it too. The list is now read from **Cloud Storage**, which is authoritative in all three cases because the bucket is ours and the files are already there. An "already stopped" error is no longer treated as failure at all: if the files exist, the recording succeeded.
  - **A test recording is deliberately left in place** at `match_recordings/09KQgj1NJx0Vf5iWxhSb/` so the composite framing/quality can be eyeballed in the Firebase console before the editing pipeline is built on top of it.

## Auto-Editing for Highlights — FIRST PASS BUILT (composite/align/mux)
`functions/highlightRender.js` + the admin-only `renderMatchHighlight` callable turn a match's raw per-player HLS into one watchable vertical clip. This was mandatory rather than optional: individual-mode recording produces no directly watchable file, so without it even the human review gate has nothing to review.
- **Output**: 1080×1920 (9:16), 30fps, H.264 + AAC, `+faststart`, both players stacked with the video cropped to fill each half. Verified on a real match — 2:03 of output, ~4 MB, `1080x1920 [SAR 1:1 DAR 9:16]` confirmed by probing the rendered file.
- **The hard part is time alignment, not compositing.** Each player's mic is muted during their opponent's turn, so their audio track has gaps, and the two players start publishing a fraction of a second apart. Feeding the audio playlists straight to ffmpeg concatenates segments end-to-end, collapsing those gaps and sliding every later line progressively out of sync with the picture — which reads as "the video feels off" rather than as an error, and is worst late in the clip where the best material usually is. Every segment is therefore placed at its own absolute offset (`adelay` for audio, `tpad` for a late-starting video), derived from the millisecond timestamp Agora embeds in each segment's **filename** — more reliable than playlist arithmetic, which accumulates rounding error across segments. 18 local tests cover this maths specifically.
- **Rendered on demand, admin-only.** Most matches never become highlights, so auto-rendering every one would burn compute on clips nobody posts. Runs at 4GiB/2vCPU with a 540s timeout — real media work, and `/tmp` is memory-backed on Cloud Functions so the working files count against memory too. A real 2-minute match rendered in ~51s server-side.
- **Three real problems found by running it, not by reading it:**
  1. **`@ffmpeg-installer/ffmpeg` ships a 2018 build** whose `amix` has no `normalize` option, so the filter graph was rejected outright. Switched to `ffmpeg-static` (6.1.1). Note both packages resolve a **platform-specific** binary — a Windows binary locally, Linux at Cloud Build time — which is what makes this work at all given deploys originate from Windows.
  2. **A truncated trailing segment killed the whole render.** Stopping a recording can leave a few-millisecond fragment that ffmpeg cannot even demux. Segments under 8KB are now skipped with a warning recorded on the match, because one unusable scrap must not cost the entire clip.
  3. **Filter input indices were computed from the args array's length**, which advances by two per input (the `-i` flag plus the path), so every filter referenced 0, 2, 4… and ffmpeg rejected the graph with "Stream specifier ':v' matches no streams". Pinned by a regression test.
- **`storage.rules` denies clients read AND write on `match_highlights/**`**, same as the raw footage — and it matters more here, since a rendered clip is watchable and therefore far more attractive to leak, while still being unreviewed. `highlight.reviewStatus` starts `pending` and `published` starts `false`.
- **Deploy note that contradicts an earlier assumption in this doc**: `renderMatchHighlight` initially returned a **Cloud Run-level 401** (Google's generic HTML page, not the function's own JSON) because the "allow public invocation" IAM binding wasn't applied. **Simply redeploying the same function fixed it** — no console access needed. Worth trying a redeploy before assuming the manual console fix is required.
- **BURNED-IN CAPTIONS — BUILT** (`functions/captions.js`), satisfying the Production quality bar's "important for social algorithms and muted autoplay viewing" requirement. Burned into the picture rather than shipped as a sidecar subtitle track, because TikTok/Reels/Shorts don't render external subtitle files.
  - **Speaker attribution is free here, and that's a direct payoff of individual-mode recording.** Captioning a two-person conversation normally needs speaker diarization, which is error-prone and degrades exactly when people talk over each other — which in a roast battle is the interesting part. Because every audio file belongs to one player by construction, every transcribed word already knows who said it, with no guessing.
  - **Google Cloud Speech-to-Text**, chosen for the same reason as Cloud Vision: same GCP project, no new vendor, shared billing and auth. Needed a **one-time manual API enable** (`speech.googleapis.com`), same class of console step as Cloud Vision, Storage and the Realtime Database before it. Each ~15s audio segment is transcribed with the **synchronous** recognizer, which its ~1 minute limit comfortably allows — so no long-running jobs or intermediate GCS uploads. `profanityFilter` is explicitly **off**: masking would mangle the captions of the actual jokes, and the content policy is deliberately permissive.
  - **Word-level timestamps** (`enableWordTimeOffsets`) are essential, not a nicety — without them captions can only be placed per-utterance and drift badly. Each segment's word times are shifted by that segment's offset into the clip's timeline.
  - **Cue style is tuned for short-form, not broadcast subtitling**: at most 4 words held at most 2.5s, split on any pause over 0.6s, each cue held a beat past the last word. Full-sentence subtitles ask the viewer to read while the joke lands. Rendered large and bold with a heavy outline, vertically centred so on a stacked layout the text sits on the seam between players rather than over either face, and clear of the platform UI that crowds the bottom of the screen. **Per-speaker colour** (white / amber) so a viewer can track who's talking.
  - **Verified**: caption burn-in confirmed by extracting real frames from a rendered clip and inspecting them — correct text, correct per-speaker colours, and `{braces}` correctly neutralised rather than parsed as ASS override tags. 17 local tests cover cue grouping and ASS formatting, including the centisecond rounding that would otherwise emit an invalid `.100` timestamp.
  - **NOT verified: transcription of real speech.** The emulators publish silence, so a real recorded match transcribes to zero words — the API call succeeds with no failures, there is simply nothing to hear. **This needs one match on physical devices with real microphones to confirm.** Everything downstream of the words (grouping, styling, burn-in) is verified with injected cues.
  - **Degrades rather than fails**: a segment that can't be transcribed costs only its own captions, and a match with no intelligible speech still renders — uncaptioned, with a warning recorded on the match.
- **TWO RENDITIONS FROM ONE RECORDING — BUILT.** Every render produces both shapes and stores them under `highlight.renditions`, keyed by name, so the social pipeline and the website each take what they need from the same match document:
  - **`vertical.mp4` — 1080×1920 (9:16), players STACKED**, for TikTok/Reels/Shorts.
  - **`landscape.mp4` — 1920×1080 (16:9), players SIDE BY SIDE**, for the website. Side-by-side is genuinely right here and genuinely wrong in vertical (where it gives each player a 540×1920 sliver), and it crops each player *less* than the vertical stack does — roughly 37% of height against 50%.
  - **Transcription runs ONCE and is reused for both.** Speech-to-Text bills per audio minute, so transcribing per rendition would double the cost for identical words. Only the subtitle file is rebuilt per shape.
  - **Caption sizing is a fraction of canvas height, not fixed pixels** — the same cues render at 96px in the 1920-tall vertical clip and 54px in the 1080-tall landscape one. A fixed size legible in one is absurd in the other.
  - **Verified locally on a real match**: both shapes rendered from one source, side-by-side confirmed by inspecting an extracted frame, and the font scaling confirmed in the generated subtitle files. A test asserts the tiles tile exactly — two tiles must fill the canvas in each rendition's stacking direction, leaving no dead space.
- **DEAD-AIR TRIMMING — BUILT** (`functions/trimSilence.js`), the original point of the auto-edit idea: cut the silence and hesitation so a posted clip is joke-after-joke.
  - **DRIVEN BY THE TRANSCRIPT, NOT BY AUDIO ANALYSIS.** Captioning already produces word-level timestamps for the whole clip and they are already paid for, so "was anybody speaking at second 34" is already answered exactly, with speaker attribution, needing no `silencedetect` pass and no second decode. It is also a better signal than a level threshold, which cannot tell speech from a cough, a laugh or a bump on the desk.
  - **THE COMEDY CONSTRAINT is why the thresholds are conservative.** A pause is a BEAT — in roast content the reaction is frequently funnier than the line, and the moment right after a punch lands is exactly what a naive trimmer deletes. Only gaps over 2.5s are candidates, and even those keep 0.6s of the pause. Under-trimming costs a slightly slack clip; over-trimming destroys the timing that made it funny.
  - **IT REFUSES TO ACT ON INCOMPLETE INFORMATION, and that guard matters more than the trimming does.** Transcription runs per player, so a failure for ONE of them leaves their speech with no words at all — their entire turn reads as dead air and would be cut, **deleting half the battle while the render succeeds and looks perfectly fine**. So any reported transcription failure disables trimming outright, and a plan that would remove more than 40% of a clip is discarded as a second backstop. Captioning can degrade gracefully because a missing caption costs a caption; trimming on a partial transcript costs the footage.
  - **THE CAPTIONS ARE REMAPPED THROUGH THE SAME PLAN.** Burning them at their original times onto shortened video drifts them further out of sync with every cut, and a clip whose subtitles lag the mouth looks *broken* rather than merely unsubtitled. A cue whose words were cut is dropped rather than pinned to the wrong frame.
  - **The two edges behave differently, and a failing test caught me getting it wrong.** A middle gap is split so the cut still breathes, but a LEADING gap is cut from zero (the opening second is where a viewer decides whether to keep watching) and a TRAILING gap runs to the end. My first version split the trailing gap symmetrically, leaving a sliver of silence hanging off the end — precisely the dead air this exists to remove, and the last thing a viewer sees.
  - **Only captioned renders are trimmed.** An uncaptioned stage-1 render has no transcript, and cutting it would mean trusting an audio heuristic to decide what footage to destroy. Those exist so the judge feed has something to play; leaving them whole is the right trade.
  - **Planned ONCE and applied to every rendition**, so the vertical and landscape cuts of the same battle are identical edits — a viewer who sees both must not find them different.
  - **Duration comes from summing `#EXTINF` in the playlists**, which are already downloaded: no probe, no second decode, no new dependency. A guess would be worse than useless, since duration is what decides whether trailing dead air exists and what the bail-out guard measures against — so an unreadable playlist measures zero and disables trimming.
  - **VERIFIED AGAINST THE REAL BINARY, not just in unit tests** (`functions/live/trimRenderProbe.js`, kept as a permanent tool). Unit tests can only check that filter labels wire up; this project has already had a render fail in production on a graph ffmpeg rejected outright. The probe renders a synthetic two-player stack with and without cuts: ffmpeg accepts the graph, and a ten-second source comes out at **4.07s**, exactly the four seconds the plan kept.
  - **19 local tests plus 5 new render tests**, including that the graph stays fully connected, that audio is cut with the *same* intervals as video (anything else desynchronises the clip, which is worse than not trimming and silent until somebody watches the file), and that an untrimmed render's graph is byte-for-byte unchanged so the majority of clips pay nothing for a no-op pass.
  - `trimmedSeconds` is recorded on the match, so a short clip is explicable after the fact and the thresholds can be tuned against what they actually did.
  - **NOT yet verified on real footage with real speech**, for the same reason captions are not: emulators publish silence, so a real recorded match transcribes to zero words and is therefore never trimmed. This needs the same physical-device session captions are already waiting on.
- **AUDIO BRANDING — DECIDED (2026-08-19): a short STING in clips and on the rank-change popup. NO background music bed, and no other in-app sound.** The asset itself is deliberately deferred.
  - **A MUSIC BED WAS RECOMMENDED AGAINST AND DROPPED**, for three reasons worth keeping so it is not re-proposed: (1) **it fights the content** — the product is words landing in fifteen seconds, comedy timing depends on hearing them, and mixing a bed under two phone mics in rooms nobody controls turns polish into mud; (2) **it costs reach on TikTok, the primary channel** — the platforms' own libraries carry the commercial licence and using a *trending sound* is a real algorithmic input, so burning music in means either clashing with a native sound or forgoing it; (3) **the licensing risk is disproportionate** — music is one of the commonest ways a marketing account gets muted or struck, and CLAUDE.md already treats losing the distribution channel as a self-inflicted wound worth avoiding. "Royalty free" from YouTube is not a licence.
  - **WHY IT IS NOT AN IN-APP SOUND, which is the part that took the question to surface.** The app plays no sound at all today (no audio dependency, no assets) and should mostly stay that way, because **the app is a live video call**: the pre-match check, the bio reveal, the match and the verdict all have a hot mic. A sound played at any of those points is picked up by the opponent's mic and — worst of all — **lands in the recording the clip is cut from**, baking the sting into the middle of a battle. Most of this audience also uses social apps muted or in public.
  - **The two chosen slots are exactly the ones with no live channel**: the last second of a rendered clip, and the rank-change popup, which fires on next app open. The verdict reveal in the live tournament vote panel was offered as a third and NOT taken.
  - **OUTRO RATHER THAN INTRO** is the recommendation for the clip: an intro sting delays the joke, and on TikTok the first second decides whether anyone stays. It also means **audio branding survives a crop and a repost**, which a corner watermark does not — the strongest argument for having one at all, given the growth plan is clips spreading.
  - **FOUR DIRECTIONS WERE SYNTHESISED so they could be heard rather than described** (`tools/makeStingCandidates.js`, outputs gitignored): a fight bell, a producer tag, a sports logo, and a comedy rimshot. **The producer-tag shape is the recommendation** — battle rap and Wild 'N Out are the closest existing formats to this product and that demo knows producer tags intimately. **No direction has been chosen yet.**
  - **The asset is DEFERRED by decision**: pick the direction closer to launch, when there is a real brand to match it to. Options priced at the time: ship the synthesised sketch (free, no licensing question at all since it is generated from raw tones), commission one (~$50-150, owned outright), or a library subscription (~$15-25/mo, licence usually ends with the subscription).
  - **NOT BUILT, and deliberately so**: nothing burns a sting into a clip yet. Burning in a synthesised placeholder was explicitly not chosen, and shipping a sound into every posted clip is not the place for a provisional asset.
  - **When it is built, the in-app half needs three things beyond the file**: an audio dependency de-risked with a real Android build first (per this project's AGP/KGP history), a mute toggle, and respect for the device silent switch.
- **NOT built yet** (each is a separate pass over the same source): the branded intro/outro card, and the sting burn-in above. Background music is ruled out rather than pending. **Retention now covers rendered clips too**: the daily sweep deletes `match_highlights/` alongside `match_recordings/` for any match past the window whose highlight was never published. A render is as much a copy of two people's faces as its source, so leaving it would have quietly outlived the retention window the Privacy Policy promises.

## Auto-Editing for Highlights — original notes
- When matches are recorded and prepared for posting to the website/Instagram, the raw footage needs automatic editing to cut out dead space (silence, hesitation, pauses) and splice the back-and-forth turns together tightly — so the posted clip is just joke-after-joke with no lag, to maximize watch-through/engagement on social.
- Likely approach: silence/audio-level detection to auto-trim gaps, possibly combined with the existing round-turn timestamps already being recorded (rounds array with start times) to know exactly where each turn begins/ends, making it easier to auto-cut between turns cleanly rather than needing to detect silence blindly.
- Not required for V1 core match functionality — this is a marketing/content-pipeline feature, likely built alongside or after the website and Instagram auto-posting step. Flagged here so it isn't lost before that phase starts.
- **Human review before public posting — DECIDED**: auto-edited highlight clips require human review/approval BEFORE going live on Instagram/website, separate from and in addition to in-match moderation. Rationale: the public social audience never consented to the platform's content policy the way matched battlers did — an auto-editing pipeline could surface something genuinely harmful or brand-damaging out of context. Same "doesn't scale forever" caveat as manual profile approval — fine at V1 volume, will need automated scoring + spot-checks as volume grows.
- **Platform-policy screening — NEW, DECIDED (important tension resolved)**: TikTok/Instagram/YouTube each have their OWN community guidelines (typically banning slurs/hate speech) that are STRICTER than this app's internal free-speech policy — a clip fine inside the app could get the social account flagged/banned if posted as-is. DECIDED: the pre-posting human review step must specifically screen for platform-policy compliance (would this get flagged/removed by TikTok/IG/YouTube's own rules), as a DISTINCT check from the general "appropriate for a public audience" review already decided. This means some genuinely funny/legal-under-app-policy content may still need to be excluded from official social posting specifically to protect the marketing account from removal — worth being upfront that this is a real content tradeoff, not just a formality.
- **ADMIN CONTROLS ARE NOW HIDDEN FROM EVERYONE ELSE — BUILT** (`AdminOnly`, `lib/widgets/admin_only.dart`). Three admin tools — Finalize Match (test) on Home, Create Test Tournament on the tournament list, Generate Bracket / Advance Round on a tournament — were visible to **every user in the release build**. The server already refused them (`requireAdmin`), so this was never a security hole; it was a worse problem than that for a private beta, which is the next milestone: **a tester taps a button and is told "Admin only", and concludes the app is broken.** Buttons that exist and cannot work are how a build feels unfinished.
  - **Gated on the same `isAdmin` flag the server gates on, NOT on `kDebugMode`.** This project's own device testing runs in **release** builds, so hiding them in release would take the tools away from the one person who needs them — and one definition of "admin" cannot drift from itself the way two would.
  - **Fails closed**, since the failure being fixed is showing these to a non-admin, and an admin who loses a button to a transient read can reopen the screen. Cached per uid for the process, because the answer cannot change without a console edit.
  - **Verified on a device in BOTH directions**, which matters — a gate that hides a control from everybody looks identical to a working one until an admin checks: a non-admin account sees a clean Home (Find Ranked / Practice / Warm up solo / Find a Player / Tournaments) and no Create Test Tournament button; flipping `isAdmin` to true and relaunching brings Finalize Match (test) back.
- **`config/monetization` and `config/usernamePolicy` DID NOT EXIST** until now, found by auditing the live project rather than the code. Both read paths fall back to documented defaults, so nothing was broken — but **the entire point of Firestore config is that the developer can retune it from the console, and a document that does not exist cannot be found**, so in practice those dials may as well have been hardcoded. Both are now written at exactly their defaults (behaviour unchanged) with a `_note` field explaining what each does, matching what `config/eventWindow` already carried. `functions/live/seedConfigDocs.js` creates only what is missing and never overwrites a tuned value.
- **Admin/moderation tooling — DECIDED**: use the Firebase console directly for V1 (browsing/editing Firestore documents to approve profiles, review reports, mark highlight clips reviewed) rather than building a custom admin dashboard — avoids spending build time on internal tooling before it's actually needed. Revisit building a real lightweight dashboard once review volume actually becomes the bottleneck, not before. Note: reviewing highlight clip video specifically is a bit clunkier this way (opening files via Firebase Storage console) but workable at V1 volume.
- **Production quality bar — NEW, DECIDED**: highlight reels must look aesthetically pleasing/professional, not just functionally trimmed — the goal is content people genuinely WANT to post/share, not just correctly-edited footage. Concrete elements to include: burned-in captions/subtitles (important for social algorithms and muted autoplay viewing — most social video is watched without sound), a consistent branded look (intro/outro or logo watermark, consistent font/color template matching app branding), and consider background music/sound design. This is a real production-value requirement, not just a technical auto-cut task — worth treating as its own design pass, likely alongside whoever handles branding/marketing.
- **Distribution — DECIDED**: prioritize TikTok as the primary channel — for a new comedy account with no existing following, TikTok's discovery algorithm delivers the fastest organic reach for comedy content specifically and the highest median reach for small/new accounts, compared to Instagram Reels (which favors existing follower/social graph, weaker for cold-start new accounts) or YouTube Shorts. Cross-post the same vertical clip to Instagram Reels and YouTube Shorts too — minimal extra cost, YouTube Shorts specifically offers the longest content shelf life/evergreen discovery even if it's not the primary growth engine.

## First Milestone to Build Toward
A user can sign up (Firebase Auth email/password), the app checks their Play Age Signals bracket, and they land on a home screen showing "Welcome, [username]." This proves auth + age-gating + navigation work together before adding anything else.

## Open / Not-Yet-Decided Items
- State management library — DECIDED: Provider (see Tech Stack section for reasoning).
- Website tech stack — **DECIDED: Next.js**, chosen for strong first-party Firebase integration/docs, simple free deployment (Vercel), and server-side rendering (matters for SEO and for link previews when match clips get shared on social — a client-only site often renders blank to search engines/preview bots).
- Firestore security rules — WRITTEN and extensive (413 lines). Every sensitive field (rating, rankTitle, wins/losses, points, pointsBalance, subscription, accountStatus, isAdmin, skips, freeClipUsed, clipCredits, dayPassExpiresAtMs, dailyAwards, username) is Cloud-Function-only, matches/votes/challenges/usernames are closed to clients, and config/** is read-only. What remains is periodic re-auditing as fields are added, not initial authoring.
- Exact variable K-factor values per tier band, exact rating thresholds + minimum-matches-per-tier numbers for each of the 10 ranks, and exact season soft-reset percentage — mechanics decided, precise numbers not yet set.
- **Rank-change announcements — BUILT and verified.** `functions/rankChange.js` holds the full copy set (10 ranks × 2 directions, the seed examples from the Ranking System section kept where they were good), plus a push on change and an in-app popup on next open.
  - **KEYED ON THE DESTINATION RANK PLUS DIRECTION, not on the pair.** The original design describes pairs, but a rating swing can skip a tier and pairs would need ~90 entries — most never seen, while the ones that DID fire would be the unwritten ones. Twenty lines cover every possible transition including skips, and each is still specific to where you landed. A test walks every from/to combination and asserts none is missing.
  - **The GOAT displacement case is said honestly**, as the design asks: GOAT is the one rank that is a live top-five position, so it can be lost without losing a match. That player gets "You did not get worse. Someone else got better." rather than a decline message. `syncGoatTier` now returns exactly who it displaced so this can actually fire — without that the only honest line in the set was unreachable.
  - **Announced ONCE, after the GOAT sync.** A single finalize can move someone up a tier and then into the top five; notifying at each write site would push twice for what the player experiences as one promotion. Comparing against `lastNotifiedRankTitle` coalesces it.
  - **Two fields, deliberately**: `lastNotifiedRankTitle` (push) and `lastSeenRankTitle` (in-app popup). They legitimately differ — the push goes out while the app is closed, the popup waits until it is next opened — and sharing one would let the push silently swallow the popup.
  - **A brand-new account is never congratulated for existing.** The first read records the title silently, so "you are now Average Joe" never fires for merely signing up, which would devalue every real promotion after it.
  - **THE COPY AND THE LADDER ORDER ARE SERVED, NOT DUPLICATED.** The client asks `getPendingRankChange` rather than comparing the two fields itself, because doing it locally needs the rank order (to tell up from down) and all twenty lines. **The first attempt did exactly that and drifted immediately — the hand-copied order omitted Headliner, which would have called a promotion a demotion for anyone near it.** It also guarantees the push and the popup say the same thing about the same event. Asking is what marks it seen, so it fires exactly once.
  - **Verified against the deployed backend**: a first look announces nothing but records the title, a promotion returns the up voice, asking again returns nothing, a demotion returns the down voice, a multi-tier skip lands on the right message, displacement returns the honest line, and an unranked account is left alone. 8 live checks plus 11 local tests.
  - **VARIANTS — BUILT.** Three lines per rank per direction, sixty in total. It matters most for the ranks people actually bounce between: someone oscillating around a threshold would otherwise read the same joke every time, and a joke stops being one on the third read.
    - **The pick is DETERMINISTIC, seeded on the match count, never Math.random.** The push and the in-app popup call the copy function separately at different moments, so a random pick would have the notification say one thing and the app say another about the same event - exactly the drift that put this copy server-side to begin with. The seed changes only when a new match is played, which is also the only way a new rank change can occur.
    - Tests pin that the same seed always gives the same line, that different seeds reach different lines, that a junk seed still yields a real one, and that no rank reuses a line between the up and down voices.
- **Laugh Meter — BUILT** (`functions/laughMeter.js`, `lib/widgets/laugh_meter.dart`). Home now shows the rank title over a heat gauge filling toward the next rank, with a one-line caption. **The raw Elo number has been REMOVED from Home** and moved to the profile's stats card beside peak rating, which is the "detailed stats view" the Display decision names as where precision belongs.
  - **SERVED, NOT COMPUTED ON THE CLIENT.** The thresholds live in `rating.js`, and this project has already been bitten by copying the ladder into Dart: the rank-change copy was first written client-side with a hand-copied tier order that omitted Headliner, which would have called a promotion a demotion for anyone near it. One definition, one place.
  - **THE PART THAT TOOK THOUGHT: promotion needs BOTH a rating threshold and a minimum match count, so progress is two-dimensional.** A gauge showing only rating would sit visually FULL while the player stubbornly failed to promote — which reads as a broken gauge rather than a missing requirement. The bar always shows whichever constraint is actually binding, and when it is matches it says how many battles are left, because that is actionable and reveals nothing about the hidden RATING thresholds.
  - **NO NUMBERS APPEAR ON IT.** The captions are qualitative ("Halfway to Regular") rather than "38 rating to go" — a percentage or a delta would let anyone back-compute the thresholds the hidden-criteria decision exists to keep hidden. Pinned by tests that sweep every tier at every rating and assert no rating-sized number ever appears in the copy.
  - **The two ends of the ladder are handled honestly.** Hall of Famer does NOT fake progress toward GOAT, because GOAT cannot be reached by crossing a number — it points at the leaderboard instead. GOAT itself has no next rank at all, shows a full glowing bar, and its copy is about HOLDING the slot rather than climbing, since a player there can be demoted without ever losing.
  - **A REAL LAYOUT BUG WAS FOUND ONLY BY LOOKING AT IT**, which is why it was worth building an APK for. The bar rendered as a short grey stub with no colour: a bare child of a `Stack` sizes to ITSELF, so the gradient had zero height and painted nothing, and the track sized to the filled portion rather than full width — so a half-full meter had nothing to be half of. Fixed with `Positioned.fill` for the track and an `OverflowBox` so the gradient is painted across the whole width and then clipped. **Verified visually on a device**: full-width track, cold-blue-to-orange fill at the right fraction, title and caption in place.
  - **A DESIGN FLAW WAS ALSO CAUGHT ON THE DEVICE: the first version failed quiet and rendered NOTHING**, so one failed call removed the player's rank from Home entirely — strictly worse than the plain text badge it replaced. It now takes the rank title from the user document the caller is already streaming and shows that alone when the gauge cannot load. **A degraded meter loses the bar, never the identity.**
  - **A TESTING TRAP WORTH REMEMBERING**: the gauge appeared broken on the emulator because **no callable works there at all** — Play Services is broken on that image (`Unknown calling package name 'com.google.android.gms'`), and every callable fails with `[firebase_functions/unknown] 1 out of 2 underlying tasks failed`. Confirmed by opening the Judge tab and watching it fail identically. **Check whether ANY callable works before blaming a new one.** The gauge itself was then verified by temporarily injecting a value, screenshotting, and removing the injection.
  - **14 local tests plus 9 live checks** against the deployed backend.
- Report-to-ban moderation workflow specifics — not yet detailed.
- Marketing plan execution details (celebrity/comedian promo outreach, ad spend) — high-level only so far.
- Visual moderation provider — DECIDED: Google Cloud Vision SafeSearch (see Content Policy & Moderation's step 9a status note). Covers profile photos only; live in-match video moderation remains blocked on the Agora SDK's frame-observer limitation.
- Terms of Service / Privacy Policy — DECIDED/drafted and live at https://the-bully-league.vercel.app/legal (see the dedicated Legal Items section) — functional placeholder, still needs real lawyer review before public launch.
- Business entity formation — not yet done.
- Payment processor for future cash prizes — not yet selected.
- Rate limiting / daily match cap mechanism — DECIDED: no limit for V1, backlog item to revisit if bot/spam farming becomes a real problem.
- Exact video retention window length — DECIDED: 7 days.
- **GOAT-tier exclusive perks — DELIBERATELY DEFERRED (2026-08-18, the developer's call): decide when somebody actually reaches GOAT.** Cosmetics are ruled out for this product, so the live candidates are GOAT-only tournaments, priority matchmaking, and a GOAT mark on their rendered clips. Nobody is near the top five yet, and the beta will say more about what the best players actually want than a decision made now would. **The accepted cost**: if the beta does produce a clear leader, the top rank is just a title until this is answered.
- Operational plan for meeting Apple's 24-hour UGC report response SLA (see App Store Compliance) — requirement identified, day-to-day process not yet defined.
- UK GDPR compliance specifics — flagged as needed, not yet researched in detail.
- Repeat-opponent cooldown duration/logic — DECIDED: 1 day ideal, falls back to allow re-match sooner if no other opponent is available.
- Business/company name — deferred, not currently blocking (see Business Entity Formation section — entity/naming decisions pushed to when real payments actually go live).
- Ban appeal flow — BUILT: `BannedScreen` writes to `banAppeals/{appealId}` for console review, and a banned account can still reach the support form separately.
- Vote reminder push notification cadence — SETTLED AND BUILT: the sweep runs every 120 minutes, but any one person gets at most ONE reminder a day, only for under-judged matches closing within 6 hours, and never during Sixes and Sevens. The periodic half is the sweep, not the person.
- **Monetization model — DECIDED and written up** (see the Monetization Model section): 14-day no-card trial, then free spectating forever plus free ranked battling during Sixes and Sevens, subscription to battle any time. **NOT YET BUILT — nothing in the app enforces any of it.** Remaining numbers: exact free-tier practice cap outside the window, number of free monthly tournament entries, and final pricing (starting point $6.99/mo, $39.99/yr).
- **Pay-per-clip — DECIDED, purchase path not built** (see the Pay-Per-Clip section). **"First clip free" is now DECIDED AND BUILT** - every account's first captioned clip is free, then 250 points. The remaining open number is the $1.99 real-money price, blocked on IAP and therefore on a Play Console account.
- **ONE STATUS LADDER — a parallel "career title" track was built and REMOVED at the developer's direction. Do not propose another.** The idea was a second ladder of titles earned by accumulating points (Walk-In → Two-Drink Minimum → Road Dog → …), sitting beside the rank titles. The developer rejected it on sight: people "already can earn titles with ratings", and "having two titles seems annoying to keep up with for both the player and dev."
  - **For the player** a second named ladder dilutes the first rather than adding to it. If someone is both an Average Joe and a Road Dog, it is unclear which they *are*, which belongs on a profile, or which to mention. The rank titles get their prestige from being the answer to "how good are you", and a competing title makes that answer ambiguous.
  - **For the developer** every parallel system is another set of thresholds to tune, another set of copy to write, and a new class of collision to police. This is a solo project and that overhead is real.
  - **The tell, worth remembering generally**: building it required a test asserting the two ladders' titles never collide. Needing a guard so two systems do not trip over each other is a symptom that the second system is not wanted, not a problem to engineer around. **Prefer deepening the system that exists over adding one beside it.**
  - **What survives is the part that was doing the actual work.** The concern was real — rating falls, and a losing streak is exactly when people stop opening an app. But the answer is not an abstract title, it is that **a loss still earns points and therefore still moves you toward a clip you can post**. Home now shows the spendable balance with a progress bar toward the clip price ("100 more for the captioned cut of one of your battles") rather than a bare count or a title. That converts into something real, which a title never did.
  - **`points` (lifetime) and `pointsBalance` (spendable) both remain in the data model**, but only the balance is shown. The lifetime figure costs nothing, is written by the same transaction, and is the kind of usage data CLAUDE.md's Firebase Analytics decision calls for when tuning the economy.
- **Earning is confirmed real, not schema-only**: points come from `completeMatch` (played), `finalizeMatch` (won) and `castVote` (judging), all doubled inside the window. So the 250-point clip is roughly 25 matches, 10 wins, or 50 votes — the concrete numbers to react to if that price feels wrong.
- **POINTS ECONOMY — LARGELY RESOLVED AND BUILT (2026-08-17), around one principle: A GOOD SINK IS ONE YOU WANT AGAIN NEXT WEEK.**
  - **The developer's observation that forced this**: real demand for clips is low — maybe one or two a week, and only for wins. That breaks the clip as a primary sink, because **a clip is TERMINAL**. You want one, you get it, and then you want nothing, so points go dead the moment someone has covered the win they cared about. Worse, the points→clip path was **competing with the subscription's own headline feature**: we were selling "every ranked match captioned automatically" to people who want two clips a week and could grind for them. The paid tier was over-delivering on an axis nobody values.
  - **THE FIX: a DAY PASS — 24 hours of anytime battling, 500 points** (`functions/dayPass.js`). Access is **recurring** where a clip is terminal, so the grind never runs out of purpose. And it is the one thing a free player most wants and cannot otherwise have, since free battling is confined to Sixes and Sevens.
  - **It helps conversion rather than hurting it, and that is the counterintuitive part.** Someone who grinds two or three days for one day of anytime battling has just learned exactly what the subscription is and that grinding is a poor way to get it. **You cannot want what you have never had** — this is the sample. The effort ratio is the lever that keeps it a sample rather than a substitute, and it is one config number, so it is the ideal thing to A/B in the beta rather than argue about now.
  - **THE HONEST RISK, recorded rather than buried**: this gives away the thing being sold, and a committed grinder could in principle stay free. Contained three ways: the effort ratio, the vote cap below (without which passes would be nearly free), and a **kill switch**. **The price was deliberately set HIGH from the start** — nobody can experience a pass until enforcement is switched on, so starting low buys no information and costs optionality, while raising a price later is the most damaging pricing move available and lowering one reads as generosity. At 500 a pass is roughly 3 days of committed play or 8 of judging alone. **`dayPassEnabled` matters more than the price**: the worry is cannibalised subscriptions, which cannot be known until real money is on the table — a price is a guess, a kill switch is insurance, and removing a feature people rely on is exactly the move that needs to be instant rather than a release.
  - **Bounded so it cannot become a subscription in instalments**: one per Pacific day, enforced by the ledger id rather than a check, and passes never stack — an active pass refuses a second rather than extending. A test pins that the price is well above a day of capped judging.
  - **A pass grants exactly what a subscription grants and no more.** In particular it does **not** open Practice during the window: that rule binds subscribers too because it is a liquidity rule rather than a perk, and money must never be able to split the pool. Pinned by a test.
  - **THE VOTE CAP — BUILT, and the two only make sense together.** The developer asked what stops people picking random winners as fast as they can. The answer was: **nothing**. Judging paid 5 points a vote with no ceiling; the CAPTCHA session (25 votes) is friction, not a limit; and there is no watch-time gate. A clip was roughly 50 careless taps. Now `votePointsPerDay` (default 10) caps how many votes a day actually **pay**.
    - **Votes past the cap still COUNT — only the payment stops.** Refusing the vote would punish the app's most active judges for being active, which is the opposite of what the incentive exists to create.
    - **The real damage was never the points.** Careless votes are noise fed into the thing that decides rating, and vote confidence scales rating change by *total vote weight* — so a pile of thoughtless votes makes rating move **MORE while meaning LESS**, which is worse than those matches going unjudged. This was worth fixing even if points did not exist.
    - Counted per reason on the user document **inside the award transaction**, so two simultaneous votes cannot both slip past, and written **absolutely rather than incremented** so a new day resets — the exact bug the vote reminders hit at a day boundary. A missing counter means "not blocked", the missing-field trap again.
    - **`dayPassExpiresAtMs` and `dailyAwards` are both protected in `firestore.rules`** — two halves of one hole, since a client that could write the first grants itself a free subscription and one that could reset the second farms the currency that buys it.
  - **DELIBERATELY NOT DONE: paying more for votes that match the crowd.** It sounds right and it is a trap — it creates herd voting (pick who you think will win, not who was funnier) and punishes genuine minority taste. `judgeCalls` already records crowd agreement and is the right signal for **detecting** a near-random voter, not for paying them. CLAUDE.md separately warns against reputation-weighted voting arriving through the incentives door.
  - **Clip price stays at 250** (the developer's call). Clips are distribution — every posted clip is acquisition nobody paid for — so pricing them high is arguably backwards, but the access sink now carries the economy either way.
  - **A watch-time gate before the vote button unlocks IS BUILT** (`kWatchSecondsBeforeVote`, enforced by `MatchClipPlayer`'s `onWatchedEnough` in `VoteScreen`). It attacks the vote-farming exploit from the other end — the whole farm is speed — and it is the honest version of the point-per-vote reward, since a vote cast without watching carries no information and the vote-confidence weighting assumes it does. Until you have watched, the button is disabled with "Watch a bit of it first" rather than silently inert.
    - **It is CLIENT-SIDE ONLY, and that is a real limit rather than a detail.** A scripted client never renders a player, so this deters casual farming and does nothing against a determined attacker. It is deliberately stacked with the defences that ARE server-side — Turnstile, one ballot per account, the account-age vote weight, and the daily vote-points cap — rather than relied on alone. Making it server-enforceable means reporting watched time from the client, which is equally forgeable, so the only real fix is the same fingerprinting/anomaly work already filed under V2 vote integrity.
  - **The subscription's pitch stays the full bundle** (developer's call): battle any time, tournament economics, stats, and automatic clips as a convenience rather than the headline.
  - **Verified**: 20 live checks against the deployed backend — buying spends from the balance and never the career total, a second purchase the same day is refused even after the first lapses, a client cannot forge either protected field (with a control proving the write path works) — plus 18 local tests. Hit the documented Cloud Run 401 on the new callable; **two checks initially "passed" only because the call was erroring**, so the whole set was re-run after the redeploy rather than trusted.
- **Points economy — WHAT REMAINS OPEN.** The developer asked to "brainstorm HARD" on what people would genuinely want to earn and spend points on, and this has not been settled. Cosmetics are ruled out (see below). Candidates raised, roughly in order of strength: **points buy a highlight render** (the strongest — it is the exact thing people want, it costs real money so points have genuine backing, and it is the free-tier on-ramp to the flagship paid feature); **points buy tournament entries** (direct line from grinding to prizes, but mint carefully once entries carry cash value); **career points as a permanent parallel ladder** (rating goes down, points only ever go up — "rank = how good you are now, career points = everything you have ever done", with its own all-time leaderboard and volume-earned titles distinct from skill-earned rank titles); **merch**; and **extra skips, hard-capped**. Flagged as needing real legal care before building: **raffle/giveaway entries**, since a chance-based prize draw is a different legal regime from the skill-contest framing. Ruled out: anything that boosts a clip's visibility in the feed — grind-for-visibility undermines "the funniest content rises" exactly as paying for it would. **The structural principle: points need a sink that costs real money, or they are monopoly money.**
- **Bio-reveal length — RESOLVED AND BUILT: 10 minutes is now safe, and settable.** The developer chose 10 minutes (or until both tap Ready). The objection was never the length itself — the reveal already ends the moment both players tap Ready, so the maximum only ever matters when one of them *doesn't*, which made a 10-minute window really "how long can an absent opponent hold you hostage before a no-contest". That is now **bounded by presence rather than by the clock**, so the window can be as long as wanted:
  - The `bioRevealSeconds` ceiling went from **300 to 900**, so 600 no longer falls back to the default.
  - `setMatchReady` gained a **heartbeat mode** (`ready: false`), written every 20s by the bio reveal screen, recording `lastSeenAt.{uid}` on the match.
  - **Judged on presence, NOT readiness — this is the whole design.** With a long reveal a player may legitimately sit thinking about their material for minutes without tapping Ready, and ejecting them would silently collapse a ten-minute window back to seconds for anyone whose opponent taps Ready quickly. Only a genuinely silent opponent counts as gone.
  - `releaseUnresponsiveMatch` settles the match as `abandoned` and **spends no skip** — a skip is for declining someone you were offered, and this player was stood up. Nobody is forfeited either: failing to arrive at a bio reveal is not the broken promise that an accepted-then-abandoned challenge is. The player goes **straight back to searching**, since they passed consent and the camera check moments ago.
  - **A real bug was caught while writing the tests**: the no-heartbeat fallback read `match.createdAt` as a plain number, but it is a Firestore `Timestamp`, so it evaluated to `NaN`, fell through to 0 and silently disabled the fallback — meaning a player who never sent a single heartbeat could **never** be released. Precisely the one case the feature exists for. Pinned by a regression test.
  - **Verified against the deployed backend** with three real accounts: a freshly paired opponent cannot be released on, a heartbeat records presence without marking ready, Ready still marks ready, an absent opponent can be left, the match settles as abandoned and never reaches voting, **no skip is spent**, a READY opponent is never released on however quiet, and a non-participant cannot settle someone else's match. 8 live checks plus 12 local tests. **Hit the documented Cloud Run 401 on the new callable again; a plain redeploy fixed it** — and worth noting two checks initially "passed" only because they were also 401ing, so the whole set was re-run after the fix rather than trusted.
- SUPERSEDED note — the developer wants to try **10 minutes** (or until both tap Ready) instead of 60s. **Blocked on one code change**: `matchSettings.js` bounds `bioRevealSeconds` at **300**, so 600 would be rejected and silently fall back to 60. Worth knowing before setting it: the maximum is not a target (the screen already ends the moment both players tap Ready) — it is **how long an AFK opponent can hold you hostage**, and at 10 minutes that is 10 minutes ending in a no-contest, a sixth of the whole Sixes and Sevens window. 3 minutes was the counter-suggestion. It is one live-config value, so it is a good thing to A/B in the beta rather than argue about.
- **Player directory — BUILT, with its safety rules as part of the feature rather than a later hardening pass** (`functions/playerDirectory.js`, `searchPlayers`, plus `PlayerSearchScreen` and an opt-out on the profile).
  - **Why it needed care at all**: everything else in this app pairs people **randomly**, which means nobody can be sought out. A searchable list of names and faces removes exactly that protection, in an app whose premise is insulting strangers.
  - **Four rules, all enforced server-side** because none can be applied by a client query: anyone can **remove themselves permanently**; a **block hides both people from each other in both directions** (hiding only the blocked party would leave the blocker findable, which is backwards — they are the one who asked not to be contacted); banned accounts are never listed; and you never find yourself.
  - **A result carries a name, a face and a rank, and nothing else.** The profile exists to give an *opponent* ammo during a match — hometown, job and the volunteered ammo text are fine for someone you were just paired with and wrong for a stranger who came looking for you. Only the **first** photo is exposed, since CLAUDE.md requires that one to be a clear face shot and handing a whole gallery to a stranger is a different thing. A test asserts each of those fields is absent from the serialised result, so adding one later fails loudly.
  - **Listed by default, with an explicit opt-out** — only a literal `false` hides someone, because every existing account lacks the field and defaulting to hidden would leave the directory permanently empty. The toggle **writes immediately** rather than waiting for Save: somebody switching it off wants to stop being findable now, not when they remember to press a button. It reverts on failure so the switch never claims a state the server does not have.
  - **Search needed a new `usernameLower` field** (Firestore has no case-insensitive or substring search) plus a **backfill for every pre-existing account** — a range query matches only documents where the field exists, so without it every existing player would have been silently unsearchable while looking normal everywhere else. That is the fifth time this project has met the missing-field trap; the backfill is kept at `functions/live/backfillUsernameLower.js` and is idempotent.
  - **Gated from the start**, like the stats card, rather than opened now and restricted later.
  - **A minimum query length of 2**, refused rather than returning everyone: a one-character search is browsing the userbase, which is not what this is for. The client debounces so typing a name is one search rather than one per keystroke.
  - **Verified against the deployed backend** with six purpose-built accounts: an ordinary player is found; an opted-out one is not; a banned one is not; someone I blocked and someone who blocked me are both absent; I never find myself; the card carries only name/face/rank with hometown, profession, ammo text, rating and the second photo all confirmed absent; search is case-insensitive; a one-character query returns nothing; and a player can re-list themselves. **15 live checks plus 12 local tests.**
  - **CHALLENGING FROM THE DIRECTORY — NOW BUILT.** Each search result carries a Challenge button that calls `challengeFriend` with the name it just displayed. This was blocked on the friend-battle invite mechanism, which turned out to be a username rather than a link - so the two halves already fitted together and only needed wiring.
    - **It says the battle is UNRATED, on the screen.** Someone who went looking for a specific person and challenged them would otherwise reasonably assume it counted; it deliberately moves no rating and pays no points, because choosing your own opponent is exactly the collusion vector random pairing exists to prevent. What it does get is the recording, the crowd's verdict and a clip.
    - **The safety rules are unchanged and were re-checked through the new route**, since a directory is the one place in this app where somebody can be sought out rather than met at random. A blocked player is not merely hidden from the results - the server refuses the challenge even when the name is known by other means, in wording **byte-identical** to a missing player's, so the new button cannot become a way to detect that you have been blocked.
    - **THE SEAM WORTH TESTING**: the directory returns the DISPLAY-CASE username while `challengeFriend` resolves through `usernameLower`. Had those disagreed, the button would have failed for every player whose name is not already lowercase - almost all of them - and the failure would have read as "that player doesn't exist". Pinned by a live check using a deliberately mixed-case name.
    - **The button goes inert once sent** rather than staying tappable: the server caps outstanding challenges at three per sender, so a repeat tap would spend that allowance on the same person and then start failing for no visible reason. Errors are shown on the row they came from, not in a snackbar that outlives it.
    - **8 live checks** (`functions/live/directoryChallengeChecks.js`).
- Friend Battles — BUILT (see the Friend Battles section). The invite mechanism is a USERNAME rather than a link or code, which is what keeps it free at every tier and needs no link infrastructure.
- **Judge progression track — RULED OUT (2026-08-18, the developer's call), for the same reason the career-title ladder was removed.** It is a second set of titles beside the rank titles, and the decision recorded under ONE STATUS LADDER binds it: two ladders are annoying for the player to keep up with and for the developer to tune, and a competing title dilutes the answer to "how good are you". **Do not propose a third.**
  - **The concern behind it was real and is already served**: a spectator who never battles does need a reason to come back. That is points, the daily voting streak, the daily judging quest, and now the two utility rewards below - none of which is a title.
- Voting incentive point values and streak bonus amounts — structure decided, exact numbers still placeholders pending real playtesting.
- **Voting guardrails — RESOLVED.** The dedicated design conversation happened and the work shipped: confidence-weighted rating (chosen over a minimum-vote threshold), the fewest-votes-first judging queue, and the live scoreboard gated so nobody sees the score before they vote. The original risk — a single vote settling a ranked match — is closed. Full write-up in Problems To Solve Later → "Voting guardrails". The vote window running from pairing rather than completion, previously listed here as open, is **also resolved** - `voteWindowStartMs` reads `completedAt` first.
- Highlight reel branding specifics (intro/outro design, font/color template, whether to use background music) — production-quality requirement decided, visual/audio design not yet done.
- App name — DECIDED: "The Bully League" (see the Branding section). Domains and most handles checked; TRADEMARK CLEARANCE IS STILL OPEN and is the one IP action worth taking.
- Quality-flag abuse detection mechanism/threshold — safeguard decided, exact implementation not yet designed.
- Daily "prime time" notification — DECIDED, fully specified and BUILT: "Sixes and Sevens" (provisional name), 6:00–7:00pm Pacific, one global moment (see Core Match Flow). The Home countdown, the daily push and its last call, the live online count, pre-commitment, the quiet-queue nudge, the tutorial line and the qualification rule are all live. The 2x POINTS multiplier is live too (`eventWindowMultiplier` in `pointsSettings`), applied to battling and judging alike.
- Async matchmaking revision (standing challenges + "battle now?" instead of scheduling) — designed, decided and BUILT (see Async Matchmaking Revision).
- **Non-points rewards for voting — BOTH CHOSEN AND BUILT (2026-08-18)** (`functions/judgeRewards.js`): priority matchmaking AND extra skips with a hard daily ceiling. The point of both is that judging must earn something USEFUL to a competitive player who will never spend a point.
  - **Priority matchmaking is the safe one** - paired ahead of the queue. Essentially no abuse surface, and it helps the liquidity problem rather than merely not hurting it, since it pulls the people who keep the ladder credible into matches faster.
  - **Earned skips are the dangerous one, and the constraint is not optional.** Skips exist to be scarce: the 3/day cap is what stops opponent cherry-picking, which corrupts ranked and is a collusion vector. **Skips are worth MORE to a rating-manipulator than to an honest player**, so if voting can mint them without a ceiling a determined user votes ten times and gets effectively unlimited dodges. Required when built: a hard total daily ceiling (never more than ~5/day however many votes are cast) and expiry at the daily reset rather than banking up.
  - **BUILD NOTES.**
    - **Priority is expressed as WAIT TIME, so it rides the tiebreak matchmaking already had** rather than adding a new axis. A judge's queue entry is stamped with a bounded head start at queue time, and the comparator subtracts it from `joinedAt`. It applies to opponent SELECTION only, never to tier widening - widening decides how skill-appropriate a pairing may be, and rewarding judging with worse-matched opponents would be a punishment dressed as a perk. Nobody is ever excluded, only re-ordered.
    - **A REAL DESIGN BUG WAS CAUGHT BY A FAILING TEST, and it is the kind that would never have surfaced in use.** The bonus was first set to 2 minutes - but a queue entry becomes a STANDING challenge after 90 seconds and is then sorted behind every live waiter anyway, so the live candidates competing on wait time span at most 90 seconds. A two-minute bonus therefore **exceeded the entire window it operated in**, making an active judge beat every live non-judge outright: a separate priority queue wearing a tiebreak's clothes. Now 45 seconds, with a test asserting it stays under `STANDING_AFTER_MS` so the two constants cannot drift apart silently.
    - **Earned skips are DERIVED from the day's vote count, not stored as a balance.** There is no second number to keep in step and nothing to reset: a new day changes the key and they are simply gone, which is what "expire with the daily reset rather than banking up" has to mean.
    - **ONE DAY BOUNDARY, and this was the subtle one.** The counter is keyed to the same **UTC** day the skip allowance resets on, even though vote POINTS are keyed to the Pacific day. Two boundaries would let somebody earn skips at 4pm Pacific, watch the UTC day roll at 5pm, and arrive at a fresh base allowance still holding the earned ones.
    - **`HARD_TOTAL_SKIP_CAP` is its own named constant** rather than implicit arithmetic, because it is the number that actually protects ranked. If the base allowance is ever raised for subscribers, the ceiling must be reconsidered deliberately rather than drifting upward as a side effect - pinned by a test that raises the base and asserts the total does not follow.
    - **Recorded on EVERY vote, including votes past the points cap.** That cap exists to stop farming the currency, not to stop counting that somebody judged something; the rewards have their own separate ceilings. Best-effort, like every other reward path - a failure here must never fail the vote that earned it.
    - **The allowance read now reports `earned` separately**, so the client can say where the extra came from. An allowance that silently grows is a reward nobody knows they got.
    - **13 local tests, 6 new pairing tests and 14 live checks** against the deployed backend, weighted toward the ceiling: ten thousand votes mint no more than the cap, yesterday's judging buys nothing today, and a judge who has spent their whole base allowance still holds exactly the earned ones while a non-judge in the same position holds none.
    - **NOW SURFACED IN THREE PLACES, which was the half that made any of it matter.** A reward nobody is told about changes no behaviour.
      - **At the moment it is EARNED**: the vote snackbar leads with "Skip earned" on exactly the vote that crossed the threshold, and says nothing about it on any other vote. It outranks even the daily streak there, being rarer and the only one of them useful to somebody who will never spend a point. The `skipJustEarned` flag is computed **inside the same transaction that writes the counter**, so two votes landing together cannot both claim it or both miss it - and it is reported rather than stored, being true for exactly one response.
      - **Shown even when the vote paid no points**, since the daily points cap and the skip threshold are separate ceilings: a capped voter is still earning skips, and the old snackbar only appeared when points were paid.
      - **Where it is SPENT**: the skip button reads "3 left today, 1 from judging" - but only when judging actually paid for something. For everyone else it is the plain count, because an unexplained mention of judging is noise.
      - **While WAITING**: the matchmaking screen confirms "You judged today, so you are ahead of anyone who just queued", read once from the enterQueue response since the bonus is fixed for the life of a queue entry. Deliberately NOT shown to non-judges as a nudge - that screen already carries the quiet-queue hint pointing at Sixes and Sevens, and two competing calls to action in front of somebody waiting to battle is one too many.
    - **16 live checks** now, including that the client is told its head start on the way in and that a non-judge is told zero rather than left guessing.
  - **Still explicitly forbidden: increasing a frequent voter's VOTE WEIGHT.** It is the obvious-sounding reward and the wrong one - it concentrates influence over outcomes in a small group and is straightforwardly gameable. Reputation-weighted voting is filed under V2 vote integrity and must not arrive through the incentives door.
- Paid ambassador/referral program — payout structure and target communities not yet designed.
- Daily quest system — BUILT (`functions/quests.js`): three quests a day chosen deterministically from the Pacific day key, one of them always a judging quest, rewards paid from the existing points ledger. The weekly recap is built too. Reward VALUES remain placeholders like the rank thresholds.

## Home screen overhaul — IN PROGRESS (2026-09-14)

A full redesign of the Flutter Home screen to a premium mobile-game
aesthetic, driven by a developer-supplied reference image treated as the
PRIMARY VISUAL SOURCE OF TRUTH. Two cinematic hero cards were built first
(previous work); this section covers the header, the status card, and the
account screen. Built and device-verified on the emulator (Pixel_9, debug).

**HERO ART IS PURE BACKGROUND, all dynamic text is a Flutter overlay.**
`lib/widgets/home/hero_mode_card.dart` (`HeroModeCard` + `RoastHero`) and
`event_window_banner.dart`'s tournament hero lay the developer's PNGs
(`assets/home/tournament_hero.png` 1254x1254, `roast_hero.png` 1536x1024)
behind a glow border + scrim, with TOURNAMENT / 8 ROASTERS. 1 CHAMPION. /
info chips / ENTER TOURNAMENT and ROAST A STRANGER / RANDOM OPPONENT. REAL
ROASTS. / FIND A MATCH all as live Flutter widgets. Tournament = gold glow;
Roast = pink glow; dark breathing room between them, no "OR" divider. The
card aspect ratios match the art (tournament 1:1, roast 3:2) so the side
banners/faces are not cropped. The Roast "VS" sits above the title via
`centerAlignment: Alignment(0, -0.5)` (it overlapped the title at dead
centre). **BOTH hero pills now carry a top-right "?" help explainer
(2026-10-03, developer's call for continuity).** The tournament one
(`_showTournamentInfo` in event_window_banner.dart) was there already; the
Roast a Stranger one (`_showRoastInfo` in hero_mode_card.dart, wired via
`HeroModeCard`'s existing `topRight` slot) was added to match - same
`Icons.help_outline` at iconSize 28 on a black-0.42 disc, opening an
`AlertDialog` with pink section headings (How it works / How you win / Keep
it funny) explaining the ranked random 1-on-1. Device-verified on the Moto.

**HEADER — wordmark + tagline + bell + profile avatar.** The AppBar is now
two lines ("The Bully League" over "REAL PEOPLE. REAL ROASTS.",
toolbarHeight 72) with the notifications bell and a circular profile avatar.
**The avatar opens ACCOUNT & SETTINGS, deliberately NOT the public Profile
tab** — the bottom Profile tab is the player's public identity; the avatar
is account management. New `AccountScreen`
(`lib/screens/settings/account_screen.dart`) is a hub over screens that
already exist: Notifications, Appearance, Blocked players, Sign out, Delete
account. (Sign out lives one level in here, not as a top-right one-tap
button a real user once hit by accident.)

**PLAYER STATUS CARD — replaces the flip card, and SHOWS NUMBERS.**
`lib/widgets/home/player_status_card.dart` (`PlayerStatusCard`) is one
horizontal gold-bordered panel: on the left a rank-medal emblem + the tier
title (e.g. DOOR GUY) + an XP progress bar + "870 / 1,200 XP"; on the right
"GLOBAL RANK #1,482".
- **This DELIBERATELY SOFTENS the hidden-criteria / "laugh meter leaks no
  numbers" rule** — the card shows career XP over the next title's threshold
  and the exact global position. The developer chose this explicitly
  (2026-09-14) to match the reference, continuing the same softening the
  meter's percent readout already made (2026-09-12). It does NOT reverse
  one-status-ladder: it is still the one XP title, just with numbers.
- **XP/nextXP/tier are SERVED, not re-derived on the client.**
  `functions/laughMeter.js` now returns `xp`, `tierXp` and `nextXp` alongside
  the existing `title`/`fill`/`caption`, so the ladder thresholds stay in one
  place (functions/rating.js) — the client never hardcodes them. Deployed to
  `getLaughMeter`. GOAT/Hall-of-Famer have no numeric "next", so `nextXp` is
  null and the card shows the career XP alone with a full bar.
- **GLOBAL RANK is a client-side count aggregation** of users out-rating me,
  +1 — the exact query the Ranks board uses for the viewer's own position. It
  reads the hidden Elo and shows only the POSITION, never the rating.
- **Identity never disappears**: a failed meter still shows the streamed
  fallback title; a failed rank query just hides the rank column. The old
  username greeting line above the card was removed as redundant (the header
  carries the brand, the card carries the identity).
- **Tapping the card opens your PROFILE, not the Ranks board (2026-09-28,
  developer's call).** It is your identity card, so it goes to where you SEE
  who you are; the Ranks board is one tap away on its own tab. (Was pushing
  `LeaderboardScreen`; now pushes `ProfileScreen`. Device-verified on the
  Moto.) The top-right avatar still opens Account & settings, unchanged.

**A firebase deploy discovery-timeout bit again**: the first
`firebase deploy --only functions:getLaughMeter` failed with "Cannot
determine backend specification. Timeout after 10000" (the codebase is slow
to load for export discovery) yet exited 0, so the old function stayed live
and the card showed "870 XP" with no "/1,200". Fixed by redeploying with
`FUNCTIONS_DISCOVERY_TIMEOUT=120`. Worth remembering: a green `firebase
deploy` exit is not proof the function updated — verify the live behaviour.

**OVERHAUL — REMAINING ITEMS NOW BUILT (2026-09-14).**
- **Tournament banner side text — BUILT.** `HeroBannerText` on the tournament
  hero's `left`/`right` slots (functions/event_window_banner.dart +
  hero_mode_card.dart): LEFT `BE FUNNY / WIN VOTES / TAKE THE / CROWN`, RIGHT
  `PRIZES / STATUS / FAME`, small warm light-gold uppercase. Positioned by
  FRACTIONAL alignment over the art's OUTER banners (the art is a 1254x1254
  square in a 1:1 card, so BoxFit.cover crops nothing and the text stays
  locked to the banners at any width). The outer banners' crown emblems sit at
  ~7.5%/~92.5% across — the text centres on those (an earlier attempt landed
  in the gap between the outer and inner banners; there are two banners per
  side). `sideBannerX`/`sideBannerY` tune the placement.
- **Quick Actions row — BUILT + wired** (`lib/widgets/home/home_quick_actions.dart`):
  Daily Challenges (opens the `DailyQuests` sheet), Free Rewards (BUILT
  2026-09-15 - the daily-login reward, see below), Current Streak (live `voteStreak.days`).
  It REPLACED the tall inline `DailyQuests` list on Home (one route to quests,
  not two).
- **Featured section — BUILT and INTENTIONALLY HIDDEN AT LAUNCH**
  (`lib/widgets/home/featured_section.dart`, `FeaturedSection`). With an empty
  `items` list it renders **absolutely nothing** — no heading, no placeholder
  cards, no "Coming Soon", no blank space — because there is no real curated
  content yet and an empty section reads as a bug. **The architecture
  (`FeaturedSection` + `FeaturedItem` + the horizontal card row) MUST NOT BE
  REMOVED** just because it is invisible: it is the home for
  promotional/comedian spotlight clips (CLAUDE.md's Discovery/feed "Featured"
  decision). It is mounted on Home as `const FeaturedSection()` (empty). To
  light it up later, feed it a non-empty `items` list (a `featured` Firestore
  collection or curated config, plus the matching read rule) — nothing else
  changes. It deliberately does NOT query Firestore now, so it costs no
  per-load reads while hidden.

**Other overhaul tweaks the developer made along the way (all built):** the
Home header uses the approved branding PNG (`assets/branding/bully_league_header.png`);
the red Sixes-and-Sevens `WindowLiveBar` was removed from the top of the shell
(it obstructed design review; the widget remains, one line to restore); the
"I'm in tonight" pre-commit button was removed from the tournament banner (the
`_CommitRow` widget remains).

**PLAYER STATUS CARD — iterated heavily to a PURPLE identity design (final,
2026-09-14).** After several reference passes (`design_reference/` holds the
images), the card is a premium rounded rectangle
(`lib/widgets/home/player_status_card.dart`): a **thin purple/magenta border**
with a restrained purple glow, a rich near-black / dark navy-purple base with
**plum illumination toward the top-left/edges** (centre stays dark), the real
illustrated rank crest floating with a warm **gold** ambient glow behind it,
bold white rank title, a **glossy rounded gold XP capsule** on a dark charcoal
track, muted-gray XP number, a faint purple-gray divider, and GOLD on the data
only (badge glow, XP fill, Global Rank number, chevron). This encodes the
color hierarchy the developer stated is intentional (see the memory
`color-hierarchy-identity-purple-event-gold`): **identity/progression =
dark + purple/magenta + gold data accents; tournament/event = gold/amber**,
and the identity card must not visually compete with the gold Tournament hero.
XP/progression/Global-Rank logic and the rank-asset mapping are unchanged. A
recurring gotcha worth noting: when the XP bar was switched to a rounded
capsule it collapsed to a stub because a `Stack` of only `Positioned.fill` +
`FractionallySizedBox` children has no intrinsic width — the fix was a
full-width `SizedBox` track child to size the bar.

**Rank badge assets:** the 10 crests live in `assets/ranks/`
(`rank_01_open_micer.png` ... `rank_10_goat.png`, mapped by tier title in
`rank_badges.dart`, `BoxFit.contain`, no clip/square). The developer's "final"
export had the editor's transparency **checkerboard baked in as opaque pixels**
around each crest (showing as a "white outline"); a one-off flood-fill cleanup
(`sharp`, border-connected gray+light pixels -> alpha 0, originals backed up)
restored true transparency. **If fresh badge exports ever look outlined again,
they were flattened onto the checkerboard — re-run that cleanup or re-export
with a genuine alpha channel.**

### Rank tier badges on the Player Status card — BUILT (2026-09-14)

The developer supplied 10 illustrated rank crests in `assets/ranks/`
(`rank_01_open_micer.png` ... `rank_10_goat.png`), added to `pubspec.yaml`
(`assets/ranks/`). `lib/widgets/home/rank_badges.dart` maps them by the tier
TITLE the backend returns (`rankBadgeAsset(title)` + a `RankBadge` widget),
and the Player Status card renders the player's actual crest (~60px, soft
gold glow) in place of the interim drawn shield. The shield remains only as a
fallback for an unmapped title or a failed image load, so the badge slot is
never empty.

**NAMING MISMATCH — RESOLVED by renaming the tier (developer's call,
2026-09-14).** The backend's 9th tier was titled "Hall of Famer" but the
badge set named that crest "Featured Talent" and shipped no "hall_of_famer"
file. The developer chose to **rename the tier "Hall of Famer" → "Featured
Talent"** so the title matches the art. Applied in `functions/rating.js`
(XP_TIERS + RANK_TIERS), `functions/rankChange.js` (the UP/DOWN copy re-keyed
and reworded off the "Hall of Fame / plaque / archive" imagery onto a
"featured / on the poster / the draw" theme), the live-check description, the
rankChange test, and the client badge map (`rank_badges.dart`). Tests pass
(rankChange 16, laughMeter 14, rating 17). **No migration needed** — no
account is at that tier (5000 XP), so no stored `rankTitle` said "Hall of
Famer". The remaining **badge-number wrinkle is accepted as-is**:
`rank_08_featured_talent.png` is numbered below `rank_09_legend.png`, yet
Featured Talent is ABOVE Legend on the ladder — the filenames just do not
track tier order, which is harmless. Historical CLAUDE.md prose still
mentions "Hall of Famer" in explanatory passages; the authoritative rank
list (Ranking System) and the code are the source of truth.

## Free Rewards — daily login reward — BUILT (2026-09-15)

The Home "Free Rewards" quick-action card, previously a "coming soon"
placeholder, is now a real daily-login reward. Open the app, tap Claim once
per Pacific day; escalating 7-day cycle that resets to day 1 if you miss a
day - the vote-streak habit loop applied to simply showing up.

- **PURE CLAIM** (the developer's design choice): no battle, no vote, no
  activity - the whole job is a reason to OPEN the app daily.
- **Schedule (placeholder, in config):** days 1-7 pay 20/30/40/50/60/80/**150**,
  day 7 being a big points CLIMAX rather than a separate reward type (a clip
  token / day pass) - kept to ONE currency for V1 to minimise integration
  surface; a trivial future upgrade. ~430/week for showing up, well under
  active-play earnings.
- **Server-minted, so a Cloud Function not a client write** (`functions/dailyReward.js`,
  `claimDailyReward` + `getDailyRewardState`, deployed). Points flow through
  `awardPoints` (the one XP/points chokepoint), idempotent per Pacific day via
  a `daily_reward_<dayKey>` ledger entry - a retried tap or two racing devices
  can never pay twice. The cycle bookkeeping (`dailyReward: {lastClaimDay,
  cycleDay}` on the user doc) is written in a transaction and **protected in
  firestore.rules** (a client that could rewind `lastClaimDay` would re-claim
  freely). The Pacific day key matches the streak/quests/day-pass/event window.
- **Values live in `config/pointsSettings.dailyRewards` ({schedule:[7],
  enabled})**, bounds-checked (a dirty or wrong-length schedule is discarded
  wholesale for the default; only an explicit `enabled:false` disables). So
  the whole reward can be retuned or switched off from the console without a
  release - which is deliberate, because **the developer intends to review the
  entire rewards/monetization/XP model with an advisor**, and these numbers are
  provisional placeholders for that review (see the memory
  `economy-needs-advisor-review`).
- **Client:** `lib/core/services/daily_reward_service.dart` (callable wrappers,
  fails quiet - a failed state fetch shows NO "claim ready" cue rather than a
  false one) + `lib/screens/rewards/daily_reward_sheet.dart` (a gold-themed
  claim sheet: the 7-day cycle as day tiles, today ringed/lit, claimed days
  checked, day 7 accented with a trophy, a gold Claim button flipping to
  "Claimed today - come back tomorrow" with a "+N points" flourish). The Home
  card (`home_quick_actions.dart`) is now a stateful `_FreeRewardsCard` showing
  a gold "claim ready" dot when unclaimed, opening the sheet on tap.
- **14 pure tests** (`functions/test/dailyReward.test.js`: cycle advance/wrap/
  reset, config validation, Pacific prev-day arithmetic). **Verified on the
  emulator end to end:** the card showed the ready dot, the sheet rendered the
  cycle, claiming flipped D1 to a check with "+20 points", the wallet balance
  rose 570 -> 590 (proving the real server mint), the state re-fetched to
  "Claimed today", and the card's dot cleared. Both fresh callables returned
  the app-level JSON auth error (not a Cloud Run 401), so no manual IAM fix was
  needed.
- **REMINDER PUSH — BUILT (2026-09-29)** (`functions/dailyRewardReminder.js`,
  scheduled `dailyRewardReminder` every 30 min). Fires ONCE per Pacific day, in
  the EVENING (>= 8pm Pacific, tunable `TARGET_HOUR_PACIFIC`), to token-holders
  who have NOT claimed today's reward - "Grab it before midnight, the day is
  about to reset." The evening slot is deliberate: the reward resets at Pacific
  midnight so the urgency is real, it sits AFTER the 6-7pm event push so the two
  do not cluster, and anyone who came for the window already claimed and is
  filtered out - so it only reaches people who did not engage all day, which is
  who it is for. New mutable `daily_reward` notification category (absent =
  opted in), toggle in `NotificationSettingsScreen`. Idempotent per Pacific day
  via a `stats/dailyRewardReminder` marker claimed BEFORE sending, capped at 200
  recipients. **The "claimed today?" filter runs in CODE, not a Firestore
  query**, because `dailyReward.lastClaimDay` is absent for never-claimed
  accounts and a `!=` query would exclude exactly the people to remind (the
  missing-field trap). 6 pure tests (`test/dailyRewardReminder.test.js`) +
  verified against real Firestore read-only (module seam loads, 18 token-holders
  queried and filtered, no-op before the target hour) + added to
  `scheduledJobScan.js`'s coverage. Deployed.
- **NOT built:** a day-7 clip-token/day-pass climax (kept points-only for V1).

## Fame (Follow comedians) — V1 BUILT (2026-09-16)

The app's SECOND axis, and the developer's core pitch made real: "play this
app and you can get famous - here is the roadmap to fame." Rank answers "how
good are you"; fame answers "how much of a draw are you." Followers are a
deliberately DIFFERENT axis from skill, which is why a public follower count
and a Fame board are wanted here even though a second SKILL/title ladder is
not (see the `fame-is-the-pitch` and `one-status-ladder` memories).

**The design (grilled with the developer, 2026-09-16):**
- **One-way follow** (no approval), like TikTok/YouTube. Blocks still apply.
- **Follower count is PUBLIC** - shown on profiles AND as the actual number
  next to names (developer's explicit call, overriding the initial private-
  count caution: a visible count is a real motivator). No star/marker - the
  number itself is the recognition.
- **A "Fame" tab beside Ranks** ordered by follower count. The developer asked
  directly whether a most-followed board is harmful; the answer landed on: no
  real harm as long as it's clearly a DIFFERENT axis (fame vs skill), Ranks
  stays the primary tab, and - the load-bearing guardrail - **it carries NO
  rewards in V1**, which is what keeps it un-farmable (nothing to win = little
  reason to farm follows; and a farmed follow that never watches adds no real
  crowd).
- **No feed boost, ever** - followers must not push your clips up the
  merit-ranked Judge feed (grind-for-visibility is separately ruled out). The
  honest reach reward is your OWN crowd choosing to watch YOU.
- **In-app only for V1** - external links (socials/tickets) are a deferred
  fast-follow (curated handles + a leaving-the-app confirmation, never free-
  text URLs, because an 18+ app pointing at arbitrary URLs is a store/safety
  surface).

**What makes followers worth wanting (the flywheel):** be funny in front of a
crowd -> they follow you -> your crowd grows -> you perform to a bigger room ->
your clips reach further -> more follow. The payoff is recognition + audience,
never currency or power.

**BUILT:**
- **Backend** (`functions/follows.js`): a follow is a client-written own-doc at
  `follows/{targetUid}/followers/{followerUid}` (firestore.rules: own-write
  only, self-follow refused, so one account adds at most one follower to a
  target - same threat model as the live watcher count). `onFollowCreated` /
  `onFollowDeleted` triggers maintain the authoritative `users.followerCount`
  (floored at 0, in a transaction), which is PROTECTED in firestore.rules so
  it can't be faked. `getPendingFameMilestone` drives the milestone popup,
  mirroring getPendingRankChange (first look records silently; marks seen so
  it fires once). `lastSeenFameMilestone` is protected too. Milestones:
  10/50/100/500/1000 followers, each with an on-brand celebratory line.
- **Notifications** (new `followed_performer` category, absent = opted-in):
  `notifyFollowersOfGauntletPairing` fires when a followed comedian is PAIRED
  in the gauntlet/live tournament (hooked into climbPlay.js `_createClimbMatch`
  post-commit) - "X is up now, come watch" -> tap to spectate. Deduped once
  per performer per tournament (their first pairing), so a heavy battler never
  spams fans into muting. `notifyFollowersOfClip` fires when a highlight is
  published (hooked into publishHighlight.js) - "X dropped a new clip",
  deduped by a `fameClipNotified` flag on the match. Both best-effort. Fires
  only for gauntlet matches (spectatable + the performer consented to an
  audience), NEVER private ranked battles (no spectator path, no audience
  consent).
- **Client**: `follows_service.dart` (follow/unfollow + live isFollowing);
  `performer_profile_screen.dart` - the fame page (name/face/rank crest/big
  pink follower count/Follow button/their published clips), PUBLIC fields only
  (hometown/ammo stay hidden), reachable by tapping any player row on the
  Ranks or Fame board; the Fame tab in `leaderboard_screen.dart` (rows show a
  pink ❤ + count); `fame_milestone_popup.dart` wired into main_shell after the
  rank + badge popups. Fame wears the brand PINK throughout, distinct from the
  skill board and the gold event surfaces.
- **Indexes**: two composite indexes (player1Id/player2Id + highlight.published)
  for the profile clips query, deployed. The clips query is best-effort (a
  missing index / error degrades to "No public clips yet"), so it's safe.
- **4 pure tests** (`functions/test/follows.test.js`: milestone thresholds).
  **Verified on the emulator end to end**: RANKS/FAME tabs render; tapping a
  player opens their fame page ("0 Followers", Follow); tapping Follow fired
  the trigger, the streamed count rose to "1 Follower" and the button flipped
  to "Following"; the Fame tab then listed PlayerTwo at #1 with "❤ 1". The two
  fresh callables/triggers deployed with no manual IAM fix.

**FAST-FOLLOWS — NOW BUILT (doc corrected 2026-10-04).** The follow button is
wired into every discovery surface, reusing `FollowButton(compact: true)`:
- **Judge feed** (`feed_page.dart`) - a person-add icon on the right rail opens
  a "Follow a roaster" sheet listing both players with inline Follow pills
  (each row also taps through to the fame page).
- **Live spectator view** (`live_viewer_screen.dart`) - each performer's name +
  a compact Follow button, "so the crowd can back a performer right from the
  live battle".
- **My Battles** (`my_battles_screen.dart`) - a Follow pill for the opponent on
  each battle card.
- **"Tonight's Talent" lineup** (`watch_live_list.dart`) - a ❤ follower count
  under each performer's name, served by `spectator.js` (`player1Followers` /
  `player2Followers` off the authoritative `followerCount`) - verified it is
  actually populated, not a dead field.
- **Fame page** (`performer_profile_screen.dart`) - the primary Follow surface.

**Deliberately NOT on the vote-queue screen** (`vote_screen.dart`): it is a
focused JUDGING surface, and following a player before judging their battle
could bias the vote (the same reason the live tally is hidden there). The feed
already covers follow-while-judging on the primary content surface.

**CURATED EXTERNAL LINKS ON THE FAME PAGE — BUILT (2026-10-04).** The payoff of
following: a comedian's fame page shows their socials / shows / tickets.
DELIBERATELY CURATED, not free-text, because pointing out of an 18+ app is a
store-review/safety surface. `lib/core/social_links.dart` defines a FIXED
platform set - Instagram / TikTok / YouTube / X as HANDLE fields, Website /
Tickets as URL fields - with pure, tested (`test/social_links_test.dart`, 11
checks) normalise + build helpers: handle fields strip a leading @, pull the
handle out of a pasted profile URL, and validate a strict charset (no spaces /
slashes / injection); URL fields require an http(s) URL with a dotted host. The
app BUILDS the platform URL from the stored handle, so a handle field can never
carry an arbitrary link. Stored at `users/{uid}.profile.links` (a plain
own-profile client write, same path as the other profile fields - no backend).
- **Editor** (`SocialLinksEditor`, own profile only) - one field per platform,
  its own Save, writes the normalised map to `profile.links`.
- **Display** (`SocialLinksSection`, on the performer/public fame page) - pink
  "FIND ME ON" chips; renders nothing when the performer set no links. **Every
  tap goes through a "Leaving The Bully League" confirmation** before
  `launchUrl(externalApplication)` - the required discipline for external links.
- **The report-a-profile follow-up is now CLOSED (2026-10-04).** The fame page
  (`performer_profile_screen.dart`) gained a neutral ⋮ overflow menu (shown
  only on OTHERS' profiles) → "Report this player", opening the existing
  `ReportScreen(reportedUserId: uid)` (matchId is optional, so a profile report
  needs no match). This covers a malicious external link AND any abusive
  profile, mirrors the feed's "tucked-away ⋮, not a prominent flag" discipline,
  and strengthens Apple 1.2 flagging coverage on the profile surface. The
  leave-app confirm + curated link shape remain the first-line mitigation.

**STILL genuinely NOT built:** performer-authored "I'm live" broadcasts to
followers (a future creator/subscriber perk); and clips actually rendering on
the profile (the index is ready, but the beta has no published clips to show).
Fame is also the front of the FUTURE creator-economy
funnel (following -> crowd -> gifts/support when gifting ships -> the "earn
from your fans" hook), which is economy work for the developer's planned
advisor review, so V1 stays reward-free.

## Economy + Daily Gauntlet redesign — DECISION RECORD (2026-09-16)

A consolidated design the developer settled in conversation, to be reviewed
with an advisor before building (economy numbers are provisional - see the
`economy-needs-advisor-review` memory). **NOTHING here is built yet except the
rename** (below); the current single-elimination climb engine stays live until
the new format is built. This record SUPERSEDES the older "Sixes and Sevens IS
the daily tournament / single-elim climb" prose where they conflict.

### Rename: "Sixes and Sevens" -> "Daily Gauntlet" (DONE)
The nightly event is now branded **"Daily Gauntlet"** in all user-facing copy.
"gauntlet" was already the format's user-facing name ("you're in the
gauntlet"), so the daily event IS the gauntlet - consistent. Changed the live
`config/eventWindow.name` to "Daily Gauntlet" (so the banner, push, tutorial
line update with no release), plus the code defaults (`functions/eventWindow.js`,
`lib/core/services/event_window.dart`, `lib/app.dart`'s `kWindowName`) and the
two hardcoded UI strings (Rules screen, notification-settings category). The
time (6-7pm Pacific) is unchanged; only the NAME changed. Code comments still
say "Sixes and Sevens" (historical, harmless).

### The points economy: points buy TOURNAMENT ENTRY
The long-open "what are points FOR" question is answered: **points' primary
purpose is entry into the big/special prize tournaments.** This ties the whole
economy to the two things this audience actually wants - prizes and fame - and
makes the free nightly play the on-ramp to the paid prize events.
- **The Daily Gauntlet stays FREE to enter, always.** It is the liquidity/crowd
  engine, not a prize event. Gating it (even with earned points) backfires: the
  6pm push brings the most fresh installs, and a new player who hasn't earned
  points would find the marquee event locked on their first night; and the money
  in a live tournament is the CROWD (watching, gifting, fame), which a gate guts.
  This preserves the free-battler carve-out the monetization model depends on.
- **Special/big tournaments require entry** - points now, cash later (cash needs
  the deferred payment processor + entity). Free members spend earned points;
  the entry is a TON of points - **deliberately high enough to be achievable but
  so steep that subscribing is clearly the better path** (a subscriber's monthly
  free/discounted entries beat grinding). Exact amount is advisor-review +
  config-tunable.
- **Subscribers** get a capped number of free entries per month (the schema
  field `freeTournamentEntriesRemainingThisMonth` already exists) plus
  discounted fees - already in the monetization model.
- Buildable points-only with no processor when ready; the entry-deduction rides
  the existing points-spend path (pointsBalance + ledger, like the day pass).

### Special tournaments (scheduling) - NOT built
Occasional, admin-scheduled big events (a weekend "$1,000 night", etc.) that
carry the real prizes and the points/cash entry. The mechanism when built: an
admin creates a special-tournament doc (start time, entry cost, prize); joining
deducts the entry (points, or a subscriber free-entry) before check-in. The
daily one is never gated; only these are. Cash prizes/entry trip the deferred
geofencing/1099/processor/entity machinery; points-entry with points/no prize
is clean today.

### Daily Gauntlet - NEW FORMAT: Swiss "most wins", non-elimination
Replaces single-elimination. The developer's goals: everyone keeps playing (no
early knockout), most wins wins, and skill decides it rather than bracket luck.
- **NOT true round-robin.** Everyone-plays-everyone is quadratic (N-1 live
  battles each) and a live ~10-14min battle means one player fits ~4-5 battles
  in the hour - true round-robin only works for ~5 people. The scalable form
  that meets every goal is **Swiss / "most wins"**: everyone plays a set number
  of rounds (~4-5, config), each round paired against someone with a similar
  record they haven't faced, and the **most wins at 7pm wins**. Nobody is
  eliminated; skill (not a lucky draw) surfaces the winner.
- **It's an EVOLUTION of the existing climb engine, not a rebuild.** The climb
  already pairs by same-win-count. The changes: a loss no longer eliminates
  (track a W-L record), pair Swiss-style (similar record, no rematch), and rank
  by wins at window end with a tiebreak (Swiss standard: strength of opponents /
  head-to-head).
- **Stays LIVE in the window.** All battles still happen 6-7pm - this protects
  the live crowd, spectating, the fame system (followers get "X is up now,
  watch" and show up), the future gifting economy, and the "one crowd at one
  time" liquidity thesis. All-day async battles would spread the crowd out and
  undercut all of that.
- Champion crowned at window end by most wins.

### Async signup + the study phase (the "Tonight's Field" roster) - NEW
Async PREP, live PERFORMANCE - the reconciliation that keeps the event live
while adding the developer's all-day study idea.
- **Sign up any time during the day; battle live in the window. Signups CLOSE
  at 6pm** (field locks) - late joins would make the whole study-the-field
  promise meaningless.
- **"Tonight's Field" roster**: every signed-up entrant is viewable all day -
  anyone can open anyone's intro video + ammo and study them. This is a
  DELIBERATE reversal of the usual ammo-privacy stance (ammo is normally shown
  only to your matched opponent, because a searchable ammo database is a
  harassment surface). It is defensible IN a tournament because entering is
  opting in to being studied - but it is a real reversal, made on purpose.
- **Likely-opponent guidance, kept SIMPLE and DIRECT (the developer's explicit
  copy steer - not cheesy/hype).** Because it's Swiss, the exact bracket can't
  be predicted (that's what makes it skill, not luck) - but the entrants NEAR
  YOUR RANK are who you'll mostly face across the rounds. Surface them plainly:
  a quiet **"Near your rank"** grouping/label, NOT "Study these first - you're
  most likely to face them!!". Everyone stays visible (open study); the near-
  rank set is just a plain pointer to where your study matters most.
- A **provisional projected first matchup** may be shown, refining as more
  people sign up, clearly marked provisional until the 6pm lock - the "closer to
  start, the more accurate" mechanic, honest about being a projection.
- **The incentive loop this creates** (the point of the whole redesign): sign up
  early -> more time to study the field -> sharper opponent-specific jokes ->
  win more -> fame + prizes. Studying and joining early are both rewarded.

### Build status / sequencing
- **Built (2026-09-16): the Swiss format engine, backend, AND the async
  signup + study client.**
  - `functions/swissTournament.js` (pure engine) - Swiss pairing seeded by
    record then closest hidden Elo (so pairing is "closest rank"), non-
    elimination W-L, ties, forfeits, standings (wins/losses/strength-of-
    schedule), champion = most wins at window end. 16 checks + 1,200
    randomised full-tournament simulations.
  - `functions/swissPlay.js` (wiring) - async all-day signup (locks at window
    open), presence-gated live pairing (a `swiss.presence` map so day-old
    no-shows aren't handed a live opponent), result/tie/forfeit application
    from finalize, the `sweepGauntlet` backstop. Callables `signUpGauntlet` /
    `gauntletPoll` / scheduled `sweepGauntlet`, all deployed and smoke-verified
    (sweep runs clean against real Firestore, callables respond at the app
    layer). `matchFinalization.js` routes `match.swiss`.
  - `lib/screens/tournament/gauntlet_screen.dart` (`GauntletScreen`) - signup
    view, the **"Tonight's Field"** study roster (every entrant's intro + ammo,
    with a plain **"Near your rank"** chip on same-title entrants, sorted
    first - NOT a hyped cue, per the developer), the live standing/watch view,
    and the champion. Wired into `tournament_detail_screen.dart` behind a
    `format == 'swiss'` branch (bracket UI skipped). **Verified on the
    emulator end to end for the ASYNC half**: enter -> consent -> signup ->
    "You're in tonight's field" -> the roster (PlayerTwo/Door Guy flagged
    "Near your rank" and sorted above SoloProbe/Average Joe) -> study sheet
    with the opponent's ammo.
- **The wiring is now LIVE-VERIFIED end to end** (`functions/live/swissChecks.js`,
  22 checks against the deployed backend, all green): signup + intro gate +
  signups closing at window open; presence-gated pairing (a silent entrant is
  never handed a match); non-elimination results (winner 1-0 and loser 0-1 both
  stay in); Swiss re-pairing (the two winners meet, no rematch of a round-1
  pair); and the most-wins champion, with `sweepGauntlet` running clean. This
  exercises the exact seams a 2-device battle would, plus edge cases a manual
  run would not.
- **NOT yet done:** (1) a literal 2-device Agora battle in the live window has
  NOT been run - but the battle screen flow reuses the climb's already-device-
  proven path unchanged (same PreMatchScreen/bio-reveal/Agora battle, short
  `s_<hash>` match ids so the climb's channel-length bug can't recur), and the
  wiring is live-verified above, so the residual on-device risk is low; do the
  interactive 2-device run (a human is needed for the mic gate) before the
  daily flip if desired; (2) the daily creator still makes
  `format: "climb"` - flip `dailyTournament.js` to `format: "swiss"` +
  `swiss:{entrants:[]}` only after the live dry run; (3) the projected-first-
  matchup preview (the roster shows the field + near-rank, not yet a single
  fluctuating projected opponent); (4) the points-entry special tournaments
  and all economy numbers (advisor review).
- Runs in PARALLEL and UNUSED until the daily creator is flipped, so nothing
  changes for real users yet - the single-elim climb is still tonight's live
  Daily Gauntlet.

## Tournament model — DECISION RECORD (2026-10-09), BUILD NOW / LAUNCH BEHIND A FLAG

> **RETIRED (2026-10-12): the nightly Daily Gauntlet (both the `climb` and
> `swiss` formats), its auto-creator, its lobby chat, AND the old async/live
> bracket engine were all DELETED. The weekly Main Stage is now the ONE
> tournament system.** The Belt was re-pointed from the gauntlet to the Main
> Stage champion (`belt.js`'s `isMainStage`, format `"mainstage"`), and
> `finalizeMatch` now routes only `match.mainStage`. **The full implementation
> of every retired format is preserved at git tag `pre-gauntlet-cleanup`** — so
> this is rebuildable: to bring back a bracket-based special/cash tournament
> later, lift `tournament.js` / `liveTournament.js` / `tournamentPlay.js` (the
> arbitrary-size bracket engine) from that tag, or extend `mainStageBracket.js`.
> Deleted backend modules: `climbTournament`, `climbPlay`, `swissTournament`,
> `swissPlay`, `dailyTournament`, `tournament`, `liveTournament`,
> `tournamentPlay`, `tournamentNotify` (+ their tests and live-checks). Deleted
> client: the gauntlet screens (`climb_screen`, `gauntlet_*`), the old-bracket
> screens (`tournament_list`/`detail`/`lobby_screen`), `lobby_service`,
> `live_checkin`, `watch_live_list`. The sections below describing the gauntlet
> and the old brackets are kept as design HISTORY; they no longer run.

**This is THE authoritative tournament design and SUPERSEDES the prior
direction** (the 2026-09-16 "Daily Gauntlet = nightly Swiss/climb, crowd-judged
live" record, and the live-tournament crowd-voting model). **BUILD APPROACH
(developer's explicit call 2026-10-09): build ALL of this NOW - the live judges'
debate with open on-air voting, the chess-clock + interrupt battle format, the
callout, everything - but gate the whole tournament system behind a FAILSAFE
LAUNCH FLAG** (same pattern as the monetization system: fully built and deployed,
shipped OFF via config, flipped on only when tested and ready). You phase the
LAUNCH, not the feature set. There is NO v1/v2 feature split and NO solo-spoken-
verdict fallback - an earlier draft of this record invented that phasing; it was
wrong and is removed. Numbers (top-4, 5 judges, Thursday, battle clocks, min
games) are tunable placeholders per the economy-advisor-review discipline.

### BUILD STATUS (updated 2026-10-09)
- **DONE - the weekly-Elo QUALIFIER (first brick), deployed and flag-off.**
  - `functions/weeklyQualifier.js` (pure): `qualifyingWeek` (Wed-11:59pm-PST /
    Thu-00:00 Pacific week, DST-correct 169h), `mostRecentlyClosedWeek`,
    `computeStandings` (weekly Elo gain, ladder modes only, min-5-games floor).
    17 unit tests (`test/weeklyQualifier.test.js`).
  - `functions/weeklyTournament.js` + the `sweepWeeklyQualifier` scheduled job
    (every 15 min, in index.js): publishes the live board to
    `stats/weeklyQualifier` and freezes top-4 + 4 alternates to
    `stats/weeklyQualifierSnapshot` at the cutoff (idempotent). GATED on
    `config/tournament.enabled`, which is **false** - no-ops until flipped.
  - Collection-group index on `ratingHistory.at` added + deployed (the live
    check caught the missing-index `FAILED_PRECONDITION`, the usual trap).
  - Deployed. `functions/live/weeklyQualifierChecks.js` = **7/7 green** on the
    real backend; verified afterwards the flag is off and no residue remains.
  - No rules change needed (`stats/` + `config/` already client-read/server-write).
- **DONE - the Main Stage PURE CORES (built + tested this session, 2026-10-09;
  not wired/deployed, no UI).** All pure/deterministic, each with a
  `functions/test/*.test.js`: `mainStageBracket.js` (top-4 + #1 live-callout
  bracket), `mainStageBattle.js` (chess-clock + 2-interrupt battle state
  machine), `judgePanel.js` (5-judge hand-pick + most-judged autofill, finalists
  excluded), `tournamentAcceptance.js` (acceptance/alternate field resolution),
  `mainStageAssembly.js` (snapshot->field+panel+bracket glue, with a
  full-pipeline integration test). The judge-pool (most-judged-this-week) is also
  frozen on the qualifier snapshot. So the hard LOGIC of the Main Stage is done
  and verified.
- **DONE - the Main Stage LIFECYCLE WIRING (built + deployed this session,
  2026-10-09, flag-off).** The deterministic skeleton over the pure cores -
  `functions/mainStageLifecycle.js` (pure decisions: `buildMainStageDoc`,
  `confirmedFrom`, `lockOutcome`, `inviteResponse`, `calloutResult`, plus
  `storeBracket`/`loadBracket`; 20 unit tests) and `functions/mainStageTournament.js`
  (the Firestore wiring): `createFromSnapshot` (build the tournament from the
  frozen snapshot, invite finalists+alternates, idempotent by derived id),
  `lockDueTournaments` (Thu 4pm Pacific: resolve the confirmed field + 5-seat
  panel with banned judges excluded, or cancel for too few), `recordBattleResult`
  (each battle's winner advances the bracket; the champion completes the
  tournament, firing the shared `onTournamentCompleted` trigger). Three callables
  deployed - `respondToMainStageInvite`, `setMainStageJudges` (admin),
  `mainStageCallout` (the #1's live callout -> bracket) - plus the scheduled
  `sweepMainStage` (every 15m, create+lock), all GATED on
  `config/tournament.enabled` so they deploy inert like the qualifier.
  Live-verified against the deployed backend (`functions/live/mainStageChecks.js`,
  **8/8 green**): the create/lock/callout/result seams, the per-user ban
  exclusion, and bracket advancement to a champion.
  - **Two real seam bugs fixed, neither visible to pure tests:** (1) Firestore
    can't store an array that directly contains another array, which the
    bracket's `rounds` ([[semi,semi],[final]]) is - `storeBracket`/`loadBracket`
    map it to an array-of-`{matches}` at the storage boundary. (2) `belt.js`'s
    `isGauntlet` matched `createdBy === "auto"`, but Main Stage is auto-created
    too, so a weekly win would have moved the DAILY belt; now excludes
    `format === "mainstage"` (Main Stage grants the permanent Champion badge via
    the shared trigger, but never the belt), pinned by a belt test.
- **DONE - PRIZES (built + deployed this session, 2026-10-09).** See the
  "Tournament prizes" section: `functions/prizes.js` (`prizePlan` pure +
  `awardPrizeForTournament` hooked into the `onTournamentCompleted` trigger -
  points auto-award via `awardPoints`; non-cash recorded to `prizeFulfillments`
  with `wonAtMs`, notifies winner + admins; cash recorded, not paid). The player
  claim flow (Home banner -> `submitPrizeClaim`) and the admin dashboard's
  outstanding-prize ages are built. `$600 FMV` non-cash ceiling for now (no 1099
  below it); cash stays off pending processor/entity.
- **DONE - the LEAN LIVE CLIENT + SETTLEMENT (built this session, 2026-10-09;
  the developer un-parked it: "ok can we start building all this stuff?" ->
  "yes continue wiring and building everything").** The whole lean finals loop
  is now wired end-to-end, still inert behind `config/tournament.enabled`:
  - **Settlement backend** (`mainStagePlay.js` + `mainStageJudging.js`):
    `startMainStageBattle` (short `ms_<hash>` id, stamps player ratings +
    `mainStage:{...}` + the chess-clock config, stamps the matchId onto the
    bracket matchup for rejoin); `castMainStageJudgeVote` (open per-judge vote to
    `matches/{id}/mainStageVotes/{judge}`, `tallyJudgeVotes` with head-judge
    tiebreak + early-decisive close, on decided stamps `judgeWinnerId` + status
    completed + `finalizeMatch(force)` -> finals Elo + `recordBattleResult`
    bracket advance). `matchFinalization.js` routes `match.mainStage`.
    Live-verified `functions/live/mainStageSettleChecks.js` **8/8** (start,
    rejoin-same-match, non-judge refused, panel verdict settles + advances +
    moves Elo, and - new - a judge CAN spectate the live mainstage battle while
    a battler is refused).
  - **The stalled-panel FORCE-CLOSE backstop** (`forceCloseStalledBattles` in
    `mainStagePlay.js`, run from `sweepMainStage` every 15m): a battle whose
    judging window (`match.createdAt + judgeWindowMs`, default 12m) has elapsed
    with too few votes is force-closed so a quiet/absent judge can NEVER halt
    the whole show. Pure `stalledBattleVerdict` (missing-start safety; plurality
    + head-judge tiebreak; **a dead-even or silent panel advances the HIGHER
    SEED**, because a bracket must have exactly one winner - unlike a gauntlet
    tie). Idempotent claim (a real late vote wins the race). 8 pure checks +
    `functions/live/mainStageForceCloseChecks.js` **6/6** (a 13-min-old silent
    battle advances the #1 seed + moves Elo + advances the bracket; a fresh
    battle is left alone; a second sweep is a no-op).
  - **Spectating a mainstage battle** (`spectator.js`): the spectate gate now
    accepts format `mainstage` (running status `"live"`) and matches linked via
    `match.mainStage`, so the crowd AND the judges can watch the finals.
    `watchLiveMatch` deployed. +2 pure tests (spectator 16).
  - **Client**: `MainStageScreen` (front door: accept/decline, locked field,
    #1 callout routing, live "Play your match" / "Open the judges' room" /
    "Watch the battle" / "between battles"), `MainStageCalloutScreen`,
    `MainStageBattleScreen` (the chess-clock + interrupt transport, host-
    authoritative over the Agora data channel, driving the verified
    `MainStageBattleState` reducer; mic follows the floor-holder),
    `JudgesRoomScreen` (spectator video + open vote + the "N of M voted" live
    tally), crowd watch reuses `LiveViewerScreen`. Home `MainStageBanner` +
    `WeeklyStandingBanner`; a 4th WEEKLY tab on the Ranks board. All analyze
    clean; the battle reducer has 16 Dart tests.
- **2-DEVICE DRY RUN - DONE (2026-10-10), the live battle is verified on real
  hardware.** The full lean finals loop ran on two phones (Moto=MedalMoto,
  S22=ReviewS22): finalist banner -> Play your match -> consent -> camera check
  -> the chess-clock battle with bidirectional video, the clock-gate, Yield,
  both Interrupts, and the end-early dead-air button; plus the judge-vote ->
  settle -> Elo -> bracket-advance pipeline on a real match (judge settled via
  backend `castMainStageJudgeVote`, since the panel was one judge). So the live
  CLIENT is no longer device-unverified. The judge was settled from the backend
  rather than a 3rd live device; a full 5-judge live panel is still only
  backend-tested.
- **INTERRUPT GRACE + CUE - BUILT + DEVICE-VERIFIED (2026-10-10).** An interrupt
  no longer gags the holder mid-punchline: it commits + spends the token, then a
  **1.5s grace** (tunable via `config/tournament.mainStageGraceMs`, bounds 0-10s,
  0 = instant) lets them land their line before the floor passes. Cue: the held
  player's clock chip pulses RED + a one-time haptic buzz on that phone, and the
  interrupter's button flips to gold "Cutting in…". Two-phase engine in
  `mainStageBattle.js` + the Dart mirror (engine default 0 so the steal tests
  stay valid; the product stamps 1.5s). Developer confirmed it "felt good" on
  the phones. See the backlog note on extending interrupts to regular matches.
- **STILL NOT built / deferred:** the full **judges'-video-table / broadcast
  desk** (the five judges seeing each other and debating on camera - the lean
  model has each judge watch the battle + vote, no cross-judge video); and the
  **Home rework** (ranked-primary + weekly-tournament countdown/qualifying
  banner - a surface the developer wants to redesign themselves). Everything
  stays behind `config/tournament.enabled`. (The pre-match camera/mic check
  before the finals battle IS now wired - consent -> PreMatchScreen
  `mainStageStart` branch, which creates the battle only on ready, so a back-out
  strands nothing.)
- **FOUNDER "EDITOR'S CHOICE" PICK - BUILT (2026-10-11).** The founder features
  any completed battle from the **/admin dashboard** -> it lights up the Home
  **Featured** spotlight (the built-but-empty `FeaturedSection`, now fed live by
  `HomeFeatured` streaming the `featured` collection), and **both roasters earn
  a permanent ⭐ "Editor's Choice" badge**. Developer's calls: ANY battle (not
  finals-only), and a SINGLE badge at first pick (not the "50-pick" the note
  floated - it's earned-and-kept, threshold 1). NOT a Cloud Function: the
  /admin action route writes the `featured` doc + increments a server-only
  `editorsChoicePicks` counter via the Admin SDK (the established admin-writes-
  in-the-route pattern), guarded so a match isn't double-credited on first
  feature. The featured doc is denormalised (player names + optional published
  clip url) so Home reads one cheap listener; a featured card plays the clip
  when the highlight is published, else it's a spotlight. Remove un-features but
  KEEPS the badge. `featured` is client-read/server-write; `editorsChoicePicks`
  is server-only - both live-verified in `rulesAuditChecks.js` (14/14). The
  /admin page lists recent completed battles with Feature/Remove (so the founder
  needs no matchId). Badge: `editors_choice` in `kBadges` (gold ⭐ glyph
  medallion), granted only from the server field (`kServerAwardIds`), pinned by
  `badges_test.dart`. Analyzer + tsc clean; the in-app badge/Featured UI is not
  device-verified (mirrors the device-proven glyph-medallion + FeaturedSection
  patterns; the on-phone APK predates it). The /admin UI ships with the website
  (developer pushes/deploys); its happy path is browser-unverified like the rest
  of /admin.
  - **REVISED SAME DAY (2026-10-11) after a live run on the dashboard:** the
    REST editorsChoice action was replaced by **two separate Cloud Functions,
    `featureBattle` and `publishBattle`** (admin-only, called from the dashboard
    client via Firebase callables), because publishing and featuring are
    different-scope actions and deserve separate buttons (publish many clips for
    the feed; feature a curated few; not every featured battle is published).
    `publishBattle` reuses the real `publishHighlight` gate (objection window +
    no-objection + a render must exist) - which the web route can't, since it
    can't safely import firebase-admin/storage on Vercel. Featuring no longer
    auto-publishes; the two stay in sync (publish/unpublish refreshes a featured
    card's clipUrl, so either order is fine, no stale spotlight). The dashboard
    gained: per-battle status chips (no reel yet / reel ready / published, plus
    ⭐ featured), Publish/Unpublish + Feature/Remove button pairs, an inline ▶
    clip **preview** (published clips only - public URL, no signing), short
    #id + date/time so identical rematches are distinguishable, and `cache:
    no-store` so an action visibly updates. Each moderation queue also gained a
    **"Recently handled"** archive (ordered by review.at). All verified
    end-to-end against the deployed callables (unpublish clears the featured
    clip, publish re-attaches, unfeature removes, re-feature-while-published
    attaches) and device-verified on the Moto (featured ▶ card plays the real
    watermarked clip). There is finally a UI to publish a clip (was script-only).
- **MAIN STAGE RULES EXPLAINER - BUILT (2026-10-11).** The chess-clock format is
  finals-ONLY (the everyday `RulesScreen`/tutorial correctly cover the normal
  3x15s alternating format), so `MainStageRulesScreen`
  (`lib/screens/tournament/main_stage_rules_screen.dart`) explains it where
  finalists actually land: banked clock, free yield, 2 token-costing interrupts,
  the "they get to finish" grace (red flash + buzz), the shot-clock, end-early,
  and that the judges still decide. Surfaced from `MainStageScreen` as an
  always-available AppBar info icon plus inline links at "Play your match" and in
  the finalist's locked/waiting state - deliberately NOT a forced tutorial.
  Numbers kept soft ("about a minute", "a beat") since the real timings are
  tunable config; the mechanics are stated precisely. Analyzer-clean; NOT
  device-verified (static ListView mirroring the device-proven RulesScreen
  `_Rule` pattern, and the on-phone APK predates it).
- **Context (the earlier 2026-10-09 PARK, now lifted):** the player-facing live
  build had been parked pending the developer's advisor + blitzkrieg
  conversations; the developer then directed the lean build to proceed this
  session. The ECONOMY/monetization questions (qualification: skill vs
  engagement, free-vs-subscriber access) remain the parked advisor topic - see
  [[economy-needs-advisor-review]].
- **PRE-DRY-RUN REVIEW (2026-10-09) - full sweep, two live-client bugs fixed,
  dry-run staging built + verified.** Ran every test before a planned 2-device
  dry run: all 72 pure suites pass, flutter analyze clean, and the full live
  sweep is green (coreLoop 22, mainStage 8/8/8/6, weeklyQualifier 8,
  callableHealth 72/72, scheduledJobScan 21/21, rulesAudit 11). Two real bugs
  in the device-unverified live client, both fixed + analyze-clean:
  1. **`MainStageBattleScreen` started the host's chess clock the instant the
     host joined** - before the opponent arrived. Since both players arrive
     independently (each through consent + the camera check), whoever landed
     first silently burned their 1-minute clock talking to an empty room. Fixed:
     the host now opens the engine only once `VideoCallService.remoteUid` shows
     the opponent is in the channel (guarded against uid-flap re-open), and the
     first arrival sees "Waiting for your opponent… your clock has not started."
  2. **`JudgesRoomScreen` hard-errored the whole screen if the spectator video
     couldn't be fetched** - which happens the moment the battle ends
     (`already-finished`). A judge opening the room as the battle finished could
     not vote, and judge votes have no deadline. Fixed: the match doc is read
     first for the battlers + tournament, names/panel resolve from Firestore,
     and the live video is a best-effort extra - voting + the live tally always
     work, with a neutral "cast your verdict" panel when there's no video.
  - **Recording gap - FIXED (2026-10-11).** `MainStageBattleScreen` now starts
    a cloud recording when the host engine opens (fire-and-forget
    `startRecording`, host-only, once - same spot/reasoning as `MatchScreen`).
    The match is mode "tournament" so the backend records it (RECORDED_MODES)
    and `completeMatch` - already fired when both clocks hit zero - stops it, so
    the finals now produce a highlight clip like any tournament match. No round
    boundaries are sent (the chess-clock format has no fixed rounds), so it
    renders full-length. Analyzer-clean; not yet verified that a real clip comes
    out of a finals battle (needs a recorded 2-device Main Stage run).
  - **DRY-RUN STAGING - BUILT + VERIFIED.** `functions/live/primeMainStageDryRun.js`
    stages a live `mainstage` tournament (two named battler accounts as the
    #1-callout semifinal + a one-judge panel + two synthetic bench finalists for
    a valid 4-seed bracket); `teardownMainStageDryRun.js` removes it and restores
    the battlers' rating/wins/losses from a snapshot. `verifyDryRunStaging.js`
    drove the whole thing headlessly against the deployed backend - prime,
    startMainStageBattle ×2, the **real completeMatch** on a mainstage match (the
    seam mainStageSettleChecks skipped - confirmed it cleanly settles
    pending->completed), the judge vote settling + advancing the bracket, then
    teardown + restore: **8/8, no orphans left.** The runbook is `MAIN_STAGE_DRY_RUN.md`
    at the repo root. The per-action callables are NOT flag-gated, so the dry run
    works with `config/tournament.enabled` OFF.
- **ADMIN COMMAND CENTER - BUILT (2026-10-09), web, in `website/`.** A gated
  `/admin` dashboard (developer tooling, Q2). Server-side admin gate
  `verifyAdmin` (real Firebase ID token + `isAdmin`) on four Route Handlers:
  `/api/admin/metrics` (live counts: online, subscribers, signups, battles,
  votes, published clips, moderation-queue sizes; config flags; recent pending
  reports/support/appeals - each query defensive), `/api/admin/users` (search
  by username/uid), `/api/admin/action` (ban/unban/flag, comp/revoke access,
  flip `config/tournament` + `config/monetization`, resolve moderation items -
  all admin-only + audit-stamped), `/api/admin/me` (client gate). The client
  page sends the signed-in user's ID token as a Bearer header. Reuses the
  existing Vercel Admin SDK creds - **no new env vars**. **Verified:** clean
  Next 16 build + TS; every data/action route returns 401 without a token; all
  16 metric queries run against real Firestore with no missing indexes.
  **NOT yet done:** the admin HAPPY path isn't browser-tested (needs a real
  admin login), and the site must be **deployed/pushed** for `/admin` to go
  live. **Tournament-control panels** (select judges, cancel w/ auto-message,
  set rules, issue prizes) are deferred - they slot in when the tournament is
  un-parked.

### The center of gravity
**The weekly tournament is the app's heart - the destination that gives every
ranked battle a point** (developer confirmed: all ranked play builds toward the
tournament, which is the real goal). Ranked play is the ROAD to it AND rewarding
on its own: the ladder, rank titles, fame/followers, clips, Crowd Favourite and
emoji keep the ~99% who never reach a finals engaged daily. So ranked is "the
road with its own rewards aimed at a clear summit," NOT "a pointless feeder."
(Watch at scale: a single 4-person weekly peak is very exclusive for 100+ users -
eventually add rungs, e.g. tiered events / a second tournament / more finalists,
so the destination stays reachable. Not needed in beta.)

### Two layers
1. **Week-long qualifier (scales to any number).** Ordinary ranked battles all
   week ARE the qualifier. Crowd-judged, parallel, async - so it handles 10 or
   10,000. Crowd-judging is fine HERE because the thin-crowd randomness problem
   is only a *thin*-crowd problem (100 people = plenty of votes) and qualifiers
   are low-stakes. **Qualifying metric = WEEKLY ELO GAIN** (each player's hidden-
   rating change over the week), NOT raw wins. Reason: Elo already fuses wins,
   losses AND opponent strength into one principled "who actually proved
   themselves" number, and it is farm-proof (beating weak opponents gains ~0, so
   grinding scrubs does nothing). A hand-rolled wins/win-ratio blend would be a
   worse, gameable reinvention of Elo. **Eligibility floor: 5 completed ranked
   matches that week** (config), so a 2-match lucky-upset fluke can't steal a
   Main Stage slot. (A legible public board can still show "wins" while ranking
   by weekly Elo gain.)
2. **The Main Stage finals (the show), one night a week.** The top 4 advance to
   a live, panel-judged, single-elimination bracket.

### Cadence & timeline
**Weekly (default Thursday), NOT nightly** - easier to fill with players AND
judges, and makes it appointment-TV special. **The daily 6-7pm Pacific window
STAYS** as casual crowd-judged ranked battling (the daily habit loop, where
qualifier Elo accrues). **On Thursday the 6-7pm slot IS the finals SHOW**
(everyone watches / judges / gifts; the top 4 play) - so free-tier free
battling runs the OTHER six nights, and Thursday's hour is the Main Stage, not
an open free-battle window (developer's call 2026-10-09, Q3).
- **Wednesday 11:59pm PST = the single cutoff for everything:** qualifying ends,
  any match still unjudged LOCKS and does NOT count toward the tally, a snapshot
  is taken, and **the top 4 players AND the 5 judges are posted together.**
- **Acceptance window: Wed 11:59pm -> Thursday 4pm PST.** Finalists and judges
  are notified and must confirm. Field + panel LOCK at 4pm, so there is never a
  6pm scramble.

### Qualifier -> finalists, alternates, no-shows
- Top 4 by weekly Elo gain (min 5 games) auto-qualify.
- **4 ALTERNATES (ranks 5-8 by weekly Elo), ALL notified they are alternates.**
  If a finalist declines or doesn't confirm by Thu 4pm, the highest confirmed
  alternate rolls in. Four alternates all-notified = effectively never a dead
  slot ("no production failure").
- **Give people the choice** (a forced AFK finalist wrecks the show worse than
  an alternate). Tell alternates plainly: "You're an alternate for tonight - if
  a finalist drops by 4pm, you're in; confirm you're around just in case."
- Last-ditch: if a CONFIRMED finalist still no-shows at 6pm, their opponent byes.

### The bracket - the #1 CALLOUT
**Top 4, single-elimination, ONE battle at a time** = 2 semifinals + 1 final.
**The #1 qualifier (highest weekly Elo gain of the 4 present) PICKS their
semifinal opponent, live on stage, as a trash-talk callout** ("I'm taking you
because..."); the other two are auto-paired; the two semi winners meet in the
final. **TELEVISE THE CALLOUT** - it's a peak content moment: show the three
potential opponents' reaction shots (who's sweating, who's begging to be
picked), #1 justifies the pick out loud, and the chosen one snaps SIDE-BY-SIDE
with #1 for a staredown. (No new system - it's one more camera the live
production cuts to, like the judges' table and battle feeds.) The "pick the weak
one to coast" risk is self-policing on a roast stage (picking the easy mark
reads cowardly; calling out your rival is the play the crowd wants).
- One-at-a-time is MANDATORY: all judges must see every battle. Parallel battles
  with a split panel would recreate thin-panel randomness AND fragment the show -
  **parallelism lives ONLY in the qualifier layer, never the finals.**
- **Finals battles still move Elo** like any ranked match, so a strong tournament
  feeds next week's qualifying - the cycle keeps turning.
- **CALLOUT SCREEN SPEC (live client, NOT built - this is the spec for when it
  is, 2026-10-09).** The #1 does NOT scroll through windows researching
  strangers: they are choosing among only **3 people** (the other finalists)
  whom they already studied during the week-long qualifier / "Tonight's Field"
  phase - the research is deliberately front-loaded there so the callout stays a
  fast, dramatic PICK, not homework. The screen shows **all 3 candidates
  side-by-side on ONE screen** (face + name + rank crest, no scrolling); each
  card is tappable for a quick refresher (intro video / ammo) but the #1 should
  not NEED it; tapping one locks the pick, snaps that opponent SIDE-BY-SIDE with
  the #1 for the staredown, and the #1 trash-talks the pick out loud. Three
  faces, tap to pick. The backend (candidate list = field minus #1, pick
  validation, bracket build via `mainStageCallout`/`createBracket`) is built and
  tested; only this screen is unbuilt (parked with the rest of the live client).

### Main Stage battle format - the chess clock + interrupts
**ALL THREE Main Stage battles use this format - both semifinals AND the final**
(confirmed 2026-10-09). It is a property of being a Main Stage battle, not of
being the final: `mainStageBattle.createBattle` is called identically for every
matchup in the bracket, with no per-round distinction. The normal 3x15s format
is only ever used for ordinary ranked/daily battles, never on the Main Stage.
The study phase is cut (study happens on the qualifier roster beforehand), so a
Main Stage battle is ~a few min of actual talk:
- **Two 1-minute clocks that run ONLY while you hold the floor** (chess-clock) -
  "talk as long as you want" is bounded by your remaining minute, so no
  filibuster. Unused seconds BANK for later in the battle.
- **Yielding is free:** stop whenever and the floor passes to your opponent (no
  cost). Interrupts are ONLY for cutting in while the other person holds the
  floor.
- **2 interrupts ("steals") each.** Interrupting spends one token AND starts your
  clock (you pay with your own time - stops griefing/spam), and you hold the
  floor until you yield, your clock runs out, or they burn a steal to take it
  back. The 2-cap keeps it dramatic (hoard it for the perfect comeback) AND keeps
  mic mute/unmute to ~4 clean events a battle, not rapid-fire - which also
  removes the real-time-audio-sync technical risk that unlimited toggling had.
- **A few-second shot-clock:** once the floor is yours you must start talking or
  it bounces, so nobody can stall in a "you-go-first" standoff.
- Battle ends when both clocks hit zero. Judges vote on who was funnier, so
  hoarding time while saying nothing just loses - no exploit.

### The panel - 5 judges, MOST-JUDGED autofill (NOT a lottery)
**5 judges including the founder.** Why 5: the live group debate has a
conversation ceiling (6+ people talking live = chaos, quiet judges vanish, grid
cramped), AND open on-air voting needs enough independent ballots that a
bandwagon of 2 can't settle it - the live-debate ceiling and the fairness/
bandwagon floor MEET at exactly 5. Odd = no ties.
- **Founder = permanent head judge** (always one of the 5; breaks a tie if an
  even panel ever occurs via a dropout). Shown on screen as the **Founder's
  Pick**.
- **Selection is NOT a lottery (reversed 2026-10-09).** The founder HAND-PICKS
  any seats (friends, celebrities, whoever); the REMAINING seats AUTOFILL from
  the **most-judged-that-week** pool (excluding finalists and hand-picks). This
  makes judging - the scarce resource - its own rewarding "track" for host-type
  personalities, the seat is the payoff for a week of active judging, and it
  feeds the qualifier layer with votes. A weekly **admin prompt** asks the
  founder how many / which guest judges; founder types usernames (set up
  reusable **"guest judge" accounts** to assign on the fly) and the rest fill
  automatically. Judges confirm by Thu 4pm like players; a decline/no-show pulls
  the next most-judged name.
- **Volume-farm guard:** "most judged" rewards raw volume, so lean on the
  existing watch-time gate + daily (and a weekly) vote cap so nobody spam-clicks
  onto the panel.
- **Celebrity guests** take a hand-picked seat - the panel is a *seat you can
  fill*, the whole growth lever (a guest judge is a far easier ask than a guest
  roaster; ties into the comedian-promo plan). Flagship future: the 12-jury +
  1-judge "courtroom" (13) for big special events.
- **Config + floor:** below a minimum of real judges, fall back to crowd voting
  rather than cancel - never leave a result unjudged.

### Judging IS the live group debate (no solo verdicts)
**The panel alone decides the WIN** (5 independent ballots, majority). The format
is a **live, free-flowing group debate** - the judges' table arguing/joking it
out, up to ~5 min (can wrap early on a blowout), everyone encouraged to speak but
talking freely (not rigid turns, nobody silent). **Voting is LIVE and OPEN during
the debate:** each judge casts their vote in the moment (whenever, can narrate
it), and the **audience sees each vote land live as a running tally** while the
panel talks. This is a live 5-way judges' video room broadcast to the crowd, the
stage cutting between the battle and the judges' table like a real broadcast
desk - the heaviest build, but built now (behind the launch flag), not deferred.
- **Integrity tension:** open live voting maximizes transparency (nothing hidden)
  but invites bandwagon/anchoring around a dominant or celebrity voice; the 5
  independent ballots mean no one person decides. **OPTIONAL guard, NOT yet
  decided:** also capture each judge's private gut-read the instant the battle
  ends and reveal it at the end ("where they started vs. landed") - blunts
  bandwagoning AND adds "who changed their mind" drama without breaking the
  live-vote flow.

### Crowd role & prizes
- **Crowd:** does NOT decide the win, but engages via **emoji ratings** (feed
  player stats), a **non-binding "Crowd Favourite" vote** (locked right after
  each battle, BEFORE the debate airs, so it stays an independent read), and
  **gifting**.
- **Prizes = prestige for now, real/scarce prizes built later** (developer likes
  the hidden-lore scarcity prestige route; cash/experiential is advisor/future).
  Champion takes **The Belt** (re-point the existing reigning-champion Belt from
  daily -> this weekly tournament) + a **tournaments-won leaderboard**; later a
  **champion-exclusive unlockable skin** (from the backlog - scarcity that can't
  be bought) + a **reigning-champion spotlight**. Finalists get a **fancy
  "Main Stage" finalist badge.**

### STILL TO DISCUSS (parked 2026-10-09, do NOT decide unilaterally)
**The economy/monetization ripple of this overhaul** - its own dedicated session,
overlapping the planned advisor review. Open questions the developer raised:
how subscriptions, points and free-vs-subscriber access change now that the
tournament is the center of gravity; and crucially **whether qualification should
be effort/engagement-based (daily login + judging + earning points) rather than
(or blended with) pure skill/Elo.** Pure-Elo rewards the BEST; engagement-based
rewards the MOST ACTIVE and pulls people in daily - a real fork, possibly a
blend. Not decided. See [[economy-needs-advisor-review]], [[one-status-ladder]].

### One-sentence summary
Battle ranked all week to climb the hidden-Elo leaderboard -> Wednesday midnight
the top 4 (min 5 games) + 5 judges (your hand-picks + most-judged autofill) are
snapshotted and posted, confirm by Thursday 4pm -> Thursday 6-7pm the #1 seed
calls out their opponent live, four fight one-at-a-time on a chess-clock-with-
steals Main Stage, a 5-judge panel debates and votes in the open, and the crowd
rates with emoji, crowns a Crowd Favourite, and gifts - all built now, launched
only when the flag is flipped.
