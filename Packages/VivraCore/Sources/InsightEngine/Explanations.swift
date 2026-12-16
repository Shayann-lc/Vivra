import Foundation
import VivraModel

/// A behaviour compared between a change's baseline and its changed period.
public struct BehaviourShift: Codable, Sendable, Equatable {
    public let metric: Metric
    /// Medians, or means per day for measures logged only when they happen
    /// (`usesMean`), where most days are zero.
    public let before: Double
    public let after: Double
    public let beforeDays: Int
    public let afterDays: Int
    public let usesMean: Bool
    /// The middle half of the baseline.
    public let usualLow: Double
    public let usualHigh: Double
    /// The day-level link with the changed measure that agrees with the
    /// change: its lag and rank correlation. Nil for steady behaviours.
    public let lag: Int?
    public let r: Double?

    public var difference: Double { after - before }
}

/// "On nights asleep before 11:15 pm, HRV was in your usual range on 7 of 8;
/// on other nights, on 3 of 13." Counted within the changed period.
public struct ConditionalCount: Codable, Sendable, Equatable {
    public let behaviour: Metric
    public let threshold: Double
    /// True when the condition is the behaviour at or below `threshold`
    /// (for example, bedtime no later than 11:15 pm, or no alcohol).
    public let atOrBelow: Bool
    /// Days from the behaviour's day to the outcome's day.
    public let lag: Int
    /// Behaviour days that met the condition, and how many of them had the
    /// outcome in its usual range.
    public let metDays: [Day]
    public let metInUsual: Int
    public let otherDays: [Day]
    public let otherInUsual: Int
}

/// A change with what moved alongside it and what didn't (PLAN Phase 9).
public struct ExplainedChange: Codable, Sendable, Equatable {
    public let change: MeasureChange
    /// Behaviours that moved in the same period and whose day-level link
    /// with the measure agrees in direction, strongest first.
    public let alongside: [BehaviourShift]
    /// Behaviours that stayed within their minimum effect.
    public let steady: [BehaviourShift]
    public let conditional: ConditionalCount?
}

public enum ChangeExplainer {
    /// Behaviours that can explain a change, as well as appear steady. Wake
    /// time is here only, for changes in sleep.
    public static let behaviours: [Metric] = LinkCatalog.behaviours + [.wakeTime]
    static let minimumAfterDays = 5
    static let movedPValue = 0.05
    /// A day-level link that wasn't found on its own still supports a change
    /// when it's at least this strong with p below `movedPValue`.
    static let supportingR = 0.2
    static let minimumConditionDays = 3

    public static func explain(
        _ change: MeasureChange,
        metrics: DailyMetrics,
        excluded: ExcludedDays,
        checks: [LinkCheck],
        today: Day,
        calendar: DayCalendar
    ) -> ExplainedChange {
        let beforeDays = days(from: change.beforeFirst, to: change.beforeLast, calendar: calendar)
        let afterDays = days(from: change.afterFirst, to: change.afterLast, calendar: calendar)
        let window = LinkFinder.window(today: today, calendar: calendar)
        var outcomeSeries: AdjustedSeries?

        var alongside: [BehaviourShift] = []
        var steady: [BehaviourShift] = []
        for behaviour in behaviours where behaviour != change.metric {
            guard
                let shift = compare(
                    behaviour, before: beforeDays, after: afterDays, metrics: metrics, excluded: excluded)
            else { continue }
            if isSteady(shift.shift) {
                steady.append(shift.shift)
                continue
            }
            guard abs(shift.difference) >= behaviour.minimumEffect, shift.pValue < movedPValue else { continue }
            // Does the day-level link agree with the direction of the change?
            let association: (lag: Int, r: Double)?
            if let found = checks.first(where: { $0.pair.behaviour == behaviour && $0.pair.outcome == change.metric })?
                .status.result
            {
                association = (found.lag, found.r)
            } else if let lags = supportLags(behaviour: behaviour, outcome: change.metric) {
                if outcomeSeries == nil {
                    outcomeSeries = AdjustedSeries(
                        change.metric, days: window, metrics: metrics, excluded: excluded, calendar: calendar)
                }
                let behaviourSeries = AdjustedSeries(
                    behaviour, days: window, metrics: metrics, excluded: excluded, calendar: calendar)
                let test = LinkTest(behaviour: behaviourSeries.ranks, outcome: outcomeSeries!.ranks, lags: lags)
                let id = "support.link.\(behaviour.rawValue).\(change.metric.rawValue)"
                if let observed = test.observed(), abs(observed.r) >= supportingR,
                    test.pValue(observed: abs(observed.r), seed: LinkFinder.seed(for: id)) < movedPValue
                {
                    association = (observed.lag, observed.r)
                } else {
                    association = nil
                }
            } else {
                association = nil
            }
            guard let association, (shift.difference * association.r > 0) == change.isUp else { continue }
            alongside.append(shift.with(lag: association.lag, r: association.r))
        }
        alongside.sort { abs($0.r!) > abs($1.r!) }
        steady.sort { $0.metric.rawValue < $1.metric.rawValue }
        let conditional = alongside.lazy.compactMap {
            count($0, change: change, after: afterDays, metrics: metrics, excluded: excluded, calendar: calendar)
        }.first
        return ExplainedChange(change: change, alongside: alongside, steady: steady, conditional: conditional)
    }

    /// The lags a day-level link supporting a change may use: the catalogue's,
    /// and for sleep also the same night's bedtime and wake time, which a
    /// connection leaves out as too obvious but a change in sleep is about.
    static func supportLags(behaviour: Metric, outcome: Metric) -> ClosedRange<Int>? {
        if outcome == .sleepDuration && (behaviour == .bedtime || behaviour == .wakeTime) { return 0...0 }
        guard outcome != .weight,
            let pair = LinkCatalog.pairs.first(where: { $0.behaviour == behaviour && $0.outcome == outcome })
        else { return nil }
        return pair.lags
    }

    /// Within half the minimum effect, and within 15% of the baseline unless
    /// the baseline is a clock time or zero.
    static func isSteady(_ shift: BehaviourShift) -> Bool {
        let difference = abs(shift.difference)
        guard difference < shift.metric.minimumEffect / 2 else { return false }
        guard shift.metric.unit != .clockTime, abs(shift.before) > 1e-9 else { return true }
        return difference / abs(shift.before) <= 0.15
    }

    static func days(from first: Day, to last: Day, calendar: DayCalendar) -> [Day] {
        var days: [Day] = []
        var day = first
        while day <= last {
            days.append(day)
            day = calendar.adding(days: 1, to: day)
        }
        return days
    }

    private struct Comparison {
        let shift: BehaviourShift
        let pValue: Double
        var difference: Double { shift.difference }
        func with(lag: Int, r: Double) -> BehaviourShift {
            BehaviourShift(
                metric: shift.metric, before: shift.before, after: shift.after, beforeDays: shift.beforeDays,
                afterDays: shift.afterDays, usesMean: shift.usesMean, usualLow: shift.usualLow,
                usualHigh: shift.usualHigh, lag: lag, r: r)
        }
    }

    private static func compare(
        _ metric: Metric, before: [Day], after: [Day], metrics: DailyMetrics, excluded: ExcludedDays
    ) -> Comparison? {
        let beforeValues = before.filter { !excluded.contains($0) }.compactMap { metrics.value(metric, on: $0) }
        let afterValues = after.filter { !excluded.contains($0) }.compactMap { metrics.value(metric, on: $0) }
        guard beforeValues.count >= ChangeRules.minimumBaselineDays, afterValues.count >= minimumAfterDays else {
            return nil
        }
        let usesMean = metric.missingMeansZero
        let summary = usesMean ? Statistics.mean : Statistics.median
        let sorted = beforeValues.sorted()
        let shift = BehaviourShift(
            metric: metric, before: summary(beforeValues)!, after: summary(afterValues)!,
            beforeDays: beforeValues.count, afterDays: afterValues.count, usesMean: usesMean,
            usualLow: Statistics.percentile(sorted, 0.25), usualHigh: Statistics.percentile(sorted, 0.75), lag: nil,
            r: nil)
        let pValue = ChangeFinder.correlatedMannWhitney(
            afterValues, beforeValues,
            autocorrelation: ChangeFinder.lagOneAutocorrelation(
                Array(before.indices), before.map { excluded.contains($0) ? nil : metrics.value(metric, on: $0) }))
        return Comparison(shift: shift, pValue: pValue)
    }

    /// Splits the changed period's days by whether the behaviour was within
    /// its usual range on the side it moved away from (for a later bedtime,
    /// no later than the baseline's upper quartile; for more alcohol, none),
    /// and counts the outcome in its usual range on each side.
    /// Nil unless both sides have enough days and the usual side has the
    /// higher share.
    static func count(
        _ shift: BehaviourShift,
        change: MeasureChange,
        after: [Day],
        metrics: DailyMetrics,
        excluded: ExcludedDays,
        calendar: DayCalendar
    ) -> ConditionalCount? {
        guard let lag = shift.lag else { return nil }
        let atOrBelow = shift.difference > 0
        let threshold =
            shift.usesMean && atOrBelow
            ? 0 : friendly(atOrBelow ? shift.usualHigh : shift.usualLow, shift.metric, roundUp: atOrBelow)
        var met: [Day] = []
        var other: [Day] = []
        var metInUsual = 0
        var otherInUsual = 0
        for day in after {
            let outcomeDay = calendar.adding(days: lag, to: day)
            guard outcomeDay <= change.afterLast, !excluded.contains(day), !excluded.contains(outcomeDay),
                let x = metrics.value(shift.metric, on: day), let y = metrics.value(change.metric, on: outcomeDay)
            else { continue }
            let inUsual = change.isUp ? y <= change.usualHigh : y >= change.usualLow
            if atOrBelow ? x <= threshold : x >= threshold {
                met.append(day)
                if inUsual { metInUsual += 1 }
            } else {
                other.append(day)
                if inUsual { otherInUsual += 1 }
            }
        }
        guard met.count >= minimumConditionDays, other.count >= minimumConditionDays,
            Double(metInUsual) / Double(met.count) > Double(otherInUsual) / Double(other.count)
        else { return nil }
        return ConditionalCount(
            behaviour: shift.metric, threshold: threshold, atOrBelow: atOrBelow, lag: lag, metDays: met,
            metInUsual: metInUsual, otherDays: other, otherInUsual: otherInUsual)
    }

    /// A round threshold near the baseline, in the person's favour of
    /// meeting the condition: clock times and sleep to 15 minutes, steps to
    /// 500, energy to 50 kcal, and so on.
    static func friendly(_ value: Double, _ metric: Metric, roundUp: Bool) -> Double {
        let step: Double =
            switch metric.unit {
            case .clockTime, .seconds: 15 * 60
            case .steps: 500
            case .kilocalories: 50
            case .grams, .milligrams: 10
            case .minutes: 5
            case .scale, .drinks: 1
            default: 1
            }
        let scaled = value / step
        return (roundUp ? scaled.rounded(.up) : scaled.rounded(.down)) * step
    }
}
