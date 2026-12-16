import Foundation
import SyncCore
import Testing
import VivraModel

@testable import InsightEngine

/// The Connections screen: every daily Phase 9 check, found or not, with the
/// same correction as summaries and Patterns (PLAN Phase 9).
@Suite struct ConnectionsTests {
    typealias F = Fixtures

    private func board(_ dataset: HealthDataset) -> ConnectionBoard {
        ConnectionBoard.build(dataset, clock: F.clock, calendar: F.utc, sourcePolicy: F.ownPolicy)
    }

    private func analysis(_ dataset: HealthDataset) -> InsightAnalysis {
        InsightAnalysis.build(dataset, clock: F.clock, calendar: F.utc, sourcePolicy: F.ownPolicy)
    }

    private func analysis(_ data: Synthetic) -> InsightAnalysis {
        InsightAnalysis.build(metrics: data.metrics, logs: [], today: F.today, calendar: F.utc)
    }

    /// The dataset the app would load from the store for sample data.
    private static func sampleDataset(seed: UInt64) -> HealthDataset {
        let data = SampleData.generate(now: F.now, calendar: F.utc, days: 90, seed: seed)
        let batches = data.batches.map(\.batch)
        let quantities = batches.flatMap(\.quantitySamples)
        return HealthDataset(
            sleepIntervals: batches.flatMap(\.sleepIntervals),
            samples: quantities.filter { HealthDataset.averageKinds.contains($0.kind) },
            dailySourceTotals: .totals(from: quantities, calendar: F.utc),
            workouts: batches.flatMap(\.workouts),
            logs: data.logs
        )
    }

    /// The analyses the board is checked against: sample data, the Phase 9
    /// story (which has links at delays of 0 and 1 day) and random data.
    private func analyses() -> [(String, InsightAnalysis)] {
        var random = Synthetic(seed: 105)
        random.noise(drift: false)
        return [2026, 1, 2, 3].map { ("sample \($0)", analysis(Self.sampleDataset(seed: $0))) }
            + [("story 34", analysis(InsightTests.story())), ("story 35", analysis(InsightTests.story(seed: 35)))]
            + [("random 105", analysis(random))]
    }

    // MARK: Rows

    @Test func hasOneRowPerDailyCheck() {
        let ids = board(F.dataset()).rows.map(\.id)
        #expect(ids.count == 71)
        #expect(Set(ids) == Set(LinkCatalog.pairs.map(\.id)))
        #expect(Set(ids).count == ids.count)
        #expect(!ids.contains { $0.hasSuffix(".weight") })
        #expect(Set(ConnectionBoard.behaviourOrder) == Set(LinkCatalog.behaviours))
        #expect(Set(ConnectionBoard.outcomeOrder) == Set(LinkCatalog.outcomes))
    }

    /// A found row is exactly a daily connection summaries and Patterns show:
    /// the same ID and the same numbers, after the same correction.
    @Test func foundRowsAreTheConnectionsPatternsShows() throws {
        var foundAny = false
        for (name, analysis) in analyses() {
            let board = ConnectionBoard.build(analysis)
            let shown = InsightList.build(analysis).compactMap { finding -> Insight? in
                guard case .insight(let insight) = finding.detail, let link = insight.link, !link.weekly else {
                    return nil
                }
                return insight
            }
            let found = board.found.compactMap { row -> Insight? in
                guard case .insight(let insight) = row.status.finding?.detail else { return nil }
                return insight
            }
            #expect(found.map(\.id).sorted() == shown.map(\.id).sorted(), "\(name)")
            for insight in found {
                let match = try #require(shown.first { $0.id == insight.id }, "\(name) \(insight.id)")
                #expect(insight.link == match.link, "\(name) \(insight.id)")
                #expect(insight.subject == match.subject, "\(name) \(insight.id)")
            }
            foundAny = foundAny || !found.isEmpty
        }
        #expect(foundAny)
    }

    /// The story's alcohol link, one day later, is a found row.
    @Test func theStorysLinkIsFound() throws {
        let board = ConnectionBoard.build(analysis(InsightTests.story()))
        let row = try #require(board.row(id: "link.alcohol.heartRateVariability"))
        #expect(row.status.finding != nil)
        #expect(row.lag == 1)
        #expect(row.lags == 1...7)
        #expect(row.comparison.map { $0.moreMedian < $0.lessMedian } == true)
    }

    /// Random data shows no found row (PLAN Phase 9, definition of done 1).
    @Test(arguments: 100..<110)
    func randomDataShowsNoFoundRow(seed: Int) {
        var data = Synthetic(seed: UInt64(seed))
        data.noise(drift: false)
        let board = ConnectionBoard.build(analysis(data))
        #expect(board.rows.count == 71)
        #expect(board.found.isEmpty)
        #expect(board.strongest == nil)
    }

    @Test func orderIsDeterministicAndGroupedByOutcome() {
        for (name, analysis) in analyses() {
            let first = ConnectionBoard.build(analysis)
            #expect(first == ConnectionBoard.build(analysis), "\(name)")
            let positions = first.rows.map { ConnectionBoard.outcomeOrder.firstIndex(of: $0.outcome)! }
            #expect(positions == positions.sorted(), "\(name)")
            for outcome in ConnectionBoard.outcomeOrder {
                let foundFlags = first.rows(outcome: outcome).map { $0.status.finding != nil }
                #expect(foundFlags == foundFlags.sorted { $0 && !$1 }, "\(name) \(outcome)")
            }
            for behaviour in ConnectionBoard.behaviourOrder {
                let outcomes = first.rows(behaviour: behaviour).map(\.outcome)
                #expect(outcomes == ConnectionBoard.outcomeOrder.filter(outcomes.contains), "\(name) \(behaviour)")
            }
        }
    }

    @Test func carriesEachOutcomesUsualRange() throws {
        let board = board(Self.sampleDataset(seed: 2026))
        #expect(board.windowDays == 91)
        let sleep = try #require(board.usual[.sleepDuration])
        #expect(sleep.axisLow <= sleep.low && sleep.low <= sleep.median)
        #expect(sleep.median <= sleep.high && sleep.high <= sleep.axisHigh)
        #expect(sleep.days >= 80 && sleep.days <= 91)
    }

    // MARK: Statuses

    /// Each row says what its check found, except a found link the bar holds
    /// back, which is shown as no clear pattern.
    @Test func statusesFollowTheChecks() throws {
        for (name, analysis) in analyses() {
            let board = ConnectionBoard.build(analysis)
            let shown = Set(analysis.connections.compactMap(\.link?.id))
            for check in analysis.checks where LinkCatalog.pairs.contains(check.pair) {
                let row = try #require(board.row(id: check.pair.id), "\(name) \(check.pair.id)")
                #expect(row.lags == check.pair.lags)
                switch check.status {
                case .found(let link) where shown.contains(link.id):
                    #expect(row.link == link, "\(name) \(row.id)")
                    #expect(row.lag == link.lag)
                case .found(let link):
                    #expect(row.status == .noClearPattern(days: link.pairedDays), "\(name) \(row.id)")
                case .noClearLink(let days):
                    #expect(row.status == .noClearPattern(days: days), "\(name) \(row.id)")
                case .notEnoughVariety(let days):
                    #expect(row.status == .notEnoughVariety(days: days), "\(name) \(row.id)")
                case .needsMoreDays(let have, let need):
                    #expect(row.status == .needsMoreDays(have: have, need: need), "\(name) \(row.id)")
                case .notRecorded(let metric):
                    #expect(row.status == .notRecorded(metric), "\(name) \(row.id)")
                    #expect(!row.isRecorded)
                }
                if row.status.finding == nil {
                    #expect(row.lag == check.pair.lags.lowerBound)
                    #expect(row.latest == nil && row.days == nil && row.comparison == nil && row.sortKey == 0)
                }
            }
        }
    }

    @Test func nothingRecorded() throws {
        let board = board(F.dataset())
        #expect(board.rows.allSatisfy { !$0.isRecorded })
        #expect(board.row(id: "link.sleepDuration.restingHeartRate")?.status == .notRecorded(.sleepDuration))
        #expect(board.row(id: "link.caffeine.sleepDuration")?.status == .notRecorded(.caffeine))
        #expect(board.found.isEmpty)
    }

    /// Steps and nothing else: each outcome is named once, not once a row.
    @Test func whatIsNotRecordedIsListedOnce() throws {
        var data = Synthetic(seed: 8)
        data.set(.steps, data.days.map { _ in Double(8_000 + Int(data.uniform() * 4_000)) })
        let board = ConnectionBoard.build(analysis(data))
        #expect(board.row(id: "link.steps.mood")?.status == .notRecorded(.mood))
        #expect(board.row(id: "link.alcohol.mood")?.status == .notRecorded(.alcohol))
        #expect(ConnectionBoard.notRecorded(board.rows(behaviour: .steps)) == ConnectionBoard.outcomeOrder)
        #expect(
            ConnectionBoard.notRecorded(board.rows(outcome: .mood)) == [
                .sleepDuration, .mood, .bedtime, .bedtimeChange, .alcohol, .caffeine, .exerciseMinutes, .trainingLoad,
                .mindfulMinutes, .dietaryEnergy, .protein, .carbohydrates,
            ])
    }

    @Test func needsMoreDays() throws {
        var data = Synthetic(seed: 9, days: 20)
        data.noise(drift: false)
        let board = ConnectionBoard.build(analysis(data))
        guard case .needsMoreDays(let have, let need) = board.row(id: "link.steps.mood")?.status else {
            Issue.record("Expected needs more days")
            return
        }
        #expect(have < need)
        #expect(need == LinkRules.minimumPairedDays)
        #expect(board.rows.allSatisfy { $0.status.finding == nil })
    }

    /// No drinks at all: one group, so nothing to compare.
    @Test func notEnoughVariety() throws {
        var data = Synthetic(seed: 10)
        data.noise(drift: false)
        data.set(.alcohol, data.days.map { _ in 0 })
        let board = ConnectionBoard.build(analysis(data))
        guard case .notEnoughVariety = board.row(id: "link.alcohol.mood")?.status else {
            Issue.record("Expected not enough variety")
            return
        }
    }

    // MARK: Latest value

    /// The latest value is the behaviour on the day whose outcome is the
    /// latest, and its side follows the link's own groups.
    @Test func latestFollowsTheLink() throws {
        var checked = 0
        for (name, analysis) in analyses() {
            for row in ConnectionBoard.build(analysis).found {
                let link = try #require(row.link)
                let daysAgo = link.lag == 0 && link.behaviour.addsUpThroughTheDay ? 1 : link.lag
                let value = analysis.metrics.value(
                    link.behaviour, on: F.utc.adding(days: -daysAgo, to: analysis.today))
                guard let latest = row.latest else {
                    #expect(
                        value.map { $0 > link.lowGroupMaxX && $0 < link.highGroupMinX } ?? true, "\(name) \(row.id)")
                    continue
                }
                #expect(latest.daysAgo == daysAgo, "\(name) \(row.id)")
                #expect(latest.value == value, "\(name) \(row.id)")
                #expect(
                    latest.side == (latest.value <= link.lowGroupMaxX ? .less : .more), "\(name) \(row.id)")
                if latest.side == .more { #expect(latest.value >= link.highGroupMinX) }
                checked += 1
            }
        }
        #expect(checked > 0)
    }

    // MARK: Days

    /// A found row's days are exactly its link's groups, so they add up to
    /// the numbers on the row.
    @Test func daysMatchTheLink() throws {
        var checked = 0
        for (name, analysis) in analyses() {
            for row in ConnectionBoard.build(analysis).found {
                let link = try #require(row.link)
                let comparison = try #require(row.comparison)
                let days = try #require(row.days, "\(name) \(row.id)")
                let less = days.pairs(in: .less)
                let more = days.pairs(in: .more)
                #expect(less.map(\.behaviourDay) == link.lowDays.sorted(), "\(name) \(row.id)")
                #expect(more.map(\.behaviourDay) == link.highDays.sorted(), "\(name) \(row.id)")
                #expect(less.count == comparison.lessDays && more.count == comparison.moreDays)
                #expect(Statistics.median(less.map(\.outcome)) == comparison.lessMedian, "\(name) \(row.id)")
                #expect(Statistics.median(more.map(\.outcome)) == comparison.moreMedian, "\(name) \(row.id)")
                #expect(less.map(\.behaviour).max() == link.lowGroupMaxX, "\(name) \(row.id)")
                #expect(more.map(\.behaviour).min() == link.highGroupMinX, "\(name) \(row.id)")
                for pair in days.pairs {
                    #expect(pair.outcomeDay == F.utc.adding(days: link.lag, to: pair.behaviourDay))
                    #expect(analysis.metrics.value(link.behaviour, on: pair.behaviourDay) == pair.behaviour)
                    #expect(analysis.metrics.value(link.outcome, on: pair.outcomeDay) == pair.outcome)
                }
                #expect(days.pairs(in: .between).isEmpty)
                #expect(days.timeline.count == ConnectionDays.timelineDays)
                #expect(days.timeline.map(\.day) == days.timeline.map(\.day).sorted())
                #expect(days.timeline.last?.day == F.utc.adding(days: -1, to: analysis.today))
                for day in days.timeline where F.utc.adding(days: link.lag, to: day.day) >= analysis.today {
                    #expect(day.outcome == nil)
                }
                checked += 1
            }
        }
        #expect(checked > 0)
    }

    // MARK: Today

    @Test func strongestIsTheMostConfidentFoundRow() throws {
        let board = ConnectionBoard.build(analysis(InsightTests.story()))
        let strongest = try #require(board.strongest)
        let finding = try #require(strongest.status.finding)
        #expect(board.row(for: finding) == strongest)
        for row in board.found {
            let confidence = try #require(row.comparison?.confidence)
            #expect(confidence <= strongest.comparison!.confidence)
            if confidence == strongest.comparison!.confidence { #expect(row.sortKey <= strongest.sortKey) }
        }
    }
}
