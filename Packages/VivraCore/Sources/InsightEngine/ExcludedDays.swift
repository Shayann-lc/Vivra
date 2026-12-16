import Foundation
import VivraModel

/// Why a day is left out of connection checks. Shown as a count with the
/// reason, never as a label about health (PLAN Phase 9, decision 4).
public enum ExclusionReason: String, Codable, Sendable, CaseIterable, Comparable {
    /// Marked Unwell in Quick Log, or the day after.
    case unwell
    /// Marked Travelling in Quick Log, or the day after.
    case travelling
    /// Sleeping wrist temperature and resting heart rate both well above the
    /// person's usual, or the day after.
    case temperatureAndHeartRateAboveUsual

    public static func < (lhs: ExclusionReason, rhs: ExclusionReason) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// Days whose values could reflect something other than everyday habits.
public struct ExcludedDays: Sendable, Equatable {
    public private(set) var reasons: [Day: Set<ExclusionReason>] = [:]

    public init(reasons: [Day: Set<ExclusionReason>] = [:]) {
        self.reasons = reasons
    }

    public func contains(_ day: Day) -> Bool { reasons[day] != nil }

    /// How many of `days` are left out, per reason.
    public func counts(in days: [Day]) -> [ExclusionReason: Int] {
        var counts: [ExclusionReason: Int] = [:]
        for day in days {
            for reason in reasons[day] ?? [] { counts[reason, default: 0] += 1 }
        }
        return counts
    }

    /// Vivra's own thresholds for "well above usual", not clinical ones:
    /// sleeping wrist temperature at least this far above its 28-day median...
    static let temperatureRise = 0.5
    /// ...and resting heart rate at least this far above its 28-day median.
    static let restingHeartRateRise = 3.0
    static let baselineDays = 28
    static let minimumBaselineDays = 14

    public static func build(logs: [LogEntry], metrics: DailyMetrics, days: [Day], calendar: DayCalendar)
        -> ExcludedDays
    {
        var excluded = ExcludedDays()
        func mark(_ day: Day, _ reason: ExclusionReason) {
            excluded.reasons[day, default: []].insert(reason)
            excluded.reasons[calendar.adding(days: 1, to: day), default: []].insert(reason)
        }
        for log in logs {
            switch log.kind {
            case .unwell: mark(calendar.day(log.timestamp), .unwell)
            case .travelling: mark(calendar.day(log.timestamp), .travelling)
            default: break
            }
        }
        for day in days where isAboveUsual(day, metrics: metrics, calendar: calendar) {
            mark(day, .temperatureAndHeartRateAboveUsual)
        }
        return excluded
    }

    static func isAboveUsual(_ day: Day, metrics: DailyMetrics, calendar: DayCalendar) -> Bool {
        func rise(_ metric: Metric) -> Double? {
            guard let value = metrics.value(metric, on: day) else { return nil }
            let baseline = (1...baselineDays).compactMap {
                metrics.value(metric, on: calendar.adding(days: -$0, to: day))
            }
            guard baseline.count >= minimumBaselineDays, let median = Statistics.median(baseline) else { return nil }
            return value - median
        }
        guard let temperature = rise(.wristTemperature), let heartRate = rise(.restingHeartRate) else {
            return false
        }
        return temperature >= temperatureRise && heartRate >= restingHeartRateRise
    }
}
