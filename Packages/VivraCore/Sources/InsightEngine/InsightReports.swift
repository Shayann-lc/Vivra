import Foundation
import VivraModel

/// Summaries made of insights that pass the bar (PLAN Phase 9). Each says so
/// when nothing new cleared it, by having no insights. The Phase 1–8
/// builders in Reports.swift stay for the before-and-after evaluation.
public enum InsightReports {
    /// Threads in a weekly story.
    public static let maximumThreads = 3
    /// Insights and thread updates in a monthly summary, each.
    public static let maximumMonthly = 5
    /// The recent days a thread update looks at.
    public static let recentDays = 7
    /// Days a thread shown in a check-in or weekly summary stays in the
    /// monthly summary's list.
    public static let monthDays = 30

    public static func build(
        _ kind: ReportKind,
        dataset: HealthDataset,
        history: InsightHistory,
        clock: any Clock,
        calendar: DayCalendar,
        sourcePolicy: SourcePolicy = .default
    ) -> InsightReport {
        let analysis = InsightAnalysis.build(dataset, clock: clock, calendar: calendar, sourcePolicy: sourcePolicy)
        switch kind {
        case .daily: return checkIn(analysis, history: history)
        case .weekly: return weekly(analysis, history: history)
        case .monthly: return monthly(analysis, history: history)
        case .feelingOff: return feelingOff(analysis)
        }
    }

    // MARK: Reports

    /// The top insight not shown in any summary before (unless it changed
    /// enough), or nothing.
    public static func checkIn(_ analysis: InsightAnalysis, history: InsightHistory) -> InsightReport {
        let history = history.excluding(.daily, endingOn: analysis.today)
        let shown = ranked(analysis, history: history, kinds: Set(ReportKind.allCases)).prefix(1)
        return InsightReport(
            kind: .daily, periodStart: analysis.today, periodEnd: analysis.today,
            findings: shown.map { Finding(id: $0.fingerprint, detail: .insight($0)) })
    }

    /// Up to three threads, then last week's threads that weren't shown again.
    public static func weekly(_ analysis: InsightAnalysis, history: InsightHistory) -> InsightReport {
        let yesterday = analysis.calendar.adding(days: -1, to: analysis.today)
        let history = history.excluding(.weekly, endingOn: yesterday)
        let threads = oneExperimentEach(
            Array(ranked(analysis, history: history, kinds: [.weekly, .monthly]).prefix(maximumThreads)))
        let shown = Set(threads.map(\.fingerprint))
        var updates: [ThreadUpdate] = []
        if let last = history.lastWeekly {
            let followed =
                last.insights
                + last.updates.filter { $0.status == .continuing || $0.status == .easing }.map(\.previous)
            for previous in followed where !shown.contains(previous.fingerprint) {
                if let update = update(previous, shownOn: last.day, analysis: analysis) { updates.append(update) }
            }
        }
        return InsightReport(
            kind: .weekly, periodStart: analysis.calendar.adding(days: -recentDays, to: analysis.today),
            periodEnd: yesterday,
            findings: threads.map { Finding(id: $0.fingerprint, detail: .insight($0)) }
                + updates.map { Finding(id: $0.id, detail: .threadUpdate($0)) })
    }

    /// The month's changes and connections not shown in an earlier monthly
    /// summary, and where every thread from the last 30 days stands.
    public static func monthly(_ analysis: InsightAnalysis, history: InsightHistory) -> InsightReport {
        let yesterday = analysis.calendar.adding(days: -1, to: analysis.today)
        let history = history.excluding(.monthly, endingOn: yesterday)
        let insights = oneExperimentEach(
            Array(ranked(analysis, history: history, kinds: [.monthly]).prefix(maximumMonthly)))
        let shown = Set(insights.map(\.fingerprint))
        let since = analysis.calendar.adding(days: -monthDays, to: analysis.today)
        var latest: [String: InsightHistory.Entry] = [:]
        for entry in history.entries where entry.day >= since && entry.kind != .feelingOff {
            latest[entry.insight.fingerprint] = entry
        }
        let updates = latest.values.sorted { $0.day > $1.day }
            .filter { !shown.contains($0.insight.fingerprint) }
            .compactMap { update($0.insight, shownOn: $0.day, analysis: analysis) }
            .prefix(maximumMonthly)
        return InsightReport(
            kind: .monthly, periodStart: analysis.calendar.adding(days: -monthDays, to: analysis.today),
            periodEnd: yesterday,
            findings: insights.map { Finding(id: $0.fingerprint, detail: .insight($0)) }
                + updates.map { Finding(id: $0.id, detail: .threadUpdate($0)) })
    }

    /// "Why do I feel off today?": values well outside the usual, connections
    /// whose condition was met, changes still under way, and today's
    /// differences from the usual. Never a reason (docs/STYLE_GUIDE.md).
    public static func feelingOff(_ analysis: InsightAnalysis) -> InsightReport {
        let metrics = analysis.metrics
        let calendar = analysis.calendar
        let today = analysis.today
        let anomalies = AnomalyFinder.findings(metrics: metrics, today: today, calendar: calendar)
        let anomalous = Set(
            anomalies.compactMap { finding -> Metric? in
                if case .anomaly(let anomaly) = finding.detail { return anomaly.metric }
                return nil
            })

        var applicable: [Finding] = []
        for link in analysis.links where link.goesAlongWith == nil && !link.weekly {
            // Today's totals aren't complete yet.
            guard link.lag > 0 || !link.behaviour.addsUpThroughTheDay else { continue }
            let day = calendar.adding(days: -link.lag, to: today)
            guard !analysis.excluded.contains(day), let value = metrics.value(link.behaviour, on: day) else {
                continue
            }
            let inLow = value <= link.lowGroupMaxX
            let inHigh = link.split == .noneVersusSome ? value > link.lowGroupMaxX : value >= link.highGroupMinX
            guard inLow || inHigh else { continue }
            // Only the side that goes with the outcome's less favourable
            // direction, when the outcome has one.
            if let up = InsightBuilder.favourableUp(link.outcome) {
                let highGoesUp = link.difference > 0
                guard inHigh ? highGoesUp != up : highGoesUp == up else { continue }
            }
            applicable.append(
                Finding(
                    id: "applies.\(link.id)",
                    detail: .applicablePattern(
                        ApplicablePattern(basis: .link(link), metric: link.behaviour, daysAgo: link.lag, value: value))
                ))
        }

        let ongoing = analysis.insights.filter { insight in
            guard let change = insight.explainedChange?.change else { return false }
            let recent = (1...3).compactMap { offset -> Double? in
                let day = calendar.adding(days: -offset, to: today)
                return analysis.excluded.contains(day) ? nil : metrics.value(change.metric, on: day)
            }
            let beyond = recent.count { change.isUp ? $0 > change.usualHigh : $0 < change.usualLow }
            return beyond >= 2
        }

        return InsightReport(
            kind: .feelingOff, periodStart: today, periodEnd: today,
            findings: anomalies + applicable
                + oneExperimentEach(ongoing).map { Finding(id: $0.fingerprint, detail: .insight($0)) }
                + FeelingOffBuilder.differences(
                    metrics: metrics, today: today, calendar: calendar, skipping: anomalous))
    }

    // MARK: Novelty

    /// Each experiment once per summary, with the first thread that offers it.
    static func oneExperimentEach(_ insights: [Insight]) -> [Insight] {
        var offered: Set<String> = []
        return insights.map { insight in
            guard let experiment = insight.experiment else { return insight }
            let key = "\(experiment.kind.rawValue).\(experiment.behaviour.rawValue)"
            guard offered.insert(key).inserted else { return insight.with(experiment: nil) }
            return insight
        }
    }

    /// Insights not shown before in `kinds`, or shown but changed enough,
    /// with their status, follow-up and score, best first.
    static func ranked(_ analysis: InsightAnalysis, history: InsightHistory, kinds: Set<ReportKind>) -> [Insight] {
        analysis.insights.compactMap { insight -> Insight? in
            let previous = history.lastShown(insight.fingerprint, in: kinds)
            let status: ThreadStatus
            if let previous {
                guard InsightRanking.changedEnough(insight, since: previous.insight) else { return nil }
                status =
                    insight.kind == .change && insight.direction == previous.insight.direction
                        && insight.size < previous.insight.size ? .easing : .continuing
            } else {
                status = .new
            }
            let followUp = previous.flatMap { entry in
                entry.insight.experiment.flatMap { Self.followUp($0, since: entry.day, analysis: analysis) }
            }
            let score = InsightRanking.score(insight, seenBefore: history.seen(insight.fingerprint))
            return insight.with(status: status, score: score, followUp: followUp)
        }
        .sorted(by: InsightRanking.byScore)
    }

    // MARK: Threads

    /// Where an earlier thread stands. Nil when there's too little recent data.
    static func update(_ previous: Insight, shownOn: Day, analysis: InsightAnalysis) -> ThreadUpdate? {
        let calendar = analysis.calendar
        let first = calendar.adding(days: -recentDays, to: analysis.today)
        let last = calendar.adding(days: -1, to: analysis.today)
        let followUp = previous.experiment.flatMap { Self.followUp($0, since: shownOn, analysis: analysis) }
        var trace = followUpTrace(followUp, analysis: analysis)

        switch previous.subject {
        case .change(let explained):
            let change = explained.change
            let days = ChangeExplainer.days(from: first, to: last, calendar: calendar)
            let rows = days.compactMap { day -> TraceRow? in
                guard !analysis.excluded.contains(day), let value = analysis.metrics.value(change.metric, on: day)
                else { return nil }
                return TraceRow(role: .recent, metric: change.metric, day: day, value: value)
            }
            guard rows.count >= 4, let median = Statistics.median(rows.map(\.value)) else { return nil }
            trace += rows
            let status: ThreadStatus
            if median >= change.usualLow && median <= change.usualHigh {
                status = .resolved
            } else if (change.isUp ? median < change.after : median > change.after)
                && abs(median - change.after) >= 0.25 * abs(change.difference)
            {
                status = .easing
            } else {
                status = .continuing
            }
            return ThreadUpdate(
                previous: previous.withoutTrace(), shownOn: shownOn, status: status, recentFirst: first,
                recentLast: last, recentMedian: median, recentDays: rows.count, current: nil, followUp: followUp,
                trace: trace)
        case .connection(let link):
            let current = analysis.links.first { $0.id == link.id }
            return ThreadUpdate(
                previous: previous.withoutTrace(), shownOn: shownOn, status: current == nil ? .resolved : .continuing,
                recentFirst: first, recentLast: last, recentMedian: nil, recentDays: 0, current: current,
                followUp: followUp, trace: trace)
        }
    }

    /// How an experiment went on the days after it was offered (at most the
    /// last 7 complete days). Nil when no day is in range.
    static func followUp(_ experiment: Experiment, since: Day, analysis: InsightAnalysis) -> ExperimentFollowUp? {
        let calendar = analysis.calendar
        let last = calendar.adding(days: -1, to: analysis.today)
        let first = max(calendar.adding(days: 1, to: since), calendar.adding(days: -recentDays, to: analysis.today))
        guard first <= last else { return nil }
        var days = 0
        var met = 0
        var metOutcomes: [Double] = []
        var otherOutcomes: [Double] = []
        for day in ChangeExplainer.days(from: first, to: last, calendar: calendar) {
            guard !analysis.excluded.contains(day), let x = analysis.metrics.value(experiment.behaviour, on: day)
            else { continue }
            days += 1
            let isMet = experiment.isMet(x)
            if isMet { met += 1 }
            let outcomeDay = calendar.adding(days: experiment.lag, to: day)
            guard outcomeDay <= last, !analysis.excluded.contains(outcomeDay),
                let y = analysis.metrics.value(experiment.outcome, on: outcomeDay)
            else { continue }
            if isMet { metOutcomes.append(y) } else { otherOutcomes.append(y) }
        }
        return ExperimentFollowUp(
            experiment: experiment, first: first, last: last, days: days, metDays: met,
            metMedian: Statistics.median(metOutcomes), otherMedian: Statistics.median(otherOutcomes))
    }

    static func followUpTrace(_ followUp: ExperimentFollowUp?, analysis: InsightAnalysis) -> [TraceRow] {
        guard let followUp else { return [] }
        let experiment = followUp.experiment
        var rows: [TraceRow] = []
        for day in ChangeExplainer.days(from: followUp.first, to: followUp.last, calendar: analysis.calendar) {
            guard !analysis.excluded.contains(day), let x = analysis.metrics.value(experiment.behaviour, on: day)
            else { continue }
            rows.append(TraceRow(role: .followUpBehaviour, metric: experiment.behaviour, day: day, value: x))
            let outcomeDay = analysis.calendar.adding(days: experiment.lag, to: day)
            guard outcomeDay <= followUp.last, !analysis.excluded.contains(outcomeDay),
                let y = analysis.metrics.value(experiment.outcome, on: outcomeDay)
            else { continue }
            rows.append(TraceRow(role: .followUpOutcome, metric: experiment.outcome, day: outcomeDay, value: y))
        }
        return rows
    }
}

/// Every current connection and change that passes the bar, for the
/// Patterns screen.
public enum InsightList {
    public static func build(
        _ dataset: HealthDataset,
        clock: any Clock,
        calendar: DayCalendar,
        sourcePolicy: SourcePolicy = .default
    ) -> [Finding] {
        build(InsightAnalysis.build(dataset, clock: clock, calendar: calendar, sourcePolicy: sourcePolicy))
    }

    public static func build(_ analysis: InsightAnalysis) -> [Finding] {
        let changes = analysis.insights.filter { $0.kind == .change }
        return InsightReports.oneExperimentEach((changes + analysis.connections).sorted(by: InsightRanking.byScore)).map
        {
            Finding(id: $0.fingerprint, detail: .insight($0))
        }
    }
}
