import Foundation
import Testing
import VivraModel

@testable import InsightEngine
@testable import NarrativeCore

/// Drinks tend to go with lower HRV the next day; resting heart rate too.
private func alcoholLink(outcome: Metric = .heartRateVariability, difference: Double = -6) -> LinkResult {
    let start = Day(year: 2026, month: 9, day: 16)
    let calendar = DayCalendar(timeZone: TimeZone(identifier: "UTC")!)
    let days = (0..<90).map { calendar.adding(days: $0, to: start) }
    return LinkResult(
        behaviour: .alcohol, outcome: outcome, lag: 1, r: difference < 0 ? -0.41 : 0.38, pairedDays: 84,
        pValue: 0.0005, adjustedPValue: 0.004, confidence: .high, split: .noneVersusSome, lowGroupMaxX: 0,
        highGroupMinX: 1, lowGroupMedianY: 50, highGroupMedianY: 50 + difference,
        lowDays: days.enumerated().filter { $0.offset % 3 != 0 }.map(\.element),
        highDays: days.enumerated().filter { $0.offset % 3 == 0 }.map(\.element), adjustedDifference: difference,
        stable: true, firstDay: days.first!, lastDay: days.last!, excludedDays: 3, goesAlongWith: nil, overlapping: [])
}

private func alcoholInsight() -> Insight {
    Insight(
        subject: .connection(alcoholLink()),
        supportingLink: nil,
        related: [alcoholLink(outcome: .restingHeartRate, difference: 3)],
        significance: [.consistent(days: 21, of: 28), .bothHalves],
        experiment: Experiment(
            kind: .alcoholFreeDays, behaviour: .alcohol, outcome: .heartRateVariability, threshold: 0,
            atOrBelow: true, lag: 1),
        followUp: nil,
        status: .new,
        score: 0.7,
        trace: []
    )
}

private func finding(_ insight: Insight) -> Finding {
    Finding(id: insight.id, detail: .insight(insight))
}

private func violations(_ text: String, for insight: Insight) -> [NarrativeViolation] {
    let draft = NarrativeDraft(
        headline: "Your week", bullets: [.init(findingID: insight.id, text: text)])
    return NarrativeValidator.validate(draft, findings: [finding(insight)])
}

private func unlinked(_ violations: [NarrativeViolation]) -> [NarrativeViolation] {
    violations.filter {
        if case .unlinkedMeasures = $0 { return true }
        return false
    }
}

@Suite struct InsightLinkRuleTests {
    @Test func aSentenceMayJoinOnlyTheMeasuresItsInsightLinks() {
        let insight = alcoholInsight()
        // Linked: alcohol, HRV and (related) resting heart rate.
        #expect(
            unlinked(violations("Days with drinks tended to go with lower HRV the next day.", for: insight)).isEmpty
        )
        #expect(
            unlinked(
                violations("Drinks also tended to go with a higher resting heart rate the next day.", for: insight)
            ).isEmpty)

        // Steps aren't part of this insight, so they can't join the sentence.
        let wrong = unlinked(violations("Days with drinks and fewer steps went with lower HRV.", for: insight))
        #expect(wrong.count == 1)
        if case .unlinkedMeasures(let names, let id) = wrong.first {
            #expect(names.contains { $0.contains("step") })
            #expect(id == insight.id)
        }
    }

    @Test func aMeasureOnItsOwnInASentenceIsFine() {
        let insight = alcoholInsight()
        #expect(unlinked(violations("Your sleep was close to usual this week.", for: insight)).isEmpty)
    }

    @Test func eachSentenceIsCheckedOnItsOwn() {
        let insight = alcoholInsight()
        let text = "Drinks tended to go with lower HRV the next day. Your steps were close to usual."
        #expect(unlinked(violations(text, for: insight)).isEmpty)
        let joined = "Drinks tended to go with lower HRV the next day, and with fewer steps."
        #expect(unlinked(violations(joined, for: insight)).count == 1)
    }
}

@Suite struct InsightFixedTextTests {
    /// Every fixed text the app shows for an insight.
    private func texts(_ insight: Insight) -> [String] {
        var texts = InsightText.sentences(for: insight)
        texts.append(InsightText.evidence(for: insight))
        texts += InsightText.whyItMatters(insight)
        if let experiment = insight.experiment { texts.append(InsightText.experiment(experiment)) }
        if let watch = InsightText.watchNext(insight) { texts.append(watch) }
        return texts
    }

    private func problems(_ text: String) -> [String] {
        let terms = StyleGuide.bannedTerms + StyleGuide.causalPhrases + StyleGuide.researchPhrases
        var found = terms.filter { NarrativeValidator.containsPhrase($0, in: text) }
        found += StyleGuide.markupCharacters.filter { text.contains($0) }.map { String($0) }
        return found
    }

    @Test func connectionTextsKeepToTheStyleGuide() {
        let insight = alcoholInsight()
        let all = texts(insight)
        #expect(all.count >= 6)
        for text in all {
            #expect(problems(text).isEmpty, "\(text)")
        }
        let paragraph = InsightText.paragraph(for: insight)
        #expect(paragraph.contains("tend to go with") || paragraph.contains("tended to go with"))
        #expect(paragraph.contains("resting heart rate"))
    }

    @Test func everyExperimentIsAnOptionNotAnInstruction() {
        for kind in Experiment.Kind.allCases {
            let (behaviour, outcome, threshold): (Metric, Metric, Double) =
                switch kind {
                case .earlierBedtime: (.bedtime, .heartRateVariability, -1800)
                case .steadierBedtime: (.bedtimeChange, .heartRateVariability, 1800)
                case .moreSleep: (.sleepDuration, .heartRateVariability, 7.5 * 3600)
                case .alcoholFreeDays: (.alcohol, .heartRateVariability, 0)
                case .lessCaffeine: (.caffeine, .sleepDuration, 100)
                case .moreSteps: (.steps, .mood, 8000)
                case .moreExercise: (.exerciseMinutes, .mood, 30)
                case .moreMindfulMinutes: (.mindfulMinutes, .stressLevel, 10)
                }
            for amount in [threshold, threshold == 0 ? 1 : threshold] {
                let experiment = Experiment(
                    kind: kind, behaviour: behaviour, outcome: outcome, threshold: amount, atOrBelow: true, lag: 0)
                let text = InsightText.experiment(experiment)
                #expect(text.hasPrefix("To test this, you could "), "\(text)")
                #expect(problems(text).isEmpty, "\(text)")
                let followUp = ExperimentFollowUp(
                    experiment: experiment, first: Day(year: 2026, month: 12, day: 9),
                    last: Day(year: 2026, month: 12, day: 15), days: 7, metDays: 3, metMedian: 51,
                    otherMedian: 47)
                let followUpText = InsightText.followUp(followUp)
                #expect(problems(followUpText).isEmpty, "\(followUpText)")
                #expect(followUpText.contains("3 of 7"))
            }
        }
    }

    @Test func updatesKeepToTheStyleGuide() {
        let previous = alcoholInsight().withoutTrace()
        for current in [alcoholLink(), nil] {
            let update = ThreadUpdate(
                previous: previous, shownOn: Day(year: 2026, month: 12, day: 9),
                status: current == nil ? .resolved : .continuing, recentFirst: Day(year: 2026, month: 12, day: 9),
                recentLast: Day(year: 2026, month: 12, day: 15), recentMedian: nil, recentDays: 0, current: current,
                followUp: nil, trace: [])
            let text = InsightText.update(update)
            #expect(problems(text).isEmpty, "\(text)")
        }
    }

    @Test func statusLabelsAreShortAndNeutral() {
        for status in [ThreadStatus.new, .continuing, .easing, .resolved] {
            for kind in [InsightKind.connection, .change] {
                let label = InsightText.status(status, kind: kind)
                #expect(!label.isEmpty && label.count <= 16)
                #expect(problems(label).isEmpty)
            }
        }
    }
}
