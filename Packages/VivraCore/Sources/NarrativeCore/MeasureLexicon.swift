import Foundation
import InsightEngine

/// Finds which measures a sentence names, by family, for the validator's link
/// rule (PLAN Phase 9): a sentence that names two measures must be about
/// measures its insight links.
enum MeasureLexicon {
    enum Family: String, CaseIterable, Sendable {
        case sleep, heartRateVariability, restingHeartRate, training, steps, food, alcohol, caffeine, mindfulness
        case mood, energyLevel, stress, weight
    }

    static func family(_ metric: Metric) -> Family? {
        switch metric {
        case .sleepDuration, .bedtime, .wakeTime, .bedtimeChange: .sleep
        case .heartRateVariability: .heartRateVariability
        case .restingHeartRate: .restingHeartRate
        case .trainingLoad, .exerciseMinutes, .workoutMinutes, .workoutCount, .activeEnergy: .training
        case .steps, .distance: .steps
        case .dietaryEnergy, .protein, .carbohydrates, .fat: .food
        case .alcohol: .alcohol
        case .caffeine: .caffeine
        case .mindfulMinutes: .mindfulness
        case .mood: .mood
        case .energyLevel: .energyLevel
        case .stressLevel: .stress
        case .weight: .weight
        default: nil
        }
    }

    /// Longest phrases first; each match is blanked out before shorter ones
    /// are looked for, so "food energy" isn't also read as energy level.
    static let phrases: [(String, Family)] = [
        ("heart rate variability", .heartRateVariability), ("resting heart rate", .restingHeartRate),
        ("food energy", .food), ("active energy", .training), ("training load", .training),
        ("energy level", .energyLevel), ("step count", .steps), ("stress level", .stress),
        ("hrv", .heartRateVariability), ("sdnn", .heartRateVariability), ("sleep", .sleep), ("slept", .sleep),
        ("asleep", .sleep), ("bedtime", .sleep), ("bedtimes", .sleep), ("bed", .sleep), ("wake", .sleep),
        ("woke", .sleep), ("training", .training), ("workout", .training), ("workouts", .training),
        ("exercise", .training), ("steps", .steps), ("walking", .steps), ("walk", .steps), ("calories", .food),
        ("protein", .food), ("carbohydrates", .food), ("carbs", .food), ("alcohol", .alcohol),
        ("alcohol-free", .alcohol), ("drink", .alcohol), ("drinks", .alcohol), ("caffeine", .caffeine),
        ("coffee", .caffeine), ("mindful", .mindfulness), ("mindfulness", .mindfulness),
        ("meditation", .mindfulness), ("mood", .mood), ("energy", .energyLevel), ("stress", .stress),
        ("weight", .weight),
    ].sorted { $0.0.count > $1.0.count }

    /// Words that say a measure didn't change.
    static let steadyWords = [
        "about the same", "stayed the same", "didn't change", "did not change", "unchanged", "steady", "similar",
        "no clear change",
    ]

    static func families(in sentence: String) -> Set<Family> {
        var text = sentence.lowercased()
        var found: Set<Family> = []
        for (phrase, family) in phrases {
            while let range = wholeWord(phrase, in: text) {
                found.insert(family)
                text.replaceSubrange(range, with: String(repeating: " ", count: text[range].count))
            }
        }
        return found
    }

    static func saysSteady(_ sentence: String) -> Bool {
        steadyWords.contains { NarrativeValidator.containsPhrase($0, in: sentence) }
    }

    /// Sentences, split after ". ", "! ", "? " and "; ".
    static func sentences(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            if ".!?;".contains(character) && next == " " {
                sentences.append(current)
                current = ""
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty { sentences.append(current) }
        return sentences
    }

    /// Names in `sentence` outside what `linked` allows, as family names.
    /// Measures shown as steady are allowed only in a sentence that says so.
    static func unlinked(_ sentence: String, linked: Set<Metric>, steady: Set<Metric>) -> [String] {
        let named = families(in: sentence)
        guard named.count >= 2 else { return [] }
        var allowed = Set(linked.compactMap(family))
        if saysSteady(sentence) { allowed.formUnion(steady.compactMap(family)) }
        return named.subtracting(allowed).map(\.rawValue).sorted()
    }

    private static func wholeWord(_ phrase: String, in text: String) -> Range<String.Index>? {
        var searchRange = text.startIndex..<text.endIndex
        while let match = text.range(of: phrase, range: searchRange) {
            let before = match.lowerBound == text.startIndex ? nil : text[text.index(before: match.lowerBound)]
            let after = match.upperBound == text.endIndex ? nil : text[match.upperBound]
            if !isWordCharacter(before) && !isWordCharacter(after) { return match }
            searchRange = match.upperBound..<text.endIndex
        }
        return nil
    }

    private static func isWordCharacter(_ character: Character?) -> Bool {
        guard let character else { return false }
        return character.isLetter || character.isNumber || character == "'" || character == "’"
            || character == "-"
    }
}
