import Foundation
import Testing
import VivraModel

@testable import InsightEngine

/// Bedtime, wake time, bedtime change, training load and left-out days
/// (PLAN Phase 9).
@Suite struct DerivedMeasureTests {
    typealias F = Fixtures

    private func interval(_ start: Date, hours: Double, stage: SleepStage = .core) -> SleepInterval {
        SleepInterval(
            id: UUID(), stage: stage, start: start, end: start.addingTimeInterval(hours * 3600), source: F.watch)
    }

    @Test func bedtimeAndWakeTimeComeFromTheMainSleep() {
        let day = F.daysAgo(1)
        // 23:15 to 03:00, a 20-minute wake, then 03:20 to 06:45, and a nap at 14:00.
        let bed = F.date(day, hour: -0.75)
        let intervals = [
            interval(bed, hours: 3.75),
            interval(F.date(day, hour: 3), hours: 1 / 3, stage: .awake),
            interval(F.date(day, hour: 3 + 1 / 3), hours: 3.42),
            interval(F.date(day, hour: 14), hours: 0.5),
        ]
        let metrics = DailyMetrics.build(HealthDataset(sleepIntervals: intervals), calendar: F.utc)
        #expect(metrics.value(.bedtime, on: day) == -0.75 * 3600)
        let wake = metrics.value(.wakeTime, on: day)!
        #expect(abs(wake - (3 + 1 / 3 + 3.42) * 3600) < 1)
    }

    @Test func aLongBreakStartsANewStretch() {
        let day = F.daysAgo(1)
        // Two hours asleep from 22:00, awake for two hours, then 02:00 to 07:00.
        let intervals = [interval(F.date(day, hour: -2), hours: 2), interval(F.date(day, hour: 2), hours: 5)]
        let metrics = DailyMetrics.build(HealthDataset(sleepIntervals: intervals), calendar: F.utc)
        #expect(abs(metrics.value(.bedtime, on: day)! - 2 * 3600) < 1)
        #expect(abs(metrics.value(.sleepDuration, on: day)! - 7 * 3600) < 1)
    }

    @Test func bedtimeChangeComparesConsecutiveNights() {
        let first = F.daysAgo(3)
        let second = F.daysAgo(2)
        let fourth = F.daysAgo(0)
        let intervals = [
            interval(F.date(first, hour: -1), hours: 7),
            interval(F.date(second, hour: 0.5), hours: 6),
            interval(F.date(fourth, hour: -1), hours: 7),
        ]
        let metrics = DailyMetrics.build(HealthDataset(sleepIntervals: intervals), calendar: F.utc)
        #expect(metrics.value(.bedtimeChange, on: second) == 1.5 * 3600)
        #expect(metrics.value(.bedtimeChange, on: first) == nil)
        #expect(metrics.value(.bedtimeChange, on: fourth) == nil)
    }

    @Test func trainingLoadUsesWorkoutEnergyOrTheUsualRate() {
        func workout(_ day: Day, minutes: Double, energy: Double?, source: SourceInfo = F.watch) -> Workout {
            let start = F.date(day, hour: 17)
            return Workout(
                id: UUID(), activityType: 37, start: start, end: start.addingTimeInterval(minutes * 60),
                duration: minutes * 60, activeEnergyKilocalories: energy, distanceMeters: nil, source: source)
        }
        let workouts = [
            workout(F.daysAgo(3), minutes: 30, energy: 300),
            workout(F.daysAgo(2), minutes: 60, energy: 480),
            // No energy: the median rate (8 and 10 kcal a minute, so 9) × 20 minutes.
            workout(F.daysAgo(1), minutes: 20, energy: nil),
            // Strava workouts stay out of reports.
            workout(F.daysAgo(1), minutes: 45, energy: 500, source: F.strava),
        ]
        let metrics = DailyMetrics.build(HealthDataset(workouts: workouts), calendar: F.utc)
        #expect(metrics.value(.trainingLoad, on: F.daysAgo(3)) == 300)
        #expect(metrics.value(.trainingLoad, on: F.daysAgo(1)) == 180)
        // Logged only when it happens: a day in between with no workout reads as zero.
        let gap = DailyMetrics.build(
            HealthDataset(workouts: [workouts[0], workout(F.daysAgo(0), minutes: 30, energy: 250)]), calendar: F.utc)
        #expect(gap.value(.trainingLoad, on: F.daysAgo(1)) == 0)
    }

    @Test func noWorkoutEnergyMeansNoTrainingLoad() {
        let metrics = DailyMetrics.build(
            HealthDataset(workouts: [F.workout(day: F.daysAgo(1), minutes: 40)]), calendar: F.utc)
        #expect(metrics.value(.workoutMinutes, on: F.daysAgo(1)) == 40)
        #expect(!metrics.hasData(.trainingLoad))
    }

    @Test func taggedDaysAndTheDayAfterAreLeftOut() {
        let logs = [
            LogEntry(kind: .unwell, timestamp: F.date(F.daysAgo(5), hour: 9)),
            LogEntry(kind: .travelling, timestamp: F.date(F.daysAgo(2), hour: 9)),
            LogEntry(kind: .mood, timestamp: F.date(F.daysAgo(8), hour: 9), scale: 3),
        ]
        let days = (0...10).map(F.daysAgo)
        let excluded = ExcludedDays.build(logs: logs, metrics: DailyMetrics(), days: days, calendar: F.utc)
        #expect(excluded.reasons[F.daysAgo(5)] == [.unwell])
        #expect(excluded.reasons[F.daysAgo(4)] == [.unwell])
        #expect(excluded.reasons[F.daysAgo(1)] == [.travelling])
        #expect(!excluded.contains(F.daysAgo(8)))
        #expect(excluded.counts(in: days) == [.unwell: 2, .travelling: 2])
    }

    @Test func temperatureAndHeartRateBothAboveUsualAreLeftOut() {
        var samples: [QuantitySample] = []
        for offset in 1...30 {
            let day = F.daysAgo(offset)
            let raised = offset == 3
            let onlyTemperature = offset == 6
            samples.append(
                F.quantity(.appleSleepingWristTemperature, day: day, value: raised || onlyTemperature ? 36.9 : 36.2))
            samples.append(F.quantity(.restingHeartRate, day: day, value: raised ? 60 : 55))
        }
        let metrics = DailyMetrics.build(HealthDataset(samples: samples), calendar: F.utc)
        let days = (1...30).map(F.daysAgo)
        let excluded = ExcludedDays.build(logs: [], metrics: metrics, days: days, calendar: F.utc)
        #expect(excluded.reasons[F.daysAgo(3)] == [.temperatureAndHeartRateAboveUsual])
        #expect(excluded.reasons[F.daysAgo(2)] == [.temperatureAndHeartRateAboveUsual])
        #expect(!excluded.contains(F.daysAgo(6)))
        #expect(!excluded.contains(F.daysAgo(10)))
    }
}
