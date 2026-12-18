import CoreMotion
import Darwin
import Foundation
import Testing
@testable import PadelCore
@testable import PadelStrokeLab_Watch_App

// Step 2 app entry: the service's retained connection and model's combined coordinator.
@Suite(.serialized) @MainActor struct WholePracticeActiveMixedWatchDeletionTests {
    @Test func servicesDeletionWaitsForActiveMixedWriterAndCompletesOriginalCall() async throws {
        let hold = VMWatchBarrier()
        let f = try await VMWatchFixture(beforeWriterDrain: { await hold.hold() }, appOwned: true)
        var deleting: Task<Void, Never>?, deletionFinished = false
        do {
            #expect(f.life.services.connectivity === f.link && f.life.model.videoMotion === f.combined)
            let unrelatedPreparation = try OwnerPreparation(authority: f.preparation.authority,
                practiceID: UUID(), draft: f.preparation.draft)
            let unrelatedBinding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(),
                preparation: unrelatedPreparation, createdAtUnixSeconds: 1_800_000_001, appBuild: "app-entry-sentinel")
            let sentinelStore = try VideoMotionStore(base: f.base)
            let sentinel = try sentinelStore.create(unrelatedBinding, authority: f.preparation.authority)
            sentinelStore.close()
            _ = try await f.startNative()
            try await f.emit(.accelerometer, count: 4_096); try await f.emit(.deviceMotion, count: 4_096)
            try await f.life.wait { (f.life.model.snapshot?.chunks ?? 0) >= 2 }
            try #require(await f.waitForDrainState { f.combined.phase == .capturing })
            let context = try #require(f.life.model.capturedMetadata)
            try #require(context.recordingID == f.scope.binding.recordingID && f.life.motion.running)
            let raw = f.paths.rawRoot.appendingPathComponent(context.recordingID.uuidString)
            let sidecar = f.base.appendingPathComponent(VideoMotionStore.directoryName)
                .appendingPathComponent(f.scope.binding.sessionID.uuidString.lowercased())
            let tombstone = f.paths.notesRoot.appendingPathComponent(".transactions")
                .appendingPathComponent(context.recordingID.uuidString + ".deleted.json")
            try #require(FileManager.default.fileExists(atPath: raw.path) && FileManager.default.fileExists(atPath: sidecar.path))
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: f.preparation.practiceID) == nil)
            let originalDeletion = f.life.services.deletePractice(f.preparation.practiceID)
            deleting = originalDeletion
            Task { await originalDeletion.value; deletionFinished = true }
            try #require(await f.waitForDrainState { await hold.hasEnteredForDeletion() })
            #expect(!deletionFinished && !f.life.motion.running)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: f.preparation.practiceID) == nil)
            #expect(!FileManager.default.fileExists(atPath: tombstone.path))
            #expect(FileManager.default.fileExists(atPath: raw.path) && FileManager.default.fileExists(atPath: sidecar.path))
            await #expect(throws: (any Error).self) {
                _ = try await f.life.owner.videoMotionAuthority(for: f.scope.binding, requireAcceptance: true)
            }
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.base); store.close() }
            // The combined writer drains first; workout closure is required only after releasing it.
            await hold.release()
            try #require(await f.waitForDrainState { f.life.session.endCount > 0 })
            #expect(!deletionFinished && !f.life.driver.isClosed)
            #expect(try OwnerPracticeDeletion.status(base: f.base, practiceID: f.preparation.practiceID) == nil)
            #expect(FileManager.default.fileExists(atPath: raw.path) && FileManager.default.fileExists(atPath: sidecar.path))
            f.life.session.emit(.ended)
            try #require(await f.waitForDrainState { deletionFinished })
            await deleting?.value // Require completion from this one service call, with no retry.
            let loaded = try OwnerPracticeDeletion.status(base: f.base, practiceID: f.preparation.practiceID)
            let completed = try #require(loaded)
            #expect(completed.command.schemaVersion == 2 && completed.localComplete)
            #expect(completed.effectiveRecordingIDs.contains(context.recordingID))
            #expect(!FileManager.default.fileExists(atPath: raw.path) && !FileManager.default.fileExists(atPath: sidecar.path))
            #expect(FileManager.default.fileExists(atPath: tombstone.path))
            #expect(f.life.driver.isClosed && !f.life.motion.isAccelerometerActive && !f.life.motion.isDeviceMotionActive)
            #expect(f.life.heartRate.pendingCallbacks == 0 && f.life.model.snapshot?.state.isTerminal == true)
            #expect(f.life.model.videoMotion === f.combined && f.link.onVideoMotionRequest != nil)
            let reopened = try VideoMotionStore(base: f.base)
            defer { reopened.close() }
            #expect(try reopened.read(unrelatedBinding).digest == sentinel.digest)
        } catch {
            await vmWatchAppCleanup(f, hold: hold, deleting: deleting)
            throw error
        }
        await vmWatchAppCleanup(f, hold: hold, deleting: deleting)
    }
}

@MainActor private func vmWatchAppCleanup(_ f: VMWatchFixture, hold: VMWatchBarrier,
                                        deleting: Task<Void, Never>?) async {
    await hold.release(); f.peer.releaseReplies()
    f.life.practice.end(); f.life.workout.sessions.last?.emit(.ended)
    var finished = false
    Task { await deleting?.value; await f.close(); finished = true }
    let complete = await f.waitForDrainState { finished }
    #expect(complete, "App deletion cleanup exceeded its watchdog; live fixture storage was retained")
}

// F2 tests-first draft. Production must keep the existing owner/workout/engine path.
// Only native source callbacks, transport and monotonic clock advancement are isolated.
@Suite(.serialized) @MainActor struct WatchVideoMotionCoordinatorTests {
    @Test func mixedDisplayRequiresActualWatchReadinessAndNeverCallsAWaitingSetRecorded() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.arm()
            #expect(ContentView.captureStatus(f.life.model).contains("check"))
            try await f.sendMapping(); try await f.beginPracticeAndCheck()
            #expect(ContentView.captureStatus(f.life.model) == "Ready to start on Watch")
            try await f.combined.start()
            #expect(ContentView.captureStatus(f.life.model) == "Waiting for iPhone video and audio")
            _ = try await f.phoneStarted()
            try await f.waitForMotion()
            #expect(ContentView.captureStatus(f.life.model) == "Waiting for saved motion samples")
            #expect(!f.combined.didGo && f.combined.countdownRemaining == nil)
            await f.combined.stop()
            #expect(ContentView.captureStatus(f.life.model) != "Recording video + motion")
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func scopeDiscoveryRequiresCurrentMixedPreparationAndNeverStartsMotion() async throws {
        let f = try await VMWatchFixture()
        f.runtime.freeze()
        let scope = try await f.arm()
        #expect(f.combined.scope == scope && !f.combined.canStart)
        #expect(f.life.motion.starts.isEmpty && f.life.model.capturedMetadata == nil)
        let foreign = try VideoMotionTransportScope(binding: scope.binding, armGeneration: UUID(),
            phoneEpoch: scope.phoneEpoch, watchEpoch: UUID())
        await #expect(throws: (any Error).self) { try await f.combined.receive(
            VideoMotionTransportRequest(scope: foreign, phoneSent: f.runtime.now - 0.2), work: OwnerPreparationWork(timeout: 5)) }
        #expect(f.combined.scope == scope && f.life.motion.starts.isEmpty)
        // The phone lost the initial probe reply. Nothing else arrives from it.
        f.peer.reachable = false
        for _ in 1...7 {
            f.runtime.advance(2)
            try await f.combined.refresh()
        }
        let conflict = try VideoMotionTransportScope(binding: scope.binding, armGeneration: UUID(),
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch)
        await #expect(throws: (any Error).self) { try await f.combined.receive(
            VideoMotionTransportRequest(scope: conflict, phoneSent: f.runtime.now - 0.2), work: OwnerPreparationWork(timeout: 5)) }
        f.runtime.advance(1)
        await #expect(throws: (any Error).self) { try await f.arm() }
        try await f.combined.refresh()
        #expect(f.combined.phase == .terminal && !f.combined.canStart)
        await f.combined.stop() // Join the asynchronous retirement before trying a new generation.
        f.peer.reachable = true
        await #expect(throws: (any Error).self) { try await f.arm() }
        await #expect(throws: (any Error).self) {
            try await f.discoverReplacementThroughHandler(armGeneration: scope.armGeneration)
        }
        let replacement = try await f.discoverReplacementThroughHandler()
        #expect(f.combined.scope == replacement && f.combined.phase == .armed)
        #expect(f.peer.starts == 0 && f.life.motion.starts.isEmpty)
        await f.close()
        let ordinary = try await VMWatchFixture(mixed: false)
        await #expect(throws: (any Error).self) { try await ordinary.arm() }
        #expect(ordinary.life.motion.starts.isEmpty)
        await ordinary.close()
    }

    @Test func expiredReadinessBlocksStartAcrossAuthorizationAndPublication() async throws {
        for reads in 0...2 {
            let f = try await VMWatchFixture()
            do {
                f.runtime.freeze()
                _ = try await f.arm()
                try await f.sendMapping()
                try await f.beginPracticeAndCheck()
                f.runtime.advance(10)
                try await f.send(.heartbeat)
                let heartbeat = try #require(f.lastPhoneControl)
                f.runtime.advance(VideoMotionProtocol.armLeaseSeconds - 0.125)
                try await f.deliver(heartbeat)
                try #require(f.combined.canStart)
                // Cross the same lease boundary before the tap, during the
                // authority check, or while publishing the local Start intent.
                if reads == 0 { f.runtime.advance(0.25) }
                else { f.runtime.delayAfterReads(reads) }
                await #expect(throws: (any Error).self) { try await f.combined.start() }
                #expect(!f.combined.canStart && f.peer.starts == 0 && f.life.motion.starts.isEmpty)
            } catch { await f.close(); throw error }
            await f.close()
        }
    }

    @Test(arguments: [1, 2])
    func localStartRetainedAtStartupDeadlineCannotUseRenewedArm(readsBeforeDelay: Int) async throws {
        let f = try await VMWatchFixture()
        do {
            f.runtime.freeze()
            let scope = try await f.arm()
            try await f.sendMapping()
            try await f.beginPracticeAndCheck()
            f.runtime.advance(6)
            try await f.send(.heartbeat)
            let heartbeat = f.runtime.now
            f.runtime.advance(1)
            try #require(f.combined.canStart)
            let tap = f.runtime.now
            // Reach the same tap-relative deadline during authorization (one read)
            // or publication of the local intent (two reads), before arm expiry.
            f.runtime.delayAfterReads(readsBeforeDelay, by: VideoMotionProtocol.startupDeadlineSeconds)
            await #expect(throws: OwnerCaptureFailure.stale) { try await f.combined.start() }
            #expect(f.runtime.now == tap + VideoMotionProtocol.startupDeadlineSeconds)
            #expect(f.runtime.now < heartbeat + VideoMotionProtocol.armLeaseSeconds)
            #expect(f.peer.starts == 0 && f.life.motion.starts.isEmpty && !f.combined.canStart)
            try await f.life.wait { f.combined.phase == .terminal }
            // The terminal phase can precede cleanup. Join the automatic retirement before discovery.
            await f.combined.stop()
            await #expect(throws: OwnerCaptureFailure.stale) { try await f.arm() }
            let replacement = try await f.discoverReplacementThroughHandler()
            #expect(replacement.armGeneration != scope.armGeneration)
            #expect(f.combined.scope == replacement && f.combined.phase == .armed)
            #expect(f.peer.starts == 0 && f.life.motion.starts.isEmpty)
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func phoneProofSavedAfterStartupDeadlineCannotStartWatchMotion() async throws {
        let f = try await VMWatchFixture()
        do {
            f.runtime.freeze()
            _ = try await f.arm()
            try await f.sendMapping()
            try await f.beginPracticeAndCheck()
            let tap = f.runtime.now
            try await f.combined.start()
            try #require(f.peer.starts == 1 && f.life.motion.starts.isEmpty)
            // The proof arrives just in time, but saving it crosses the original deadline.
            f.runtime.advance(VideoMotionProtocol.startupDeadlineSeconds - 0.125)
            f.runtime.delayAfterReads(1, by: 0.25)
            await #expect(throws: OwnerCaptureFailure.stale) { try await f.phoneStarted() }
            #expect(f.runtime.now == tap + VideoMotionProtocol.startupDeadlineSeconds + 0.125)
            #expect(f.life.motion.starts.isEmpty && !f.combined.didGo)
            try await f.life.wait { f.combined.phase == .terminal }
            await f.combined.stop()
            #expect(f.peer.starts == 1 && f.life.motion.starts.isEmpty && !f.combined.canStart)
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test(arguments: [VideoMotionProtocol.startupDeadlineSeconds - 0.125, VideoMotionProtocol.startupDeadlineSeconds])
    func motionAuthorizationChecksLocalDeadlineWithoutPolling(delay: Double) async throws {
        let f = try await VMWatchFixture()
        do {
            f.runtime.freeze()
            f.life.motion.authorizationStatus = .notDetermined
            _ = try await f.arm()
            try await f.sendMapping()
            try await f.beginPracticeAndCheck()
            try await f.combined.start()
            // The Watch acquisition window begins with the proof, two seconds after the tap.
            f.runtime.advance(2)
            let proof = try await f.phoneStarted()
            try await f.life.wait { f.life.motion.authorizations.count == 1 }
            try #require(f.combined.phoneStart == proof && f.life.motion.starts.isEmpty)
            let grant = try #require(f.life.motion.authorizations.first)
            f.runtime.advance(delay)
            grant(nil)
            // No refresh or timer. Observe the callback's own admission or retirement.
            try await f.life.wait { !f.life.motion.starts.isEmpty || f.combined.phase == .terminal }
            if delay < VideoMotionProtocol.startupDeadlineSeconds {
                #expect(f.life.motion.starts.count == 1 && f.life.motion.running)
            } else {
                #expect(f.combined.phase == .terminal)
                #expect(f.life.motion.startAttempts == 0 && f.life.motion.deviceMotionStarts == 0)
                #expect(f.life.motion.starts.isEmpty && !f.life.motion.running)
            }
            #expect(f.peer.starts == 1 && f.peer.motionReady.isEmpty)
            #expect(!f.combined.canCountdown && !f.combined.didGo)
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func rejectedMixedStartDoesNotBlockFreshMotionOnlySet() async throws {
        @MainActor final class Storage { var issue: String? }
        let storage = Storage()
        let f = try await VMWatchFixture(storageValidation: { storage.issue })
        do {
            f.runtime.freeze()
            let scope = try await f.arm()
            try await f.sendMapping()
            try await f.beginPracticeAndCheck()
            try await f.combined.start()
            // Fail the recorder's fresh local check only after the phone has started.
            storage.issue = "Storage unavailable at motion admission"
            await #expect(throws: OwnerCaptureFailure.unavailable) { try await f.phoneStarted() }
            try #require(f.life.model.state == .ready && f.life.model.capabilityIssue == storage.issue)
            try #require(f.life.model.capturedMetadata == nil && f.life.motion.starts.isEmpty)
            try await f.life.wait { f.combined.phase == .terminal }
            await f.combined.stop()

            // Keep the same practice and recorder. No relaunch or newSet reset.
            storage.issue = nil
            let previous = scope.binding.preparation
            let draft = try PracticeSetupDraft(originInstallationEpoch: previous.authority.phoneInstallationEpoch,
                preparationID: UUID(), revision: previous.draft.identity.revision + 1,
                preferences: f.life.preparation.draft.preferences)
            let ordinary = try OwnerPreparation(authority: previous.authority, practiceID: previous.practiceID, draft: draft)
            let correlation = OwnerPreparationCorrelation(requestID: UUID(), generations: f.life.owner.generations,
                preparation: ordinary.identity)
            _ = try await f.life.owner.receive(.prepare(correlation: correlation, preparation: ordinary))
            try #require(f.life.owner.acceptedPreparation == ordinary && !f.life.model.isVideoMotion)
            f.life.preparePhysical()
            try #require(f.life.model.canStart)
            f.life.model.start()
            let metadata = try #require(f.life.model.capturedMetadata)
            #expect(metadata.recordingID != scope.binding.recordingID)
            try await f.life.wait { !f.life.motion.starts.isEmpty || f.life.model.state.isTerminal }
            try #require(f.life.motion.starts.count == 1 && f.life.motion.running)
            f.life.motion.emitPair(at: ProcessInfo.processInfo.systemUptime)
            try await f.life.wait { f.life.model.state == .recording }
            #expect(f.peer.starts == 1 && f.peer.motionReady.isEmpty && !f.combined.didGo)
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func localStartRequiresFreshPhysicalCheckAndActualPhoneFact() async throws {
        let f = try await VMWatchFixture(); let scope = try await f.arm()
        try await f.sendMapping()
        await #expect(throws: (any Error).self) { try await f.combined.start() }
        #expect(f.peer.starts == 0 && f.life.motion.starts.isEmpty)
        try await f.beginPracticeAndCheck()
        #expect(f.combined.canStart)
        f.life.model.preparationLeftForeground()
        #expect(!f.combined.canStart)
        f.life.preparePhysical()
        try await f.combined.start()
        #expect(f.peer.starts == 1 && f.life.motion.starts.isEmpty && !f.combined.didGo)
        let phone = try await f.phoneStarted()
        try await f.waitForMotion()
        #expect(f.life.model.capturedMetadata?.recordingID == scope.binding.recordingID)
        #expect(f.life.model.capturedMetadata?.drill == RecordingDrill.otherUnclassified.rawValue)
        #expect(f.combined.phoneStart == phone && !f.combined.canCountdown)
        // Duplicate phone proof cannot reopen the native source or replace the shared recording ID.
        try await f.deliver(f.lastPhoneControl!)
        #expect(f.life.motion.starts.count == 1)
        await f.close()
    }

    @Test func motionReadinessRequiresBothCompletedDurableStreamChunks() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.startNative()
            try await f.withDurableMotionFeed(checkIncomplete: true) {
                // Both native streams have crossed the real two-second write boundary.
                // Hold only protocol time during the manifest and receipt checks. The
                // separate peer-loss tests advance through the six-second deadline.
                f.runtime.freeze()
                try await f.sendMapping()
                let metadata = try #require(f.life.model.capturedMetadata)
                // Compare against the exact durable prefix available for inspection.
                // More genuine batches can be saved while the receipt is being written.
                let report = try RecordingStore.inspect(root: f.paths.rawRoot, recordingID: metadata.recordingID)
                try #require(report.issues.isEmpty && report.chunks.count == 2)
                try await f.combined.refresh()
                let ready = try #require(f.peer.motionReady.first, "\(f.motionObservation)")
                #expect(ready.clockDomainID == metadata.clock.domainID)
                #expect(ready.completedChunkCount <= (f.life.model.snapshot?.chunks ?? 0))
                #expect(ready.accelerationChunks == report.chunks.filter { $0.stream == .accelerometer }.count)
                #expect(ready.deviceMotionChunks == report.chunks.filter { $0.stream == .deviceMotion }.count)
                #expect(ready.manifestDigest == report.verifiedManifestDigest)
                #expect(ready.firstTimestamp == report.chunks.map(\.firstTimestamp).min())
                #expect(ready.lastTimestamp == report.chunks.map(\.lastTimestamp).max())
                #expect(f.combined.peerStatus == .recent && f.combined.countdownRemaining == 3, "\(f.motionObservation)")
                #expect(f.combined.canCountdown && !f.combined.didGo, "\(f.motionObservation)")
                let bridge = try #require(ready.clockBridge)
                #expect(bridge.runtimeEpoch == f.scope.watchEpoch && bridge.sourceClockDomainID == metadata.clock.domainID)
                guard case .machAbsolute = bridge.source else {
                    Issue.record("Motion source must retain Mach ticks and conversion ratio"); return
                }
                try await f.combined.refresh()
                #expect(f.peer.motionReady.count == 1)
                await f.combined.stop()
                let current = try RecordingStore.inspect(root: f.paths.rawRoot, recordingID: metadata.recordingID)
                #expect(current.issues.isEmpty && current.finalization != nil)
                #expect(report.chunks.allSatisfy { current.chunks.contains($0) })
            }
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test(arguments: ["nativeFailure", "withdrawal", "localStop"])
    func readinessRechecksEngineAndAuthorityAfterDurableInspection(reason: String) async throws {
        let barrier = VMWatchBarrier()
        let f = try await VMWatchFixture(afterInspection: { await barrier.hold() })
        _ = try await f.startNative()
        try await f.emit(.accelerometer, count: 4_096); try await f.emit(.deviceMotion, count: 4_096)
        try await f.life.wait { (f.life.model.snapshot?.chunks ?? 0) >= 2 }
        try await f.sendMapping()
        let refresh = Task { try await f.combined.refresh() }
        await barrier.waitUntilEntered()
        switch reason {
        case "nativeFailure":
            f.life.motion.starts.last?.acceleration(nil, NSError(domain: "F2.native", code: 1))
        case "withdrawal":
            let mutation = try OwnerAuthorityMutation.withdraw(from: f.preparation.authority, decisionID: UUID(),
                confirmedAtUnixSeconds: f.life.clock.wall)
            _ = try await f.life.owner.receive(.mutate(requestID: UUID(), generations: f.life.owner.generations, mutation: mutation))
        default:
            // Active owner capture is invalidated explicitly; merely lowering a running wrist is not a stop.
            f.life.model.stop()
        }
        await barrier.release()
        _ = try? await refresh.value
        #expect(f.peer.motionReady.isEmpty && !f.combined.canCountdown && !f.combined.didGo)
        await f.close()
    }

    @Test func combinedModeCannotBypassPhoneStartOrPauseItsLocalMotion() async throws {
        let f = try await VMWatchFixture(); _ = try await f.arm()
        try await f.sendMapping(); try await f.beginPracticeAndCheck()
        f.life.model.start() // Existing Watch UI Start must route through the combined coordinator.
        try await f.life.wait { f.peer.starts == 1 }
        #expect(f.life.motion.starts.isEmpty)
        _ = try await f.phoneStarted(); try await f.waitForMotion()
        try await f.emit(.accelerometer, count: 1); try await f.emit(.deviceMotion, count: 1)
        try await f.life.wait { f.life.model.state == .recording }
        let pauses = f.life.model.snapshot?.timeline.events.count
        f.life.model.pause(); try await f.life.settle()
        #expect(f.life.model.state == .recording && f.life.motion.running)
        #expect(f.life.model.snapshot?.timeline.events.count == pauses)
        await f.close()
    }

    @Test func incomingHeartbeatRestartsOnlyTheWatchCountdownAfterAnUnobservedGap() async throws {
        let f = try await VMWatchFixture()
        var held: Task<Void, any Error>?
        do {
            _ = try await f.startNative()
            // Freeze only the protocol clock. Real stream callbacks, storage and bridges stay live.
            f.runtime.freeze()
            try await f.withDurableMotionFeed {
                try await f.sendMapping()
                f.runtime.advance(6.125)
                try await f.combined.refresh()
                try #require(f.peer.motionReady.count == 1 && !f.combined.canCountdown)
                try await f.send(.heartbeat)
                try await f.combined.refresh()
                try #require(f.combined.countdownRemaining == 3 && !f.combined.didGo)
                f.runtime.advance(2.25)
                f.peer.holdReplies(for: "heartbeat")
                let refresh = Task { try await f.combined.refresh() }
                held = refresh
                try await f.life.wait { f.peer.pendingReplyCount == 1 }
                f.runtime.advance(3.75) // A full peer timeout elapsed without an intervening poll.
                try await f.send(.heartbeat)
                let recoveredAt = f.runtime.now
                f.peer.releaseReplies()
                try await refresh.value
                try await f.combined.refresh()
                try #require(f.combined.countdownRemaining == 3 && !f.combined.didGo)
                f.runtime.advance(2.875)
                try await f.combined.refresh()
                #expect(f.combined.countdownRemaining == 1 && !f.combined.didGo)
                f.runtime.advance(0.125)
                try await f.combined.refresh()
                try #require(f.runtime.now >= recoveredAt + 3 && f.combined.didGo)
                try await f.send(.heartbeat)
                try await f.combined.refresh()
                #expect(f.combined.countdownRemaining == nil && f.combined.didGo)
            }
            await f.combined.close()
            #expect(f.peer.starts == 1 && f.peer.motionReady.count == 1 && f.life.motion.starts.count == 1)
            let store = try VideoMotionStore(base: f.base)
            defer { store.close() }
            let evidence = try #require(store.read(f.scope.binding).evidence)
            let transitions = evidence.facts.compactMap { fact -> VideoMotionLocalTransition? in
                if case .transition(let value) = fact, value.device == .watch { return value }
                return nil
            }
            #expect(transitions.filter { $0.kind == .countdown }.count == 1)
            #expect(transitions.filter { $0.kind == .go }.count == 1)
        } catch {
            f.peer.releaseReplies(); _ = await held?.result
            await f.close()
            throw error
        }
        await f.close()
    }

    @Test func suspendedReadinessCannotSendMotionAfterTheWatchStartupCutoff() async throws {
        let barrier = VMWatchBarrier()
        let f = try await VMWatchFixture(afterInspection: { await barrier.hold() })
        var refresh: Task<Void, any Error>?
        do {
            _ = try await f.startNative()
            f.runtime.freeze()
            try await f.withDurableMotionFeed {
                try await f.sendMapping()
                let pending = Task { try await f.combined.refresh() }
                refresh = pending
                let inspected = await f.waitForDrainState { await barrier.hasEnteredForDeletion() }
                try #require(inspected)
                f.runtime.advance(VideoMotionProtocol.startupDeadlineSeconds + 0.125)
                await barrier.release()
                try await pending.value
                #expect(f.peer.motionReady.isEmpty && !f.combined.didGo)
                #expect(!f.life.motion.running && f.life.motion.starts.count == 1)
            }
        } catch {
            await barrier.release(); _ = await refresh?.result; await f.close(); throw error
        }
        await f.close()
    }

    @Test func goWriteCrossingPeerTimeoutRequiresAnotherThreeSeconds() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.startNative()
            f.runtime.freeze()
            let start = f.runtime.now
            try await f.withDurableMotionFeed {
                try await f.sendMapping()
                f.runtime.advance(2.75)
                try await f.combined.refresh()
                try #require(f.combined.countdownRemaining == 3 && !f.combined.didGo)
                f.runtime.advance(2.25)
                try await f.combined.refresh()
                // Tick, heartbeat check and Go sample all precede the write.
                f.runtime.advance(0.875)
                f.runtime.delayAfterReads(3)
                try await f.combined.refresh()
                try #require(f.runtime.now == start + 6.125)
                #expect(!f.combined.didGo && f.combined.countdownRemaining == nil && f.combined.peerStatus == .unknown)
                try await f.send(.heartbeat)
                try await f.combined.refresh()
                try #require(f.combined.countdownRemaining == 3 && !f.combined.didGo)
                f.runtime.advance(2.875)
                try await f.combined.refresh()
                #expect(!f.combined.didGo && f.combined.countdownRemaining == 1)
                f.runtime.advance(0.125)
                try await f.combined.refresh()
                #expect(f.combined.didGo && f.combined.countdownRemaining == nil && f.life.motion.starts.count == 1)
            }
            await f.combined.close()
            let store = try VideoMotionStore(base: f.base)
            defer { store.close() }
            let evidence = try #require(store.read(f.scope.binding).evidence)
            let cues = evidence.facts.compactMap { fact -> VideoMotionLocalTransition? in
                if case .transition(let value) = fact, value.device == .watch { return value }
                return nil
            }
            #expect(cues.filter { $0.kind == .countdown }.count == 1)
            #expect(cues.filter { $0.kind == .go }.map(\.timestamp) == [start + 5.875])
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func peerLossPreservesLocalMotionUntilFiniteLimitAndLatePhoneCannotRestart() async throws {
        let f = try await VMWatchFixture(); _ = try await f.startNative()
        try await f.emit(.accelerometer, count: 4_096); try await f.emit(.deviceMotion, count: 4_096)
        try await f.life.wait { f.life.model.state == .recording }
        f.peer.reachable = false
        f.runtime.advance(10); try await f.combined.refresh()
        #expect(f.life.model.state == .recording && f.life.motion.running)
        #expect(f.combined.peerStatus == .unknown && !f.combined.canCountdown)
        f.runtime.advance(121); try await f.combined.refresh()
        try await f.life.wait { !f.life.motion.running && f.life.model.state.isTerminal }
        #expect(!f.combined.didGo)
        let starts = f.life.motion.starts.count
        f.peer.reachable = true
        await #expect(throws: (any Error).self) { try await f.phoneStarted() }
        #expect(f.life.motion.starts.count == starts)
        await f.close()
    }

    @Test func missingPhoneProofExpiresWithoutStartingNativeMotion() async throws {
        let f = try await VMWatchFixture(); _ = try await f.arm()
        try await f.sendMapping(); try await f.beginPracticeAndCheck(); try await f.combined.start()
        f.runtime.advance(13); try await f.combined.refresh()
        #expect(f.life.motion.starts.isEmpty && !f.combined.canStart && !f.combined.didGo)
        await #expect(throws: (any Error).self) { try await f.phoneStarted() }
        #expect(f.life.motion.starts.isEmpty)
        await f.close()
    }

    @Test func stopIsLocalBeforePeerReplyAndRetainsTerminalEvidence() async throws {
        let f = try await VMWatchFixture(); _ = try await f.startNative()
        try await f.emit(.accelerometer, count: 4_096); try await f.emit(.deviceMotion, count: 4_096)
        try await f.life.wait { (f.life.model.snapshot?.chunks ?? 0) >= 2 }
        f.peer.reachable = false
        await f.combined.stop()
        #expect(!f.life.motion.running)
        try await f.life.wait { f.life.model.state.isTerminal }
        await f.combined.close()
        let store = try VideoMotionStore(base: f.base); defer { store.close() }
        let saved = try store.read(f.scope.binding), evidence = try #require(saved.evidence)
        #expect(evidence.facts.contains { if case .control(let control, _, _) = $0, case .stop = control.message { true } else { false } })
        #expect(evidence.facts.contains { if case .control(let control, _, _) = $0, case .finalized = control.message { true } else { false } })
        #expect(saved.retention == .closed || saved.retention == .partial)
        await f.close()
    }

    @Test func heldStartReplyAllowsPhoneProofAndLaterMotionReceiptBeforeOlderReply() async throws {
        let f = try await VMWatchFixture(); _ = try await f.arm()
        try await f.sendMapping(); try await f.beginPracticeAndCheck()
        f.peer.holdReplies(for: "start"); defer { f.peer.releaseReplies() }
        var startFinished = false
        var duplicate: Task<Void, any Error>?, refreshing: Task<Void, any Error>?
        let starting = Task { defer { startFinished = true }; try await f.combined.start() }
        do {
            try await f.life.wait { f.peer.pendingReplyCount == 1 }
            try await f.phoneStarted()
            try await f.waitForMotion()
            await #expect(throws: (any Error).self) { try await f.combined.start() }
            // Duplicate delivery can run while Core Motion is already collecting.
            let proof = try #require(f.lastPhoneControl)
            let replay = Task { try await f.deliver(proof) }
            duplicate = replay
            try await f.withDurableMotionFeed {
                try await replay.value
                #expect(f.peer.starts == 1 && f.life.motion.starts.count == 1)
                // The first mapping armed the Watch. Extend it only after the receipt
                // race, so the real Start timeout covers just the relevant work.
                let refresh = Task { try await f.combined.refresh() }
                refreshing = refresh
                try await f.life.wait { f.peer.motionReplyDelivered }
                #expect(f.peer.motionReady.count == 1 && f.peer.pendingReplyCount == 1, "\(f.motionObservation)")
                #expect(f.combined.phase == .capturing && f.life.motion.running, "\(f.motionObservation)")
                #expect(!startFinished, "Start completed before the held reply was released. \(f.motionObservation)")
                f.peer.releaseReplies()
                try await starting.value
                try await refresh.value
                #expect(f.combined.phase == .capturing && f.life.motion.starts.count == 1)
                #expect(f.combined.lastError == nil, "\(f.motionObservation)")
                try await f.sendMapping()
                #expect(f.combined.phase == .capturing && f.peer.motionReady.count == 1, "\(f.motionObservation)")
            }
        } catch {
            Issue.record("Held Start failed, completed=\(startFinished). \(f.motionObservation)")
            f.peer.releaseReplies(); _ = await starting.result
            _ = await duplicate?.result; _ = await refreshing?.result
            await f.close(); throw error
        }
        await f.close()
        let store = try VideoMotionStore(base: f.base); defer { store.close() }
        let facts = try #require(store.read(f.scope.binding).evidence).facts
        let receipts = facts.compactMap { fact -> (VideoMotionControlEnvelope, VideoMotionControlReceipt)? in
            if case let .control(control, receipt, observer) = fact, observer == .phone, control.sender == .watch {
                return (control, receipt)
            }
            return nil
        }
        let startIndex = try #require(receipts.firstIndex { if case .start = $0.0.message { true } else { false } })
        let readyIndex = try #require(receipts.firstIndex { if case .motionReady = $0.0.message { true } else { false } })
        #expect(startIndex < readyIndex)
        #expect(receipts.map { $0.0.sequence } == receipts.map { $0.0.sequence }.sorted())
        #expect(receipts.map { $0.1.acceptedAt } == receipts.map { $0.1.acceptedAt }.sorted())
    }

    @Test func lostStartReplyDoesNotInvalidatePhoneProofOrInventALateReceipt() async throws {
        let f = try await VMWatchFixture()
        // Keep the real reply until RecordingConnectivity expires the request itself.
        f.peer.holdReplies(for: "start")
        do {
            _ = try await f.startNative()
            try #require(f.peer.pendingReplyCount == 1 &&
                         f.combined.lastError == OwnerTransportFailure.timedOut.localizedDescription, "\(f.motionObservation)")
            try await f.withDurableMotionFeed {
                try await f.sendMapping()
                try await f.combined.refresh()
                try #require(f.peer.motionReady.count == 1 && f.combined.phase == .capturing, "\(f.motionObservation)")
                #expect(f.life.motion.running && f.life.motion.starts.count == 1)
                f.peer.releaseReplies() // A late success after the transport's explicit timeout.
                try await f.combined.refresh()
                #expect(f.combined.phase == .capturing && f.peer.motionReady.count == 1, "\(f.motionObservation)")
                #expect(f.life.motion.running && f.life.motion.starts.count == 1)
            }
        } catch { f.peer.releaseReplies(); await f.close(); throw error }
        await f.close()
        let store = try VideoMotionStore(base: f.base); defer { store.close() }
        let facts = try #require(store.read(f.scope.binding).evidence).facts
        let phoneObserved = facts.compactMap { fact -> VideoMotionControlEnvelope? in
            if case let .control(control, _, observer) = fact, observer == .phone { return control }
            return nil
        }
        #expect(!phoneObserved.contains { if case .start = $0.message { true } else { false } })
        #expect(phoneObserved.filter { if case .motionReady = $0.message { true } else { false } }.count == 1)
    }

    @Test func heldMotionReadyReplyDoesNotBlockIncomingStopOrRestoreOlderPhase() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.startNative()
            try await f.withDurableMotionFeed {
                try await f.sendMapping()
                f.peer.holdReplies(for: "motionReady"); defer { f.peer.releaseReplies() }
                let refreshing = Task { try await f.combined.refresh() }
                do {
                    try await f.life.wait { f.peer.pendingReplyCount == 1 }
                    try await f.send(.stop)
                } catch {
                    Issue.record("Incoming Stop failed during held motion-ready. \(f.motionObservation)")
                    f.peer.releaseReplies(); _ = await refreshing.result; throw error
                }
                #expect(!f.life.motion.running)
                let nativeStarts = f.life.motion.starts.count
                f.peer.releaseReplies(); _ = await refreshing.result
                await f.combined.stop()
                #expect(f.combined.phase == .terminal && !f.combined.canCountdown)
                #expect(!f.life.motion.running && f.life.motion.starts.count == nativeStarts)
            }
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func heldStopReplyStillAcceptsCurrentPeerFinalization() async throws {
        let f = try await VMWatchFixture(); _ = try await f.startNative()
        try await f.emit(.accelerometer, count: 4_096); try await f.emit(.deviceMotion, count: 4_096)
        try await f.life.wait { (f.life.model.snapshot?.chunks ?? 0) >= 2 }
        f.peer.holdReplies(for: "stop"); defer { f.peer.releaseReplies() }
        let stopping = Task { await f.combined.stop() }
        try await f.life.wait { f.peer.pendingReplyCount == 1 }
        #expect(!f.life.motion.running)
        let peerFinalization = try VideoMotionFinalization(manifestDigest: String(repeating: "a", count: 64), interrupted: false)
        do { try await f.send(.finalized(peerFinalization)) }
        catch {
            Issue.record("Current peer finalization was blocked by the held Stop reply: \(error)")
            f.peer.releaseReplies(); await stopping.value; await f.close(); return
        }
        f.peer.releaseReplies(); await stopping.value
        #expect(f.combined.phase == .terminal && !f.life.motion.running)
        await f.close()
        let store = try VideoMotionStore(base: f.base); defer { store.close() }
        let facts = try #require(store.read(f.scope.binding).evidence).facts
        #expect(facts.contains {
            if case let .control(control, _, observer) = $0, observer == .watch, control.sender == .phone,
               case .finalized(let fact) = control.message { return fact == peerFinalization }
            return false
        })
    }

    @Test(arguments: ["stop", "withdrawal", "rearm"])
    func heldStartReplyCannotMutateRetiredOrReplacementScope(reason: String) async throws {
        let f = try await VMWatchFixture(); _ = try await f.arm()
        try await f.sendMapping(); try await f.beginPracticeAndCheck()
        f.peer.holdReplies(for: "start"); defer { f.peer.releaseReplies() }
        let starting = Task { try await f.combined.start() }
        try await f.life.wait { f.peer.pendingReplyCount == 1 }
        var replacement: VideoMotionTransportScope?
        if reason == "withdrawal" {
            let mutation = try OwnerAuthorityMutation.withdraw(from: f.preparation.authority, decisionID: UUID(),
                confirmedAtUnixSeconds: f.life.clock.wall)
            _ = try await f.life.owner.receive(.mutate(requestID: UUID(), generations: f.life.owner.generations, mutation: mutation))
        } else {
            await f.combined.stop()
            if reason == "rearm" {
                let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(), preparation: f.preparation,
                    createdAtUnixSeconds: 1_800_000_001, appBuild: "F2-duplex-tests")
                let next = try VideoMotionTransportScope(binding: binding, armGeneration: UUID(),
                    phoneEpoch: f.scope.phoneEpoch, watchEpoch: f.scope.watchEpoch)
                _ = try await f.combined.receive(VideoMotionTransportRequest(scope: next, phoneSent: f.runtime.now - 0.2),
                    work: OwnerPreparationWork(timeout: 5))
                replacement = next
            }
        }
        f.peer.releaseReplies(); _ = await starting.result
        if let replacement {
            #expect(f.combined.scope == replacement && f.combined.phase == .armed)
            #expect(f.combined.phoneStart == nil && !f.combined.canCountdown)
        } else {
            try? await f.combined.refresh(); await f.combined.stop()
            #expect(f.combined.phase == .terminal && !f.combined.canStart)
        }
        #expect(f.life.motion.starts.isEmpty && !f.combined.didGo)
        await f.close()
    }

    @Test func measuredMachBridgeUsesNativeTickConversionAndRuntimeBrackets() throws {
        let runtimeEpoch = UUID(), sourceEpoch = UUID()
        let runtimeBefore = ProcessInfo.processInfo.systemUptime, sourceBefore = mach_absolute_time()
        let bridge = try WatchVideoMotionCoordinator.measureClockBridge(runtimeEpoch: runtimeEpoch, sourceClockDomainID: sourceEpoch)
        let sourceAfter = mach_absolute_time(), runtimeAfter = ProcessInfo.processInfo.systemUptime
        var scale = mach_timebase_info_data_t(); try #require(mach_timebase_info(&scale) == KERN_SUCCESS && scale.denom > 0)
        let low = Double(sourceBefore) * Double(scale.numer) / Double(scale.denom) / 1_000_000_000
        let high = Double(sourceAfter) * Double(scale.numer) / Double(scale.denom) / 1_000_000_000
        #expect(bridge.runtimeEpoch == runtimeEpoch && bridge.sourceClockDomainID == sourceEpoch)
        guard case let .machAbsolute(ticks, numerator, denominator) = bridge.source else {
            Issue.record("The live bridge must retain its native tick and ratio"); return
        }
        #expect(ticks >= sourceBefore && ticks <= sourceAfter)
        #expect(numerator == scale.numer && denominator == scale.denom)
        #expect(bridge.sourceBeforeSeconds >= low - bridge.roundingUncertaintySeconds)
        #expect(bridge.sourceAfterSeconds <= high + bridge.roundingUncertaintySeconds)
        #expect(bridge.runtimeBeforeSeconds >= runtimeBefore && bridge.runtimeAfterSeconds <= runtimeAfter)
        #expect(bridge.roundingUncertaintySeconds > 0)
    }
}

@MainActor private final class VMWatchFixture {
    let life: OwnerLifecycleFixture
    let preparation: OwnerPreparation
    let base: URL, paths: RecordingPaths, link: RecordingConnectivity
    let runtime: VMWatchRuntime, peer: VMWatchPeer
    let combined: WatchVideoMotionCoordinator
    let scope: VideoMotionTransportScope
    private var phoneSequence = 0
    private var exchanges: [VideoMotionClockExchange] = []
    private var sampleTimes: [RecordingStream: Double] = [:]
    var lastPhoneControl: VideoMotionControlEnvelope?
    init(mixed: Bool = true, afterInspection: (@MainActor () async -> Void)? = nil,
         storageValidation: @escaping @MainActor () -> String? = { nil },
         beforeWriterDrain: (@MainActor () async -> Void)? = nil, appOwned: Bool = false) async throws {
        let runtime = VMWatchRuntime(), peer = VMWatchPeer()
        self.runtime = runtime; self.peer = peer
        let factory: (@MainActor (RecordingPaths) -> RecordingConnectivity)?
        if appOwned {
            factory = { @MainActor (paths: RecordingPaths) -> RecordingConnectivity in
                RecordingConnectivity(paths: paths, backgroundStateProvider: { .init(activated: true, hasContentPending: false) },
                    backgroundTimeout: 5, videoMotionDevice: .watch, videoMotionClock: { runtime.now },
                    videoMotionAdapter: peer.adapter, enableNativeVideoTransport: false)
            }
        } else {
            factory = nil
        }
        life = try await OwnerLifecycleFixture(beforeWriterDrain: beforeWriterDrain,
            storageValidation: storageValidation, connectivityFactory: factory)
        base = try #require(life.services.environment.base); paths = try #require(life.services.paths)
        let old = life.preparation
        let draft = try PracticeSetupDraft(originInstallationEpoch: old.authority.phoneInstallationEpoch,
            preparationID: UUID(), revision: old.draft.identity.revision + 1, preferences: .init(currentRacketArm: .right, usualHand: .right,
            intendedDrill: .otherUnclassified, captureMode: .videoMotionMixedReferenceV1))
        preparation = try OwnerPreparation(authority: old.authority, practiceID: old.practiceID, draft: draft)
        if mixed {
            _ = try await life.owner.receive(.prepare(correlation: OwnerPreparationCorrelation(requestID: UUID(),
                generations: life.owner.generations, preparation: preparation.identity), preparation: preparation))
        } // Otherwise the real owner still accepts ordinary motion-only preparation; this offered mixed scope must fail.
        let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(), preparation: preparation,
            createdAtUnixSeconds: 1_800_000_000, appBuild: "F2-tests")
        scope = try VideoMotionTransportScope(binding: binding, armGeneration: UUID(), phoneEpoch: UUID(),
            watchEpoch: life.owner.generations.runtimeGeneration)
        if appOwned {
            try #require(afterInspection == nil, "App-owned test uses actual service coordinator defaults")
            link = try #require(life.services.connectivity)
            combined = try #require(life.model.videoMotion)
        } else {
            link = RecordingConnectivity(paths: paths, backgroundStateProvider: { .init(activated: true, hasContentPending: false) },
                backgroundTimeout: 5, videoMotionDevice: .watch, videoMotionClock: { [runtime] in runtime.now }, videoMotionAdapter: peer.adapter)
            combined = WatchVideoMotionCoordinator(base: base, recorder: life.model, owner: life.owner, connectivity: link,
                uptime: { [runtime] in runtime.now }, automaticallyPoll: false, afterMotionInspection: afterInspection)
        }
    }
    func arm() async throws -> VideoMotionTransportScope {
        _ = try await combined.receive(VideoMotionTransportRequest(scope: scope, phoneSent: runtime.now - 0.2),
            work: OwnerPreparationWork(timeout: 5))
        return scope
    }
    func sendMapping() async throws {
        let now = ProcessInfo.processInfo.systemUptime - 0.2
        let times = exchanges.isEmpty ? [now - 6, now - 3, now] : [now]
        for p0 in times {
            exchanges.append(try VideoMotionClockExchange(phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                phoneSent: p0, watchReceived: p0 + 0.205, watchSent: p0 + 0.206, phoneReceived: p0 + 0.011))
        }
        try await send(.clockMapping(VideoMotionClockMapping(exchanges: exchanges)))
    }
    func beginPracticeAndCheck() async throws {
        if life.practice.canBeginPractice { life.practice.begin(); try await life.makeWorkoutRunning() }
        life.preparePhysical()
        // The app-owned 200 ms poll briefly holds the same operation slot as
        // Start. Wait for the real control to be enabled, with the existing
        // bounded wait. No clock or permission bypass.
        try await life.wait { life.model.canStart }
        try #require(life.model.canStart)
    }
    @discardableResult func phoneStarted() async throws -> VideoMotionPhoneStart {
        let native = ProcessInfo.processInfo.systemUptime - 0.2 + 100
        let domain = UUID()
        let bridge = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: domain, runtimeEpoch: scope.phoneEpoch,
            source: .coreMediaHost, sourceBeforeSeconds: native, sourceAfterSeconds: native,
            runtimeBeforeSeconds: native - 100, runtimeAfterSeconds: native - 100, roundingUncertaintySeconds: 0.000001)
        let pts = try VideoMotionMediaTimestamp(value: Int64(native * 1_000_000), timescale: 1_000_000, epoch: 0)
        let fact = try VideoMotionPhoneStart(writerGeneration: UUID(), clockDomainID: domain,
            firstVideoPTS: pts, firstAudioPTS: pts, firstHostTime: native, clockBridge: bridge)
        try await send(.phoneStarted(fact)); return fact
    }
    func send(_ message: VideoMotionControlMessage) async throws {
        phoneSequence += 1
        let control = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
            armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
            sender: .phone, sequence: phoneSequence, message: message)
        lastPhoneControl = control; try await deliver(control)
    }
    func deliver(_ control: VideoMotionControlEnvelope) async throws {
        _ = try await combined.receive(VideoMotionTransportRequest(control: control), work: OwnerPreparationWork(timeout: 5))
    }
    func startNative() async throws -> VideoMotionTransportScope {
        let value = try await arm(); try await sendMapping(); try await beginPracticeAndCheck()
        try await combined.start(); _ = try await phoneStarted(); try await waitForMotion(); return value
    }
    func waitForMotion() async throws { try await life.wait { !life.motion.starts.isEmpty } }
    func emit(_ stream: RecordingStream, count: Int) async throws {
        let native = try #require(life.motion.starts.last)
        let first = max(ProcessInfo.processInfo.systemUptime, (sampleTimes[stream] ?? 0).nextUp)
        try await Task.sleep(for: .milliseconds(15))
        let times = (0..<count).map { first + Double($0) * 0.000001 }
        sampleTimes[stream] = times.last
        if stream == .accelerometer { native.acceleration(times.map { VMWatchAcceleration.at($0) }, nil) }
        else { native.motion(times.map { VMWatchDeviceMotion.at($0) }, nil) }
    }
    func close() async { await combined.close(); await life.finish() }
}

private nonisolated final class VMWatchRuntime: @unchecked Sendable {
    private let lock = NSLock(); private var shift = 0.0
    private var frozen: Double?
    private var samplesBeforeDelay = 0
    private var delay = 0.0
    func delayAfterReads(_ count: Int, by seconds: Double = 0.25) {
        lock.withLock { samplesBeforeDelay = count; delay = seconds }
    }
    var now: Double {
        lock.withLock {
            let sample = (frozen ?? ProcessInfo.processInfo.systemUptime) + shift
            if samplesBeforeDelay > 0 {
                samplesBeforeDelay -= 1
                if samplesBeforeDelay == 0 { shift += delay }
            }
            return sample
        }
    }
    func freeze() { lock.withLock { frozen = ProcessInfo.processInfo.systemUptime } }
    func advance(_ seconds: Double) { lock.withLock { shift += seconds } }
}
private nonisolated final class VMWatchPeer: @unchecked Sendable {
    private let lock = NSLock(); private var online = true
    private var controls: [VideoMotionControlEnvelope] = []
    private var heldKind: String?
    private var heldReplies: [@Sendable () -> Void] = []
    private var deliveredMotion = false
    var motionReplyDelivered: Bool { lock.withLock { deliveredMotion } }
    private var heldSince: Double?
    var pendingAgeMs: Int { lock.withLock { heldSince.map { Int((ProcessInfo.processInfo.systemUptime - $0) * 1_000) } ?? -1 } }
    var pendingReplyCount: Int { lock.withLock { heldReplies.count } }
    func holdReplies(for kind: String) { lock.withLock { heldKind = kind } }
    func releaseReplies() {
        let pending = lock.withLock { let result = heldReplies; heldReplies = []; heldKind = nil; return result }
        pending.forEach { $0() }
    }
    var reachable: Bool { get { lock.withLock { online } } set { lock.withLock { online = newValue } } }
    var starts: Int { lock.withLock { controls.filter { if case .start = $0.message { true } else { false } }.count } }
    var motionReady: [VideoMotionMotionReady] { lock.withLock { controls.compactMap { if case .motionReady(let value) = $0.message { value } else { nil } } } }
    var adapter: VideoMotionTransportAdapter { .init(reachable: { [self] in reachable }, request: { [self] bytes, reply in
        do {
            let request = try VideoMotionTransportRequest.decode(bytes), control = try #require(request.control)
            lock.withLock { controls.append(control) }
            let phase: VideoMotionPhase
            switch control.message { case .start: phase = .starting; case .motionReady: phase = .capturing; case .stop, .cancel, .finalized: phase = .terminal; default: phase = .armed }
            let receipt = VideoMotionControlReceipt(operationID: control.operationID,
                messageDigest: RecordingChunkCodec.digest(try control.encoded()), phase: phase,
                acceptedAt: ProcessInfo.processInfo.systemUptime - 0.2)
            let bytes = try VideoMotionTransportReply(request: request, sender: .phone, receipt: receipt).encoded()
            let finish: @Sendable () -> Void = { reply(.success(bytes)) }
            let kind: String
            switch control.message { case .start: kind = "start"; case .motionReady: kind = "motionReady";
                case .stop: kind = "stop"; case .heartbeat: kind = "heartbeat"; default: kind = "other" }
            let held = lock.withLock {
                guard heldKind == kind else { return false }
                heldSince = ProcessInfo.processInfo.systemUptime
                heldReplies.append(finish); return true
            }
            if !held {
                finish()
                // Mark delivery after the real transport callback, never on receipt of the request.
                if kind == "motionReady" { lock.withLock { deliveredMotion = true } }
            }
        } catch { reply(.failure(.invalidMessage)) }
    }) }
}
private actor VMWatchBarrier {
    private var entered = false, released = false
    private var entrants: [CheckedContinuation<Void, Never>] = [], releases: [CheckedContinuation<Void, Never>] = []
    func hold() async { entered = true; let a = entrants; entrants = []; a.forEach { $0.resume() }; if !released { await withCheckedContinuation { releases.append($0) } } }
    func waitUntilEntered() async { if !entered { await withCheckedContinuation { entrants.append($0) } } }
    func release() { released = true; let a = releases; releases = []; a.forEach { $0.resume() } }
}
private nonisolated final class VMWatchAcceleration: CMAccelerometerData, @unchecked Sendable {
    private var time = 0.0
    static func at(_ time: Double) -> VMWatchAcceleration { let value = VMWatchAcceleration(); value.time = time; return value }
    override var timestamp: TimeInterval { time }
    override var acceleration: CMAcceleration { .init(x: 0.1, y: 0.2, z: 0.3) }
}
private nonisolated final class VMWatchAttitude: CMAttitude, @unchecked Sendable {
    override var quaternion: CMQuaternion { .init(x: 0, y: 0, z: 0, w: 1) }
}
private nonisolated final class VMWatchDeviceMotion: CMDeviceMotion, @unchecked Sendable {
    private var time = 0.0
    static func at(_ time: Double) -> VMWatchDeviceMotion { let value = VMWatchDeviceMotion(); value.time = time; return value }
    override var timestamp: TimeInterval { time }
    override var attitude: CMAttitude { VMWatchAttitude() }
    override var rotationRate: CMRotationRate { .init(x: 0.2, y: 0.3, z: 0.4) }
    override var gravity: CMAcceleration { .init(x: 0, y: 0, z: -1) }
    override var userAcceleration: CMAcceleration { .init(x: 0.1, y: 0.2, z: 0.3) }
}

// Step 2 native-drain contract. The existing recorder owns the native closure;
// the combined worker owns a separate global VideoMotionStore lease.
extension WatchVideoMotionCoordinatorTests {
    @Test func deletionDrainWaitsForExistingRecorderClosureAcknowledgment() async throws {
        let hold = VMWatchBarrier()
        let f = try await VMWatchFixture(beforeWriterDrain: { await hold.hold() })
        var draining: Task<Void, any Error>?, drainFinished = false
        do {
            _ = try await f.startNative()
            try await f.emit(.accelerometer, count: 4_096); try await f.emit(.deviceMotion, count: 4_096)
            try await f.life.wait { (f.life.model.snapshot?.chunks ?? 0) >= 2 }
            draining = Task {
                defer { drainFinished = true }
                try await f.combined.drainForDeletion(practiceID: f.preparation.practiceID)
            }
            try #require(await f.waitForDrainState { await hold.hasEnteredForDeletion() })
            #expect(!f.life.motion.running && !drainFinished)
            // Existing API counterexample: raw finalization alone can succeed while
            // the recorder's real closure acknowledgment is deliberately still held.
            let rawFinalization = try await f.life.model.videoMotionFinalization(f.scope)
            #expect(rawFinalization != nil && !drainFinished)
            f.life.model.checkWriterShutdownDeadlineForTesting()
            #expect(!drainFinished && !f.life.model.canBeginNextSet)
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()); store.close() }
            await hold.release()
            try #require(await f.waitForDrainState { drainFinished })
            try await draining?.value
            #expect(f.link.onVideoMotionRequest != nil && !f.life.motion.running)
            let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent())
            #expect(try store.read(f.scope.binding).binding == f.scope.binding)
            store.close()
            try await f.combined.drainForDeletion(practiceID: f.preparation.practiceID)
        } catch {
            await hold.release(); f.peer.releaseReplies(); _ = await draining?.result
            await f.close(); throw error
        }
        await hold.release(); _ = await draining?.result; await f.close()
    }

    @Test func deletionDrainReleasesWatchLeaseWithoutRetiringWorkerOrHandler() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.arm(); await f.combined.stop()
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()); store.close() }
            try await f.combined.drainForDeletion(practiceID: f.preparation.practiceID)
            let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent())
            let original = try store.read(f.scope.binding)
            #expect(original.binding == f.scope.binding)
            store.close()
            try await f.combined.drainForDeletion(practiceID: f.preparation.practiceID)
            let replacement = try await f.discoverReplacementThroughHandler()
            #expect(f.combined.scope == replacement && f.combined.phase == .armed)
            #expect(f.life.motion.starts.isEmpty && f.link.onVideoMotionRequest != nil)
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()); store.close() }
            try await f.combined.drainForDeletion(practiceID: replacement.binding.practiceID)
            let reopened = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent())
            #expect(try reopened.read(f.scope.binding) == original)
            #expect(try reopened.read(replacement.binding).binding == replacement.binding)
            reopened.close()
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func deletionDrainPreservesUnrelatedWatchPractice() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.startNative()
            let stops = f.life.motion.stopCount, starts = f.life.motion.starts.count
            let phoneStart = f.combined.phoneStart, phase = f.combined.phase
            await #expect(throws: VideoMotionError.busy) { try await f.combined.drainForDeletion(practiceID: UUID()) }
            #expect(f.life.motion.running && f.life.motion.stopCount == stops && f.life.motion.starts.count == starts)
            #expect(f.combined.scope == f.scope && f.combined.phoneStart == phoneStart && f.combined.phase == phase)
            #expect(f.link.onVideoMotionRequest != nil)
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()); store.close() }
        } catch { await f.close(); throw error }
        await f.close()
    }

    @Test func failedNativeClosureLeavesWatchDeletionPendingAndLeaseOwned() async throws {
        let f = try await VMWatchFixture()
        do {
            _ = try await f.startNative()
            f.life.motion.clearFlagsOnStop = false
            await #expect(throws: OwnerCaptureFailure.resourcesOpen) {
                try await f.combined.drainForDeletion(practiceID: f.preparation.practiceID)
            }
            #expect(f.life.motion.running && !f.life.model.canBeginNextSet)
            #expect(f.combined.scope == f.scope && f.link.onVideoMotionRequest != nil)
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()); store.close() }
        } catch {
            f.life.motion.clearFlagsOnStop = true; await f.close(); throw error
        }
        f.life.motion.clearFlagsOnStop = true; await f.close()
    }

    @Test func deletionDrainAndReplacementRejectHeldOldWatchStartReply() async throws {
        let f = try await VMWatchFixture()
        var starting: Task<Void, any Error>?, startFinished = false
        do {
            _ = try await f.arm(); try await f.sendMapping(); try await f.beginPracticeAndCheck()
            f.peer.holdReplies(for: "start")
            starting = Task { defer { startFinished = true }; try await f.combined.start() }
            try await f.life.wait { f.peer.pendingReplyCount == 1 }
            try await f.combined.drainForDeletion(practiceID: f.preparation.practiceID)
            #expect(!startFinished && f.peer.pendingReplyCount == 1 && f.life.motion.starts.isEmpty)
            let store = try VideoMotionStore(base: f.paths.rawRoot.deletingLastPathComponent().deletingLastPathComponent()); store.close()
            let replacement = try await f.discoverReplacementThroughHandler()
            #expect(!startFinished && f.peer.pendingReplyCount == 1)
            f.peer.releaseReplies(); _ = await starting?.result
            #expect(f.combined.scope == replacement && f.combined.phase == .armed)
            #expect(f.combined.phoneStart == nil && !f.combined.canCountdown && !f.combined.didGo)
            #expect(f.life.motion.starts.isEmpty && f.link.onVideoMotionRequest != nil)
        } catch {
            f.peer.releaseReplies(); _ = await starting?.result; await f.close(); throw error
        }
        f.peer.releaseReplies(); _ = await starting?.result; await f.close()
    }
}

private extension VMWatchFixture {
    func waitForDrainState(_ condition: @MainActor () async -> Bool) async -> Bool {
        let clock = ContinuousClock(), deadline = ContinuousClock.now.advanced(by: .seconds(15))
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }
    func discoverReplacementThroughHandler(armGeneration: UUID = UUID()) async throws -> VideoMotionTransportScope {
        let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(), preparation: preparation,
            createdAtUnixSeconds: 1_800_000_001, appBuild: "native-drain-tests")
        let replacement = try VideoMotionTransportScope(binding: binding, armGeneration: armGeneration,
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch)
        let handler = try #require(link.onVideoMotionRequest)
        _ = try await handler(VideoMotionTransportRequest(scope: replacement, phoneSent: runtime.now - 0.2),
                              OwnerPreparationWork(timeout: 5))
        return replacement
    }
}

private extension VMWatchBarrier {
    func hasEnteredForDeletion() -> Bool { entered }
}

private extension VMWatchFixture {
    var motionObservation: String {
        let snap = life.model.snapshot, now = ProcessInfo.processInfo.systemUptime
        func age(_ time: Double?) -> Int { time.map { Int((now - $0) * 1_000) } ?? -1 }
        let fault = snap?.detail?.contains("no fresh data") == true ? "silence" :
            (snap?.detail == nil ? "none" : "other")
        return "state=\(life.model.state.rawValue) phase=\(combined.phase?.rawValue ?? "none") " +
            "running=\(life.motion.running) fault=\(fault) chunks=\(snap?.chunks ?? -1) " +
            "accel=\(snap?.accelerometerCount ?? 0) ageMs=\(age(snap?.lastAccelerometerTimestamp)) " +
            "motion=\(snap?.deviceMotionCount ?? 0) ageMs=\(age(snap?.lastDeviceMotionTimestamp)) " +
            "ready=\(peer.motionReady.count) held=\(peer.pendingReplyCount) heldMs=\(peer.pendingAgeMs) " +
            "peer=\(combined.peerStatus) countdown=\(combined.countdownRemaining ?? -1) " +
            "motionReply=\(peer.motionReplyDelivered) coordinatorError=\(combined.lastError != nil)"
    }

    /// Deliver real, past native timestamps at the fixture's advertised rates.
    /// Crossing two seconds flushes each stream independently. Keep the wrist
    /// active through durable control writes without changing any real deadline.
    func withDurableMotionFeed(checkIncomplete: Bool = false,
                               _ operation: @MainActor () async throws -> Void) async throws {
        let native = try #require(life.motion.starts.last)
        let accelerationRate = life.motion.accelerometerDataFrequency
        let motionRate = life.motion.deviceMotionDataFrequency
        try #require(accelerationRate == 800 && motionRate == 200)
        let origin = ProcessInfo.processInfo.systemUptime
        life.motion.emitPair(at: origin)
        try await life.wait { life.model.state == .recording }
        if checkIncomplete {
            try await combined.refresh()
            #expect(peer.motionReady.isEmpty && !combined.canCountdown)
            #expect(life.model.snapshot?.chunks == 0)
        }
        func acceleration(ending end: Double) {
            native.acceleration((0..<accelerationRate / 2).reversed().map {
                VMWatchAcceleration.at(end - Double($0) / Double(accelerationRate))
            }, nil)
        }
        func motion(ending end: Double) {
            native.motion((0..<motionRate / 2).reversed().map {
                VMWatchDeviceMotion.at(end - Double($0) / Double(motionRate))
            }, nil)
        }
        for step in 1...4 {
            let end = origin + Double(step) / 2
            let remaining = end - ProcessInfo.processInfo.systemUptime
            if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
            acceleration(ending: end)
            if step == 4 && checkIncomplete {
                try await life.wait { (self.life.model.snapshot?.chunks ?? 0) >= 1 }
                try await combined.refresh()
                #expect(peer.motionReady.isEmpty)
                #expect(life.model.snapshot?.chunks == 1)
            }
            motion(ending: end)
        }
        try await life.wait { (self.life.model.snapshot?.chunks ?? 0) >= 2 }
        try #require(life.model.snapshot?.accelerometerCount == 1 + 2 * accelerationRate &&
                     life.model.snapshot?.deviceMotionCount == 1 + 2 * motionRate, "\(motionObservation)")
        let feed = Task { @MainActor in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard !Task.isCancelled, self.life.motion.running else { return }
                let end = ProcessInfo.processInfo.systemUptime
                acceleration(ending: end); motion(ending: end)
            }
        }
        defer { feed.cancel() }
        do { try await operation() }
        catch {
            Issue.record("Durable motion operation failed. \(motionObservation)")
            throw error
        }
    }
}
