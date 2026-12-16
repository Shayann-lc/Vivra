import Foundation
import Testing
import VivraModel

@testable import InsightEngine

/// Insights: the bar, the trace, ranking, memory and the weekly story (PLAN
/// Phase 9).
@Suite struct InsightTests {
    typealias F = Fixtures

    static func analysis(_ data: Synthetic) -> InsightAnalysis {
        InsightAnalysis.build(metrics: data.metrics, logs: [], today: F.today, calendar: F.utc)
    }

    /// The diagnosis story: bedtime drifts later over the last three weeks and
    /// HRV follows it; alcohol goes with lower HRV the next day; training is
    /// the same every week.
    static func story(seed: UInt64 = 34) -> Synthetic {
        var data = Synthetic(seed: seed)
        data.noise(drift: false)
        let count = data.dayCount
        data.set(.trainingLoad, data.days.map { day in [2, 3, 5, 7].contains(data.weekday(day)) ? 400 : 0 })
        data.set(
            .bedtime,
            data.days.indices.map { index in
                let drift = index >= count - 21 ? Double(index - (count - 21)) / 21 * 1.1 * 3600 : 0
                return -1.2 * 3600 + drift + data.normal() * 0.3 * 3600
            })
        data.setBedtimeChange()
        let bedtime = data.values(.bedtime)
        let alcohol = data.values(.alcohol)
        data.set(
            .heartRateVariability,
            data.days.indices.map { index in
                let late = ((bedtime[index] ?? -4320) + 4320) / 3600 * 10
                let drinks = index > 0 ? (alcohol[index - 1] ?? 0) * 3 : 0
                return 52 - late - drinks + data.normal() * 2.5
            })
        data.set(.restingHeartRate, data.days.map { _ in 56 + data.normal() * 1.5 })
        return data
    }

    @Test func theStoryIsTold() throws {
        let data = Self.story()
        let analysis = Self.analysis(data)
        let report = InsightReports.weekly(analysis, history: .empty)
        let insights = report.findings.compactMap { finding -> Insight? in
            if case .insight(let insight) = finding.detail { return insight }
            return nil
        }
        #expect(insights.count <= InsightReports.maximumThreads)
        #expect(insights.allSatisfy(InsightBar.passes))
        #expect(insights.allSatisfy { $0.status == .new })

        let hrv = try #require(insights.first { $0.fingerprint == "change.heartRateVariability.down" })
        let explained = try #require(hrv.explainedChange)
        #expect(explained.alongside.first?.metric == .bedtime)
        #expect(explained.steady.contains { $0.metric == .trainingLoad })
        #expect(!hrv.significance.isEmpty)

        let alcohol = try #require(analysis.connections.first { $0.fingerprint == "link.alcohol.heartRateVariability" })
        #expect(alcohol.link?.lag == 1)
        #expect(alcohol.experiment?.kind == .alcoholFreeDays)
        #expect(alcohol.experiment?.threshold == 0)
    }

    // MARK: Nothing from noise

    @Test(arguments: 100..<110)
    func randomDataGivesNoInsight(seed: Int) {
        var data = Synthetic(seed: UInt64(seed))
        data.noise(drift: false)
        let analysis = Self.analysis(data)
        #expect(analysis.insights.isEmpty)
        #expect(InsightReports.weekly(analysis, history: .empty).findings.isEmpty)
        #expect(InsightReports.checkIn(analysis, history: .empty).findings.isEmpty)
        #expect(InsightReports.monthly(analysis, history: .empty).findings.isEmpty)
    }

    /// The share of 100 random people with any shown insight is at most 5%.
    @Test(.enabled(if: LongScans.enabled, "100-seed scan: runs in the Linux CI job"))
    func randomDataRarelyGivesAnInsight() {
        var withInsights = 0
        for seed in 2_000..<2_100 {
            var data = Synthetic(seed: UInt64(seed))
            data.noise(drift: false)
            if !Self.analysis(data).insights.isEmpty { withInsights += 1 }
        }
        #expect(withInsights <= 5)
    }

    // MARK: Trace

    /// Every shown number, rebuilt from the insight's own rows, and every row
    /// checked against the data (PLAN Phase 9, definition of done 3).
    @Test func everyInsightRebuildsFromItsTrace() throws {
        var weight = Synthetic(seed: 21)
        weight.noise()
        let weeklyShift = (0..<20).map { _ in weight.normal() * 400 }
        weight.add(to: .dietaryEnergy) { index in weeklyShift[index / 7] }
        let energy = weight.values(.dietaryEnergy)
        var level = 80.0
        weight.set(
            .weight,
            weight.days.indices.map { index in
                level += ((energy[index] ?? 2_100) - 2_100) / 3_000
                return level + weight.normal() * 0.1
            })

        var checked = 0
        for data in [Self.story(), Self.story(seed: 35), weight] {
            let analysis = Self.analysis(data)
            for insight in analysis.insights + analysis.connections {
                TraceCheck.check(insight, metrics: data.metrics)
                checked += 1
            }
        }
        #expect(checked >= 4)
    }

    // MARK: The bar

    @Test func theBarRejectsWhatFallsShort() throws {
        let analysis = Self.analysis(Self.story())
        let change = try #require(analysis.insights.first { $0.kind == .change })
        #expect(InsightBar.passes(change))

        let noReason = Insight(
            subject: change.subject, supportingLink: change.supportingLink, related: change.related,
            significance: [], experiment: change.experiment, followUp: nil, status: .new, score: 0,
            trace: change.trace)
        #expect(InsightBar.failures(noReason) == [.whyItMatters])

        let noDays = Insight(
            subject: change.subject, supportingLink: change.supportingLink, related: change.related,
            significance: change.significance, experiment: change.experiment, followUp: nil, status: .new, score: 0,
            trace: [])
        #expect(InsightBar.failures(noDays).contains(.showsEvidence))

        let explained = try #require(change.explainedChange)
        let alone = ExplainedChange(
            change: MeasureChange(
                metric: explained.change.metric, kind: .recentWeek, before: explained.change.before,
                after: explained.change.after, beforeFirst: explained.change.beforeFirst,
                beforeLast: explained.change.beforeLast, afterFirst: explained.change.afterFirst,
                afterLast: explained.change.afterLast, beforeDays: explained.change.beforeDays,
                afterDays: explained.change.afterDays, usualLow: explained.change.usualLow,
                usualHigh: explained.change.usualHigh, daysBeyondUsual: explained.change.daysBeyondUsual,
                pValue: explained.change.pValue, adjustedPValue: explained.change.adjustedPValue,
                confidence: explained.change.confidence),
            alongside: [], steady: [], conditional: nil)
        let unexplained = Insight(
            subject: .change(alone), supportingLink: nil, significance: change.significance, experiment: nil,
            followUp: nil, status: .new, score: 0, trace: change.trace)
        #expect(InsightBar.failures(unexplained) == [.beyondOneChart, .connectsOrExplains])

        // An experiment needs a found connection behind it.
        let unsupported = Insight(
            subject: .change(alone), supportingLink: nil, significance: change.significance,
            experiment: Experiment(
                kind: .moreSteps, behaviour: .steps, outcome: .mood, threshold: 9_000, atOrBelow: false, lag: 0),
            followUp: nil, status: .new, score: 0, trace: change.trace)
        #expect(InsightBar.failures(unsupported).contains(.whyItMatters))
    }

    // MARK: Ranking and memory

    @Test func aShownInsightRepeatsOnlyWhenItChanged() throws {
        let analysis = Self.analysis(Self.story())
        let first = InsightReports.weekly(analysis, history: .empty)
        #expect(!first.findings.isEmpty)
        let lastWeek = F.utc.adding(days: -8, to: F.today)
        let history = InsightHistory(reports: [(.weekly, lastWeek, first.findings)])
        let second = InsightReports.weekly(analysis, history: history)

        // Nothing changed, so no thread is new again; each comes back as an update.
        let insights = second.findings.filter {
            if case .insight = $0.detail { return true }
            return false
        }
        #expect(insights.isEmpty)
        let updates = second.findings.compactMap { finding -> ThreadUpdate? in
            if case .threadUpdate(let update) = finding.detail { return update }
            return nil
        }
        #expect(updates.count == first.findings.count)
        #expect(updates.allSatisfy { $0.shownOn == lastWeek })
        for update in updates {
            TraceCheck.check(update, metrics: Self.story().metrics)
        }

        // The check-in doesn't repeat what any summary showed.
        #expect(
            InsightReports.checkIn(analysis, history: history).findings.allSatisfy { finding in
                !first.findings.contains { $0.id == finding.id }
            })
        // Making the same weekly summary again replaces it rather than following it up.
        let again = InsightReports.weekly(
            analysis,
            history: InsightHistory(reports: [(.weekly, F.utc.adding(days: -1, to: F.today), first.findings)]))
        #expect(again.findings.map(\.id) == first.findings.map(\.id))
    }

    @Test func changedEnoughMeansDirectionConfidenceOrAQuarter() throws {
        let analysis = Self.analysis(Self.story())
        let insight = try #require(analysis.insights.first { $0.kind == .change })
        #expect(!InsightRanking.changedEnough(insight, since: insight))
        let explained = try #require(insight.explainedChange)
        func scaled(_ factor: Double, confidence: Confidence? = nil) -> Insight {
            let change = explained.change
            let moved = MeasureChange(
                metric: change.metric, kind: change.kind, before: change.before,
                after: change.before + change.difference * factor, beforeFirst: change.beforeFirst,
                beforeLast: change.beforeLast, afterFirst: change.afterFirst, afterLast: change.afterLast,
                beforeDays: change.beforeDays, afterDays: change.afterDays, usualLow: change.usualLow,
                usualHigh: change.usualHigh, daysBeyondUsual: change.daysBeyondUsual, pValue: change.pValue,
                adjustedPValue: change.adjustedPValue, confidence: confidence ?? change.confidence)
            return Insight(
                subject: .change(
                    ExplainedChange(
                        change: moved, alongside: explained.alongside, steady: explained.steady,
                        conditional: explained.conditional)),
                supportingLink: nil, significance: insight.significance, experiment: nil, followUp: nil,
                status: .new, score: 0, trace: [])
        }
        #expect(!InsightRanking.changedEnough(scaled(1.2), since: insight))
        #expect(InsightRanking.changedEnough(scaled(1.3), since: insight))
        #expect(InsightRanking.changedEnough(scaled(0.7), since: insight))
        let other: Confidence = insight.confidence == .high ? .medium : .high
        #expect(InsightRanking.changedEnough(scaled(1, confidence: other), since: insight))
    }

    @Test func scoresWeighSurpriseSizeAndSomethingToTry() throws {
        let analysis = Self.analysis(Self.story())
        let insight = try #require(analysis.insights.first)
        let new = InsightRanking.score(insight, seenBefore: false)
        let seen = InsightRanking.score(insight, seenBefore: true)
        #expect(abs((new - seen) - 0.2) < 1e-9)
        #expect(new <= 1)
        #expect(analysis.insights.map(\.score) == analysis.insights.map(\.score).sorted(by: >))
    }

    @Test func anExperimentIsFollowedUp() throws {
        let data = Self.story()
        let analysis = Self.analysis(data)
        let experiment = Experiment(
            kind: .alcoholFreeDays, behaviour: .alcohol, outcome: .heartRateVariability, threshold: 0,
            atOrBelow: true, lag: 1)
        let since = F.utc.adding(days: -8, to: F.today)
        let followUp = try #require(InsightReports.followUp(experiment, since: since, analysis: analysis))
        #expect(followUp.first == F.utc.adding(days: -7, to: F.today))
        #expect(followUp.last == F.utc.adding(days: -1, to: F.today))
        let days = (1...7).map { F.utc.adding(days: -$0, to: F.today) }
        #expect(followUp.days == days.count { data.metrics.value(.alcohol, on: $0) != nil })
        #expect(followUp.metDays == days.count { data.metrics.value(.alcohol, on: $0) == 0 })
        // Offered yesterday: nothing to look back on yet.
        #expect(
            InsightReports.followUp(experiment, since: F.utc.adding(days: -1, to: F.today), analysis: analysis)
                == nil)
    }

    @Test func historyReadsInsightsBackFromSavedFindings() throws {
        let analysis = Self.analysis(Self.story())
        let report = InsightReports.weekly(analysis, history: .empty)
        let data = try JSONEncoder().encode(report.findings)
        let decoded = try JSONDecoder().decode([Finding].self, from: data)
        #expect(decoded == report.findings)
        let history = InsightHistory(reports: [(.weekly, report.periodEnd, decoded)])
        #expect(history.lastWeekly?.insights.count == report.findings.count)
        for finding in report.findings { #expect(history.seen(finding.id)) }
    }
}

/// Rebuilds an insight's numbers from its trace rows.
enum TraceCheck {
    typealias F = Fixtures

    static func median(_ values: [Double]) -> Double? { Statistics.median(values) }

    static func close(_ a: Double?, _ b: Double, _ what: String) {
        #expect(a != nil && abs(a! - b) < 1e-6, "\(what): \(String(describing: a)) against \(b)")
    }

    static func check(_ insight: Insight, metrics: DailyMetrics) {
        let window = LinkFinder.window(today: F.today, calendar: F.utc)
        // Every daily row is the value on that day.
        let weeklyGroupRows: Set<TraceRow.Role> = [.lowBehaviour, .highBehaviour, .lowOutcome, .highOutcome]
        for row in insight.trace {
            let isWeeklyGroup =
                weeklyGroupRows.contains(row.role)
                && (insight.link?.weekly == true && row.link == insight.link?.id)
            if !isWeeklyGroup { close(metrics.value(row.metric, on: row.day), row.value, "\(row.role) \(row.day)") }
        }
        for link in [insight.link].compactMap({ $0 }) + insight.related {
            checkLink(link, rows: insight.trace.filter { $0.link == link.id }, window: window)
        }
        if let explained = insight.explainedChange {
            checkChange(explained, insight: insight, window: window)
        }
        for significance in insight.significance {
            switch significance {
            case .consistent(let days, let of):
                let link = insight.link!
                let high = insight.trace.filter { $0.role == .highOutcome && $0.link == link.id }.map(\.value)
                #expect(of == high.count)
                #expect(
                    days
                        == high.count {
                            link.difference > 0 ? $0 > link.lowGroupMedianY : $0 < link.lowGroupMedianY
                        })
            case .beyondUsual(let days, let of):
                let change = insight.explainedChange!.change
                #expect(days == change.daysBeyondUsual && of == change.afterDays)
            case .extremeWeek(let lowest, _):
                let series = insight.trace.filter { $0.role == .series }
                let byDay = Dictionary(uniqueKeysWithValues: series.map { ($0.day, $0.value) })
                let last = median((window.count - 7..<window.count).compactMap { byDay[window[$0]] })!
                for end in 6..<(window.count - 1) {
                    let values = (end - 6...end).compactMap { byDay[window[$0]] }
                    guard values.count >= 4 else { continue }
                    #expect(lowest ? median(values)! > last : median(values)! < last)
                }
            case .lasting, .bothHalves:
                break
            }
        }
    }

    static func checkLink(_ link: LinkResult, rows: [TraceRow], window: [Day]) {
        func values(_ role: TraceRow.Role) -> [Double] { rows.filter { $0.role == role }.map(\.value) }
        close(median(values(.lowOutcome)), link.lowGroupMedianY, "\(link.id) low median")
        close(median(values(.highOutcome)), link.highGroupMedianY, "\(link.id) high median")
        close(values(.lowBehaviour).max(), link.lowGroupMaxX, "\(link.id) low max")
        close(values(.highBehaviour).min(), link.highGroupMinX, "\(link.id) high min")
        #expect(values(.lowOutcome).count == link.lowDays.count)
        #expect(values(.highOutcome).count == link.highDays.count)
        guard link.weekly else {
            for role in [TraceRow.Role.lowBehaviour, .highBehaviour] {
                let outcomeRole: TraceRow.Role = role == .lowBehaviour ? .lowOutcome : .highOutcome
                let behaviourDays = rows.filter { $0.role == role }.map(\.day)
                let outcomeDays = rows.filter { $0.role == outcomeRole }.map(\.day)
                #expect(outcomeDays == behaviourDays.map { F.utc.adding(days: link.lag, to: $0) })
            }
            #expect(rows.filter { $0.role == .lowBehaviour }.map(\.day) == link.lowDays)
            return
        }
        // Weekly: each group row's mean and change, from the daily rows.
        let behaviour = Dictionary(
            uniqueKeysWithValues: rows.filter { $0.role == .weekBehaviour }.map { ($0.day, $0.value) })
        let weight = Dictionary(
            uniqueKeysWithValues: rows.filter { $0.role == .weekOutcome }.map { ($0.day, $0.value) })
        for (behaviourRole, outcomeRole) in [
            (TraceRow.Role.lowBehaviour, TraceRow.Role.lowOutcome), (.highBehaviour, .highOutcome),
        ] {
            for row in rows where row.role == behaviourRole {
                let position = window.firstIndex(of: row.day)!
                let week = (position - 3) / 7
                let mean = Statistics.mean(
                    window[position..<min(position + 7, window.count)].compactMap { behaviour[$0] })
                close(mean, row.value, "weekly mean \(row.day)")
                let start = median(window[(week * 7)..<(week * 7 + 7)].compactMap { weight[$0] })!
                let end = median(
                    window[((week + 1) * 7)..<min((week + 2) * 7, window.count)].compactMap { weight[$0] })!
                let change = rows.first { $0.role == outcomeRole && $0.day == row.day }!
                close(end - start, change.value, "weekly change \(row.day)")
            }
        }
    }

    static func checkChange(_ explained: ExplainedChange, insight: Insight, window: [Day]) {
        let change = explained.change
        let rows = insight.trace.filter { $0.link == nil }
        let before = rows.filter { $0.role == .before }.map(\.value)
        let after = rows.filter { $0.role == .after }.map(\.value)
        #expect(before.count == change.beforeDays && after.count == change.afterDays)
        if change.kind == .gradual {
            let series = Dictionary(
                uniqueKeysWithValues: rows.filter { $0.role == .series }.map { ($0.day, $0.value) })
            var weekly: [(x: Double, y: Double)] = []
            for week in 0..<(window.count / 7) {
                let values = window[(week * 7)..<(week * 7 + 7)].compactMap { series[$0] }
                if values.count >= 3 { weekly.append((Double(week), median(values)!)) }
            }
            let line = Statistics.theilSen(weekly)!
            close(line.intercept, change.before, "gradual start")
            close(line.intercept + line.slope * Double(window.count / 7 - 1), change.after, "gradual end")
        } else {
            close(median(before), change.before, "before median")
            close(median(after), change.after, "after median")
        }
        let sorted = before.sorted()
        close(Statistics.percentile(sorted, 0.25), change.usualLow, "usual low")
        close(Statistics.percentile(sorted, 0.75), change.usualHigh, "usual high")
        #expect(change.daysBeyondUsual == after.count { change.isUp ? $0 > change.usualHigh : $0 < change.usualLow })

        for shift in explained.alongside + explained.steady {
            let summary = shift.usesMean ? Statistics.mean : Statistics.median
            let b = rows.filter { $0.role == .behaviourBefore && $0.metric == shift.metric }.map(\.value)
            let a = rows.filter { $0.role == .behaviourAfter && $0.metric == shift.metric }.map(\.value)
            close(summary(b), shift.before, "\(shift.metric) before")
            close(summary(a), shift.after, "\(shift.metric) after")
        }
        if let count = explained.conditional {
            func inUsual(_ value: Double) -> Bool { change.isUp ? value <= change.usualHigh : value >= change.usualLow }
            let met = rows.filter { $0.role == .conditionMetOutcome }.map(\.value)
            let other = rows.filter { $0.role == .conditionOtherOutcome }.map(\.value)
            #expect(met.count == count.metDays.count && other.count == count.otherDays.count)
            #expect(met.count(where: inUsual) == count.metInUsual)
            #expect(other.count(where: inUsual) == count.otherInUsual)
            let metX = rows.filter { $0.role == .conditionMetBehaviour }.map(\.value)
            #expect(metX.allSatisfy { count.atOrBelow ? $0 <= count.threshold : $0 >= count.threshold })
        }
    }

    static func check(_ update: ThreadUpdate, metrics: DailyMetrics) {
        for row in update.trace { close(metrics.value(row.metric, on: row.day), row.value, "\(row.role) \(row.day)") }
        if let median = update.recentMedian {
            close(Self.median(update.trace.filter { $0.role == .recent }.map(\.value)), median, "recent median")
        }
        if let followUp = update.followUp {
            let behaviour = update.trace.filter { $0.role == .followUpBehaviour }
            #expect(behaviour.count == followUp.days)
            #expect(behaviour.count { followUp.experiment.isMet($0.value) } == followUp.metDays)
        }
    }
}
