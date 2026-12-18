import XCTest
import UIKit

// Private O10 proposal. Fixed DEBUG fixture modes create actual isolated stores;
// no UI-only rows, default data, real connectivity or Health data are used.
final class OwnerPracticeReviewUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    #if DEBUG && targetEnvironment(simulator)
    @MainActor func testReplaySeeksAndReopensCorrectedOwnerAttempt() {
        let app = open(mode: "replay")
        let detail = app.scrollViews["recordingDetailScreen"]
        let review = app.scrollViews["review.screen"]
        let editor = app.scrollViews["review.editor"]
        let play = app.buttons["review.play"]
        let seek = app.sliders["review.seek"]
        let attempt = app.buttons["review.attempt.0"]
        func openReview() {
            let openButton = app.buttons["review.open"]
            XCTAssertTrue(openButton.waitForExistence(timeout: 15))
            reveal(openButton, in: detail)
            XCTAssertTrue(openButton.wait(for: \.isEnabled, toEqual: true, timeout: 10))
            openButton.tap()
            XCTAssertTrue(review.waitForExistence(timeout: 15))
            XCTAssertTrue(play.waitForExistence(timeout: 15))
            XCTAssertTrue(play.wait(for: \.isEnabled, toEqual: true, timeout: 15))
            XCTAssertEqual(play.label, "Play")
        }
        func label(_ button: XCUIElement, stroke: String, contact: String) {
            reveal(button, in: review)
            XCTAssertTrue(button.wait(for: \.isEnabled, toEqual: true, timeout: 5))
            button.tap()
            XCTAssertTrue(editor.waitForExistence(timeout: 10))
            for name in ["review.stroke." + stroke, "review.contact." + contact, "review.save"] {
                let choice = app.buttons[name]
                reveal(choice, in: editor)
                XCTAssertTrue(choice.isEnabled)
                choice.tap()
            }
            XCTAssertTrue(editor.waitForNonExistence(timeout: 15))
            XCTAssertTrue(attempt.waitForExistence(timeout: 10))
            XCTAssertTrue(attempt.label.localizedCaseInsensitiveContains(stroke))
            XCTAssertTrue(attempt.label.localizedCaseInsensitiveContains(contact))
            XCTAssertFalse(app.buttons["review.attempt.1"].exists)
        }
        openReview()
        reveal(play, in: review)
        play.tap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "Pause", timeout: 5))
        play.tap()
        XCTAssertTrue(play.wait(for: \.label, toEqual: "Play", timeout: 5))
        reveal(seek, in: review)
        seek.adjust(toNormalizedSliderPosition: 0.25)
        let early = seek.value as? String
        XCTAssertNotNil(early)
        seek.adjust(toNormalizedSliderPosition: 0.6)
        XCTAssertNotEqual(seek.value as? String, early)
        let alignment = app.staticTexts["review.alignment"]
        reveal(alignment, in: review)
        XCTAssertTrue(alignment.label.localizedCaseInsensitiveContains("Estimated alignment"))
        XCTAssertTrue(app.descendants(matching: .any)["review.motion"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["review.gaps"].exists)
        capture("SYNTHETIC-replay-motion", app)
        label(app.buttons["review.add"], stroke: "forehand", contact: "clean")
        label(attempt, stroke: "backhand", contact: "unsure")
        app.buttons["review.close"].tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 10))
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        app.navigationBars["Recording"].buttons.firstMatch.tap()
        let library = app.scrollViews["recordingsScreen"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        let row = app.buttons["recording-A6201022-0010-4000-8000-000000000001"]
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        reveal(row, in: library)
        row.tap()
        XCTAssertTrue(detail.waitForExistence(timeout: 10))
        openReview()
        reveal(attempt, in: review)
        XCTAssertTrue(attempt.label.localizedCaseInsensitiveContains("backhand"))
        XCTAssertTrue(attempt.label.localizedCaseInsensitiveContains("unsure"))
        XCTAssertFalse(app.buttons["review.attempt.1"].exists)
        capture("SYNTHETIC-replay-correction-reopened", app)
        app.buttons["review.close"].tap()
        XCTAssertTrue(review.waitForNonExistence(timeout: 10))
    }

    @MainActor func testNativeFilesCancelReleasesCopyAndAllowsAnotherPreview() {
        let app = open(mode: "mixed")
        let screen = app.scrollViews["recordingDetailScreen"]
        let partial = screen.switches.matching(identifier: "Allow a partial copy").firstMatch
        reveal(partial, in: screen)
        let controls = partial.switches
        let control = controls.firstMatch
        capture("SYNTHETIC-Files-partial-before", app)
        XCTAssertEqual(controls.count, 1, "Partial copy must expose exactly one native switch.")
        XCTAssertTrue(control.isEnabled)
        XCTAssertTrue(control.isHittable)
        XCTAssertEqual(partial.value as? String, "0")
        XCTAssertEqual(control.value as? String, "0")
        control.tap()
        let partialIsOn = NSPredicate { _, _ in
            (partial.value as? String) == "1" && (control.value as? String) == "1"
        }
        let observation = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: partialIsOn, object: nil)], timeout: 5)
        let after = partial.value as? String
        let nativeAfter = control.value as? String
        if observation != .completed || after != "1" || nativeAfter != "1" {
            capture("SYNTHETIC-Files-partial-unconfirmed", app)
        }
        XCTAssertEqual(observation, .completed, "Both partial copy values must turn on after one native tap.")
        XCTAssertEqual(after, "1")
        XCTAssertEqual(nativeAfter, "1")

        let check = screen.buttons["checkVideoMotionCopy"]
        let summary = screen.staticTexts["videoMotionCopySummary"]
        let saveCopy = screen.buttons["saveVideoMotionCopy"]
        let cancelled = screen.staticTexts["Copy cancelled."]
        let filesSave = app.buttons["DOCPicker.actionButton"]
        let cancelButton = app.buttons["Cancel"]
        let cancelItem = app.otherElements["Cancel"]
        for attempt in 1...2 {
            reveal(check, in: screen)
            XCTAssertTrue(check.isEnabled)
            check.tap()
            XCTAssertTrue(summary.waitForExistence(timeout: 15))
            XCTAssertTrue(summary.label.hasPrefix("Partial copy"))
            XCTAssertTrue(screen.staticTexts["Original Watch motion samples included."].exists)
            XCTAssertTrue(screen.staticTexts["Video and audio omitted."].exists)
            XCTAssertFalse(cancelled.exists)
            reveal(saveCopy, in: screen)
            XCTAssertFalse(filesSave.exists)
            if attempt == 1 {
                saveCopy.tap()
                // Checking the file also shows an in-app Cancel button.
                guard filesSave.waitForExistence(timeout: 15), filesSave.label == "Save",
                      !screen.buttons["Cancel"].exists else {
                    capture("SYNTHETIC-Files-picker-unconfirmed", app)
                    XCTFail("Could not identify the Files picker. No destination was selected.")
                    return
                }
                capture("SYNTHETIC-Files-picker", app)
                XCTAssertFalse(check.exists, "The app released its copy while Files still had it open.")
                XCTAssertFalse(screen.staticTexts["Files could not open. Return to this set and try again."].exists)
                XCTAssertFalse(cancelled.exists)
                XCTAssertTrue(screen.staticTexts["Choose a destination or cancel in Files."].exists)
                // At a local folder the Cancel proxy may actually cover More.
                // Only go back to Browse. Never enter a location or touch More.
                let bar = app.navigationBars["FullDocumentManagerViewControllerNavigationBar"]
                let browse = bar.buttons["BackButton"]
                let more = bar.buttons["OverflowBarButtonItem"]
                if browse.exists, browse.label == "Browse" {
                    guard browse.isHittable, bar.staticTexts["On My iPhone"].exists else {
                        capture("SYNTHETIC-Files-location-unconfirmed", app)
                        XCTFail("Expected a local folder or Browse.")
                        return
                    }
                    browse.tap()
                }
                let filesCancel = cancelButton.waitForExistence(timeout: 3) ? cancelButton : cancelItem
                guard filesCancel.exists, filesCancel.label == "Cancel", filesCancel.isHittable,
                      !more.exists || !filesCancel.frame.intersects(more.frame),
                      !filesSave.exists || !filesCancel.frame.intersects(filesSave.frame),
                      !screen.buttons["Cancel"].exists else {
                    capture("SYNTHETIC-Files-cancel-unconfirmed", app)
                    XCTFail("Could not identify the system Cancel action.")
                    return
                }
                filesCancel.tap()
                XCTAssertTrue(filesSave.waitForNonExistence(timeout: 10))
            } else {
                let discard = screen.buttons["Cancel"]
                reveal(discard, in: screen)
                discard.tap()
            }
            XCTAssertTrue(cancelled.waitForExistence(timeout: 15))
            XCTAssertFalse(summary.exists)
            reveal(cancelled, in: screen)
            capture("SYNTHETIC-Files-cancelled-\(attempt)", app)
        }
    }
    #endif

    @MainActor func testBothManualStrokesHaveOwnerCoverageAndExplicitExportPreview() throws {
        let app = open(mode: "included")
        let screen = app.scrollViews["recordingDetailScreen"]
        let scope = app.staticTexts["ownerPracticeScope"]
        reveal(scope, in: screen)
        XCTAssertTrue(scope.label.localizedCaseInsensitiveContains("owner"))
        let intent = app.staticTexts["recordedIntendedShotType"]
        reveal(intent, in: screen)
        XCTAssertTrue(intent.label.localizedCaseInsensitiveContains("forehand"))
        let measurement = app.staticTexts["ownerPracticeMeasurementNotice"]
        reveal(measurement, in: screen)
        XCTAssertTrue(measurement.label.localizedCaseInsensitiveContains("manual"))
        XCTAssertTrue(measurement.label.localizedCaseInsensitiveContains("quality"))
        let heart = app.staticTexts["ownerHeartRateCoverage"]
        reveal(heart, in: screen); XCTAssertFalse(heart.label.isEmpty)
        let recovery = app.staticTexts["ownerRecovery60"]
        reveal(recovery, in: screen)
        XCTAssertTrue(recovery.label.localizedCaseInsensitiveContains("missing"), "Sparse fixture must not invent a 60-second recovery value")
        let export = app.buttons["prepareRecordingExport"]
        reveal(export, in: screen); export.tap()
        let preview = app.scrollViews["ownerPracticeExportPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        for identifier in ["exportWearer", "exportPracticeInventory", "exportHeartRateInclusion"] {
            let element = app.staticTexts[identifier]; reveal(element, in: preview)
            XCTAssertFalse(element.label.isEmpty)
        }
        let inventory = app.staticTexts["exportPracticeInventory"].label.lowercased()
        XCTAssertTrue(inventory.contains("forehand") && inventory.contains("backhand"))
        XCTAssertFalse(app.buttons["shareRecordingExport"].exists, "Review the scope before preparing a shareable file")
        app.buttons["confirmPracticeExport"].tap()
        XCTAssertTrue(app.buttons["shareRecordingExport"].waitForExistence(timeout: 5))
        capture("SYNTHETIC-O10-owner-export-reviewed", app)
    }

    @MainActor func testExcludedAbsentAndLegacyEvidenceNeverInventsHeartRate() {
        for mode in ["excluded", "absent", "legacy"] {
            let app = open(mode: mode)
            let screen = app.scrollViews["recordingDetailScreen"]
            if mode == "legacy" {
                let legacy = app.staticTexts["legacyOwnerEvidenceNotice"]
                reveal(legacy, in: screen)
                XCTAssertTrue(legacy.label.localizedCaseInsensitiveContains("unassigned"))
                XCTAssertFalse(app.staticTexts["ownerPracticeScope"].exists)
                XCTAssertFalse(app.buttons["deleteEntirePractice"].exists)
            } else {
                let coverage = app.staticTexts["ownerHeartRateCoverage"]
                reveal(coverage, in: screen)
                XCTAssertTrue(coverage.label.localizedCaseInsensitiveContains(mode == "excluded" ? "excluded" : "no accessible"))
                XCTAssertFalse(app.otherElements["ownerHeartRateTrace"].exists)
            }
            capture("SYNTHETIC-O10-\(mode)", app)
            app.terminate()
        }
    }

    @MainActor func testWholePracticeDeleteRequiresExplicitScopeAndShowsPeerPending() {
        let app = open(mode: "included", offlinePeer: true)
        let screen = app.scrollViews["recordingDetailScreen"]
        let delete = app.buttons["deleteEntirePractice"]
        reveal(delete, in: screen); delete.tap()
        let sheet = app.scrollViews["deleteConfirmationSheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        let warning = app.staticTexts["deleteConfirmationWarning"]
        reveal(warning, in: sheet)
        let text = warning.label.lowercased()
        XCTAssertTrue(text.contains("entire practice") && text.contains("both"))
        XCTAssertTrue(text.contains("export") && text.contains("health"))
        app.buttons["cancelPracticeDeletion"].tap()
        XCTAssertTrue(screen.waitForExistence(timeout: 5))
        reveal(delete, in: screen); delete.tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        app.buttons["confirmPracticeDeletion"].tap()
        let pending = app.staticTexts["practiceDeletionStatus"]
        XCTAssertTrue(pending.waitForExistence(timeout: 10))
        XCTAssertTrue(pending.label.localizedCaseInsensitiveContains("Watch cleanup pending"), pending.label)
        XCTAssertFalse(pending.label.localizedCaseInsensitiveContains("both devices deleted"))
        XCTAssertFalse(app.buttons["recording-A6201022-0010-4000-8000-000000000001"].exists)
        XCTAssertTrue(app.staticTexts["Record your first set on your Watch"].exists)
        capture("SYNTHETIC-O10-delete-peer-pending", app)
    }

    @MainActor func testLargestTextPortraitReviewAccessibility() throws { try largeText(.portrait) }
    @MainActor func testLargestTextLandscapeReviewAccessibility() throws { try largeText(.landscapeLeft) }
    @MainActor func testStandardTextPortraitReviewContrast() throws { try standardTextContrast(.portrait) }
    @MainActor func testStandardTextLandscapeReviewContrast() throws { try standardTextContrast(.landscapeLeft) }

    @MainActor private func standardTextContrast(_ orientation: UIDeviceOrientation) throws {
        let app = open(mode: "included", orientation: orientation)
        try app.performAccessibilityAudit(for: [.contrast])
        capture("SYNTHETIC-O10-standard-initial-\(orientation.rawValue)", app)
        let export = app.buttons["prepareRecordingExport"]
        reveal(export, in: app.scrollViews["recordingDetailScreen"])
        XCTAssertTrue(export.isHittable && export.isEnabled)
        // Capture scrolled controls for rendered-color review. Native audits run at the
        // canonical initial position, where scroll-edge occlusion cannot corrupt their crops.
        capture("SYNTHETIC-O10-standard-export-\(orientation.rawValue)", app)
    }

    @MainActor private func largeText(_ orientation: UIDeviceOrientation) throws {
        let app = open(mode: "included", large: true, orientation: orientation)
        try app.performAccessibilityAudit(for: [.contrast, .sufficientElementDescription, .hitRegion, .textClipped, .trait]) { issue in
            print("O10 audit type: \(issue.auditType)")
            print("O10 audit compact description: \(issue.compactDescription)")
            print("O10 audit detailed description: \(issue.detailedDescription)")
            print("O10 audit offending element: \(issue.element?.debugDescription ?? "<nil>")")
            self.capture("SYNTHETIC-O10-audit-issue-\(orientation.rawValue)", app)
            return false
        }
        let scroll = app.scrollViews["recordingDetailScreen"]
        capture("SYNTHETIC-O10-largest-initial-\(orientation.rawValue)", app)
        let receipt = app.staticTexts["Verified receipt on this iPhone"]
        reveal(receipt, in: scroll)
        captureElement("hero-receipt-\(orientation.rawValue)", receipt, app)
        captureElement("navigation-\(orientation.rawValue)", app.navigationBars.firstMatch, app)
        for identifier in ["ownerPracticeScope", "ownerHeartRateCoverage", "ownerRecovery60"] {
            let value = app.staticTexts[identifier]
            reveal(value, in: scroll)
            XCTAssertTrue(value.isHittable && !value.label.isEmpty)
            XCTAssertLessThanOrEqual(value.frame.width, scroll.frame.width)
            captureElement("\(identifier)-\(orientation.rawValue)", value, app)
        }
        let addAttempt = app.buttons["addAttempt"]
        reveal(addAttempt, in: scroll)
        XCTAssertTrue(addAttempt.isHittable && addAttempt.isEnabled && !addAttempt.label.isEmpty)
        captureElement("addAttempt-\(orientation.rawValue)", addAttempt, app)
        let intendedShot = app.staticTexts["recordedIntendedShotType"]
        reveal(intendedShot, in: scroll)
        XCTAssertTrue(intendedShot.isHittable && !intendedShot.label.isEmpty)
        XCTAssertLessThanOrEqual(intendedShot.frame.width, scroll.frame.width)
        captureElement("intendedShot-\(orientation.rawValue)", intendedShot, app)
        XCTAssertEqual(app.staticTexts["recordedDrillRawValue"].label, "Stored value: forehandGroundstroke")
        XCTAssertEqual(app.staticTexts["recordedProtocolVersion"].label, "Protocol: owner-manual-training-logger-1")
        for identifier in ["prepareRecordingExport", "deleteEntirePractice"] {
            let button = app.buttons[identifier]; reveal(button, in: scroll)
            XCTAssertTrue(button.isHittable && button.isEnabled && !button.label.isEmpty)
            captureElement("\(identifier)-\(orientation.rawValue)", button, app)
        }
        let secondary = app.staticTexts["Nothing is automatically uploaded to a public or shared folder."]
        reveal(secondary, in: scroll)
        XCTAssertTrue(secondary.isHittable && !secondary.label.isEmpty)
        captureElement("secondary-\(orientation.rawValue)", secondary, app)
        // These retained screenshots are the explicit visual-review evidence for the existing
        // black/turquoise/white theme; a successful audit alone does not certify the palette.
        capture("SYNTHETIC-O10-largest-\(orientation.rawValue)", app)
    }

    @MainActor private func open(mode: String, large: Bool = false, orientation: UIDeviceOrientation = .portrait,
                                 offlinePeer: Bool = false) -> XCUIApplication {
        let originalAppearance = XCUIDevice.shared.appearance
        addTeardownBlock { await MainActor.run { XCUIDevice.shared.appearance = originalAppearance; XCUIDevice.shared.orientation = .portrait } }
        XCUIDevice.shared.appearance = .dark; XCUIDevice.shared.orientation = orientation
        let app = XCUIApplication()
        app.launchArguments = ["--owner-practice-review-fixture=\(mode)"]
        if offlinePeer { app.launchArguments.append("--offline-review-peer") }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        let home = app.scrollViews["homeScreen"]
        XCTAssertTrue(home.waitForExistence(timeout: 10))
        let sessions = app.buttons["recordingLibraryLink"]
        reveal(sessions, in: home); sessions.tap()
        let library = app.scrollViews["recordingsScreen"]
        XCTAssertTrue(library.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["SYNTHETIC UI REVIEW"].exists)
        let row = app.buttons["recording-A6201022-0010-4000-8000-000000000001"]
        XCTAssertTrue(row.waitForExistence(timeout: mode == "replay" ? 40 : 10)); reveal(row, in: library); row.tap()
        XCTAssertTrue(app.scrollViews["recordingDetailScreen"].waitForExistence(timeout: 10))
        return app
    }
    @MainActor private func reveal(_ element: XCUIElement, in scroll: XCUIElement) {
        for _ in 0..<30 {
            let navigation = XCUIApplication().navigationBars.firstMatch
            let top = max(scroll.frame.minY, navigation.exists ? navigation.frame.maxY : scroll.frame.minY)
            let viewport = CGRect(x: scroll.frame.minX + 4, y: top + 8, width: scroll.frame.width - 8,
                height: max(1, scroll.frame.maxY - top - 28))
            if element.exists && element.isHittable && viewport.contains(CGPoint(x: element.frame.midX, y: element.frame.midY)) { return }
            if element.exists && !element.frame.isEmpty {
                // A fast flick can jump over a target repeatedly in landscape. Once its
                // frame is known, drag only the distance needed within the usable viewport.
                let distance = min(abs(element.frame.midY - viewport.midY), viewport.height * 0.7)
                let direction: CGFloat = element.frame.midY < viewport.midY ? 1 : -1
                let origin = scroll.coordinate(withNormalizedOffset: .zero)
                let start = origin.withOffset(CGVector(dx: viewport.midX - scroll.frame.minX,
                    dy: viewport.midY - scroll.frame.minY - direction * distance / 2))
                let end = origin.withOffset(CGVector(dx: viewport.midX - scroll.frame.minX,
                    dy: viewport.midY - scroll.frame.minY + direction * distance / 2))
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
            } else {
                scroll.swipeUp(velocity: .fast)
            }
        }
        XCTFail("Required review control was not reachable: \(element)")
    }
    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = name; image.lifetime = .keepAlways; add(image)
        let tree = XCTAttachment(string: app.debugDescription); tree.name = name + "-accessibility"; tree.lifetime = .keepAlways; add(tree)
    }
    @MainActor private func captureElement(_ name: String, _ element: XCUIElement, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: element.screenshot())
        image.name = "SYNTHETIC-O10-role-" + name; image.lifetime = .keepAlways; add(image)
        let geometry = XCTAttachment(string: "\(element.debugDescription)\nWindow: \(app.frame)")
        geometry.name = "SYNTHETIC-O10-role-" + name + "-geometry"
        geometry.lifetime = .keepAlways; add(geometry)
        capture("SYNTHETIC-O10-viewport-" + name, app)
    }
}
