import Evidence
import InsightEngine
import NarrativeCore
import SwiftUI
import VivraStore

/// Connections (habits next to outcomes) and Summaries (the reports).
struct InsightsView: View {
    @Bindable var model: AppModel

    var body: some View {
        NavigationStack {
            Group {
                switch model.insightsSection {
                case .connections: ConnectionsView(model: model)
                case .summaries: SummariesView(model: model)
                }
            }
            .navigationTitle("Insights")
            .navigationDestination(for: ConnectionRoute.self) { route in
                ConnectionDetailView(model: model, id: route.id)
            }
            .navigationDestination(for: Metric.self) { metric in
                MetricDetailView(model: model, metric: metric)
            }
        }
        .researchSourcesSheet()
    }
}

/// The reports: Why do I feel off today?, the check-in, weekly and monthly
/// summaries, and the Patterns list.
private struct SummariesView: View {
    @Bindable var model: AppModel

    var body: some View {
        List {
            Section {
                InsightsSectionPicker(selection: $model.insightsSection)
            }
            FeelingOffBlock(model: model)
            ReportBlock(model: model, kind: .daily)
            ReportBlock(model: model, kind: .weekly)
            ReportBlock(model: model, kind: .monthly)

            Section {
                NavigationLink {
                    PatternsView(model: model)
                } label: {
                    LabeledContent(
                        "Patterns", value: model.patterns.isEmpty ? "None yet" : "\(model.patterns.count)")
                }
            } footer: {
                Text(
                    "Connections and changes in your last 13 weeks that cleared Vivra's bar, with how confident it is in each."
                )
            }

            Section {
            } footer: {
                Text(Copy.disclaimer)
            }
        }
        .refreshable { await model.refreshAnalysis() }
    }
}

/// "Why do I feel off today?" Things that stood out, never reasons.
private struct FeelingOffBlock: View {
    let model: AppModel

    var body: some View {
        Section {
            Button {
                Task { await model.createReport(.feelingOff) }
            } label: {
                if model.creatingReport == .feelingOff {
                    HStack {
                        ProgressView()
                        Text("Looking at today…")
                    }
                } else {
                    Label("Why do I feel off today?", systemImage: "questionmark.bubble")
                }
            }
            .disabled(model.creatingReport != nil)
        } footer: {
            Text(Copy.feelingOffNote)
        }
        if let report = model.latestReport(.feelingOff),
            Calendar.autoupdatingCurrent.isDateInToday(report.createdAt)
        {
            ReportSection(report: report)
        }
    }
}

/// The latest report of one kind, with a button to create a new one.
private struct ReportBlock: View {
    let model: AppModel
    let kind: ReportKind

    var body: some View {
        if let report = model.latestReport(kind) {
            ReportSection(report: report)
        } else {
            Section(title) {
                Text(introduction).foregroundStyle(.secondary)
            }
        }
        Section {
            Button {
                Task { await model.createReport(kind) }
            } label: {
                if model.creatingReport == kind {
                    HStack {
                        ProgressView()
                        Text("Writing…")
                    }
                } else {
                    Text(model.latestReport(kind) == nil ? "Create \(title)" : "Create a New \(title)")
                }
            }
            .disabled(model.creatingReport != nil)
        }
    }

    private var title: String {
        switch kind {
        case .daily: String(localized: "Check-in")
        case .weekly: String(localized: "Weekly Summary")
        case .monthly: String(localized: "Monthly Summary")
        case .feelingOff: String(localized: "Look at Today")
        }
    }

    private var introduction: String {
        switch kind {
        case .daily:
            String(
                localized:
                    "The most useful new thing in your data today, if anything new cleared Vivra's bar. Today shows your numbers next to your usual."
            )
        case .weekly:
            String(
                localized:
                    "Up to three threads from your recent weeks: what changed, what tends to go with it, what didn't change, and what to watch next."
            )
        case .monthly:
            String(
                localized:
                    "Changes over the last 30 and 90 days, connections that cleared the bar, and where earlier threads stand now."
            )
        case .feelingOff:
            String(localized: "Things in today's data that stood out.")
        }
    }
}

struct ReportSection: View {
    let report: StoredReport

    var body: some View {
        let summary = report.summary
        Section {
            Text(summary.draft.headline)
                .font(.title3.bold())
            if summary.draft.bullets.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
            }
            ForEach(Array(summary.draft.bullets.enumerated()), id: \.offset) { _, bullet in
                let finding = summary.findings.first { $0.id == bullet.findingID }
                switch finding?.detail {
                case .some(.insight(let insight)):
                    InsightRows(insight: insight, text: bullet.text)
                case .some(.threadUpdate(let update)):
                    ThreadUpdateRows(update: update, text: bullet.text)
                default:
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bullet.text)
                        if finding?.suggestProfessional == true {
                            Label(Copy.professionalNote, systemImage: "info.circle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let note = summary.note(for: bullet.findingID), let display = ResearchNoteView.display(note) {
                    ResearchNoteView(card: display.card)
                }
            }
        } header: {
            Text(header)
        } footer: {
            Text(
                summary.notes.isEmpty
                    ? generatorNote(summary.generator) : "\(generatorNote(summary.generator)) \(EvidenceText.footer)")
        }
    }

    private var header: String {
        switch report.kind {
        case .daily: String(localized: "Check-in · \(report.createdAt.formatted(date: .abbreviated, time: .shortened))")
        case .weekly: String(localized: "Weekly summary · \(Formatting.dayRange(report.periodStart, report.periodEnd))")
        case .monthly:
            String(localized: "Monthly summary · \(Formatting.dayRange(report.periodStart, report.periodEnd))")
        case .feelingOff: String(localized: "Asked \(report.createdAt.formatted(date: .abbreviated, time: .shortened))")
        }
    }

    private var emptyText: String {
        switch report.kind {
        case .daily, .weekly, .monthly:
            Copy.insightBar
        case .feelingOff:
            String(
                localized:
                    "Today's data looks close to your usual, and no known pattern applies. That's useful to know too.")
        }
    }

    private func generatorNote(_ generator: NarrativeGenerator) -> String {
        switch generator {
        case .onDeviceModel:
            String(localized: "Written on this iPhone by Apple Intelligence, from numbers Vivra calculated.")
        case .template:
            String(
                localized:
                    "Written from Vivra's templates, from numbers Vivra calculated. Apple Intelligence wasn't available, or its draft didn't pass Vivra's checks."
            )
        }
    }
}

/// One insight in a summary (PLAN Phase 9): its paragraph, then the fixed
/// parts shown beside it, and a link to the data behind it.
private struct InsightRows: View {
    let insight: Insight
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(InsightText.status(insight.status, kind: insight.kind))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
            Text(text)
            Text(InsightText.evidence(for: insight))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        InsightDetails(insight: insight)
        NavigationLink {
            InsightEvidenceView(insight: insight)
        } label: {
            IconText(symbol: "list.bullet.rectangle", text: String(localized: "See the data behind this"))
        }
    }
}

/// Why it matters, last week's idea, something to try and what to watch
/// next: fixed text, never the model's.
private struct InsightDetails: View {
    let insight: Insight

    var body: some View {
        let why = InsightText.whyItMatters(insight)
        if !why.isEmpty {
            InsightPart(title: String(localized: "Why it matters"), lines: why)
        }
        if let followUp = insight.followUp {
            InsightPart(title: String(localized: "Following up"), lines: [InsightText.followUp(followUp)])
        }
        if let experiment = insight.experiment {
            InsightPart(title: String(localized: "Something to try"), lines: [InsightText.experiment(experiment)])
        }
        if let watch = InsightText.watchNext(insight) {
            InsightPart(title: String(localized: "What to watch next"), lines: [watch])
        }
    }
}

private struct InsightPart: View {
    let title: String
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.subheadline)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// A thread from an earlier summary and where it stands now.
private struct ThreadUpdateRows: View {
    let update: ThreadUpdate
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(
                "Since \(Formatting.shortDate(update.shownOn)) · \(InsightText.status(update.status, kind: update.previous.kind))"
            )
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            Text(text)
            if let followUp = update.followUp {
                Text(InsightText.followUp(followUp))
                    .font(.subheadline)
            }
        }
        .padding(.vertical, 2)
        NavigationLink {
            InsightEvidenceView(update: update)
        } label: {
            IconText(symbol: "list.bullet.rectangle", text: String(localized: "See the data behind this"))
        }
    }
}

/// Every connection and change that cleared the bar, in Vivra's own
/// template wording.
struct PatternsView: View {
    let model: AppModel

    var body: some View {
        List {
            if model.patterns.isEmpty {
                Text(Copy.insightBar)
                    .foregroundStyle(.secondary)
            }
            ForEach(model.patterns) { finding in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(TemplateRenderer.sentence(for: finding))
                        if let confidence = finding.detail.confidence {
                            Text("\(confidence.rawValue.capitalized) confidence")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                    if case .insight(let insight) = finding.detail {
                        InsightDetails(insight: insight)
                        NavigationLink {
                            InsightEvidenceView(insight: insight)
                        } label: {
                            IconText(
                                symbol: "list.bullet.rectangle", text: String(localized: "See the data behind this"))
                        }
                    }
                }
            }
            Section {
            } footer: {
                Text(
                    "These are patterns in your data, not causes. Confidence depends on how many days there are, "
                        + "how clear the pattern is, and whether it holds across your history. \(Copy.shortDisclaimer)"
                )
            }
        }
        .navigationTitle("Patterns")
        .task { await model.noteViewedPatterns() }
    }
}
