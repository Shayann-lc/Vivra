import Foundation
import VivraModel

@testable import InsightEngine

/// Daily values with known relationships, written straight into
/// `DailyMetrics`, for testing the statistics (PLAN Phase 9).
struct Synthetic {
    typealias F = Fixtures

    /// Days of history, ending yesterday.
    let dayCount: Int
    var random: SplitMix64
    private(set) var metrics = DailyMetrics()

    init(seed: UInt64, days: Int = 140) {
        dayCount = days
        random = SplitMix64(seed: seed)
    }

    /// Oldest first; the last one is yesterday.
    var days: [Day] { (1...dayCount).reversed().map(F.daysAgo) }

    func weekday(_ day: Day) -> Int {
        F.utc.calendar.component(.weekday, from: F.utc.start(of: day))
    }

    func isWeekend(_ day: Day) -> Bool { [1, 7].contains(weekday(day)) }

    /// Index in `days` (0 is the oldest day).
    func index(_ day: Day) -> Int { days.firstIndex(of: day)! }

    mutating func uniform() -> Double { Double(random.next() >> 11) / Double(1 << 53) }

    mutating func normal() -> Double {
        let u = max(uniform(), .leastNonzeroMagnitude)
        return (-2 * log(u)).squareRoot() * cos(2 * .pi * uniform())
    }

    /// A slow random walk with daily steps of `step` (drift that isn't a link).
    mutating func walk(step: Double) -> [Double] {
        var value = 0.0
        return days.map { _ in
            value += normal() * step
            return value
        }
    }

    mutating func set(_ metric: Metric, _ values: [Double?]) {
        for (day, value) in zip(days, values) {
            if let value { metrics.set(metric, day, value) }
        }
    }

    /// Values on `metric`, oldest first (nil where missing).
    func values(_ metric: Metric) -> [Double?] { days.map { metrics.value(metric, on: $0) } }

    /// Independent noise for every catalogue measure, with weekday patterns
    /// and (unless `drift` is false) slow drift, but no links between measures.
    mutating func noise(drift hasDrift: Bool = true) {
        let means: [Metric: (mean: Double, sd: Double, weekend: Double)] = [
            .sleepDuration: (7.2 * 3600, 0.6 * 3600, 0.6 * 3600),
            .bedtime: (-1 * 3600, 0.4 * 3600, 0.7 * 3600),
            .trainingLoad: (300, 200, 100),
            .steps: (8_500, 2_000, -1_500),
            .exerciseMinutes: (30, 12, 5),
            .dietaryEnergy: (2_100, 250, 200),
            .protein: (110, 20, -5),
            .carbohydrates: (240, 40, 20),
            .caffeine: (180, 60, -60),
            .heartRateVariability: (52, 6, 0),
            .restingHeartRate: (56, 2, 0),
            .mood: (3.4, 0.7, 0.3),
            .energyLevel: (3.2, 0.7, 0.2),
            .stressLevel: (2.6, 0.8, -0.5),
        ]
        for (metric, shape) in means.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let drift = hasDrift ? walk(step: shape.sd * 0.08) : days.map { _ in 0 }
            var series: [Double?] = []
            for (offset, day) in days.enumerated() {
                var value = shape.mean + drift[offset] + normal() * shape.sd + (isWeekend(day) ? shape.weekend : 0)
                if metric == .trainingLoad { value = uniform() < 0.45 ? max(0, value + 250) : 0 }
                if metric.unit == .scale { value = min(5, max(1, value.rounded())) }
                series.append(value)
            }
            set(metric, series)
        }
        // Drinks on some evenings, more at weekends.
        set(.alcohol, days.map { day in uniform() < (isWeekend(day) ? 0.5 : 0.1) ? Double(1 + Int(uniform() * 3)) : 0 })
        setBedtimeChange()
    }

    mutating func setBedtimeChange() {
        let bedtimes = values(.bedtime)
        set(
            .bedtimeChange,
            bedtimes.indices.map { index in
                guard index > 0, let today = bedtimes[index], let yesterday = bedtimes[index - 1] else { return nil }
                return abs(today - yesterday)
            })
    }

    /// Adds `effect(index)` to an outcome's existing values.
    mutating func add(to metric: Metric, _ effect: (Int) -> Double) {
        let current = values(metric)
        set(metric, current.indices.map { index in current[index].map { $0 + effect(index) } })
    }
}

/// The 100-seed scans run the whole analysis 100 times. That's about a
/// minute on Linux, but several times longer in the iOS simulator's Debug
/// build with coverage, past the CI time limit. So they run in the Linux CI
/// job on every push (PLAN Phase 9, done when 1: "Statistics (Linux tests)")
/// and with `swift test` on a Mac; the fixed-seed checks run everywhere.
enum LongScans {
    static var enabled: Bool {
        #if os(iOS)
            false
        #else
            true
        #endif
    }
}
