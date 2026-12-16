import Foundation
import InsightEngine
import VivraModel

/// Fixed wording for insights (PLAN Phase 9). `sentences(for:)` are the
/// facts the model may word and the template fallback; why it matters, the
/// experiment, the evidence line and follow-ups are shown beside the
/// paragraph as they are, never written by the model.
public enum InsightText {
    /// Related outcomes named in a connection's paragraph.
    public static let maximumRelatedInText = 2

    // MARK: Facts

    /// The facts of an insight, in order, as plain sentences.
    public static func sentences(for insight: Insight) -> [String] {
        switch insight.subject {
        case .connection(let link): connectionSentences(link, related: insight.related)
        case .change(let explained): changeSentences(explained, downstream: insight.related)
        }
    }

    public static func paragraph(for insight: Insight) -> String {
        sentences(for: insight).joined(separator: " ")
    }

    static func connectionSentences(_ link: LinkResult, related: [LinkResult]) -> [String] {
        var sentences = [comparison(link)]
        // At most two, to keep the paragraph short; the evidence lists all.
        let shown = Array(related.prefix(maximumRelatedInText))
        if !shown.isEmpty {
            let timings = shown.map { timing(behaviour: $0.behaviour, outcome: $0.outcome, lag: $0.lag) }
            let shared = Set(timings).count == 1 ? timings[0] : nil
            let parts = zip(shown, timings).map { other, timing in
                "\(directionWord(other.outcome, up: other.r > 0)) \(MetricWords.noun(other.outcome))"
                    + (shared == nil ? " \(timing)" : "")
                    + " (\(format(other.highGroupMedianY, other.outcome)) against "
                    + "\(format(other.lowGroupMedianY, other.outcome)))"
            }
            let subject =
                link.split == .noneVersusSome && link.lowGroupMaxX == 0
                ? "\(dayWord(link.behaviour, plural: true)) with any \(MetricWords.noun(link.behaviour))"
                : behaviourMore(link.behaviour)
            let ending = shared.map { " \($0)" } ?? ""
            sentences.append("\(subject.firstUppercased) also tend to go with \(list(parts))\(ending).")
        }
        if !link.weekly {
            sentences.append("This held after allowing for the day of the week and your recent level.")
        }
        if !link.overlapping.isEmpty {
            sentences.append(
                "Days with \(list(link.overlapping.map(MetricWords.noun))) tended to be the same days, "
                    + "so the two overlap in your data.")
        }
        return sentences
    }

    /// "On days with any alcohol, your HRV the next day had a median of 48 ms,
    /// against 56 ms on days with none."
    public static func comparison(_ link: LinkResult) -> String {
        let outcome = MetricWords.noun(link.outcome)
        if link.weekly {
            let high = condition(link.behaviour, link.highGroupMinX, atLeast: true, weekly: true)
            let low = condition(link.behaviour, link.lowGroupMaxX, atLeast: false, weekly: true)
            return "In weeks with \(high), your \(outcome) \(change(link.highGroupMedianY, .weight)) "
                + "over the week (median of \(link.highDays.count) weeks), against "
                + "\(changeShort(link.lowGroupMedianY, .weight)) in weeks with \(low) "
                + "(\(link.lowDays.count) weeks)."
        }
        let none = link.split == .noneVersusSome && link.lowGroupMaxX == 0
        let high =
            none
            ? "\(dayWord(link.behaviour, plural: true)) with any \(MetricWords.noun(link.behaviour))"
            : "\(dayWord(link.behaviour, plural: true)) with \(condition(link.behaviour, link.highGroupMinX, atLeast: true, weekly: false))"
        let low =
            none
            ? "\(dayWord(link.behaviour, plural: true)) with none"
            : "\(dayWord(link.behaviour, plural: true)) with \(condition(link.behaviour, link.lowGroupMaxX, atLeast: false, weekly: false))"
        let timing = timing(behaviour: link.behaviour, outcome: link.outcome, lag: link.lag)
        let highY = format(link.highGroupMedianY, link.outcome)
        let lowY = format(link.lowGroupMedianY, link.outcome)
        return "On \(high), your \(outcome) \(timing) had a median of \(highY), against \(lowY) on \(low) "
            + "(\(link.highDays.count) and \(link.lowDays.count) days, last \(weeks(link)) weeks)."
    }

    static func changeSentences(_ explained: ExplainedChange, downstream: [LinkResult]) -> [String] {
        let change = explained.change
        var sentences = [changeSentence(change)]
        for shift in explained.alongside.prefix(2) {
            sentences.append(alongside(shift))
            if let lag = shift.lag, let r = shift.r {
                sentences.append(
                    "In your data, \(tendency(behaviour: shift.metric, outcome: change.metric, positive: r > 0, lag: lag))."
                )
            }
        }
        if let count = explained.conditional {
            sentences.append(conditional(count, change: change))
        }
        let steady = explained.steady.map(\.metric).filter { $0 != change.metric }.prefix(3)
        if !steady.isEmpty {
            let nouns = steady.map { MetricWords.noun($0) }
            sentences.append("Your \(list(Array(nouns))) stayed about the same over the same days.")
        }
        for link in downstream.prefix(2) {
            sentences.append(
                "In your data, \(tendency(behaviour: link.behaviour, outcome: link.outcome, positive: link.r > 0, lag: link.lag)) "
                    + "(\(format(link.highGroupMedianY, link.outcome)) against \(format(link.lowGroupMedianY, link.outcome)))."
            )
        }
        return sentences
    }

    /// "Your HRV has been lower since March 13: a median of 46 ms over 19
    /// days, against 53 ms over the 56 days before (13% lower)."
    public static func changeSentence(_ change: MeasureChange) -> String {
        let noun = MetricWords.noun(change.metric)
        let direction = directionWord(change.metric, up: change.isUp)
        let after = format(change.after, change.metric)
        let before = format(change.before, change.metric)
        let percent = percentText(change)
        switch change.kind {
        case .turningPoint:
            return "Your \(noun) has been \(direction) since \(DayWords.short(change.afterFirst)): a median of "
                + "\(after) over \(change.afterDays) days, against \(before) over the \(change.beforeDays) days "
                + "before\(percent)."
        case .gradual:
            return "Your \(noun) has drifted \(direction) over the last 13 weeks, from about \(before) to about "
                + "\(after)\(percent)."
        case .recentWeek, .recentMonth:
            let window = change.kind == .recentWeek ? 7 : 30
            return "Your \(noun) over the last \(window) days had a median of \(after), against \(before) "
                + "over the \(change.beforeDays) days before\(percent)."
        }
    }

    /// "Over the same days, your bedtime moved later, from a median of
    /// 11:10 pm to 11:50 pm."
    static func alongside(_ shift: BehaviourShift) -> String {
        let noun = MetricWords.noun(shift.metric)
        let direction = movedWord(shift.metric, up: shift.difference > 0)
        if shift.usesMean {
            return "Over the same days, your \(noun) went \(direction), from an average of "
                + "\(format(shift.before, shift.metric)) a day to \(format(shift.after, shift.metric))."
        }
        let verb = shift.metric.unit == .clockTime ? "moved" : "went"
        return "Over the same days, your \(noun) \(verb) \(direction), from a median of "
            + "\(format(shift.before, shift.metric)) to \(format(shift.after, shift.metric))."
    }

    /// "On nights with a bedtime of 11:15 pm or earlier, your HRV that day was
    /// in its usual range (50–56 ms) on 7 of 8; on the other nights, on 3 of 13."
    static func conditional(_ count: ConditionalCount, change: MeasureChange) -> String {
        let days = dayWord(count.behaviour, plural: true)
        let condition: String =
            if count.atOrBelow && count.threshold == 0 {
                "no \(MetricWords.noun(count.behaviour))"
            } else {
                self.condition(count.behaviour, count.threshold, atLeast: !count.atOrBelow, weekly: false)
            }
        let timing = timing(behaviour: count.behaviour, outcome: change.metric, lag: count.lag)
        let range = FindingFormatter.range(change.usualLow, change.usualHigh, change.metric.unit)
        return "On \(days) with \(condition), your \(MetricWords.noun(change.metric)) \(timing) was in its usual "
            + "range (\(range)) on \(count.metInUsual) of \(count.metDays.count); on the other \(days), on "
            + "\(count.otherInUsual) of \(count.otherDays.count)."
    }

    // MARK: Evidence, why it matters, something to try

    /// The window, the days, the size and the confidence.
    public static func evidence(for insight: Insight) -> String {
        let range = "\(DayWords.short(insight.firstDay)) to \(DayWords.short(insight.lastDay))"
        let confidence = "\(insight.confidence.rawValue.firstUppercased) confidence"
        switch insight.subject {
        case .connection(let link):
            let unit = link.weekly ? "weeks" : "days"
            let left =
                link.excludedDays > 0 ? " \(link.excludedDays) \(plural(link.excludedDays, "day")) left out." : ""
            return "\(range): \(link.pairedDays) \(unit) compared, a difference of "
                + "\(format(abs(link.difference), link.outcome)). \(confidence).\(left)"
        case .change(let explained):
            let change = explained.change
            let size = format(abs(change.difference), change.metric)
            switch change.kind {
            case .gradual:
                return "\(range): a line through weekly medians, with \(change.beforeDays) days of data in the first "
                    + "30 days and \(change.afterDays) in the last 30. A change of \(size). \(confidence)."
            case .turningPoint, .recentWeek, .recentMonth:
                return "\(range): \(change.afterDays) days with data against \(change.beforeDays) before, a change "
                    + "of \(size). \(confidence)."
            }
        }
    }

    /// Why it matters, from the person's own data (decision 1).
    public static func whyItMatters(_ insight: Insight) -> [String] {
        insight.significance.map { significance in
            switch (significance, insight.subject) {
            case (.beyondUsual(let days, let of), .change(let explained)):
                let change = explained.change
                let side = change.isUp ? "above" : "below"
                let range = FindingFormatter.range(change.usualLow, change.usualHigh, change.metric.unit)
                let period =
                    switch change.kind {
                    case .turningPoint: "days with data since \(DayWords.short(change.afterFirst))"
                    case .recentWeek: "days with data in the last 7 days"
                    case .recentMonth, .gradual: "days with data in the last 30 days"
                    }
                return "Your \(MetricWords.noun(change.metric)) was \(side) your usual range (\(range)) on \(days) "
                    + "of the \(of) \(period)."
            case (.extremeWeek(let lowest, let windowDays), _):
                return "The last 7 days were your \(lowest ? "lowest" : "highest") 7-day stretch for "
                    + "\(MetricWords.noun(insight.outcome)) in \(windowDays / 7) weeks."
            case (.lasting(let days), .change(let explained)):
                return explained.change.kind == .gradual
                    ? "It has built up steadily over \(days / 7) weeks."
                    : "It has lasted \(days) days so far."
            case (.consistent(let days, let of), .connection(let link)):
                return consistent(link, days: days, of: of)
            case (.bothHalves, _):
                return "It showed up in both halves of the last 13 weeks, not just in one stretch."
            default:
                return ""
            }
        }.filter { !$0.isEmpty }
    }

    static func consistent(_ link: LinkResult, days: Int, of: Int) -> String {
        let side = link.difference > 0 ? "above" : "below"
        let outcome = MetricWords.noun(link.outcome)
        if link.weekly {
            return "In \(days) of the \(of) weeks with more \(MetricWords.noun(link.behaviour)), your \(outcome) "
                + "changed by more than the median of the other weeks."
        }
        let none = link.split == .noneVersusSome && link.lowGroupMaxX == 0
        let group =
            none
            ? "\(dayWord(link.behaviour, plural: true)) with any \(MetricWords.noun(link.behaviour))"
            : "\(dayWord(link.behaviour, plural: true)) with \(condition(link.behaviour, link.highGroupMinX, atLeast: true, weekly: false))"
        let other = none ? "those with none" : "the other group"
        return "On \(days) of the \(of) \(group), your \(outcome) "
            + "\(timing(behaviour: link.behaviour, outcome: link.outcome, lag: link.lag)) was \(side) the median "
            + "of \(other)."
    }

    /// What to watch next: for a change, the measures that tend to go with
    /// the changed one, and that Vivra will check on it next week.
    public static func watchNext(_ insight: Insight) -> String? {
        guard let change = insight.explainedChange?.change else { return nil }
        let noun = MetricWords.noun(change.metric)
        let check = "Next week, Vivra will look at whether your \(noun) is back in its usual range."
        let outcomes = insight.related.map { MetricWords.noun($0.outcome) }
        guard !outcomes.isEmpty else { return check }
        return "Worth watching next: your \(list(outcomes)), which tends to go with your \(noun) in your data. "
            + check
    }

    /// One fixed thing to try (decision 2): an option to test, never an
    /// instruction.
    public static func experiment(_ experiment: Experiment) -> String {
        let outcome = MetricWords.noun(experiment.outcome)
        let timing = timing(behaviour: experiment.behaviour, outcome: experiment.outcome, lag: experiment.lag)
        return "To test this, you could \(idea(experiment)) this week, then see how your \(outcome) \(timing) "
            + "compares. Vivra will look back at it with you next week."
    }

    static func idea(_ experiment: Experiment) -> String {
        let amount = format(experiment.threshold, experiment.behaviour)
        switch experiment.kind {
        case .earlierBedtime: return "aim to be asleep by \(amount) on a few nights"
        case .steadierBedtime: return "keep your bedtime within \(amount) of the night before on a few nights"
        case .moreSleep: return "give yourself time for \(amount) or more of sleep on a few nights"
        case .alcoholFreeDays:
            return experiment.threshold == 0
                ? "have a few alcohol-free days" : "keep to \(amount) or fewer on a few days"
        case .lessCaffeine:
            return experiment.threshold == 0
                ? "have a few caffeine-free days" : "keep caffeine to \(amount) or less on a few days"
        case .moreSteps: return "aim for \(amount) or more on a few days"
        case .moreExercise: return "aim for \(amount) or more of exercise on a few days"
        case .moreMindfulMinutes: return "set aside \(amount) or more for mindfulness on a few days"
        }
    }

    /// "Last week's idea: asleep by 11:15 pm. That happened on 3 of 7 nights."
    public static func followUp(_ followUp: ExperimentFollowUp) -> String {
        let experiment = followUp.experiment
        let days = dayWord(experiment.behaviour, plural: true)
        guard followUp.days > 0 else {
            return "Last week's idea was to \(idea(experiment)). There's no \(MetricWords.noun(experiment.behaviour)) "
                + "data for the days since, so there's nothing to compare yet."
        }
        var text =
            "Last week's idea was to \(idea(experiment)). It happened on \(followUp.metDays) of \(followUp.days) "
            + "\(days)."
        let outcome = MetricWords.noun(experiment.outcome)
        let timing = timing(behaviour: experiment.behaviour, outcome: experiment.outcome, lag: experiment.lag)
        if let met = followUp.metMedian, let other = followUp.otherMedian {
            text +=
                " Your \(outcome) \(timing) had a median of \(format(met, experiment.outcome)) after those, and "
                + "\(format(other, experiment.outcome)) after the others. A few days can only hint at a pattern."
        } else {
            text += " There aren't days on both sides to compare yet."
        }
        return text
    }

    // MARK: Threads

    public static func status(_ status: ThreadStatus, kind: InsightKind) -> String {
        switch status {
        case .new: "New"
        case .continuing: "Continuing"
        case .easing: "Easing"
        case .resolved: kind == .change ? "Back to usual" : "No longer clear"
        }
    }

    /// Where a thread from an earlier summary stands.
    public static func update(_ update: ThreadUpdate) -> String {
        var text: String
        switch update.previous.subject {
        case .change(let explained):
            let change = explained.change
            let noun = MetricWords.noun(change.metric)
            let range = FindingFormatter.range(change.usualLow, change.usualHigh, change.metric.unit)
            let recent = update.recentMedian.map { format($0, change.metric) } ?? ""
            let since = DayWords.short(update.shownOn)
            switch update.status {
            case .resolved:
                text =
                    "Your \(noun) is back in its usual range (\(range)): a median of \(recent) over the last "
                    + "\(update.recentDays) days with data."
            case .easing:
                text =
                    "Your \(noun) has moved back towards its usual range (\(range)): a median of \(recent) over the "
                    + "last \(update.recentDays) days with data, from \(format(change.after, change.metric)) when "
                    + "it was shown on \(since)."
            case .continuing, .new:
                text =
                    "Your \(noun) is still \(directionWord(change.metric, up: change.isUp)) than usual: a median "
                    + "of \(recent) over the last \(update.recentDays) days with data (usual range \(range))."
            }
        case .connection(let link):
            let tendency = tendency(
                behaviour: link.behaviour, outcome: link.outcome, positive: link.r > 0, lag: link.lag)
            text =
                update.current == nil
                ? "The link between \(MetricWords.noun(link.behaviour)) and \(MetricWords.noun(link.outcome)) is "
                    + "no longer clear in your last 13 weeks."
                : "In your last 13 weeks, \(tendency) still."
        }
        if let followUp = update.followUp { text += " " + self.followUp(followUp) }
        return text.firstUppercased
    }

    // MARK: Words

    /// "more steps tend to go with higher mood the same day".
    static func tendency(behaviour: Metric, outcome: Metric, positive: Bool, lag: Int) -> String {
        "\(behaviourMore(behaviour)) tend to go with \(directionWord(outcome, up: positive)) "
            + "\(MetricWords.noun(outcome)) \(timing(behaviour: behaviour, outcome: outcome, lag: lag))"
    }

    /// The "more" side of a behaviour, as a plural subject.
    static func behaviourMore(_ metric: Metric) -> String {
        switch metric {
        case .bedtime: "later bedtimes"
        case .wakeTime: "later wake times"
        case .sleepDuration: "longer nights of sleep"
        case .bedtimeChange: "bigger changes in bedtime from the night before"
        case .trainingLoad: "days with more training load"
        case .alcohol: "days with more alcohol"
        case .caffeine: "days with more caffeine"
        case .mindfulMinutes: "days with more mindfulness"
        default: "days with more \(MetricWords.noun(metric))"
        }
    }

    /// When the outcome is measured relative to the behaviour.
    static func timing(behaviour: Metric, outcome: Metric, lag: Int) -> String {
        let nightBehaviour = [Metric.sleepDuration, .bedtime, .wakeTime, .bedtimeChange].contains(behaviour)
        let nightOutcome = outcome == .sleepDuration
        switch (nightBehaviour, nightOutcome, lag) {
        case (true, true, 0): return "that night"
        case (true, true, 1): return "the next night"
        case (true, true, _): return "\(lag) nights later"
        case (false, true, 1): return "that night"
        case (false, true, 2): return "the night after"
        case (false, true, _): return "\(lag) days later"
        case (true, false, 0): return "that day"
        case (false, false, 0): return "the same day"
        case (_, false, 1): return "the next day"
        default: return "\(lag) days later"
        }
    }

    static func dayWord(_ metric: Metric, plural: Bool) -> String {
        let night = [Metric.sleepDuration, .bedtime, .wakeTime, .bedtimeChange].contains(metric)
        return night ? (plural ? "nights" : "night") : (plural ? "days" : "day")
    }

    /// "9,500 steps or more", "a bedtime of 11:05 pm or earlier".
    static func condition(_ metric: Metric, _ value: Double, atLeast: Bool, weekly: Bool) -> String {
        let amount = format(value, metric)
        let prefix = weekly ? "a daily average of " : ""
        switch metric {
        case .bedtime: return "a bedtime of \(amount) or \(atLeast ? "later" : "earlier")"
        case .wakeTime: return "a wake time of \(amount) or \(atLeast ? "later" : "earlier")"
        case .sleepDuration: return "\(amount) or \(atLeast ? "more" : "less") of sleep"
        case .bedtimeChange: return "a bedtime \(amount) or \(atLeast ? "more" : "less") from the night before"
        case .alcohol: return "\(prefix)\(amount) or \(atLeast ? "more" : "fewer")"
        default:
            return "\(prefix)\(amount) or \(atLeast ? "more" : "less")\(MetricWords.amountSuffix(metric))"
        }
    }

    static func directionWord(_ metric: Metric, up: Bool) -> String {
        switch metric {
        case .sleepDuration: up ? "longer" : "shorter"
        case .bedtime, .wakeTime: up ? "later" : "earlier"
        default: up ? "higher" : "lower"
        }
    }

    static func movedWord(_ metric: Metric, up: Bool) -> String {
        switch metric {
        case .bedtime, .wakeTime: up ? "later" : "earlier"
        case .sleepDuration: up ? "longer" : "shorter"
        default: up ? "up" : "down"
        }
    }

    /// " (13% lower)", or nothing for clock times, ratings and small baselines.
    static func percentText(_ change: MeasureChange) -> String {
        guard let percent = change.percent, change.metric.unit != .scale, change.metric != .weight else { return "" }
        let rounded = FindingFormatter.rounded(abs(percent))
        guard rounded > 0 else { return "" }
        return " (\(rounded)% \(directionWord(change.metric, up: change.isUp)))"
    }

    /// "rose by 0.3 kg", "fell by 0.2 kg".
    static func change(_ value: Double, _ metric: Metric) -> String {
        let amount = format(abs(value), metric)
        if amount == format(0, metric) { return "stayed about the same" }
        return value > 0 ? "rose by \(amount)" : "fell by \(amount)"
    }

    static func changeShort(_ value: Double, _ metric: Metric) -> String {
        let amount = format(abs(value), metric)
        if amount == format(0, metric) { return "no change" }
        return value > 0 ? "a rise of \(amount)" : "a fall of \(amount)"
    }

    static func weeks(_ link: LinkResult) -> Int { LinkRules.windowDays / 7 }

    static func format(_ value: Double, _ metric: Metric) -> String {
        FindingFormatter.format(value, metric.unit)
    }

    static func plural(_ count: Int, _ noun: String) -> String { count == 1 ? noun : noun + "s" }

    /// "a", "a and b", "a, b and c".
    static func list(_ items: [String]) -> String {
        switch items.count {
        case 0: ""
        case 1: items[0]
        default: items.dropLast().joined(separator: ", ") + " and " + items.last!
        }
    }
}

/// Days in English, without a locale: "March 13".
public enum DayWords {
    static let months = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
        "November", "December",
    ]

    public static func short(_ day: Day) -> String {
        "\(months[day.month - 1]) \(day.day)"
    }
}

extension String {
    var firstUppercased: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}
