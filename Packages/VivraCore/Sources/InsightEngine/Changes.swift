import Foundation
import VivraModel

/// Thresholds for changes (PLAN Phase 9).
public enum ChangeRules {
    /// The measures a change can be about: the connection outcomes, which
    /// a change can be explained by, and weight.
    public static let measures: [Metric] = [
        .heartRateVariability, .restingHeartRate, .sleepDuration, .mood, .energyLevel, .stressLevel, .weight,
    ]
    /// Each side of a turning point needs this many days with values.
    public static let minimumSideDays = 7
    /// A turning point must have started at least this many days ago.
    public static let minimumOnsetDaysAgo = 7
    public static let recentWeekDays = 7
    public static let recentWeekBaselineDays = 56
    public static let recentMonthDays = 30
    public static let recentMonthBaselineDays = 60
    /// A shift needs this share of its window with values, and the baseline
    /// at least this many days.
    public static let minimumWindowShare = 0.5
    public static let minimumBaselineDays = 14
    /// The gradual trend uses weekly medians; it needs this many weeks.
    public static let minimumWeeks = 10
    public static let falseDiscoveryRate = 0.05
    /// A change must be at least this many robust standard deviations of the
    /// baseline, as well as the measure's minimum effect.
    public static let minimumSpread = 0.5
    static let permutations = 1_999
    static let maximumPermutations = 9_999
    static let extendBelowExceedances = 5
    /// Days per shuffled block in the turning-point test: about n^(1/3) for 91
    /// days, long enough to keep runs of similar days together.
    static let blockDays = 5
    static let seed: UInt64 = 0xC4A9_6E5
}

public enum ChangeKind: String, Codable, Sendable, CaseIterable {
    /// The measure moved to a new level on `afterFirst` and stayed there.
    case turningPoint
    /// The last 7 days against the 56 before.
    case recentWeek
    /// The last 30 days against the 60 before.
    case recentMonth
    /// A steady drift over the last 13 weeks (first 30 days against last 30).
    case gradual
}

/// A meaningful change in one measure against the person's own baseline.
public struct MeasureChange: Codable, Sendable, Equatable {
    public let metric: Metric
    public let kind: ChangeKind
    /// Medians of the baseline and of the changed period (for a gradual
    /// trend, the line's values at the start and end of the 13 weeks).
    public let before: Double
    public let after: Double
    public let beforeFirst: Day
    public let beforeLast: Day
    public let afterFirst: Day
    public let afterLast: Day
    public let beforeDays: Int
    public let afterDays: Int
    /// The middle half of the baseline: "your usual range".
    public let usualLow: Double
    public let usualHigh: Double
    /// Days in the changed period outside the usual range, on the side of
    /// the change.
    public let daysBeyondUsual: Int
    public let pValue: Double
    public let adjustedPValue: Double
    public let confidence: Confidence

    public var difference: Double { after - before }
    /// Percent of the baseline, when the baseline isn't near zero.
    public var percent: Double? {
        abs(before) > 1e-9 && metric.unit != .clockTime ? difference / abs(before) * 100 : nil
    }
    public var isUp: Bool { after > before }
}

/// Finds changes in `ChangeRules.measures` with one Benjamini–Hochberg
/// correction across every test, and keeps one change per measure.
public enum ChangeFinder {
    /// Changes corrected for multiple checks among themselves. `InsightAnalysis`
    /// corrects them together with the connection checks instead.
    public static func changes(metrics: DailyMetrics, excluded: ExcludedDays, today: Day, calendar: DayCalendar)
        -> [MeasureChange]
    {
        let found = candidates(metrics: metrics, excluded: excluded, today: today, calendar: calendar)
        return finish(
            found, adjusted: Statistics.benjaminiHochberg(found.map(\.pValue)), metrics: metrics, excluded: excluded,
            today: today, calendar: calendar)
    }

    /// Every test's best candidate and raw p-value, before the correction.
    static func candidates(metrics: DailyMetrics, excluded: ExcludedDays, today: Day, calendar: DayCalendar)
        -> [MeasureChange]
    {
        let days = LinkFinder.window(today: today, calendar: calendar)
        var candidates: [MeasureChange] = []
        for metric in ChangeRules.measures {
            let values = days.map { excluded.contains($0) ? nil : metrics.value(metric, on: $0) }
            guard values.contains(where: { $0 != nil }) else { continue }
            let extendedDays = (1...ChangeRules.recentMonthBaselineDays).reversed().map {
                calendar.adding(days: -$0, to: days[0])
            }
            let earlier = extendedDays.map { excluded.contains($0) ? nil : metrics.value(metric, on: $0) }
            if let change = turningPoint(metric, days: days, values: values, calendar: calendar) {
                candidates.append(change)
            }
            for kind in [ChangeKind.recentWeek, .recentMonth] {
                if let change = shift(
                    metric, kind: kind, days: extendedDays + days, values: earlier + values)
                {
                    candidates.append(change)
                }
            }
            if let change = gradual(metric, days: days, values: values) { candidates.append(change) }
        }
        return candidates
    }

    /// The changes that pass, given the candidates' adjusted p-values.
    static func finish(
        _ candidates: [MeasureChange], adjusted: [Double], metrics: DailyMetrics, excluded: ExcludedDays, today: Day,
        calendar: DayCalendar
    ) -> [MeasureChange] {
        let days = LinkFinder.window(today: today, calendar: calendar)
        var passing: [Metric: [ChangeKind: MeasureChange]] = [:]
        for (candidate, adjustedP) in zip(candidates, adjusted) where adjustedP <= ChangeRules.falseDiscoveryRate {
            let change = candidate.with(adjustedPValue: adjustedP)
            guard passesGates(change, metrics: metrics, excluded: excluded) else { continue }
            passing[change.metric, default: [:]][change.kind] = change
        }
        return ChangeRules.measures.compactMap { metric in
            guard let kinds = passing[metric] else { return nil }
            // A steady drift also looks like a step; keep whichever fits better.
            if let step = kinds[.turningPoint], let line = kinds[.gradual] {
                let values = days.map { excluded.contains($0) ? nil : metrics.value(metric, on: $0) }
                let adjustedValues = weekdayAdjusted(values, days: days, calendar: calendar)
                let start = days.firstIndex(of: step.afterFirst)!
                return stepFitsBetter(adjustedValues, start: start) ? step : line
            }
            return ChangeKind.allCases.sorted { priority($0) < priority($1) }.lazy.compactMap { kinds[$0] }.first
        }
    }

    /// True when one level change fits the values better than a straight line
    /// (smaller sum of squared residuals).
    static func stepFitsBetter(_ values: [Double?], start: Int) -> Bool {
        let points = values.indices.compactMap { index in values[index].map { (x: Double(index), y: $0) } }
        let before = points.filter { Int($0.x) < start }.map(\.y)
        let after = points.filter { Int($0.x) >= start }.map(\.y)
        guard let beforeMean = Statistics.mean(before), let afterMean = Statistics.mean(after),
            let meanX = Statistics.mean(points.map(\.x)), let meanY = Statistics.mean(points.map(\.y))
        else { return true }
        let stepError =
            before.reduce(0) { $0 + ($1 - beforeMean) * ($1 - beforeMean) }
            + after.reduce(0) { $0 + ($1 - afterMean) * ($1 - afterMean) }
        let sxx = points.reduce(0) { $0 + ($1.x - meanX) * ($1.x - meanX) }
        let sxy = points.reduce(0) { $0 + ($1.x - meanX) * ($1.y - meanY) }
        let slope = sxx > 0 ? sxy / sxx : 0
        let lineError = points.reduce(0) { total, point in
            let residual = point.y - (meanY + slope * (point.x - meanX))
            return total + residual * residual
        }
        return stepError <= lineError
    }

    static func priority(_ kind: ChangeKind) -> Int {
        switch kind {
        case .turningPoint: 0
        case .gradual: 1
        case .recentMonth: 2
        case .recentWeek: 3
        }
    }

    /// At least the minimum effect and half the baseline's robust spread.
    static func passesGates(_ change: MeasureChange, metrics: DailyMetrics, excluded: ExcludedDays) -> Bool {
        let spread = (change.usualHigh - change.usualLow) / 1.349
        return abs(change.difference) >= max(change.metric.minimumEffect, ChangeRules.minimumSpread * spread)
    }

    // MARK: Turning point

    /// The one split of the 13 weeks (weekday-adjusted) with the largest
    /// standardized difference in means, tested by shuffling 5-day blocks.
    static func turningPoint(_ metric: Metric, days: [Day], values: [Double?], calendar: DayCalendar)
        -> MeasureChange?
    {
        let adjusted = weekdayAdjusted(values, days: days, calendar: calendar)
        let present = adjusted.indices.filter { adjusted[$0] != nil }
        guard present.count >= 4 * ChangeRules.minimumSideDays else { return nil }
        guard let observed = bestSplit(adjusted, latestStart: days.count - ChangeRules.minimumOnsetDaysAgo) else {
            return nil
        }
        var generator = SplitMix64(seed: LinkFinder.seed(for: "change.\(metric.rawValue)") ^ ChangeRules.seed)
        // The values are already weekday-adjusted, so blocks needn't be whole
        // weeks. Days left over stay in place at the start, never the end.
        let length = ChangeRules.blockDays
        let offset = days.count % length
        let blocks = days.count / length
        var order = Array(0..<blocks)
        var exceedances = 0
        var done = 0
        let filled = adjusted.map { $0 ?? .nan }
        var shuffled = [Double](repeating: .nan, count: days.count)
        let latestStart = days.count - ChangeRules.minimumOnsetDaysAgo
        func run(_ count: Int) {
            for _ in 0..<count {
                order.shuffle(using: &generator)
                filled.withUnsafeBufferPointer { filled in
                    order.withUnsafeBufferPointer { order in
                        shuffled.withUnsafeMutableBufferPointer { shuffled in
                            var t = 0
                            while t < shuffled.count {
                                shuffled[t] =
                                    t < offset
                                    ? filled[t]
                                    : filled[offset + order[(t - offset) / length] * length + (t - offset) % length]
                                t += 1
                            }
                        }
                    }
                }
                let split = shuffled.withUnsafeBufferPointer { bestSplit($0, latestStart: latestStart) }
                if let split, split.statistic >= observed.statistic - 1e-12 {
                    exceedances += 1
                }
                done += 1
            }
        }
        run(ChangeRules.permutations)
        // A very clear change gets more shuffles, so its p-value can be small
        // enough for the correction across every check.
        if exceedances < ChangeRules.extendBelowExceedances {
            run(ChangeRules.maximumPermutations - ChangeRules.permutations)
        }
        let pValue = Double(1 + exceedances) / Double(1 + done)
        let beforeIndices = (0..<observed.start).filter { values[$0] != nil }
        let afterIndices = (observed.start..<days.count).filter { values[$0] != nil }
        return make(
            metric, kind: .turningPoint, days: days, values: values, before: beforeIndices, after: afterIndices,
            pValue: pValue)
    }

    /// The split index (first day of the "after" part) maximizing
    /// |mean after − mean before| × √(n₁n₂/n) / sd. Each side needs
    /// `minimumSideDays` values; the after part starts no later than
    /// `latestStart`.
    static func bestSplit(_ values: [Double?], latestStart: Int) -> (start: Int, statistic: Double)? {
        values.map { $0 ?? .nan }.withUnsafeBufferPointer { bestSplit($0, latestStart: latestStart) }
    }

    /// The same with NaN for a missing day. The shuffle test runs this
    /// thousands of times per measure, so it uses plain loops, which stay
    /// quick in Debug builds; the sums are added in day order.
    static func bestSplit(_ values: UnsafeBufferPointer<Double>, latestStart: Int) -> (start: Int, statistic: Double)? {
        guard let days = values.baseAddress else { return nil }
        let count = values.count
        var presentCount = 0
        var total = 0.0
        var t = 0
        while t < count {
            let value = days[t]
            if value == value {
                total += value
                presentCount += 1
            }
            t += 1
        }
        guard presentCount >= 2 * ChangeRules.minimumSideDays else { return nil }
        let n = Double(presentCount)
        let mean = total / n
        var squares = 0.0
        t = 0
        while t < count {
            let value = days[t]
            if value == value { squares = squares + (value - mean) * (value - mean) }
            t += 1
        }
        let variance = squares / Double(presentCount - 1)
        guard variance > 1e-12 else { return nil }
        let sd = variance.squareRoot()
        let minimum = Double(ChangeRules.minimumSideDays)
        var best: (start: Int, statistic: Double)?
        var beforeSum = 0.0
        var beforeCount = 0.0
        var start = 0
        while start < count {
            if start > 0 {
                let value = days[start - 1]
                if value == value {
                    beforeSum += value
                    beforeCount += 1
                }
            }
            let afterCount = n - beforeCount
            let value = days[start]
            if start <= latestStart, beforeCount >= minimum, afterCount >= minimum, value == value {
                let difference = (total - beforeSum) / afterCount - beforeSum / beforeCount
                let statistic = abs(difference) * (beforeCount * afterCount / n).squareRoot() / sd
                if best == nil || statistic > best!.statistic { best = (start, statistic) }
            }
            start += 1
        }
        return best
    }

    /// Values minus their weekday's typical offset from the overall median.
    static func weekdayAdjusted(_ values: [Double?], days: [Day], calendar: DayCalendar) -> [Double?] {
        guard let overall = Statistics.median(values.compactMap { $0 }) else { return values }
        let weekdays = days.map { calendar.calendar.component(.weekday, from: calendar.start(of: $0)) }
        var byWeekday: [Int: [Double]] = [:]
        for (value, weekday) in zip(values, weekdays) {
            if let value { byWeekday[weekday, default: []].append(value) }
        }
        let offset = byWeekday.mapValues { values in
            values.count >= LinkRules.minimumWeekdayValues ? Statistics.median(values)! - overall : 0
        }
        return zip(values, weekdays).map { value, weekday in value.map { $0 - (offset[weekday] ?? 0) } }
    }

    // MARK: Shifts

    /// The last 7 (or 30) days against the baseline before them, with a
    /// Mann–Whitney test whose variance allows for day-to-day correlation.
    static func shift(_ metric: Metric, kind: ChangeKind, days: [Day], values: [Double?]) -> MeasureChange? {
        let (windowDays, baselineDays) =
            kind == .recentWeek
            ? (ChangeRules.recentWeekDays, ChangeRules.recentWeekBaselineDays)
            : (ChangeRules.recentMonthDays, ChangeRules.recentMonthBaselineDays)
        let end = days.count
        let after = ((end - windowDays)..<end).filter { values[$0] != nil }
        let before = ((end - windowDays - baselineDays)..<(end - windowDays)).filter { values[$0] != nil }
        guard Double(after.count) >= ChangeRules.minimumWindowShare * Double(windowDays),
            before.count >= ChangeRules.minimumBaselineDays
        else { return nil }
        let a = after.map { values[$0]! }
        let b = before.map { values[$0]! }
        let pValue = correlatedMannWhitney(a, b, autocorrelation: lagOneAutocorrelation(before, values))
        return make(metric, kind: kind, days: days, values: values, before: before, after: after, pValue: pValue)
    }

    static func lagOneAutocorrelation(_ indices: [Int], _ values: [Double?]) -> Double {
        var x: [Double] = []
        var y: [Double] = []
        for index in indices where index + 1 < values.count {
            if let a = values[index], let b = values[index + 1] {
                x.append(a)
                y.append(b)
            }
        }
        return max(0, min(0.9, Statistics.pearson(x, y) ?? 0))
    }

    /// Mann–Whitney's z with its variance inflated by (1 + ρ) / (1 − ρ).
    static func correlatedMannWhitney(_ a: [Double], _ b: [Double], autocorrelation rho: Double) -> Double {
        let p = Statistics.mannWhitneyPValue(a, b)
        guard p < 1, rho > 0 else { return p }
        // Back out |z|, shrink it, and recompute the two-sided p-value.
        let z = inverseNormalTail(p / 2)
        let shrunk = z / ((1 + rho) / (1 - rho)).squareRoot()
        return min(1, erfc(shrunk / 2.0.squareRoot()))
    }

    /// z with P(Z > z) = `tail`, by bisection (deterministic and accurate
    /// enough for gating).
    static func inverseNormalTail(_ tail: Double) -> Double {
        var low = 0.0
        var high = 40.0
        for _ in 0..<100 {
            let middle = (low + high) / 2
            if erfc(middle / 2.0.squareRoot()) / 2 > tail { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    // MARK: Gradual trend

    /// Theil–Sen and Mann–Kendall on weekly medians over the 13 weeks.
    static func gradual(_ metric: Metric, days: [Day], values: [Double?]) -> MeasureChange? {
        var weekly: [(x: Double, y: Double)] = []
        for (week, start) in stride(from: 0, to: days.count, by: LinkRules.blockDays).enumerated() {
            let present = values[start..<min(start + LinkRules.blockDays, days.count)].compactMap { $0 }
            if present.count >= 3 { weekly.append((Double(week), Statistics.median(present)!)) }
        }
        guard weekly.count >= ChangeRules.minimumWeeks, let line = Statistics.theilSen(weekly) else { return nil }
        let pValue = Statistics.mannKendallPValue(weekly.map(\.y))
        let weeks = Double(days.count / LinkRules.blockDays - 1)
        let first = (0..<ChangeRules.recentMonthDays).filter { values[$0] != nil }
        let last = ((days.count - ChangeRules.recentMonthDays)..<days.count).filter { values[$0] != nil }
        guard first.count >= ChangeRules.minimumBaselineDays, !last.isEmpty else { return nil }
        return make(
            metric, kind: .gradual, days: days, values: values, before: first, after: last, pValue: pValue,
            line: (line.intercept, line.intercept + line.slope * weeks))
    }

    // MARK: Building a change

    static func make(
        _ metric: Metric,
        kind: ChangeKind,
        days: [Day],
        values: [Double?],
        before: [Int],
        after: [Int],
        pValue: Double,
        line: (start: Double, end: Double)? = nil
    ) -> MeasureChange? {
        guard let firstBefore = before.first, let lastBefore = before.last, let firstAfter = after.first,
            let lastAfter = after.last
        else { return nil }
        let beforeValues = before.map { values[$0]! }.sorted()
        let afterValues = after.map { values[$0]! }
        let beforeMedian = line?.start ?? Statistics.median(beforeValues)!
        let afterMedian = line?.end ?? Statistics.median(afterValues)!
        let usualLow = Statistics.percentile(beforeValues, 0.25)
        let usualHigh = Statistics.percentile(beforeValues, 0.75)
        let up = afterMedian > beforeMedian
        let beyond = afterValues.count { up ? $0 > usualHigh : $0 < usualLow }
        let enoughDays = min(before.count, after.count) >= 14
        return MeasureChange(
            metric: metric, kind: kind, before: beforeMedian, after: afterMedian, beforeFirst: days[firstBefore],
            beforeLast: days[lastBefore], afterFirst: days[firstAfter], afterLast: days[lastAfter],
            beforeDays: before.count, afterDays: after.count, usualLow: usualLow, usualHigh: usualHigh,
            daysBeyondUsual: beyond, pValue: pValue, adjustedPValue: pValue,
            confidence: pValue <= 0.001 && enoughDays ? .high : .medium)
    }
}

extension MeasureChange {
    func with(adjustedPValue: Double) -> MeasureChange {
        MeasureChange(
            metric: metric, kind: kind, before: before, after: after, beforeFirst: beforeFirst,
            beforeLast: beforeLast, afterFirst: afterFirst, afterLast: afterLast, beforeDays: beforeDays,
            afterDays: afterDays, usualLow: usualLow, usualHigh: usualHigh, daysBeyondUsual: daysBeyondUsual,
            pValue: pValue, adjustedPValue: adjustedPValue, confidence: confidence)
    }
}
