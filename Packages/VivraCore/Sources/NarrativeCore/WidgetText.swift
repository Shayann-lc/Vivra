import Foundation

/// What the Daily Summary widget shows: the headline and the first two
/// sentences of a summary. The app and the evals both use this, so they
/// agree on what the widget says. A bullet can be a short paragraph (an
/// insight), so sentences are counted, not bullets.
public enum WidgetText {
    public static let sentenceCount = 2

    public static func sentences(from draft: NarrativeDraft) -> [String] {
        Array(draft.bullets.flatMap { split($0.text) }.prefix(sentenceCount))
    }

    public static func make(from draft: NarrativeDraft) -> String {
        ([draft.headline] + sentences(from: draft)).joined(separator: "\n")
    }

    /// Sentences, split after ".", "!" or "?" followed by a space.
    static func split(_ text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            if ".!?".contains(character) && next == " " {
                sentences.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespaces)
        if !rest.isEmpty { sentences.append(rest) }
        return sentences
    }
}
