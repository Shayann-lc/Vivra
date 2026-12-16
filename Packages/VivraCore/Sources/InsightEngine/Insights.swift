import Foundation
import VivraModel

// MARK: - Parts of an insight (PLAN Phase 9)

public enum InsightKind: String, Codable, Sendable {
    /// A behaviour that tends to go with an outcome.
    case connection
    /// A meaningful change in one measure, with what moved alongside it.
    case change
}

/// Where a thread stands next to the last summary that showed it.
public enum ThreadStatus: String, Codable, Sendable {
    case new
    case continuing
    /// Moved at least a quarter of the way back towards the usual range.
    case easing
    /// Back in the usual range, or (for a connection) no longer clear.
    case resolved
}

/// Why an insight matters, computed from the person's own data (PLAN Phase 9
/// decision 1). Never what a value means for health.
public enum Significance: Codable, Sendable, Equatable {
    /// The changed measure was beyond its usual range, on the side of the
    /// change, on `days` of the `of` days since it started.
    case beyondUsual(days: Int, of: Int)
    /// The last 7 days were the lowest (or highest) 7-day stretch of the
    /// window.
    case extremeWeek(lowest: Bool, windowDays: Int)
    /// The change has lasted this many days so far.
    case lasting(days: Int)
    /// On `days` of the `of` days (weeks, for weight) with more or some of
    /// the behaviour, the outcome was on the far side of the other group's
    /// median.
    case consistent(days: Int, of: Int)
    /// The connection had the same direction in both halves of the window.
    case bothHalves
}

/// One fixed, human-written thing to try (PLAN Phase 9 decision 2). The
/// wording lives in NarrativeCore; this says which one and its numbers.
public struct Experiment: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case earlierBedtime
        case steadierBedtime
        case moreSleep
        case alcoholFreeDays
        case lessCaffeine
        case moreSteps
        case moreExercise
        case moreMindfulMinutes
    }

    public let kind: Kind
    public let behaviour: Metric
    public let outcome: Metric
    /// The condition to try: the behaviour at or below (or at or above) this.
    public let threshold: Double
    public let atOrBelow: Bool
    /// Days from the behaviour's day to the outcome's day.
    public let lag: Int

    public init(kind: Kind, behaviour: Metric, outcome: Metric, threshold: Double, atOrBelow: Bool, lag: Int) {
        self.kind = kind
        self.behaviour = behaviour
        self.outcome = outcome
        self.threshold = threshold
        self.atOrBelow = atOrBelow
        self.lag = lag
    }

    public func isMet(_ value: Double) -> Bool { atOrBelow ? value <= threshold : value >= threshold }
}

/// How last week's experiment went, as counts and medians only.
public struct ExperimentFollowUp: Codable, Sendable, Equatable {
    public let experiment: Experiment
    /// The behaviour days looked at.
    public let first: Day
    public let last: Day
    /// Behaviour days with a value, and how many met the condition.
    public let days: Int
    public let metDays: Int
    /// The outcome's median `lag` days after days that met the condition,
    /// and after the others. Nil when there were none.
    public let metMedian: Double?
    public let otherMedian: Double?
}

/// One value behind an insight: the measure, the day and the value used.
/// Every number an insight shows can be rebuilt from its rows (PLAN Phase 9,
/// definition of done 3).
public struct TraceRow: Codable, Sendable, Equatable {
    public enum Role: String, Codable, Sendable {
        /// A connection's behaviour days in the low (less or none) and high
        /// (more or some) groups, and the outcome `lag` days later.
        case lowBehaviour, highBehaviour, lowOutcome, highOutcome
        /// Weight connections: the daily values behind each week's mean and
        /// median. The group rows then hold one row per week.
        case weekBehaviour, weekOutcome
        /// A change: every value in the window, the baseline and the changed period.
        case series, before, after
        /// Behaviours that moved alongside a change, or stayed steady.
        case behaviourBefore, behaviourAfter
        /// The count: the behaviour on days that met the condition and on the
        /// others, and the changed measure `lag` days later.
        case conditionMetBehaviour, conditionMetOutcome, conditionOtherBehaviour, conditionOtherOutcome
        /// Last week's experiment: the behaviour days and the outcome after them.
        case followUpBehaviour, followUpOutcome
        /// A thread update: the measure over the recent days.
        case recent
    }

    public let role: Role
    public let metric: Metric
    public let day: Day
    public let value: Double
    /// The connection a group row belongs to (`LinkResult.id`); nil for
    /// change rows.
    public let link: String?

    public init(role: Role, metric: Metric, day: Day, value: Double, link: String? = nil) {
        self.role = role
        self.metric = metric
        self.day = day
        self.value = value
        self.link = link
    }
}

// MARK: - Insight

/// A finding that passed the bar for an insight, with its evidence, why it
/// matters, an optional thing to try and the days behind every number.
public struct Insight: Codable, Sendable, Equatable, Identifiable {
    public enum Subject: Codable, Sendable, Equatable {
        case connection(LinkResult)
        case change(ExplainedChange)
    }

    public let subject: Subject
    /// For a change: the found connection behind the behaviour that moved
    /// most clearly with it, when there is one.
    public let supportingLink: LinkResult?
    /// For a connection: the same behaviour's other found connections. For a
    /// change: found connections from the changed measure to others, which
    /// are worth watching next.
    public let related: [LinkResult]
    public let significance: [Significance]
    public let experiment: Experiment?
    /// Set when the thread was shown before with an experiment.
    public let followUp: ExperimentFollowUp?
    public let status: ThreadStatus
    /// 0.4 × surprise + 0.4 × size and confidence + 0.2 × something to try.
    public let score: Double
    public let trace: [TraceRow]

    public init(
        subject: Subject,
        supportingLink: LinkResult?,
        related: [LinkResult] = [],
        significance: [Significance],
        experiment: Experiment?,
        followUp: ExperimentFollowUp?,
        status: ThreadStatus,
        score: Double,
        trace: [TraceRow]
    ) {
        self.subject = subject
        self.supportingLink = supportingLink
        self.related = related
        self.significance = significance
        self.experiment = experiment
        self.followUp = followUp
        self.status = status
        self.score = score
        self.trace = trace
    }

    public var id: String { fingerprint }

    public var kind: InsightKind {
        switch subject {
        case .connection: .connection
        case .change: .change
        }
    }

    public var link: LinkResult? {
        if case .connection(let link) = subject { return link }
        return nil
    }

    public var explainedChange: ExplainedChange? {
        if case .change(let change) = subject { return change }
        return nil
    }

    /// The same insight across reports: a connection's pair, or a change's
    /// measure and direction.
    public var fingerprint: String {
        switch subject {
        case .connection(let link): link.id
        case .change(let explained):
            "change.\(explained.change.metric.rawValue).\(explained.change.isUp ? "up" : "down")"
        }
    }

    public var confidence: Confidence {
        switch subject {
        case .connection(let link): link.confidence
        case .change(let explained): explained.change.confidence
        }
    }

    /// The size compared across reports: the difference between groups, or
    /// the change.
    public var size: Double {
        switch subject {
        case .connection(let link): abs(link.difference)
        case .change(let explained): abs(explained.change.difference)
        }
    }

    /// The measure the insight is about: the connection's outcome, or the
    /// changed measure.
    public var outcome: Metric {
        switch subject {
        case .connection(let link): link.outcome
        case .change(let explained): explained.change.metric
        }
    }

    /// Direction: +1 when the outcome is higher with more of the behaviour
    /// (or the change is up), −1 otherwise.
    public var direction: Int {
        switch subject {
        case .connection(let link): link.r > 0 ? 1 : -1
        case .change(let explained): explained.change.isUp ? 1 : -1
        }
    }

    /// Measures the insight links to each other. A sentence about it may name
    /// two of these together, never one outside them.
    public var linkedMeasures: Set<Metric> {
        switch subject {
        case .connection(let link):
            Set(
                [link.behaviour, link.outcome] + link.overlapping + (link.goesAlongWith.map { [$0] } ?? [])
                    + related.map(\.outcome))
        case .change(let explained):
            Set([explained.change.metric] + explained.alongside.map(\.metric) + related.map(\.outcome))
        }
    }

    /// Measures shown as not having changed, which a sentence may name only
    /// to say so.
    public var steadyMeasures: Set<Metric> {
        Set(explainedChange?.steady.map(\.metric) ?? [])
    }

    public var firstDay: Day {
        switch subject {
        case .connection(let link): link.firstDay
        case .change(let explained): explained.change.beforeFirst
        }
    }

    public var lastDay: Day {
        switch subject {
        case .connection(let link): link.lastDay
        case .change(let explained): explained.change.afterLast
        }
    }

    func with(status: ThreadStatus, score: Double, followUp: ExperimentFollowUp?) -> Insight {
        Insight(
            subject: subject, supportingLink: supportingLink, related: related, significance: significance,
            experiment: experiment, followUp: followUp, status: status, score: score, trace: trace)
    }

    func with(experiment: Experiment?) -> Insight {
        Insight(
            subject: subject, supportingLink: supportingLink, related: related, significance: significance,
            experiment: experiment, followUp: followUp, status: status, score: score, trace: trace)
    }

    /// For a thread update, which keeps the numbers last shown but not the days.
    func withoutTrace() -> Insight {
        Insight(
            subject: subject, supportingLink: supportingLink, related: related, significance: significance,
            experiment: experiment, followUp: followUp, status: status, score: score, trace: [])
    }
}

/// A thread from an earlier summary, followed up (PLAN Phase 9, weekly story).
public struct ThreadUpdate: Codable, Sendable, Equatable, Identifiable {
    /// The insight as last shown, without its trace.
    public let previous: Insight
    /// The last day of the summary that showed it.
    public let shownOn: Day
    public let status: ThreadStatus
    /// The recent days looked at.
    public let recentFirst: Day
    public let recentLast: Day
    /// Change threads: the measure's median over the recent days.
    public let recentMedian: Double?
    public let recentDays: Int
    /// Connection threads: the connection now, nil when it's no longer clear.
    public let current: LinkResult?
    public let followUp: ExperimentFollowUp?
    public let trace: [TraceRow]

    public var id: String { "update.\(previous.fingerprint)" }
}

// MARK: - The bar

/// The five criteria an insight must meet to be shown (PLAN Phase 9).
public enum InsightCriterion: Int, Codable, Sendable, CaseIterable {
    /// Something a glance at a single chart wouldn't show.
    case beyondOneChart = 1
    /// Compared with the person's own baseline.
    case ownBaseline
    /// Connects two or more measures, or explains a meaningful change in one.
    case connectsOrExplains
    /// Shows its window, size, days and confidence, with the days behind them.
    case showsEvidence
    /// Says why it matters, and offers something to try only when supported.
    case whyItMatters
}

/// Checks the bar in code. Anything that fails isn't shown.
public enum InsightBar {
    public static func failures(_ insight: Insight) -> [InsightCriterion] {
        InsightCriterion.allCases.filter { !meets($0, insight) }
    }

    public static func passes(_ insight: Insight) -> Bool { failures(insight).isEmpty }

    static func meets(_ criterion: InsightCriterion, _ insight: Insight) -> Bool {
        switch (criterion, insight.subject) {
        case (.beyondOneChart, .connection(let link)):
            return link.behaviour != link.outcome
        case (.beyondOneChart, .change(let explained)):
            // Dated or measured against a line, or set beside what moved with it.
            return explained.change.kind == .turningPoint || explained.change.kind == .gradual
                || !explained.alongside.isEmpty

        case (.ownBaseline, .connection(let link)):
            let minimum = link.weekly ? WeightLinks.minimumWeeksPerGroup : LinkRules.minimumDaysPerGroup
            return link.lowDays.count >= minimum && link.highDays.count >= minimum
        case (.ownBaseline, .change(let explained)):
            return explained.change.beforeDays >= ChangeRules.minimumBaselineDays

        case (.connectsOrExplains, .connection(let link)):
            let minimum = link.weekly ? link.outcome.minimumEffect / 2 : link.outcome.minimumEffect
            return abs(link.difference) >= minimum && link.difference * link.r > 0
        case (.connectsOrExplains, .change(let explained)):
            return abs(explained.change.difference) >= explained.change.metric.minimumEffect
                && !(explained.alongside.isEmpty && explained.steady.isEmpty)

        case (.showsEvidence, _):
            return showsEvidence(insight)

        case (.whyItMatters, _):
            guard !insight.significance.isEmpty else { return false }
            guard let experiment = insight.experiment else { return true }
            let bases = [insight.link, insight.supportingLink].compactMap { $0 } + insight.related
            return bases.contains {
                $0.confidence >= .medium && $0.behaviour == experiment.behaviour && $0.outcome == experiment.outcome
            }
        }
    }

    static func showsEvidence(_ insight: Insight) -> Bool {
        guard insight.firstDay <= insight.lastDay, insight.size > 0, insight.confidence >= .medium else {
            return false
        }
        func count(_ role: TraceRow.Role, _ link: String? = nil) -> Int {
            insight.trace.count { $0.role == role && $0.link == link }
        }
        func complete(_ link: LinkResult) -> Bool {
            count(.lowOutcome, link.id) == link.lowDays.count && count(.highOutcome, link.id) == link.highDays.count
                && count(.lowBehaviour, link.id) == link.lowDays.count
                && count(.highBehaviour, link.id) == link.highDays.count
        }
        guard insight.related.allSatisfy(complete) else { return false }
        switch insight.subject {
        case .connection(let link):
            return complete(link)
        case .change(let explained):
            return count(.before) == explained.change.beforeDays && count(.after) == explained.change.afterDays
                && explained.change.beforeDays > 0 && explained.change.afterDays > 0
        }
    }
}

// MARK: - Finding and building insights

/// Everything computed for insights from one window of data.
public struct InsightAnalysis: Sendable {
    public let today: Day
    public let checks: [LinkCheck]
    public let links: [LinkResult]
    public let changes: [ExplainedChange]
    /// Every insight that passes the bar, scored as if new, before novelty.
    public let insights: [Insight]
    /// Every found connection as an insight, including those shown inside a
    /// change's thread or alongside a stronger connection (for Patterns).
    public let connections: [Insight]
    /// Candidates that failed the bar, for the evaluation (never shown).
    public let heldBack: [Insight]
    public let excluded: ExcludedDays
    let metrics: DailyMetrics
    let calendar: DayCalendar

    /// Days before today the analysis reads: the 91-day window and the 14
    /// days the rolling median looks back from its first day. Load at least
    /// this many, plus today.
    public static let historyDays = LinkRules.windowDays + LinkRules.rollingHalfWidth

    public static func build(
        _ dataset: HealthDataset,
        clock: any Clock,
        calendar: DayCalendar,
        sourcePolicy: SourcePolicy = .default
    ) -> InsightAnalysis {
        let metrics = DailyMetrics.build(dataset, calendar: calendar, sourcePolicy: sourcePolicy)
        return build(metrics: metrics, logs: dataset.logs, today: calendar.day(clock.now), calendar: calendar)
    }

    public static func build(metrics: DailyMetrics, logs: [LogEntry], today: Day, calendar: DayCalendar)
        -> InsightAnalysis
    {
        let window = LinkFinder.window(today: today, calendar: calendar)
        let excludedRange = (1...(LinkRules.windowDays + LinkRules.rollingHalfWidth)).reversed().map {
            calendar.adding(days: -$0, to: today)
        }
        let excluded = ExcludedDays.build(logs: logs, metrics: metrics, days: excludedRange, calendar: calendar)
        // One Benjamini–Hochberg correction across every connection, weight and
        // change check, so data with no relationships rarely shows anything.
        let daily = LinkFinder.drafts(metrics: metrics, excluded: excluded, today: today, calendar: calendar)
        let weekly = WeightLinks.drafts(metrics: metrics, excluded: excluded, days: daily.days)
        let candidates = ChangeFinder.candidates(
            metrics: metrics, excluded: excluded, today: today, calendar: calendar)
        let dailyCount = daily.pValues.count
        let weeklyCount = weekly.pValues.count
        let adjusted = Statistics.benjaminiHochberg(
            daily.pValues + weekly.pValues + candidates.map(\.pValue))
        let checks =
            LinkFinder.finish(daily, adjusted: Array(adjusted[..<dailyCount]))
            + WeightLinks.finish(weekly, adjusted: Array(adjusted[dailyCount..<(dailyCount + weeklyCount)]))
        let links = LinkFinder.links(checks)
        let changes = ChangeFinder.finish(
            candidates, adjusted: Array(adjusted[(dailyCount + weeklyCount)...]), metrics: metrics,
            excluded: excluded, today: today, calendar: calendar
        )
        .map {
            ChangeExplainer.explain(
                $0, metrics: metrics, excluded: excluded, checks: checks, today: today, calendar: calendar)
        }
        let builder = InsightBuilder(
            metrics: metrics, excluded: excluded, window: window, calendar: calendar, links: links)

        var insights: [Insight] = []
        var explainedLinks: Set<String> = []
        for explained in changes {
            let supporting = explained.alongside.compactMap { shift in
                links.first { $0.behaviour == shift.metric && $0.outcome == explained.change.metric }
            }
            let downstream = links.filter {
                $0.behaviour == explained.change.metric && $0.goesAlongWith == nil && !$0.weekly
            }
            explainedLinks.formUnion((supporting + downstream).map(\.id))
            insights.append(builder.insight(explained, supportingLink: supporting.first, downstream: downstream))
        }
        let connections = links.map { builder.insight($0, related: []) }
        // A connection that explains a change, or is worth watching after one,
        // is part of that thread; one that overlaps a stronger connection is
        // shown with it; the rest are grouped by behaviour, strongest first.
        let standalone = connections.filter { insight in
            insight.link.map { $0.goesAlongWith == nil && !explainedLinks.contains($0.id) } ?? false
        }.sorted(by: InsightRanking.byScore).map { $0.link! }
        var grouped: Set<String> = []
        for link in standalone where !grouped.contains(link.id) {
            let related =
                link.weekly
                ? [] : standalone.filter { $0.behaviour == link.behaviour && $0.id != link.id && !$0.weekly }
            grouped.formUnion([link.id] + related.map(\.id))
            insights.append(builder.insight(link, related: related))
        }
        return InsightAnalysis(
            today: today, checks: checks, links: links, changes: changes,
            insights: insights.filter(InsightBar.passes).sorted(by: InsightRanking.byScore),
            connections: connections.filter(InsightBar.passes),
            heldBack: insights.filter { !InsightBar.passes($0) }, excluded: excluded, metrics: metrics,
            calendar: calendar)
    }
}

/// Builds insights with their trace, why they matter and what to try.
struct InsightBuilder {
    let metrics: DailyMetrics
    let excluded: ExcludedDays
    /// The 91 complete days before today, oldest first.
    let window: [Day]
    let calendar: DayCalendar
    let links: [LinkResult]

    func value(_ metric: Metric, _ day: Day) -> Double? {
        excluded.contains(day) ? nil : metrics.value(metric, on: day)
    }

    // MARK: Connections

    func insight(_ link: LinkResult, related: [LinkResult]) -> Insight {
        let trace = (link.weekly ? weeklyTrace(link) : dailyTrace(link)) + related.flatMap(dailyTrace)
        var significance: [Significance] = []
        let high = trace.filter { $0.role == .highOutcome && $0.link == link.id }.map(\.value)
        let consistent = high.count { link.difference > 0 ? $0 > link.lowGroupMedianY : $0 < link.lowGroupMedianY }
        if !high.isEmpty, Double(consistent) >= 0.6 * Double(high.count) {
            significance.append(.consistent(days: consistent, of: high.count))
        }
        if link.stable { significance.append(.bothHalves) }
        let experiment = Self.experiment(for: link)
        let insight = Insight(
            subject: .connection(link), supportingLink: nil, related: related, significance: significance,
            experiment: experiment, followUp: nil, status: .new, score: 0, trace: trace)
        return insight.with(status: .new, score: InsightRanking.score(insight, seenBefore: false), followUp: nil)
    }

    func dailyTrace(_ link: LinkResult) -> [TraceRow] {
        var rows: [TraceRow] = []
        for (days, behaviourRole, outcomeRole) in [
            (link.lowDays, TraceRow.Role.lowBehaviour, TraceRow.Role.lowOutcome),
            (link.highDays, .highBehaviour, .highOutcome),
        ] {
            for day in days {
                let outcomeDay = calendar.adding(days: link.lag, to: day)
                guard let x = metrics.value(link.behaviour, on: day),
                    let y = metrics.value(link.outcome, on: outcomeDay)
                else { continue }
                rows.append(TraceRow(role: behaviourRole, metric: link.behaviour, day: day, value: x, link: link.id))
                rows.append(TraceRow(role: outcomeRole, metric: link.outcome, day: outcomeDay, value: y, link: link.id))
            }
        }
        return rows
    }

    /// One group row per week (its middle day, the behaviour's weekly mean
    /// and the change in weekly median weight), plus every daily value used.
    func weeklyTrace(_ link: LinkResult) -> [TraceRow] {
        var rows: [TraceRow] = []
        var dailyBehaviour: Set<Day> = []
        var dailyWeight: Set<Day> = []
        let block = LinkRules.blockDays
        for (days, behaviourRole, outcomeRole) in [
            (link.lowDays, TraceRow.Role.lowBehaviour, TraceRow.Role.lowOutcome),
            (link.highDays, .highBehaviour, .highOutcome),
        ] {
            for middle in days {
                guard let position = window.firstIndex(of: middle) else { continue }
                let week = (position - block / 2) / block
                let span = window[position..<min(position + block, window.count)]
                let behaviourDays = span.filter { value(link.behaviour, $0) != nil }
                let thisWeek = window[(week * block)..<min(week * block + block, window.count)]
                    .filter { value(.weight, $0) != nil }
                let nextWeek = window[((week + 1) * block)..<min((week + 2) * block, window.count)]
                    .filter { value(.weight, $0) != nil }
                guard let mean = Statistics.mean(behaviourDays.map { value(link.behaviour, $0)! }),
                    let start = Statistics.median(thisWeek.map { value(.weight, $0)! }),
                    let end = Statistics.median(nextWeek.map { value(.weight, $0)! })
                else { continue }
                rows.append(
                    TraceRow(role: behaviourRole, metric: link.behaviour, day: middle, value: mean, link: link.id))
                rows.append(
                    TraceRow(role: outcomeRole, metric: .weight, day: middle, value: end - start, link: link.id))
                dailyBehaviour.formUnion(behaviourDays)
                dailyWeight.formUnion(thisWeek)
                dailyWeight.formUnion(nextWeek)
            }
        }
        rows += dailyBehaviour.sorted().map {
            TraceRow(
                role: .weekBehaviour, metric: link.behaviour, day: $0, value: value(link.behaviour, $0)!, link: link.id)
        }
        rows += dailyWeight.sorted().map {
            TraceRow(role: .weekOutcome, metric: .weight, day: $0, value: value(.weight, $0)!, link: link.id)
        }
        return rows
    }

    /// The fixed experiment for a connection, when the behaviour has one and
    /// the side to try is the one that goes with the outcome's favourable
    /// direction (used only to choose; never shown as better or worse).
    static func experiment(for link: LinkResult) -> Experiment? {
        guard !link.weekly, link.goesAlongWith == nil, link.confidence >= .medium,
            let outcomeUp = favourableUp(link.outcome)
        else { return nil }
        let more = (link.difference > 0) == outcomeUp
        let less = { (kind: Experiment.Kind) -> Experiment in
            let threshold =
                link.split == .noneVersusSome
                ? 0 : ChangeExplainer.friendly(link.lowGroupMaxX, link.behaviour, roundUp: true)
            return Experiment(
                kind: kind, behaviour: link.behaviour, outcome: link.outcome, threshold: threshold, atOrBelow: true,
                lag: link.lag)
        }
        let atLeast = { (kind: Experiment.Kind, minimum: Double) -> Experiment in
            let threshold = max(ChangeExplainer.friendly(link.highGroupMinX, link.behaviour, roundUp: false), minimum)
            return Experiment(
                kind: kind, behaviour: link.behaviour, outcome: link.outcome, threshold: threshold, atOrBelow: false,
                lag: link.lag)
        }
        switch (link.behaviour, more) {
        case (.bedtime, false): return less(.earlierBedtime)
        case (.bedtimeChange, false):
            let experiment = less(.steadierBedtime)
            return experiment.threshold >= 15 * 60 ? experiment : nil
        case (.sleepDuration, true): return atLeast(.moreSleep, 15 * 60)
        case (.alcohol, false): return less(.alcoholFreeDays)
        case (.caffeine, false): return less(.lessCaffeine)
        case (.steps, true): return atLeast(.moreSteps, 500)
        case (.exerciseMinutes, true): return atLeast(.moreExercise, 5)
        case (.mindfulMinutes, true): return atLeast(.moreMindfulMinutes, 5)
        default: return nil
        }
    }

    /// The direction used to choose an experiment's side.
    static func favourableUp(_ outcome: Metric) -> Bool? {
        switch outcome {
        case .heartRateVariability, .sleepDuration, .mood, .energyLevel: true
        case .restingHeartRate, .stressLevel: false
        default: nil
        }
    }

    // MARK: Changes

    func insight(_ explained: ExplainedChange, supportingLink: LinkResult?, downstream: [LinkResult]) -> Insight {
        let change = explained.change
        var trace: [TraceRow] = window.compactMap { day in
            value(change.metric, day).map { TraceRow(role: .series, metric: change.metric, day: day, value: $0) }
        }
        let beforeDays = ChangeExplainer.days(from: change.beforeFirst, to: change.beforeLast, calendar: calendar)
        let afterDays = ChangeExplainer.days(from: change.afterFirst, to: change.afterLast, calendar: calendar)
        for (days, role) in [(beforeDays, TraceRow.Role.before), (afterDays, .after)] {
            trace += days.compactMap { day in
                value(change.metric, day).map { TraceRow(role: role, metric: change.metric, day: day, value: $0) }
            }
        }
        for shift in explained.alongside + explained.steady {
            for (days, role) in [(beforeDays, TraceRow.Role.behaviourBefore), (afterDays, .behaviourAfter)] {
                trace += days.compactMap { day in
                    value(shift.metric, day).map { TraceRow(role: role, metric: shift.metric, day: day, value: $0) }
                }
            }
        }
        if let count = explained.conditional {
            for (days, behaviourRole, outcomeRole) in [
                (count.metDays, TraceRow.Role.conditionMetBehaviour, TraceRow.Role.conditionMetOutcome),
                (count.otherDays, .conditionOtherBehaviour, .conditionOtherOutcome),
            ] {
                for day in days {
                    let outcomeDay = calendar.adding(days: count.lag, to: day)
                    guard let x = value(count.behaviour, day), let y = value(change.metric, outcomeDay) else {
                        continue
                    }
                    trace.append(TraceRow(role: behaviourRole, metric: count.behaviour, day: day, value: x))
                    trace.append(TraceRow(role: outcomeRole, metric: change.metric, day: outcomeDay, value: y))
                }
            }
        }

        var significance: [Significance] = []
        if change.afterDays > 0, 2 * change.daysBeyondUsual >= change.afterDays {
            significance.append(.beyondUsual(days: change.daysBeyondUsual, of: change.afterDays))
        }
        if let lowest = Self.extremeWeek(trace.filter { $0.role == .series }, window: window, up: change.isUp) {
            significance.append(.extremeWeek(lowest: lowest, windowDays: window.count))
        }
        switch change.kind {
        case .gradual: significance.append(.lasting(days: window.count))
        case .turningPoint, .recentMonth:
            if afterDays.count >= 14 { significance.append(.lasting(days: afterDays.count)) }
        case .recentWeek: break
        }

        trace += downstream.flatMap(dailyTrace)
        let experiment =
            supportingLink.flatMap(Self.experiment(for:)) ?? downstream.lazy.compactMap(Self.experiment(for:)).first
        let insight = Insight(
            subject: .change(explained), supportingLink: supportingLink, related: downstream,
            significance: significance, experiment: experiment, followUp: nil, status: .new, score: 0, trace: trace)
        return insight.with(status: .new, score: InsightRanking.score(insight, seenBefore: false), followUp: nil)
    }

    /// True (lowest) or false (highest) when the 7 days ending on the
    /// window's last day had the most extreme median of any 7 days in a row
    /// in the window, on the side of the change. Each 7 days need 4 values.
    static func extremeWeek(_ series: [TraceRow], window: [Day], up: Bool) -> Bool? {
        let byDay = Dictionary(series.map { ($0.day, $0.value) }, uniquingKeysWith: { first, _ in first })
        var medians: [Double] = []
        for end in 6..<window.count {
            let values = window[(end - 6)...end].compactMap { byDay[$0] }
            if values.count >= 4 { medians.append(Statistics.median(values)!) } else { medians.append(.nan) }
        }
        guard let last = medians.last, !last.isNaN, medians.count > 7 else { return nil }
        let others = medians.dropLast().filter { !$0.isNaN }
        guard !others.isEmpty else { return nil }
        if up { return others.allSatisfy { $0 < last } ? false : nil }
        return others.allSatisfy { $0 > last } ? true : nil
    }
}

// MARK: - Ranking and memory

public enum InsightRanking {
    /// 0.4 × surprise + 0.4 × size and confidence + 0.2 × whether the person
    /// can act on it (PLAN Phase 9).
    public static func score(_ insight: Insight, seenBefore: Bool) -> Double {
        let surprise = seenBefore ? 0.5 : 1
        let relative = min(1, insight.size / (3 * insight.outcome.minimumEffect))
        let meaning = 0.5 * relative + 0.5 * (insight.confidence == .high ? 1 : 0.6)
        let actionable: Double =
            insight.experiment != nil ? 1 : (insight.explainedChange?.alongside.isEmpty == false ? 0.5 : 0)
        return 0.4 * surprise + 0.4 * meaning + 0.2 * actionable
    }

    static func byScore(_ lhs: Insight, _ rhs: Insight) -> Bool {
        lhs.score != rhs.score ? lhs.score > rhs.score : lhs.fingerprint < rhs.fingerprint
    }

    /// An insight shown before repeats only when its direction or confidence
    /// changed, or its size moved by at least 25%.
    public static func changedEnough(_ insight: Insight, since previous: Insight) -> Bool {
        if insight.direction != previous.direction || insight.confidence != previous.confidence { return true }
        guard previous.size > 0 else { return true }
        return abs(insight.size - previous.size) / previous.size >= 0.25
    }
}

/// What earlier summaries showed, read back from saved reports (no new table).
public struct InsightHistory: Sendable {
    public struct Entry: Sendable {
        public let kind: ReportKind
        /// The report's last day.
        public let day: Day
        public let insight: Insight
    }

    /// Oldest first.
    public let entries: [Entry]
    let reports: [(kind: ReportKind, day: Day, findings: [Finding])]
    /// The most recent weekly summary's last day and what it showed.
    public let lastWeekly: (day: Day, insights: [Insight], updates: [ThreadUpdate])?

    public static let empty = InsightHistory(reports: [])

    /// `reports` in any order: each report's kind, last day and findings.
    public init(reports: [(kind: ReportKind, day: Day, findings: [Finding])]) {
        let sorted = reports.sorted { $0.day < $1.day }
        self.reports = sorted
        var entries: [Entry] = []
        for report in sorted {
            for finding in report.findings {
                if case .insight(let insight) = finding.detail {
                    entries.append(Entry(kind: report.kind, day: report.day, insight: insight))
                }
            }
        }
        self.entries = entries
        if let weekly = sorted.last(where: { $0.kind == .weekly }) {
            lastWeekly = (
                weekly.day,
                weekly.findings.compactMap {
                    if case .insight(let insight) = $0.detail { return insight }
                    return nil
                },
                weekly.findings.compactMap {
                    if case .threadUpdate(let update) = $0.detail { return update }
                    return nil
                }
            )
        } else {
            lastWeekly = nil
        }
    }

    /// The most recent time this fingerprint was shown in one of `kinds`.
    public func lastShown(_ fingerprint: String, in kinds: Set<ReportKind> = Set(ReportKind.allCases)) -> Entry? {
        entries.last { $0.insight.fingerprint == fingerprint && kinds.contains($0.kind) }
    }

    public func seen(_ fingerprint: String) -> Bool { lastShown(fingerprint) != nil }

    /// Without reports of `kind` that ended on `day`: making a summary again
    /// replaces the one made earlier for the same days.
    public func excluding(_ kind: ReportKind, endingOn day: Day) -> InsightHistory {
        InsightHistory(reports: reports.filter { !($0.kind == kind && $0.day == day) })
    }
}
