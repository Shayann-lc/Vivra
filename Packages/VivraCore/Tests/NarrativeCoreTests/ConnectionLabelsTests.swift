import Foundation
import Testing
import VivraModel

@testable import InsightEngine
@testable import NarrativeCore

/// Every Connections string, for every check, status, split and side, follows
/// the style guide, and every number in it comes from the engine.
@Suite struct ConnectionLabelsTests {
    /// A plausible value of each metric, so formatted numbers look real.
    private static func typical(_ metric: Metric) -> (low: Double, high: Double) {
        switch metric {
        case .sleepDuration: (6.8 * 3600, 7.45 * 3600)
        case .bedtime: (-1.5 * 3600, -0.25 * 3600)
        case .bedtimeChange: (0.25 * 3600, 1.1 * 3600)
        case .restingHeartRate: (56, 59)
        case .heartRateVariability: (44, 54)
        case .mood, .energyLevel, .stressLevel: (3, 4)
        case .alcohol: (0, 2)
        case .caffeine: (95, 190)
        case .steps: (6_200, 10_400)
        case .exerciseMinutes: (12, 38)
        case .trainingLoad: (0, 420)
        case .mindfulMinutes: (0, 10)
        case .dietaryEnergy: (1_900, 2_400)
        case .protein: (90, 130)
        case .carbohydrates: (200, 280)
        default: (1, 2)
        }
    }

    private static let start = Day(year: 2026, month: 9, day: 16)
    private static let calendar = DayCalendar(timeZone: TimeZone(identifier: "UTC")!)

    private static func link(
        _ pair: LinkCatalog.Pair, lag: Int, split: Correlation.Split, confidence: Confidence,
        overlap: Bool = false
    ) -> LinkResult {
        let x = typical(pair.behaviour)
        let y = typical(pair.outcome)
        let days = (0..<84).map { calendar.adding(days: $0, to: start) }
        let low = days.enumerated().filter { $0.offset % 3 != 0 }.map(\.element)
        let high = days.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)
        return LinkResult(
            behaviour: pair.behaviour, outcome: pair.outcome, lag: lag, r: -0.42, pairedDays: 84,
            pValue: 0.001, adjustedPValue: 0.004, confidence: confidence, split: split,
            lowGroupMaxX: split == .noneVersusSome ? 0 : x.low, highGroupMinX: x.high,
            lowGroupMedianY: y.high, highGroupMedianY: y.low, lowDays: Array(low.prefix(40)),
            highDays: Array(high.prefix(23)), adjustedDifference: y.low - y.high, stable: true,
            firstDay: days.first!, lastDay: days.last!, excludedDays: 3,
            goesAlongWith: overlap ? .caffeine : nil, overlapping: overlap ? [.alcohol] : [])
    }

    private static func found(_ link: LinkResult) -> ConnectionStatus {
        let insight = Insight(
            subject: .connection(link), supportingLink: nil, significance: [.consistent(days: 15, of: 23)],
            experiment: nil, followUp: nil, status: .new, score: 0.5, trace: [])
        return .found(Finding(id: insight.id, detail: .insight(insight)))
    }

    private static func row(
        _ pair: LinkCatalog.Pair, lag: Int? = nil, status: ConnectionStatus, latest: ConnectionBoard.Latest? = nil
    ) -> ConnectionBoard.Row {
        ConnectionBoard.Row(
            id: pair.id, behaviour: .metric(pair.behaviour), outcome: pair.outcome, lag: lag ?? pair.lags.lowerBound,
            lags: pair.lags, status: status, latest: latest, sortKey: status.finding == nil ? 0 : 1, days: nil)
    }

    private static func pair(_ behaviour: Metric, _ outcome: Metric) -> LinkCatalog.Pair {
        LinkCatalog.pairs.first { $0.behaviour == behaviour && $0.outcome == outcome }!
    }

    /// Every check with every status; found ones at each delay, split,
    /// confidence, overlap and side.
    private static let rows: [ConnectionBoard.Row] = {
        var rows: [ConnectionBoard.Row] = []
        for pair in LinkCatalog.pairs {
            let x = typical(pair.behaviour)
            for lag in [pair.lags.lowerBound, 1, 3] where pair.lags.contains(lag) {
                for split in [Correlation.Split.thirds, .noneVersusSome] {
                    for confidence in [Confidence.low, .medium, .high] {
                        let status = found(
                            link(pair, lag: lag, split: split, confidence: confidence, overlap: confidence == .low))
                        for latest in [
                            nil, ConnectionBoard.Latest(daysAgo: 0, value: x.low, side: .less),
                            ConnectionBoard.Latest(daysAgo: 1, value: x.high, side: .more),
                        ] {
                            rows.append(row(pair, lag: lag, status: status, latest: latest))
                        }
                    }
                }
            }
            for status in [
                ConnectionStatus.noClearPattern(days: 84), .notEnoughVariety(days: 61),
                .needsMoreDays(have: 6, need: 28), .notRecorded(pair.behaviour), .notRecorded(pair.outcome),
            ] {
                rows.append(row(pair, status: status))
            }
        }
        return rows
    }()

    private static let usual = ConnectionBoard.Usual(
        median: 7 * 3600, low: 6.33 * 3600, high: 7.75 * 3600, axisLow: 6 * 3600, axisHigh: 8 * 3600, days: 84)

    /// The strings shown for a row, apart from how it was worked out.
    private static func strings(_ row: ConnectionBoard.Row) -> [String] {
        var strings = [
            ConnectionLabels.title(row), ConnectionLabels.timing(row), ConnectionLabels.status(row),
            ConnectionLabels.accessibilitySentence(row), ConnectionLabels.behaviourName(row.behaviour),
            ConnectionLabels.outcomeName(row.outcome), ConnectionLabels.timelineNote(row),
        ]
        strings += [ConnectionLabels.comparison(row), ConnectionLabels.evidence(row), ConnectionLabels.overlap(row)]
            .compactMap { $0 }
        if let latest = row.latest { strings.append(ConnectionLabels.latest(latest, behaviour: row.behaviour)) }
        if let finding = row.status.finding, let groups = ConnectionLabels.groups(finding) {
            strings += [groups.less, groups.more]
        }
        return strings
    }

    private static let fixedText =
        ConnectionLabels.explainer + [
            ConnectionLabels.footer, ConnectionLabels.lowDataNote, ConnectionLabels.noneFoundNote,
            ConnectionLabels.usual(usual, .sleepDuration),
            ConnectionLabels.notRecorded([.protein]), ConnectionLabels.notRecorded([.mood, .alcohol, .caffeine]),
            ConnectionLabels.rangePosition(1, low: 2, high: 3), ConnectionLabels.rangePosition(2, low: 2, high: 3),
            ConnectionLabels.rangePosition(4, low: 2, high: 3),
        ]

    @Test func followsTheStyleGuide() {
        var checked = 0
        let method = Self.rows.compactMap(\.status.finding).prefix(40).flatMap(ConnectionLabels.method)
        for text in Self.rows.flatMap(Self.strings) + Self.fixedText + method {
            for term in StyleGuide.bannedTerms + StyleGuide.causalPhrases {
                #expect(!NarrativeValidator.containsPhrase(term, in: text), "\"\(term)\" in: \(text)")
            }
            checked += 1
        }
        #expect(checked > 10_000)
    }

    /// Numbers come from the row's link, its counts, its latest value, or the
    /// fixed rules (13 weeks, 28 days).
    @Test func everyNumberComesFromTheEngine() {
        let fixed: Set<String> = [String(LinkRules.windowDays / 7), String(LinkRules.minimumPairedDays)]
        for row in Self.rows {
            var allowed = fixed
            switch row.status {
            case .found:
                let link = row.link!
                allowed.formUnion([String(link.lowDays.count), String(link.highDays.count), String(link.lag)])
                for (value, metric) in [
                    (link.lowGroupMaxX, link.behaviour), (link.highGroupMinX, link.behaviour),
                    (link.lowGroupMedianY, link.outcome), (link.highGroupMedianY, link.outcome),
                ] {
                    allowed.formUnion(NumberTokens.extract(from: FindingFormatter.format(value, metric.unit)))
                }
                if let latest = row.latest {
                    allowed.formUnion(
                        NumberTokens.extract(from: FindingFormatter.format(latest.value, row.behaviour.metric.unit)))
                }
            case .noClearPattern(let days), .notEnoughVariety(let days):
                allowed.insert(String(days))
            case .needsMoreDays(let have, let need):
                allowed.formUnion([String(have), String(need)])
            case .notRecorded:
                break
            }
            for text in Self.strings(row) {
                for token in NumberTokens.extract(from: text) {
                    #expect(allowed.contains(token), "\(token) in: \(text)")
                }
            }
        }
        for text in Self.fixedText.dropLast(3) where !text.hasPrefix("Usual") {
            for token in NumberTokens.extract(from: text) {
                #expect(fixed.contains(token), "\(token) in: \(text)")
            }
        }
    }

    @Test func notFoundRowsShowNoOutcomeValues() {
        for row in Self.rows where row.status.finding == nil {
            #expect(ConnectionLabels.comparison(row) == nil)
            #expect(ConnectionLabels.evidence(row) == nil)
            #expect(ConnectionLabels.overlap(row) == nil)
        }
    }

    @Test func wording() throws {
        let caffeine = Self.pair(.caffeine, .sleepDuration)
        let caffeineRow = Self.row(
            caffeine, lag: 1, status: Self.found(Self.link(caffeine, lag: 1, split: .thirds, confidence: .medium)),
            latest: .init(daysAgo: 1, value: 190, side: .more))
        #expect(ConnectionLabels.title(caffeineRow) == "Caffeine and sleep that night")
        #expect(ConnectionLabels.comparison(caffeineRow) == "95 mg or less: 7h 27m · 190 mg or more: 6h 48m")
        #expect(ConnectionLabels.evidence(caffeineRow) == "40 and 23 days · medium confidence")
        #expect(ConnectionLabels.latest(caffeineRow.latest!, behaviour: caffeineRow.behaviour) == "Yesterday 190 mg")
        #expect(ConnectionLabels.overlap(caffeineRow) == nil)

        let alcohol = Self.pair(.alcohol, .heartRateVariability)
        let alcoholRow = Self.row(
            alcohol, lag: 1,
            status: Self.found(Self.link(alcohol, lag: 1, split: .noneVersusSome, confidence: .low, overlap: true)))
        #expect(ConnectionLabels.comparison(alcoholRow) == "none: 54 ms · any: 44 ms")
        #expect(ConnectionLabels.title(alcoholRow) == "Alcohol and heart rate variability (SDNN) the next day")
        #expect(ConnectionLabels.overlap(alcoholRow) == "Often on the same days as caffeine and alcohol")

        let bedtime = Self.pair(.bedtime, .heartRateVariability)
        let bedtimeRow = Self.row(
            bedtime, lag: 1, status: Self.found(Self.link(bedtime, lag: 1, split: .thirds, confidence: .high)))
        let groups = try #require(ConnectionLabels.groups(bedtimeRow.status.finding!))
        #expect(groups.less.hasSuffix("or earlier") && groups.more.hasSuffix("or later"))

        let sleepMood = Self.row(Self.pair(.sleepDuration, .mood), status: .needsMoreDays(have: 6, need: 28))
        #expect(ConnectionLabels.title(sleepMood) == "Sleep and mood within a week")
        #expect(ConnectionLabels.status(sleepMood) == "Needs more days (6 of 28)")
        #expect(
            ConnectionLabels.accessibilitySentence(sleepMood)
                == "Sleep and mood within a week: needs more days (6 of 28).")

        let alcoholHRV = Self.row(alcohol, status: .noClearPattern(days: 84))
        #expect(ConnectionLabels.title(alcoholHRV) == "Alcohol and heart rate variability (SDNN) up to a week later")
        #expect(ConnectionLabels.status(alcoholHRV) == "No clear pattern in 84 days")

        let protein = Self.row(Self.pair(.protein, .mood), status: .notRecorded(.protein))
        #expect(ConnectionLabels.status(protein) == "Protein not recorded in the last 13 weeks")
        #expect(
            ConnectionLabels.notRecorded([.mood, .protein, .carbohydrates])
                == "Not recorded in the last 13 weeks: mood, protein and carbohydrates")
    }

    @Test func summaryCountsEachKindOfRow() {
        let found = Self.rows.first { $0.status.finding != nil }!
        let unclear = Self.rows.first { $0.status == .noClearPattern(days: 84) }!
        let waiting = Self.rows.first { $0.status == .needsMoreDays(have: 6, need: 28) }!
        let board = ConnectionBoard(rows: [found, unclear, unclear, waiting], usual: [:], windowDays: 91)
        #expect(
            ConnectionLabels.summary(board)
                == "Last 13 weeks: 1 found, 2 with no clear pattern, 1 without enough data yet")
    }
}
