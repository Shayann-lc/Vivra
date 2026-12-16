import Foundation
import InsightEngine

/// Every word on the Connections screens. Templates only, checked against
/// `StyleGuide` in tests; every number goes through `FindingFormatter`.
public enum ConnectionLabels {
    /// The window, in whole weeks: "the last 13 weeks".
    static var weeks: Int { LinkRules.windowDays / 7 }

    // MARK: Names

    /// A section of the "by outcome" view.
    public static func outcomeName(_ metric: Metric) -> String {
        switch metric {
        case .sleepDuration: "Sleep"
        case .heartRateVariability: "Heart rate variability (SDNN)"
        default: MetricWords.noun(metric).capitalizedFirst
        }
    }

    /// A row's behaviour, and a section of the "by habit" view.
    public static func behaviourName(_ behaviour: ConnectionBehaviour) -> String {
        habitName(behaviour.metric)
    }

    public static func habitName(_ metric: Metric) -> String {
        switch metric {
        case .sleepDuration: "Sleep"
        case .bedtimeChange: "Bedtime change"
        case .steps: "Steps"
        case .exerciseMinutes: "Exercise minutes"
        default: MetricWords.noun(metric).capitalizedFirst
        }
    }

    /// When the outcome is measured, relative to the behaviour: the delay a
    /// found row was found at, otherwise every delay tried.
    public static func timing(_ row: ConnectionBoard.Row) -> String {
        if row.status.finding != nil {
            return InsightText.timing(behaviour: row.behaviour.metric, outcome: row.outcome, lag: row.lag)
        }
        return row.lags.lowerBound == 0 ? "within a week" : "up to a week later"
    }

    /// "Alcohol and heart rate variability (SDNN) the next day".
    public static func title(_ row: ConnectionBoard.Row) -> String {
        "\(behaviourName(row.behaviour)) and \(outcomeName(row.outcome).lowercasedFirstWord) \(timing(row))"
    }

    // MARK: Found rows

    /// The two groups, as less/none and more/some.
    public static func groups(_ finding: Finding) -> (less: String, more: String)? {
        guard case .insight(let insight) = finding.detail, let link = insight.link else { return nil }
        if link.split == .noneVersusSome && link.lowGroupMaxX == 0 { return ("none", "any") }
        let (fewer, more) =
            switch link.behaviour.unit {
            case .clockTime: ("earlier", "later")
            case .drinks: ("fewer", "more")
            default: ("less", "more")
            }
        return (
            "\(value(link.lowGroupMaxX, link.behaviour)) or \(fewer)",
            "\(value(link.highGroupMinX, link.behaviour)) or \(more)"
        )
    }

    public static func value(_ value: Double, _ metric: Metric) -> String {
        FindingFormatter.format(value, metric.unit)
    }

    /// "none: 7h 10m · any: 6h 50m".
    public static func comparison(_ row: ConnectionBoard.Row) -> String? {
        guard let finding = row.status.finding, let comparison = row.comparison, let groups = groups(finding) else {
            return nil
        }
        return "\(groups.less): \(value(comparison.lessMedian, row.outcome)) · "
            + "\(groups.more): \(value(comparison.moreMedian, row.outcome))"
    }

    /// "41 and 32 days · medium confidence".
    public static func evidence(_ row: ConnectionBoard.Row) -> String? {
        guard let comparison = row.comparison else { return nil }
        return "\(comparison.lessDays) and \(comparison.moreDays) days · \(comparison.confidence.rawValue) confidence"
    }

    /// When the habit tended to fall on the same days as another found one:
    /// "Often on the same days as caffeine".
    public static func overlap(_ row: ConnectionBoard.Row) -> String? {
        guard let link = row.link else { return nil }
        let others = (link.goesAlongWith.map { [$0] } ?? []) + link.overlapping
        guard !others.isEmpty else { return nil }
        return "Often on the same days as \(InsightText.list(others.map(MetricWords.noun)))"
    }

    /// "Last night 6h 40m", "Yesterday 2 drinks".
    public static func latest(_ latest: ConnectionBoard.Latest, behaviour: ConnectionBehaviour) -> String {
        let night = InsightText.dayWord(behaviour.metric, plural: false) == "night"
        let when = night && latest.daysAgo == 0 ? "Last night" : MetricWords.when(latest.daysAgo).capitalizedFirst
        return "\(when) \(value(latest.value, behaviour.metric))"
    }

    // MARK: Other statuses

    /// Why a row shows no comparison. Never includes outcome values.
    public static func status(_ row: ConnectionBoard.Row) -> String {
        switch row.status {
        case .found: confidenceText(row.comparison?.confidence ?? .low)
        case .noClearPattern(let days): "No clear pattern in \(days) days"
        case .notEnoughVariety: "Not enough variety to compare"
        case .needsMoreDays(let have, let need): "Needs more days (\(have) of \(need))"
        case .notRecorded(let metric): "\(habitName(metric)) not recorded in the last \(weeks) weeks"
        }
    }

    /// One line for every row whose habit or outcome has no data, in place
    /// of a row each: "Not recorded in the last 13 weeks: protein and
    /// carbohydrates".
    public static func notRecorded(_ metrics: [Metric]) -> String {
        "Not recorded in the last \(weeks) weeks: \(InsightText.list(metrics.map(MetricWords.noun)))"
    }

    public static func confidenceText(_ confidence: Confidence) -> String {
        "\(confidence.rawValue.capitalizedFirst) confidence"
    }

    // MARK: Sections and summary

    /// "Usual 7h 0m, range 6h 20m–7h 45m".
    public static func usual(_ usual: ConnectionBoard.Usual, _ metric: Metric) -> String {
        "Usual \(value(usual.median, metric)), range \(FindingFormatter.range(usual.low, usual.high, metric.unit))"
    }

    /// "Last 13 weeks: 2 found, 40 with no clear pattern, 29 without enough data yet".
    public static func summary(_ board: ConnectionBoard) -> String {
        var found = 0
        var unclear = 0
        var waiting = 0
        for row in board.rows {
            switch row.status {
            case .found: found += 1
            case .noClearPattern, .notEnoughVariety: unclear += 1
            case .needsMoreDays, .notRecorded: waiting += 1
            }
        }
        var parts = ["\(found) found"]
        if unclear > 0 { parts.append("\(unclear) with no clear pattern") }
        if waiting > 0 { parts.append("\(waiting) without enough data yet") }
        return "Last \(board.windowDays / 7) weeks: " + parts.joined(separator: ", ")
    }

    // MARK: Detail

    /// "How this was worked out", one line each: the same lines as the
    /// insight's data view.
    public static func method(_ finding: Finding) -> [String] {
        guard case .insight(let insight) = finding.detail else { return [] }
        return [InsightText.evidence(for: insight)] + InsightEvidence.method(for: insight)
    }

    // MARK: Accessibility

    /// One sentence per row for VoiceOver.
    public static func accessibilitySentence(_ row: ConnectionBoard.Row) -> String {
        let subject = title(row)
        guard let finding = row.status.finding, let comparison = row.comparison, let groups = groups(finding) else {
            return "\(subject): \(status(row).lowercasedFirstWord)."
        }
        var sentence =
            "\(subject): with \(groups.less), a median of \(value(comparison.lessMedian, row.outcome)) "
            + "over \(comparison.lessDays) days; with \(groups.more), a median of "
            + "\(value(comparison.moreMedian, row.outcome)) over \(comparison.moreDays) days. "
            + "\(confidenceText(comparison.confidence))."
        if let overlap = overlap(row) { sentence += " \(overlap)." }
        if let latest = row.latest {
            let side = latest.side == .less ? groups.less : groups.more
            sentence += " \(self.latest(latest, behaviour: row.behaviour)), in the \(side) group."
        }
        return sentence
    }

    /// Where a value sits against the person's usual range, for VoiceOver.
    public static func rangePosition(_ value: Double, low: Double, high: Double) -> String {
        value < low ? "below your usual range" : value > high ? "above your usual range" : "within your usual range"
    }

    /// Under the 28-day timeline.
    public static func timelineNote(_ row: ConnectionBoard.Row) -> String {
        let night = InsightText.dayWord(row.behaviour.metric, plural: false) == "night"
        return row.lag == 0 && !night
            ? "Both are shown on the day they were recorded."
            : "Each \(MetricWords.noun(row.outcome)) value is shown on the day of the "
                + "\(MetricWords.noun(row.behaviour.metric)) it's compared with."
    }

    // MARK: Fixed text

    /// Under the list, and in "How Connections works".
    public static let footer =
        "These are things that went together in your data. Other things often change on the same days too."

    public static var explainer: [String] {
        [
            "Connections puts each habit next to an outcome, using your own last \(weeks) weeks. Summaries and "
                + "Patterns show the same connections.",
            "The hollow dot is the outcome's median on days with less or none of the habit. The filled dot is "
                + "the median on days with more or some. The shaded band is your usual range.",
            "Vivra looks at delays from the same day to a week later, after allowing for the day of the week "
                + "and your recent level. It compares once there are \(LinkRules.minimumPairedDays) days with "
                + "both.",
            "Every connection and change is checked together, so one is only shown when it's unlikely to be "
                + "chance across all of them. Vivra says when it found nothing clear, which is common.",
            "Days marked Unwell or Travelling, and the day after, are left out. Weight is compared week by week, "
                + "in Summaries and Patterns.",
            "These are things that went together, not reasons. Other things often change on the same days too.",
        ]
    }

    /// Shown while every row is waiting for more data.
    public static var lowDataNote: String {
        "Vivra compares a habit with an outcome once there are \(LinkRules.minimumPairedDays) days with both. "
            + "Logging mood and drinks in Quick Log adds more to compare."
    }

    public static let noneFoundNote =
        "Vivra looked at every connection and none was clear enough to show. That's common, and useful to know."
}

extension String {
    fileprivate var capitalizedFirst: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }

    /// Lowercases the first word unless it's an abbreviation ("SDNN").
    fileprivate var lowercasedFirstWord: String {
        guard let first, !(dropFirst().first?.isUppercase ?? false) else { return self }
        return first.lowercased() + dropFirst()
    }
}
