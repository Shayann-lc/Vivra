import InsightEngine
import NarrativeCore
import SwiftUI

/// The data behind one insight or thread update (PLAN Phase 9): how Vivra
/// checked it, and every day behind its numbers.
struct InsightEvidenceView: View {
    private let method: [String]
    private let groups: [InsightEvidence.Group]

    init(insight: Insight) {
        method = [InsightText.evidence(for: insight)] + InsightEvidence.method(for: insight)
        groups = InsightEvidence.groups(for: insight)
    }

    init(update: ThreadUpdate) {
        method = [InsightText.update(update)]
        groups = InsightEvidence.groups(for: update)
    }

    var body: some View {
        List {
            Section {
                ForEach(Array(method.enumerated()), id: \.offset) { _, line in
                    Text(line)
                }
            } header: {
                Text("How Vivra checked")
            }
            ForEach(groups) { group in
                Section {
                    ForEach(group.lines) { line in
                        LabeledContent(line.day, value: line.value)
                    }
                } header: {
                    Text(group.title)
                        .textCase(nil)
                }
            }
            Section {
            } footer: {
                Text(
                    "Every number Vivra showed for this comes from the days listed here. "
                        + "\(Copy.shortDisclaimer)")
            }
        }
        .navigationTitle("Data Behind This")
        .navigationBarTitleDisplayMode(.inline)
    }
}
