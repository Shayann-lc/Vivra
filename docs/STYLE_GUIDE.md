# Vivra writing style guide

This guide covers every sentence Vivra shows about someone's data: templates,
on-device model output, empty states and notes.

**The code is what enforces it.** `Packages/VivraCore/Sources/NarrativeCore/StyleGuide.swift`
holds the banned word lists and the model's instructions, and `NarrativeValidator`
rejects any model draft that breaks them. If you change this guide, change that file
in the same commit.

## Tone

- **Neutral and calm.** Describe the data; don't react to it.
- **Encouraging, never cheerleading.** Leave out "great job" and "well done". Praise
  turns into judgement as soon as the numbers go the other way.
- **Second person.** "You slept…", "Your resting heart rate…".
- **Plain words.** Use "heart rate variability (SDNN)", not "HRV" on its own the
  first time.

## Patterns, not causes

Vivra observes things that happen together. It never knows why.

| Write | Don't write |
|---|---|
| "On days after a night shorter than your median of 6h 45m, your resting heart rate had a median of 63 bpm, compared with 59 bpm after longer nights." | "Short sleep raises your resting heart rate." |
| "On nights after a workout day, you slept a median of 7h 30m." | "Exercise improves your sleep." |

Banned causal phrases include *because, causes, due to, leads to, results in, affects,
improves, worsens, boosts, thanks to, therefore, which means*. The full list is in
`StyleGuide.causalPhrases`.

Every pattern shows how many days it's based on and a confidence level (low, medium or
high).

## No judgement

There are no good or bad days, nights or weeks.

- Banned words include *bad, poor, better, worse, best, ideal, optimal, healthy,
  unhealthy, too much, too little, lazy, failed*.
- Describe a change neutrally: "compared with 61 bpm the week before", not
  "down to a better 58 bpm".
- When a streak breaks (Phase 3), say "Welcome back". Never mention a loss.

## No advice, no medicine

- Don't use imperatives about health. Avoid *should, must, need to, try to, make sure*.
- Vivra never diagnoses, names a condition or explains what a value means for health.
  Clinical words (*diagnosis, disease, disorder, abnormal, symptom, risk, dangerous,
  treatment, doctor, medical*) are banned in generated text.
- When a value is outside a bundled typical range, show exactly this and nothing more:
  > If you have questions about this, consider talking with a healthcare professional.
- The disclaimer appears in onboarding (must be acknowledged), in Settings and under
  every summary:
  > Vivra is not a medical device and doesn't give medical advice. It shows patterns in
  > your own data. It can't tell you why they happen or what they mean for your health.
  > If you have questions about your health, talk to a healthcare professional.

## Numbers

- Only numbers the insight engine calculated may appear. The model is given each finding
  as a sentence and may only reuse its numbers. It may also state the size of a reported
  difference, which the validator allows.
- **Plain text only.** No Markdown, LaTeX or dollar signs: the on-device model sometimes
  writes numbers as maths ("$6h$ $48m$"). `PlainText` removes dollar signs and Markdown
  emphasis from model drafts before they're checked, and the validator rejects any
  formatting mark left (`StyleGuide.markupCharacters`), so the model retries or the
  template is shown.
- Formats (from `FindingFormatter`):

  | Quantity | Format | Example |
  |---|---|---|
  | Duration | hours and minutes | 7h 5m |
  | Heart rate | whole bpm | 58 bpm |
  | HRV | whole ms | 42 ms |
  | VO2 max | one decimal | 41.3 mL/kg/min |
  | Workout time | whole minutes | 95 min |

## Empty states

Never imply that the person did something wrong. "No sleep recorded in the last 7 days"
is followed by where to check Health access. "You didn't track your sleep" is not
acceptable.

## Progress and reminders (Phase 3)

Progress rewards logging, never exercise, and never frames anything as a loss.
The research behind this is in `docs/UX_RESEARCH.md` §5.

- Say **run**, not "streak". Say **pause**, not "freeze".
- When someone returns after a gap, say **"Welcome back. Nice to see you."**
  Never mention what ended.
- Don't use loss language: *streak, lost, lose, broken, reset, fail, missed out,
  hurry, don't forget, before it's too late*. The full list is
  `ProgressCopy.lossPhrases`, and a test checks every progress and reminder string
  against it and against the banned terms above.
- Draw missed days as empty, neutral circles. Never use red or a cross.
- Reminders are an invitation ("if you'd like"), with no numbers, no health data
  and no run counts.

## Research notes (Phase 8)

Research notes are a separate kind of text: short summaries of what published
studies found in **groups of people**, written and reviewed by people, never by the
model (PLAN decision 11). The register and sign-off checklist are in
`docs/EVIDENCE.md`.

**The model never talks about research.** Its instructions say "Don't mention
research, studies or experts", and the validator rejects any of
`StyleGuide.researchPhrases` (research, study, studies, evidence, experts, trial,
"according to", "shown to" and so on) in model text. Only the reviewed note, shown
word for word beside the sentence, may describe research.

Every note (`EvidenceCard.statement`):

- **Starts by naming the evidence**: "In a large study of…", "Across trials…",
  "Research on…", so the reader knows at once it's about groups of people.
- **Never says "you" or "your"**, and never refers to the person's data. It sits
  under their sentence, visually separate, labelled "Research · groups of people".
- **Has no digits.** Doses and times are in words ("about two standard drinks").
  Study sizes and designs are citation details in the Sources sheet.
- **Follows every rule above**: no judgement, advice or clinical words, no causal
  phrases, and also not "effect" or "effects" (`StyleGuide.researchNoteAvoids`).
- **Says what was measured** when the study's measure isn't Vivra's ("These trials
  measured how people rated their sleep, not how long they slept.").
- Is **45 words or fewer**, with its population, at least one caveat, and every
  source cited with a DOI or URL and its licence.

Notes appear only under patterns of medium or high confidence in the daily check-in,
weekly and monthly summaries, at most three per summary. Never on Today, in the
widget or in "Why do I feel off today?", where a research line could read as a
reason. When the person's data goes the opposite way, the summary shows no note; the
pattern's detail shows the research with: "Studies of groups of people mostly found
the opposite direction. People vary, and findings about groups don't apply to
everyone."

Strength labels are neutral: "Many studies agree", "Some studies", "A few small
studies", "Studies disagree".

A test (`EvidenceCardLintTests`) checks every shown card and every fixed line
against these rules.

## Insights (Phase 9)

Summaries show only insights that pass the five-part bar (PLAN §7, Phase 9). Every
sentence follows the rules above. Swift writes the numbers, the connections, why it
matters and the experiments; the model only words the paragraph.

### Connections and changes

- A connection compares two groups of the person's own days: "On days with any
  alcohol, your heart rate variability (SDNN) the next day had a median of 45 ms,
  against 58 ms on days with none (17 and 71 days, last 13 weeks)." A related one
  "tends to go with": "Days with any alcohol also tend to go with higher resting heart
  rate (54 bpm against 52 bpm) the next day." Never "causes", "leads to" or "because
  of".
- A change says when it started, against what, what moved over the same days and
  what stayed the same: "Your heart rate variability (SDNN) has been lower since
  December 9: a median of 47 ms over 7 days, against 57 ms over the 84 days before (18%
  lower). Over the same days, your bedtime moved later, from a median of 10:52 pm to
  11:43 pm. In your data, later bedtimes tend to go with lower heart rate variability
  (SDNN) that day. Your food energy, exercise time and protein stayed about the same
  over the same days."
- The baseline is always the person's own, never a population target.
- At most two related connections in the text; when they share a timing, say it once
  ("…and higher mood (…) that day").
- Left-out days are counted ("3 days left out"), never labelled as illness.

### The link rule

**A sentence that names two measures must be about measures its insight links.** The
validator (`MeasureLexicon.unlinked`) groups measures into families (sleep, which
includes bedtime and wake time; heart rate variability; resting heart rate; training;
steps; food; alcohol; caffeine; mindfulness; mood; energy; stress; weight) and rejects
any model sentence naming two or more families when one isn't linked by the insight.
A measure shown as steady may be named beside the changed one only in a sentence that
says it stayed the same ("about the same", "stayed the same", "didn't change",
"unchanged", "steady", "similar", "no clear change"). The model's instructions say:
"Only connect measures that a finding connects. Don't link two measures that no
finding links."

### Why it matters

Fixed wording from the person's own data (decision 1). It says how large, how lasting
or how consistent something is. It never says what a value means for health. The forms:

- "Your heart rate variability (SDNN) was below your usual range (53–60 ms) on 6 of
  the 7 days with data since December 9."
- "The last 7 days were your lowest 7-day stretch for heart rate variability (SDNN) in
  13 weeks."
- "It has lasted 24 days so far." / "It has built up steadily over 12 weeks."
- "On 11 of the 15 days with any alcohol, your heart rate variability (SDNN) the next
  day was below the median of those with none."
- "It showed up in both halves of the last 13 weeks, not just in one stretch."

A reviewed research note may sit beside it when one matches (see above). That note
is the only text that mentions research.

### Something to try

One fixed, human-written experiment, never model text (decision 2). It's offered only
for a connection of medium or high confidence that doesn't mostly overlap a stronger
one, at most once per behaviour in a summary. The side to try is the one that goes
with the outcome's usual-direction preference (higher HRV, sleep, mood and energy;
lower resting heart rate and stress). That preference only chooses the side. It's
never written as better, worse or healthier.

The full wording, for the owner's review. Amounts come from the person's own data,
rounded to a friendly value:

> To test this, you could *[idea]* this week, then see how your *[outcome]*
> *[timing]* compares. Vivra will look back at it with you next week.

| Behaviour | Idea |
|---|---|
| Bedtime | aim to be asleep by 11:15 pm on a few nights |
| Bedtime change | keep your bedtime within 30m of the night before on a few nights (offered only for 15 minutes or more) |
| Sleep | give yourself time for 7h 30m or more of sleep on a few nights |
| Alcohol | have a few alcohol-free days / keep to 1 drink or fewer on a few days |
| Caffeine | have a few caffeine-free days / keep caffeine to 100 mg or less on a few days |
| Steps | aim for 8,000 steps or more on a few days |
| Exercise | aim for 30 min or more of exercise on a few days |
| Mindfulness | set aside 10 min or more for mindfulness on a few days |

There are no experiments for food, training load, wake time or weight: the first two
could read as diet or training advice, and the last two aren't things to set.

The next weekly summary follows up:

> Last week's idea was to *[idea]*. It happened on 3 of 7 nights. Your *[outcome]*
> *[timing]* had a median of 46 ms after those, and 42 ms after the others. A few days
> can only hint at a pattern.

When there's no data, or no days on both sides, it says so ("There's no alcohol data
for the days since, so there's nothing to compare yet." / "There aren't days on both
sides to compare yet.").

### What to watch next

For a change: "Worth watching next: your mood, which tends to go with your sleep in
your data. Next week, Vivra will look at whether your sleep is back in its usual
range." Threads carry over as New, Continuing, Easing, or Back to usual (for a change)
and No longer clear (for a connection).

### When nothing clears the bar

Say so, and don't fill the space: "Nothing new cleared the bar this week" (today, this
month). For "Why do I feel off today?": "Nothing stood out in today's data". The
Insights screen explains: "Vivra shows something only when it connects two measures,
or finds a clear change against your usual, with enough days to be confident. When
nothing new does, it says so rather than fill the space. With less than a few weeks of
data, nothing can yet."

The validator and `InsightFixedTextCorpusTests` check every fixed line here against
the banned word lists.
