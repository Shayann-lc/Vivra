import Foundation
import VivraModel

/// What a connection compares on the behaviour side: a metric's own values
/// (a correlation) or a day-level condition (a group difference).
public enum ConnectionBehaviour: Sendable, Hashable {
    case metric(Metric)
    case condition(Condition)

    /// The metric the behaviour is measured with.
    public var metric: Metric {
        switch self {
        case .metric(let metric): metric
        case .condition(.shorterSleep): .sleepDuration
        case .condition(.workoutDay): .workoutMinutes
        }
    }
}

/// Where a check ended up. Only `found` carries numbers about the outcome;
/// the others say why there's nothing to show, so noise is never presented
/// as a near-finding.
public enum ConnectionStatus: Sendable, Equatable {
    /// Passed every gate. The finding is the one reports and Patterns use.
    case found(Finding)
    /// Tested on `days` paired days; not clear enough to show.
    case noClearPattern(days: Int)
    /// Enough days, but the behaviour barely varied, so there were no two
    /// groups to compare.
    case notEnoughVariety(days: Int)
    /// Fewer paired days than the test needs.
    case needsMoreDays(have: Int, need: Int)
    /// The metric has no data in the window.
    case notRecorded(Metric)

    public var finding: Finding? {
        if case .found(let finding) = self { return finding }
        return nil
    }
}

/// Which of a connection's two groups a day falls in. `less` is the day with
/// less or none of the behaviour; `more` is the day with more or some.
public enum ConnectionSide: String, Sendable, Equatable {
    case less
    case more
}

/// Every daily connection Vivra checks, found or not, for the Connections
/// screen (PLAN Phase 9). Built from the same checks and the same correction
/// as summaries and Patterns, so a found row is exactly the connection they
/// show. Weight, compared week by week, is left to summaries and Patterns.
public struct ConnectionBoard: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        /// The check's ID (`LinkCatalog.Pair.id`).
        public let id: String
        public let behaviour: ConnectionBehaviour
        public let outcome: Metric
        /// Days from the behaviour's day to the outcome's day: the delay a
        /// found row was found at, otherwise the first delay tried.
        public let lag: Int
        /// Every delay the check tried.
        public let lags: ClosedRange<Int>
        public let status: ConnectionStatus
        /// The behaviour's most recent complete value and the group it falls
        /// in. Found rows only; nil when it falls between the groups.
        public let latest: Latest?
        /// The difference between the two groups relative to the outcome's
        /// usual range. For ordering only; never shown.
        public let sortKey: Double
        /// The days behind a found row.
        public let days: ConnectionDays?

        public var comparison: Comparison? { link.map(Comparison.init) }

        /// The found connection: the one summaries and Patterns show.
        public var link: LinkResult? {
            guard case .insight(let insight) = status.finding?.detail else { return nil }
            return insight.link
        }
    }

    public struct Latest: Sendable, Equatable {
        /// 0: today (last night, for sleep). 1: yesterday.
        public let daysAgo: Int
        public let value: Double
        public let side: ConnectionSide
    }

    /// The two groups of a found row, as less/none against more/some.
    public struct Comparison: Sendable, Equatable {
        public let lessMedian: Double
        public let lessDays: Int
        public let moreMedian: Double
        public let moreDays: Int
        public let confidence: Confidence

        init(_ link: LinkResult) {
            lessMedian = link.lowGroupMedianY
            lessDays = link.lowDays.count
            moreMedian = link.highGroupMedianY
            moreDays = link.highDays.count
            confidence = link.confidence
        }
    }

    /// An outcome's values over the window.
    public struct Usual: Sendable, Equatable {
        public let median: Double
        /// 10th and 90th percentiles: the shaded usual range.
        public let low: Double
        public let high: Double
        /// 5th and 95th percentiles: the axis, so small differences look small.
        public let axisLow: Double
        public let axisHigh: Double
        public let days: Int
    }

    /// In a fixed order: outcomes as in `outcomeOrder`; within one, found
    /// rows by confidence then size of difference, then the rest.
    public let rows: [Row]
    /// For outcomes with at least `minimumUsualDays` days in the window.
    public let usual: [Metric: Usual]
    public let windowDays: Int

    public static let outcomeOrder: [Metric] = [
        .sleepDuration, .restingHeartRate, .heartRateVariability, .mood, .energyLevel, .stressLevel,
    ]
    /// The order of the "by habit" view: every behaviour Vivra checks.
    public static let behaviourOrder: [Metric] = [
        .sleepDuration, .bedtime, .bedtimeChange, .alcohol, .caffeine, .steps, .exerciseMinutes, .trainingLoad,
        .mindfulMinutes, .dietaryEnergy, .protein, .carbohydrates,
    ]
    static let minimumUsualDays = 7

    public var found: [Row] { rows.filter { $0.status.finding != nil } }

    /// The found row with the most confidence, then the biggest difference.
    public var strongest: Row? {
        found.min { lhs, rhs in
            let l = lhs.comparison?.confidence ?? .low
            let r = rhs.comparison?.confidence ?? .low
            if l != r { return l > r }
            if lhs.sortKey != rhs.sortKey { return lhs.sortKey > rhs.sortKey }
            return lhs.id < rhs.id
        }
    }

    public func rows(outcome: Metric) -> [Row] { rows.filter { $0.outcome == outcome } }

    public func rows(behaviour metric: Metric) -> [Row] {
        rows.filter { $0.behaviour.metric == metric }
            .sorted { lhs, rhs in
                let l = Self.outcomeOrder.firstIndex(of: lhs.outcome) ?? .max
                let r = Self.outcomeOrder.firstIndex(of: rhs.outcome) ?? .max
                return l != r ? l < r : lhs.id < rhs.id
            }
    }

    public func row(id: String) -> Row? { rows.first { $0.id == id } }

    /// The row showing `finding`, when it's a found connection.
    public func row(for finding: Finding) -> Row? { rows.first { $0.status.finding == finding } }

    public static func build(
        _ dataset: HealthDataset,
        clock: any Clock,
        calendar: DayCalendar,
        sourcePolicy: SourcePolicy = .default
    ) -> ConnectionBoard {
        build(InsightAnalysis.build(dataset, clock: clock, calendar: calendar, sourcePolicy: sourcePolicy))
    }

    public static func build(_ analysis: InsightAnalysis) -> ConnectionBoard {
        let metrics = analysis.metrics
        let calendar = analysis.calendar
        let today = analysis.today
        let window = LinkFinder.window(today: today, calendar: calendar)

        var usual: [Metric: Usual] = [:]
        for outcome in outcomeOrder {
            let values = window.filter { !analysis.excluded.contains($0) }
                .compactMap { metrics.value(outcome, on: $0) }.sorted()
            guard values.count >= minimumUsualDays else { continue }
            usual[outcome] = Usual(
                median: Statistics.median(values)!,
                low: Statistics.percentile(values, 0.1),
                high: Statistics.percentile(values, 0.9),
                axisLow: Statistics.percentile(values, 0.05),
                axisHigh: Statistics.percentile(values, 0.95),
                days: values.count
            )
        }

        // A found connection is shown as found when it clears the bar, as in
        // Patterns; the weekly weight checks aren't rows here.
        let daily = Set(LinkCatalog.pairs)
        var shown: [String: Insight] = [:]
        for insight in analysis.connections {
            if let link = insight.link, shown[link.id] == nil { shown[link.id] = insight }
        }
        let rows = analysis.checks.filter { daily.contains($0.pair) }.map { check -> Row in
            let status: ConnectionStatus
            var link: LinkResult?
            switch check.status {
            case .found(let result):
                if let insight = shown[result.id] {
                    status = .found(Finding(id: insight.id, detail: .insight(insight)))
                    link = result
                } else {
                    status = .noClearPattern(days: result.pairedDays)
                }
            case .noClearLink(let days): status = .noClearPattern(days: days)
            case .notEnoughVariety(let days): status = .notEnoughVariety(days: days)
            case .needsMoreDays(let have, let need): status = .needsMoreDays(have: have, need: need)
            case .notRecorded(let metric): status = .notRecorded(metric)
            }
            return Row(
                id: check.pair.id,
                behaviour: .metric(check.pair.behaviour),
                outcome: check.pair.outcome,
                lag: link?.lag ?? check.pair.lags.lowerBound,
                lags: check.pair.lags,
                status: status,
                latest: link.flatMap { latest(for: $0, metrics: metrics, today: today, calendar: calendar) },
                sortKey: link.map { sortKey(Comparison($0), usual: usual[check.pair.outcome]) } ?? 0,
                days: link.map {
                    ConnectionDays($0, metrics: metrics, window: window, today: today, calendar: calendar)
                }
            )
        }
        return ConnectionBoard(rows: ordered(rows), usual: usual, windowDays: LinkRules.windowDays)
    }

    static func sortKey(_ comparison: Comparison, usual: Usual?) -> Double {
        let difference = abs(comparison.moreMedian - comparison.lessMedian)
        guard let usual, usual.high > usual.low else { return difference }
        return difference / (usual.high - usual.low)
    }

    private static func ordered(_ rows: [Row]) -> [Row] {
        func rank(_ status: ConnectionStatus) -> Int {
            switch status {
            case .found: 0
            case .noClearPattern: 1
            case .notEnoughVariety: 2
            case .needsMoreDays: 3
            case .notRecorded: 4
            }
        }
        return rows.sorted { lhs, rhs in
            let l = outcomeOrder.firstIndex(of: lhs.outcome) ?? .max
            let r = outcomeOrder.firstIndex(of: rhs.outcome) ?? .max
            if l != r { return l < r }
            if rank(lhs.status) != rank(rhs.status) { return rank(lhs.status) < rank(rhs.status) }
            let lc = lhs.comparison?.confidence ?? .low
            let rc = rhs.comparison?.confidence ?? .low
            if lc != rc { return lc > rc }
            if lhs.sortKey != rhs.sortKey { return lhs.sortKey > rhs.sortKey }
            return lhs.id < rhs.id
        }
    }

    /// The behaviour's most recent complete value, on the day whose outcome
    /// is the latest: today minus the delay. A daily total that's still
    /// adding up (steps today) isn't complete, so yesterday's is used instead.
    static func latest(for link: LinkResult, metrics: DailyMetrics, today: Day, calendar: DayCalendar) -> Latest? {
        let daysAgo = link.lag == 0 && link.behaviour.addsUpThroughTheDay ? 1 : link.lag
        guard let value = metrics.value(link.behaviour, on: calendar.adding(days: -daysAgo, to: today)) else {
            return nil
        }
        if value <= link.lowGroupMaxX { return Latest(daysAgo: daysAgo, value: value, side: .less) }
        if value >= link.highGroupMinX { return Latest(daysAgo: daysAgo, value: value, side: .more) }
        return nil
    }
}

/// The days behind one found connection: every day in its two groups with
/// the outcome `lag` days later, and the last 28 days of both measures lined
/// up by the delay.
public struct ConnectionDays: Sendable, Equatable {
    public enum Group: String, Sendable, Equatable {
        case less
        /// Between the two groups; not part of the comparison.
        case between
        case more
    }

    public struct Pair: Sendable, Equatable, Identifiable {
        public let behaviourDay: Day
        public let outcomeDay: Day
        public let behaviour: Double
        public let outcome: Double
        public let group: Group
        public var id: Day { behaviourDay }
    }

    /// One behaviour day in the timeline, with the outcome `lag` days later
    /// shown on the same row.
    public struct TimelineDay: Sendable, Equatable, Identifiable {
        public let day: Day
        public let behaviour: Double?
        public let outcome: Double?
        public let group: Group?
        public var id: Day { day }
    }

    /// Oldest first.
    public let pairs: [Pair]
    /// The last `timelineDays` behaviour days of the window, oldest first.
    public let timeline: [TimelineDay]

    public static let timelineDays = 28

    public func pairs(in group: Group) -> [Pair] { pairs.filter { $0.group == group } }

    /// The link's own groups, so the days add up to its numbers exactly.
    init(_ link: LinkResult, metrics: DailyMetrics, window: [Day], today: Day, calendar: DayCalendar) {
        var pairs: [Pair] = []
        for (days, group) in [(link.lowDays, Group.less), (link.highDays, .more)] {
            for day in days {
                let outcomeDay = calendar.adding(days: link.lag, to: day)
                guard let x = metrics.value(link.behaviour, on: day),
                    let y = metrics.value(link.outcome, on: outcomeDay)
                else { continue }
                pairs.append(Pair(behaviourDay: day, outcomeDay: outcomeDay, behaviour: x, outcome: y, group: group))
            }
        }
        self.pairs = pairs.sorted { $0.behaviourDay < $1.behaviourDay }
        let byDay = Dictionary(uniqueKeysWithValues: self.pairs.map { ($0.behaviourDay, $0) })
        timeline = window.suffix(Self.timelineDays).map { day in
            if let pair = byDay[day] {
                return TimelineDay(day: day, behaviour: pair.behaviour, outcome: pair.outcome, group: pair.group)
            }
            let outcomeDay = calendar.adding(days: link.lag, to: day)
            return TimelineDay(
                day: day,
                behaviour: metrics.value(link.behaviour, on: day),
                outcome: outcomeDay < today ? metrics.value(link.outcome, on: outcomeDay) : nil,
                group: nil
            )
        }
    }
}

extension ConnectionBoard.Row {
    /// False when the habit or the outcome has no data in the window.
    public var isRecorded: Bool {
        if case .notRecorded = status { return false }
        return true
    }
}

extension ConnectionBoard {
    /// The habits and outcomes with no data among `rows`, each once:
    /// outcomes first, then habits, in screen order. The list shows them as
    /// one line instead of a row each.
    public static func notRecorded(_ rows: [Row]) -> [Metric] {
        var missing: Set<Metric> = []
        for row in rows {
            if case .notRecorded(let metric) = row.status { missing.insert(metric) }
        }
        let order = outcomeOrder + behaviourOrder.filter { !outcomeOrder.contains($0) }
        return order.filter(missing.contains)
    }
}
