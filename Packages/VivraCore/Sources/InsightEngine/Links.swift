import Foundation
import VivraModel

/// Thresholds for connections (PLAN Phase 9). Kept together so they're easy
/// to review.
public enum LinkRules {
    /// Days of behaviour looked at: 13 whole weeks, so moving 7-day blocks
    /// around keeps every day on its weekday.
    public static let windowDays = 91
    public static let maximumLag = 7
    /// Pairs needed at a lag for it to count.
    public static let minimumPairedDays = 28
    /// Rank correlations weaker than this aren't shown.
    public static let minimumR = 0.25
    /// Benjamini–Hochberg false discovery rate across every check.
    public static let falseDiscoveryRate = 0.05
    /// Each group in the concrete comparison needs this many days.
    public static let minimumDaysPerGroup = 7
    /// Each half of the window needs this many pairs to judge stability.
    public static let minimumHalfDays = 14
    /// Values are compared with the median of the days this far either side.
    public static let rollingHalfWidth = 14
    static let minimumRollingValues = 7
    /// A weekday needs this many values for its own typical deviation.
    static let minimumWeekdayValues = 3
    static let blockDays = 7
    /// Shuffles: a first batch, then more only for checks that might pass.
    static let firstPermutations = 199
    static let maximumPermutations = 4_999
    static let stopAfterExceedances = 20
    static let seed: UInt64 = 0x11_4E5_F00D
}

/// When a measure is known: overnight measures by the morning of their day,
/// daytime ones by the evening.
enum MeasureTiming {
    case night
    case day

    init(_ metric: Metric) {
        switch metric {
        case .sleepDuration, .bedtime, .wakeTime, .bedtimeChange, .heartRateVariability, .restingHeartRate,
            .respiratoryRate, .wristTemperature, .bloodOxygen, .weight, .bodyFat:
            self = .night
        default:
            self = .day
        }
    }
}

/// The behaviour → outcome pairs Vivra checks: every behaviour against every
/// outcome, at the lags that keep the behaviour before the outcome.
public enum LinkCatalog {
    public struct Pair: Sendable, Hashable {
        public let behaviour: Metric
        public let outcome: Metric
        public let lags: ClosedRange<Int>

        public var id: String { "link.\(behaviour.rawValue).\(outcome.rawValue)" }
    }

    public static let behaviours: [Metric] = [
        .sleepDuration, .bedtime, .bedtimeChange, .trainingLoad, .steps, .exerciseMinutes, .dietaryEnergy, .protein,
        .carbohydrates, .alcohol, .caffeine, .mindfulMinutes,
    ]
    public static let outcomes: [Metric] = [
        .heartRateVariability, .restingHeartRate, .sleepDuration, .mood, .energyLevel, .stressLevel,
    ]

    public static let pairs: [Pair] = behaviours.flatMap { behaviour in
        outcomes.compactMap { outcome in
            guard behaviour != outcome else { return nil }
            // A daytime behaviour can only go with the next night or later;
            // bedtime and the same night's sleep are tied by definition.
            let daytimeBeforeNight = MeasureTiming(behaviour) == .day && MeasureTiming(outcome) == .night
            let sameNight = [.bedtime, .bedtimeChange].contains(behaviour) && outcome == .sleepDuration
            let first = daytimeBeforeNight || sameNight ? 1 : 0
            return Pair(behaviour: behaviour, outcome: outcome, lags: first...LinkRules.maximumLag)
        }
    }

    /// Every check, including the weekly weight ones.
    public static var allPairs: [Pair] { pairs + WeightLinks.pairs }

    public static func pair(id: String) -> Pair? { allPairs.first { $0.id == id } }
}

/// A connection that passed every gate: the outcome tends to be different
/// `lag` days after days with more of the behaviour. An association, never a
/// cause.
public struct LinkResult: Codable, Sendable, Equatable {
    public let behaviour: Metric
    public let outcome: Metric
    /// Days from the behaviour's day to the outcome's day.
    public let lag: Int
    /// Rank correlation after allowing for weekday and recent level.
    public let r: Double
    public let pairedDays: Int
    /// From shuffling the behaviour in whole weeks, across every lag tried.
    public let pValue: Double
    public let adjustedPValue: Double
    public let confidence: Confidence
    public let split: Correlation.Split
    public let lowGroupMaxX: Double
    public let highGroupMinX: Double
    public let lowGroupMedianY: Double
    public let highGroupMedianY: Double
    /// Behaviour days in each group; the outcome is `lag` days later.
    public let lowDays: [Day]
    public let highDays: [Day]
    /// The high group's median outcome minus the low group's, after
    /// allowing for weekday and recent level.
    public let adjustedDifference: Double
    /// True when the link had the same direction in both halves of the window.
    public let stable: Bool
    public let firstDay: Day
    public let lastDay: Day
    /// Days left out of the check (`ExcludedDays`) in the window.
    public let excludedDays: Int
    /// Set when this link mostly overlaps a stronger one with the same
    /// outcome: the behaviours tended to happen on the same days.
    public let goesAlongWith: Metric?
    /// Weaker links this one overlaps (the reverse of `goesAlongWith`).
    public let overlapping: [Metric]
    /// Week by week (weight): the behaviour's mean over a week against the
    /// change in weight over that same week. `pairedDays` then counts weeks,
    /// the group days are each week's first day, and the medians are weekly
    /// changes.
    public var weekly: Bool { outcome == .weight }

    public var difference: Double { highGroupMedianY - lowGroupMedianY }
    public var id: String { "link.\(behaviour.rawValue).\(outcome.rawValue)" }

    func with(goesAlongWith: Metric?, overlapping: [Metric]) -> LinkResult {
        LinkResult(
            behaviour: behaviour, outcome: outcome, lag: lag, r: r, pairedDays: pairedDays, pValue: pValue,
            adjustedPValue: adjustedPValue, confidence: confidence, split: split, lowGroupMaxX: lowGroupMaxX,
            highGroupMinX: highGroupMinX, lowGroupMedianY: lowGroupMedianY, highGroupMedianY: highGroupMedianY,
            lowDays: lowDays, highDays: highDays, adjustedDifference: adjustedDifference, stable: stable,
            firstDay: firstDay, lastDay: lastDay, excludedDays: excludedDays, goesAlongWith: goesAlongWith,
            overlapping: overlapping)
    }
}

/// Where a check ended up. Only `found` carries numbers about the outcome.
public enum LinkStatus: Sendable, Equatable {
    case found(LinkResult)
    case noClearLink(days: Int)
    case notEnoughVariety(days: Int)
    case needsMoreDays(have: Int, need: Int)
    case notRecorded(Metric)

    public var result: LinkResult? {
        if case .found(let result) = self { return result }
        return nil
    }
}

public struct LinkCheck: Sendable, Equatable {
    public let pair: LinkCatalog.Pair
    public let status: LinkStatus
}

/// One measure over the analysis days: raw values and values adjusted for
/// the person's weekday pattern and recent level, as ranks.
struct AdjustedSeries {
    let raw: [Double?]
    let adjusted: [Double?]
    /// Ranks of `adjusted` (1-based, ties averaged), NaN where missing.
    let ranks: [Double]

    /// `days` oldest first. Left-out days are missing. The rolling median
    /// also looks at up to `rollingHalfWidth` days before the first day.
    init(_ metric: Metric, days: [Day], metrics: DailyMetrics, excluded: ExcludedDays, calendar: DayCalendar) {
        let margin = LinkRules.rollingHalfWidth
        let extended = (1...margin).reversed().map { calendar.adding(days: -$0, to: days[0]) } + days
        let values = extended.map { excluded.contains($0) ? nil : metrics.value(metric, on: $0) }
        var deviations: [Double?] = []
        for index in margin..<extended.count {
            guard let value = values[index] else {
                deviations.append(nil)
                continue
            }
            let around = values[max(0, index - margin)...min(values.count - 1, index + margin)].compactMap { $0 }
            guard around.count >= LinkRules.minimumRollingValues, let median = Statistics.median(around) else {
                deviations.append(nil)
                continue
            }
            deviations.append(value - median)
        }
        var byWeekday: [Int: [Double]] = [:]
        let weekdays = days.map { calendar.calendar.component(.weekday, from: calendar.start(of: $0)) }
        for (deviation, weekday) in zip(deviations, weekdays) {
            if let deviation { byWeekday[weekday, default: []].append(deviation) }
        }
        let weekdayEffect = byWeekday.mapValues { values in
            values.count >= LinkRules.minimumWeekdayValues ? Statistics.median(values)! : 0
        }
        let adjusted = zip(deviations, weekdays).map { deviation, weekday in
            deviation.map { $0 - (weekdayEffect[weekday] ?? 0) }
        }
        self.adjusted = adjusted
        raw = Array(values[margin...])
        let present = adjusted.indices.filter { adjusted[$0] != nil }
        let presentRanks = Statistics.ranks(present.map { adjusted[$0]! })
        var ranks = [Double](repeating: .nan, count: adjusted.count)
        for (index, rank) in zip(present, presentRanks) { ranks[index] = rank }
        self.ranks = ranks
    }

    var hasData: Bool { raw.contains { $0 != nil } }
}

/// Adjusted series, built once per measure and shared by every check.
final class SeriesCache {
    let days: [Day]
    private let metrics: DailyMetrics
    private let excluded: ExcludedDays
    private let calendar: DayCalendar
    private var built: [Metric: AdjustedSeries] = [:]

    init(days: [Day], metrics: DailyMetrics, excluded: ExcludedDays, calendar: DayCalendar) {
        self.days = days
        self.metrics = metrics
        self.excluded = excluded
        self.calendar = calendar
    }

    func series(_ metric: Metric) -> AdjustedSeries {
        if let cached = built[metric] { return cached }
        let series = AdjustedSeries(metric, days: days, metrics: metrics, excluded: excluded, calendar: calendar)
        built[metric] = series
        return series
    }
}

/// Every daily pair's strongest lag and p-value, before the correction for
/// multiple checks.
struct LinkDrafts {
    enum Draft {
        case candidate(lag: Int, r: Double, pairs: Int, pValue: Double)
        case dropped(LinkStatus)
    }

    let pairs: [LinkCatalog.Pair]
    let drafts: [Draft]
    let cache: SeriesCache
    let excludedCount: Int

    var days: [Day] { cache.days }

    /// The p-values to correct, in draft order.
    var pValues: [Double] {
        drafts.compactMap {
            if case .candidate(_, _, _, let p) = $0 { return p }
            return nil
        }
    }
}

/// Finds connections: every catalogue pair at every allowed lag
/// (PLAN Phase 9). `InsightAnalysis` corrects their p-values together with
/// the weight and change checks; `checks` corrects daily and weekly checks
/// on their own.
public enum LinkFinder {
    public static func checks(
        metrics: DailyMetrics,
        excluded: ExcludedDays,
        today: Day,
        calendar: DayCalendar,
        pairs: [LinkCatalog.Pair] = LinkCatalog.pairs
    ) -> [LinkCheck] {
        let daily = drafts(metrics: metrics, excluded: excluded, today: today, calendar: calendar, pairs: pairs)
        let weekly = WeightLinks.drafts(metrics: metrics, excluded: excluded, days: daily.days)
        return finish(daily, adjusted: Statistics.benjaminiHochberg(daily.pValues))
            + WeightLinks.finish(weekly, adjusted: Statistics.benjaminiHochberg(weekly.pValues))
    }

    static func drafts(
        metrics: DailyMetrics,
        excluded: ExcludedDays,
        today: Day,
        calendar: DayCalendar,
        pairs: [LinkCatalog.Pair] = LinkCatalog.pairs
    ) -> LinkDrafts {
        let days = window(today: today, calendar: calendar)
        let cache = SeriesCache(days: days, metrics: metrics, excluded: excluded, calendar: calendar)
        let drafts: [LinkDrafts.Draft] = pairs.map { pair in
            let behaviour = cache.series(pair.behaviour)
            let outcome = cache.series(pair.outcome)
            guard behaviour.hasData else { return .dropped(.notRecorded(pair.behaviour)) }
            guard outcome.hasData else { return .dropped(.notRecorded(pair.outcome)) }
            let test = LinkTest(behaviour: behaviour.ranks, outcome: outcome.ranks, lags: pair.lags)
            guard let observed = test.observed() else {
                let most = pair.lags.map { test.pairCount(lag: $0) }.max() ?? 0
                return .dropped(
                    most >= LinkRules.minimumPairedDays
                        ? .notEnoughVariety(days: most)
                        : .needsMoreDays(have: most, need: LinkRules.minimumPairedDays))
            }
            let pValue = test.pValue(observed: abs(observed.r), seed: seed(for: pair.id))
            return .candidate(lag: observed.lag, r: observed.r, pairs: observed.pairs, pValue: pValue)
        }
        return LinkDrafts(
            pairs: pairs, drafts: drafts, cache: cache, excludedCount: days.filter(excluded.contains).count)
    }

    /// The checks, given the drafts' adjusted p-values in `pValues` order.
    static func finish(_ drafts: LinkDrafts, adjusted: [Double]) -> [LinkCheck] {
        var next = adjusted.makeIterator()
        var checks = zip(drafts.pairs, drafts.drafts).map { pair, draft -> LinkCheck in
            switch draft {
            case .dropped(let status):
                return LinkCheck(pair: pair, status: status)
            case .candidate(let lag, let r, let pairCount, let pValue):
                let status = evaluate(
                    pair: pair, lag: lag, r: r, pairCount: pairCount, pValue: pValue,
                    adjustedPValue: next.next() ?? 1, behaviour: drafts.cache.series(pair.behaviour),
                    outcome: drafts.cache.series(pair.outcome), days: drafts.days,
                    excludedCount: drafts.excludedCount)
                return LinkCheck(pair: pair, status: status)
            }
        }
        resolveOverlaps(&checks, series: drafts.cache.series)
        return checks
    }

    /// The found links, strongest evidence first.
    public static func links(_ checks: [LinkCheck]) -> [LinkResult] {
        checks.compactMap(\.status.result).sorted { lhs, rhs in
            if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
            if abs(lhs.r) != abs(rhs.r) { return abs(lhs.r) > abs(rhs.r) }
            return lhs.id < rhs.id
        }
    }

    /// The behaviour days: the 91 complete days before today, oldest first.
    public static func window(today: Day, calendar: DayCalendar) -> [Day] {
        (1...LinkRules.windowDays).reversed().map { calendar.adding(days: -$0, to: today) }
    }

    /// A stable seed per check (FNV-1a), so the same data gives the same answer.
    static func seed(for id: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in id.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100_0000_01B3
        }
        return hash ^ LinkRules.seed
    }

    private static func evaluate(
        pair: LinkCatalog.Pair,
        lag: Int,
        r: Double,
        pairCount: Int,
        pValue: Double,
        adjustedPValue: Double,
        behaviour: AdjustedSeries,
        outcome: AdjustedSeries,
        days: [Day],
        excludedCount: Int
    ) -> LinkStatus {
        guard adjustedPValue <= LinkRules.falseDiscoveryRate, abs(r) >= LinkRules.minimumR else {
            return .noClearLink(days: pairCount)
        }
        // Raw values for the concrete comparison, with each behaviour day.
        var points: [(day: Int, x: Double, y: Double, adjustedY: Double)] = []
        for t in 0..<(days.count - lag) {
            guard let x = behaviour.raw[t], behaviour.adjusted[t] != nil, let y = outcome.raw[t + lag],
                let adjustedY = outcome.adjusted[t + lag]
            else { continue }
            points.append((t, x, y, adjustedY))
        }
        guard let groups = concreteGroups(points.map { (x: $0.x, y: $0.y, index: $0.day) }) else {
            return .notEnoughVariety(days: pairCount)
        }
        let low = points.filter { groups.low.contains($0.day) }
        let high = points.filter { groups.high.contains($0.day) }
        let lowMedian = Statistics.median(low.map(\.y))!
        let highMedian = Statistics.median(high.map(\.y))!
        let adjustedDifference = Statistics.median(high.map(\.adjustedY))! - Statistics.median(low.map(\.adjustedY))!
        let difference = highMedian - lowMedian
        guard abs(difference) >= pair.outcome.minimumEffect, difference * r > 0, adjustedDifference * r > 0 else {
            return .noClearLink(days: pairCount)
        }
        let stable = LinkTest.halvesAgree(
            behaviour: behaviour.ranks, outcome: outcome.ranks, lag: lag, sign: r > 0 ? 1 : -1)
        guard stable != false else { return .noClearLink(days: pairCount) }

        // High: at most 1 in 1,000 shuffles as extreme, twice the minimum
        // days, and the same direction in both halves.
        let confidence: Confidence =
            pValue <= 0.001 && pairCount >= 2 * LinkRules.minimumPairedDays && stable == true ? .high : .medium
        return .found(
            LinkResult(
                behaviour: pair.behaviour, outcome: pair.outcome, lag: lag, r: r, pairedDays: pairCount,
                pValue: pValue, adjustedPValue: adjustedPValue, confidence: confidence, split: groups.split,
                lowGroupMaxX: low.map(\.x).max()!, highGroupMinX: high.map(\.x).min()!,
                lowGroupMedianY: lowMedian, highGroupMedianY: highMedian,
                lowDays: low.map { days[$0.day] }, highDays: high.map { days[$0.day] },
                adjustedDifference: adjustedDifference, stable: stable == true, firstDay: days[0],
                lastDay: days[days.count - 1], excludedDays: excludedCount, goesAlongWith: nil, overlapping: []))
    }

    /// Low and high behaviour groups: none against some when at least a
    /// third of days have none (the minimum), otherwise the bottom third
    /// against the top third. Nil when a group is too small or they overlap.
    static func concreteGroups(_ points: [(x: Double, y: Double, index: Int)])
        -> (split: Correlation.Split, low: Set<Int>, high: Set<Int>)?
    {
        guard let minimum = points.map(\.x).min() else { return nil }
        let sorted = points.sorted { $0.x < $1.x }
        let atMinimum = sorted.filter { $0.x == minimum }
        let split: Correlation.Split
        let low: [(x: Double, y: Double, index: Int)]
        let high: [(x: Double, y: Double, index: Int)]
        if atMinimum.count * 3 >= sorted.count {
            split = .noneVersusSome
            low = atMinimum
            high = sorted.filter { $0.x > minimum }
        } else {
            split = .thirds
            let third = (sorted.count + 2) / 3
            let lowCut = sorted[third - 1].x
            let highCut = sorted[sorted.count - third].x
            low = sorted.filter { $0.x <= lowCut }
            high = sorted.filter { $0.x >= highCut }
        }
        guard low.count >= LinkRules.minimumDaysPerGroup, high.count >= LinkRules.minimumDaysPerGroup,
            low.map(\.x).max()! < high.map(\.x).min()!
        else { return nil }
        return (split, Set(low.map(\.index)), Set(high.map(\.index)))
    }

    /// When two found links share an outcome and their behaviours tend to
    /// happen on the same days, the one that no longer clears `minimumR`
    /// once the other is allowed for goes along with the other.
    private static func resolveOverlaps(_ checks: inout [LinkCheck], series: (Metric) -> AdjustedSeries) {
        let found = checks.indices.filter { checks[$0].status.result != nil }
        var goesAlong: [Int: Metric] = [:]
        var overlapping: [Int: [Metric]] = [:]
        for first in found {
            for second in found where second > first {
                let a = checks[first].status.result!
                let b = checks[second].status.result!
                guard a.outcome == b.outcome, goesAlong[first] == nil, goesAlong[second] == nil,
                    let partial = LinkTest.partials(
                        a: series(a.behaviour).ranks, lagA: a.lag, b: series(b.behaviour).ranks, lagB: b.lag,
                        outcome: series(a.outcome).ranks)
                else { continue }
                let aHolds = abs(partial.a) >= LinkRules.minimumR
                let bHolds = abs(partial.b) >= LinkRules.minimumR
                guard !(aHolds && bHolds) else { continue }
                let (weaker, stronger) =
                    aHolds == bHolds
                    ? (abs(a.r) >= abs(b.r) ? (second, first) : (first, second))
                    : aHolds ? (second, first) : (first, second)
                goesAlong[weaker] = checks[stronger].status.result!.behaviour
                overlapping[stronger, default: []].append(checks[weaker].status.result!.behaviour)
            }
        }
        for index in found where goesAlong[index] != nil || overlapping[index] != nil {
            let result = checks[index].status.result!
            checks[index] = LinkCheck(
                pair: checks[index].pair,
                status: .found(result.with(goesAlongWith: goesAlong[index], overlapping: overlapping[index] ?? [])))
        }
    }
}

/// The permutation test behind a check: the largest |r| across lags,
/// against the same statistic with the behaviour shuffled in whole weeks.
struct LinkTest {
    let behaviour: [Double]
    let outcome: [Double]
    let lags: ClosedRange<Int>

    func pairCount(lag: Int) -> Int {
        guard lag < behaviour.count else { return 0 }
        return (0..<(behaviour.count - lag)).count { !behaviour[$0].isNaN && !outcome[$0 + lag].isNaN }
    }

    /// The lag with the largest |r| among lags with enough pairs.
    func observed() -> (lag: Int, r: Double, pairs: Int)? {
        var best: (lag: Int, r: Double, pairs: Int)?
        for (lag, days) in outcomeDays() {
            guard let (r, count) = Self.correlation(behaviour, outcome, days: days, lag: lag),
                count >= LinkRules.minimumPairedDays
            else { continue }
            if best == nil || abs(r) > abs(best!.r) { best = (lag, r, count) }
        }
        return best
    }

    /// For each lag, the days t whose outcome on day t + lag is present, in
    /// day order. Days without an outcome add nothing to a correlation, so
    /// leaving them out of the loop gives the same sums.
    func outcomeDays() -> [(lag: Int, days: [Int])] {
        lags.map { lag in
            guard lag < behaviour.count else { return (lag, []) }
            return (lag, (0..<(behaviour.count - lag)).filter { !outcome[$0 + lag].isNaN })
        }
    }

    /// (1 + shuffles at least as extreme) / (1 + shuffles).
    func pValue(observed: Double, seed: UInt64) -> Double {
        var generator = SplitMix64(seed: seed)
        let count = behaviour.count
        let blockDays = LinkRules.blockDays
        let blocks = count / blockDays
        let lagDays = outcomeDays()
        var order = Array(0..<blocks)
        var shuffled = [Double](repeating: .nan, count: count)
        var exceedances = 0
        var done = 0
        func run(_ shuffles: Int) {
            for _ in 0..<shuffles {
                order.shuffle(using: &generator)
                // Whole weeks move; days after the last whole week stay put.
                behaviour.withUnsafeBufferPointer { x in
                    order.withUnsafeBufferPointer { order in
                        shuffled.withUnsafeMutableBufferPointer { shuffled in
                            guard let from = x.baseAddress, let to = shuffled.baseAddress else { return }
                            var block = 0
                            while block < blocks {
                                (to + block * blockDays).update(from: from + order[block] * blockDays, count: blockDays)
                                block += 1
                            }
                            (to + blocks * blockDays).update(
                                from: from + blocks * blockDays, count: count - blocks * blockDays)
                        }
                    }
                }
                var maximum = 0.0
                for (lag, days) in lagDays {
                    if let (r, pairs) = Self.correlation(shuffled, outcome, days: days, lag: lag),
                        pairs >= LinkRules.minimumPairedDays
                    {
                        maximum = max(maximum, abs(r))
                    }
                }
                if maximum >= observed - 1e-12 { exceedances += 1 }
                done += 1
            }
        }
        run(LinkRules.firstPermutations)
        if exceedances < LinkRules.stopAfterExceedances {
            run(LinkRules.maximumPermutations - LinkRules.firstPermutations)
        }
        return Double(1 + exceedances) / Double(1 + done)
    }

    /// Pearson's r between x[t] and y[t + lag] over `days` (each with y
    /// present), skipping days where x is missing. The shuffle test runs this
    /// hundreds of thousands of times, so it reads the arrays through
    /// pointers with a plain loop, which stays quick in Debug builds (the
    /// app's tests and the simulator). NaN marks a missing day, and `a == a`
    /// is false only for NaN.
    static func correlation(_ x: [Double], _ y: [Double], days: [Int], lag: Int) -> (r: Double, count: Int)? {
        x.withUnsafeBufferPointer { x in
            y.withUnsafeBufferPointer { y in
                days.withUnsafeBufferPointer { days in
                    guard let xs = x.baseAddress, let ys = y.baseAddress, let ts = days.baseAddress else { return nil }
                    var n = 0.0
                    var sumX = 0.0
                    var sumY = 0.0
                    var sumXX = 0.0
                    var sumYY = 0.0
                    var sumXY = 0.0
                    let end = days.count
                    var i = 0
                    while i < end {
                        let t = ts[i]
                        i += 1
                        let a = xs[t]
                        guard a == a else { continue }
                        let b = ys[t + lag]
                        n += 1
                        sumX += a
                        sumY += b
                        sumXX += a * a
                        sumYY += b * b
                        sumXY += a * b
                    }
                    guard n > 2 else { return nil }
                    let covariance = sumXY - sumX * sumY / n
                    let varianceX = sumXX - sumX * sumX / n
                    let varianceY = sumYY - sumY * sumY / n
                    guard varianceX > 1e-9, varianceY > 1e-9 else { return nil }
                    return (covariance / (varianceX * varianceY).squareRoot(), Int(n))
                }
            }
        }
    }

    /// True when r has `sign` in both halves (each with enough pairs), false
    /// when it doesn't, nil when a half is too small to tell.
    static func halvesAgree(behaviour: [Double], outcome: [Double], lag: Int, sign: Double) -> Bool? {
        let usable = (0..<(behaviour.count - lag)).filter { !behaviour[$0].isNaN && !outcome[$0 + lag].isNaN }
        let half = usable.count / 2
        let halves = [Array(usable[..<half]), Array(usable[half...])]
        guard halves.allSatisfy({ $0.count >= LinkRules.minimumHalfDays }) else { return nil }
        for part in halves {
            let x = part.map { behaviour[$0] }
            let y = part.map { outcome[$0 + lag] }
            guard let r = Statistics.pearson(x, y), r * sign > 0 else { return false }
        }
        return true
    }

    /// Partial correlations with the outcome for two behaviours, each
    /// allowing for the other, aligned on the outcome's day.
    static func partials(a: [Double], lagA: Int, b: [Double], lagB: Int, outcome: [Double]) -> (a: Double, b: Double)? {
        var xa: [Double] = []
        var xb: [Double] = []
        var y: [Double] = []
        for day in outcome.indices {
            let ia = day - lagA
            let ib = day - lagB
            guard ia >= 0, ib >= 0, !outcome[day].isNaN, !a[ia].isNaN, !b[ib].isNaN else { continue }
            xa.append(a[ia])
            xb.append(b[ib])
            y.append(outcome[day])
        }
        guard xa.count >= LinkRules.minimumPairedDays, let ab = Statistics.pearson(xa, xb),
            let ay = Statistics.pearson(xa, y), let by = Statistics.pearson(xb, y), abs(ab) < 0.999
        else { return nil }
        let partialA = (ay - ab * by) / ((1 - ab * ab) * (1 - by * by)).squareRoot()
        let partialB = (by - ab * ay) / ((1 - ab * ab) * (1 - ay * ay)).squareRoot()
        return (partialA, partialB)
    }
}

/// Weight is compared week by week (PLAN Phase 9): the change from one
/// week's median weight to the next, against the behaviour's mean over the
/// seven days between those two medians (middle of one week to middle of the
/// next). Few points, so the bar is higher. In `InsightAnalysis` these checks
/// share one Benjamini–Hochberg correction with every daily link and change;
/// `LinkFinder.checks` corrects them on their own.
enum WeightLinks {
    static let behaviours: [Metric] = [.dietaryEnergy, .carbohydrates, .protein, .alcohol, .trainingLoad, .steps]
    static let minimumWeeks = 10
    static let minimumDaysPerWeek = 4
    static let minimumR = 0.5
    static let minimumWeeksPerGroup = 4

    static let pairs: [LinkCatalog.Pair] = behaviours.map {
        LinkCatalog.Pair(behaviour: $0, outcome: .weight, lags: 0...0)
    }

    /// Each pair's weekly points, r and p-value, before the correction.
    struct Drafts {
        enum Draft {
            case candidate(points: [(week: Int, x: Double, y: Double)], r: Double, pValue: Double)
            case dropped(LinkStatus)
        }

        let drafts: [Draft]
        let days: [Day]
        let excludedCount: Int

        var pValues: [Double] {
            drafts.compactMap {
                if case .candidate(_, _, let p) = $0 { return p }
                return nil
            }
        }
    }

    static func drafts(metrics: DailyMetrics, excluded: ExcludedDays, days: [Day]) -> Drafts {
        let weeks = stride(from: 0, to: days.count, by: LinkRules.blockDays).map {
            Array(days[$0..<min($0 + LinkRules.blockDays, days.count)])
        }
        let weight = weeks.map { week in
            Statistics.median(week.filter { !excluded.contains($0) }.compactMap { metrics.value(.weight, on: $0) })
        }
        let drafts: [Drafts.Draft] = pairs.map { pair in
            guard metrics.hasData(pair.behaviour) else { return .dropped(.notRecorded(pair.behaviour)) }
            guard metrics.hasData(.weight) else { return .dropped(.notRecorded(.weight)) }
            var points: [(week: Int, x: Double, y: Double)] = []
            for index in 0..<(weeks.count - 1) {
                let middle = index * LinkRules.blockDays + LinkRules.blockDays / 2
                let span = days[middle..<min(middle + LinkRules.blockDays, days.count)]
                let values = span.filter { !excluded.contains($0) }.compactMap {
                    metrics.value(pair.behaviour, on: $0)
                }
                guard values.count >= minimumDaysPerWeek, let start = weight[index], let end = weight[index + 1]
                else { continue }
                points.append((index, Statistics.mean(values)!, end - start))
            }
            guard points.count >= minimumWeeks else {
                return .dropped(.needsMoreDays(have: points.count, need: minimumWeeks))
            }
            guard let r = Statistics.spearman(points.map(\.x), points.map(\.y)) else {
                return .dropped(.notEnoughVariety(days: points.count))
            }
            return .candidate(
                points: points, r: r, pValue: pValue(points, observed: abs(r), seed: LinkFinder.seed(for: pair.id)))
        }
        return Drafts(drafts: drafts, days: days, excludedCount: days.filter(excluded.contains).count)
    }

    /// The checks, given the drafts' adjusted p-values in `pValues` order.
    static func finish(_ drafts: Drafts, adjusted: [Double]) -> [LinkCheck] {
        let days = drafts.days
        let excludedCount = drafts.excludedCount
        var next = adjusted.makeIterator()
        return zip(pairs, drafts.drafts).map { pair, draft in
            switch draft {
            case .dropped(let status):
                return LinkCheck(pair: pair, status: status)
            case .candidate(let points, let r, let p):
                let adjustedP = next.next() ?? 1
                guard adjustedP <= LinkRules.falseDiscoveryRate, abs(r) >= minimumR else {
                    return LinkCheck(pair: pair, status: .noClearLink(days: points.count))
                }
                let sorted = points.sorted { $0.x < $1.x }
                let half = sorted.count / 2
                let low = Array(sorted[..<half])
                let high = Array(sorted[(sorted.count - half)...])
                let lowMedian = Statistics.median(low.map(\.y))!
                let highMedian = Statistics.median(high.map(\.y))!
                guard low.count >= minimumWeeksPerGroup, low.map(\.x).max()! < high.map(\.x).min()!,
                    (highMedian - lowMedian) * r > 0, abs(highMedian - lowMedian) >= Metric.weight.minimumEffect / 2
                else {
                    return LinkCheck(pair: pair, status: .noClearLink(days: points.count))
                }
                let result = LinkResult(
                    behaviour: pair.behaviour, outcome: .weight, lag: 0, r: r, pairedDays: points.count, pValue: p,
                    adjustedPValue: adjustedP, confidence: .medium, split: .thirds,
                    lowGroupMaxX: low.map(\.x).max()!, highGroupMinX: high.map(\.x).min()!,
                    lowGroupMedianY: lowMedian, highGroupMedianY: highMedian,
                    lowDays: low.map { days[$0.week * LinkRules.blockDays + LinkRules.blockDays / 2] },
                    highDays: high.map { days[$0.week * LinkRules.blockDays + LinkRules.blockDays / 2] },
                    adjustedDifference: highMedian - lowMedian, stable: false, firstDay: days[0],
                    lastDay: days[days.count - 1], excludedDays: excludedCount, goesAlongWith: nil, overlapping: [])
                return LinkCheck(pair: pair, status: .found(result))
            }
        }
    }

    /// Plain shuffles: weekly values are far enough apart to treat as
    /// exchangeable.
    static func pValue(_ points: [(week: Int, x: Double, y: Double)], observed: Double, seed: UInt64) -> Double {
        var generator = SplitMix64(seed: seed)
        // Spearman's ρ is Pearson's r on ranks, and a value's rank doesn't
        // depend on where it sits, so the ranks are worked out once and
        // shuffled exactly as the values would be.
        var x = Statistics.ranks(points.map(\.x))
        let y = Statistics.ranks(points.map(\.y))
        var exceedances = 0
        for _ in 0..<LinkRules.maximumPermutations {
            x.shuffle(using: &generator)
            if let r = Statistics.pearson(x, y), abs(r) >= observed - 1e-12 { exceedances += 1 }
        }
        return Double(1 + exceedances) / Double(1 + LinkRules.maximumPermutations)
    }
}
