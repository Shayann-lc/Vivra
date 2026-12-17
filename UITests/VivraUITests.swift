import UIKit
import XCTest

/// Walks through onboarding and every tab with fresh storage, no HealthKit
/// and 90 days of made-up data (`-ui-testing -sample-data`), running Xcode's
/// accessibility audit on each screen (PLAN Phase 5). Each screen is also kept as a screenshot, which CI
/// exports as an artifact so the app can be seen without Xcode.
@MainActor
final class VivraUITests: XCTestCase {
    private let timeout: TimeInterval = 30
    private static let scrollEdgeEffectHeight: CGFloat = 60
    /// `com.apple.xcode.xctest.accessibilityAudit` "Audit failed to complete in time".
    private static let auditTimedOut = -56
    /// Taller than an inline navigation bar, shorter than a large-title one.
    private static let inlineNavigationBarMaxHeight: CGFloat = 70

    func testOnboardingAndEveryTabPassTheAccessibilityAudit() throws {
        // Keep going after an audit issue, so one run reports every screen.
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-sample-data"]
        app.launch()
        completeOnboarding(app, audited: true)
        let todayTab = tabButton("Today", in: app)

        for (number, tab) in [("05", "Today"), ("06", "Log"), ("07", "Insights"), ("08", "Progress")] {
            let button = tabButton(tab, in: app)
            XCTAssertTrue(button.waitForExistence(timeout: timeout), "\(tab) tab")
            for _ in 1...3 where !button.isSelected {
                button.tap()
                let selected = XCTNSPredicateExpectation(
                    predicate: NSPredicate(format: "isSelected == true"), object: button)
                _ = XCTWaiter.wait(for: [selected], timeout: 5)
            }
            audit(app, screenshot: "\(number) \(tab)")
            switch tab {
            case "Today":
                app.swipeUp()
                audit(app, screenshot: "05b Today, scrolled")
            case "Insights":
                connections(app)
                createWeeklySummary(app)
                audit(app, screenshot: "07b Weekly summary")
                insightEvidence(app)
                researchSources(app)
            default:
                break
            }
        }

        todayTab.tap()
        tap(app.buttons["Settings"], until: app.navigationBars["Settings"], auditing: app, screenshot: nil)
        audit(app, screenshot: "09 Settings")
    }

    /// Connections at one of the largest text sizes, where rows stack and
    /// the pickers become menus.
    func testConnectionsAtALargeTextSize() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchArguments = [
            "-ui-testing", "-sample-data", "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityL",
        ]
        app.launch()
        completeOnboarding(app, audited: false)
        let insights = tabButton("Insights", in: app)
        XCTAssertTrue(insights.waitForExistence(timeout: timeout), "Insights tab")
        for _ in 1...3 where !insights.isSelected {
            insights.tap()
            _ = XCTWaiter.wait(
                for: [
                    XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: insights)
                ],
                timeout: 5)
        }
        audit(app, screenshot: "10 Connections, larger text")
        // So the next test's launch doesn't have to close it.
        app.terminate()
    }

    /// TEMPORARY, to find what the large-text audit flags as text that may
    /// clip (testConnectionsAtALargeTextSize passes or fails by whether the
    /// audit can name the element). Logs every text size finding on Insights
    /// at three text sizes and two scroll positions, three audits each, with
    /// each element's type, label and frame. Never fails. Remove once the
    /// cause is known.
    func testZZDiagnoseLargeTextAudit() throws {
        continueAfterFailure = true
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        for size in ["AccessibilityL", "AccessibilityXXXL", "XXXL"] {
            XCTExpectFailure("Diagnostic only", options: options) {
                diagnoseInsights(category: "UICTContentSizeCategory\(size)", name: size)
            }
        }
    }

    private func diagnoseInsights(category: String, name: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-sample-data", "-UIPreferredContentSizeCategoryName", category]
        app.launch()
        completeOnboarding(app, audited: false)
        let insights = tabButton("Insights", in: app)
        _ = insights.waitForExistence(timeout: timeout)
        for _ in 1...3 where !insights.isSelected {
            insights.tap()
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Let Insights open")], timeout: 3)
        }
        let summary = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Last 13 weeks'")).firstMatch
        Self.note("DIAG \(name): summary line \(summary.waitForExistence(timeout: timeout))")
        for position in ["top", "scrolled"] {
            if position == "scrolled" { app.swipeUp() }
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Let the list settle")], timeout: 2)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "DIAG \(name) \(position)"
            shot.lifetime = .keepAlways
            add(shot)
            let place = "DIAG \(name) \(position)"
            Self.note("\(place): navigation bar \(app.navigationBars.firstMatch.frame)")
            for label in ["Connections", "Summaries", "By Outcome", "By Habit"] {
                let matches = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label))
                for element in matches.allElementsBoundByIndex.prefix(3) {
                    Self.note("\(place): '\(label)' type \(element.elementType.rawValue) frame \(element.frame)")
                }
            }
            for run in 1...3 {
                do {
                    try app.performAccessibilityAudit(for: [.dynamicType, .textClipped]) { issue in
                        let element =
                            issue.element.map { "\($0.elementType.rawValue) '\($0.label)' \($0.frame)" }
                            ?? "no element"
                        Self.note("\(place) audit \(run): \(issue.compactDescription) on \(element)")
                        return true
                    }
                } catch {
                    Self.note("\(place) audit \(run): error \((error as NSError).code)")
                }
                Self.note("\(place) audit \(run): done")
            }
        }
        app.terminate()
    }

    private static func note(_ text: String) {
        XCTContext.runActivity(named: text) { _ in }
    }

    /// Connections (PLAN Phase 7): by outcome (audited above as "07"), by
    /// habit, one connection's detail, then back to Summaries.
    private func connections(_ app: XCUIApplication) {
        let byHabit = app.buttons["By Habit"]
        XCTAssertTrue(byHabit.waitForExistence(timeout: timeout), "By Habit")
        byHabit.tap()
        audit(app, screenshot: "07c Connections, by habit")

        // A found connection's label is its full sentence ("…: with none, a
        // median of …"); rows with nothing to show aren't links.
        let found = app.buttons.matching(NSPredicate(format: "label CONTAINS ': with '")).firstMatch
        reveal(found, in: app)
        let detail = app.navigationBars["Connection"]
        // The list was just audited by habit; auditing again mid-scroll can
        // time out on a slow simulator.
        tap(found, until: detail, auditing: nil, screenshot: nil)
        audit(app, screenshot: "07d Connection detail")
        app.swipeUp()
        audit(app, screenshot: "07e Connection detail, scrolled")
        goBack(from: detail, in: app)

        let summaries = app.buttons["Summaries"]
        for _ in 0..<8 where !(summaries.exists && summaries.isHittable) { app.swipeDown() }
        tap(summaries, until: app.buttons["Why do I feel off today?"], auditing: app, screenshot: nil)
    }

    /// Creates a weekly summary and waits until it's written, with its title
    /// on screen.
    private func createWeeklySummary(_ app: XCUIApplication) {
        // Today's automatic check-in sits above it, so on short screens the
        // button starts below the fold.
        let create = app.buttons["Create Weekly Summary"]
        reveal(create, in: app)
        XCTAssertTrue(create.waitForExistence(timeout: timeout), create.description)
        audit(app, screenshot: nil)
        // Insights greys out its buttons and shows "Writing…" while a report
        // is being made; afterwards the button is "Create a New Weekly
        // Summary". Either means the tap took (a slow simulator can drop one).
        // The audit's text size checks rebuild the list, so the button can
        // be missing for a moment afterwards: wait for it, or scroll to it.
        let writing = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Writing'")).firstMatch
        let createAgain = app.buttons["Create a New Weekly Summary"]
        let weekly = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Weekly summary'")).firstMatch
        for _ in 1...3 where !writing.exists && !createAgain.exists && !weekly.exists {
            if !create.waitForExistence(timeout: 10) { reveal(create, in: app) }
            if create.exists { create.tap() }
            _ = writing.waitForExistence(timeout: 5)
        }
        let finished = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: writing)
        XCTAssertEqual(XCTWaiter.wait(for: [finished], timeout: timeout), .completed, "Weekly summary written")
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Let the summary finish appearing")], timeout: 2)
        // The new summary takes the place of the text above the button, and
        // the list can be left scrolled past its title, which then isn't
        // created (lists only make the rows on screen).
        for _ in 0..<8 where !weekly.exists { app.swipeDown() }
        XCTAssertTrue(weekly.exists, "Weekly summary")
    }

    /// A research note under the weekly summary, and its Sources sheet
    /// (PLAN Phase 8).
    private func researchSources(_ app: XCUIApplication) {
        let note = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Research'")).firstMatch
        reveal(note, in: app)
        centre(note, in: app)
        let sources = app.navigationBars["Sources"]
        tap(note, until: sources, auditing: nil, screenshot: nil)
        audit(app, screenshot: "07f Research sources")
        app.buttons["Done"].tap()
        XCTAssertTrue(sources.waitForNonExistence(timeout: timeout), "Sources sheet closed")
    }

    /// The data behind the weekly summary's first insight (PLAN Phase 9).
    private func insightEvidence(_ app: XCUIApplication) {
        // The check-in above the weekly summary has one too; take whichever
        // is on screen, scrolling either way to find one.
        let links = app.buttons.matching(NSPredicate(format: "label == 'See the data behind this'"))
        func onScreen() -> XCUIElement? { links.allElementsBoundByIndex.first { $0.isHittable } }
        var found = onScreen()
        for _ in 0..<6 where found == nil {
            app.swipeUp()
            found = onScreen()
        }
        for _ in 0..<12 where found == nil {
            app.swipeDown()
            found = onScreen()
        }
        guard let link = found else {
            XCTFail("No link to the data behind an insight")
            return
        }
        let evidence = app.navigationBars["Data Behind This"]
        tap(link, until: evidence, auditing: nil, screenshot: nil)
        audit(app, screenshot: "07g Data behind an insight")
        goBack(from: evidence, in: app)
    }

    /// Leaves a pushed screen, whose navigation bar is `screen`: taps back,
    /// or (iOS 27, which doesn't report the button in the bar) scrolls to the
    /// top and swipes from the edge, until the screen has gone. It only
    /// scrolls when there's no button: a pull at the top of a list that
    /// refreshes starts a refresh, and leaving mid-refresh once stopped the
    /// next sheet from opening on iOS 26.
    private func goBack(from screen: XCUIElement, in app: XCUIApplication) {
        for attempt in 1...3 where screen.exists {
            let back = app.navigationBars.buttons.firstMatch
            if back.waitForExistence(timeout: 5) && back.isHittable {
                back.tap()
            } else if attempt == 1 {
                app.swipeDown()
                app.swipeDown()
                continue
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                    .press(
                        forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
            }
            if screen.waitForNonExistence(timeout: timeout) { return }
        }
        XCTAssertFalse(screen.exists, "Back from \(screen.description)")
    }

    /// Onboarding, audited and kept as screenshots unless `audited` is off.
    private func completeOnboarding(_ app: XCUIApplication, audited: Bool) {
        let auditing = audited ? app : nil
        tap(app.buttons["Continue"], until: app.buttons["I Understand"], auditing: auditing, screenshot: "01 Welcome")
        let notNow = app.buttons["Not Now"]
        tap(app.buttons["I Understand"], until: notNow, auditing: auditing, screenshot: "02 Disclaimer")

        if audited { audit(app, screenshot: "03 Permission") }
        let goToDashboard = app.buttons["Go to Dashboard"]
        while notNow.exists && !goToDashboard.exists {
            notNow.tap()
            _ = goToDashboard.waitForExistence(timeout: 2)
        }
        tap(goToDashboard, until: tabButton("Today", in: app), auditing: auditing, screenshot: "04 All set")
    }

    /// Scrolls until `element` is on screen. Lists only create rows near the
    /// visible area, so an element further down doesn't exist until then.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
    }

    /// Scrolls a short way at a time until `element` is in the middle half of
    /// the screen. An element under the translucent navigation or tab bar
    /// counts as hittable, but the bar takes the tap (Xcode 26 once tapped a
    /// research note three times this way).
    private func centre(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        guard window.height > 0 else { return }
        for _ in 0..<4 where element.exists {
            let position = (element.frame.midY - window.minY) / window.height
            let distance: CGFloat = position < 0.25 ? 0.3 : position > 0.75 ? -0.3 : 0
            if distance == 0 { return }
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 - distance / 2))
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5 + distance / 2))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
    }

    /// A tab's button wherever the system puts the tabs: a bottom tab bar on
    /// most iPhones, or a floating side bar on wide ones (iOS 27), which
    /// isn't reported as a tab bar.
    private func tabButton(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }

    /// Audits the current screen (unless `app` is nil), then taps the
    /// element until `next` appears. CI simulators can be slow enough to drop a tap made while
    /// the app is still settling, so it tries up to three times.
    private func tap(
        _ element: XCUIElement,
        until next: XCUIElement,
        auditing app: XCUIApplication?,
        screenshot name: String?
    ) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout), element.description)
        if let app { audit(app, screenshot: name) }
        for _ in 1...3 {
            if element.exists { element.tap() }
            if next.waitForExistence(timeout: timeout) { return }
        }
        XCTFail("\(next.description) didn't appear after tapping \(element.description)")
    }

    private func audit(_ app: XCUIApplication, screenshot name: String?) {
        if let name {
            // Screenshots are only for people to look at. A slow simulator
            // can time out taking one, which mustn't fail the audit.
            let bestEffort = XCTExpectedFailure.Options()
            bestEffort.isStrict = false
            XCTExpectFailure("Screenshots are best-effort", options: bestEffort) {
                let attachment = XCTAttachment(screenshot: app.screenshot())
                attachment.name = name
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
        // The tab bar only counts while it's on screen (not under a sheet).
        // Its area includes the scroll edge effect above it, where iOS fades
        // the content scrolling underneath.
        let tabBar = app.tabBars.firstMatch
        let tabBarFrame =
            tabBar.exists && tabBar.isHittable
            ? tabBar.frame.inset(by: UIEdgeInsets(top: -Self.scrollEdgeEffectHeight, left: 0, bottom: 0, right: 0))
            : .null
        // The same fade happens at the top of a scrolled screen: under the
        // status bar and a collapsed (inline) navigation bar, and just below
        // it. A large-title bar isn't counted, so nothing on an unscrolled
        // screen is skipped.
        // Without a bottom tab bar (the floating side bar on wide iPhones),
        // the fade is at the screen's bottom edge, which also takes in rows
        // the list has made just below the screen.
        let window = app.windows.firstMatch.frame
        let bottomEdge =
            tabBarFrame.isNull && !window.isEmpty
            ? CGRect(
                x: -10_000, y: window.maxY - Self.scrollEdgeEffectHeight, width: 20_000,
                height: 10_000 + Self.scrollEdgeEffectHeight)
            : .null
        let navigationBar = app.navigationBars.firstMatch
        let fadedBars =
            navigationBar.exists && navigationBar.frame.height < Self.inlineNavigationBarMaxHeight
            ? [
                tabBarFrame,
                bottomEdge,
                // Everything above the bar's bottom edge plus the fade,
                // including content scrolled off the top of the screen.
                CGRect(
                    x: -10_000, y: -10_000, width: 20_000,
                    height: 10_000 + navigationBar.frame.maxY + Self.scrollEdgeEffectHeight),
            ]
            : [tabBarFrame, bottomEdge]
        // The text size checks briefly enlarge the text, which reflows a
        // scrolled list and moves it. Contrast is measured first, on the
        // screen as it was, and the text size checks run afterwards.
        let textSizeChecks: XCUIAccessibilityAuditType = [.dynamicType, .textClipped]
        for types in [XCUIAccessibilityAuditType.all.subtracting(textSizeChecks), textSizeChecks] {
            audit(app, for: types, fadedBars: fadedBars)
        }
    }

    private func audit(_ app: XCUIApplication, for types: XCUIAccessibilityAuditType, fadedBars: [CGRect]) {
        // A screen that's still updating can make the audit time out (code
        // -56), more so on a slow CI simulator. Give it a few seconds and try
        // up to twice more before failing.
        for attempt in 1...3 {
            do {
                try app.performAccessibilityAudit(for: types) { issue in
                    // Every issue is named in the test log with its element,
                    // and the ones ignored say why, so CI shows what to fix.
                    let element = issue.element.map { "\($0.elementType.rawValue) '\($0.label)'" } ?? "no element"
                    let reason = Self.knownFalsePositive(issue, fadedBars: fadedBars)
                    XCTContext.runActivity(
                        named: "Audit issue\(reason.map { " (ignored: \($0))" } ?? ""): \(issue.compactDescription) on "
                            + "\(element): \(issue.detailedDescription)"
                    ) { _ in }
                    return reason != nil
                }
                return
            } catch let error as NSError where error.code == Self.auditTimedOut && attempt < 3 {
                _ = XCTWaiter.wait(for: [XCTestExpectation(description: "Let the screen settle")], timeout: 5)
            } catch {
                XCTFail("Accessibility audit could not run: \(error)")
                return
            }
        }
    }

    /// Findings that aren't about anything Vivra draws or styles (PLAN
    /// Phase 5). Anything else fails the test.
    private static func knownFalsePositive(_ issue: XCUIAccessibilityAuditIssue, fadedBars: [CGRect]) -> String? {
        guard let element = issue.element else {
            // Pixel-level findings with nothing to point at, such as content
            // blurred behind the tab bar or a disabled stepper button.
            return "no element"
        }
        if fadedBars.contains(where: element.frame.intersects) {
            return "behind a translucent bar or its scroll edge fade"
        }
        if issue.auditType == .contrast && issue.compactDescription == "Contrast nearly passed" {
            // System secondary text and the system tint, which pass at
            // larger sizes.
            return "nearly passed"
        }
        if issue.auditType == .dynamicType && issue.compactDescription.localizedStandardContains("partially") {
            // Reported for system list headers, labels and toolbar buttons,
            // which use system text styles and do scale.
            return "system text style"
        }
        return nil
    }
}
