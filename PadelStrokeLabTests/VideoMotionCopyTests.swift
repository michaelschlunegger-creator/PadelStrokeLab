import CryptoKit
import Foundation
import Testing
import UIKit
@testable import PadelCore
@testable import PadelStrokeLab

/// Real publication and cleanup with a held UIKit presentation boundary.
/// The fixture exercises archive bytes. It makes no claim about movie playback or Files providers.
@Suite(.serialized) @MainActor struct VideoMotionCopyTests {
    @Test(arguments: ["complete", "partial", "withoutMedia", "withoutMotion"])
    func previewMatchesIndependentCopyAndOnlyTemporaryOutputIsRemoved(mode: String) async throws {
        try await withCopyFixture(partial: mode == "partial") { f in
            let options = VideoMotionCopyOptions(includeMotion: mode != "withoutMotion",
                includeMedia: mode != "withoutMedia", allowPartial: mode != "complete")
            await f.library.prepareVideoCopy(f.binding.recordingID, options: options)
            let preview = try #require(f.copy.preview, "\(String(describing: f.copy.message))")
            #expect(preview.report.binding == f.binding)
            #expect(preview.report.isPartial == (mode != "complete"))
            #expect(preview.report.rawOmitted == !options.includeMotion)
            #expect(preview.report.mediaOmitted == !options.includeMedia)
            #expect(!preview.report.includesHeartRate)
            #expect(f.library.exportURL == nil)
            let url = try f.staged()
            let protection = try Self.protection(of: url)
            let backup = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
            #if targetEnvironment(simulator)
            // Compare with an independently protected file on the exact same filesystem.
            // Some Simulator runtimes accept the write but expose no protection metadata.
            let control = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
            try Data("synthetic protection control".utf8).write(to: control, options: .withoutOverwriting)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete],
                                                  ofItemAtPath: control.path)
            let expected = try Self.protection(of: control)
            try FileManager.default.removeItem(at: control)
            #expect(protection == expected)
            if let expected { #expect(expected == .complete) }
            #else
            #expect(protection == .complete)
            #endif
            #expect(backup == true)
            let host = HeldCopyPicker()
            await f.copy.save(using: host)
            let picker = try #require(host.picker)
            let external = f.root.appendingPathComponent("owner-saved.pslvideo")
            try FileManager.default.copyItem(at: url, to: external)
            host.didPick(external)
            host.didCancel()
            try f.assertRetained(url)
            host.dismissed()
            host.dismissed()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            let report = try VideoMotionArchive.inspect(external)
            #expect(report.binding == f.binding)
            #expect(report.entries == preview.report.entries)
            #expect(report.entries.contains { $0.name == "raw.pslrecording" } == options.includeMotion)
            #expect(!report.entries.contains { $0.name.contains("telemetry") })
            let media = report.entries.filter { $0.name.hasPrefix("media/") }
            #expect(media.count == (options.includeMedia ? 1 : 0))
            if let entry = media.first {
                let digest = SHA256.hash(data: CopyFixture.movie).map { String(format: "%02x", $0) }.joined()
                #expect(entry.sha256 == digest)
            }
            #expect(report.unverifiedMedia.isEmpty == (mode != "partial"))
            let owner = try VideoMotionStore(base: f.base)
            defer { owner.close() }
            let original = try owner.read(f.binding)
            #expect(original.latestAnnotations.count == 1)
            let receipts = try OwnerPracticeTransferInventory.snapshots(base: f.base)
            #expect(receipts.map(\.receipt) == [f.receipt])
            #expect(picker.delegate == nil)
        }
    }

    private static func protection(of url: URL) throws -> FileProtectionType? {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let value = attributes[.protectionKey] else { return nil }
        return try #require(value as? FileProtectionType)
    }

    #if targetEnvironment(simulator)
    @Test(.disabled("Complete file protection requires a physical iPhone. Simulator metadata is only a control comparison."))
    #else
    @Test
    #endif
    func temporaryArchiveRequiresCompleteProtectionOnDevice() async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare()
            let file = try Self.protection(of: url)
            let directory = try Self.protection(of: url.deletingLastPathComponent())
            #expect(file == .complete)
            #expect(directory == .complete)
            f.copy.cancel()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test(arguments: ["partial", "neither", "rawOnly", "reserved", "writer"])
    func activeOrUnapprovedPartialSelectionCannotPublish(mode: String) async throws {
        try await withCopyFixture(partial: mode == "partial", reserved: mode == "reserved") { f in
            let held = mode == "writer" ? try VideoMotionStore(base: f.base) : nil
            defer { held?.close() }
            let options = VideoMotionCopyOptions(includeMotion: mode != "neither",
                includeMedia: !["neither", "rawOnly"].contains(mode), allowPartial: mode == "neither" || mode == "reserved")
            await f.library.prepareVideoCopy(f.binding.recordingID, options: options)
            #expect(f.copy.phase == .idle)
            #expect(f.copy.preview == nil && f.copy.message != nil)
            let host = HeldCopyPicker()
            await f.copy.save(using: host)
            #expect(host.picker == nil)
            #expect(try f.outputs().isEmpty)
        }
    }

    @Test(arguments: ["confirmation", "offscreen", "background", "withdrawal", "replacement", "ingress", "lateIngress"])
    func invalidatedPreviewDoesNotReachThePicker(mode: String) async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare()
            let host = HeldCopyPicker()
            switch mode {
            case "confirmation": host.isReady = false
            case "offscreen": f.library.closeDetail()
            case "background": f.copy.suspend()
            case "withdrawal": await f.library.practiceSetup?.withdrawMotionConsent().value
            case "replacement":
                var bytes = try Data(contentsOf: url)
                bytes[bytes.count - 40] ^= 1
                try bytes.write(to: url)
            default:
                let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(),
                    authority: f.binding.preparation.authority, practiceID: f.binding.practiceID,
                    recordingIDs: [f.binding.recordingID], requester: .watch)
                if mode == "lateIngress" {
                    host.finalReadinessCheck = {
                        do {
                            _ = try f.link.beginWholePracticeDeletion(command, effectiveRecordingIDs: [f.binding.recordingID])
                        } catch { Issue.record("Could not install the deletion fence: \(error)") }
                    }
                } else {
                    _ = try f.link.beginWholePracticeDeletion(command, effectiveRecordingIDs: [f.binding.recordingID])
                }
            }
            await f.copy.save(using: host)
            await f.copy.waitForCleanup()
            #expect(host.picker == nil)
            if mode == "lateIngress" { #expect(host.checks == 2) }
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func busyPreviewDiscardStaysPendingUntilExplicitRetry() async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare()
            let writer = try VideoMotionStore(base: f.base)
            defer { writer.close() }
            f.copy.cancel()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .cleanupPending && f.copy.preview == nil)
            #expect(FileManager.default.fileExists(atPath: url.path))
            let host = HeldCopyPicker()
            await f.copy.save(using: host)
            #expect(host.picker == nil)
            writer.close()
            f.copy.retryCleanup()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func withdrawalAtFinalPresentationCheckDiscardsTheAcquiredArchive() async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare()
            let host = HeldCopyPicker()
            var withdrawal: Task<Void, Never>?
            host.finalReadinessCheck = { withdrawal = f.library.practiceSetup?.withdrawMotionConsent() }
            await f.copy.save(using: host)
            await withdrawal?.value
            await f.copy.waitForCleanup()
            #expect(host.checks == 2)
            #expect(host.picker == nil)
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            let store = try VideoMotionStore(base: f.base)
            store.close()
        }
    }

    @Test(arguments: ["offscreen", "background", "withdrawal", "delete"])
    func interruptedPickerRequiresDismissalAndActualTerminalEvenInReverseOrder(mode: String) async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare(), host = HeldCopyPicker()
            await f.copy.save(using: host)
            let picker = try #require(host.picker)
            let originalDelegate = try #require(picker.delegate)
            let second = HeldCopyPicker()
            await f.copy.save(using: second)
            #expect(second.picker == nil)
            switch mode {
            case "offscreen": f.library.closeDetail()
            case "withdrawal": await f.library.practiceSetup?.withdrawMotionConsent().value
            case "delete":
                await f.library.deletePractice(f.binding.practiceID).value
                #expect(f.library.practiceDeletionMessage?.contains("incomplete") == true)
            default: f.copy.suspend()
            }
            if mode == "background" || mode == "offscreen" {
                // Programmatic dismissal is not a Cancel result. Keep Files available.
                #expect(host.dismissalCount == 0)
                #expect(f.copy.phase == .saving)
                try f.assertRetained(url)
                host.didCancel()
                #expect(host.dismissalCount == 1)
                try f.assertRetained(url)
                host.dismissed()
            } else {
                #expect(host.cancellationNotices == 1 && host.dismissalCount == 0)
                // UIKit may disappear without reporting a terminal result. Even a
                // detached controller must not be treated as a completed Cancel.
                host.detached = true
                f.copy.recheckDismissal()
                host.dismissed()
                host.dismissed()
                try f.assertRetained(url)
                #expect(f.copy.phase == .saving)
                #expect(f.copy.message?.contains("Cancel") == true)
                host.didCancel()
                #expect(host.dismissalCount == 1)
                host.dismissed()
            }
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            if mode == "delete" {
                await f.library.deletePractice(f.binding.practiceID).value
                let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.binding.practiceID)
                #expect(status?.localComplete == true)
                #expect(status?.peerComplete == false)
            } else if mode == "background" {
                let retry = try await f.prepare()
                await f.copy.save(using: second)
                originalDelegate.documentPickerWasCancelled?(picker)
                host.dismissed()
                try f.assertRetained(retry)
                second.didCancel()
                second.dismissed()
                await f.copy.waitForCleanup()
                #expect(f.copy.phase == .idle)
            }
        }
    }

    @Test func refusedPresentationDoesNotWaitForANonexistentConsumer() async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare(), host = HeldCopyPicker()
            host.acceptsPresentation = false
            await f.copy.save(using: host)
            await f.copy.waitForCleanup()
            #expect(host.presentations == 1 && host.picker == nil)
            #expect(f.copy.phase == .idle && f.copy.message != nil)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            let owner = try VideoMotionStore(base: f.base)
            owner.close()
        }
    }

    @Test func lateDetachmentNeedsARealRecheckAfterTheTerminalDelegate() async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare(), host = HeldCopyPicker()
            await f.copy.save(using: host)
            try #require(host.picker != nil)
            host.didCancel()
            host.detached = false
            host.dismissed()
            try f.assertRetained(url)
            #expect(f.copy.phase == .waiting)
            host.detached = true
            f.copy.recheckDismissal()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test(arguments: ["before", "after"])
    func offMainWatchDeleteSerializesWithHandoffAndResumesWithoutRedelivery(mode: String) async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare(), host = HeldCopyPicker()
            let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(),
                authority: f.binding.preparation.authority, practiceID: f.binding.practiceID,
                recordingIDs: [f.binding.recordingID], requester: .watch)
            let bytes = try command.encoded(), connection = f.link
            let send: @MainActor () -> Void = {
                let received = DispatchSemaphore(value: 0)
                DispatchQueue.global().async {
                    connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": bytes])
                    received.signal()
                }
                // A presentation callback under either ingress lock would stall here.
                let result = received.wait(timeout: .now() + 3)
                #expect(result == .success)
            }
            if mode == "before" {
                host.finalReadinessCheck = {
                    #expect(!f.copy.hasClaimedHandoff)
                    send()
                }
            }
            else {
                host.onPresent = {
                    #expect(f.copy.hasClaimedHandoff)
                    send()
                }
            }
            await f.copy.save(using: host)
            if mode == "before" {
                #expect(host.picker == nil && host.presentations == 0)
            } else {
                try #require(host.picker != nil)
                try await copyEventually { host.cancellationNotices == 1 }
                #expect(host.dismissalCount == 0)
                host.dismissed()
                try f.assertRetained(url)
                let previous = try OwnerPracticeDeletion.status(base: f.base, practiceID: command.practiceID)
                #expect(previous == nil)
                host.didCancel()
                host.dismissed()
            }
            try await copyEventually {
                let status = try? OwnerPracticeDeletion.status(base: f.base, practiceID: command.practiceID)
                return status?.localComplete == true && f.library.selected == nil
            }
            let saved = try OwnerPracticeDeletion.status(base: f.base, practiceID: command.practiceID)
            #expect(saved?.command == command)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            #expect(f.copy.phase == .idle)
        }
    }

    @Test(arguments: [false, true])
    func incomingDeleteOfAnotherPracticeWaitsForGlobalLeaseWithoutInterruptingFiles(alsoDeleteSelected: Bool) async throws {
        try await withCopyFixture { f in
            let owner = f.binding.preparation.authority
            let other = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
                preparation: OwnerPreparation(authority: owner, practiceID: UUID(), draft: f.binding.preparation.draft),
                createdAtUnixSeconds: 1_800_000_050, appBuild: "copy-test")
            let store = try VideoMotionStore(base: f.base)
            _ = try store.create(other, authority: owner)
            store.close()
            let url = try await f.prepare(), host = HeldCopyPicker()
            await f.copy.save(using: host)
            try #require(host.picker != nil)
            func send(_ binding: VideoMotionBinding) throws -> OwnerPracticeDeletionCommand {
                let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: owner,
                    practiceID: binding.practiceID, recordingIDs: [binding.recordingID], requester: .watch)
                f.link.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": try command.encoded()])
                return command
            }
            let a = try send(other)
            try await copyEventually { f.copy.hasWaitingDeletion }
            #expect(f.copy.phase == .saving && host.dismissalCount == 0 && host.cancellationNotices == 0)
            try f.assertRetained(url)
            let before = try OwnerPracticeDeletion.status(base: f.base, practiceID: other.practiceID)
            #expect(before == nil)
            if alsoDeleteSelected {
                _ = try send(f.binding)
                try await copyEventually { host.cancellationNotices == 1 }
                #expect(host.dismissalCount == 0)
            }
            host.didCancel()
            try f.assertRetained(url)
            host.dismissed()
            try await copyEventually {
                let status = try? OwnerPracticeDeletion.status(base: f.base, practiceID: other.practiceID)
                let selected = try? OwnerPracticeDeletion.status(base: f.base, practiceID: f.binding.practiceID)
                return status?.localComplete == true && (!alsoDeleteSelected || selected?.localComplete == true)
                    && !f.library.busy
            }
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: other.practiceID)
            #expect(status?.command == a)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            if !alsoDeleteSelected {
                #expect(f.library.selected?.id == f.binding.recordingID)
                let remaining = try VideoMotionStore(base: f.base)
                defer { remaining.close() }
                let session = try remaining.read(f.binding)
                #expect(session.binding == f.binding)
            }
        }
    }

    @Test func replacedFileIsPreservedAndCleanupRemainsPendingUntilExactRetry() async throws {
        try await withCopyFixture { f in
            let url = try await f.prepare(), host = HeldCopyPicker()
            await f.copy.save(using: host)
            try #require(host.picker != nil)
            let moved = f.root.appendingPathComponent("moved.pslvideo")
            try FileManager.default.moveItem(at: url, to: moved)
            try FileManager.default.copyItem(at: moved, to: url)
            host.didCancel()
            host.dismissed()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .cleanupPending)
            #expect(FileManager.default.fileExists(atPath: url.path))
            #expect(FileManager.default.fileExists(atPath: moved.path))
            try FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: moved, to: url)
            f.copy.retryCleanup()
            await f.copy.waitForCleanup()
            #expect(f.copy.phase == .idle)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }
}

@MainActor private final class HeldCopyPicker: VideoMotionCopyPresentation {
    var acceptsPresentation = true
    var presentations = 0
    var detached = true
    var onPresent: (@MainActor () -> Void)?
    var checks = 0
    var finalReadinessCheck: (@MainActor () -> Void)?
    private var available = true
    var isReady: Bool {
        get {
            checks += 1
            if checks == 2 { finalReadinessCheck?() }
            return available
        }
        set { available = newValue }
    }
    var picker: UIDocumentPickerViewController?
    var dismissalCount = 0
    var cancellationNotices = 0
    func requestOwnerCancellation(_ picker: UIDocumentPickerViewController) {
        #expect(picker === self.picker)
        cancellationNotices += 1
    }
    private var completion: (@MainActor () -> Void)?
    func presentCopyPicker(_ picker: UIDocumentPickerViewController) -> Bool {
        presentations += 1
        guard acceptsPresentation else { return false }
        self.picker = picker
        onPresent?()
        return true
    }
    func hasDetached(_ picker: UIDocumentPickerViewController) -> Bool { detached && picker === self.picker }
    func dismissCopyPicker(_ picker: UIDocumentPickerViewController, completion: @escaping @MainActor () -> Void) {
        #expect(picker === self.picker)
        self.completion = completion
        dismissalCount += 1
    }
    func dismissed() { completion?() }
    func didPick(_ url: URL) {
        if let picker { picker.delegate?.documentPicker?(picker, didPickDocumentsAt: [url]) }
    }
    func didCancel() {
        if let picker { picker.delegate?.documentPickerWasCancelled?(picker) }
    }
}

@MainActor private func copyEventually(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now.advanced(by: .seconds(20))
    while !condition() {
        try #require(ContinuousClock.now < deadline, "Expected the retained Watch deletion to resume.")
        try await Task.sleep(for: .milliseconds(20))
    }
}

@MainActor private func withCopyFixture(partial: Bool = false, reserved: Bool = false,
                                       run: (CopyFixture) async throws -> Void) async throws {
    let fixture = try CopyFixture(partial: partial, reserved: reserved)
    defer { try? FileManager.default.removeItem(at: fixture.root) }
    await fixture.library.open(fixture.binding.recordingID)
    try #require(fixture.library.selectedPractice != nil)
    do { try await run(fixture) }
    catch {
        await fixture.library.practiceSetup?.closeForTesting()
        throw error
    }
    await fixture.library.practiceSetup?.closeForTesting()
}

@MainActor struct CopyFixture {
    static let movie = Data("synthetic video and audio".utf8)
    let root: URL, base: URL, binding: VideoMotionBinding, receipt: OwnerPracticeReceipt
    let library: RecordingLibraryModel, link: RecordingConnectivity
    var copy: VideoMotionCopy { library.videoCopy }

    init(partial: Bool, reserved: Bool, nativeReplay: Bool = false) throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("CopyTest-" + UUID().uuidString)
        let base = root.appendingPathComponent("phone"), watchBase = root.appendingPathComponent("watch")
        self.root = root; self.base = base
        for folder in [base, watchBase] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let bootstrap = try OwnerPhoneBootstrap(base: base)
        let epoch = try bootstrap.withStores { setup, _ in try setup.checkedSnapshot().localInstallationEpoch }
        let authority = try OwnerPracticeIdentity.enrolled(ownerID: UUID(), phoneInstallationEpoch: epoch,
            watchInstallationEpoch: UUID(), attestsWatchAccountOwner: true, acceptsMotionStudy: true,
            includesHeartRate: false, decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000,
            policyDigest: OwnerPracticePolicy.digest)
        let watch = try PracticeSetupChannel(base: watchBase, localInstallationEpoch: authority.watchInstallationEpoch,
            device: .watch, intent: .createNew)
        let enrollment = try OwnerAuthorityMutation.enrollment(authority)
        let response = try watch.sequence(enrollment)
        try bootstrap.withStores { _, phone in
            try phone.request(enrollment)
            try watch.acknowledge(phone.mirror(response))
        }
        let draft = try PracticeSetupDraft(originInstallationEpoch: epoch, preparationID: UUID(), revision: 1,
            preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .otherUnclassified,
                captureMode: .videoMotionMixedReferenceV1))
        let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
            preparation: OwnerPreparation(authority: authority, practiceID: UUID(), draft: draft),
            createdAtUnixSeconds: 1_800_000_010, appBuild: "copy-test")
        self.binding = binding
        let paths = try RecordingPaths(base: base)
        if !nativeReplay {
            let store = try VideoMotionStore(base: base)
            defer { store.close() }
            let session = try store.create(binding, authority: authority)
            if !reserved { try Self.finish(store, session: session, partial: partial) }
            store.close()
        }
        receipt = try Self.transfer(binding, watch: watch, watchBase: watchBase, base: base, dense: nativeReplay)
        let connection = RecordingConnectivity(paths: paths, backgroundStateProvider: {
            .init(activated: true, hasContentPending: false)
        }, backgroundTimeout: 2,
            ownerTransportAdapter: .init(request: { _, reply in reply(.failure(.unavailable)) }, control: { _ in }, draft: { _ in }),
            practiceTransportAdapter: .init(available: { false }, transferFile: { _, _, _ in }, transferReceipt: { _ in }),
            practiceDeletionTransportAdapter: .init(available: { false }, transferCommand: { _ in }, transferAcknowledgment: { _ in }))
        link = connection
        library = RecordingLibraryModel(paths: paths, activateConnectivity: false, injectedConnectivity: connection)
    }

    func prepare() async throws -> URL {
        await library.prepareVideoCopy(binding.recordingID, options: .init())
        try #require(copy.phase == .ready, "\(String(describing: copy.message))")
        return try staged()
    }
    func staged() throws -> URL {
        let files = try outputs()
        try #require(files.count == 1)
        return try #require(files.first)
    }
    func outputs() throws -> [URL] {
        let directory = base.appendingPathComponent(VideoMotionStore.directoryName)
            .appendingPathComponent(binding.sessionID.uuidString.lowercased()).appendingPathComponent("staging/exports")
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    }
    func assertRetained(_ url: URL) throws {
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(throws: VideoMotionError.busy) { try VideoMotionStore(base: base).close() }
    }

    private static func finish(_ store: VideoMotionStore, session: VideoMotionSession, partial: Bool) throws {
        let binding = session.binding, authority = binding.preparation.authority
        let media = try store.beginMedia(binding, authority: authority, configuration: .init(), generation: UUID())
        let url = try store.mediaOutputURL(binding, sequence: 0)
        try movie.write(to: url)
        let next: VideoMotionMediaManifest
        if partial {
            next = try media.next(state: .partial, gaps: [.init(reason: "Synthetic interruption")],
                unverified: [url.lastPathComponent])
        } else {
            let point = try VideoMotionMediaTimestamp(value: 100, timescale: 1, epoch: 0)
            let duration = try VideoMotionMediaTimestamp(value: 1, timescale: 30, epoch: 0)
            let zero = try VideoMotionMediaTimestamp(value: 0, timescale: 30, epoch: 0)
            let time = try VideoMotionMediaSampleTime(pts: point, hostTime: point, duration: duration,
                clockEpoch: UUID(), hostLower: 100, hostUpper: 100, uptimeLower: 100, uptimeUpper: 100)
            let track = try VideoMotionMediaTrackReceipt(first: time, last: time, sampleBuffers: 1)
            let receipt = try VideoMotionMediaReceipt(sequence: 0, sourceStart: point, video: track, audio: track)
            try store.publishMediaReceipt(receipt, binding: binding)
            let checked = try store.inspectMediaFile(binding, sequence: 0)
            let sealed = try store.sealMediaFile(binding, sequence: 0, verifiedIdentity: checked)
            let segment = try VideoMotionMediaSegment(receipt: receipt, fileName: sealed.fileName,
                sha256: sealed.sha256, byteCount: sealed.byteCount, playerVideoStart: zero,
                playerVideoDuration: duration, playerAudioStart: zero, playerAudioDuration: duration,
                playerVideoTrackStart: zero, playerVideoTrackDuration: duration,
                playerAudioTrackStart: zero, playerAudioTrackDuration: duration)
            next = try media.next(state: .complete, segments: [segment])
        }
        try store.publishMedia(next, binding: binding, expectedDigest: media.digest)
        let terminal = try session.next(retention: partial ? .partial : .closed,
            interruptionReason: partial ? "Synthetic interruption" : nil)
        try store.publish(terminal, expectedDigest: session.digest, authority: authority)
        let label = try VideoMotionAnnotation(binding: binding, stroke: .forehand, contact: .unsure,
            changedAtUnixSeconds: 1_800_000_030)
        try store.publish(terminal.next(annotations: [label]), expectedDigest: terminal.digest, authority: authority)
    }

    private static func transfer(_ binding: VideoMotionBinding, watch: PracticeSetupChannel,
                                 watchBase: URL, base: URL, dense: Bool) throws -> OwnerPracticeReceipt {
        let paths = try RecordingPaths(base: watchBase), id = binding.recordingID
        let authority = binding.preparation.authority, runtime = UUID(), consent = UUID()
        let metadata = try RecordingMetadata(recordingID: id,
            clock: .init(domainID: UUID(), monotonicAnchorSeconds: 100, wallAnchorUnixSeconds: 1_800_000_010),
            appBuild: "copy-test", protocolVersion: RecordingCaptureMode.videoMotionMixedReferenceV1.protocolVersion,
            deviceModel: "synthetic-watch", operatingSystem: "watchOS 27", handedness: .right, playingArm: .right,
            watchWrist: .right, watchOrientation: "Crown left", playingArmConfirmed: true,
            drill: RecordingDrill.otherUnclassified.rawValue, capabilityReport: "synthetic supported",
            streams: RecordingStream.allCases.map {
                try .init(stream: $0, supported: true, requestedRateHz: nil, knownSensorLimit: nil)
            })
        let context = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(metadata),
            authority: authority, practiceID: binding.practiceID, acceptedSetup: binding.preparation.draft,
            generations: .init(runtimeGeneration: runtime, preparationGeneration: UUID()))
        _ = try watch.publish(context, expectedRevision: authority.revision)
        let raw = try RecordingStore.create(root: paths.rawRoot, metadata: metadata)
        for stream in RecordingStream.allCases {
            let times = dense ? (0...2000).filter { !(301..<400).contains($0) }.map { 100 + Double($0) / 1_000 } : [100.5, 101]
            let samples = times.map { timestamp in
                var values = Array(repeating: 0.25, count: stream.componentCount)
                if dense && stream == .deviceMotion {
                    values[0...2] = [Double.pi, 0, 0]
                    values[6...8] = [timestamp == 100.123 ? 9 : 2, 0, 0]
                }
                return RecordingSample(timestamp: timestamp, values: values)
            }
            try raw.append(RecordingChunk(recordingID: id, clockDomainID: metadata.clock.domainID,
                stream: stream, sequence: 0, samples: samples))
        }
        try raw.finalize(stopRequestTimestamp: 102, reason: .userStopped)
        let notes = try SessionAnnotationsStore(root: paths.notesRoot)
        try notes.saveTimeline(.init(recordingID: id, clockDomainID: metadata.clock.domainID,
            events: [try .init(kind: .start, timestamp: 100), try .init(kind: .stopped, timestamp: 102)]))
        try notes.saveLabels([], recordingID: id)
        let header = try OwnerTelemetryHeader(authority: authority, practiceID: binding.practiceID,
            clock: .init(domainID: UUID(), monotonicAnchorSeconds: 1_000, wallAnchorUnixSeconds: 1_800_000_000),
            runtimeGeneration: runtime, clockUncertaintySeconds: 0)
        var telemetry = try OwnerPracticeTelemetry(header: header, authority: authority,
            initialConsentSegmentID: consent, initialQueryGeneration: nil)
        let calibration = try OwnerSetClockCalibration(rawClock: metadata.clock,
            practiceClockDomainID: header.clock.domainID, runtimeGeneration: runtime, rawBeforeSeconds: 100,
            rawAfterSeconds: 100, practiceMonotonicSeconds: 1_010, wallUnixSeconds: 1_800_000_010)
        try telemetry.admitSet(context: context.context,
            mapping: SetClockMapping(context: context.context, header: header, calibration: calibration),
            consentSegmentID: consent, rawStartSeconds: 100,
            at: .init(wallUnixSeconds: 1_800_000_010, monotonicSeconds: 1_010))
        try telemetry.stopSet(recordingID: id, rawStopSeconds: 102,
            at: .init(wallUnixSeconds: 1_800_000_012, monotonicSeconds: 1_012))
        try telemetry.finalize(status: .ended, at: .init(wallUnixSeconds: 1_800_000_020, monotonicSeconds: 1_020),
            absenceReasons: [.noAccessibleHeartRateData])
        let retained = try OwnerTelemetryStore.create(base: watchBase, telemetry: telemetry)
        retained.close()
        let bundle = watchBase.appendingPathComponent("source.pslpractice")
        _ = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot,
            revision: 1, heartRate: .excludedByOwner, destination: bundle)
        let prepared = try OwnerPracticeBundle.prepareImport(from: bundle, destinationBase: base)
        defer { prepared.cancel() }
        try prepared.renameForPublication()
        return try prepared.confirmPublication()
    }
}
