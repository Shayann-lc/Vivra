# Vivra — Architecture and Phased Plan

Status: **approved** (all of §11, with bundle ID and team as placeholders until signing). Phases 0–9 are done in code, with CI green on Xcode 26 and 27. The Phase 8 research notes, and the Phase 9 wording for things to try (`docs/STYLE_GUIDE.md`), are drafts until the owner signs them off. The device checks for Phases 1–9 (`docs/DEVICE_TEST.md`), the research-note sign-off (`docs/EVIDENCE.md`), the live eval run on the owner's Mac (`evals/README.md`) and the App Store decisions (`docs/APP_STORE.md`) are pending with the owner.

## 1. Decisions already made

| # | Decision | Answer |
|---|----------|--------|
| 1 | Leaderboard | **Dropped from v1.** Nothing about it is built. Gamification state is modelled so a leaderboard can be added later without a migration. |
| 2 | Apple Watch companion app | **Not in v1.** Watch data still arrives through HealthKit. |
| 3 | Minimum iOS | **iOS 26.** Foundation Models and State of Mind are both available. |
| 4 | Branching | Commit straight to `main`. |
| 5 | Direct Strava API integration | **Not building it** (approved). See §8. Workouts that Strava writes to Apple Health are still read through HealthKit. |
| 6 | Dependencies | GRDB.swift + SQLCipher.swift (app runtime), XcodeGen (dev only). GRDB is **vendored** in `Vendor/GRDB`, because its SQLCipher build under SwiftPM requires a fork with an edited manifest (see `Vendor/GRDB/VENDORED.md`). |
| 7 | Writing back to HealthKit | Opt-in write of mood (State of Mind) and drinks (water, caffeine, alcohol), Phase 2. |
| 8 | Workout routes | **Not read or stored** in Phase 2 (owner, Phase 2 kickoff). GPS traces are the most sensitive data Vivra could hold, and nothing uses them yet. Revisit with a feature that needs them. |
| 10 | VO2 max norms | **Every build:** Vivra points to Apple Health's Cardio Fitness levels (FRIEND-based) and ships no VO2 max table. **The owner's own non-commercial build** (`VIVRA_NONCOMMERCIAL`) also shows FRIEND 2015 treadmill medians, with citation (owner, Phase 4 kickoff). Licensing details are in `docs/NORMS.md`. |
| 9 | Quick-log entry points | Widgets, controls and Shortcuts **open the app** at the Quick Log screen (owner, Phase 2 kickoff). **Amended in Phase 6** (owner): the Daily Summary widget shows today's check-in headline and first two sentences, from a file the app writes to an App Group container only while that widget is installed. The extension still has no database access and no shared Keychain item. |
| 11 | Research notes | Short, reviewed summaries of published studies about groups of people ("evidence cards") ship inside the app with citations (owner, Phase 8 kickoff). **Swift picks the card, never the model**, and the card's text is shown word for word beside the model's sentence; the model never writes about research, and the validator rejects research language in model text. A card is shown in Release builds only after the owner signs it off (`docs/EVIDENCE.md`). |
| 12 | Insights | Summaries show an insight only when it passes a five-part bar (§7, Phase 9): new beyond a single chart, against the person's own baseline, connecting measures or explaining a change, with its evidence, and saying why it matters. **Statistics, links and suggestions come from Swift; the model only words them**, and the validator also rejects links between measures that Swift didn't find. Suggestions are fixed, human-written experiments, never model text (owner, Phase 9 kickoff). |

## 2. Principles, restated as engineering rules

- **No network code**, apart from the system frameworks Apple runs on its own (HealthKit, Foundation Models). There is no `URLSession` use in v1. CI fails if anyone adds it (see §10).
- **No third-party SDKs** that collect data: no analytics, crash reporters or ads. Crash data comes only from Apple's opt-in diagnostics.
- **The LLM never produces a number.** The Swift insight engine computes every figure. The model only words the findings it is given, and its output is checked against them (see §6.4).
- **No health values in logs.** Logging goes through one `Log` wrapper that only accepts values marked as safe (counts, durations, error codes). Anything else is logged with `privacy: .private`.
- **Injected clocks and calendars.** No `Date()` or `Calendar.current` calls inside engine or sync code. Tests run with a fixed clock, time zone and locale.

## 3. Architecture

```
Vivra.xcodeproj  (app target, iOS 26)
└── App/                     SwiftUI app: screens, AppModel, app lock, preferences
Packages/
├── VivraCore                Platform-independent; builds and tests on Linux too
│   ├── VivraLogging         StaticString-only Log wrapper
│   ├── VivraModel           Value types, injected Clock and DayCalendar
│   ├── SyncCore             SyncEngine and the HealthDataSource/SyncStore protocols
│   ├── InsightEngine        Sleep nights, daily metrics, findings, dashboard snapshot
│   └── NarrativeCore        Style rules, validator, templates, prompts, composer
├── VivraStore               Encrypted database, migrations, HealthRepository (Apple only)
├── HealthSync               HealthKit adapter: anchored queries, observers (Apple only)
├── Narrative                Foundation Models narrator (Apple only)
├── Gamification             (Phase 3)
└── Norms                    (Phase 4)
```

How the pieces depend on each other:
`App → {Narrative, HealthSync, VivraStore} → VivraCore`. Every rule that matters (sync
correctness, statistics, what the model may say) is in `VivraCore`, which has no Apple
dependencies, so it's tested on Linux as well as in CI. In Phase 1 the views live in the
app target, not a separate `VivraUI` package; they can be split out when a widget or
another target needs them.

### 3.1 Data flow

```
HealthKit ──(anchored queries / background delivery)──▶ HealthSync ──▶ VivraStore (encrypted)
In-app logs ───────────────────────────────────────────────────────────▶ VivraStore
VivraStore ──▶ InsightEngine.daily rollups ──▶ [Finding]  (numbers, n, confidence)
[Finding] ──▶ Narrative (Foundation Models, @Generable) ──▶ Validator ──▶ UI
                                    └── on failure or no model ──▶ Template renderer ──▶ UI
```

### 3.2 HealthKit sync

- Every type is read through a `HealthDataSource` protocol. The real implementation uses `HKHealthStore`, and tests use a fake that returns fixed data.
- **Incremental sync:** one `HKAnchoredObjectQuery` per type. Each anchor is stored in the database in the same transaction as the samples it produced, so a crash can't leave the two out of step. Deleted objects are applied as deletes.
- **Background delivery:** `enableBackgroundDelivery` is called for each type at a frequency that suits it (`.immediate` for workouts and State of Mind, `.hourly` for heart data, `.daily` for body measurements). Each observer query's completion handler is called only after the database commit.
- **Locked device:** HealthKit data can't be read while the device is locked, and our database uses Data Protection `complete`, so it can't be opened then either. A sync that fires while locked does nothing, and the next unlock or app launch catches up through the anchors. This is the correct behaviour, not a bug.
- **Permissions:** requested in separate groups (sleep, heart, activity, and so on), each with its own explanation screen. iOS never tells an app whether *read* access was denied, so "no data" is shown neutrally with a link to Settings.
- **Sleep stages:** stored as raw intervals. "Sleep nights" are assembled in the engine. Overlapping sources (iPhone, Watch, third-party apps) are resolved by a source-priority list (Watch first), applied deterministically.
- **ECG and irregular-rhythm events:** only the date and classification label HealthKit provides are stored and listed. They are never used in insights or narrative.

### 3.3 Encrypted storage — needs dependency approval

The requirement is Data Protection `complete` **plus** an encrypted store. SwiftData has no database-level encryption: it relies only on file protection. My recommendation:

- **GRDB.swift with SQLCipher.** The 256-bit key is generated on first launch and stored in the Keychain with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`, so it is never in iCloud backups or device migrations. The database file is also set to `NSFileProtectionComplete`.
- How SQLCipher is wired in: GRDB v7.11.1 is vendored with upstream's documented `GRDB+SQLCipher` manifest changes, against SQLCipher.swift 4.19.0 (pinned exactly). The key goes to SQLCipher in raw-key form (`x'…'`), which skips the passphrase KDF.
- Fallback if you don't want the dependency: SwiftData with `complete` file protection, plus CryptoKit `AES.GCM` encryption of the sensitive columns (notes, mood text). This is weaker, because queries and indexes on encrypted fields stop working.

Schema outline:
- `sample` (type, start, end, value, unit, source, hk_uuid)
- `sleep_interval`
- `workout`
- `log_entry` (kind, value, note, timestamp)
- `sync_anchor` (type, anchor_blob)
- `daily_rollup` (a cache the engine can always rebuild)
- `finding_cache`
- `report` (kind, period, findings JSON, narrative text, generator: model|template)
- `settings`

Every migration is written as a numbered `DatabaseMigrator` step with a test.

## 4. Security and privacy controls

| Control | Implementation |
|---|---|
| Encryption at rest | SQLCipher, plus `NSFileProtectionComplete` on the database and any exports |
| App lock (optional) | `LocalAuthentication` (Face ID, or device passcode as fallback). The app locks on background after a timeout the user chooses (immediately, 1 min or 5 min). A privacy cover hides the app-switcher snapshot |
| Logs | A `Log` wrapper around `os.Logger`. CI rejects `print(` and string interpolation of model types in log calls |
| Export | A JSON file (plus CSV per table) written to a temporary file with complete protection and handed to the share sheet. It is deleted when the share sheet closes |
| Delete everything | Closes the database, deletes the file and WAL, deletes the Keychain key, clears UserDefaults and the cache. Then explains that HealthKit permissions can only be revoked in Settings and that Apple Health data itself is untouched |
| Privacy manifest | `PrivacyInfo.xcprivacy` declaring no tracking and no data collected, plus the required-reason API entries |
| Disclaimer | Shown during onboarding (must be acknowledged), in Settings, and in the footer of every report |

## 5. Insight engine (deterministic Swift)

- **Daily rollups:** one row per local calendar day. Sleep is attributed to the day you wake up. Each row holds sleep duration and stages, resting HR, HRV (SDNN) average, steps, active energy, exercise minutes, alcohol, caffeine, mood and energy logs.
- **Correlations (Phase 2):** Spearman's ρ is the default, because it handles outliers and non-normal data. Each pair records n, ρ and a 95% confidence interval (Fisher z).
- **Lagged effects:** the same calculation applied to day *t* → day *t+1* pairs, for example alcohol to next-night HRV, or late workout to sleep latency.
- **Group differences:** for example, nights shorter than the person's median compared with longer ones, on that day's resting HR. The result is a difference of medians, with a bootstrap 95% interval using a fixed seed (so it is deterministic) and a **Mann–Whitney U** p-value (normal approximation with tie and continuity corrections, checked against scipy). A permutation test on the median difference was tried first. It had almost no power on tied data such as whole-minute sleep, so it was replaced.
- **Gates before anything is shown to the user:**
  - n ≥ 14 paired days, and n ≥ 7 in each group for group differences.
  - |ρ| ≥ 0.3 (correlations), or a difference at least a per-metric minimum (1 bpm resting HR, 15 min sleep) with a 95% interval that excludes zero.
  - Benjamini–Hochberg false-discovery control (q = 0.10) across all the pairs tested in a report.
- **Confidence levels:** high when the smaller group has at least 20 days and the adjusted p ≤ 0.01, medium for at least 10 days and p ≤ 0.05, otherwise low. Stability across the window is planned for Phase 2.
- **Trends:** Theil–Sen slope over 28 or 90 days.
- **Anomalies:** robust z-score (median and MAD) against the user's own 28-day baseline.
- **Wording:** `Finding` is a structured value carrying metric IDs, direction, numbers, n, confidence and window. It never contains prose. Causal words are banned at the type level, because the narrative layer only receives "associated with" templates.
- **Typical-range flags:** if a metric falls outside a bundled typical range, the finding carries a `suggestProfessional` flag. The UI shows "If you have questions about this, consider talking with a healthcare professional." It never says what the value means.

Every statistic is covered by unit tests with known answers, and every report type by golden-file tests.

## 6. On-device narrative (Foundation Models)

1. **Availability:** `SystemLanguageModel.default.availability` is checked. The model needs a device with Apple Intelligence that has it turned on. When it isn't available, a **template renderer** produces the same report from the same findings. The report says which generator was used.
2. **Structured output:** the model generates a `@Generable` struct (headline, a few bullets, each referring back to a finding ID) rather than free text. This keeps the output short and checkable.
3. **Style guide:** `docs/STYLE_GUIDE.md` (written in Phase 1) sets the tone: neutral, encouraging, observational. It covers banned words ("bad", "failed", "should", "poor", "diagnose", "causes", "risk", and so on), always using "on days when…" phrasing, and no imperatives about health. It is compiled into the system instructions for every session.
4. **Validator** (deterministic, runs on every output):
   - Every number in the text must match a number in the referenced findings (after a defined rounding).
   - Every bullet must reference a real finding ID.
   - The text must contain no banned words and no causal phrases.
   If validation fails, the model gets one retry with the violations listed. A second failure uses the template renderer.
5. **Context budget:** the on-device model's context window is small, so the input is capped at the top 8 findings by confidence × effect size.

## 7. Feature scope by phase

### Phase 0 — Foundations (no user-facing features)
- Xcode project, local packages, iOS 26 deployment target, Swift 6 strict concurrency, `swift-format` config.
- CI on GitHub Actions macOS runners: build, run unit tests, and the guard checks (no networking APIs, no `print`, no banned imports).
- Spike: GRDB with SQLCipher opens, encrypts and migrates. Tests check that the file has no plaintext SQLite header or values, that a wrong key is refused, that the database reopens with the right key, and that the directory has `complete` protection.
- **Done when:** CI is green on `main` (Linux checks, plus build and all tests on an iOS 26 simulator), and the placeholder app launches on a simulator and reports that secure storage is ready.
- The owner should also run it once on a physical device, but that is not a gate.

### Phase 1 — The deliverable you specified
- Onboarding: what Vivra is, the disclaimer (must be acknowledged), grouped HealthKit permission requests.
- HealthSync for **sleep** (stages, time in bed), **heart** (HR, resting HR, HRV SDNN, walking HR average, VO2 max) and **workouts** (type, duration, energy, distance; no routes yet). Anchored queries and background delivery.
- Encrypted store with migrations.
- Dashboard: a card per data family for the last 7 days (sleep duration and stages, resting HR and HRV trend, workouts list) using Swift Charts.
- Weekly summary: Phase 1 engine subset → Foundation Models narrative → validator → template fallback. The subset is weekly averages over the last 7 complete days next to the 7 before (sleep, resting HR, HRV, walking HR, VO2 max, workout count and minutes; a metric needs 3 days), plus two lagged patterns over 90 days when the gates pass:
  - a night shorter than the person's median, compared on that day's resting HR;
  - a workout day (20 minutes or more) against a day with none, compared on the following night's sleep.
- Strava-sourced workouts are left out of reports (and so out of the model) by default, and kept on the dashboard. `SourcePolicy.includeAll` switches this (§8).
- Settings: app lock, delete everything, disclaimer.
- `docs/STYLE_GUIDE.md`.
- **Definition of done:**
  1. On a physical device running iOS 26 with Apple Health data, a fresh install asks for permissions, syncs the last 90 days, and shows the dashboard.
  2. A new sleep night or workout appears after the next background delivery or launch, with no duplicates (verified by deleting a workout in Health and seeing it disappear).
  3. The database file can't be opened without the key (verified with `sqlite3`).
  4. A weekly summary is produced on an Apple Intelligence device, and a template summary on one without it. Both pass the validator.
  5. Unit tests cover the engine subset, sync anchor handling (with the fake data source) and the validator. CI is green.
  6. Delete everything leaves no database, key or defaults behind.

### Phase 2 — Full data and logging

**Data**
- New HealthKit read types, each a `HealthDataType` with its own anchor:
  - Activity: steps, active and basal energy, exercise minutes, walking/running distance, stand hours.
  - Mind: State of Mind, mindful minutes.
  - Nutrition: dietary energy, protein, carbohydrates, fat, water, caffeine, alcoholic beverages.
  - Body: weight, body fat, respiratory rate, blood oxygen, sleeping wrist temperature.
  - Heart events: ECG recordings (date and Apple's classification only) and irregular rhythm notifications. They are listed, never interpreted, and never used in insights.
- New permission groups: Activity, Mind, Nutrition, Body. ECG and irregular rhythm join Heart. People who finished onboarding in Phase 1 get a one-time card on the dashboard to review the new groups.
- Cumulative activity totals: iPhone and Watch both record steps, energy, distance and exercise, so summing raw samples double-counts. Daily totals come from a per-day, per-source SQL sum over day boundaries the engine computes in Swift. The engine then keeps the **largest single source** per day. Dietary totals add across sources, excluding Vivra's own written samples.
- Schema v3: `category_event` (stand hours, mindful sessions, irregular rhythm), `state_of_mind`, `ecg_record`, `log_entry`, and `report.kind`.

**Quick logging (under 10 seconds)**
- One screen of chips: mood, energy and stress on 1–5 scales, drinks (water, coffee, tea, alcohol with editable default amounts), meal, and an optional note. **Save** stores everything at one timestamp. Entries from today can be deleted.
- Entry points: a Log tab, an App Shortcut (`OpenQuickLogIntent`), a Control Center / Lock Screen control, and a Home Screen and Lock Screen widget. All of them open the app at Quick Log (decision 9).
- Optional write-back (Settings, off by default): mood becomes a momentary State of Mind (1–5 mapped to valence −1…1), water becomes dietary water, coffee and tea become caffeine, and alcohol becomes alcoholic beverages. The HealthKit UUID is kept with the log entry, and deleting the entry deletes the sample. When samples sync back from HealthKit, anything Vivra wrote is ignored (`SourcePolicy.ownBundleIdentifier`), so nothing is counted twice.

**Insight engine**
- Daily metrics for every type above, plus logged mood, energy and stress. State of Mind valence is mapped onto the same 1–5 scale and averaged with logs.
- **Correlations:** Spearman ρ over a curated catalogue of directional pairs (`PatternCatalog`), same-day or with a one-day lag. Examples: alcohol → next night's HRV, caffeine → next night's sleep, last night's sleep → that day's mood. A curated list keeps multiple testing small and the pairs meaningful.
  - p-value and 95% interval from Fisher z with the Spearman standard error 1.06/√(n−3) (Fieller et al., 1957).
  - Gates: n ≥ 14 paired days, |ρ| ≥ 0.3, an interval that excludes 0, and BH (q = 0.10) across every pattern tested in the report, Phase 1's two group differences included.
  - Each correlation is shown concretely: the outcome's median on days in the top third of X against the bottom third. When at least a third of X is tied at its minimum (for example, days with no alcohol), it compares "none" against "some".
- **Stability:** a pattern is stable when ρ has the same sign in both halves of the window, each with n ≥ 7.
  - High confidence: n ≥ 28, adjusted p ≤ 0.01 and stable.
  - Medium: n ≥ 14 and adjusted p ≤ 0.05, and not unstable.
  - Low: anything else.
- **Trends:** Theil–Sen slope over the last 28 days, with significance from the Mann–Kendall test (tie-corrected), BH across trend tests, n ≥ 14 days with data, and an overall change of at least the metric's minimum effect. Shown as "from about A to about B".
- **Anomalies:** yesterday's or today's value compared with the previous 28 days (n ≥ 14). Robust z = (x − median) / (1.4826 · MAD), flagged at |z| ≥ 3.5 (Iglewicz & Hoaglin). Shown against the person's usual range (10th–90th percentile).
- Typical-range notes (`suggestProfessional`) are added for blood oxygen below 90% and respiratory rate outside 10–24 breaths/min, alongside resting heart rate.
- **Daily check-in:** last night's sleep, plus today's or yesterday's resting HR, HRV, steps, exercise and logged mood, each against its 28-day median. It also includes any anomalies and the single highest-confidence pattern. It uses the same composer, validator and template fallback as the weekly summary.
- An **Insights** tab holds the daily check-in, the weekly summary, and a Patterns list. The list shows every current pattern and trend with its confidence, in template wording only (no model).

**Definition of done**
1. Every new type syncs incrementally with anchors, deletes included. Covered by the fake data source in SyncCore tests and the repository on the simulator.
2. Quick Log saves a mood plus a drink in two taps and Save. The widget, the control and the App Shortcut each open the app at Quick Log (checked on a device).
3. With write-back on, a logged mood appears in Apple Health as State of Mind and a coffee appears as caffeine. Deleting the entry removes both. Synced copies are never counted twice (unit test plus a device check).
4. The engine has known-answer tests: Spearman and Mann–Kendall against scipy, Theil–Sen and robust z by hand. Gates, BH, stability and every finding kind have tests. Every template sentence passes the validator.
5. A daily check-in is produced from the model on an Apple Intelligence device and from templates without one, and both pass the validator.
6. CI is green. `docs/DEVICE_TEST.md` gains the Phase 2 steps.

### Phase 3 — Gamification (rewards logging, not exercise) and a clearer interface

The owner asked for the interface to draw on public reviews of Whoop, Fitbit, Apple Health and Apple Fitness. The findings and the rules they lead to are in `docs/UX_RESEARCH.md`.

**Progress (rewards logging only, never exercise)**
- A **check-in** is one Quick Log save. The **daily goal** is 1 check-in by default (choose 1–3). The goal history is stored, so changing it never rewrites past days.
- **Runs**, not "streaks":
  - Consecutive days that meet the goal.
  - **Pauses** are earned, one per 7 goal days in a run, and you can hold up to two. A missed day uses a pause automatically, so the run continues.
  - A run only resets when a day is missed with no pause left.
  - Today never counts as missed until it's over.
- **Logging for earlier:** Quick Log can log for earlier today or yesterday. Progress is computed from entry times, so a forgotten day can be filled in (the Apple Fitness lesson, `UX_RESEARCH.md` §5).
- **XP, for logging only:** 10 for the first check-in of a day, +5 for each other kind logged that day, capped at 30, plus 5 when the daily goal is met. Levels at 0, 50, 150, 300, 500 … XP (level *n* starts at 25·*n*·(*n*−1)).
- **Achievements:**
  - Consistency: days logged in total, runs of 7 and 30 days, and coming back after a break.
  - Exploring: first weekly summary, first check-in report, opening Patterns, answering every Health permission, trying every kind of log, and turning on Health saving.
- **Everything derived:** all of it is computed from log entries, goal history and an append-only `app_event` log, never stored as counters. That way it can't drift, backfilled logs count, and a future leaderboard could compute XP the same way without a migration (decision 1).
- **Copy:** "Welcome back" after a break. No loss language anywhere: progress copy is checked against `StyleGuide.bannedTerms` and a list of loss phrases in a test.

**Reminders**
- Optional and off by default, offered once after your first save.
- One local notification a day, at a time you choose. It's skipped once today's goal is met.
- Notifications are scheduled 7 days ahead and rescheduled whenever the app opens, so they stop by themselves after a week without opening the app.
- No streak warnings, and no health data in notification text.

**Interface** (rules from `UX_RESEARCH.md`)
- Tabs: **Today**, **Log**, **Insights**, **Progress**. Settings moves to a button in Today's toolbar.
- **Today**, from top to bottom:
  - A compact *at a glance* list of the latest values next to *your usual* (28-day median).
  - A one-line progress strip: today's goal, current run and level.
  - A Quick Log button.
  - One *worth noticing* line: the most notable unusual value or pattern, in template text.
  - The Phase 1–2 cards, which you can show, hide and reorder.
- **Metric detail:** tap any value to see 28 days as a chart with your usual range (10th–90th percentile) shaded, the number of days, the source, and a plain description of the metric (no interpretation).
- **Progress tab:** level and XP, today's goal, the current run and pauses, a 7-day strip (missed days drawn neutrally, never red), total days logged, longest run, achievements, and the daily goal setting.
- After saving, a short confirmation with XP earned and the run. "Welcome back" when returning after a break.

**Definition of done**
1. The progress engine in VivraCore has scenario tests: runs, earning and using pauses, the cap of two, backfilling, goal changes over time, XP and levels, every achievement, welcome back, and today pending. Tests also check the reminder plan (skip once logged, 7 days ahead) and that all progress and reminder copy passes the style checks.
2. Schema v4 (`goal_setting`, `app_event`) with repository tests.
3. Today, metric detail, Progress, the card editor and Quick Log's "when" control are built. App-hosted tests cover saving with a backdated time, goal changes, and recording events.
4. A device check of a reminder arriving and being skipped after logging, and of the Today screen. Steps are in `docs/DEVICE_TEST.md`.
5. CI is green.

### Phase 4 — Deeper reports and reference norms

**Monthly deep-dive**
- A new report kind, `monthly`, covering the last 30 complete days. It includes:
  - every current pattern;
  - trends;
  - each metric averaged over the 30 days next to the 30 days before (a new finding kind, `periodAverage`, with a metric needing at least 10 days in a period).

  Unusual values stay in the daily check-in and "Why do I feel off today?", where they're current.
- The same composer, validator and template fallback as the other reports. It's shown in Insights.

**"Why do I feel off today?"**
- An on-demand report kind, `feelingOff`. The engine collects:
  1. unusual values from today or yesterday;
  2. recent values that differ from your usual by at least the metric's minimum effect;
  3. **patterns that apply today**: a significant pattern whose condition was met by the day before or last night's value. For example, "Yesterday you had 190 mg of caffeine. On days with 190 mg or more, you slept a median of …".
- The model only words these findings, under an extra instruction never to call any of them a reason or cause. The answer is headed "What stood out today", with a fixed note: "Vivra can't tell why you feel a certain way. These are things in your data that stood out, and patterns seen before."

**Reference norms** (`docs/NORMS.md` is the source of truth)
- **Resting heart rate:** CDC NHSR No. 41 percentiles (public domain), by sex and age band.
- **Sleep:** the AASM/SRS recommendation of 7 hours or more (adults 18–60).
- **VO2 max:** decision 10.
- **Comparison profile:** birth year and a reference group (women's or men's tables, or no comparison). It's entered in Settings and stored in the encrypted database. Comparisons stay off until it's set.
- **Wording:** neutral position only ("between the 25th and 50th percentiles"). The citation and caveats are always shown, and there are never category labels.

**Definition of done**
1. Engine tests (Linux):
   - monthly averages and gates;
   - day-context findings, including applicable patterns for both correlations and group differences;
   - percentile placement, including outside the table and at exact values;
   - age-band lookup;
   - every new template passing the validator.
2. Norm values match the primary sources (tests pin a sample of rows), and every norm has a source with a citation.
3. App: monthly and feeling-off reports in Insights, the comparison profile in Settings, and a reference section in metric detail with the citation and caveats. The Apple Health pointer for VO2 max.
4. The `VIVRA_NONCOMMERCIAL` build compiles in CI. The default build contains no FRIEND data.
5. CI is green, and `docs/DEVICE_TEST.md` gains the Phase 4 steps.

### Phase 5 — Hardening

**Full export**
- Settings › **Export All Data** writes a folder containing:
  - `vivra-export.json`: every table, in one versioned document;
  - one CSV per table: samples, sleep, workouts, category events, State of Mind, ECG records, logs, reports, goals, events.
- The folder is written to a temporary location with Data Protection `complete` and zipped with `NSFileCoordinator`'s `.forUploading` option, so no zip dependency is needed.
- The zip is handed to the share sheet, and the folder and zip are deleted when the sheet closes.
- The CSV writer lives in VivraCore, with RFC 4180 quoting tested on Linux.

**Accessibility**
- No fixed font sizes, so everything scales with Dynamic Type.
- Decorative images are hidden from VoiceOver.
- Charts get accessibility labels and summaries, and icon-only controls get labels.
- A new **UI test target** launches the app in an isolated mode (`-ui-testing`: temporary storage, no HealthKit prompts). It walks through onboarding and every tab, running Xcode's `performAccessibilityAudit()` on each screen in CI.
- The audit ignores five kinds of finding that aren't about anything Vivra draws, and logs each one it ignores: findings with no element (pixel-level, such as content blurred behind the tab bar), elements behind the translucent tab bar or in the faded strip just above it (on wide iPhones whose tabs float at the side, the faded strip at the bottom edge of the screen instead; and, once a screen has scrolled, everything under the status bar and collapsed navigation bar and the faded strip below it), "Contrast nearly passed" (system secondary text and tint), "Dynamic Type partially supported" (system list headers, labels and toolbar buttons), and, in the test at the largest text size, "Text clipped". That check only predicts clipping at larger text sizes, and there are none. It flagged the Insights switch rows although the screenshot showed them whole. Because it enlarges the text while it measures, it could only sometimes name the rows it flagged, so the test passed or failed at random. That test's screenshot and `docs/DEVICE_TEST.md` (Phase 7 C2) cover clipping at that size. Everything else fails CI. Each audit runs in two passes: contrast and the other checks first, then the Dynamic Type and clipped-text checks, because those briefly enlarge the text and leave a scrolled list at a different position. Screenshots are best-effort: a simulator that times out taking one doesn't fail the audit. Contrast is also checked on a device with Accessibility Inspector (`docs/DEVICE_TEST.md`, Phase 5 B).
- Today's cards use the grouped list colours (white cards on a grey page), like every other screen, so secondary text keeps its contrast.

**Localization groundwork**
- A String Catalog (`Localizable.xcstrings`) for the app. Fixed interface text goes through `LocalizedStringKey` or `String(localized:)`.
- Generated report text (templates and the model) stays English in v1. The validator depends on exact number formats, so localizing it means localizing `FindingFormatter` and `StyleGuide` together. That's recorded as future work.
- The same goes for interface text that comes from VivraCore (`ProgressCopy`, `MetricDescriptions`, formatted values): the style and loss-phrase tests check it in English, so it moves with the report text. The widget extension's few strings are also left for that pass.

**Battery and sync performance**
- Signposts (`OSSignposter`, through `VivraLogging`) around each type's sync and each report build, for profiling in Instruments.
- Raw heart rate is the highest-volume type and doesn't feed any screen, so its background delivery drops to daily.
- Background deliveries for several types are coalesced into one dashboard refresh.
- `docs/PERFORMANCE.md` is a device profiling checklist for the owner.

**App Store**
- `docs/APP_STORE.md` covers:
  - the privacy nutrition label ("Data Not Collected");
  - HealthKit usage and review notes (no medical claims, on-device only, how to test);
  - the age rating and the description disclaimer;
  - the export-compliance question about SQLCipher, which is the owner's decision.

**Definition of done**
1. Export: CSV quoting tests (Linux), and an app-hosted test checking that the export contains every table with the right counts, has `complete` protection, and is removed by cleanup.
2. The UI smoke test with accessibility audits passes in CI for onboarding and all four tabs.
3. The String Catalog is in place, and fixed interface text is localizable.
4. Signposts are in place, heart rate delivers daily, background refreshes are coalesced, and the profiling checklist is written.
5. `docs/APP_STORE.md` and the Phase 5 device steps are written.
6. CI is green.

### Phase 6 — Daily summary widget and AI evals

Status: **done in code**, CI green on Xcode 26 and 27 (approved by the owner at Phase 6 kickoff). The live eval run (item 6) and the device steps are with the owner. The owner asked for both
features and chose these options at kickoff: the widget shows the headline and a
summary; the check-in is made automatically each day; evals run in CI and live on
the owner's Mac.

**Change to decision 9.** One new widget may show today's check-in text. The Quick
Log widget, control and Shortcut stay as they are. This is the first time any
health-derived text leaves the encrypted database, so the rules below keep it as
small and short-lived as possible.

**Daily Summary widget**
- Shows today's check-in headline and its first one or two sentences, exactly as
  validated (model or template). It never shows raw values or anything else.
- Sizes: medium on the Home Screen, and rectangular on the Lock Screen (headline
  only). The text is marked `privacySensitive`, so it's redacted while the phone is
  locked.
- If there's no check-in for today yet, it says "Open Vivra for today's check-in"
  and shows nothing older. Tapping it opens Insights.
- **How the widget gets the text:**
  - The app writes one small file, `widget-summary.json` (day, headline, up to two
    sentences, generator), to a new App Group container shared with the widget.
  - The file uses Data Protection `completeUntilFirstUserAuthentication`, because
    widgets render while the phone is locked. The encrypted database is unchanged.
  - The app only writes the file while a Daily Summary widget is installed (checked
    with `WidgetCenter`), and deletes it when none is installed.
  - Delete Everything also deletes it.
- New entitlement: App Groups (`group.$(VIVRA_BUNDLE_ID)`) on the app and the widget
  extension. No database access or Keychain sharing for the extension.

**Automatic daily check-in**
- The first time the app becomes active each day, Vivra makes the daily check-in if
  there isn't one yet. It uses Apple Intelligence when available and the templates
  otherwise, exactly like the button.
- A background refresh task (`BGAppRefreshTask`) tries the same thing once a day.
  It's skipped quietly if the device is locked (the database needs an unlocked
  device) or the model isn't ready.
- A new check-in, whether automatic or made with the button, updates the widget
  file and reloads the widget.

**AI evals.** Every AI-written text in the app goes through `SummaryComposer`: the
daily check-in, the weekly and monthly summaries, and "Why do I feel off today?".
Pattern lists and the Today screen use templates only.
- **`NarrativeEvals`** (a new VivraCore module, tested on Linux):
  - **A fixed set of at least 40 cases** covering all four report kinds. Each case is
    a set of findings built by the insight engine from seeded datasets. The set
    includes empty days, a single finding, many findings, every finding type, rises
    and falls, extreme values and a pattern that applies today.
  - **Deterministic scorers for each output:**
    - passes the validator: numbers grounded, no banned or causal language;
    - one sentence per finding, in order, with no extra or missing findings;
    - no numbers in the headline;
    - the key value of each finding appears in its sentence;
    - the direction matches the finding (a rise isn't described as a fall);
    - length limits for the app and the widget (headline plus two sentences);
    - addressed to "you".
  - **A report type** with per-case results, overall rates and thresholds.
- **CI (every push):**
  - The template renderer must score 100% on every case.
  - Recorded model outputs, committed under `evals/recorded/`, are re-scored, so a
    change to the prompt, validator or scorers that breaks them fails CI.
  - Each scorer has a test showing it catches a deliberately bad output.
- **Live runner on the owner's Mac:**
  - `swift run --package-path Packages/Narrative vivra-evals` sends every case to the
    on-device model through the real `SummaryComposer`, several times each.
  - It needs macOS 26 or later with Apple Intelligence on.
  - It writes a JSON results file and a Markdown report: rates, failures, and each
    output next to its template, for reading.
  - It exits with an error if a threshold is missed. Thresholds:
    - first-attempt validator pass rate of at least 90%;
    - 100% of shown summaries pass all scorers (after the retry and template
      fallback);
    - fallback rate reported.
  - Its outputs can be committed to `evals/recorded/` for CI.

**Definition of done**
1. **Widget:** the Daily Summary widget (medium and Lock Screen) shows today's
   headline and up to two sentences. It is redacted when locked, prompts when
   there's no check-in for today, and opens Insights.
2. **Widget file:** app-hosted tests check that the file is written only while the
   widget is installed (injected check), has the right contents and protection (on
   device), and is removed by Delete Everything and when the widget is removed.
3. **Automatic check-in:** the daily check-in is made once a day on first open
   (app test with a fixed clock), and the background task is registered.
4. **Docs:** PLAN decision 9 is amended, and the privacy policy, App Store notes and
   Phase 6 device steps are updated.
5. **Evals in CI:** `NarrativeEvals` has at least 40 cases and the deterministic
   scorers, each with a test that catches a bad output. Templates score 100% in CI,
   and recorded outputs are re-scored.
6. **Live evals:** the live runner builds in CI, runs on the owner's Mac, and writes
   the JSON and Markdown report with the thresholds above.
7. **CI:** green on Xcode 26 and Xcode 27.

### Phase 7 — Connections: habits next to outcomes

Status: **done in code**, CI green on Xcode 26 and 27 (approved by the owner after the Phase 6 report). The device steps and the on-device performance check are with the owner. Since Phase 9 the rows come from the Phase 9 checks (see "Connections on the Phase 9 checks" under Phase 9); the screen's layout is as below. The owner
asked for a holistic view where people can easily see how daily behaviours go with
outcomes, instead of walls of text, and looked to Whoop for ideas. The research and
design are in the proposal the owner approved ("Connections"); the owner accepted
every recommended answer below.

**What it is.** A view that answers "what goes with what?" in real units. Each
outcome (sleep, resting heart rate, HRV, mood, energy, stress) is a section. Each
behaviour Vivra checks against it is a row on the outcome's shared axis, with the
person's usual range shaded behind. A found row is a two-dot comparison: the
outcome's median on days with less or none of the behaviour (hollow dot) and on
days with more or some (filled dot), both values printed, with both day counts and
the confidence. Rows that were checked but showed nothing say so ("no clear
pattern", "not enough variety", "needs more days (6 of 14)", "not recorded").
Tapping a found row opens the days behind it. From Whoop it takes the ranked list
of behaviours against one outcome, the tap-for-detail, a stated unlock threshold and
the confounding caveat; it leaves out scores, percentages and good/bad colours.

**Decisions (owner, all as recommended)**
- **D1 Placement:** Insights gets `Connections | Summaries` at the top, defaulting to
  Connections. Summaries is the current Insights screen, unchanged. The Daily
  Summary widget's link opens Insights on Summaries.
- **D2:** "No clear pattern", "not enough variety", "needs more days" and "not
  recorded" rows are shown, so people can see what was checked. They never show
  medians or ρ, so noise isn't presented as a near-finding.
- **D3 Today:** (B1) each *At a glance* row gains a thin usual-range bar with a dot for
  the current value; VoiceOver adds "within", "above" or "below your usual range".
  (B2) When *Worth noticing* is a pattern, it shows the same two-dot comparison with
  its labels and values and links to that connection's detail; the template sentence
  stays available to VoiceOver.
- **D4:** Opening Connections counts towards the Pattern Spotter achievement, like
  opening Patterns.
- **D5:** The pattern catalogue stays as it is (15 correlations, 2 group
  differences). Widening it changes the false-discovery correction for every pattern
  and is a later phase.
- **D6:** No composite or score-like element.
- **D7:** Sample data is unchanged (the evals are built from it).

**Engine (VivraCore, Linux-tested)**
- `PatternFinder` reports, for every check, either its finding or why it was
  dropped. Which findings it emits, and their values, don't change.
- `ConnectionBoard`: one row per check (17), each with its behaviour, outcome, lag,
  status (`found`, `noClearPattern`, `notEnoughVariety`, `needsMoreDays`,
  `notRecorded`), the most recent behaviour value and which group it falls in, and
  a sort key (difference relative to the usual range, used only for ordering). It
  also carries each outcome's usual range over the window.
- `ConnectionDays`: the paired days behind a found row, each in the less, more or
  in-between group, plus the last 28 days of both metrics lined up by lag.
- No model, no new statistics: it reuses the existing tests, gates and correction.

**Wording.** `ConnectionLabels` in NarrativeCore: names, timing captions ("night
after", "next day", "same day", "day after"), group labels, values, status lines,
summary line and the VoiceOver sentence for each row. Templates only; every number
goes through `FindingFormatter`.

**App.** `ConnectionsView` (by outcome and by habit), `ConnectionDetailView` (numbers,
each day as a dot in its group's lane, the last 28 days, the template sentence, how
it was worked out, links to both metrics), empty and low-data states. SwiftUI and
Swift Charts only. Group identity is carried by shape and label, never colour alone.

**Definition of done**
1. **Engine:** `ConnectionBoard` has exactly one row for each of the 15 correlations
   and 2 group differences. Its found rows equal the pattern findings in
   `PatternList` (same IDs and values) on the sample data and on three more seeded
   datasets. Each status has a test that reaches it. The latest-value marker is
   tested for a lag-0 and a lag-1 check with a fixed clock and calendar.
   `ConnectionDays` group medians and counts equal the finding's exactly. The order
   is deterministic.
2. **No change to existing results:** existing pattern, report and NarrativeEvals
   tests pass unchanged.
3. **Wording:** every `ConnectionLabels` string, for every status and split, passes
   the `StyleGuide` banned-term and causal-phrase checks, and every number in them
   comes from `FindingFormatter`.
4. **App:** Insights shows `Connections | Summaries`, with Summaries unchanged.
   Connections has both views, the detail and the empty states. An app-hosted test
   checks that the widget's link opens Insights on Summaries.
5. **Today (D3):** glance rows show the usual-range bar with the VoiceOver wording;
   *Worth noticing* shows the two-dot comparison for a pattern and links to its
   detail.
6. **Accessibility:** the UI test screenshots and audits Connections, the by-habit
   view and a connection's detail, and audits Connections at an accessibility text
   size. Every chart has an accessibility description.
7. **No model:** Connections makes no `SummaryComposer` or Foundation Models call.
8. **Docs:** this section, a UX_RESEARCH addendum, Phase 7 device steps, a
   performance target (board under 150 ms for 90 days on a recent iPhone, checked
   on device) and CLAUDE.md.
9. **CI:** green on Xcode 26 and Xcode 27.

### Phase 8 — Research notes

Status: **done in code**, CI green on Xcode 26 and 27 (approved by the owner after the Phase 7 report). All 23 shown cards are drafts: Release builds show none until the owner signs cards off in `docs/EVIDENCE.md`. The owner asked
how to distil scientific articles into knowledge the on-device summaries can use; the
research and design are in the approved proposal ("research notes"), and the owner
accepted every recommended answer below.

**What it is.** A small set of evidence cards, each a statement in our own words about
what studies found in groups of people, with its population, caveats, strength,
licence and full citation. Cards are Swift constants (like `BundledNorms`) keyed to the
engine's checks, so lookup is exact and deterministic. When a person's own pattern
(medium or high confidence) matches a card, the card is shown under that pattern's
sentence as "Research · groups of people", with a Sources sheet.

**Decisions (owner, all as recommended)**
1. **Approach A:** the note is shown beside the model's text; the model sees nothing
   about research and gets one instruction not to mention research, studies or
   experts. (Giving the model the card as context is a possible later experiment.)
2. **Style guide:** research notes are a new kind of text with their own lint rules,
   and research language is banned in model text. `STYLE_GUIDE.md` and
   `StyleGuide.swift` change together.
3. **Numbers:** card statements contain no digits; doses and times are written in
   words as reviewed constants. Study sizes and similar details appear only in the
   Sources sheet as citation details. No card text passes through the model.
4. **Disagreement:** when the person's data goes the opposite way to the research,
   the summary shows no note; the pattern's detail (Connections) shows the research
   with "People vary, and findings about groups don't apply to everyone."
5. **Review:** cards may be drafted with AI help at a desk, never on device, and
   every claim is checked against its source. A card becomes `ready` only when the
   owner (optionally with a qualified reviewer) signs it off in `docs/EVIDENCE.md`.
   Release builds show `ready` cards only; Debug builds also show drafts, labelled
   "Draft, not yet reviewed", so the owner can review them in context.
6. **Sensitive topics:** step counts and depression, and illness signals, are
   excluded; the menstrual-cycle temperature card is held (not shown) until the
   owner decides.
7. **New metrics** the research points to (REM sleep, sleep regularity, meal timing)
   are separate work.

**Where notes appear.** Under pattern sentences in the daily check-in, weekly and
monthly summaries (at most three per summary); in a connection's detail; and "What
research says" in metric detail for background cards. Never on Today, in the widget,
or in "Why do I feel off today?", where a research line could read as a reason.

**Definition of done**
1. **Engine (Linux tests):** an `Evidence` module with the card types, the bundled
   cards, the matcher and its policy. Tests cover every key type, agreement, the
   confidence gate, the cap of three, the report kinds without notes, and status
   gating (Release shows `ready` only). Every catalogue check has at least one card.
2. **Cards:** at least 20 drafted cards covering every catalogue check, each source's
   citation checked against Crossref and PubMed, and each statement checked against
   at least the abstract; card lint (no digits, no "you", no banned, causal or
   effect words, starts by naming the evidence, 45 words or fewer, caveats, sources
   with a DOI or URL, licence recorded). All registered in `docs/EVIDENCE.md` with a
   sign-off checklist for the owner. Exclusions and held cards are recorded.
3. **Narrative:** `ComposedSummary.notes`, decoded so saved reports still load; the
   validator rejects research language; one line added to the model instructions;
   `StyleGuide.swift` and `STYLE_GUIDE.md` in the same commit.
4. **Evals:** new cases and the `researchClaims` and `notes` scorers, each with a
   test that catches a bad output; templates still score 100%.
5. **App:** notes and the Sources sheet in Insights summaries; research in a
   connection's detail (with the disagreement wording); "What research says" in metric
   detail; nothing on Today, the widget or feeling-off; the accessibility audit
   passes.
6. **Docs:** this section and decision 11, `docs/EVIDENCE.md`, `STYLE_GUIDE.md`,
   `APP_STORE.md` review notes, Phase 8 device steps, and twenty sentence-and-note
   pairs listed for the owner's read-through.
7. **CI:** green on Xcode 26 and Xcode 27; the guard script is unchanged and passes.

### Phase 9 — Insights that connect

Status: **done in code**, CI green on Xcode 26 and 27 (approved by the owner, with every recommended answer below). The wording for things to try is a draft for the owner to review in `docs/STYLE_GUIDE.md`, and the device steps are with the owner.

**Why.** The owner found the insights unhelpful: they don't say anything new, don't
tell a story and don't connect one measure to another. The diagnosis ran the real
engine on the sample data and on a scripted dataset with a known story (bedtime drifting
later over three weeks, HRV falling, training steady). None of ten insights passed
the bar below, and the story's main point never appeared. Root causes:

- **Data read but unused:** bedtime and wake time (derivable from stored sleep), nutrition,
  workout energy, wrist temperature and breathing rate beyond single-day anomalies.
- **Analysis:** 15 hand-picked pairs at lags 0–1; no weekday adjustment (in the scripted data
  it hid a real sleep → HRV link and inflated alcohol → HRV); a p-value that assumes
  independent days; week-on-week and month-on-month averages instead of a baseline; no
  turning points; nothing that asks what moved with a change.
- **Prompting:** the model restates one finding per sentence by design, so it can't connect
  anything. The story has to be computed first.
- **Presentation:** reports fill eight slots with averages, repeat the same patterns in
  every report, never say "nothing new", and have nowhere for why it matters or what to try.

**The bar.** An insight is shown only if it:
1. tells the person something they couldn't see by glancing at a single chart;
2. compares against their own baseline, not population targets;
3. connects two or more measures, or explains a meaningful change in one;
4. shows its evidence: time window, size of the change, number of days, confidence;
5. says why it matters and, where the evidence supports it, one specific thing to try.

**Decisions (owner, all as recommended)**
1. **Why it matters** is fixed wording computed from the person's own data (how large and how
   lasting a change is next to their last 90 days, or how consistent a connection is), plus
   the reviewed research card when one matches (decision 11). It never says what a value means
   for health, and the model never writes it.
2. **Something to try** is one fixed, human-written experiment, offered only for a behaviour
   with a found connection of medium or high confidence, phrased as an option to test ("To
   test this, you could…"), and followed up the next week. Never a health instruction, never
   model text. `STYLE_GUIDE.md` gets a section for it.
3. **Strava** stays out of insights (§8) until counsel confirms otherwise.
4. **Unwell and Travelling** join Quick Log. Tagged days and the day after are left out of
   connection tests, as are days when sleeping wrist temperature and resting heart rate are
   both well above the person's usual. Left-out days are counted and listed, never labelled
   as illness.
5. **Summaries show only insights that pass the bar**, or say that nothing new cleared it.
   Week-on-week and 30-day averages leave the summaries; they stay on Today and in metric
   detail. No view is removed.

**Design**
- **New measures** (derived from stored data): bedtime and wake time (clock time of the main
  sleep, relative to midnight of the wake day), night-to-night bedtime change, and training
  load (workout active energy; workouts without energy use the person's own median energy
  per minute). Food energy, protein and carbohydrates join the analysis.
- **Connections.** Every behaviour × outcome pair in one table (behaviours: sleep, bedtime,
  bedtime change, training load, steps, exercise, food energy, protein, carbohydrates,
  alcohol, caffeine, mindful minutes; outcomes: HRV, resting heart rate, sleep, mood,
  energy, stress). Lags 0–7 days, starting at 1 when a daytime behaviour meets a morning
  outcome. Values become deviations from the person's own weekday pattern and a centred
  29-day rolling median, then ranks. The statistic is the largest |r| across lags; its
  p-value comes from shuffling the behaviour in 7-day blocks (fixed seed per check; 199
  shuffles, extended to 4,999 unless 20 already beat the real data), which accounts for the
  lag search, weekly rhythm and runs of similar days. Gates: at least 28 paired days, |r| ≥ 0.25, a concrete
  comparison (thirds, or none against some) whose medians differ by at least the outcome's
  minimum effect, and the same sign in both halves of the window. When two found behaviours
  share an outcome and overlap (partial rank correlation below the gate), the weaker is
  shown as going along with the stronger rather than on its own.
- **Weight** is compared week by week: the change from one week's median weight to the next,
  against the behaviour's mean over the seven days between them (middle of one week to the
  middle of the next). At least 10 weeks (13 weeks of data give 12 at most), |r| ≥ 0.5, and at
  least 4 weeks in each half.
- **Changes.** For each tracked measure: a turning point (one change point in weekday-adjusted
  values over the last 90 days, at least 7 days each side, tested by shuffling 5-day blocks
  with 1,999 shuffles, extended to 9,999 when fewer than 5 beat the real data, reported with
  when it started); a gradual trend over 90 days on weekly medians (Theil–Sen and
  Mann–Kendall, at least 10 weeks); and 7- and 30-day shifts from the 56 and 60 days before
  (Mann–Whitney). A change must be at least the measure's minimum effect and half its usual
  spread.
- **One correction.** Connections, weight links and changes (about 100 checks) share one
  Benjamini–Hochberg correction at q = 0.05, so on data with no relationships the chance of
  any insight stays near 5%. Separate corrections per family let 7 of 100 random seeds
  through; one correction gives 4.
- **Explaining a change.** Each behaviour is compared between the change window and the
  baseline: moved, or steady. A moved behaviour whose day-level link with the outcome agrees
  in direction "tends to go with" the change (a found connection, or r ≥ 0.2 with p < 0.05);
  steady ones are listed as not having changed. Bedtime and wake time can explain a change
  in sleep.
  The top one gets a count: "on nights asleep before 11, HRV was in your usual range on 7 of
  8".
- **Insights** are findings with structured parts: kind, measures, window and baseline window,
  size (absolute and percent), days, confidence, the days behind every number (the trace), why
  it matters, an optional research card, an optional experiment, and a fingerprint.
  `InsightBar` checks the five criteria in code; anything that fails isn't shown.
- **Ranking and memory.** Score = 0.4 × surprise + 0.4 × size and confidence + 0.2 × whether
  the person can act on it. What was shown is read back from saved reports from the last 105
  days (no new table); an insight repeats only when its direction or confidence changed or its
  size moved by 25% or more. Each report kind checks its own audience: the check-in against
  every report, the weekly story against weekly and monthly summaries, the monthly summary
  against monthly ones.
- **Related findings.** A connection lists the same behaviour's other found connections (at
  most two in the text, sharing the timing when it's the same). A change lists found
  connections from the changed measure to others, as what to watch next.
- **Weekly story.** Up to three threads, each with what changed, what tends to go with it,
  what didn't change, why it matters, something to try and what to watch next. Threads from
  the last weekly summary carry over as continuing, easing or resolved, with last week's
  experiment followed up.
- **Narrative.** The model writes one short paragraph per thread from the computed facts. The
  validator also rejects any sentence that names two measures the thread doesn't link. Why it
  matters, experiments and research notes are fixed text shown beside the paragraph. The
  template renderer stays as the fallback.
- **Other reports.** The check-in shows the top new insight, or says nothing new cleared the
  bar. "Why do I feel off today?" shows connections whose condition was met and changes still
  under way, with today's differences as numbers. The monthly summary covers 30- and 90-day
  changes and trends, with each thread's status.

**Definition of done**
1. **Statistics (Linux tests):** synthetic data with known relationships (same-day, one- and
   three-day delays, a weekday-confounded pair, overlapping behaviours, a turning point, a
   gradual trend) is found with the right direction and delay; random data with no
   relationships produces no shown insight for the fixed seeds in CI, and the share of 100
   random seeds with any shown insight is at most 5%.
2. **Before and after:** the diagnosis harness lives in the repo (`NarrativeEvals/InsightsEval.swift`;
   `swift run -c release --package-path Packages/VivraCore vivra-insights-eval` writes the
   doc), and `docs/INSIGHTS_EVAL.md` shows the insights before and after from the same data,
   each scored against the bar.
3. **Trace:** a test rebuilds every shown insight's numbers from its listed days.
4. **App:** summaries, weekly story and the evidence view; Unwell and Travelling in Quick Log;
   the accessibility audit passes; CI green on Xcode 26 and Xcode 27; the guard script is
   unchanged and passes.
5. **Docs:** this section and decision 12, `STYLE_GUIDE.md` (why it matters, experiments, the
   link rule), and Phase 9 steps in `DEVICE_TEST.md`.

**Connections on the Phase 9 checks** (owner request after the Phase 9 report: "move the
Connections screen to the new correction"; the owner chose "Use Phase 9 habits")
- **Rows** are the 71 daily Phase 9 checks (the 12 behaviours above × the 6 outcomes, less
  sleep with itself), from the same `InsightAnalysis` and the same correction as summaries and
  Patterns. A found row is exactly a daily connection Patterns shows: the same ID, numbers and
  days. A check that found a link the bar holds back (for example one that goes along with a
  stronger one) shows as "no clear pattern".
- **Habits** change from the Phase 7 list to the Phase 9 one. Workout days and stress as a
  habit drop out of *By Habit* (the one exception to "additive changes only", approved by the
  owner); workouts still count through training load and exercise minutes, and stress stays
  an outcome. Bedtime, bedtime change, training load, food energy, protein and carbohydrates
  are new.
- **Delays:** each check picks its own delay from 0–7 days (1–7 when a daytime habit meets a
  morning outcome). A found row names its delay; other rows say "within a week" or "up to a
  week later".
- **Not recorded:** a habit or outcome with no data in the last 13 weeks is one line per
  section ("Not recorded in the last 13 weeks: protein and carbohydrates"), not a row each.
- **Weight** isn't a row: it is compared week by week, in Summaries and Patterns, and the
  explainer says so.
- **Detail:** the days behind a found row are exactly the link's two groups, so the counts and
  medians on the row add up from the listed days; the method lines are the same as the data
  view's. A row also says when its habit often falls on the same days as another found one.
- **Today:** *Worth noticing* falls back to the strongest found row (highest confidence, then
  the largest difference against the usual range) instead of a Phase 7 pattern.
- **Once per refresh:** Patterns, Connections and Today's card come from one analysis.
- **Done when:** Linux tests show every found row equals the matching Phase 9 connection on
  sample data (four seeds) and the synthetic story, random data shows no found row (ten
  seeds), and each row's days rebuild its numbers; CI is green on Xcode 26 and 27; this note
  and the Connections steps in `DEVICE_TEST.md` are updated. Sample data gives 2–4 found rows
  on each of 90 consecutive dates (sleep with HRV and with resting heart rate on all of them),
  against 4 from the Phase 7 checks.

## 8. Strava — what the terms say and my recommendation

I checked Strava's current **API Agreement** and **API Policy** (both effective **1 June 2026**):

- **API Policy §5.3** bars using Strava API materials or Strava Data, directly or indirectly, "in connection with the development, training, evaluation, or operation of any AI Application". This includes grounding, embedding and retrieval-augmented generation, and it covers data *derived* from Strava Data. The clause makes no exception for on-device processing.
- **API Policy §5.4** bars processing Strava Data for analytics or insight generation, and bars combining it with other data, even in aggregated or anonymized form.
- **API Agreement §1:** a user's Strava data may only be shown to that user.

Correlating workouts with sleep and heart data, and summarising them with an LLM, is exactly what §5.3 and §5.4 forbid. **I recommend not building the direct Strava integration.**

Workouts that the Strava app writes into Apple Health reach us as HealthKit data, not through Strava's API. In my reading the API terms don't govern them, but I'm not a lawyer. Before launch, either confirm this with counsel or exclude workouts whose HealthKit source is Strava from AI narratives (keeping them in the numbers). For Phase 1 I'll add a source filter so either choice is a one-line switch.

## 9. Testing strategy
- **Swift Testing** for the packages. `InsightEngine` and the `Narrative` validator aim for close to full branch coverage.
- Sync is tested against `FakeHealthDataSource`: insert, delete, anchor resume, and a crash between fetch and commit.
- Narrative is tested by validating recorded model outputs (golden files) and checking that the template renderer is deterministic.
- UI smoke tests (XCUITest) in Phase 5.
- **Sample data** (owner, after Phase 5): `SampleData` in SyncCore generates 90 seeded days of sleep, heart, activity, workouts, body measurements and Quick Log entries. Debug builds launched with `-ui-testing -sample-data` load it into a fresh store, so the UI test and its screenshots show filled screens. Release builds can't load it, and it never touches Apple Health.

## 10. Tooling and CI

**Constraint you should know about:** this cloud session runs on Linux and has no Swift toolchain or Xcode. I can write the code but can't compile or run it here. I'll verify through **GitHub Actions macOS runners** (`macos-26`, Xcode 26) on every push. Phase 1 definition-of-done items 1–4 need you to run them on a physical device; I'll write a short manual test script for that. Note that macOS runner minutes on a private repo count against your Actions quota at a higher rate.

CI jobs:
- Build.
- Unit tests on the iOS simulator.
- `swift-format lint`.
- A guard script that fails on `URLSession`, `Network` framework imports, `print(`, `NSLog`, and any dependency not on the approved list.

## 11. Items needing your approval

1. **Dependencies:** GRDB.swift + SQLCipher (app runtime). Also **XcodeGen** (dev-only), so the Xcode project is generated from a `project.yml` I can write without Xcode. The alternative is a hand-written `.pbxproj`, which is fragile.
2. **CI:** using GitHub Actions macOS minutes as described in §10.
3. **Bundle ID and team:** for example `com.<you>.vivra`, plus your Apple Developer Team ID, needed for the HealthKit entitlement. A placeholder works until you sign builds.
4. **Writing back to HealthKit:** should in-app mood logs also be written to Apple Health as State of Mind, and drinks as water, caffeine or alcohol? I'd suggest yes, as an opt-in, so other apps benefit. It needs write permission.
5. **Strava:** confirm dropping the direct integration (§8).
6. **Phase 1 definition of done** (§7) as written.
