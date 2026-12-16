import Darwin
import Foundation
import Testing
@testable import PadelCore
@testable import PadelStrokeLab_Watch_App

// Private full-O9 proposal. Explicit whole-practice API; never expands a single-copy action.
@Suite(.serialized) @MainActor struct OwnerPracticeDeletionTests {
    // P1 regressions call the same entry point as the retained-row confirmation.
    @Test(arguments: [false, true])
    func retainedRowDeleteRemovesWholeOwnerPracticeAfterWithdrawal(withdrawn: Bool) async throws {
        try await o9wFixture { f in
            let model = try await f.retainedModel()
            let entry = try #require(model.retained.first { $0.id == f.receipt.recordingIDs[0] })
            if withdrawn {
                let mutation = try OwnerAuthorityMutation.withdraw(from: f.authority,
                    decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_200)
                _ = try await f.owner.receive(.mutate(requestID: UUID(), generations: f.owner.generations, mutation: mutation))
            }
            let other = try f.otherBytes()
            let deletion = try #require(model.deleteWatchCopy(entry))
            await deletion.value
            #expect(model.deletingRecordingID == nil)
            try f.assertGone()
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            #expect(status?.localComplete == true && status?.peerComplete == false)
            #expect(model.deletionStatus?.contains("practice") == true)
            #expect(try f.otherBytes() == other)
            #expect(try Data(contentsOf: f.independent) == f.originalBytes)
        }
    }

    @Test(arguments: ["missing", "corrupt", "conflicting"])
    func retainedRowDeleteDoesNotFallBackWhenOwnerContextIsDamaged(damage: String) async throws {
        try await o9wFixture { f in
            let model = try await f.retainedModel()
            let id = f.receipt.recordingIDs[0]
            let entry = try #require(model.retained.first { $0.id == id })
            let context = f.base.appendingPathComponent(OwnerPracticeStore.directoryName)
                .appendingPathComponent("contexts").appendingPathComponent(id.uuidString).appendingPathComponent("context.json")
            if damage == "missing" { try FileManager.default.removeItem(at: context) }
            else if damage == "corrupt" { try Data("broken-owner-evidence".utf8).write(to: context) }
            else { try f.other.contexts[0].encoded().write(to: context) }
            let raw = f.source.paths.rawRoot.appendingPathComponent(id.uuidString)
            let before = try Data(contentsOf: raw.appendingPathComponent("metadata.json"))
            let deletion = try #require(model.deleteWatchCopy(entry))
            await deletion.value
            #expect(model.deletingRecordingID == nil)
            #expect(FileManager.default.fileExists(atPath: raw.path))
            #expect(try Data(contentsOf: raw.appendingPathComponent("metadata.json")) == before)
            #expect(model.deletionStatus?.contains("failed") == true || model.deletionStatus?.contains("incomplete") == true)
        }
    }

    @Test(arguments: [false, true])
    func deniedInitialPublicationLeavesNoUnattributedBundleAfterDelete(reopen: Bool) async throws {
        let f = try O9WatchFixture()
        do {
            try await o9wEventually { f.services.ownerLoaded }
            // Pre-existing unknown UUID files must survive; only the production-created bundle is attributable.
            let unknown = f.source.paths.outboxRoot.appendingPathComponent(UUID().uuidString + ".pslpractice")
            let unknownBytes = Data("unrelated unknown payload".utf8)
            try unknownBytes.write(to: unknown)
            let mutation = try OwnerAuthorityMutation.withdraw(from: f.authority,
                decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_200)
            _ = try await f.owner.receive(.mutate(requestID: UUID(), generations: f.owner.generations, mutation: mutation))
            let context = f.source.contexts[0]
            let notes = try SessionAnnotationsStore(root: f.source.paths.notesRoot)
            let loadedTimeline = try notes.loadTimeline(recordingID: context.recordingID)
            let timeline = try #require(loadedTimeline)
            let before = Set(try FileManager.default.contentsOfDirectory(atPath: f.source.paths.outboxRoot.path))
            f.services.queueRecording(context.recordingID, timeline: timeline)
            try await o9wEventually { f.services.transfers[context.recordingID]?.hasPrefix("Complete practice pending:") == true }
            let created = Set(try FileManager.default.contentsOfDirectory(atPath: f.source.paths.outboxRoot.path)).subtracting(before)
            #expect(!created.isEmpty, "Exercise complete-bundle creation before the real authority publication rejection")
            try #require(created.count == 1)
            let output = try #require(created.first)
            let staged = f.source.paths.outboxRoot.appendingPathComponent(output)
            let stagedBytes = try Data(contentsOf: staged)
            let fileID = try #require(UUID(uuidString: staged.deletingPathExtension().lastPathComponent))
            #expect(output == fileID.uuidString + ".pslpractice")
            #expect(stagedBytes == f.originalBytes)
            var service = f.services
            if reopen {
                await f.services.practice?.closeForTesting(); await f.owner.closeForTesting()
                service = WatchRecordingServices(environment: f.environment, injectedConnectivity: f.connection)
                try await o9wEventually { service.ownerLoaded }
            }
            await service.deletePractice(f.receipt.practiceID).value
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            #expect(status?.localComplete == true)
            for name in created { #expect(!FileManager.default.fileExists(atPath: f.source.paths.outboxRoot.appendingPathComponent(name).path)) }
            #expect(try Data(contentsOf: unknown) == unknownBytes)
            if reopen { await service.practice?.closeForTesting(); await service.coordinator?.closeForTesting() }
            await f.close()
        } catch { await f.close(); throw error }
    }

    @Test func initialWatchExportUsesRealBaseAdmissionBeforeCreatingOutboxNames() async throws {
        var attempted: URL?
        let f = try O9WatchFixture(beforePracticeImport: { url in
            attempted = url
            throw CancellationError()
        })
        do {
            try await o9wEventually { f.services.ownerLoaded }
            let id = f.receipt.recordingIDs[0], paths = f.source.paths
            let notes = try SessionAnnotationsStore(root: paths.notesRoot)
            let loaded = try notes.loadTimeline(recordingID: id), timeline = try #require(loaded)
            let original = try FileManager.default.contentsOfDirectory(atPath: paths.outboxRoot.path).sorted()
            let descriptor = try AnnotationFiles.root(f.base)
            defer { Darwin.close(descriptor) }
            try #require(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
            f.services.queueRecording(id, timeline: timeline)
            try await o9wEventually("blocked by the actual lifetime lock") {
                f.services.transfers[id]?.hasPrefix("Complete practice pending:") == true
            }
            #expect(attempted == nil)
            let after = try FileManager.default.contentsOfDirectory(atPath: paths.outboxRoot.path).sorted()
            #expect(after == original)
            try #require(flock(descriptor, LOCK_UN) == 0)
            f.services.queueRecording(id, timeline: timeline)
            try await o9wEventually("explicit retry after releasing admission") {
                f.services.transfers[id]?.hasPrefix("Complete practice pending:") == true
            }
            let url = try #require(attempted)
            #expect(url.deletingLastPathComponent().path == paths.outboxRoot.path)
            let bytes = try Data(contentsOf: url)
            #expect(bytes == f.originalBytes)
            await f.close()
        } catch { await f.close(); throw error }
    }

    @Test func oldNestedReadbackRemainsAttributableForWholePracticeDeletion() async throws {
        try await o9wFixture { f in
            let folder = f.source.paths.outboxRoot.appendingPathComponent(".owner-readback-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try f.originalBytes.write(to: folder.appendingPathComponent("bundle"))
            let unrelated = try f.otherBytes()
            await f.services.deletePractice(f.receipt.practiceID).value
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            #expect(status?.localComplete == true)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
            let remaining = try f.otherBytes()
            #expect(remaining == unrelated)
        }
    }

    @Test(arguments: ["matched", "invalid", "diverged", "hardlink", "symlink", "extra", "unknownName", "incomplete"])
    func recoveryIgnoresOnlyOneUnchangedVerifiedWitnessReplacement(mode: String) async throws {
        try await o9wFixture { f in
            let namespace = f.base.appendingPathComponent(OwnerTelemetryStore.directoryName)
            let source = namespace.appendingPathComponent(".used-" + f.receipt.practiceID.uuidString.lowercased())
            let pending = namespace.appendingPathComponent(".pending-" + (mode == "unknownName" ? "unknown" : UUID().uuidString))
            let original = try Data(contentsOf: source)
            switch mode {
            case "hardlink": try FileManager.default.linkItem(at: source, to: pending)
            case "symlink": try FileManager.default.createSymbolicLink(at: pending, withDestinationURL: source)
            case "invalid": try Data("not a witness".utf8).write(to: pending)
            default:
                try original.write(to: pending)
                if mode == "extra" {
                    try original.write(to: namespace.appendingPathComponent(".pending-" + UUID().uuidString))
                } else if mode == "diverged" {
                    try Data(original.dropLast()).write(to: source)
                } else if mode == "incomplete" {
                    try Data("pending\n".utf8).write(to: source)
                }
            }
            let before = try Data(contentsOf: pending)
            var visited = [UUID]()
            var rejected = false
            do {
                try OwnerPracticeRecoveryReader.forEachCandidate(base: f.base) { visited.append($0.header.practiceID) }
            } catch { rejected = true }
            if mode == "matched" {
                #expect(!rejected)
                #expect(Set(visited) == [f.receipt.practiceID, f.other.telemetry.header.practiceID])
            } else {
                #expect(rejected && visited.isEmpty)
            }
            let after = try Data(contentsOf: pending)
            #expect(before == after)
        }
    }

    @Test func retainedRowLegacyDeleteRemainsCopyOnly() async throws {
        try await o9wFixture { f in
            let original = f.source.contexts[0].metadata
            let metadata = try RecordingMetadata(recordingID: UUID(), clock: original.clock,
                appBuild: original.appBuild, protocolVersion: original.protocolVersion,
                deviceModel: original.deviceModel, operatingSystem: original.operatingSystem,
                handedness: original.handedness, playingArm: original.playingArm,
                watchWrist: original.watchWrist, watchOrientation: original.watchOrientation,
                playingArmConfirmed: original.playingArmConfirmed, drill: original.drill,
                capabilityReport: original.capabilityReport, streams: original.streams)
            let raw = try RecordingStore.create(root: f.source.paths.rawRoot, metadata: metadata)
            try raw.finalize(stopRequestTimestamp: metadata.clock.monotonicAnchorSeconds + 1, reason: .userStopped)
            let model = try await f.retainedModel()
            let entry = try #require(model.retained.first { $0.id == metadata.recordingID })
            let other = try f.otherBytes()
            model.deleteWatchCopy(entry)
            try await o9wEventually { model.deletingRecordingID == nil }
            #expect(!FileManager.default.fileExists(atPath: f.source.paths.rawRoot.appendingPathComponent(metadata.recordingID.uuidString).path))
            #expect(model.deletionStatus?.contains("Watch copy deleted") == true)
            #expect(try f.otherBytes() == other)
            #expect(FileManager.default.fileExists(atPath: f.bundle.path))
        }
    }

    @Test(arguments: [false, true])
    func initialBundleBeforeImportRemainsDeletableAfterReopen(cancel: Bool) async throws {
        var staged: URL?
        var sentinel: URL?
        let f = try O9WatchFixture(beforePracticeImport: { url in
            staged = url
            if cancel { throw CancellationError() }
            let base = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let store = try OwnerPracticeReceiptStore(base: base)
            let invalid = store.directoryURL.appendingPathComponent(".stage-invalid")
            try FileManager.default.createDirectory(at: invalid, withIntermediateDirectories: false)
            try Data("unrelated import blocker".utf8).write(to: invalid.appendingPathComponent("sentinel"))
            sentinel = invalid
        })
        do {
            try await o9wEventually { f.services.ownerLoaded }
            let id = f.receipt.recordingIDs[0]
            let notes = try SessionAnnotationsStore(root: f.source.paths.notesRoot)
            let loaded = try notes.loadTimeline(recordingID: id), timeline = try #require(loaded)
            f.services.queueRecording(id, timeline: timeline)
            try await o9wEventually { f.services.transfers[id]?.hasPrefix("Complete practice pending:") == true }
            let url = try #require(staged)
            #expect(url.deletingLastPathComponent().path == f.source.paths.outboxRoot.path)
            #expect(url.pathExtension == "pslpractice")
            let archive = try Data(contentsOf: url)
            #expect(archive == f.originalBytes)
            #expect(FileManager.default.fileExists(atPath: url.path))
            if !cancel { try #require(sentinel != nil, "The intended import rejection must be armed") }
            if let sentinel {
                #expect(try Data(contentsOf: sentinel.appendingPathComponent("sentinel")) == Data("unrelated import blocker".utf8))
                // The fixture removes its deliberate invalid sibling, never production cleanup.
                try FileManager.default.removeItem(at: sentinel)
            }
            let inventory = try OwnerPracticeTransferInventory.snapshots(base: f.base)
            #expect(inventory.isEmpty)
            await f.services.practice?.closeForTesting(); await f.owner.closeForTesting()
            let reopened = WatchRecordingServices(environment: f.environment, injectedConnectivity: f.connection)
            try await o9wEventually { reopened.ownerLoaded }
            let model = WatchRecorderModel(services: reopened)
            try await o9wEventually { !model.retained.isEmpty }
            let entry = try #require(model.retained.first { $0.id == id })
            let deletion = try #require(model.deleteWatchCopy(entry))
            await deletion.value
            #expect(model.deletingRecordingID == nil)
            #expect(!FileManager.default.fileExists(atPath: url.path))
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            #expect(status?.localComplete == true)
            await reopened.practice?.closeForTesting(); await reopened.coordinator?.closeForTesting()
            await f.close()
        } catch { await f.close(); throw error }
    }

    @Test func withdrawnRelaunchStillDiscoversWholePracticeDelete() async throws {
        try await o9wFixture { f in
            let mutation = try OwnerAuthorityMutation.withdraw(from: f.authority,
                decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_200)
            _ = try await f.owner.receive(.mutate(requestID: UUID(), generations: f.owner.generations, mutation: mutation))
            await f.services.practice?.closeForTesting(); await f.owner.closeForTesting()
            let reopened = WatchRecordingServices(environment: f.environment, injectedConnectivity: f.connection)
            try await o9wEventually("withdrawn relaunch owner load") { reopened.ownerLoaded || reopened.storageError != nil }
            try #require(reopened.storageError == nil, "Relaunch load: \(reopened.storageError ?? "none")")
            let model = WatchRecorderModel(services: reopened)
            try await o9wEventually("withdrawn relaunch retained inspection") { !model.refreshing }
            try #require(!model.retained.isEmpty, "Relaunch retained list: state=\(model.state), paths=\(reopened.paths != nil), owner=\(model.ownerIssue ?? "none")")
            #expect(!model.canPrepare)
            #expect(WatchRecorderModel.deletionConfirmationMessage.contains("entire owner practice"))
            #expect(WatchRecorderModel.deletionConfirmationMessage.contains("Legacy"))
            let entry = try #require(model.retained.first { $0.id == f.receipt.recordingIDs[0] })
            let deletion = try #require(model.deleteWatchCopy(entry))
            await deletion.value
            #expect(model.deletingRecordingID == nil)
            try f.assertGone()
            await reopened.practice?.closeForTesting(); await reopened.coordinator?.closeForTesting()
        }
    }

    @Test func incompleteAttributableStageBlocksDeletionWithoutRemovingUnknownBytes() async throws {
        try await o9wFixture { f in
            let stage = f.source.paths.outboxRoot.appendingPathComponent(".owner-readback-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false)
            let partial = Data("incomplete private writer bytes".utf8)
            try partial.write(to: stage.appendingPathComponent("bundle"))
            let model = try await f.retainedModel()
            let id = f.receipt.recordingIDs[0]
            let entry = try #require(model.retained.first { $0.id == id })
            let deletion = try #require(model.deleteWatchCopy(entry))
            await deletion.value
            #expect(model.deletingRecordingID == nil)
            #expect(try Data(contentsOf: stage.appendingPathComponent("bundle")) == partial)
            #expect(FileManager.default.fileExists(atPath: f.source.paths.rawRoot.appendingPathComponent(id.uuidString).path))
            #expect(model.deletionStatus?.contains("incomplete") == true)
        }
    }

    @Test func admissionCallbackDoesNotRetainTheSharedIngressLock() async throws {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("O9-Admission-Lock-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: base) }
        let ingress = OwnerPracticeDeletionIngress()
        let owner = OwnerCaptureCoordinator(base: base, deletionIngress: ingress)
        do {
            try await owner.load()
            let epoch = try #require(owner.watchEpoch)
            let authority = try OwnerPracticeIdentity.enrolled(ownerID: UUID(), phoneInstallationEpoch: UUID(),
                watchInstallationEpoch: epoch, attestsWatchAccountOwner: true, acceptsMotionStudy: true,
                includesHeartRate: false, decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000,
                policyDigest: OwnerPracticePolicy.digest)
            _ = try await owner.receive(.mutate(requestID: UUID(), generations: owner.generations,
                mutation: .enrollment(authority)))
            let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch,
                preparationID: UUID(), revision: 1,
                preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .forehandGroundstroke))
            let preparation = try OwnerPreparation(authority: authority, practiceID: UUID(), draft: draft)
            let correlation = OwnerPreparationCorrelation(requestID: UUID(), generations: owner.generations,
                preparation: preparation.identity)
            _ = try await owner.receive(.prepare(correlation: correlation, preparation: preparation))
            try #require(owner.acceptedPreparation == preparation)
            let confirmation = try #require(owner.confirmPhysical(wrist: .right, crown: "Crown right", fit: true))
            let metadata = try RecordingMetadata(recordingID: UUID(),
                clock: .init(domainID: UUID(), monotonicAnchorSeconds: 10, wallAnchorUnixSeconds: 1_800_000_000),
                appBuild: "O9-synthetic", protocolVersion: RecordingDrill.protocolVersion,
                deviceModel: "synthetic-watch", operatingSystem: "watchOS 27", handedness: .right,
                playingArm: .right, watchWrist: .right, watchOrientation: "Crown right", playingArmConfirmed: true,
                drill: RecordingDrill.forehandGroundstroke.rawValue, capabilityReport: "synthetic admission lock probe",
                streams: RecordingStream.allCases.map {
                    try .init(stream: $0, supported: true, requestedRateHz: nil, knownSensorLimit: nil)
                })
            let attempt = try await owner.prepareCapture(metadata: metadata, confirmation: confirmation)
            let probe = O9WIngressProbe()
            var completedInsideCallback = false
            try await owner.admit(attempt) {
                Thread {
                    probe.finish(ingress.allows(authority, practiceID: preparation.practiceID))
                }.start()
                // Always return after the deadline, even with the previous callback-under-lock bug.
                completedInsideCallback = probe.signal.wait(timeout: .now() + 1) == .success
            }
            let allowed = await probe.result()
            #expect(completedInsideCallback, "A concurrent ingress check must finish while the admission callback runs")
            #expect(allowed && owner.isAdmitted(attempt))
            owner.retireCapture(attempt); owner.engineDrained(attempt); owner.workoutClosed(attempt)
        } catch { await owner.closeForTesting(); throw error }
        await owner.closeForTesting()
    }
    @Test(arguments: [true, false])
    func sameTurnDeleteFencesOnlyTheTargetPracticeBeforeItsTaskRuns(targetsCurrent: Bool) async throws {
        let f = try await OwnerLifecycleFixture(injectDeletionConnectivity: true)
        do {
            try await f.beginAndRun()
            let first = try await f.practice.telemetrySnapshot()
            if !targetsCurrent {
                f.practice.end(); f.session.emit(.ended)
                try await f.wait { f.practice.state == .ended || f.practice.state == .interrupted }
                _ = try await f.acceptReplacementPractice()
                try await f.beginAndRun()
            }
            f.preparePhysical()
            try #require(f.owner.canBeginNextSet && f.model.canStart)
            let current = f.practice.currentPracticeID, session = f.session, endings = session.endCount
            let metadata = try f.model.makeMetadata()
            let deleting = f.services.deletePractice(first.header.practiceID)
            // There is deliberately no await between service ingress and these gates.
            #expect(f.owner.canBeginNextSet == !targetsCurrent)
            #expect(f.model.canStart == !targetsCurrent)
            let fresh = f.owner.confirmPhysical(wrist: .right, crown: "Crown right", fit: true)
            #expect((fresh == nil) == targetsCurrent, "A new confirmation must not bypass the deleted practice through a new fence generation")
            if targetsCurrent {
                var admitted = false
                do {
                    let attempt = try await f.owner.prepareCapture(metadata: metadata, confirmation: fresh)
                    try await f.owner.admit(attempt) { admitted = true }
                } catch { }
                #expect(!admitted, "No final admission may run after same-turn Delete")
                try await f.wait { session.endCount > endings }
                session.emit(.ended)
            }
            await deleting.value
            if !targetsCurrent {
                #expect(session.endCount == endings && !f.driver.isClosed)
                #expect(f.practice.currentPracticeID == current && f.practice.state == .baseline)
            }
        } catch { await f.finish(); throw error }
        await f.finish()
    }
    @Test func explicitDeleteRemovesWholeRetiredPracticeUnderWithdrawalAndPreservesUnrelated() async throws {
        try await o9wFixture { f in
            let before = try f.otherBytes()
            let authority = try #require(f.owner.authority)
            _ = try await f.owner.receive(.mutate(requestID: UUID(), generations: f.owner.generations,
                mutation: .withdraw(from: authority, decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_200)))
            #expect(f.owner.authority?.isCollectionAllowed == false)
            await f.services.deletePractice(f.receipt.practiceID).value
            try f.assertGone()
            let after = try f.otherBytes()
            #expect(after == before)
            let observed = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            let status = try #require(observed)
            #expect(status.localComplete && !status.peerComplete)
            let completed = try OwnerPracticeDeletionProof.isCompleted(base: f.base, practiceID: f.receipt.practiceID)
            #expect(completed)
            let independentBytes = try Data(contentsOf: f.independent)
            #expect(independentBytes == f.originalBytes)
            var discovered: [UUID] = []
            try OwnerPracticeRecoveryReader.forEachCandidate(base: f.base) { discovered.append($0.header.practiceID) }
            #expect(discovered == [f.other.telemetry.header.practiceID])
            await o9wReject { _ = try await f.publish(f.independent) }
        }
    }

    @Test func actualActiveSetDeletionWaitsForWriterAndNativeClosureBeforeAnyCoveredRemoval() async throws {
        let writer = OwnerLifecycleBarrier()
        let f = try await OwnerLifecycleFixture(heartRate: true, beforeWriterDrain: { await writer.suspend() }, injectDeletionConnectivity: true)
        do {
            try await f.beginAndRun(); try await f.startSet()
            let base = try #require(f.services.environment.base), paths = try #require(f.services.paths)
            let telemetry = try await f.practice.telemetrySnapshot()
            let context = try #require(f.model.capturedMetadata)
            let raw = paths.rawRoot.appendingPathComponent(context.recordingID.uuidString)
            let deleting = f.services.deletePractice(telemetry.header.practiceID)
            try await f.wait { writer.entered && f.session.endCount == 1 }
            #expect(FileManager.default.fileExists(atPath: raw.path))
            let pending = try OwnerPracticeDeletion.status(base: base, practiceID: telemetry.header.practiceID)
            #expect(pending?.localComplete != true)
            f.driver.checkShutdownDeadlineForTesting()
            #expect(FileManager.default.fileExists(atPath: raw.path) && !f.driver.isClosed)
            f.session.emit(.ended)
            #expect(FileManager.default.fileExists(atPath: raw.path), "Native closure alone cannot authorize cleanup while writer drain is held")
            writer.release(); await deleting.value
            let observed = try OwnerPracticeDeletion.status(base: base, practiceID: telemetry.header.practiceID)
            let status = try #require(observed)
            #expect(status.localComplete && !status.peerComplete)
            #expect(!FileManager.default.fileExists(atPath: raw.path))
            #expect(f.heartRate.pendingCallbacks == 0 && !f.motion.isAccelerometerActive && !f.motion.isDeviceMotionActive)
            #expect(f.driver.isClosed && f.model.snapshot?.state.isTerminal == true)
            let completed = try OwnerPracticeDeletionProof.isCompleted(base: base, practiceID: telemetry.header.practiceID)
            #expect(completed)
        } catch { writer.release(); await f.close(); throw error }
        writer.release(); await f.close()
    }

    @Test func wireAcknowledgmentFollowsActualCleanupAndRejectsConflictingOwnerEpochAndInventory() async throws {
        try await o9wFixture { f in
            let gap = O9WDeletionBarrier()
            f.owner.beforePracticeDeletion = { await gap.hold() }
            let command = try OwnerPracticeDeletionCommand(operationID: UUID(), authority: f.authority,
                practiceID: f.receipt.practiceID, recordingIDs: f.receipt.recordingIDs, revisions: f.receipts, requester: .phone)
            let bytes = try command.encoded()
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete1", "payload": bytes])
            defer { Task { await gap.release() } }
            try await o9wEventually { await gap.entered }
            #expect(f.link.acknowledgments.isEmpty)
            #expect(FileManager.default.fileExists(atPath: f.source.paths.rawRoot.appendingPathComponent(f.receipt.recordingIDs[0].uuidString).path))
            let before = try f.otherBytes()
            await gap.release()
            try await o9wEventually { !f.link.acknowledgments.isEmpty }
            let acknowledgmentBytes = try #require(f.link.acknowledgments.first)
            let acknowledgment = try OwnerPracticeDeletionAcknowledgment.decode(acknowledgmentBytes)
            #expect(acknowledgment.command == command && acknowledgment.device == .watch)
            try f.assertGone()
            let after = try f.otherBytes()
            #expect(after == before)
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete1", "payload": bytes])
            try await f.drainConnection()
            #expect(f.link.acknowledgments.allSatisfy { $0 == acknowledgmentBytes })
            let foreign = try OwnerPracticeIdentity.enrolled(ownerID: UUID(), phoneInstallationEpoch: UUID(),
                watchInstallationEpoch: f.authority.watchInstallationEpoch, attestsWatchAccountOwner: true,
                acceptsMotionStudy: true, includesHeartRate: true, decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_200,
                policyDigest: OwnerPracticePolicy.digest)
            let wrong = try OwnerPracticeDeletionCommand(operationID: command.operationID, authority: foreign,
                practiceID: f.other.telemetry.header.practiceID, recordingIDs: f.other.contexts.map(\.recordingID), revisions: [], requester: .phone)
            let count = f.link.acknowledgments.count
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete1", "payload": try wrong.encoded()])
            let conflicting = try OwnerPracticeDeletionCommand(operationID: command.operationID, authority: f.authority,
                practiceID: command.practiceID, recordingIDs: [command.recordingIDs[0]], revisions: [], requester: .phone)
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete1", "payload": try conflicting.encoded()])
            try await f.drainConnection()
            let unchanged = try f.link.acknowledgments.count == count && f.otherBytes() == before
            #expect(unchanged)
        }
    }
}

@MainActor private func o9wFixture(_ body: (O9WatchFixture) async throws -> Void) async throws {
    let f = try O9WatchFixture()
    do {
        try await o9wEventually { f.services.ownerLoaded }
        try #require(f.services.storageError == nil)
        try await f.seed(); try await body(f); await f.close()
    } catch { await f.close(); throw error }
}
@MainActor private final class O9WatchFixture {
    let environment: WatchRuntimeEnvironment, base: URL, authority: OwnerPracticeIdentity
    let source: O9WatchHistoricalSource, other: O9WatchHistoricalSource, bundle: URL, revision: URL
    let receipt: OwnerPracticeReceipt, receipts: [OwnerPracticeReceipt], independent: URL, originalBytes: Data
    let link = O9WDeletionLink(), connection: RecordingConnectivity, services: WatchRecordingServices
    var owner: OwnerCaptureCoordinator { services.coordinator! }
    init(beforePracticeImport: (@MainActor (URL) async throws -> Void)? = nil) throws {
        environment = try WatchRuntimeEnvironment.resolve(arguments: ["--owner-watch-fixture=\(UUID().uuidString)"], environment: [:])
        try environment.prepareFixtureDirectory(); base = try #require(environment.base)
        var bootstrap: OwnerWatchBootstrap? = try OwnerWatchBootstrap(base: base)
        let epoch = try bootstrap!.withStores { setup, _ in try setup.checkedSnapshot().localInstallationEpoch }
        let enrolled = try OwnerPracticeIdentity.enrolled(ownerID: UUID(), phoneInstallationEpoch: UUID(),
            watchInstallationEpoch: epoch, attestsWatchAccountOwner: true, acceptsMotionStudy: true,
            includesHeartRate: true, decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
        let base = self.base
        var built: O9WatchHistoricalSource?, unrelated: O9WatchHistoricalSource?
        try bootstrap!.withStores { _, channel in
            _ = try channel.sequence(.enrollment(enrolled))
            built = try O9WatchHistoricalSource(base: base, authority: enrolled, channel: channel)
            let snapshot = try channel.readSnapshot()
            let current = try #require(snapshot.authority)
            unrelated = try O9WatchHistoricalSource(base: base, authority: current, channel: channel)
        }
        authority = try bootstrap!.withStores { _, channel in
            let snapshot = try channel.readSnapshot()
            return try #require(snapshot.authority)
        }
        bootstrap = nil
        source = try #require(built); other = try #require(unrelated)
        let first = try source.write(), second = try source.write(heartRate: .excludedByOwner, revision: 2)
        bundle = first.0; receipt = first.1; revision = second.0; receipts = [first.1, second.1]
        independent = base.deletingLastPathComponent().appendingPathComponent("independent-O9-" + UUID().uuidString + ".pslpractice")
        originalBytes = try Data(contentsOf: bundle); try originalBytes.write(to: independent)
        connection = RecordingConnectivity(paths: source.paths, backgroundStateProvider: { .init(activated: true, hasContentPending: false) }, backgroundTimeout: 2,
            practiceTransportAdapter: .init(available: { false }, transferFile: { _, _, _ in }, transferReceipt: { _ in }),
            practiceDeletionTransportAdapter: link.adapter)
        services = WatchRecordingServices(environment: environment, injectedConnectivity: connection, beforePracticeImport: beforePracticeImport)
        try #require(services.coordinator != nil)
    }
    func retainedModel() async throws -> WatchRecorderModel {
        let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch,
            preparationID: UUID(), revision: 100, preferences: .init(currentRacketArm: .right,
                usualHand: .right, intendedDrill: .forehandGroundstroke))
        let preparation = try OwnerPreparation(authority: authority, practiceID: UUID(), draft: draft)
        _ = try await owner.receive(.prepare(correlation: .init(requestID: UUID(), generations: owner.generations,
            preparation: preparation.identity), preparation: preparation))
        let model = WatchRecorderModel(services: services)
        try await o9wEventually { !model.retained.isEmpty }
        return model
    }
    func seed() async throws { _ = try await publish(bundle); _ = try await publish(revision) }
    func publish(_ bundle: URL) async throws -> OwnerPracticeReceipt {
        let prepared = try OwnerPracticeBundle.prepareImport(from: bundle, destinationBase: base)
        defer { prepared.cancel() }
        return try await owner.publishVerifiedPractice(scope: prepared.scope, preparedPublication: prepared)
    }
    func otherBytes() throws -> [Data] {
        try other.contexts.map { try RecordingChunkCodec.encodeMetadata(RecordingStore.inspect(root: other.paths.rawRoot, recordingID: $0.recordingID).metadata!) }
            + [Data(contentsOf: base.appendingPathComponent(OwnerTelemetryStore.directoryName)
                .appendingPathComponent(other.telemetry.header.practiceID.uuidString.lowercased()).appendingPathComponent("telemetry.json"))]
    }
    func assertGone() throws {
        for id in receipt.recordingIDs {
            for root in [source.paths.rawRoot, source.paths.notesRoot, source.paths.inboxRoot] {
                #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent(id.uuidString).path))
            }
            let context = base.appendingPathComponent(OwnerPracticeStore.directoryName).appendingPathComponent("contexts").appendingPathComponent(id.uuidString)
            let entries = try FileManager.default.contentsOfDirectory(atPath: context.path)
            #expect(entries.isEmpty)
        }
        let inventory = try OwnerPracticeTransferInventory.snapshots(base: base)
        #expect(!inventory.contains { $0.receipt.practiceID == receipt.practiceID })
        #expect(!FileManager.default.fileExists(atPath: bundle.path) && !FileManager.default.fileExists(atPath: revision.path))
        let directory = base.appendingPathComponent(OwnerTelemetryStore.directoryName).appendingPathComponent(receipt.practiceID.uuidString.lowercased())
        let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(entries.isEmpty)
    }
    func drainConnection() async throws {
        let drained = await withCheckedContinuation { continuation in
            _ = connection.drainForBackground { continuation.resume(returning: $0) }
        }
        #expect(drained, "Counted deletion/receipt handlers must finish before observation")
    }
    func close() async {
        await services.practice?.closeForTesting(); await owner.closeForTesting()
        if let suite = environment.preferenceSuite { services.preferences.removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: base); try? FileManager.default.removeItem(at: independent)
    }
}
private nonisolated final class O9WDeletionLink: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Data] = []
    var acknowledgments: [Data] { lock.withLock { values } }
    var adapter: OwnerPracticeDeletionTransportAdapter {
        .init(available: { true }, transferCommand: { _ in }, transferAcknowledgment: { [self] bytes in lock.withLock { values.append(bytes) } })
    }
}
private actor O9WDeletionBarrier {
    private(set) var entered = false
    private var open = false, waiter: CheckedContinuation<Void, Never>?
    func hold() async { entered = true; if !open { await withCheckedContinuation { waiter = $0 } } }
    func release() { open = true; waiter?.resume(); waiter = nil }
}
@MainActor private func o9wEventually(_ boundary: String = "Watch deletion", _ condition: () async -> Bool) async throws {
    for _ in 0..<200 { if await condition() { return }; try await Task.sleep(for: .milliseconds(10)) }
    Issue.record("Actual boundary did not complete: \(boundary)")
    throw O9AppFixtureFailure.timeout
}
@MainActor private func o9wReject(_ operation: () async throws -> Void) async {
    do { try await operation(); Issue.record("Deleted practice was published") } catch {}
}

// This builder uses validated raw/O6 APIs in a distinct synthetic source namespace.
// It is historical evidence, never an authority gate or a replacement live app store.
@MainActor private final class O9WatchHistoricalSource {
    let base: URL, paths: RecordingPaths, telemetry: OwnerPracticeTelemetry
    let contexts: [OwnerRecordingContext]
    init(base: URL, authority: OwnerPracticeIdentity, channel: PracticeSetupChannel, practiceID: UUID = UUID(), samples: Bool = true) throws {
        self.base = base
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        paths = try RecordingPaths(base: base)
        let wall = 1_800_000_000.0, mono = 1_000.0, runtime = UUID(), consent = UUID(), query = UUID()
        let header = try OwnerTelemetryHeader(authority: authority, practiceID: practiceID,
            clock: RecordingClock(domainID: UUID(), monotonicAnchorSeconds: mono, wallAnchorUnixSeconds: wall),
            runtimeGeneration: runtime, clockUncertaintySeconds: 0)
        var value = try OwnerPracticeTelemetry(header: header, authority: authority,
            initialConsentSegmentID: consent, initialQueryGeneration: authority.heartRateConsent ? query : nil)
        let notes = try SessionAnnotationsStore(root: paths.notesRoot)
        var contexts: [OwnerRecordingContext] = []
        for index in 0..<2 {
            let raw = Double(100 + index * 100), seconds = Double(10 + index * 40)
            let drill: RecordingDrill = index == 0 ? .forehandGroundstroke : .backhandGroundstroke
            let metadata = try RecordingMetadata(recordingID: UUID(),
                clock: RecordingClock(domainID: UUID(), monotonicAnchorSeconds: raw, wallAnchorUnixSeconds: wall + seconds),
                appBuild: "7", protocolVersion: RecordingDrill.protocolVersion, deviceModel: "synthetic-watch",
                operatingSystem: "watchOS 27", handedness: .right, playingArm: .right, watchWrist: .right,
                watchOrientation: "Crown right", playingArmConfirmed: true, drill: drill.rawValue,
                capabilityReport: "synthetic supported", streams: try RecordingStream.allCases.map {
                    try RecordingStreamConfiguration(stream: $0, supported: true, requestedRateHz: nil, knownSensorLimit: nil)
                })
            let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch,
                preparationID: UUID(), revision: Int64(index + 1),
                preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: drill))
            let binding = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(metadata),
                authority: authority, practiceID: practiceID, acceptedSetup: draft,
                generations: .init(runtimeGeneration: runtime, preparationGeneration: UUID()))
            _ = try channel.publish(binding, expectedRevision: authority.revision)
            let context = binding.context
            let calibration = try OwnerSetClockCalibration(rawClock: metadata.clock,
                practiceClockDomainID: header.clock.domainID, runtimeGeneration: runtime,
                rawBeforeSeconds: raw, rawAfterSeconds: raw, practiceMonotonicSeconds: mono + seconds,
                wallUnixSeconds: wall + seconds)
            try value.admitSet(context: context, mapping: SetClockMapping(context: context, header: header, calibration: calibration),
                consentSegmentID: consent, rawStartSeconds: raw,
                at: OwnerTelemetryInstant(wallUnixSeconds: wall + seconds, monotonicSeconds: mono + seconds))
            try value.stopSet(recordingID: metadata.recordingID, rawStopSeconds: raw + 2,
                at: OwnerTelemetryInstant(wallUnixSeconds: wall + seconds + 2, monotonicSeconds: mono + seconds + 2))
            let rawStore = try RecordingStore.create(root: paths.rawRoot, metadata: metadata)
            for stream in RecordingStream.allCases {
                try rawStore.append(RecordingChunk(recordingID: metadata.recordingID, clockDomainID: metadata.clock.domainID,
                    stream: stream, sequence: 0, samples: [
                        .init(timestamp: raw + 0.5, values: Array(repeating: 0.25, count: stream.componentCount)),
                        .init(timestamp: raw + 1, values: Array(repeating: 0.5, count: stream.componentCount))
                    ]))
            }
            try rawStore.finalize(stopRequestTimestamp: raw + 2, reason: .userStopped)
            try notes.saveTimeline(CaptureTimeline(recordingID: metadata.recordingID, clockDomainID: metadata.clock.domainID,
                events: [try .init(kind: .start, timestamp: raw, id: UUID()),
                         try .init(kind: .stopped, timestamp: raw + 2, id: UUID())]))
            try notes.saveLabels([], recordingID: metadata.recordingID)
            if samples && authority.heartRateConsent {
                let provenance = try OwnerHeartRateProvenance(sourceBundleIdentifier: "com.synthetic.o8",
                    sourceVersion: "1", operatingSystem: "watchOS 27", productType: "WatchSynthetic",
                    manufacturer: "Synthetic", model: "Watch", hardwareVersion: "1", softwareVersion: "1",
                    watchInstallationEpoch: authority.watchInstallationEpoch)
                _ = try value.appendPage([OwnerHeartRateSample(id: UUID(), bpm: Double(110 + index),
                    sourceStart: Date(timeIntervalSince1970: wall + seconds + 1),
                    sourceEnd: Date(timeIntervalSince1970: wall + seconds + 1),
                    arrival: Date(timeIntervalSince1970: wall + seconds + 3), provenance: provenance)],
                    consentSegmentID: consent, queryGeneration: query)
            }
            contexts.append(context)
        }
        try value.finalize(status: .ended,
            at: OwnerTelemetryInstant(wallUnixSeconds: wall + 85, monotonicSeconds: mono + 85),
            absenceReasons: samples && authority.heartRateConsent ? [] : [.noAccessibleHeartRateData])
        _ = try channel.sequence(.retirePractice(from: authority, practiceID: practiceID, mutationID: UUID()))
        for context in contexts {
            guard case .retired = try channel.inspectContext(recordingID: context.recordingID) else {
                throw O9AppFixtureFailure.invariant
            }
        }
        let store = try OwnerTelemetryStore.create(base: base, telemetry: value)
        telemetry = store.snapshot; store.close()
        self.contexts = contexts
    }
    func write(heartRate: OwnerPracticeHeartRateSelection = .asRecorded, revision: Int64 = 1) throws -> (URL, OwnerPracticeReceipt) {
        let destination = paths.outboxRoot.appendingPathComponent(UUID().uuidString + ".pslpractice")
        let receipt = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot,
            revision: revision, heartRate: heartRate, destination: destination)
        return (destination, receipt)
    }
}
private nonisolated enum O9AppFixtureFailure: Error { case invariant, timeout }


private nonisolated final class O9WIngressProbe: @unchecked Sendable {
    let signal = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var value: Bool?
    private var waiter: CheckedContinuation<Bool, Never>?
    func finish(_ result: Bool) {
        let continuation = lock.withLock {
            value = result
            let continuation = waiter; waiter = nil
            return continuation
        }
        signal.signal(); continuation?.resume(returning: result)
    }
    func result() async -> Bool {
        await withCheckedContinuation { continuation in
            let ready = lock.withLock { () -> Bool? in
                if let value { return value }
                waiter = continuation; return nil as Bool?
            }
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

// Step 2 app wiring and classification. These use actual serialized owners and
// transport files; native producer/admission readiness remains a separate gate.
@Suite(.serialized) @MainActor struct WholePracticeAppActivationWatchTests {
    @Test func realServiceOriginAndTypedAckNotifyFullUnionOnRetainedCoordinator() async throws {
        try await o9wFixture { f in
            let model = try await f.retainedModel(), combined = try #require(model.videoMotion)
            await f.services.deletePractice(f.receipt.practiceID).value
            let loaded = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            let local = try #require(loaded)
            #expect(local.command.schemaVersion == 2 && local.localComplete && !local.peerComplete)
            #expect(f.connection.onPracticeDeletionAcknowledgment != nil)
            let extra = UUID(), ack = try OwnerPracticeDeletionAcknowledgment(command: local.command,
                device: .phone, additionalRecordingIDs: [extra])
            var deleted: [UUID] = []
            let original = f.services.onPracticeDeleted
            f.services.onPracticeDeleted = { ids in deleted = ids; original?(ids) }
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDeleteAck2", "payload": try ack.encoded()])
            try await f.drainConnection()
            let completed = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            #expect(completed?.peerComplete == true && completed?.effectiveRecordingIDs == ack.effectiveRecordingIDs)
            #expect(Set(deleted) == Set(ack.effectiveRecordingIDs))
            f.owner.beforePracticeDeletion = { Issue.record("Completed replay must not reenter removal") }
            await f.services.deletePractice(f.receipt.practiceID).value
            #expect(f.services.practiceDeletionMessage?.contains("Watch and iPhone") == true)
            #expect(!model.retained.contains { ack.effectiveRecordingIDs.contains($0.id) })
            #expect(ack.effectiveRecordingIDs.allSatisfy { f.services.transfers[$0] == nil })
            #expect(model.videoMotion === combined && f.connection.onVideoMotionRequest != nil)
            #expect(FileManager.default.fileExists(atPath: a1wTombstone(f.source.paths, extra).path))
        }
    }

    @Test func backgroundReceiverUsesV2AndReplaysExactExtrasWithoutBilateralClaim() async throws {
        try await o9wFixture { f in
            // No recorder is constructed. The existing service/channel handles this.
            let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
                practiceID: f.receipt.practiceID, recordingIDs: [], requester: .phone)
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": try command.encoded()])
            try await f.drainConnection()
            let bytes = try #require(f.link.acknowledgments.last), ack = try OwnerPracticeDeletionAcknowledgment.decode(bytes)
            #expect(ack.command == command && Set(ack.additionalRecordingIDs) == Set(f.receipt.recordingIDs))
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: command.practiceID)
            #expect(status?.localComplete == true && status?.peerComplete == false)
            try f.connection.requireRecordingNotDeleted(UUID())
            f.connection.resumePracticeDeletions(); try await f.drainConnection()
            #expect(f.link.acknowledgments.last == bytes)
            try f.assertGone()
        }
    }

    @Test(arguments: ["owner", "phone", "watch"])
    func onlyV2DefinitiveForeignTokenRetiresBeforeWatchAppFence(change: String) async throws {
        try await o9wFixture { f in
            let foreign = try OwnerPracticeIdentity.enrolled(ownerID: change == "owner" ? UUID() : f.authority.ownerID,
                phoneInstallationEpoch: change == "phone" ? UUID() : f.authority.phoneInstallationEpoch,
                watchInstallationEpoch: change == "watch" ? UUID() : f.authority.watchInstallationEpoch,
                attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: true,
                decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
            let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: foreign,
                practiceID: f.receipt.practiceID, recordingIDs: f.receipt.recordingIDs, requester: .phone)
            f.connection.receiveUserInfo(["kind": "PSLOwnerPracticeDelete2", "payload": try command.encoded()])
            try await f.drainConnection()
            let status = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.receipt.practiceID)
            #expect(status == nil && f.link.acknowledgments.isEmpty)
            try f.connection.requireRecordingNotDeleted(UUID())
            #expect(f.connection.practiceDeletionIngress.allows(f.authority, practiceID: f.receipt.practiceID))
            let (url, receipt) = try f.source.write(revision: 3)
            let received = try await f.publish(url); #expect(received == receipt)
        }
    }

    @Test(arguments: ["legacy", "valid", "retired", "partial", "corrupt", "binding", "reservation", "busy", "deletion"])
    func rawFallbackRequiresPositiveClassification(mode: String) async throws {
        let f = try await A1WatchRawFixture()
        var held: VideoMotionStore?
        do {
            switch mode {
            case "valid", "retired", "partial", "corrupt":
                _ = try await f.publishContext()
                if mode == "retired" { try await f.owner.retireLocalPractice(f.preparation.practiceID) }
                if mode == "partial" {
                    try FileManager.default.removeItem(at: f.contextDirectory.appendingPathComponent("metadata.json"))
                }
                if mode == "corrupt" { try Data("corrupt context".utf8).write(to: f.contextDirectory.appendingPathComponent("context.json")) }
            case "binding", "reservation", "busy":
                let binding = try f.binding(), store = try VideoMotionStore(base: f.base)
                _ = try store.create(binding, authority: f.authority)
                if mode == "busy" { held = store }
                else {
                    store.close()
                    if mode == "reservation" {
                        try FileManager.default.removeItem(at: f.base.appendingPathComponent(VideoMotionStore.directoryName)
                            .appendingPathComponent(binding.sessionID.uuidString.lowercased()))
                    }
                }
            case "deletion":
                let command = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: f.authority,
                    practiceID: f.preparation.practiceID, recordingIDs: [f.metadata.recordingID], requester: .watch)
                _ = try f.connection.beginWholePracticeDeletion(command, effectiveRecordingIDs: command.recordingIDs)
            default: break
            }
            let before = try Data(contentsOf: f.rawMetadataURL)
            f.services.queueRecording(f.metadata.recordingID, timeline: f.timeline)
            try await f.settled()
            let queued = try RecordingTransferLedger(root: f.paths.outboxRoot).load(f.metadata.recordingID)
            let archives = try FileManager.default.contentsOfDirectory(at: f.paths.outboxRoot, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "pslrecording" }
            if mode == "legacy" {
                #expect(queued != nil && archives.count == 1)
                #expect(!FileManager.default.fileExists(atPath: f.base.appendingPathComponent(VideoMotionStore.directoryName).path))
                let practice = try await f.services.deletionPracticeID(recordingID: f.metadata.recordingID)
                #expect(practice == nil)
            } else {
                #expect(queued == nil && archives.isEmpty, "Owned/ambiguous data cannot use the legacy raw route")
                #expect(f.services.transfers[f.metadata.recordingID]?.hasPrefix("Complete practice pending:") == true)
                if mode == "binding" || mode == "reservation" || mode == "busy" {
                    do {
                        let practice = try await f.services.deletionPracticeID(recordingID: f.metadata.recordingID)
                        #expect(practice != nil, "Combined-only evidence cannot classify a retained row as legacy")
                    } catch { /* Pending is permitted; guessed nil is not. */ }
                }
            }
            let after = try Data(contentsOf: f.rawMetadataURL); #expect(after == before)
        } catch { held?.close(); await f.close(); throw error }
        held?.close(); await f.close()
    }

    @Test func ownerPublicationDuringEvidenceAwaitInvalidatesActualMissingContextResult() async throws {
        let barrier = O9WDeletionBarrier()
        let f = try await A1WatchRawFixture(afterMissing: { _ in await barrier.hold() })
        do {
            let before = try Data(contentsOf: f.rawMetadataURL)
            f.services.queueRecording(f.metadata.recordingID, timeline: f.timeline)
            try await o9wEventually("actual missing-context classification") { await barrier.entered }
            // Publish and admit THIS recording on the existing primary owner while
            // the real classification is suspended before receipt/facade completion.
            let attempt = try await f.publishContext()
            var admitted = false
            try await f.owner.admit(attempt) { admitted = true }
            #expect(admitted && f.owner.isAdmitted(attempt))
            let current = try await f.owner.inspectContext(recordingID: f.metadata.recordingID)
            guard case .valid(let context) = current else { throw O9AppFixtureFailure.invariant }
            #expect(context.recordingID == f.metadata.recordingID)
            await barrier.release(); try await f.settled()
            let queued = try RecordingTransferLedger(root: f.paths.outboxRoot).load(f.metadata.recordingID)
            let files = try FileManager.default.contentsOfDirectory(at: f.paths.outboxRoot, includingPropertiesForKeys: nil)
            #expect(queued == nil && !files.contains { $0.pathExtension == "pslrecording" })
            let after = try Data(contentsOf: f.rawMetadataURL); #expect(after == before)
            #expect(f.services.transfers[f.metadata.recordingID]?.hasPrefix("Complete practice pending:") == true)
            f.owner.retireCapture(attempt); f.owner.engineDrained(attempt); f.owner.workoutClosed(attempt)
        } catch { await barrier.release(); await f.close(); throw error }
        await barrier.release(); await f.close()
    }

    @Test(arguments: ["absent", "unrelated", "binding", "reservation", "busy", "missingReservation", "markerMismatch", "corrupt"])
    func coreFacadeProvesAbsenceWithoutCreatingOrChangingRetainedState(mode: String) async throws {
        let f = try await A1WatchRawFixture()
        var held: VideoMotionStore?
        do {
            var id = f.metadata.recordingID
            if mode != "absent" {
                let binding = try f.binding(), store = try VideoMotionStore(base: f.base)
                _ = try store.create(binding, authority: f.authority)
                if mode == "busy" { held = store } else { store.close() }
                let namespace = f.base.appendingPathComponent(VideoMotionStore.directoryName)
                switch mode {
                case "unrelated": id = UUID()
                case "reservation": try FileManager.default.removeItem(at: namespace.appendingPathComponent(binding.sessionID.uuidString.lowercased()))
                case "missingReservation": try FileManager.default.removeItem(at: namespace.appendingPathComponent("recording-" + id.uuidString.lowercased()))
                case "markerMismatch": try FileManager.default.removeItem(at: f.base.appendingPathComponent(".VideoMotion-v1"))
                case "corrupt": try Data("broken binding".utf8).write(to: namespace.appendingPathComponent(binding.sessionID.uuidString.lowercased()).appendingPathComponent("revision-000001.json"))
                default: break
                }
            }
            var namespace = f.base.appendingPathComponent(VideoMotionStore.directoryName)
            let exists = FileManager.default.fileExists(atPath: namespace.path)
            if exists {
                var attributes = URLResourceValues(); attributes.isExcludedFromBackup = false
                try namespace.setResourceValues(attributes)
            }
            let backupBefore: Bool?
            if exists { backupBefore = try namespace.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup }
            else { backupBefore = nil }
            let before = try f.videoFiles()
            let evidence = VideoMotionStore.retainedRecordingEvidence(base: f.base, recordingID: id)
            if mode == "absent" || mode == "unrelated" { #expect(evidence == .absent) }
            else if mode == "binding" || mode == "reservation" { #expect(evidence == .present) }
            else { #expect(evidence == .indeterminate) }
            let after = try f.videoFiles(); #expect(after == before)
            let backupAfter: Bool?
            if exists { backupAfter = try namespace.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup }
            else { backupAfter = nil }
            #expect(backupAfter == backupBefore, "Read-only facade cannot rewrite backup metadata")
            if mode == "absent" {
                #expect(!FileManager.default.fileExists(atPath: f.base.appendingPathComponent(VideoMotionStore.directoryName).path))
                #expect(!FileManager.default.fileExists(atPath: f.base.appendingPathComponent(".VideoMotion-v1").path))
            }
        } catch { held?.close(); await f.close(); throw error }
        held?.close(); await f.close()
    }
}

@MainActor private final class A1WatchRawFixture {
    let environment: WatchRuntimeEnvironment, base: URL, paths: RecordingPaths
    let authority: OwnerPracticeIdentity, preparation: OwnerPreparation
    let metadata: RecordingMetadata, timeline: CaptureTimeline
    let connection: RecordingConnectivity, services: WatchRecordingServices
    var owner: OwnerCaptureCoordinator { services.coordinator! }
    var contextDirectory: URL { base.appendingPathComponent(OwnerPracticeStore.directoryName).appendingPathComponent("contexts").appendingPathComponent(metadata.recordingID.uuidString) }
    var rawMetadataURL: URL { paths.rawRoot.appendingPathComponent(metadata.recordingID.uuidString).appendingPathComponent("metadata.json") }
    init(afterMissing: (@MainActor (UUID) async throws -> Void)? = nil) async throws {
        environment = try WatchRuntimeEnvironment.resolve(arguments: ["--owner-watch-fixture=\(UUID().uuidString)"], environment: [:])
        try environment.prepareFixtureDirectory(); base = try #require(environment.base)
        var bootstrap: OwnerWatchBootstrap? = try OwnerWatchBootstrap(base: base)
        let epoch = try bootstrap!.withStores { setup, _ in try setup.checkedSnapshot().localInstallationEpoch }
        authority = try .enrolled(ownerID: UUID(), phoneInstallationEpoch: UUID(), watchInstallationEpoch: epoch,
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: false,
            decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
        let enrolled = authority
        try bootstrap!.withStores { _, channel in _ = try channel.sequence(.enrollment(enrolled)) }; bootstrap = nil
        paths = try RecordingPaths(base: base)
        let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch, preparationID: UUID(),
            revision: 1, preferences: .init(currentRacketArm: .right, usualHand: .right, intendedDrill: .forehandGroundstroke))
        preparation = try OwnerPreparation(authority: authority, practiceID: UUID(), draft: draft)
        metadata = try RecordingMetadata(recordingID: UUID(), clock: RecordingClock(domainID: UUID(),
            monotonicAnchorSeconds: 10, wallAnchorUnixSeconds: 1_800_000_000), appBuild: "activation-test",
            protocolVersion: RecordingDrill.protocolVersion, deviceModel: "synthetic-watch", operatingSystem: "watchOS 27",
            handedness: .right, playingArm: .right, watchWrist: .right, watchOrientation: "Crown right",
            playingArmConfirmed: true, drill: RecordingDrill.forehandGroundstroke.rawValue, capabilityReport: "synthetic supported",
            streams: try RecordingStream.allCases.map { try .init(stream: $0, supported: true, requestedRateHz: nil, knownSensorLimit: nil) })
        let raw = try RecordingStore.create(root: paths.rawRoot, metadata: metadata)
        for stream in RecordingStream.allCases {
            try raw.append(RecordingChunk(recordingID: metadata.recordingID, clockDomainID: metadata.clock.domainID,
                stream: stream, sequence: 0, samples: [10.5, 11.0].map { try .init(timestamp: $0, values: Array(repeating: 0.25, count: stream.componentCount)) }))
        }
        try raw.finalize(stopRequestTimestamp: 12, reason: .userStopped)
        timeline = try CaptureTimeline(recordingID: metadata.recordingID, clockDomainID: metadata.clock.domainID,
            events: [.init(kind: .start, timestamp: 10), .init(kind: .stopped, timestamp: 12)])
        let notes = try SessionAnnotationsStore(root: paths.notesRoot)
        try notes.saveTimeline(timeline); try notes.saveLabels([], recordingID: metadata.recordingID)
        connection = RecordingConnectivity(paths: paths, backgroundStateProvider: { .init(activated: true, hasContentPending: false) }, backgroundTimeout: 2)
        services = WatchRecordingServices(environment: environment, injectedConnectivity: connection,
            afterMissingRawContextInspection: afterMissing)
        try await o9wEventually("raw fixture owner load") { services.ownerLoaded || services.storageError != nil }
        try #require(services.storageError == nil)
        _ = try await owner.receive(.prepare(correlation: .init(requestID: UUID(), generations: owner.generations,
            preparation: preparation.identity), preparation: preparation))
    }
    func publishContext() async throws -> OwnerCaptureAttempt {
        let confirmation = try #require(owner.confirmPhysical(wrist: .right, crown: "Crown right", fit: true))
        return try await owner.prepareCapture(metadata: metadata, confirmation: confirmation)
    }
    func binding() throws -> VideoMotionBinding {
        let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch,
            preparationID: UUID(), revision: 1, preferences: .init(currentRacketArm: .right, usualHand: .right,
                intendedDrill: .otherUnclassified, captureMode: .videoMotionMixedReferenceV1))
        return try VideoMotionBinding(sessionID: UUID(), recordingID: metadata.recordingID,
            preparation: OwnerPreparation(authority: authority, practiceID: preparation.practiceID, draft: draft),
            createdAtUnixSeconds: 1_800_000_000, appBuild: "activation-test")
    }
    func settled() async throws {
        try await o9wEventually("raw classification completed") {
            guard let message = services.transfers[metadata.recordingID] else { return false }
            return !message.hasPrefix("Preparing retained practice")
        }
        let drained = await withCheckedContinuation { continuation in
            _ = connection.drainForBackground { continuation.resume(returning: $0) }
        }
        #expect(drained)
    }
    func videoFiles() throws -> [String: Data] {
        var result: [String: Data] = [:]
        let marker = base.appendingPathComponent(".VideoMotion-v1")
        if FileManager.default.fileExists(atPath: marker.path) { result[marker.lastPathComponent] = try Data(contentsOf: marker) }
        let namespace = base.appendingPathComponent(VideoMotionStore.directoryName)
        if let entries = FileManager.default.enumerator(at: namespace, includingPropertiesForKeys: [.isRegularFileKey]) {
            for case let url as URL in entries {
                let regular = try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
                if regular { result[String(url.path.dropFirst(base.path.count))] = try Data(contentsOf: url) }
            }
        }
        return result
    }
    func close() async {
        await services.practice?.closeForTesting(); await owner.closeForTesting()
        if let suite = environment.preferenceSuite { services.preferences.removePersistentDomain(forName: suite) }
        try? FileManager.default.removeItem(at: base)
    }
}
private func a1wTombstone(_ paths: RecordingPaths, _ id: UUID) -> URL {
    paths.notesRoot.appendingPathComponent(".transactions").appendingPathComponent(id.uuidString + ".deleted.json")
}
