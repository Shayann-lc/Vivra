import Foundation
import Testing
import VivraModel

@testable import InsightEngine

/// Changes and their explanations on synthetic data (PLAN Phase 9).
@Suite struct ChangeTests {
    typealias F = Fixtures

    private func changes(_ data: Synthetic) -> [MeasureChange] {
        ChangeFinder.changes(metrics: data.metrics, excluded: ExcludedDays(), today: F.today, calendar: F.utc)
    }

    /// Flat noise with weekday patterns, without the slow drift.
    private func flat(seed: UInt64) -> Synthetic {
        var data = Synthetic(seed: seed)
        data.noise()
        for metric in [Metric.heartRateVariability, .restingHeartRate, .weight] {
            data.set(metric, data.days.map { _ in nil })
        }
        data.set(.heartRateVariability, data.days.map { _ in 52 + data.normal() * 5 })
        data.set(.restingHeartRate, data.days.map { _ in 56 + data.normal() * 1.5 })
        return data
    }

    @Test func aTurningPointIsDatedAndMeasured() {
        var data = flat(seed: 31)
        let count = data.dayCount
        data.add(to: .heartRateVariability) { index in index >= count - 21 ? -9 : 0 }
        let change = try! #require(changes(data).first { $0.metric == .heartRateVariability })
        #expect(change.kind == .turningPoint)
        #expect(change.after < change.before)
        let onset = F.utc.calendar.dateComponents(
            [.day], from: F.utc.start(of: change.afterFirst), to: F.utc.start(of: F.today)
        ).day!
        #expect((16...26).contains(onset))
        #expect(change.daysBeyondUsual >= 10)
        #expect(change.percent! < -10)
    }

    @Test func aSteadyDriftIsGradual() {
        var data = flat(seed: 32)
        data.set(.weight, data.days.indices.map { index in 82 - Double(index) * 0.03 + data.normal() * 0.25 })
        let change = try! #require(changes(data).first { $0.metric == .weight })
        #expect(change.kind == .gradual)
        #expect(change.after < change.before)
    }

    @Test func aRecentWeekIsAShift() {
        var data = flat(seed: 33)
        let count = data.dayCount
        data.add(to: .restingHeartRate) { index in index >= count - 7 ? 5 : 0 }
        let change = try! #require(changes(data).first { $0.metric == .restingHeartRate })
        #expect([ChangeKind.recentWeek, .turningPoint].contains(change.kind))
        #expect(change.after > change.before)
    }

    @Test func flatDataHasNoChanges() {
        for seed in 300..<305 {
            let data = flat(seed: UInt64(seed))
            #expect(!changes(data).contains { [.heartRateVariability, .restingHeartRate].contains($0.metric) })
        }
    }

    /// The diagnosis story: bedtime drifts later over three weeks, HRV
    /// follows bedtime, training stays the same.
    @Test func aChangeIsExplainedByWhatMovedWithIt() {
        var data = flat(seed: 34)
        let count = data.dayCount
        // Training on the same four days every week.
        data.set(.trainingLoad, data.days.map { day in [2, 3, 5, 7].contains(data.weekday(day)) ? 400 : 0 })
        data.set(
            .bedtime,
            data.days.indices.map { index in
                let drift = index >= count - 21 ? Double(index - (count - 21)) / 21 * 0.9 * 3600 : 0
                return -1.2 * 3600 + drift + data.normal() * 0.4 * 3600
            })
        data.setBedtimeChange()
        let bedtime = data.values(.bedtime)
        data.add(to: .heartRateVariability) { index in -((bedtime[index] ?? -4320) + 4320) / 3600 * 8 }
        let change = try! #require(changes(data).first { $0.metric == .heartRateVariability })
        #expect(change.after < change.before)

        let checks = LinkFinder.checks(metrics: data.metrics, excluded: ExcludedDays(), today: F.today, calendar: F.utc)
        let explained = ChangeExplainer.explain(
            change, metrics: data.metrics, excluded: ExcludedDays(), checks: checks, today: F.today, calendar: F.utc)
        let bedtimeShift = try! #require(explained.alongside.first)
        #expect(bedtimeShift.metric == .bedtime)
        #expect(bedtimeShift.after > bedtimeShift.before)
        #expect(explained.steady.contains { $0.metric == .trainingLoad })
        #expect(!explained.alongside.contains { $0.metric == .trainingLoad })

        let conditional = try! #require(explained.conditional)
        #expect(conditional.behaviour == .bedtime)
        #expect(conditional.atOrBelow)
        // Traceable: the counts come from the listed days.
        let inUsual = conditional.metDays.count { day in
            data.metrics.value(.heartRateVariability, on: F.utc.adding(days: conditional.lag, to: day))!
                >= change.usualLow
        }
        #expect(inUsual == conditional.metInUsual)
        #expect(conditional.metDays.allSatisfy { data.metrics.value(.bedtime, on: $0)! <= conditional.threshold })
    }

    @Test func randomBehavioursDontExplainAChange() {
        var explainedCount = 0
        for seed in 310..<320 {
            var data = flat(seed: UInt64(seed))
            let count = data.dayCount
            data.add(to: .heartRateVariability) { index in index >= count - 21 ? -9 : 0 }
            guard let change = changes(data).first(where: { $0.metric == .heartRateVariability }) else { continue }
            let checks = LinkFinder.checks(
                metrics: data.metrics, excluded: ExcludedDays(), today: F.today, calendar: F.utc)
            let explained = ChangeExplainer.explain(
                change, metrics: data.metrics, excluded: ExcludedDays(), checks: checks, today: F.today,
                calendar: F.utc)
            if !explained.alongside.isEmpty { explainedCount += 1 }
        }
        #expect(explainedCount <= 1)
    }

    @Test func friendlyThresholdsAreRound() {
        #expect(ChangeExplainer.friendly(-0.9 * 3600, .bedtime, roundUp: true) == -0.75 * 3600)
        #expect(ChangeExplainer.friendly(8_730, .steps, roundUp: false) == 8_500)
        #expect(ChangeExplainer.friendly(2_130, .dietaryEnergy, roundUp: true) == 2_150)
    }
}
