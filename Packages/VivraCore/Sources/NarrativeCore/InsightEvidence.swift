import Foundation
import InsightEngine
import VivraModel

/// The data behind an insight, for its evidence screen (PLAN Phase 9): how
/// Vivra checked it, and every day behind its numbers, grouped and worded.
/// Fixed text, never the model's.
public enum InsightEvidence {
    public struct Group: Identifiable, Sendable, Equatable {
        public let id: String
        public let title: String
        public let lines: [Line]
    }

    public struct Line: Identifiable, Sendable, Equatable {
        public let id: Int
        /// "March 3".
        public let day: String
        /// "2 drinks · 41 ms" for a pair, or one value.
        public let value: String
    }

    // MARK: How it was checked

    public static func method(for insight: Insight) -> [String] {
        switch insight.subject {
        case .connection(let link): connectionMethod(link)
        case .change(let explained): changeMethod(explained.change)
        }
    }

    static func connectionMethod(_ link: LinkResult) -> [String] {
        var lines: [String] = []
        if link.weekly {
            lines.append(
                "Compared week by week: the weekly average of \(MetricWords.noun(link.behaviour)) against the "
                    + "change in weight over the same week, across \(link.pairedDays) weeks.")
        } else {
            let timing = InsightText.timing(behaviour: link.behaviour, outcome: link.outcome, lag: link.lag)
            lines.append(
                "Compared after allowing for the day of the week and your recent level, at delays of up to "
                    + "\(LinkRules.maximumLag) days. The clearest was \(MetricWords.noun(link.outcome)) \(timing).")
        }
        lines.append("Rank correlation: \(String(format: "%.2f", link.r)).")
        lines.append(
            "In shuffled versions of your own data, a link this strong came up \(percent(link.pValue)) of the "
                + "time, or \(percent(link.adjustedPValue)) after allowing for every connection and change Vivra checked."
        )
        lines.append(
            link.stable
                ? "It went the same way in both halves of the last 13 weeks."
                : "It was clearer in one half of the last 13 weeks than the other.")
        if link.excludedDays > 0 {
            lines.append(
                "\(link.excludedDays) \(InsightText.plural(link.excludedDays, "day")) left out: days marked Unwell "
                    + "or Travelling and the day after, and days when sleeping wrist temperature and resting heart "
                    + "rate were both well above your usual.")
        }
        return lines
    }

    static func changeMethod(_ change: MeasureChange) -> [String] {
        let noun = MetricWords.noun(change.metric)
        var lines: [String] = []
        switch change.kind {
        case .turningPoint:
            lines.append(
                "Vivra looked for the day your \(noun) shifted most clearly in the last 13 weeks, after allowing "
                    + "for the day of the week: \(DayWords.short(change.afterFirst)).")
        case .recentWeek:
            lines.append("Your \(noun) over the last 7 days, against the 8 weeks before.")
        case .recentMonth:
            lines.append("Your \(noun) over the last 30 days, against the 60 days before.")
        case .gradual:
            lines.append("A line through your weekly medians of \(noun) over the last 13 weeks.")
        }
        let before = InsightText.format(change.before, change.metric)
        let after = InsightText.format(change.after, change.metric)
        let range = FindingFormatter.range(change.usualLow, change.usualHigh, change.metric.unit)
        lines.append(
            change.kind == .gradual
                ? "From \(before) to \(after) along that line. Your usual range: \(range)."
                : "Median before: \(before), from \(change.beforeDays) days. Since: \(after), from "
                    + "\(change.afterDays) days. Your usual range: \(range).")
        lines.append(
            "In shuffled versions of your own data, a change this clear came up \(percent(change.pValue)) of the "
                + "time, or \(percent(change.adjustedPValue)) after allowing for every connection and change Vivra checked."
        )
        return lines
    }

    static func percent(_ p: Double) -> String {
        let value = p * 100
        if value < 0.1 { return "less than 0.1%" }
        if value < 10 { return String(format: "%.1f%%", value) }
        return "\(Int(value.rounded()))%"
    }

    // MARK: The days

    /// Pairs of roles shown on one line: a behaviour day and the outcome
    /// after it.
    static let pairs: [TraceRow.Role: TraceRow.Role] = [
        .lowBehaviour: .lowOutcome, .highBehaviour: .highOutcome,
        .conditionMetBehaviour: .conditionMetOutcome, .conditionOtherBehaviour: .conditionOtherOutcome,
        .followUpBehaviour: .followUpOutcome,
    ]

    public static func groups(for insight: Insight) -> [Group] {
        groups(insight.trace, insight: insight)
    }

    /// A thread update's recent days and the follow-up of last week's idea.
    public static func groups(for update: ThreadUpdate) -> [Group] {
        groups(update.trace, insight: update.previous)
    }

    static func groups(_ trace: [TraceRow], insight: Insight) -> [Group] {
        let links = Dictionary(
            ([insight.link, insight.supportingLink].compactMap { $0 } + insight.related).map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first })
        var order: [String] = []
        var titles: [String: String] = [:]
        var lines: [String: [Line]] = [:]
        // A change's before and after lists already hold every day; the full
        // series is listed only for a gradual drift, which has no split.
        let gradual = insight.explainedChange?.change.kind == .gradual
        let rows = trace.filter { gradual || $0.role != .series }
        var index = 0
        while index < rows.count {
            let row = rows[index]
            var value = InsightText.format(row.value, row.metric)
            var step = 1
            if let outcomeRole = pairs[row.role], index + 1 < rows.count, rows[index + 1].role == outcomeRole,
                rows[index + 1].link == row.link
            {
                let outcome = rows[index + 1]
                value += " · " + InsightText.format(outcome.value, outcome.metric)
                step = 2
            }
            let key = "\(row.link ?? "-").\(row.role.rawValue).\(row.metric.rawValue)"
            if titles[key] == nil {
                order.append(key)
                titles[key] = title(row, link: row.link.flatMap { links[$0] }, insight: insight)
            }
            lines[key, default: []].append(
                Line(id: lines[key]?.count ?? 0, day: DayWords.short(row.day), value: value))
            index += step
        }
        return order.map { Group(id: $0, title: titles[$0] ?? "", lines: lines[$0] ?? []) }
    }

    static func title(_ row: TraceRow, link: LinkResult?, insight: Insight) -> String {
        let noun = MetricWords.noun(row.metric).firstUppercased
        switch row.role {
        case .lowBehaviour, .highBehaviour, .lowOutcome, .highOutcome:
            guard let link else { return noun }
            return groupTitle(link, high: row.role == .highBehaviour || row.role == .highOutcome)
        case .weekBehaviour: return "\(noun) each day, for the weekly averages"
        case .weekOutcome: return "Weight each day, for the weekly changes"
        case .series: return "\(noun) each day, last 13 weeks"
        case .before: return "\(noun) before the change"
        case .after: return "\(noun) since the change"
        case .behaviourBefore: return "\(noun) before the change"
        case .behaviourAfter: return "\(noun) since the change"
        case .conditionMetBehaviour, .conditionMetOutcome:
            return "Days that met the condition, with \(changeNoun(insight)) after them"
        case .conditionOtherBehaviour, .conditionOtherOutcome:
            return "The other days, with \(changeNoun(insight)) after them"
        case .followUpBehaviour, .followUpOutcome:
            guard let experiment = insight.followUp?.experiment ?? insight.experiment else { return noun }
            return "Days since last week's idea: \(MetricWords.noun(experiment.behaviour)) · "
                + MetricWords.noun(experiment.outcome)
        case .recent: return "\(noun) over the last 7 days"
        }
    }

    /// "Days with any alcohol · heart rate variability (SDNN) the next day".
    static func groupTitle(_ link: LinkResult, high: Bool) -> String {
        let behaviour = MetricWords.noun(link.behaviour)
        let days = InsightText.dayWord(link.behaviour, plural: true).firstUppercased
        let group: String
        if link.weekly {
            group = high ? "Weeks with more \(behaviour)" : "Weeks with less \(behaviour)"
        } else if link.split == .noneVersusSome && link.lowGroupMaxX == 0 {
            group = high ? "\(days) with any \(behaviour)" : "\(days) with no \(behaviour)"
        } else {
            let value = high ? link.highGroupMinX : link.lowGroupMaxX
            group = "\(days) with \(InsightText.condition(link.behaviour, value, atLeast: high, weekly: false))"
        }
        let outcome =
            link.weekly
            ? "change in weight that week"
            : "\(MetricWords.noun(link.outcome)) "
                + InsightText.timing(behaviour: link.behaviour, outcome: link.outcome, lag: link.lag)
        return "\(group) · \(behaviour), then \(outcome)"
    }

    static func changeNoun(_ insight: Insight) -> String {
        insight.explainedChange.map { MetricWords.noun($0.change.metric) } ?? "the measure"
    }
}
