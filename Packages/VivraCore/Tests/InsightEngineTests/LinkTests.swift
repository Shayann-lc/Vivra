import Foundation
import Testing
import VivraModel

@testable import InsightEngine

/// Connections on synthetic data with known relationships, and on random data
/// that should give none (PLAN Phase 9, definition of done 1).
@Suite struct LinkTests {
    typealias F = Fixtures

    private func links(_ data: Synthetic, excluded: ExcludedDays = ExcludedDays()) -> [LinkResult] {
        LinkFinder.links(LinkFinder.checks(metrics: data.metrics, excluded: excluded, today: F.today, calendar: F.utc))
    }

    private func shown(_ links: [LinkResult]) -> [LinkResult] { links.filter { $0.goesAlongWith == nil } }

    @Test func aSameDayLinkIsFound() {
        var data = Synthetic(seed: 1)
        data.noise()
        let steps = data.values(.steps)
        data.add(to: .mood) { index in ((steps[index] ?? 8_500) - 8_500) / 2_000 * 0.6 }
        // Mood is a 1–5 scale.
        data.set(.mood, data.values(.mood).map { $0.map { min(5, max(1, $0.rounded())) } })
        let found = shown(links(data))
        let link = try! #require(found.first { $0.behaviour == .steps && $0.outcome == .mood })
        #expect(link.lag == 0)
        #expect(link.r > 0)
        #expect(link.highGroupMedianY > link.lowGroupMedianY)
    }

    @Test func aNextDayLinkIsFoundAtTheRightDelay() {
        var data = Synthetic(seed: 2)
        data.noise()
        let drinks = data.values(.alcohol)
        data.add(to: .heartRateVariability) { index in index > 0 ? -6 * (drinks[index - 1] ?? 0) : 0 }
        let found = shown(links(data))
        let link = try! #require(found.first { $0.behaviour == .alcohol && $0.outcome == .heartRateVariability })
        #expect(link.lag == 1)
        #expect(link.r < 0)
        #expect(link.split == .noneVersusSome)
        #expect(link.confidence == .high)
    }

    @Test func aThreeDayDelayIsFound() {
        var data = Synthetic(seed: 3)
        data.noise()
        let load = data.values(.trainingLoad)
        data.add(to: .restingHeartRate) { index in index >= 3 ? 0.006 * (load[index - 3] ?? 0) : 0 }
        let found = shown(links(data))
        let link = try! #require(found.first { $0.behaviour == .trainingLoad && $0.outcome == .restingHeartRate })
        #expect(link.lag == 3)
        #expect(link.r > 0)
    }

    @Test func aWeekdayPatternIsNotALink() {
        // Caffeine is higher on weekdays and sleep is shorter on weekdays, but
        // within a weekday they're unrelated.
        var data = Synthetic(seed: 4)
        data.noise()
        let weekend = data.days.map(data.isWeekend)
        data.add(to: .caffeine) { index in weekend[index] ? -150 : 150 }
        data.add(to: .sleepDuration) { index in weekend[index] ? 1.2 * 3600 : 0 }
        let found = links(data)
        #expect(!found.contains { $0.behaviour == .caffeine && $0.outcome == .sleepDuration })
    }

    @Test func aLinkHiddenByTheWeekdayPatternIsFound() {
        // Longer nights go with higher HRV, but weekend nights are long and
        // come with drinks and lower HRV, which hides it in the raw values.
        var data = Synthetic(seed: 5)
        data.noise()
        let weekend = data.days.map(data.isWeekend)
        let sleep = data.values(.sleepDuration)
        data.add(to: .heartRateVariability) { index in
            ((sleep[index] ?? 7.2 * 3600) - 7.2 * 3600) / 3600 * 6 + (weekend[index] ? -9 : 0)
        }
        let found = shown(links(data))
        let link = try! #require(
            found.first { $0.behaviour == .sleepDuration && $0.outcome == .heartRateVariability })
        #expect(link.lag == 0)
        #expect(link.r > 0)
    }

    @Test func overlappingBehavioursAreShownTogether() {
        // Drinks come with late bedtimes; HRV follows bedtime only.
        var data = Synthetic(seed: 6)
        data.noise()
        let drinks = data.values(.alcohol)
        // Bedtime on the morning after a drinking day is later.
        data.add(to: .bedtime) { index in index > 0 && (drinks[index - 1] ?? 0) > 0 ? 1.2 * 3600 : 0 }
        data.setBedtimeChange()
        let bedtime = data.values(.bedtime)
        data.add(to: .heartRateVariability) { index in -((bedtime[index] ?? -3600) + 3600) / 3600 * 7 }
        let all = links(data)
        let bedtimeLink = try! #require(
            all.first { $0.behaviour == .bedtime && $0.outcome == .heartRateVariability })
        #expect(bedtimeLink.goesAlongWith == nil)
        #expect(bedtimeLink.lag == 0)
        let alcohol = try! #require(
            all.first { $0.behaviour == .alcohol && $0.outcome == .heartRateVariability })
        #expect(alcohol.goesAlongWith == .bedtime)
        #expect(bedtimeLink.overlapping.contains(.alcohol))
    }

    @Test func leftOutDaysAreNotCompared() {
        var data = Synthetic(seed: 7)
        data.noise()
        // Huge HRV drops on a few days after drinks, all marked unwell.
        let drinks = data.values(.alcohol)
        var unwell: [Day: Set<ExclusionReason>] = [:]
        for (index, day) in data.days.enumerated() where index > 0 && (drinks[index - 1] ?? 0) > 0 {
            unwell[day] = [.unwell]
        }
        data.add(to: .heartRateVariability) { index in index > 0 && (drinks[index - 1] ?? 0) > 0 ? -25 : 0 }
        let excluded = ExcludedDays(reasons: unwell)
        #expect(!links(data, excluded: excluded).contains { $0.behaviour == .alcohol })
        #expect(links(data).contains { $0.behaviour == .alcohol && $0.outcome == .heartRateVariability })
    }

    @Test func linksAreTraceableToTheirDays() {
        var data = Synthetic(seed: 2)
        data.noise()
        let drinks = data.values(.alcohol)
        data.add(to: .heartRateVariability) { index in index > 0 ? -6 * (drinks[index - 1] ?? 0) : 0 }
        for link in links(data) {
            let lowY = link.lowDays.map { data.metrics.value(link.outcome, on: F.utc.adding(days: link.lag, to: $0))! }
            let highY = link.highDays.map {
                data.metrics.value(link.outcome, on: F.utc.adding(days: link.lag, to: $0))!
            }
            #expect(Statistics.median(lowY) == link.lowGroupMedianY)
            #expect(Statistics.median(highY) == link.highGroupMedianY)
            #expect(link.lowDays.map { data.metrics.value(link.behaviour, on: $0)! }.max() == link.lowGroupMaxX)
            #expect(link.highDays.map { data.metrics.value(link.behaviour, on: $0)! }.min() == link.highGroupMinX)
        }
    }

    /// Fixed seeds in CI: random data gives no links.
    @Test(arguments: 100...109)
    func randomDataGivesNoLinks(seed: UInt64) {
        var data = Synthetic(seed: seed)
        data.noise()
        #expect(links(data).isEmpty)
    }

    /// Across 100 more seeds, at most 5% of random datasets give any link.
    @Test(.enabled(if: LongScans.enabled, "100-seed scan: runs in the Linux CI job"))
    func randomDataRarelyGivesLinks() {
        let withLinks = (1_000..<1_100).filter { seed in
            var data = Synthetic(seed: UInt64(seed))
            data.noise()
            return !links(data).isEmpty
        }
        #expect(withLinks.count <= 5, "Seeds with links: \(withLinks)")
    }

    @Test func missingMeasuresAreReported() {
        var data = Synthetic(seed: 8)
        data.set(.steps, data.days.map { _ in 8_000 })
        let checks = LinkFinder.checks(metrics: data.metrics, excluded: ExcludedDays(), today: F.today, calendar: F.utc)
        let stepsMood = try! #require(checks.first { $0.pair.behaviour == .steps && $0.pair.outcome == .mood })
        #expect(stepsMood.status == .notRecorded(.mood))
        let alcohol = try! #require(checks.first { $0.pair.behaviour == .alcohol && $0.pair.outcome == .mood })
        #expect(alcohol.status == .notRecorded(.alcohol))
    }

    @Test func lagsKeepTheBehaviourBeforeTheOutcome() {
        let pair = { (b: Metric, o: Metric) in LinkCatalog.pairs.first { $0.behaviour == b && $0.outcome == o }! }
        #expect(pair(.alcohol, .heartRateVariability).lags == 1...7)
        #expect(pair(.sleepDuration, .heartRateVariability).lags == 0...7)
        #expect(pair(.steps, .mood).lags == 0...7)
        #expect(pair(.bedtime, .sleepDuration).lags == 1...7)
        #expect(!LinkCatalog.pairs.contains { $0.behaviour == $0.outcome })
    }
}

@Suite struct WeightLinkTests {
    typealias F = Fixtures

    @Test func weeklyIntakeAndTheNextWeeksWeightChange() {
        var data = Synthetic(seed: 21)
        data.noise()
        // Food energy shifts from week to week, and weight follows each day's intake.
        let weeklyShift = (0..<20).map { _ in data.normal() * 400 }
        data.add(to: .dietaryEnergy) { index in weeklyShift[index / 7] }
        let energy = data.values(.dietaryEnergy)
        var weight = 80.0
        var weights: [Double?] = []
        for index in data.days.indices {
            weight += ((energy[index] ?? 2_100) - 2_100) / 3_000
            weights.append(weight + data.normal() * 0.1)
        }
        data.set(.weight, weights)
        let checks = LinkFinder.checks(metrics: data.metrics, excluded: ExcludedDays(), today: F.today, calendar: F.utc)
        let link = try! #require(checks.first { $0.pair.id == "link.dietaryEnergy.weight" }?.status.result)
        #expect(link.weekly)
        #expect(link.r > 0)
        #expect(link.highGroupMedianY > link.lowGroupMedianY)
    }

    @Test func randomWeightGivesNoWeeklyLink() {
        for seed in 200..<210 {
            var data = Synthetic(seed: UInt64(seed))
            data.noise()
            data.set(.weight, data.days.indices.map { _ in 80 + data.normal() * 0.4 })
            let checks = LinkFinder.checks(
                metrics: data.metrics, excluded: ExcludedDays(), today: F.today, calendar: F.utc)
            #expect(!checks.contains { $0.pair.outcome == .weight && $0.status.result != nil })
        }
    }
}
