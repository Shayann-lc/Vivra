# Phase 1 device test script

These are the steps for the Phase 1 definition-of-done items that CI can't check
(PLAN §7). Run them on a physical iPhone with iOS 26 and at least a few weeks of
Apple Health data (ideally from an Apple Watch).

## Setup

1. `cp Config/Local.xcconfig.example Config/Local.xcconfig` and set
   `VIVRA_BUNDLE_ID` and `DEVELOPMENT_TEAM`. The App ID needs the **HealthKit**
   capability, with background delivery, and the **Data Protection** capability set
   to Complete.
2. `xcodegen generate && open Vivra.xcodeproj`, then run the **Vivra** scheme on
   the device.

## 1. Fresh install, permissions, 90-day sync, dashboard

1. Delete Vivra from the phone if it's installed, then run from Xcode.
2. Onboarding shows Welcome, then the disclaimer. **I Understand** is the only way
   forward.
3. Sleep, Heart and Workouts each show their own explanation screen, and **Allow
   Access** opens the Health sheet for that group only.
4. On **Go to Dashboard**, the Sleep, Heart and Workouts cards fill in within about a
   minute.
5. ✅ The data matches the Health app for the last 7 days: the most recent night's
   sleep, the resting heart rate trend, and the list of workouts.

## 2. Incremental sync, with no duplicates

1. Record a short workout on the Watch (or add one in Health › Browse › Activity ›
   Workouts › Add Data).
2. Bring Vivra to the foreground, or pull to refresh. ✅ The workout appears once.
3. Pull to refresh twice more. ✅ It still appears once.
4. Delete that workout in the Health app, then refresh Vivra. ✅ It disappears.
5. Background delivery: lock the phone, add another workout from the Watch, wait a few
   minutes, then unlock and open Vivra without pulling to refresh. ✅ The workout is
   already there.

## 3. The database can't be read without the key

1. In Xcode, open **Window › Devices and Simulators**, select the phone, choose
   Vivra, then **Download Container…**.
2. In the container: `AppData/Library/Application Support/Database/vivra.sqlite`.
3. `sqlite3 vivra.sqlite ".tables"` ✅ fails with "file is not a database".
4. `head -c 16 vivra.sqlite | xxd` ✅ shows no `SQLite format 3` header.

## 4. Weekly summary, with and without Apple Intelligence

1. On an Apple Intelligence iPhone with it turned on: Summary › **Create Summary**.
   ✅ The footer says "Written on this iPhone by Apple Intelligence". Every number in it
   also appears on the dashboard or in the template wording.
2. Turn Apple Intelligence off (Settings › Apple Intelligence & Siri) and create a new
   summary. ✅ The footer says "Written from Vivra's templates".
3. ✅ Neither summary uses causal or judgemental language (see `docs/STYLE_GUIDE.md`),
   and the disclaimer appears under both.

## 6. Delete everything

1. Settings › **Delete All Vivra Data** › Delete Everything.
2. ✅ The "All Vivra data has been deleted" screen shows, with no warning about data
   that couldn't be confirmed.
3. Download the container again. ✅ `Application Support/Database` doesn't exist, and
   `Library/Preferences/<bundle id>.plist` is absent or has no Vivra keys.
4. **Start Again** opens onboarding.

Item 5 (unit tests and green CI) is checked by CI.

---

# Phase 2 device steps

These cover the Phase 2 definition-of-done items that CI can't check (PLAN §7, Phase 2).

## Setup

- The App ID also needs the widget extension's bundle ID (`<bundle id>.widgets`).
- Use a phone with some activity, nutrition (any food-logging app), State of Mind and
  body data in Apple Health, if possible.

## A. New data types and permissions

1. **On a Phase 1 install:** update the app. ✅ The dashboard shows "More Health data
   available". **Review Access** lists Heart, Activity, State of Mind, Nutrition and
   Body. Allow each one; when the last is answered, the sheet closes.
2. **On a fresh install:** ✅ onboarding asks for all seven groups in order.
3. ✅ The Activity card shows steps. Body shows the latest weight if you have one.
   Today shows anything logged.
4. If the phone has ECG recordings, Heart › **Heart recordings from Apple Health**
   ✅ lists them with Apple's classification wording, the note that Vivra doesn't
   interpret them, and the professional note.

## B. Quick Log under 10 seconds

1. Log tab: tap mood **4**, press **+** once on Coffee, then **Save**. Time it
   (✅ under 10 s). The entry appears under **Logged today**, and Dashboard › Today
   shows Mood 4 out of 5 and Caffeine 95 mg.
2. Swipe to delete the coffee. ✅ It disappears from both places.
3. Entry points. Each should open Vivra on the Log tab:
   - Add the **Quick Log** widget to the Home Screen and tap it.
   - Add the **Vivra Quick Log** control in Control Center and tap it.
   - Say or run "Quick log in Vivra" in Shortcuts or Siri.
   - Add the Lock Screen widget and tap it.

## C. Write-back

1. Settings › **Save Mood and Drinks to Health** › allow in the sheet.
2. Log mood 2 and 1 coffee. ✅ The Health app shows a State of Mind entry from Vivra
   (unpleasant side) and 95 mg caffeine from Vivra.
3. ✅ Dashboard › Today shows caffeine 95 mg, not 190 (no double counting after sync).
4. Delete both entries in Vivra. ✅ They're gone from the Health app too.

## D. Daily check-in and patterns

1. Insights › **Create Check-in** on an Apple Intelligence device. ✅ It's written by
   Apple Intelligence. Then turn Apple Intelligence off and create another. ✅ It's
   written from templates. Both use only numbers that match the dashboard, and
   neither uses causal or judgemental words.
2. Insights › **Patterns**. ✅ Each line names its days and confidence, with
   "patterns, not causes" in the footer. With too little data it says "No patterns
   yet".

---

# Phase 3 device steps

## A. Today screen

1. Open Vivra. ✅ Today shows, in order:
   - **At a glance**: last night's sleep, resting heart rate, HRV, steps so far, and
     mood if logged, each with "usual …" once there's a week of history;
   - the progress line;
   - **Quick Log**;
   - **Worth noticing**, if there is anything;
   - the detail cards.

   There are no large empty tiles.
2. Tap **Resting heart rate**. ✅ A 28-day chart with a shaded usual band, your
   usual, your usual range, days with data, and a plain description.
3. Tap **Customize**, hide **Body**, and drag **Workouts** to the top. Tap **Done**.
   ✅ Today reflects the change, and it survives quitting and reopening the app.
4. ✅ The gear button opens Settings. The tabs are Today, Log, Insights and
   Progress.

## B. Progress and runs

1. Save a Quick Log. ✅ A short banner shows "Check-in saved · +15 XP". On the first
   save ever, Vivra offers a daily reminder.
2. Progress tab ✅ shows Level 1 with an XP bar, today's dot filled, "1-day run",
   "No pauses saved yet", achievements (First check-in earned), and the daily goal
   picker.
3. Set the daily goal to **2**. ✅ Today's line reads "Today: 1 of 2 check-ins".
   Earlier days keep goal 1.
4. **Log for yesterday:** Quick Log › **Log for an earlier time** › pick yesterday
   evening › Save. ✅ Yesterday's dot fills in and the run includes it.
5. ✅ No screen anywhere says "streak", "lost" or "broken". Missed days are empty
   grey circles.

## C. Reminders

1. Settings › **Daily Reminder** on, and set the time two minutes from now.
   Allow notifications.
2. Don't log, lock the phone, and wait. ✅ One notification: "Vivra" with a gentle
   line, no numbers and no health data.
3. Set the time two minutes ahead again, then save a Quick Log before it fires.
   ✅ No notification today.
4. Turn the reminder off. ✅ No more notifications.

---

# Phase 4 device steps

## A. Monthly summary and "Why do I feel off today?"

1. Insights › **Create Monthly Summary**. ✅ The header shows a 30-day range, and the
   lines compare the last 30 days with the 30 before.
2. Insights › **Why do I feel off today?** ✅ The answer is headed "What stood out
   today", and the note says Vivra can't tell why you feel a certain way. Each line is
   a recent value next to your usual, or a known pattern that applies today. None says
   "because" or "the reason".
3. On a day close to your usual, ✅ it says "Nothing stood out in today's data".

## B. Comparisons with published data

1. Metric detail for **Resting heart rate**, before setting anything. ✅ It says to set
   your birth year and reference data in Settings › Comparisons.
2. Settings › **Comparisons**: choose reference data and a birth year.
3. **Resting heart rate** ✅ shows "Your 28-day median of … is between the …
   percentiles for … aged … in the CDC's national survey", the caveat about seated
   pulse versus Apple Watch, and a tappable source.
4. **Sleep** (ages 18–60) ✅ shows the AASM/SRS "7 hours or more" sentence and your
   28-day median.
5. **VO2 max** ✅ shows the pointer to Apple Health › Respiratory › Cardio Fitness, and
   no FRIEND numbers (default build).

## C. Owner's non-commercial build

1. In `Config/Local.xcconfig`, uncomment the `SWIFT_ACTIVE_COMPILATION_CONDITIONS`
   line, then regenerate and run.
2. **VO2 max** ✅ also shows "The median for … aged … in the FRIEND registry is …", the
   lab-versus-watch caveat, and the citation.

# Phase 5 device steps

## A. Export

1. Settings › **Export All Data**. ✅ The share sheet opens with a zip named
   "Vivra Export <date>".
2. Save it to Files and open it. ✅ It contains `vivra-export.json` and ten CSV files.
   The CSVs open in Numbers with one row per sample or log, and a note containing a
   comma or quotes stays in one cell.
3. Cancel the share sheet on a second export. ✅ Nothing named `VivraExport-…` is left
   in the app's temporary folder. You can check with Xcode › Devices › Download
   Container.
4. ✅ Lock the phone with the share sheet open, wait a minute, then unlock. The export
   files are protected while the phone is locked (Data Protection `complete`), so a
   share target may have to try again after unlock.

## B. Accessibility

1. Settings › Accessibility › Display & Text Size › Larger Text: set the largest
   accessibility size. ✅ Every onboarding page scrolls, and its buttons stay visible.
   Today, Log, Insights, Progress and Settings show no clipped text.
2. Turn on VoiceOver. ✅ The onboarding symbols are skipped. Charts read as "Sleep by
   stage over the last 7 days", "Steps over the last 7 days", and so on, and Audio
   Graphs is available from the rotor. The run calendar reads each day and its
   status.
3. ✅ Run Xcode's Accessibility Inspector audit on each tab. The same audit runs in CI
   (`VivraUITests`).

## C. Performance

Run the checklist in `docs/PERFORMANCE.md`.

## D. Language

1. Edit Scheme › Run › Options › App Language: **Double-Length Pseudolanguage**.
   ✅ Interface text doubles. Report text and values from VivraCore stay English,
   as planned for v1 (PLAN Phase 5).

# Phase 6 device steps

## A. Daily Summary widget

1. Long-press the Home Screen, choose **+**, then **Vivra › Daily Summary**
   (medium). Add the Lock Screen version (rectangular) too.
2. Open Vivra. ✅ Within a few seconds, both widgets show today's check-in
   headline. The medium one also shows the first two sentences, matching
   Insights › Check-in.
3. Lock the phone. ✅ The Lock Screen widget's text is redacted.
4. Tap the Home Screen widget. ✅ Vivra opens on Insights.
5. The next day, before opening Vivra: ✅ the widget says "Open Vivra for today's
   check-in" and shows nothing from yesterday.
6. Remove the widget, then open Vivra. ✅ In Xcode › Devices, Download Container
   shows no `widget-summary.json` in the App Group.
7. Settings › Delete All Vivra Data with the widget installed. ✅ The widget
   shows "Open Vivra for today's check-in".

## B. Automatic check-in

1. On a new day, open Vivra. ✅ Insights › Check-in already has today's check-in,
   and the button reads "Create a New Check-in".
2. Leave the phone unlocked on Wi-Fi for a few hours without opening Vivra. ✅
   The widget may update on its own; iOS decides when background tasks run, so
   this can take a while.

## C. Evals on the Mac

1. On a Mac with Apple Intelligence on, from the repository root, run
   `swift run --package-path Packages/Narrative vivra-evals`.
2. ✅ It prints the pass rates and writes `evals/results/evals-<time>.md`.
   Read through the side-by-side sentences.
3. If it passes, run it again with `--record` and commit the file in
   `evals/recorded/`, so CI keeps those outputs passing.

# Phase 7 device steps

Use a phone with at least a few weeks of Health data and some Quick Log entries.

## A. Connections

1. Open Insights. ✅ It opens on **Connections**, with a summary line ("Last 13
   weeks: …") and sections for sleep, resting heart rate, HRV, mood, energy and
   stress. (Since Phase 9 the rows are the Phase 9 checks; see Phase 9, step E.)
2. ✅ Each found row shows two dots on one line over a shaded band, both values,
   both day counts and a confidence word. Rows with nothing to show say why, with
   no values.
3. Switch to **By Habit**. ✅ Sections are habits (sleep, bedtime, alcohol,
   caffeine…), each listing the outcomes checked against it.
4. Tap a found row. ✅ The detail shows both groups' medians, each day as a dot,
   the last 28 days of both metrics, the sentence in words, and how it was worked
   out. The two links open each metric's 28 days.
5. Switch to **Summaries**. ✅ It's the previous Insights screen, unchanged.
6. Tap the Daily Summary widget. ✅ Vivra opens on Insights › Summaries.

## B. Today

1. ✅ Each *At a glance* row has a thin bar with your usual range shaded and a dot
   for the current value.
2. When *Worth noticing* is a connection: ✅ it shows the two-dot comparison, and
   tapping it opens that connection's detail.

## C. Accessibility

1. With VoiceOver on, swipe through Connections. ✅ Each row is read as one
   sentence, for example "Sleep and heart rate variability (SDNN) that day:
   with 6h 49m or less, a median of 44 ms over 30 days; …". Glance rows end with
   "within", "above" or "below your usual range".
2. Set the largest accessibility text size. ✅ Connections and the detail are
   readable without clipped text; the switches become lists with a checkmark
   and the detail's two groups stack.

## D. Performance

1. Follow `docs/PERFORMANCE.md` §6.

# Trying Apple Intelligence on sample data

In a Debug build (Xcode › Product › Scheme › Edit Scheme › Run › Arguments), add
`-sample-data` **without** `-ui-testing`. Each launch starts fresh with 90 days of
made-up data, no HealthKit and no notifications, and Apple Intelligence writes the
summaries when it's on (the note under a summary says "Written on this iPhone by
Apple Intelligence"). With `-ui-testing` as well, the model is off, as the UI tests
need. Untick both to see your own data again.

# Phase 8 device steps

Run from Xcode (a Debug build), which shows draft research notes labelled "Draft, not
yet reviewed". A Release build (TestFlight or the App Store) shows only cards signed
off in `docs/EVIDENCE.md`.

## A. Research notes in summaries

1. Insights › Summaries › Create a New Weekly Summary. ✅ Under some pattern
   sentences there's a "Research · groups of people" note, at most three in the
   summary, with a citation and a strength label such as "Many studies agree". The
   section footer says research notes describe groups of people.
2. Tap a note. ✅ The Sources sheet shows the statement, who was studied, caveats, how
   much research there is, and each source with a working DOI link and its licence.
3. Tap "Why do I feel off today?". ✅ No research notes.
4. ✅ Today and the Daily Summary widget show no research notes.

## B. Connections and metric detail

1. Open a connection in Insights › Connections. ✅ If a card matches, a "Research"
   section shows it. If your data goes the other way to the research, it says so and
   that people vary.
2. Open Heart rate variability from Today. ✅ "What Research Says" shows two
   background notes.

## C. Reviewing cards

1. Work through the sign-off checklist and the twenty read-through pairs in
   `docs/EVIDENCE.md`.
2. For each card you approve, set it to `ready` as described there. ✅ A Release build
   then shows it.


# Phase 9 device steps

Use a phone with at least 13 weeks of Health data and some Quick Log entries, or a
Debug build with `-sample-data` (see above). With less than a few weeks of data,
every summary should say nothing cleared the bar.

## A. Quick Log

1. Open Quick Log. ✅ A "Was today different?" section has **Felt unwell** and
   **Travelling** toggles, and its footer says those days and the day after are left
   out of connection checks.
2. Turn on Travelling and save. ✅ "Logged recently" lists "Travelling". It isn't
   written to Apple Health.
3. A day later, open the data behind a connection (step C1). ✅ "How Vivra checked"
   counts the left-out days and says which kinds of day are left out, with no word
   suggesting illness.

## B. Summaries and the weekly story

1. Insights › Summaries › Create a New Weekly Summary. ✅ Up to three items. Each
   starts with a status (New, Continuing, Easing, Back to usual, No longer clear),
   then one paragraph, then a line with the dates, the number of days or weeks, the
   size of the difference and a confidence word.
2. ✅ Every paragraph connects two or more measures, or describes a change against
   your usual range with what moved alongside it and what stayed the same. No
   paragraph is only a week-on-week average.
3. ✅ Under an item: "Why it matters" (numbers from your own data, nothing about what
   they mean for health), and where offered, "Something to try" ("To test this, you
   could…") and "What to watch next".
4. Create the weekly summary again the next day. ✅ The same items aren't repeated as
   new unless they changed; a previous week's thread shows "Since *date* ·
   *status*", and a previous experiment shows "Following up".
5. Create a check-in and a monthly summary. ✅ Each shows only items that cleared the
   bar, or says "Nothing new cleared the bar today" (this month).
6. ✅ The Daily Summary widget shows the check-in's headline and its first two
   sentences, whole.
7. With Apple Intelligence on, create a weekly summary. ✅ The paragraph never links
   two measures that the item doesn't, and the note says it was written on this
   iPhone from numbers Vivra calculated.

## C. The data behind an insight

1. Tap **See the data behind this** under an item. ✅ "Data Behind This" opens with
   "How Vivra checked" (delays tried, the comparison, the chance of a link this clear
   in shuffled data after allowing for every check, both halves, left-out days),
   then each group of days with its values, by date.
2. ✅ The medians in the paragraph match the values listed (count them for one item).
3. Insights › Summaries › Patterns. ✅ The count matches the list; each pattern shows
   its evidence, why it matters, and a link to its data.
4. On Data Behind This, pull down from the top of the list, then go straight back
   and tap a **Research** note in the weekly summary. ✅ Its Sources sheet opens.
   (The UI test once saw it fail to open after a pull there on iOS 26.)

## D. Accessibility

1. With VoiceOver on, swipe through a weekly summary and the data behind an item. ✅
   Each part is read in order with its heading, and each day in the data is read as
   one row with its date and values ("2 drinks · 41 ms").
2. Set the largest accessibility text size. ✅ Summaries, Patterns and Data Behind
   This are readable with no clipped text.

## E. Connections on the Phase 9 checks

1. Insights › Connections. ✅ The summary line counts 71 checks ("Last 13 weeks: 2
   found, …" on sample data). Each found row also appears in Summaries › Patterns,
   with the same numbers.
2. ✅ A found row names its delay ("that day", "the next day", "3 days later");
   other rows say "within a week" or "up to a week later" and show no values.
3. ✅ A habit or outcome with no data appears once at the end of its section ("Not
   recorded in the last 13 weeks: protein and carbohydrates"), not as a row each.
4. Switch to **By Habit**. ✅ Sections are sleep, bedtime, bedtime change, alcohol,
   caffeine, steps, exercise minutes, training load, mindful minutes, food energy,
   protein and carbohydrates. There's no Workouts or Stress section (workouts count
   through training load and exercise minutes; stress is an outcome). Weight isn't
   listed; "How Connections works" says it's compared week by week in Summaries and
   Patterns.
5. Tap a found row. ✅ The day counts and medians on the row match the days listed in
   the detail (count them for one row), and "How this was worked out" reads the same
   as that connection's Data Behind This in Patterns.
6. On Today, when there's no unusual reading: ✅ *Worth noticing* shows one of the
   found rows from Connections, and tapping it opens that row's detail.

## F. Performance

1. With 13 weeks or more of data, create a weekly summary. ✅ It appears within a few
   seconds (the analysis takes about 0.15 s on Linux in release; allow more on an
   older phone).
