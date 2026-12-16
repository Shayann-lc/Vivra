import Foundation
import InsightEngine
import NarrativeCore
import SyncCore
import VivraModel

/// The scripted dataset from the Phase 9 diagnosis, with a known story:
/// bedtime drifts about 50 minutes later over the last three weeks while
/// weekday wake time stays put, so sleep gets shorter and HRV falls; training
/// stays steady; weekend drinks go with lower HRV and higher resting heart
/// rate the next day; weight drifts down slowly. With `relationships` off,
/// every measure varies on its own and nothing drifts.
public enum InsightStory {
    public static func generate(
        today: Day, calendar: DayCalendar, seed: UInt64 = 7, relationships: Bool = true, days: Int = 120
    ) -> HealthDataset {
        var random = SplitMix(state: seed)
        func uniform() -> Double { Double(random.next() >> 11) / Double(1 << 53) }
        func normal() -> Double { (-2 * log(max(uniform(), 1e-12))).squareRoot() * cos(2 * .pi * uniform()) }

        let now = calendar.start(of: today).addingTimeInterval(9 * 3600)
        let watch = SourceInfo(bundleIdentifier: "com.apple.health.watch", name: "Apple Watch")
        let food = SourceInfo(bundleIdentifier: "com.example.food", name: "Food log")
        var sleep: [SleepInterval] = []
        var samples: [QuantitySample] = []
        var totals: [QuantitySample] = []
        var workouts: [Workout] = []
        var logs: [LogEntry] = []
        var drinksYesterday = 0.0

        func sample(
            _ kind: QuantityKind, _ value: Double, at time: Date, until end: Date? = nil, from source: SourceInfo
        )
            -> QuantitySample
        {
            QuantitySample(id: UUID(), kind: kind, start: time, end: end ?? time, value: value, source: source)
        }

        for offset in stride(from: days - 1, through: 0, by: -1) {
            let day = calendar.adding(days: -offset, to: today)
            let start = calendar.start(of: day)
            let weekday = calendar.calendar.component(.weekday, from: start)
            let weekend = weekday == 1 || weekday == 7
            let training = [2, 3, 5, 7].contains(weekday)
            // Bedtime in hours from midnight; the drift is the story.
            let drift = relationships && offset < 21 ? Double(21 - offset) / 21 * 0.85 : 0
            let bedtime = -1.25 + drift + normal() * 0.35 + (weekend ? 0.6 : 0)
            let wake = (weekend ? 8.0 : 6.75) + normal() * 0.2
            let asleep = (wake - bedtime) - 0.3
            let bed = start.addingTimeInterval(bedtime * 3600)
            let end = bed.addingTimeInterval(asleep * 3600)
            if end <= now { sleep.append(SleepInterval(id: UUID(), stage: .core, start: bed, end: end, source: watch)) }

            // HRV: +4 ms an hour asleep, −6 ms after a late night, −7 ms a
            // drink the night before. Resting heart rate the other way.
            let late = bedtime > -0.5
            let hrv =
                relationships
                ? 56 + (asleep - 7.3) * 4 - (late ? 6 : 0) - drinksYesterday * 7 + normal() * 4 : 54 + normal() * 6
            let rhr =
                relationships ? 52 - (asleep - 7.3) * 0.8 + drinksYesterday * 1.5 + normal() * 1.2 : 52 + normal() * 1.5
            samples.append(
                sample(.heartRateVariabilitySDNN, hrv.rounded(), at: start.addingTimeInterval(5 * 3600), from: watch))
            samples.append(
                sample(.restingHeartRate, rhr.rounded(), at: start.addingTimeInterval(8 * 3600), from: watch))

            if offset > 0 && training {
                let minutes = 50 + normal() * 8
                let begin = start.addingTimeInterval(17.5 * 3600)
                workouts.append(
                    Workout(
                        id: UUID(), activityType: 37, start: begin, end: begin.addingTimeInterval(minutes * 60),
                        duration: minutes * 60, activeEnergyKilocalories: minutes * 11, distanceMeters: minutes * 180,
                        source: watch))
            }
            if offset > 0 {
                let morning = start.addingTimeInterval(8 * 3600)
                let evening = start.addingTimeInterval(20 * 3600)
                let steps = 9000 + normal() * 1800 + (weekend ? -1500 : 0)
                totals.append(sample(.stepCount, steps.rounded(), at: morning, until: evening, from: watch))
                let exercise = 25 + normal() * 8 + (training ? 45 : 0)
                totals.append(sample(.appleExerciseTime, exercise.rounded(), at: morning, until: evening, from: watch))
                if uniform() < 0.7 {
                    let dinner = start.addingTimeInterval(19 * 3600)
                    totals.append(sample(.dietaryEnergyConsumed, 2150 + normal() * 250, at: dinner, from: food))
                    totals.append(sample(.dietaryProtein, 120 + normal() * 25, at: dinner, from: food))
                }
            }
            if offset % 2 == 0 {
                let trend = relationships ? Double(days - offset) * 0.018 : 0
                samples.append(
                    sample(.bodyMass, 80 - trend + normal() * 0.35, at: start.addingTimeInterval(7 * 3600), from: watch)
                )
            }
            var drinks = 0.0
            if (weekday == 6 || weekday == 7) && uniform() < 0.65 && offset > 0 {
                drinks = Double(1 + Int(uniform() * 3))
                logs.append(
                    LogEntry(
                        kind: .drink, timestamp: start.addingTimeInterval(20 * 3600), drink: .alcohol, amount: drinks))
            }
            drinksYesterday = drinks
            if offset > 0 && uniform() < 0.5 {
                let base = relationships ? 3.4 + (asleep - 7.3) * 0.6 : 3.4
                let mood = min(5, max(1, Int((base + normal() * 0.7).rounded())))
                logs.append(LogEntry(kind: .mood, timestamp: start.addingTimeInterval(20.5 * 3600), scale: mood))
            }
        }
        return HealthDataset(
            sleepIntervals: sleep,
            samples: samples,
            dailySourceTotals: .totals(from: totals, calendar: calendar),
            workouts: workouts,
            logs: logs
        )
    }

    struct SplitMix {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }
}

/// The bar applied to the Phase 1–8 findings. Each finding type always has
/// the same parts, so it's scored by type.
public enum LegacyBar {
    public static func meets(_ finding: Finding) -> Set<InsightCriterion> {
        switch finding.detail {
        case .weeklyAverage, .periodAverage: []
        case .dayComparison, .anomaly: [.ownBaseline]
        case .trend: [.ownBaseline, .showsEvidence]
        case .correlation, .groupDifference, .applicablePattern:
            [.beyondOneChart, .ownBaseline, .connectsOrExplains, .showsEvidence]
        case .insight(let insight): Set(InsightCriterion.allCases).subtracting(InsightBar.failures(insight))
        case .threadUpdate: Set(InsightCriterion.allCases)
        }
    }

    /// Why a type falls short, for the evaluation.
    public static func reason(_ finding: Finding) -> String {
        switch finding.detail {
        case .weeklyAverage, .periodAverage:
            "One measure against the period before, which a chart shows; no baseline range, no confidence, "
                + "nothing to try."
        case .dayComparison, .anomaly:
            "One measure against its 28-day median: no second measure, no size or confidence, nothing to try."
        case .trend: "A slope in one measure, unexplained; nothing to try."
        case .correlation, .groupDifference, .applicablePattern:
            "Connects two measures with evidence, but never says why it matters or what to try."
        case .insight, .threadUpdate: ""
        }
    }
}

/// Before and after, from the same data (PLAN Phase 9, done when 2).
/// `vivra-insights-eval` writes this to `docs/INSIGHTS_EVAL.md`.
public enum InsightsEval {
    public static let calendar = DayCalendar(timeZone: TimeZone(identifier: "UTC")!)
    /// Wednesday 16 December 2026, 9:00 UTC.
    public static let today = Day(year: 2026, month: 12, day: 16)
    static var now: Date { calendar.start(of: today).addingTimeInterval(9 * 3600) }
    static var clock: FixedClock { FixedClock(now) }

    public struct Dataset: Sendable {
        public let name: String
        public let about: String
        public let data: HealthDataset
    }

    public static func datasets() -> [Dataset] {
        [
            Dataset(
                name: "The app's sample data",
                about: "SampleData seed 2026, 90 days: what the app shows in Debug and in its screenshots.",
                data: EvalCorpus.dataset(SampleData.generate(now: now, calendar: calendar))),
            Dataset(
                name: "The scripted story",
                about: "120 days with a known story: bedtime drifts about 50 minutes later over the last three "
                    + "weeks while weekday wake time stays put, so sleep gets shorter and HRV falls; training "
                    + "stays steady; weekend drinks go with lower HRV and higher resting heart rate the next day; "
                    + "weight drifts down slowly.",
                data: InsightStory.generate(today: today, calendar: calendar)),
        ]
    }

    /// The Phase 1–8 reports for the same day.
    public static func before(_ data: HealthDataset) -> [(kind: ReportKind, report: InsightReport)] {
        [
            (.daily, DailyCheckInBuilder.build(data, clock: clock, calendar: calendar)),
            (.weekly, WeeklyReportBuilder.build(data, clock: clock, calendar: calendar)),
            (.monthly, MonthlyReportBuilder.build(data, clock: clock, calendar: calendar)),
        ]
    }

    /// The Phase 9 reports, each made with no earlier summaries.
    public static func after(_ data: HealthDataset) -> (
        reports: [(kind: ReportKind, report: InsightReport)], analysis: InsightAnalysis
    ) {
        let analysis = InsightAnalysis.build(data, clock: clock, calendar: calendar)
        return (
            [
                (.daily, InsightReports.checkIn(analysis, history: .empty)),
                (.weekly, InsightReports.weekly(analysis, history: .empty)),
                (.monthly, InsightReports.monthly(analysis, history: .empty)),
            ], analysis
        )
    }

    /// Random data with no relationships: how many seeds produce any insight.
    public static func randomSeedsWithInsights(_ seeds: ClosedRange<UInt64>) -> Int {
        seeds.count { seed in
            let data = InsightStory.generate(today: today, calendar: calendar, seed: seed, relationships: false)
            return !InsightAnalysis.build(data, clock: clock, calendar: calendar).insights.isEmpty
        }
    }

    /// How often the scripted story's threads are found across seeds: a
    /// sleep or HRV change with later bedtimes alongside it, and the alcohol
    /// and HRV connection.
    public static func storyRecall(_ seeds: ClosedRange<UInt64>) -> (bedtime: Int, alcohol: Int, seeds: Int) {
        var bedtime = 0
        var alcohol = 0
        for seed in seeds {
            let data = InsightStory.generate(today: today, calendar: calendar, seed: seed)
            let insights = InsightAnalysis.build(data, clock: clock, calendar: calendar).insights
            if insights.contains(where: { insight in
                guard let explained = insight.explainedChange else { return false }
                return [.sleepDuration, .heartRateVariability].contains(explained.change.metric)
                    && explained.alongside.contains { $0.metric == .bedtime }
            }) {
                bedtime += 1
            }
            let alcoholLinks = insights.flatMap { [$0.link].compactMap { $0 } + $0.related }
            if alcoholLinks.contains(where: { $0.behaviour == .alcohol && $0.outcome == .heartRateVariability }) {
                alcohol += 1
            }
        }
        return (bedtime, alcohol, seeds.count)
    }

    // MARK: The report

    public static func markdown(randomSeeds: ClosedRange<UInt64> = 1...100, storySeeds: ClosedRange<UInt64> = 1...20)
        -> String
    {
        var lines: [String] = [
            "# Insights: before and after",
            "",
            "Generated by `swift run --package-path Packages/VivraCore vivra-insights-eval` (PLAN Phase 9, done "
                + "when 2). Don't edit by hand: change the code and run it again.",
            "",
            "Each report is made on \(DayWords.short(today)), 2026 at 9:00 UTC from the same data, first by the "
                + "Phase 1–8 builders and then by the Phase 9 engine. The template wording is shown; on a device "
                + "Apple Intelligence may reword the paragraph, never the numbers or the fixed parts.",
            "",
            "## The bar",
            "",
            "1. Tells you something a glance at a single chart wouldn't.",
            "2. Compares against your own baseline, not population targets.",
            "3. Connects two or more measures, or explains a meaningful change in one.",
            "4. Shows its evidence: window, size, days and confidence.",
            "5. Says why it matters and, where the evidence supports it, one thing to try.",
            "",
            "Before, findings are scored by type (`LegacyBar`): each type always has the same parts. After, "
                + "`InsightBar` checks every insight in code, and anything that fails isn't shown.",
        ]
        var beforeTotal = 0
        var beforePassing = 0
        var afterTotal = 0
        for dataset in datasets() {
            lines += ["", "## \(dataset.name)", "", dataset.about, "", "### Before", ""]
            for (kind, report) in before(dataset.data) {
                lines.append("**\(title(kind))** (\(report.findings.count) findings)")
                lines.append("")
                if report.findings.isEmpty { lines.append("- Nothing.") }
                for finding in report.findings {
                    let met = LegacyBar.meets(finding)
                    beforeTotal += 1
                    if met.count == InsightCriterion.allCases.count { beforePassing += 1 }
                    lines.append("- \(TemplateRenderer.sentence(for: finding))")
                    lines.append("  - \(score(met)). \(LegacyBar.reason(finding))")
                }
                lines.append("")
            }
            let (reports, analysis) = after(dataset.data)
            lines += ["### After", ""]
            for (kind, report) in reports {
                let insights = report.findings.filter {
                    if case .insight = $0.detail { return true }
                    return false
                }
                afterTotal += insights.count
                lines.append(
                    "**\(title(kind))** (\(report.findings.count) \(report.findings.count == 1 ? "insight" : "insights"))"
                )
                lines.append("")
                if report.findings.isEmpty { lines.append("- \(TemplateRenderer.emptyHeadline(for: kind)).") }
                for finding in report.findings {
                    guard case .insight(let insight) = finding.detail else { continue }
                    lines.append("- \(InsightText.paragraph(for: insight))")
                    lines.append("  - \(score(LegacyBar.meets(finding))).")
                    lines.append("  - Evidence: \(InsightText.evidence(for: insight))")
                    for why in InsightText.whyItMatters(insight) { lines.append("  - Why it matters: \(why)") }
                    if let experiment = insight.experiment {
                        lines.append("  - Something to try: \(InsightText.experiment(experiment))")
                    }
                    if let watch = InsightText.watchNext(insight) { lines.append("  - What to watch next: \(watch)") }
                    lines.append("  - Trace: \(insight.trace.count) rows, one per day and measure behind the numbers.")
                }
                lines.append("")
            }
            lines.append("**Held back by the bar** (\(analysis.heldBack.count))")
            lines.append("")
            if analysis.heldBack.isEmpty { lines.append("- Nothing.") }
            for insight in analysis.heldBack {
                let failed = InsightBar.failures(insight).map { "\($0.rawValue)" }.joined(separator: ", ")
                lines.append("- \(InsightText.sentences(for: insight).first ?? insight.id) Fails \(failed).")
            }
            lines.append("")
        }
        let random = randomSeedsWithInsights(randomSeeds)
        let recall = storyRecall(storySeeds)
        lines += [
            "## Summary",
            "",
            "- Before: \(beforePassing) of \(beforeTotal) findings meet all five criteria.",
            "- After: all \(afterTotal) shown insights meet all five, checked in code; what falls short is held "
                + "back, and an empty summary says nothing new cleared the bar.",
            "- Random data with no relationships (the scripted story's generator with every link and drift "
                + "turned off): \(random) of \(randomSeeds.count) seeds produced any insight.",
            "- The scripted story across \(recall.seeds) seeds: a sleep or HRV change with later bedtimes "
                + "alongside it was found in \(recall.bedtime), and the alcohol and HRV connection in "
                + "\(recall.alcohol). A three-week drift in noisy data isn't always clear enough to clear the "
                + "bar; that is the price of not reporting chance.",
            "- Connections, weekly weight links and changes (about 100 checks) share one Benjamini–Hochberg "
                + "correction at 5%, so on data with no relationships the chance of any insight stays near 5%.",
            "",
            "## Known gaps",
            "",
            "- The sample data's workout and sleep link (built in at about r = 0.27) isn't found: with about "
                + "100 checks corrected together, a link needs to be clearer than that over 13 weeks.",
            "- Insights » Connections and the Today card still use the Phase 7 checks, so they can show a "
                + "connection the summaries don't, or miss one they show.",
            "",
        ]
        return lines.joined(separator: "\n")
    }

    static func title(_ kind: ReportKind) -> String {
        switch kind {
        case .daily: "Check-in"
        case .weekly: "Weekly summary"
        case .monthly: "Monthly summary"
        case .feelingOff: "Why do I feel off today?"
        }
    }

    static func score(_ met: Set<InsightCriterion>) -> String {
        let marks = InsightCriterion.allCases.map { "\($0.rawValue) \(met.contains($0) ? "✓" : "✗")" }
        let passes = met.count == InsightCriterion.allCases.count
        return "\(passes ? "Meets the bar" : "Falls short") (\(marks.joined(separator: ", ")))"
    }
}
