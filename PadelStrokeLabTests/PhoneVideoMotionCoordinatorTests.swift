import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation
import Testing
@testable import PadelCore
@testable import PadelStrokeLab

// Step 2 app entry: real setup authority, library wrapper, coordinator and native writer.
@Suite(.serialized) @MainActor struct WholePracticeActiveMixedPhoneDeletionTests {
    @Test func libraryDeletionWaitsForActiveMixedFinalizerAndCompletesOriginalCall() async throws {
        let clock = VMPhoneClock(), transport = VMPhoneTransport(clock: clock)
        let hold = VMPhoneHold(), hardware = VMPhoneHardware()
        hardware.verificationHold = hold
        let capture = PhoneVideoCapture(hardware: hardware, idleTimer: VMPhoneIdle(), uptime: { clock.now })
        let f = try SetupFixture(videoMotionClock: { clock.now }, videoMotionAdapter: transport.adapter)
        let paths = try RecordingPaths(base: f.phone)
        let library = RecordingLibraryModel(paths: paths, activateConnectivity: false, injectedConnectivity: f.connection,
            injectedVideoCapture: capture, videoMotionUptime: { clock.now }, automaticallyPollVideoMotion: false)
        var deleting: Task<Void, Never>?, deletionFinished = false
        do {
            let setup = try #require(library.practiceSetup), combined = try #require(library.videoMotion)
            await setup.load(); await setup.refreshWatch()
            setup.setConsent(ownerConfirmed: true, motion: true, heartRate: false)
            setup.updateChoices(.init(currentRacketArm: .right, usualHand: .right,
                intendedDrill: .otherUnclassified, captureMode: .videoMotionMixedReferenceV1))
            await setup.reviewAndPrepare()
            let accepted = try #require(setup.acceptedCurrent)
            await combined.setSceneActive(true); let scope = try await combined.arm()
            #expect(scope.binding.preparation == accepted)
            clock.set(2.5); try await combined.refresh(); clock.set(5); try await combined.refresh()
            try #require(combined.isReadyForWatch)
            let handler = try #require(f.connection.onVideoMotionRequest)
            clock.set(6)
            let start = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: .watch, sequence: 1, message: .start)
            _ = try await handler(VideoMotionTransportRequest(control: start), OwnerPreparationWork(timeout: 5))
            for frame in 0..<8 { try hardware.emit(frame: frame, track: .video); try hardware.emit(frame: frame, track: .audio) }
            let acquisitionDeadline = ContinuousClock.now.advanced(by: .seconds(30))
            while transport.phoneStarts.isEmpty && ContinuousClock.now < acquisitionDeadline {
                try await combined.refresh(); try await Task.sleep(for: .milliseconds(10))
            }
            try #require(!transport.phoneStarts.isEmpty)
            clock.set(6.5)
            let motionReady = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: .watch, sequence: 2, message: .motionReady(VideoMotionMotionReady(
                    captureGeneration: UUID(), clockDomainID: UUID(), firstTimestamp: 6.21, lastTimestamp: 6.24,
                    accelerationChunks: 1, deviceMotionChunks: 1, completedChunkCount: 2,
                    manifestDigest: String(repeating: "b", count: 64))))
            _ = try await handler(VideoMotionTransportRequest(control: motionReady), OwnerPreparationWork(timeout: 5))
            try #require(combined.phase == .capturing && capture.isCaptureRequested && hardware.starts == 1)
            let writer = try #require(hardware.writer)
            let sidecar = f.phone.appendingPathComponent(VideoMotionStore.directoryName)
                .appendingPathComponent(scope.binding.sessionID.uuidString.lowercased())
            let tombstone = paths.notesRoot.appendingPathComponent(".transactions")
                .appendingPathComponent(scope.binding.recordingID.uuidString + ".deleted.json")
            try #require(FileManager.default.fileExists(atPath: sidecar.path))
            #expect(try OwnerPracticeDeletion.status(base: f.phone, practiceID: accepted.practiceID) == nil)
            let originalDeletion = library.deletePractice(accepted.practiceID)
            deleting = originalDeletion
            Task { await originalDeletion.value; deletionFinished = true }
            let drainDeadline = ContinuousClock.now.advanced(by: .seconds(30))
            try #require(await vmPhoneAppWait(until: drainDeadline) { await hold.hasEntered() })
            let pending = await writer.snapshot()
            #expect(pending.pendingFinalizations == 1 && !deletionFinished)
            #expect(!capture.isCaptureRequested && hardware.sink == nil && hardware.stops > 0)
            #expect(try OwnerPracticeDeletion.status(base: f.phone, practiceID: accepted.practiceID) == nil)
            #expect(!FileManager.default.fileExists(atPath: tombstone.path))
            #expect(FileManager.default.fileExists(atPath: sidecar.path))
            await #expect(throws: (any Error).self) { _ = try await setup.videoMotionAdmission() }
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: f.phone); store.close() }
            await hold.release()
            try #require(await vmPhoneAppWait(until: drainDeadline) { deletionFinished })
            await deleting?.value // The original call must finish; there is no retry.
            let loaded = try OwnerPracticeDeletion.status(base: f.phone, practiceID: accepted.practiceID)
            let completed = try #require(loaded)
            #expect(completed.command.schemaVersion == 2 && completed.localComplete)
            #expect(completed.effectiveRecordingIDs.contains(scope.binding.recordingID))
            #expect(!FileManager.default.fileExists(atPath: sidecar.path))
            #expect(FileManager.default.fileExists(atPath: tombstone.path))
            let closed = await writer.snapshot()
            #expect(closed.pendingFinalizations == 0 && closed.manifest.state != .recording)
            #expect(!capture.isCaptureRequested && hardware.sink == nil && combined.phase == .terminal)
            #expect(library.videoMotion === combined && f.connection.onVideoMotionRequest != nil)
            let reopened = try VideoMotionStore(base: f.phone); reopened.close()
        } catch {
            await vmPhoneAppCleanup(f, library: library, hold: hold, transport: transport, deleting: deleting)
            throw error
        }
        await vmPhoneAppCleanup(f, library: library, hold: hold, transport: transport, deleting: deleting)
    }
}

@MainActor private func vmPhoneAppWait(until deadline: ContinuousClock.Instant,
                                     _ condition: @MainActor () async -> Bool) async -> Bool {
    while ContinuousClock.now < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

@MainActor private func vmPhoneAppCleanup(_ f: SetupFixture, library: RecordingLibraryModel, hold: VMPhoneHold,
                                        transport: VMPhoneTransport, deleting: Task<Void, Never>?) async {
    await hold.release(); transport.releaseReplies()
    var finished = false
    Task {
        await deleting?.value
        await library.videoMotion?.close(); await library.practiceSetup?.closeForTesting()
        f.remove(); finished = true
    }
    let complete = await vmPhoneAppWait(until: ContinuousClock.now.advanced(by: .seconds(30))) { finished }
    #expect(complete, "App deletion cleanup exceeded its watchdog; live fixture storage was retained")
}

// F1 draft only: copy to native target after D green and root contract approval.
// These tests use C's existing hardware seam, the real D writer/store and E transport.
// Proposed coordinator API is local to the ratified F1 three-production-file package.
@Suite(.serialized) @MainActor struct PhoneVideoMotionCoordinatorTests {
    @Test(arguments: ["video", "audio", "unavailable", "authority"])
    func cameraVisitIsPassiveAndDeniedPreviewNeverArms(reason: String) async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let visit = UUID(), coordinator = f.coordinator
        await coordinator.setSceneActive(true)
        try #require(coordinator.enterCamera(visit))
        #expect(f.hardware.authorizationChecks.isEmpty && f.hardware.writer == nil)
        switch reason {
        case "video": f.hardware.videoAuthorization = .denied
        case "audio": f.hardware.audioAuthorization = .denied
        case "unavailable": f.hardware.isAvailable = false
        default: f.acceptanceAvailable = false
        }
        await #expect(throws: (any Error).self) { try await coordinator.prepareCamera(visit) }
        await #expect(throws: (any Error).self) { _ = try await coordinator.armCamera(visit) }
        #expect(f.hardware.writerCreations == 0 && !f.capture.isPreviewReady && f.hardware.starts == 0)
        #expect(coordinator.cameraState == .idle)
        await coordinator.leaveCamera(visit)
        #expect(f.link.onVideoMotionRequest != nil)
        await coordinator.close()
    }

    @Test(arguments: ["permission", "preview", "writer"])
    func cameraExitInvalidatesUnfinishedWorkWithoutRetiringTheController(boundary: String) async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let visit = UUID(), gate = VMPhoneHold(), coordinator = f.coordinator
        await coordinator.setSceneActive(true)
        try #require(coordinator.enterCamera(visit))
        if boundary == "permission" { f.hardware.videoAuthorization = .notDetermined; f.hardware.permissionHold = gate }
        if boundary == "preview" { f.hardware.previewHold = gate }
        if boundary == "writer" { f.hardware.writerHold = gate }
        let attempt = Task {
            try await coordinator.prepareCamera(visit)
            return try await coordinator.armCamera(visit)
        }
        let held = await f.waitForState(until: .now.advanced(by: .seconds(10))) { await gate.hasEntered() }
        await coordinator.leaveCamera(visit)
        await gate.release()
        let result = await attempt.result
        #expect(held)
        if case .success = result { Issue.record("A cancelled camera visit armed a writer") }
        #expect(!f.capture.isCaptureRequested && !f.capture.isPreviewReady && coordinator.scope == nil)
        #expect(f.hardware.starts == 0 && f.link.onVideoMotionRequest != nil)
        let next = UUID()
        try #require(coordinator.enterCamera(next))
        try await coordinator.prepareCamera(next)
        await coordinator.leaveCamera(visit)
        #expect(coordinator.cameraState == .preview)
        await coordinator.setSceneActive(false)
        await coordinator.setSceneActive(true)
        #expect(coordinator.cameraState == .idle && !f.capture.isPreviewReady)
        await coordinator.leaveCamera(next)
        await coordinator.close()
    }

    @Test func cameraFirstSetWaitsForDurabilityThenAllowsAnExplicitNewSet() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let visit = UUID(), coordinator = f.coordinator
        await coordinator.setSceneActive(true)
        try #require(coordinator.enterCamera(visit))
        try await coordinator.prepareCamera(visit)
        #expect(coordinator.cameraState == .preview && f.hardware.starts == 0 && f.hardware.sink == nil)
        let first = try await coordinator.armCamera(visit)
        #expect(coordinator.cameraState == .synchronizing)
        f.clock.set(2.5); try await coordinator.refresh()
        f.clock.set(5); try await coordinator.refresh()
        _ = try await f.start(first)
        f.hardware.reportAcquisitionWithoutAppend()
        #expect(coordinator.cameraState == .starting && !coordinator.didGo)
        try await f.appendBoth()
        #expect(coordinator.cameraState == .waitingMotion)
        let ready = try f.motionReady(first)
        f.clock.set(6.5); _ = try await f.deliver(ready)
        #expect(coordinator.cameraState == .waitingTiming && coordinator.countdownRemaining == nil)
        // Local capture must stop promptly. Durable transitions and the last
        // clock exchange precede dispatch, so observe the actual Stop separately.
        f.transport.holdReplies(for: "stop")
        let stopDeadline = ContinuousClock.now.advanced(by: .seconds(30))
        let stopping = Task { await coordinator.stop() }
        await f.waitUntilStopped()
        #expect(!f.capture.isCaptureRequested && !f.capture.isAcquiring && f.hardware.sink == nil)
        #expect(coordinator.cameraState == .saving)
        var heldStopID: UUID?
        let waiting = await f.waitForState(until: stopDeadline) {
            let pending = f.transport.pendingRequests
            guard pending.count == 1, let request = pending.first, request.scope == first,
                  request.sender == .phone, request.control?.message == .stop else { return false }
            heldStopID = request.id
            return true
        }
        // Never suspend on the writer or touch the store while the reply is held.
        let missedHold = !waiting || coordinator.cameraState != .saving || f.capture.isCaptureRequested
        let atHold = missedHold ? f.firstSetStopStatus(waiting: waiting) : ""
        #expect(waiting && coordinator.cameraState == .saving && !f.capture.isCaptureRequested, "\(atHold)")
        let finalized = f.transport.sentControls.contains { if case .finalized = $0.message { true } else { false } }
        #expect(!finalized && coordinator.phase != .terminal && f.hardware.sink == nil)
        if let heldStopID {
            let exactRequest = f.transport.pendingRequests.map(\.id) == [heldStopID]
            #expect(exactRequest && f.transport.pendingReplyCount == 1)
            let released = f.transport.releaseReply(requestID: heldStopID)
            #expect(released)
        }
        // Even a missed or unexpected request must be drained before fixture teardown.
        f.transport.releaseReplies()
        await stopping.value
        let terminal = coordinator.cameraState
        let afterStop = terminal == .motionPending ? "" : f.firstSetStopStatus(waiting: waiting)
        #expect(coordinator.cameraState == .motionPending, "\(afterStop)")
        let repository = RecordingLibraryRepository(paths: try RecordingPaths(base: f.root))
        await coordinator.checkMotionReceipt(using: repository)
        let receiptFailed = coordinator.cameraState != .motionPending || f.hardware.writerCreations != 1
        let afterReceipt = receiptFailed ? f.firstSetStopStatus(waiting: waiting) : ""
        #expect(coordinator.cameraState == .motionPending && f.hardware.writerCreations == 1, "\(afterReceipt)")
        if missedHold || terminal != .motionPending || receiptFailed {
            await f.reportFirstSetFailure(first, terminal: terminal)
        }
        try await f.expectDurableStop(first)
        let writer = try #require(f.hardware.writer)
        let media = await writer.snapshot()
        #expect(media.acceptedVideoSamples == 8 && media.acceptedAudioSamples == 8 && media.droppedSamples == 0)
        f.clock.set(14)
        try await coordinator.prepareCamera(visit)
        let second = try await coordinator.armCamera(visit)
        #expect(second.binding.recordingID != first.binding.recordingID && second.armGeneration != first.armGeneration)
        #expect(f.hardware.starts == 1 && !coordinator.didGo && f.hardware.writerCreations == 2)
        await coordinator.leaveCamera(visit)
        #expect(!f.capture.isCaptureRequested && !f.capture.isPreviewReady && f.link.onVideoMotionRequest != nil)
        await coordinator.close()
    }

    @Test func twoCompleteCourtSetsRetainPlayableMediaAndVerifiedMotion() async throws {
        let f = try VMPhoneFixture(peerReplyTimeout: 60, bootstrapPhone: true)
        let visit = UUID(), coordinator = f.coordinator
        let setup = PracticeSetupModel(base: f.root, connectivity: f.link)
        do {
            let watch = try CourtMotionSource(f)
            await setup.load()
            try #require(setup.allowsOwnerAnalysis)
            let repository = RecordingLibraryRepository(paths: try RecordingPaths(base: f.root))
            await coordinator.setSceneActive(true)
            try #require(coordinator.enterCamera(visit))
            var sets: [CourtSet] = []
            for index in 0..<2 {
                let result = try await f.recordCourtSet(index, visit: visit, watch: watch, previous: sets.last)
                sets.append(result)
                await coordinator.checkMotionReceipt(using: repository)
                try #require(coordinator.cameraState == .motionPending)
            }
            try #require(f.hardware.starts == 2 && f.hardware.writerCreations == 2)
            let receipt = try watch.transfer(to: f.root)
            try #require(receipt.recordingIDs == sets.map { $0.scope.binding.recordingID })
            await coordinator.checkMotionReceipt(using: repository)
            try #require(coordinator.cameraState == .review)
            for (index, result) in sets.enumerated() {
                let matches = try await repository.matchesTransfer(result.scope, localVideoDigest: result.media.digest,
                    finalization: result.motion, permission: f.authorization())
                try #require(matches)
                let snapshot = try #require(try await repository.ownerPractice(result.scope.binding.recordingID))
                try #require(snapshot.receipt == receipt)
                try await f.verifyCourtSet(result, snapshot: snapshot, repository: repository,
                    setup: setup, stroke: index == 0 ? .forehand : .backhand)
            }
            await coordinator.leaveCamera(visit)
            await coordinator.close()
            await setup.closeForTesting()
            f.remove()
        } catch {
            // Preserve the isolated synthetic files on failure, including every partial tail.
            f.transport.releaseReplies()
            await coordinator.close()
            await setup.closeForTesting()
            if let scope = coordinator.scope {
                print(f.firstSetStopStatus(waiting: false))
                await f.reportFirstSetFailure(scope, terminal: coordinator.cameraState)
            }
            throw error
        }
    }

    @Test func armNeedsAcceptedMixedPreparationAndThreeSpanningProbes() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        f.acceptanceAvailable = false
        await f.coordinator.setSceneActive(true)
        await #expect(throws: (any Error).self) { try await f.coordinator.arm() }
        #expect(f.hardware.starts == 0 && f.hardware.writer == nil)
        f.acceptanceAvailable = true
        let scope = try await f.coordinator.arm()
        #expect(scope.binding.preparation == f.preparation && !f.coordinator.isReadyForWatch)
        #expect(f.transport.probes == 1 && f.hardware.starts == 0)
        f.clock.set(2.5); try await f.coordinator.refresh()
        #expect(!f.coordinator.isReadyForWatch)
        f.clock.set(5); try await f.coordinator.refresh()
        #expect(f.coordinator.isReadyForWatch && f.transport.probes == 3 && f.hardware.starts == 0)
        f.transport.reachable = false
        for time in [8.0, 10, 12, 14] {
            f.clock.set(time)
            try await f.coordinator.refresh()
        }
        f.clock.set(VideoMotionProtocol.armLeaseSeconds)
        #expect(!f.coordinator.isReadyForWatch)
        await #expect(throws: (any Error).self) { try await f.deliver(f.startCommand(scope)) }
        try await f.coordinator.refresh()
        #expect(f.coordinator.phase == .terminal && !f.capture.isCaptureRequested && f.hardware.starts == 0)
        await f.coordinator.stop()
        f.transport.reachable = true
        let replacement = try await f.coordinator.arm()
        #expect(replacement.armGeneration != scope.armGeneration && f.coordinator.phase == .armed)
        await #expect(throws: (any Error).self) {
            try await f.deliver(f.peerControl(scope, sequence: 1, message: .heartbeat))
        }
        #expect(f.coordinator.scope == replacement && f.hardware.starts == 0)
        await f.coordinator.close()
    }

    @Test func watchStartRetainedAfterArmExpiryCannotStartPhoneCapture() async throws {
        try await expectStartRejectedAfterWrite(arrival: VideoMotionProtocol.armLeaseSeconds - 0.001,
                                               afterWrite: VideoMotionProtocol.armLeaseSeconds + 0.001)
    }

    @Test func watchStartRetainedAfterStartupDeadlineCannotUseRenewedArm() async throws {
        let arrival = 7.0, heartbeat = 6.0, afterWrite = arrival + VideoMotionProtocol.startupDeadlineSeconds
        try #require(afterWrite < heartbeat + VideoMotionProtocol.armLeaseSeconds)
        try await expectStartRejectedAfterWrite(arrival: arrival, afterWrite: afterWrite, heartbeat: heartbeat)
    }

    private func expectStartRejectedAfterWrite(arrival: Double, afterWrite: Double, heartbeat: Double? = nil) async throws {
        let f = try VMPhoneFixture(), coordinator = f.coordinator
        defer { f.remove() }
        do {
            let scope = try await f.ready()
            if let heartbeat {
                f.clock.set(heartbeat)
                _ = try await f.deliver(f.peerControl(scope, sequence: 1, message: .heartbeat))
            }
            let command = try f.startCommand(scope, sequence: heartbeat == nil ? 1 : 2)
            f.clock.set(arrival)
            try #require(coordinator.isReadyForWatch)
            // Only advance on the authority check after the real storage commit.
            let work = OwnerPreparationWork(timeout: 5)
            f.onAuthorityCheck = { [clock = f.clock] in
                if work.didCommit { clock.set(afterWrite) }
            }
            await #expect(throws: VideoMotionError.retired) {
                try await coordinator.receive(VideoMotionTransportRequest(control: command), work: work)
            }
            f.onAuthorityCheck = nil
            try #require(work.didCommit && f.clock.now == afterWrite)
            #expect(f.hardware.starts == 0 && !f.capture.isCaptureRequested && f.hardware.sink == nil)
            #expect(coordinator.cameraState == .saving || coordinator.cameraState == .cancelled)
            await coordinator.stop() // Join the automatic cancellation without a poll.
            #expect(coordinator.cameraState == .cancelled && !coordinator.isReadyForWatch && coordinator.lastError == nil)
            #expect(!f.capture.isPreviewReady && f.transport.phoneStarts.isEmpty)
            let facts = try f.savedEvidence(scope).facts
            #expect(facts.contains {
                if case .control(let control, let receipt, .phone) = $0 {
                    control == command && receipt.acceptedAt == arrival && receipt.phase == .starting
                } else { false }
            })
            let replacement = try await coordinator.arm()
            #expect(replacement.armGeneration != scope.armGeneration && coordinator.phase == .armed)
            await #expect(throws: VideoMotionError.integrity) { try await f.deliver(command) }
            #expect(f.hardware.starts == 0 && coordinator.scope == replacement)
        } catch {
            await coordinator.close()
            throw error
        }
        await coordinator.close()
    }

    @Test func watchStopAfterLastArmedPhoneHeartbeatPublishesTerminalCutoffBeforeNextPoll() async throws {
        let f = try VMPhoneFixture(), coordinator = f.coordinator
        defer { f.remove() }
        do {
            let scope = try await f.ready()
            // Three mappings and two phone heartbeats have already been sent.
            // Keep both peers live up to operation 255, with no capture.
            for sequence in 1...125 {
                f.clock.set(6 + Double(sequence * 2))
                _ = try await f.deliver(f.peerControl(scope, sequence: sequence, message: .heartbeat))
                try await coordinator.refresh()
            }
            let before = try #require(f.transport.sentControls.last)
            try #require(before.sequence + 125 == 255 && coordinator.isReadyForWatch)
            f.clock.set(258)
            try await coordinator.refresh()
            let boundary = try #require(f.transport.sentControls.last)
            try #require(boundary.sequence + 125 == 256 && boundary.message == .heartbeat)
            try #require(coordinator.phase == .terminal && !coordinator.isReadyForWatch)

            // Watch immediately answers the expiring heartbeat with Stop.
            // No subsequent phone poll may rescue a failed cutoff publication.
            f.clock.set(258.1)
            let stop = try f.peerControl(scope, sequence: 126, message: .stop)
            let receipt = try #require(try await f.deliver(stop))
            try #require(receipt.phase == .terminal)
            try #require(coordinator.cameraState == .saving || coordinator.cameraState == .cancelled)
            await coordinator.stop() // Join the shutdown already scheduled by Watch Stop.
            #expect(coordinator.cameraState == .cancelled && coordinator.lastError == nil)
            #expect(f.hardware.starts == 0 && !f.capture.isPreviewReady && !f.capture.isCaptureRequested)
            let sent = f.transport.sentControls.filter { $0.message == .stop }
            try #require(sent.count == 1)
            let outbound = try #require(sent.first)
            let facts = try f.savedEvidence(scope).facts
            let incomingIndex = try #require(facts.firstIndex {
                if case .control(let control, let saved, .phone) = $0 { control == stop && saved == receipt }
                else { false }
            })
            let cutoffIndex = try #require(facts.firstIndex {
                if case .transition(let value) = $0 {
                    value.device == .phone && value.kind == .stop && value.phase == .terminal
                } else { false }
            })
            let outboundIndex = try #require(facts.firstIndex {
                if case .control(let control, let saved, .phone) = $0 { control == outbound && saved.phase == .terminal }
                else { false }
            })
            #expect(incomingIndex < cutoffIndex && cutoffIndex < outboundIndex)
            #expect(facts.contains { if case .control(let control, _, .watch) = $0 { control == outbound } else { false } })
            #expect(facts.contains {
                if case .transition(let value) = $0 { value.device == .phone && value.kind == .finalized }
                else { false }
            })
        } catch {
            await coordinator.close()
            throw error
        }
        await coordinator.close()
    }

    @Test func connectedLongArmPreservesCaptureAndStopTiming() async throws {
        let f = try VMPhoneFixture(bootstrapPhone: true), coordinator = f.coordinator
        defer { f.remove() }
        do {
            let watch = try CourtMotionSource(f)
            let scope = try await f.ready()
            var sequence = 0
            // Outlast every exchange slot at the normal maintenance cadence.
            // Both sides stay connected. Neither side has started capture yet.
            for time in stride(from: 10.0, through: 165.0, by: 5.0) {
                f.clock.set(time)
                sequence += 1
                _ = try await f.deliver(f.peerControl(scope, sequence: sequence, message: .heartbeat))
                try await coordinator.refresh()
                try #require(coordinator.cameraState == .ready && coordinator.isReadyForWatch)
            }
            let preStart = f.transport.probes
            #expect(preStart == 3)
            #expect(f.transport.sentControls.filter { $0.message == .heartbeat }.count >= sequence)
            try #require(f.hardware.starts == 0 && !f.capture.isCaptureRequested)

            let start = 166.0
            f.clock.set(start)
            _ = try await f.deliver(f.startCommand(scope, sequence: sequence + 1))
            let writer = try #require(f.hardware.writer)
            // Fixture frame zero is at phone runtime 6. Supply both tracks once
            // per frame through Stop, including the five-second segment boundary.
            let firstFrame = Int(start - 6) * 30, frameCount = 276
            for frame in 0..<frameCount {
                f.clock.set(start + Double(frame) / 30)
                try f.hardware.emit(frame: firstFrame + frame, track: .video)
                try f.hardware.emit(frame: firstFrame + frame, track: .audio)
                switch frame {
                case 7:
                    try await coordinator.refresh()
                    try #require(f.hardware.starts == 1 && coordinator.cameraState == .waitingMotion)
                    let phone = try #require(f.transport.phoneStarts.first)
                    try #require(phone.firstHostTime == start + 100)
                case 150:
                    // Watch acquisition at runtime 171 is outside the first
                    // phone probe. Wait for new evidence from both clocks.
                    let ready = try watch.begin(scope, offset: 161.5)
                    _ = try await f.deliver(f.peerControl(scope, sequence: sequence + 2, message: .motionReady(ready)))
                    try #require(coordinator.cameraState == .waitingTiming && !coordinator.canCountdown && !coordinator.didGo)
                case 165:
                    try await coordinator.refresh()
                    try #require(coordinator.canCountdown && coordinator.countdownRemaining == 3 && !coordinator.didGo)
                case 258:
                    try await coordinator.refresh()
                    try #require(coordinator.didGo && coordinator.cameraState == .recording)
                default: break
                }
                try await Task.sleep(for: .milliseconds(34))
            }
            let beforeStop = f.transport.probes
            try #require(beforeStop > preStart && beforeStop < VideoMotionClockMapping.maximumExchanges)

            f.clock.set(175.2)
            _ = try watch.finish(scope, offset: 161.5)
            await coordinator.stop()
            await coordinator.close()
            try await f.expectDurableStop(scope)
            let saved = await writer.snapshot()
            try #require(saved.acceptedVideoSamples == frameCount && saved.acceptedAudioSamples == frameCount)
            try #require(saved.droppedSamples == 0 && saved.manifest.segments.count == 2)
            let facts = try f.savedEvidence(scope).facts
            let exchanges = facts.compactMap { if case .clockExchange(let value) = $0 { value } else { nil } }
            try #require(exchanges.count == beforeStop + 1 && exchanges.count == f.transport.probes)
            #expect(exchanges[beforeStop - 1].phoneSent >= 171)
            #expect(exchanges.last?.phoneSent == 175.2)
            #expect(facts.contains { if case .transition(let value) = $0 { value.kind == .go } else { false } })
        } catch {
            await coordinator.close()
            if let scope = coordinator.scope {
                print(f.firstSetStopStatus(waiting: false))
                await f.reportFirstSetFailure(scope, terminal: coordinator.cameraState)
            }
            throw error
        }
    }

    @Test(arguments: [false, true])
    func unconfirmedArmTimingRetriesWithinBudgetOrCancelsBeforeCapture(repeatFailure: Bool) async throws {
        let f = try VMPhoneFixture(), coordinator = f.coordinator
        defer { f.remove() }
        do {
            await coordinator.setSceneActive(true)
            let scope = try await coordinator.arm()
            f.clock.set(2.5)
            try await coordinator.refresh()
            f.transport.rejectUsableMappings = true
            f.clock.set(5)
            try await coordinator.refresh()
            try #require(!coordinator.isReadyForWatch && f.transport.probes == 3)
            await #expect(throws: VideoMotionError.invalid("phone not armed")) {
                try await f.deliver(f.startCommand(scope))
            }
            try #require(f.hardware.starts == 0 && coordinator.phase == .armed)
            f.transport.rejectUsableMappings = repeatFailure
            f.clock.set(10)
            try await coordinator.refresh()
            if repeatFailure {
                try #require(coordinator.cameraState == .saving || coordinator.cameraState == .cancelled)
                await coordinator.stop()
                try #require(coordinator.cameraState == .cancelled && !f.capture.isPreviewReady)
                await #expect(throws: (any Error).self) { try await f.deliver(f.startCommand(scope)) }
            } else {
                try #require(coordinator.isReadyForWatch)
                // A live Watch maintains the lease independently of the mapping retry.
                _ = try await f.deliver(f.peerControl(scope, sequence: 1, message: .heartbeat))
                f.clock.set(15)
                try await coordinator.refresh()
                try #require(coordinator.isReadyForWatch && f.transport.probes == 4)
            }
            #expect(!f.capture.isCaptureRequested && f.hardware.starts == 0)
        } catch {
            await coordinator.close()
            throw error
        }
        await coordinator.close()
    }

    @Test func frameFirstPreviewCanArmWithoutStartingVideoOrAudio() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        await f.coordinator.setSceneActive(true)
        try await f.capture.preparePreview()
        let checksBeforeArm = f.hardware.authorizationChecks.count
        #expect(f.capture.isPreviewReady && f.hardware.writer == nil && f.hardware.starts == 0)
        let scope = try await f.coordinator.arm()
        #expect(scope.binding.preparation == f.preparation && f.capture.isPreviewReady)
        #expect(f.hardware.authorizationChecks.count >= checksBeforeArm + 2)
        #expect(!f.capture.isCaptureRequested && !f.capture.isAcquiring && f.hardware.starts == 0)
        #expect(f.hardware.sink == nil && f.transport.phoneStarts.isEmpty && f.hardware.writerCreations == 1)
        #expect(!f.coordinator.isReadyForWatch)
        f.clock.set(2.5); try await f.coordinator.refresh()
        f.clock.set(5); try await f.coordinator.refresh()
        #expect(f.coordinator.isReadyForWatch && f.hardware.starts == 0)
        await f.coordinator.close()
    }

    @Test(arguments: ["foreground", "camera", "microphone", "hardware", "authority"])
    func preparedPreviewCannotBypassFreshArmAdmission(reason: String) async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        await f.coordinator.setSceneActive(true)
        try await f.capture.preparePreview()
        switch reason {
        case "foreground": await f.coordinator.setSceneActive(false)
        case "camera": f.hardware.videoAuthorization = .denied
        case "microphone": f.hardware.audioAuthorization = .denied
        case "hardware": f.hardware.isAvailable = false
        default: f.permission.revoke()
        }
        await #expect(throws: (any Error).self) { try await f.coordinator.arm() }
        #expect(f.coordinator.scope == nil && !f.coordinator.isReadyForWatch)
        #expect(!f.capture.isCaptureRequested && f.hardware.starts == 0 && f.hardware.writerCreations == 0)
        #expect(f.hardware.sink == nil && f.transport.phoneStarts.isEmpty)
        await f.coordinator.close()
    }

    @Test func previewRevalidationCannotSurviveOwnerInvalidationAcrossAwait() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        await f.coordinator.setSceneActive(true)
        try await f.capture.preparePreview()
        let gate = VMPhoneHold(); f.hardware.previewHold = gate
        let arming = Task { try await f.coordinator.arm() }
        for _ in 0..<50 {
            if await gate.hasEntered() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        guard await gate.hasEntered() else {
            await gate.release(); _ = await arming.result
            Issue.record("Arm never reached native preview revalidation")
            await f.coordinator.close(); return
        }
        f.permission.revoke(); f.coordinator.ownerAuthorityChanged()
        await gate.release()
        if case .success = await arming.result { Issue.record("Preview revalidation accepted stale owner authority") }
        #expect(f.coordinator.scope == nil && !f.coordinator.isReadyForWatch)
        #expect(!f.capture.isCaptureRequested && !f.capture.isPreviewReady)
        #expect(f.hardware.starts == 0 && f.hardware.writerCreations == 0 && f.transport.phoneStarts.isEmpty)
        await f.coordinator.close()
    }

    @Test func navigationStopAllowsFreshPreviewAndArmButCloseRetiresCoordinator() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let first = try await f.ready()
        await f.coordinator.stop()
        await f.coordinator.setSceneActive(false)
        #expect(f.coordinator.phase == .terminal && !f.capture.isPreviewReady)
        await f.coordinator.setSceneActive(true)
        try await f.capture.preparePreview()
        f.clock.set(6)
        let second = try await f.coordinator.arm()
        #expect(second.binding.sessionID != first.binding.sessionID)
        #expect(second.armGeneration != first.armGeneration && f.hardware.writerCreations == 2)
        #expect(f.capture.isPreviewReady && !f.capture.isCaptureRequested && f.hardware.starts == 0)
        await f.coordinator.close()
        await f.coordinator.setSceneActive(true)
        await #expect(throws: (any Error).self) { try await f.capture.preparePreview() }
        await #expect(throws: (any Error).self) { try await f.coordinator.arm() }
        #expect(!f.capture.isPreviewReady && f.hardware.starts == 0 && f.hardware.writerCreations == 2)
    }

    @Test func onlyBothActuallyAppendedTracksCreateNativePhoneStart() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let scope = try await f.ready()
        _ = try await f.start(scope)
        // Acquisition callbacks may describe both streams before D appends anything.
        f.hardware.reportAcquisitionWithoutAppend()
        try await f.coordinator.refresh()
        #expect(f.transport.phoneStarts.isEmpty)
        try f.hardware.emit(frame: 0, track: .audio) // D may buffer; it is not native success.
        try await f.coordinator.refresh()
        #expect(f.transport.phoneStarts.isEmpty)
        try await f.appendBoth(firstAudioFrame: 1) // Audio frame zero was already submitted above.
        let fact = try #require(f.transport.phoneStarts.first)
        let writer = try #require(f.hardware.writer), snapshot = await writer.snapshot()
        #expect(snapshot.acceptedVideoSamples > 0 && snapshot.acceptedAudioSamples > 0)
        #expect(fact.firstHostTime == snapshot.firstAcceptedVideo?.hostTime.seconds)
        #expect(fact.firstHostTime >= 106) // Original host source time, not runtime midpoint.
        let bridge = try #require(fact.clockBridge)
        #expect(bridge.runtimeEpoch == scope.phoneEpoch && bridge.sourceClockDomainID == fact.clockDomainID)
        #expect(bridge.offsetRange.contains(-100))
        #expect(f.transport.phoneStarts.count == 1 && !f.coordinator.canCountdown)
        await f.coordinator.close()
    }

    @Test(arguments: ["expiredReply", "reconnectedBeforeReply", "stop"])
    func heartbeatCountdownRequiresThreeFreshSecondsAfterLoss(mode: String) async throws {
        let f = try VMPhoneFixture(bootstrapPhone: true), coordinator = f.coordinator
        defer { f.remove() }
        var held: Task<Void, any Error>?
        do {
            let watch = try CourtMotionSource(f)
            let scope = try await f.ready()
            _ = try await f.start(scope)
            try await f.appendBoth()
            f.clock.set(9.5)
            let motion = try watch.begin(scope, offset: 0)
            _ = try await f.deliver(f.peerControl(scope, sequence: 2, message: .motionReady(motion)))
            // Only the next clock probe covers both acquisitions. By then the peer is stale.
            f.clock.set(16)
            try await coordinator.refresh()
            try #require(!coordinator.canCountdown && coordinator.countdownRemaining == nil)
            f.clock.set(16.25)
            let first = try f.peerControl(scope, sequence: 3, message: .heartbeat)
            _ = try await f.deliver(first)
            try await coordinator.refresh()
            try #require(coordinator.canCountdown && coordinator.countdownRemaining == 3 && !coordinator.didGo)

            f.clock.set(18.5)
            f.transport.holdReplies(for: "heartbeat")
            let refresh = Task { try await coordinator.refresh() }
            held = refresh
            let waiting = await f.waitForPendingReply()
            try #require(waiting)
            f.clock.set(22.25) // Six seconds since first. Its old countdown must no longer authorize Go.
            let restored = try f.peerControl(scope, sequence: 4, message: .heartbeat)
            if mode == "reconnectedBeforeReply" { _ = try await f.deliver(restored) }
            if mode == "stop" { await coordinator.stop() }
            f.transport.releaseReplies()
            try await refresh.value
            #expect(!coordinator.didGo)
            if mode == "stop" {
                await #expect(throws: (any Error).self) { _ = try await f.deliver(restored) }
                #expect(coordinator.phase == .terminal && coordinator.countdownRemaining == nil)
            } else {
                if mode == "expiredReply" {
                    #expect(coordinator.peerStatus == .unknown && coordinator.countdownRemaining == nil)
                    let cancelled = OwnerPreparationWork(timeout: 5)
                    cancelled.stop(.cancelled)
                    await #expect(throws: OwnerTransportFailure.cancelled) {
                        _ = try await coordinator.receive(VideoMotionTransportRequest(control: restored), work: cancelled)
                    }
                    _ = try await f.deliver(first)
                    try await coordinator.refresh()
                    #expect(!coordinator.canCountdown && coordinator.countdownRemaining == nil)
                    _ = try await f.deliver(restored)
                }
                try await coordinator.refresh()
                try #require(coordinator.countdownRemaining == 3 && !coordinator.didGo)
                f.clock.set(25.24)
                try await coordinator.refresh()
                #expect(coordinator.countdownRemaining == 1 && !coordinator.didGo)
                f.clock.set(25.30)
                try await coordinator.refresh()
                try #require(coordinator.didGo && coordinator.countdownRemaining == nil)
                _ = try await f.deliver(f.peerControl(scope, sequence: 5, message: .heartbeat))
                try await coordinator.refresh()
                #expect(coordinator.didGo && coordinator.countdownRemaining == nil)
            }
            await coordinator.close()
            #expect(f.hardware.starts == 1 && f.transport.phoneStarts.count == 1)
            let facts = try f.savedEvidence(scope).facts
            let transitions = facts.compactMap { fact -> VideoMotionLocalTransition? in
                if case .transition(let value) = fact, value.device == .phone { return value }
                return nil
            }
            #expect(transitions.filter { $0.kind == .countdown }.count == 1)
            let go = transitions.filter { $0.kind == .go }
            #expect(go.count == (mode == "stop" ? 0 : 1))
            #expect(go.allSatisfy { $0.timestamp >= 25.25 })
        } catch {
            f.transport.releaseReplies(); _ = await held?.result
            await coordinator.close()
            throw error
        }
    }

    @Test func goWriteCrossingPeerTimeoutRequiresAnotherThreeSeconds() async throws {
        let f = try VMPhoneFixture(bootstrapPhone: true), coordinator = f.coordinator
        defer { f.remove() }
        do {
            let watch = try CourtMotionSource(f)
            let scope = try await f.ready()
            _ = try await f.start(scope)
            try await f.appendBoth()
            f.clock.set(9.5)
            let motion = try watch.begin(scope, offset: 0)
            _ = try await f.deliver(f.peerControl(scope, sequence: 2, message: .motionReady(motion)))
            f.clock.set(12.25)
            try await coordinator.refresh()
            try #require(coordinator.countdownRemaining == 3 && !coordinator.didGo)
            f.clock.set(14.5)
            try await coordinator.refresh()
            // No maintenance is due. Tick, probe check, heartbeat check and Go sample
            // all precede the write. The first sample after it is already stale.
            f.clock.set(15.375)
            f.clock.delayAfterReads(4)
            try await coordinator.refresh()
            try #require(f.clock.now == 15.625)
            #expect(!coordinator.didGo && coordinator.countdownRemaining == nil && coordinator.peerStatus == .unknown)
            _ = try await f.deliver(f.peerControl(scope, sequence: 3, message: .heartbeat))
            try await coordinator.refresh()
            try #require(coordinator.countdownRemaining == 3 && !coordinator.didGo)
            f.clock.set(18.5)
            try await coordinator.refresh()
            #expect(!coordinator.didGo && coordinator.countdownRemaining == 1)
            f.clock.set(18.75)
            try await coordinator.refresh()
            #expect(coordinator.didGo && coordinator.countdownRemaining == nil && f.hardware.starts == 1)
            await coordinator.close()
            let facts = try f.savedEvidence(scope).facts
            let cues = facts.compactMap { fact -> VideoMotionLocalTransition? in
                if case .transition(let value) = fact, value.device == .phone { return value }
                return nil
            }
            #expect(cues.filter { $0.kind == .countdown }.count == 1)
            #expect(cues.filter { $0.kind == .go }.map(\.timestamp) == [15.375])
        } catch { await coordinator.close(); throw error }
    }

    @Test func lostPeerAcceptanceNeverStopsConfirmedLocalVideoButWithdrawalDoes() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let scope = try await f.ready(); _ = try await f.start(scope); try await f.appendBoth()
        let starts = f.hardware.starts, stops = f.hardware.stops
        f.acceptanceAvailable = false; f.transport.reachable = false
        f.clock.set(20); try await f.coordinator.refresh()
        #expect(f.capture.isCaptureRequested && f.hardware.starts == starts && f.hardware.stops == stops)
        #expect(f.coordinator.peerStatus == .unknown && !f.coordinator.canCountdown)
        f.permission.revoke(); f.coordinator.ownerAuthorityChanged()
        await f.waitUntilStopped()
        #expect(!f.capture.isCaptureRequested && f.hardware.stops > 0)
        await f.coordinator.close()
    }

    @Test func heldWriterCreationCannotArmAfterAuthorityInvalidation() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let gate = VMPhoneHold(); f.hardware.writerHold = gate
        await f.coordinator.setSceneActive(true)
        let arm = Task { try await f.coordinator.arm() }
        await gate.waitUntilEntered()
        f.permission.revoke(); f.coordinator.ownerAuthorityChanged()
        await gate.release()
        if case .success = await arm.result { Issue.record("Stale arm survived owner invalidation") }
        #expect(!f.coordinator.isReadyForWatch && f.hardware.starts == 0 && f.transport.phoneStarts.isEmpty)
        await f.coordinator.close()
        let reopened = try VideoMotionStore(base: f.root); reopened.close()
    }

    @Test func heldCaptureStartCannotPublishAfterForegroundLoss() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let scope = try await f.ready(), gate = VMPhoneHold(); f.hardware.captureHold = gate
        let starting = Task { try await f.start(scope) }
        await gate.waitUntilEntered()
        await f.coordinator.setSceneActive(false)
        await gate.release()
        _ = await starting.result
        #expect(!f.capture.isCaptureRequested && f.transport.phoneStarts.isEmpty)
        let previous = f.hardware.starts
        await f.coordinator.setSceneActive(true); try await f.coordinator.refresh()
        #expect(f.hardware.starts == previous && !f.coordinator.isReadyForWatch)
        await f.coordinator.close()
    }

    @Test func duplicateAndForeignStartCannotCreateSecondWriterOrCapture() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let scope = try await f.ready(), command = try f.startCommand(scope)
        let first = try await f.deliver(command), second = try await f.deliver(command)
        #expect(first == second && f.hardware.starts == 1 && f.hardware.writerCreations == 1)
        let stale = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding, armGeneration: UUID(),
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch, sender: .watch, sequence: 2, message: .start)
        await #expect(throws: (any Error).self) { try await f.deliver(stale) }
        #expect(f.hardware.starts == 1 && f.hardware.writerCreations == 1)
        await f.coordinator.stop()
        await #expect(throws: (any Error).self) { try await f.deliver(f.startCommand(scope, sequence: 3)) }
        #expect(!f.capture.isCaptureRequested)
        await f.coordinator.close()
    }

    @Test func heldClockProbeCannotHideThePhoneCaptureCutoff() async throws {
        let f = try VMPhoneFixture()
        defer { f.remove() }
        let scope = try await f.ready()
        _ = try await f.start(scope)
        try await f.appendBoth()
        f.clock.set(137.5) // Start at 6, cutoff at 138.
        f.transport.holdReplies(for: "probe")
        let refresh = Task { try await f.coordinator.refresh() }
        guard await f.waitForPendingReply() else {
            f.transport.releaseReplies(); _ = await refresh.result; await f.coordinator.close(); return
        }
        f.clock.set(138.125)
        f.transport.releaseReplies()
        do { try await refresh.value }
        catch { await f.coordinator.close(); throw error }
        #expect(!f.capture.isCaptureRequested && f.hardware.stops > 0)
        #expect(!f.coordinator.didGo && f.hardware.starts == 1)
        await f.coordinator.close()
    }

    @Test func localStopDoesNotWaitForPeerAndDeadlineCannotBeExtendedByLinkLoss() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let scope = try await f.ready(); _ = try await f.start(scope); try await f.appendBoth()
        f.transport.reachable = false
        f.clock.set(137.1); try await f.coordinator.refresh() // Start was at runtime 6; 132s has not elapsed.
        #expect(f.capture.isCaptureRequested)
        f.clock.set(138.1); try await f.coordinator.refresh()
        #expect(!f.capture.isCaptureRequested && f.hardware.stops > 0)
        #expect(f.coordinator.peerStatus == .unknown)
        await f.coordinator.close()
    }

    @Test func fullFiniteRunKeepsEvidenceWithinByteFactAndRevisionBoundsAndRetainsStop() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let scope = try await f.ready(); _ = try await f.start(scope); try await f.appendBoth()
        let elapsedStart = Date()
        for (index, time) in stride(from: 8.0, through: 136.0, by: 2.0).enumerated() {
            f.clock.set(time)
            let heartbeat = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: .watch, sequence: index + 2, message: .heartbeat)
            _ = try await f.deliver(heartbeat); try await f.coordinator.refresh()
            #expect(f.capture.isCaptureRequested)
            if [0, 16, 32, 48, 64].contains(index) { print("F1 finite traffic iteration \(index): \(Date().timeIntervalSince(elapsedStart)) seconds") }
        }
        print("F1 finite traffic stop begins: \(Date().timeIntervalSince(elapsedStart)) seconds")
        f.clock.set(138); await f.coordinator.stop(); await f.coordinator.close()
        print("F1 finite traffic stop complete: \(Date().timeIntervalSince(elapsedStart)) seconds")
        let store = try VideoMotionStore(base: f.root); defer { store.close() }
        let saved = try store.readRetained(scope.binding, current: f.authorization().current)
        let evidence = try #require(saved.evidence)
        let evidenceBytes = try evidence.encoded(), sessionBytes = try saved.encoded()
        #expect(evidence.facts.count <= VideoMotionEvidence.maximumFacts)
        #expect(evidenceBytes.count <= VideoMotionEvidence.maximumBytes && sessionBytes.count <= VideoMotionSession.maximumBytes)
        #expect(saved.revision <= VideoMotionSession.maximumRevisions && f.transport.probes <= 32)
        #expect(evidence.facts.contains { if case .control(let control, _, _) = $0, case .stop = control.message { true } else { false } })
        #expect(evidence.facts.contains { if case .control(let control, _, _) = $0, case .finalized = control.message { true } else { false } })
    }

    @Test func preparationChoicesAreLockedForCombinedScopeAndUnlockAfterClose() async throws {
        let f = try VMPhoneFixture(); defer { f.remove() }
        let setup = PracticeSetupModel(base: f.root.appendingPathComponent("setup"), connectivity: nil)
        f.coordinator.onPreparationLockChanged = { setup.setVideoMotionPreparationLocked($0) }
        _ = try await f.ready()
        let original = setup.choices
        setup.updateChoices(.init(currentRacketArm: .left, usualHand: .left, intendedDrill: .backhandGroundstroke))
        #expect(setup.choices == original)
        await f.coordinator.close()
        #expect(!setup.videoMotionPreparationLocked)
        await setup.closeForTesting()
    }
}

@MainActor private final class VMPhoneFixture {
    let root: URL, authority: OwnerPracticeIdentity, preparation: OwnerPreparation, watchRuntime = UUID()
    let peerReplyTimeout: TimeInterval
    let permission = VMPhonePermission(), clock = VMPhoneClock(), hardware = VMPhoneHardware()
    let transport: VMPhoneTransport
    let capture: PhoneVideoCapture
    let link: RecordingConnectivity
    var acceptanceAvailable = true
    var onAuthorityCheck: (@Sendable () -> Void)?
    lazy var coordinator = PhoneVideoMotionCoordinator(base: root, capture: capture, connectivity: link,
        admission: { [unowned self] in
            guard acceptanceAvailable, permission.allowed else { throw OwnerPracticeError.staleAuthority }
            return PhoneVideoMotionAdmission(preparation: preparation, watchRuntimeEpoch: watchRuntime,
                authority: authorization())
        }, currentAuthority: { [unowned self] _ in authorization() },
        uptime: { [clock] in clock.now }, automaticallyPoll: false, peerReplyTimeout: peerReplyTimeout)
    init(peerReplyTimeout: TimeInterval = 5, bootstrapPhone: Bool = false) throws {
        self.peerReplyTimeout = peerReplyTimeout
        let temporary = FileManager.default.temporaryDirectory
        root = (bootstrapPhone ? temporary.resolvingSymlinksInPath() : temporary)
            .appendingPathComponent("vm-phone-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let phoneEpoch: UUID
        if bootstrapPhone {
            phoneEpoch = try OwnerPhoneBootstrap(base: root).withStores { setup, _ in
                try setup.checkedSnapshot().localInstallationEpoch
            }
        } else {
            phoneEpoch = UUID()
        }
        authority = try .enrolled(ownerID: UUID(), phoneInstallationEpoch: phoneEpoch, watchInstallationEpoch: UUID(),
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: false,
            decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
        let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch,
            preparationID: UUID(), revision: 1, preferences: .init(currentRacketArm: .right, usualHand: .right,
                intendedDrill: .otherUnclassified, captureMode: .videoMotionMixedReferenceV1))
        preparation = try OwnerPreparation(authority: authority, practiceID: UUID(), draft: draft)
        transport = VMPhoneTransport(clock: clock)
        link = RecordingConnectivity(paths: try RecordingPaths(base: root),
            backgroundStateProvider: { .init(activated: true, hasContentPending: false) }, backgroundTimeout: 5,
            videoMotionDevice: .phone, videoMotionClock: { [clock] in clock.now }, videoMotionAdapter: transport.adapter)
        capture = PhoneVideoCapture(hardware: hardware, idleTimer: VMPhoneIdle(), uptime: { [clock] in clock.now })
    }
    func authorization() -> PhoneVideoMotionAuthority {
        let token = permission.token, permission = self.permission
        let current = OwnerChannelSnapshot(storeInstanceID: UUID(), authority: authority, acknowledged: nil, latest: nil,
            retainedTransitionCount: 0, journalByteCount: 0, pending: nil, phonePractice: nil, unqueuedRestriction: .none,
            admissionBlocked: !permission.allowed, motionAccessBlocked: !permission.allowed, heartRateAccessBlocked: false)
        return PhoneVideoMotionAuthority(current: current, isCurrent: { [onAuthorityCheck] in
            onAuthorityCheck?()
            return permission.matches(token)
        })
    }
    func ready() async throws -> VideoMotionTransportScope {
        await coordinator.setSceneActive(true); let scope = try await coordinator.arm()
        clock.set(2.5); try await coordinator.refresh(); clock.set(5); try await coordinator.refresh()
        #expect(coordinator.isReadyForWatch); return scope
    }
    func startCommand(_ scope: VideoMotionTransportScope, sequence: Int = 1) throws -> VideoMotionControlEnvelope {
        try .init(operationID: UUID(), binding: scope.binding, armGeneration: scope.armGeneration,
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch, sender: .watch, sequence: sequence, message: .start)
    }
    func start(_ scope: VideoMotionTransportScope) async throws -> VideoMotionControlReceipt? {
        clock.set(6); return try await deliver(startCommand(scope))
    }
    func deliver(_ command: VideoMotionControlEnvelope) async throws -> VideoMotionControlReceipt? {
        try await coordinator.receive(VideoMotionTransportRequest(control: command), work: OwnerPreparationWork(timeout: 5))
    }
    func appendBoth(firstAudioFrame: Int = 0) async throws {
        for frame in 0..<8 {
            try hardware.emit(frame: frame, track: .video)
            if frame >= firstAudioFrame { try hardware.emit(frame: frame, track: .audio) }
        }
        for _ in 0..<25 {
            try await coordinator.refresh()
            if !transport.phoneStarts.isEmpty { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Writer never supplied both appended tracks")
    }
    func waitUntilStopped() async {
        for _ in 0..<100 {
            if !capture.isCaptureRequested { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Local stop did not complete")
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
}

private struct CourtSet {
    let scope: VideoMotionTransportScope
    let motion: VideoMotionFinalization
    let media: VideoMotionMediaManifest
    let sessionDigest: String
}

private extension VMPhoneFixture {
    func recordCourtSet(_ index: Int, visit: UUID, watch: CourtMotionSource, previous: CourtSet?) async throws -> CourtSet {
        let offset = Double(index * 15)
        clock.set(offset)
        try await coordinator.prepareCamera(visit)
        try #require(coordinator.cameraState == .preview && hardware.sink == nil)
        let scope = try await coordinator.armCamera(visit)
        try #require(scope.binding.preparation == preparation && !coordinator.didGo)
        if let previous {
            try #require(scope.binding.recordingID != previous.scope.binding.recordingID)
            try #require(scope.binding.sessionID != previous.scope.binding.sessionID)
            try #require(scope.armGeneration != previous.scope.armGeneration)
        }
        for time in [2.5, 5.0] { clock.set(offset + time); try await coordinator.refresh() }
        try #require(coordinator.isReadyForWatch)
        if let previous {
            await #expect(throws: VideoMotionError.integrity) { _ = try await self.deliver(self.startCommand(previous.scope)) }
        }
        try #require(hardware.starts == index && !capture.isCaptureRequested)
        clock.set(offset + 9)
        _ = try await deliver(startCommand(scope))
        let writer = try #require(hardware.writer)
        // The existing synthetic source starts at host 106, corresponding to runtime 6.
        // Emit 4.6 s per set, including a fresh clock probe and three-second countdown.
        for frame in 0..<138 {
            clock.set(offset + 9 + Double(frame) / 30)
            let sourceFrame = 90 + index * 450 + frame
            try hardware.emit(frame: sourceFrame, track: .video)
            try hardware.emit(frame: sourceFrame, track: .audio)
            switch frame {
            case 3:
                try await coordinator.refresh()
                try #require(coordinator.cameraState == .waitingMotion && transport.phoneStarts.count == index + 1)
            case 12:
                let ready = try watch.begin(scope, offset: offset)
                _ = try await deliver(peerControl(scope, sequence: 2, message: .motionReady(ready)))
                try #require(coordinator.phase == .capturing && !coordinator.didGo)
            case 30:
                try await coordinator.refresh()
                try #require(coordinator.canCountdown && coordinator.countdownRemaining == 3)
            case 123:
                try await coordinator.refresh()
                try #require(coordinator.didGo && coordinator.cameraState == .recording)
            default: break
            }
            // One pass at nominal 30 fps. Never resubmit a dropped sample.
            try await Task.sleep(for: .milliseconds(34))
        }
        clock.set(offset + 13.6)
        let motion = try watch.finish(scope, offset: offset)
        transport.holdReplies(for: "stop")
        let stopping = Task { await coordinator.stop() }
        do {
            await waitUntilStopped()
            try #require(!capture.isCaptureRequested && hardware.sink == nil && coordinator.cameraState == .saving)
            let held = await waitForState(until: .now.advanced(by: .seconds(30))) {
                self.transport.pendingRequests.contains { $0.scope == scope && $0.control?.message == .stop }
            }
            try #require(held)
            _ = try await deliver(peerControl(scope, sequence: 3, message: .finalized(motion)))
        } catch {
            transport.releaseReplies()
            await stopping.value
            throw error
        }
        transport.releaseReplies()
        await stopping.value
        let saved = await writer.snapshot()
        try #require(coordinator.cameraState == .motionPending && coordinator.lastError == nil)
        try #require(saved.acceptedVideoSamples == 138 && saved.acceptedAudioSamples == 138 && saved.droppedSamples == 0)
        try #require(saved.manifest.state == .complete && saved.manifest.segments.count == 1)
        try await expectDurableStop(scope)
        return CourtSet(scope: scope, motion: motion, media: saved.manifest, sessionDigest: try savedSession(scope).digest)
    }

    func verifyCourtSet(_ set: CourtSet, snapshot: OwnerPracticeBundleSnapshot, repository: RecordingLibraryRepository,
                        setup: PracticeSetupModel, stroke: VideoMotionStroke) async throws {
        let binding = set.scope.binding, current = authorization().current
        let raw = try RecordingStore.inspect(root: snapshot.rawRoot, recordingID: binding.recordingID)
        try #require(raw.issues.isEmpty && raw.verifiedManifestDigest == set.motion.manifestDigest)
        for stream in RecordingStream.allCases {
            let count = raw.chunks.filter { $0.stream == stream }.reduce(0) { $0 + $1.sampleCount }
            try #require(count == 222)
        }
        let segment = try #require(set.media.segments.first)
        let url: URL
        do {
            let store = try VideoMotionStore(base: root); defer { store.close() }
            let session = try store.readRetained(binding, current: current)
            let media = try store.readMedia(binding, current: current)
            try #require(try session.digest == set.sessionDigest)
            try #require(try media.digest == set.media.digest)
            url = try store.mediaDirectoryURL(binding).appendingPathComponent(segment.fileName)
        }
        let bytes = try Data(contentsOf: url)
        try #require(bytes.count == segment.byteCount && RecordingChunkCodec.digest(bytes) == segment.sha256)
        let asset = AVURLAsset(url: url)
        let playable = try await asset.load(.isPlayable)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        try #require(playable && video.count == 1 && audio.count == 1)
        let prepared = try VideoMotionArchive.prepare(base: root, binding: binding, raw: snapshot,
            includeMedia: true, allowPartial: false, current: { current })
        let lease = try VideoMotionArchive.acquirePublication(prepared, base: root, current: { current })
        let copy = root.appendingPathComponent("export-" + UUID().uuidString + ".pslvideo")
        try FileManager.default.copyItem(at: lease.url, to: copy)
        try lease.close()
        try #require(!FileManager.default.fileExists(atPath: prepared.url.path))
        let report = try VideoMotionArchive.inspect(copy)
        try #require(report.binding == binding && !report.isPartial && !report.mediaOmitted && !report.rawOmitted)
        try #require(report.unverifiedMedia.isEmpty && !report.includesHeartRate)
        try #require(report.entries.contains { $0.name == "media/" + segment.fileName && $0.sha256 == segment.sha256 })
        let rawURL = snapshot.directoryURL.appendingPathComponent("components")
            .appendingPathComponent(OwnerPracticeBundle.rawName(binding.recordingID))
        let rawDigest = RecordingChunkCodec.digest(try Data(contentsOf: rawURL))
        try #require(report.entries.contains { $0.name == "raw.pslrecording" && $0.sha256 == rawDigest })

        let review = VideoMotionReviewModel()
        await review.open(recordingID: binding.recordingID, snapshot: snapshot, repository: repository, setup: setup)
        let saved: VideoMotionSession
        do {
            let content = try #require(review.content)
            try #require(try content.session.digest == set.sessionDigest)
            // The paced test source lost no frames. Pick its middle interior frame
            // using the retained PTS span, then require actual Watch sample support.
            let track = try #require(segment.receipt.video)
            try #require(track.sampleBuffers > 2)
            let last = track.sampleBuffers - 1
            let seconds = (track.last.pts.seconds - track.first.pts.seconds) * Double(last / 2) / Double(last)
            try #require(seconds > 0 && seconds < content.replay.durationSeconds)
            let match = try #require(content.match(at: seconds), "No supported interior motion alignment")
            try #require(match.clockDomainID == raw.metadata?.clock.domainID && match.mappingRevisionID == content.replay.mappingID)
            try #require(content.chart.points.contains { abs($0.timestamp - match.startTimestamp) <= match.uncertaintySeconds })
            let marked = await review.saveAttempt(at: seconds, stroke: stroke, contact: .unsure, evidence: .audioAndVideo)
            try #require(marked)
            let first = try #require(review.content?.session.latestAnnotations.first)
            let corrected = await review.saveAttempt(at: seconds, editing: first, stroke: stroke,
                contact: .clean, evidence: .audioAndVideo)
            try #require(corrected)
            saved = try #require(review.content?.session)
            try #require(saved.revision == content.session.revision + 2 && saved.annotations.count == 2)
            let second = try #require(saved.latestAnnotations.first)
            try #require(saved.annotations == [first, second] && saved.latestAnnotations == [second])
            try #require(first.contact == .unsure && second.contact == .clean && second.stroke == stroke)
            try #require(first.attemptID == second.attemptID && second.revision == 2)
            let firstDigest = try first.digest
            try #require(second.previousDigest == firstDigest)
            try #require(first.motionMatch == match && second.motionMatch == match)
            try #require(second.videoRange?.mediaID == set.media.generation && second.videoRange?.startSeconds == seconds)
        } catch {
            review.close(); await review.waitForCleanup()
            throw error
        }
        review.close(); await review.waitForCleanup()
        let permission = try await setup.reviewPermission(for: snapshot.scope), request = UUID()
        let (reopened, _) = try await repository.beginReview(id: request, recordingID: binding.recordingID,
            receipt: snapshot.receipt, permission: permission)
        await repository.endReview(id: request)
        try #require(reopened.session == saved && reopened.media == set.media)
        let updated = try VideoMotionArchive.prepare(base: root, binding: binding, raw: snapshot,
            includeMedia: true, allowPartial: false, current: permission.current)
        let revised = try VideoMotionArchive.inspect(updated.url)
        try VideoMotionArchive.discard(updated, base: root)
        try #require(!revised.isPartial && revised.binding == binding)
        try #require(revised.entries.filter { report.entries.contains($0) } == report.entries)
        let added = revised.entries.filter { !report.entries.contains($0) }
        let names = [saved.revision - 1, saved.revision].map { String(format: "session/revision-%06d.json", $0) }
        try #require(added.map(\.name) == names)
        let previousDigest = try #require(saved.previousDigest), latestDigest = try saved.digest
        try #require(added.map(\.sha256) == [previousDigest, latestDigest])
        let originalDigest = RecordingChunkCodec.digest(try Data(contentsOf: copy))
        try #require(originalDigest == prepared.sha256)
    }
}

/// Synthetic Watch side. Motion readiness is derived from two committed chunks,
/// then a later final manifest binds the transferred set to the phone recording.
@MainActor private final class CourtMotionSource {
    private let base: URL, paths: RecordingPaths, owner: PracticeSetupChannel
    private let consent = UUID(), header: OwnerTelemetryHeader
    private var telemetry: OwnerPracticeTelemetry
    private var active: RecordingStore?
    private let wall = 1_800_000_000.0

    init(_ fixture: VMPhoneFixture) throws {
        base = fixture.root.appendingPathComponent("synthetic-watch")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: false)
        paths = try RecordingPaths(base: base)
        owner = try PracticeSetupChannel(base: base, localInstallationEpoch: fixture.authority.watchInstallationEpoch,
            device: .watch, intent: .createNew)
        let enrollment = try OwnerAuthorityMutation.enrollment(fixture.authority)
        let transition = try owner.sequence(enrollment)
        let bootstrap = try OwnerPhoneBootstrap(base: fixture.root)
        let acknowledgment = try bootstrap.withStores { _, channel in
            try channel.request(enrollment)
            return try channel.mirror(transition)
        }
        try owner.acknowledge(acknowledgment)
        header = try OwnerTelemetryHeader(authority: fixture.authority, practiceID: fixture.preparation.practiceID,
            clock: .init(domainID: UUID(), monotonicAnchorSeconds: 200, wallAnchorUnixSeconds: wall),
            runtimeGeneration: fixture.watchRuntime, clockUncertaintySeconds: 0)
        telemetry = try OwnerPracticeTelemetry(header: header, authority: fixture.authority,
            initialConsentSegmentID: consent, initialQueryGeneration: nil)
    }

    private func append(_ raw: RecordingStore, sequence: Int, indices: Range<Int>) throws {
        let clock = raw.metadata.clock
        for stream in RecordingStream.allCases {
            let samples = indices.map { index in
                let rate = sin(Double(index) * 0.1)
                return RecordingSample(timestamp: clock.monotonicAnchorSeconds + Double(index) / 50,
                    values: stream == .accelerometer ? [rate, 0, -1] : [0, rate, 0, 0, 0, -1, rate, 0, 0, 0, 0, 0, 1])
            }
            try raw.append(.init(recordingID: raw.metadata.recordingID, clockDomainID: clock.domainID,
                stream: stream, sequence: sequence, samples: samples))
        }
    }

    func begin(_ scope: VideoMotionTransportScope, offset: Double) throws -> VideoMotionMotionReady {
        try #require(active == nil)
        let binding = scope.binding, authority = binding.preparation.authority
        let elapsed = offset + 9.35, start = 200 + elapsed
        let clock = try RecordingClock(domainID: UUID(), monotonicAnchorSeconds: start, wallAnchorUnixSeconds: wall + elapsed)
        let metadata = try RecordingMetadata(recordingID: binding.recordingID, clock: clock, appBuild: "court-test",
            protocolVersion: RecordingCaptureMode.videoMotionMixedReferenceV1.protocolVersion,
            deviceModel: "synthetic-watch", operatingSystem: "watchOS 27", handedness: .right, playingArm: .right,
            watchWrist: .right, watchOrientation: "Crown left", playingArmConfirmed: true,
            drill: RecordingDrill.otherUnclassified.rawValue, capabilityReport: "synthetic supported",
            streams: RecordingStream.allCases.map {
                try .init(stream: $0, supported: true, requestedRateHz: nil, knownSensorLimit: nil)
            })
        let context = try OwnerRecordingContext.bind(rawMetadataBytes: RecordingChunkCodec.encodeMetadata(metadata),
            authority: authority, practiceID: binding.practiceID, acceptedSetup: binding.preparation.draft,
            generations: .init(runtimeGeneration: scope.watchEpoch, preparationGeneration: scope.armGeneration))
        _ = try owner.publish(context, expectedRevision: authority.revision)
        let calibration = try OwnerSetClockCalibration(rawClock: clock, practiceClockDomainID: header.clock.domainID,
            runtimeGeneration: scope.watchEpoch, rawBeforeSeconds: start, rawAfterSeconds: start,
            practiceMonotonicSeconds: start, wallUnixSeconds: wall + elapsed)
        try telemetry.admitSet(context: context.context,
            mapping: SetClockMapping(context: context.context, header: header, calibration: calibration),
            consentSegmentID: consent, rawStartSeconds: start,
            at: .init(wallUnixSeconds: wall + elapsed, monotonicSeconds: start))
        let raw = try RecordingStore.create(root: paths.rawRoot, metadata: metadata)
        active = raw
        try append(raw, sequence: 0, indices: 0..<5)
        let report = try RecordingStore.inspect(root: paths.rawRoot, recordingID: binding.recordingID)
        try #require(report.issues.isEmpty && report.finalization == nil && report.chunks.count == 2)
        let bridge = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: clock.domainID,
            runtimeEpoch: scope.watchEpoch, source: .machAbsolute(ticks: 200_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 200, sourceAfterSeconds: 200, runtimeBeforeSeconds: 0, runtimeAfterSeconds: 0,
            roundingUncertaintySeconds: 1e-9)
        return try VideoMotionMotionReady(captureGeneration: UUID(), clockDomainID: clock.domainID,
            firstTimestamp: #require(report.chunks.map(\.firstTimestamp).min()),
            lastTimestamp: #require(report.chunks.map(\.lastTimestamp).max()),
            accelerationChunks: report.chunks.filter { $0.stream == .accelerometer }.count,
            deviceMotionChunks: report.chunks.filter { $0.stream == .deviceMotion }.count,
            completedChunkCount: report.chunks.count, manifestDigest: #require(report.verifiedManifestDigest), clockBridge: bridge)
    }

    func finish(_ scope: VideoMotionTransportScope, offset: Double) throws -> VideoMotionFinalization {
        let raw = try #require(active), id = scope.binding.recordingID
        try #require(raw.metadata.recordingID == id)
        try append(raw, sequence: 1, indices: 5..<222)
        let elapsed = offset + 13.8, stop = 200 + elapsed
        try raw.finalize(stopRequestTimestamp: stop, reason: .userStopped)
        try telemetry.stopSet(recordingID: id, rawStopSeconds: stop,
            at: .init(wallUnixSeconds: wall + elapsed, monotonicSeconds: stop))
        let notes = try SessionAnnotationsStore(root: paths.notesRoot)
        try notes.saveTimeline(.init(recordingID: id, clockDomainID: raw.metadata.clock.domainID,
            events: [try .init(kind: .start, timestamp: raw.metadata.clock.monotonicAnchorSeconds),
                     try .init(kind: .stopped, timestamp: stop)]))
        try notes.saveLabels([], recordingID: id)
        let report = try RecordingStore.inspect(root: paths.rawRoot, recordingID: id)
        try #require(report.issues.isEmpty && report.finalization?.reason == .userStopped)
        active = nil
        return try VideoMotionFinalization(manifestDigest: #require(report.verifiedManifestDigest), interrupted: false)
    }

    func transfer(to phone: URL) throws -> OwnerPracticeReceipt {
        try telemetry.finalize(status: .ended, at: .init(wallUnixSeconds: wall + 30, monotonicSeconds: 230),
            absenceReasons: [.noAccessibleHeartRateData])
        let retained = try OwnerTelemetryStore.create(base: base, telemetry: telemetry)
        retained.close()
        let bundle = base.appendingPathComponent("two-sets.pslpractice")
        let sent = try OwnerPracticeBundle.write(telemetry: telemetry, rawRoot: paths.rawRoot, notesRoot: paths.notesRoot,
            revision: 1, heartRate: .excludedByOwner, destination: bundle)
        let pending = try OwnerPracticeBundle.prepareImport(from: bundle, destinationBase: phone)
        defer { pending.cancel() }
        try pending.renameForPublication()
        let receipt = try pending.confirmPublication()
        try #require(receipt == sent)
        return receipt
    }
}

private nonisolated final class VMPhonePermission: @unchecked Sendable {
    private let lock = NSLock(); private var valid = true, generation = UUID()
    var allowed: Bool { lock.withLock { valid } }; var token: UUID { lock.withLock { generation } }
    func matches(_ expected: UUID) -> Bool { lock.withLock { valid && generation == expected } }
    func revoke() { lock.withLock { valid = false; generation = UUID() } }
}
private nonisolated final class VMPhoneClock: @unchecked Sendable {
    private let lock = NSLock(); private var value = 0.0
    private var samplesBeforeDelay = 0
    func delayAfterReads(_ count: Int) { lock.withLock { samplesBeforeDelay = count } }
    var now: Double {
        lock.withLock {
            let sample = value
            if samplesBeforeDelay > 0 {
                samplesBeforeDelay -= 1
                if samplesBeforeDelay == 0 { value += 0.25 }
            }
            return sample
        }
    }
    func set(_ value: Double) { lock.withLock { self.value = value } }
}
private actor VMPhoneHold {
    private var entered = false, open = false
    private var entrance: [CheckedContinuation<Void, Never>] = [], releaseWaiters: [CheckedContinuation<Void, Never>] = []
    func hold() async {
        entered = true; let pending = entrance; entrance = []; pending.forEach { $0.resume() }
        if !open { await withCheckedContinuation { releaseWaiters.append($0) } }
    }
    func hasEntered() -> Bool { entered }
    func waitUntilEntered() async { if !entered { await withCheckedContinuation { entrance.append($0) } } }
    func release() { open = true; let pending = releaseWaiters; releaseWaiters = []; pending.forEach { $0.resume() } }
}
@MainActor private final class VMPhoneIdle: PhoneVideoIdleTimer { var isIdleTimerDisabled = false }
@MainActor private final class VMPhoneHardware: PhoneVideoCaptureHardware {
    var isAvailable = true; var previewSession: AVCaptureSession? { nil }
    var onInterruption: (@MainActor @Sendable (String) -> Void)?
    var onAcquisition: (@MainActor @Sendable (PhoneVideoCaptureSnapshot) -> Void)?
    var onStopped: (@MainActor @Sendable (PhoneVideoStopReason) -> Void)?
    var writerHold: VMPhoneHold?, captureHold: VMPhoneHold?, previewHold: VMPhoneHold?, verificationHold: VMPhoneHold?
    var permissionHold: VMPhoneHold?
    var videoAuthorization: AVAuthorizationStatus = .authorized
    var audioAuthorization: AVAuthorizationStatus = .authorized
    var authorizationChecks: [AVMediaType] = []
    var writer: PhoneVideoWriter?, generation: UUID?
    var sink: (@Sendable (PhoneVideoSample) -> Void)?
    var starts = 0, stops = 0, writerCreations = 0
    let sourceDomain = UUID()
    func authorizationStatus(for mediaType: AVMediaType) -> AVAuthorizationStatus {
        authorizationChecks.append(mediaType)
        return mediaType == .video ? videoAuthorization : audioAuthorization
    }
    func requestAccess(for mediaType: AVMediaType) async -> Bool {
        await permissionHold?.hold()
        return true
    }
    func startPreview() async throws -> PhoneVideoFormat {
        await previewHold?.hold()
        return .init(width: 64, height: 64, framesPerSecond: 30, rotationDegrees: 0)
    }
    func makeWriter(base: URL, binding: VideoMotionBinding, authority: OwnerPracticeIdentity,
                    configuration: VideoMotionMediaConfiguration, generation: UUID) async throws -> PhoneVideoWriter {
        await writerHold?.hold()
        var faults = PhoneVideoWriterFaults()
        if let verificationHold { faults.beforeVerification = { _ in await verificationHold.hold() } }
        let value = try PhoneVideoWriter(base: base, binding: binding, authority: authority, configuration: configuration,
            generation: generation, faults: faults, availableBytes: { .max })
        writer = value; writerCreations += 1; return value
    }
    func startCapture(generation: UUID, maximumDuration: Double,
                      sampleSink: @escaping @Sendable (PhoneVideoSample) -> Void) async throws {
        await captureHold?.hold(); self.generation = generation; sink = sampleSink; starts += 1
    }
    func stop() async { stops += 1; sink = nil; generation = nil }
    func timing(frame: Int) -> PhoneVideoSampleTiming {
        let pts = CMTime(value: 5_088_000 + Int64(frame) * 1_600, timescale: 48_000)
        return PhoneVideoSampleTiming(presentationTime: pts, duration: CMTime(value: 1, timescale: 30), hostTime: pts,
            clockEpoch: sourceDomain, hostBracket: 100...100, uptimeBracket: 0...0)
    }
    func reportAcquisitionWithoutAppend() {
        var snapshot = PhoneVideoCaptureSnapshot(); snapshot.generation = generation
        snapshot.firstVideo = timing(frame: 0); snapshot.firstAudio = timing(frame: 0)
        onAcquisition?(snapshot)
    }
    func emit(frame: Int, track: PhoneVideoTrack) throws {
        guard let generation, let sink else { throw PhoneVideoCaptureError.unavailable }
        let timing = timing(frame: frame)
        let buffer = try track == .video ? vmPhoneVideoBuffer(pts: timing.presentationTime, frame: frame) : vmPhoneAudioBuffer(pts: timing.presentationTime)
        sink(PhoneVideoSample(buffer: buffer, track: track, timing: timing, generation: generation))
    }
}

private nonisolated final class VMPhoneTransport: @unchecked Sendable {
    private let lock = NSRecursiveLock(); let clock: VMPhoneClock
    private var online = true, probeCount = 0
    private var rejectMapping = false
    private var controls: [VideoMotionControlEnvelope] = []
    // F1b transport-only delay seam. Keep the original encoded response and receipt time.
    private var heldKind: String?
    private var heldReplies: [@Sendable () -> Void] = []
    private var heldRequests: [VideoMotionTransportRequest] = []
    private var generatedReceipts: [UUID: VideoMotionControlReceipt] = [:]
    init(clock: VMPhoneClock) { self.clock = clock }
    var reachable: Bool { get { lock.withLock { online } } set { lock.withLock { online = newValue } } }
    var probes: Int { lock.withLock { probeCount } }
    var rejectUsableMappings: Bool {
        get { lock.withLock { rejectMapping } }
        set { lock.withLock { rejectMapping = newValue } }
    }
    var phoneStarts: [VideoMotionPhoneStart] { lock.withLock { controls.compactMap { if case .phoneStarted(let value) = $0.message { value } else { nil } } } }
    var adapter: VideoMotionTransportAdapter { .init(reachable: { [self] in reachable }, request: { [self] bytes, reply in
        let originalReply = reply
        let reply: @Sendable (Result<Data, OwnerTransportFailure>) -> Void = { [self] result in
            delayReplyIfRequested(requestBytes: bytes, result: result, reply: originalReply)
        }
        do {
            let request = try VideoMotionTransportRequest.decode(bytes)
            if let p0 = request.phoneSent {
                lock.withLock { probeCount += 1 }; clock.set(p0 + 0.03)
                reply(.success(try VideoMotionTransportReply(request: request, sender: .watch,
                    watchReceived: p0 + 0.21, watchSent: p0 + 0.22).encoded()))
            } else if let control = request.control {
                lock.withLock { controls.append(control) }
                if rejectUsableMappings, case .clockMapping(let mapping) = control.message,
                   mapping.driftPPMRange != nil {
                    reply(.failure(.unavailable))
                    return
                }
                let phase: VideoMotionPhase
                switch control.message { case .phoneStarted: phase = .starting; case .stop, .cancel, .finalized: phase = .terminal; default: phase = .armed }
                let receipt = VideoMotionControlReceipt(operationID: control.operationID,
                    messageDigest: RecordingChunkCodec.digest(try control.encoded()), phase: phase, acceptedAt: clock.now + 0.2)
                reply(.success(try VideoMotionTransportReply(request: request, sender: .watch, receipt: receipt).encoded()))
            }
        } catch { reply(.failure(.invalidMessage)) }
    }) }
}

private func vmPhoneVideoBuffer(pts: CMTime, frame: Int) throws -> CMSampleBuffer {
    var pixel: CVPixelBuffer?
    try #require(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess)
    let image = try #require(pixel)
    CVPixelBufferLockBaseAddress(image, [])
    memset(try #require(CVPixelBufferGetBaseAddress(image)), Int32(32 + frame % 190), CVPixelBufferGetDataSize(image))
    CVPixelBufferUnlockBaseAddress(image, [])
    var format: CMVideoFormatDescription?
    try #require(CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
        imageBuffer: image, formatDescriptionOut: &format) == noErr)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    try #require(CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: image,
        formatDescription: try #require(format), sampleTiming: &timing, sampleBufferOut: &sample) == noErr)
    return try #require(sample)
}

private func vmPhoneAudioBuffer(pts: CMTime) throws -> CMSampleBuffer {
    var description = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
        mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
    var format: CMAudioFormatDescription?
    try #require(CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &description,
        layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr)
    let samples: [Int16] = (0..<1_600).map { Int16(sin(Double($0) * 2 * .pi * 440 / 48_000) * 8_000) }
    var block: CMBlockBuffer?
    try #require(CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
        blockLength: 3_200, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
        dataLength: 3_200, flags: 0, blockBufferOut: &block) == kCMBlockBufferNoErr)
    let data = try #require(block)
    let copied = samples.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: data,
                                                                        offsetIntoDestination: 0, dataLength: $0.count) }
    try #require(copied == kCMBlockBufferNoErr)
    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?, size = 2
    try #require(CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: data,
        formatDescription: try #require(format), sampleCount: 1_600, sampleTimingEntryCount: 1,
        sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr)
    return try #require(sample)
}

// F1b OFF-TREE draft. Root promotes these tests and records RED before releasing production.
// The real phone capture/writer/store paths run. Watch facts below are explicit peer stand-ins;
// without a Watch source-clock bridge they cannot substantiate countdown, Go or physical proof.
extension PhoneVideoMotionCoordinatorTests {
    @Test func heldPhoneStartedReplyAcceptsMotionReadyAndKeepsFreshEvidence() async throws {
        let f = try VMPhoneFixture(); defer { f.transport.releaseReplies(); f.remove() }
        let scope = try await f.ready(); _ = try await f.start(scope)
        try await f.appendUntilWriterAccepted()
        f.transport.holdReplies(for: "phoneStarted")
        let refreshing = Task { try await f.coordinator.refresh() }
        guard await f.waitForPendingReply() else {
            f.transport.releaseReplies(); _ = await refreshing.result; await f.coordinator.close(); return
        }
        let started = try #require(f.transport.sentControls.first { if case .phoneStarted = $0.message { true } else { false } })
        let originalReceipt = try #require(f.transport.generatedReceipt(for: started.operationID))
        let ready = try f.motionReady(scope)
        f.clock.set(6.5)
        do { _ = try await f.deliver(ready) }
        catch {
            Issue.record("Watch motion-ready was blocked by held phoneStarted reply: \(error)")
            f.transport.releaseReplies(); _ = await refreshing.result; await f.coordinator.close(); return
        }
        let probes = f.transport.probes
        let controls = f.transport.sentControls.count
        f.clock.set(11); try await f.coordinator.refresh()
        #expect(f.transport.probes == probes + 1)
        #expect(f.transport.sentControls.count > controls && f.transport.pendingReplyCount == 1)
        #expect(f.transport.sentControls.dropFirst(controls).contains { if case .clockMapping = $0.message { true } else { false } })
        #expect(f.transport.sentControls.dropFirst(controls).contains { if case .heartbeat = $0.message { true } else { false } })
        #expect(f.capture.isCaptureRequested && f.coordinator.phase == .capturing)
        #expect(!f.coordinator.canCountdown && !f.coordinator.didGo && f.coordinator.countdownRemaining == nil)
        f.transport.releaseReplies(); try await refreshing.value
        #expect(f.capture.isCaptureRequested && f.hardware.starts == 1 && f.transport.phoneStarts.count == 1)
        #expect(f.coordinator.phase == .capturing && !f.coordinator.didGo)
        await f.coordinator.close()
        let facts = try f.savedEvidence(scope).facts
        #expect(facts.contains { if case .control(let control, _, .phone) = $0 { control == ready } else { false } })
        #expect(facts.contains { if case .control(let control, let receipt, .watch) = $0 {
            control == started && receipt == originalReceipt
        } else { false } })
    }

    @Test(arguments: ["probe", "clockMapping", "heartbeat"])
    func heldMaintenanceReplyAllowsCurrentMotionReady(kind: String) async throws {
        let f = try VMPhoneFixture(); defer { f.transport.releaseReplies(); f.remove() }
        let scope = try await f.ready(); _ = try await f.start(scope); try await f.appendBoth()
        f.transport.holdReplies(for: kind); f.clock.set(11)
        let refreshing = Task { try await f.coordinator.refresh() }
        guard await f.waitForPendingReply() else {
            f.transport.releaseReplies(); _ = await refreshing.result; await f.coordinator.close(); return
        }
        let ready = try f.motionReady(scope)
        f.clock.set(11.5)
        do { _ = try await f.deliver(ready) }
        catch {
            Issue.record("Watch motion-ready was blocked by held \(kind) reply: \(error)")
            f.transport.releaseReplies(); _ = await refreshing.result; await f.coordinator.close(); return
        }
        #expect(f.capture.isCaptureRequested && f.coordinator.phase == .capturing && f.hardware.starts == 1)
        #expect(!f.coordinator.canCountdown && !f.coordinator.didGo)
        if kind == "probe" {
            let probes = f.transport.probes
            // A second foreground poll must not issue an overlapping raw clock probe.
            try await f.coordinator.refresh()
            #expect(f.transport.probes == probes && f.transport.pendingReplyCount == 1)
        }
        f.transport.releaseReplies(); try await refreshing.value
        #expect(f.capture.isCaptureRequested && f.coordinator.phase == .capturing)
        #expect(!f.coordinator.didGo && f.hardware.starts == 1)
        await f.coordinator.close()
        let facts = try f.savedEvidence(scope).facts
        #expect(facts.contains { if case .control(let control, _, .phone) = $0 { control == ready } else { false } })
        let exchanges = facts.compactMap { if case .clockExchange(let value) = $0 { value } else { nil } }
        #expect(exchanges.count == f.transport.probes)
        #expect(zip(exchanges, exchanges.dropFirst()).allSatisfy { pair in pair.1.phoneSent >= pair.0.phoneReceived })
    }

    @Test(arguments: ["stop", "foreground", "withdrawal", "rearm"])
    func heldPhoneStartedReplyCannotDelayNativeStopOrMutateReplacement(reason: String) async throws {
        let f = try VMPhoneFixture(peerReplyTimeout: 60)
        let verificationHold = reason == "rearm" ? VMPhoneHold() : nil
        f.hardware.verificationHold = verificationHold
        var refreshing: Task<Void, any Error>?
        var stopping: Task<Void, Never>?
        var arming: Task<VideoMotionTransportScope, any Error>?
        var refreshFinished = false, stopped = false, armFinished = false
        do {
            let original = try await f.ready(); _ = try await f.start(original)
            try await f.appendUntilWriterAccepted()
            f.transport.holdReplies(for: "phoneStarted")
            let observationClock = ContinuousClock(), refreshBegan = ContinuousClock.now
            refreshing = Task {
                defer { refreshFinished = true }
                try await f.coordinator.refresh()
            }
            try #require(await f.waitForPendingReply())
            let oldReply = try #require(f.transport.pendingRequests.first)
            f.clock.set(6.5)
            if reason == "foreground" { await f.coordinator.setSceneActive(false) }
            if reason == "withdrawal" { f.permission.revoke(); f.coordinator.ownerAuthorityChanged() }
            let stopDeadline = observationClock.now.advanced(by: .seconds(30))
            stopping = Task { await f.coordinator.stop(); stopped = true }
            await f.waitUntilStopped()
            // Freeze native cutoff before any writer/store observation can suspend.
            let nativeCutoffPassed = !f.capture.isCaptureRequested && f.hardware.sink == nil && f.hardware.stops > 0
            #expect(nativeCutoffPassed)
            #expect(f.transport.pendingReplyCount == 1 && !f.coordinator.canCountdown && !f.coordinator.didGo)
            var replacement: VideoMotionTransportScope?
            var replacementEvidence: VideoMotionEvidence?
            if reason == "rearm" {
                let hold = try #require(verificationHold)
                try await f.expectRearmBlockedByFinalizer(hold, scope: original, deadline: stopDeadline)
                #expect(!stopped && !refreshFinished)
                #expect(f.transport.pendingRequests.map(\.id) == [oldReply.id])
                await hold.release()
                // The watchdog bounds a hung test; durable completion is established by state.
                try #require(await f.waitForState(until: stopDeadline) { stopped })
                #expect(!refreshFinished && observationClock.now - refreshBegan < .seconds(60))
                #expect(f.transport.pendingRequests.map(\.id) == [oldReply.id])
                try await f.expectDurableStop(original)
                f.clock.set(12)
                #expect(!refreshFinished && observationClock.now - refreshBegan < .seconds(60))
                arming = Task {
                    defer { armFinished = true }
                    return try await f.coordinator.arm()
                }
                try #require(await f.waitForState(until: stopDeadline) { armFinished })
                let armTask = try #require(arming)
                let next = try await armTask.value
                #expect(!refreshFinished && observationClock.now - refreshBegan < .seconds(60))
                #expect(f.transport.pendingRequests.map(\.id) == [oldReply.id])
                #expect(next.binding != original.binding && next.armGeneration != original.armGeneration)
                #expect(f.capture.isPreviewReady && !f.capture.isCaptureRequested && f.hardware.starts == 1)
                replacement = next; replacementEvidence = try await f.liveEvidence(next)
            }
            #expect(f.transport.releaseReply(requestID: oldReply.id))
            try #require(await f.waitForState(until: stopDeadline) { refreshFinished && stopped })
            _ = await refreshing?.result; await stopping?.value
            #expect(!f.capture.isCaptureRequested && !f.coordinator.didGo && f.hardware.starts == 1)
            if let replacement {
                #expect(f.coordinator.scope == replacement && f.coordinator.phase == .armed)
                #expect(f.coordinator.lastError == nil && f.capture.isPreviewReady)
                #expect(try await f.liveEvidence(replacement) == replacementEvidence)
            } else { #expect(f.coordinator.phase == .terminal) }
        } catch {
            await f.cleanupHeldStop(verificationHold, refreshing: refreshing, stopping: stopping, arming: arming)
            throw error
        }
        await f.cleanupHeldStop(verificationHold, refreshing: refreshing, stopping: stopping, arming: arming)
    }

    @Test func oldProbeReplyCannotClearReplacementProbeReservation() async throws {
        let f = try VMPhoneFixture(peerReplyTimeout: 60), verificationHold = VMPhoneHold()
        f.hardware.verificationHold = verificationHold
        var refreshing: Task<Void, any Error>?
        var stopping: Task<Void, Never>?
        var arming: Task<VideoMotionTransportScope, any Error>?
        var refreshFinished = false, stopped = false, armFinished = false
        do {
            let original = try await f.ready(); _ = try await f.start(original); try await f.appendBoth()
            f.transport.holdReplies(for: "probe"); f.clock.set(11)
            let observationClock = ContinuousClock(), refreshBegan = ContinuousClock.now
            refreshing = Task {
                defer { refreshFinished = true }
                try await f.coordinator.refresh()
            }
            try #require(await f.waitForPendingReply())
            let oldProbe = try #require(f.transport.pendingRequests.first)
            #expect(oldProbe.scope == original && oldProbe.phoneSent == 11)
            // Keep this exact callback held, while allowing the old scope's shutdown probe to finish.
            f.transport.stopHoldingNewReplies()
            let stopDeadline = observationClock.now.advanced(by: .seconds(30))
            stopping = Task { await f.coordinator.stop(); stopped = true }
            await f.waitUntilStopped()
            let nativeCutoffPassed = !f.capture.isCaptureRequested && f.hardware.sink == nil
            #expect(nativeCutoffPassed)
            try await f.expectRearmBlockedByFinalizer(verificationHold, scope: original, deadline: stopDeadline)
            #expect(!stopped && !refreshFinished)
            #expect(f.transport.pendingRequests.map(\.id) == [oldProbe.id])
            await verificationHold.release()
            try #require(await f.waitForState(until: stopDeadline) { stopped })
            #expect(!refreshFinished && observationClock.now - refreshBegan < .seconds(60))
            #expect(f.transport.pendingRequests.map(\.id) == [oldProbe.id])
            try await f.expectDurableStop(original)
            let oldBefore = try f.savedSession(original)
            f.transport.holdReplies(for: "probe"); f.clock.set(12)
            #expect(!refreshFinished && observationClock.now - refreshBegan < .seconds(60))
            arming = Task {
                defer { armFinished = true }
                return try await f.coordinator.arm()
            }
            for _ in 0..<200 {
                if f.transport.pendingReplyCount == 2 { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(f.transport.pendingReplyCount == 2)
            let replacement = try #require(f.coordinator.scope)
            let newProbe = try #require(f.transport.pendingRequests.first { $0.scope == replacement })
            #expect(!refreshFinished && observationClock.now - refreshBegan < .seconds(60))
            #expect(!armFinished)
            #expect(f.transport.pendingRequests.map(\.id) == [oldProbe.id, newProbe.id])
            #expect(replacement.binding != original.binding && replacement.armGeneration != original.armGeneration)
            #expect(newProbe.id != oldProbe.id && newProbe.phoneSent == 12)
            let replacementBefore = try await f.liveSession(replacement)
            let probeCount = f.transport.probes, controlsBefore = f.transport.sentControls.count
            #expect(f.transport.releaseReply(requestID: oldProbe.id))
            try #require(await f.waitForState(until: stopDeadline) { refreshFinished })
            _ = await refreshing?.result
            #expect(f.transport.pendingRequests.map(\.id) == [newProbe.id])
            #expect(f.transport.probes == probeCount && f.transport.sentControls.count == controlsBefore)
            #expect(try await f.liveSession(original).digest == oldBefore.digest)
            #expect(try await f.liveSession(replacement).digest == replacementBefore.digest)
            #expect(f.coordinator.scope == replacement && f.coordinator.phase == .armed && f.coordinator.lastError == nil)
            #expect(f.capture.isPreviewReady && !f.capture.isCaptureRequested && f.hardware.starts == 1)
            #expect(!f.coordinator.isReadyForWatch && !f.coordinator.canCountdown && !f.coordinator.didGo)
            // Advance beyond the cadence: only the replacement's live reservation can prevent a second probe.
            f.clock.set(15); try await f.coordinator.refresh()
            #expect(f.transport.probes == probeCount && f.transport.pendingRequests.map(\.id) == [newProbe.id])
            #expect(try await f.liveSession(replacement).digest == replacementBefore.digest)
            #expect(f.coordinator.scope == replacement && f.coordinator.phase == .armed && f.coordinator.lastError == nil)
            #expect(!f.capture.isCaptureRequested && f.hardware.starts == 1 && !f.coordinator.didGo)
            #expect(!armFinished)
            #expect(f.transport.releaseReply(requestID: newProbe.id))
            try #require(await f.waitForState(until: stopDeadline) { armFinished })
            let armTask = try #require(arming)
            #expect(try await armTask.value == replacement)
            let facts = try await f.liveEvidence(replacement).facts
            let exchanges = facts.compactMap { if case .clockExchange(let value) = $0 { value } else { nil } }
            let mappings = facts.compactMap { if case .clockMapping(let value) = $0 { value } else { nil } }
            #expect(exchanges.count == 1 && exchanges.first?.phoneSent == 12)
            #expect(!mappings.isEmpty && mappings.allSatisfy { $0.exchanges == exchanges })
            #expect(f.transport.probes == probeCount && f.coordinator.lastError == nil)
            #expect(f.coordinator.phase == .armed && !f.capture.isCaptureRequested && f.hardware.starts == 1)
        } catch {
            await f.cleanupHeldStop(verificationHold, refreshing: refreshing, stopping: stopping, arming: arming)
            throw error
        }
        await f.cleanupHeldStop(verificationHold, refreshing: refreshing, stopping: stopping, arming: arming)
    }

    @Test func heldShutdownStopReplyAllowsPeerFinalizationWithoutReopeningCapture() async throws {
        let f = try VMPhoneFixture(peerReplyTimeout: 60)
        var stopping: Task<Void, Never>?
        var stopped = false
        do {
            let scope = try await f.ready(); _ = try await f.start(scope); try await f.appendBoth()
            f.transport.holdReplies(for: "stop"); f.clock.set(7)
            let observationClock = ContinuousClock(), stopBegan = ContinuousClock.now
            let stopDeadline = stopBegan.advanced(by: .seconds(30))
            stopping = Task { await f.coordinator.stop(); stopped = true }
            await f.waitUntilStopped()
            let nativeCutoffPassed = !f.capture.isCaptureRequested && f.hardware.sink == nil
            #expect(nativeCutoffPassed)
            // Durable local facts precede dispatch; this bounds a hung test, not publication latency.
            try #require(await f.waitForState(until: stopDeadline) { f.transport.pendingReplyCount == 1 })
            let stopRequest = try #require(f.transport.pendingRequests.first)
            #expect(stopRequest.scope == scope && stopRequest.control?.message == .stop)
            #expect(f.transport.pendingRequests.map(\.id) == [stopRequest.id])
            #expect(!stopped && observationClock.now - stopBegan < .seconds(60))
            f.clock.set(7.5)
            let finalized = try f.peerControl(scope, sequence: 2, message: .finalized(
                VideoMotionFinalization(manifestDigest: String(repeating: "c", count: 64), interrupted: false)))
            _ = try await f.deliver(finalized)
            #expect(!stopped && observationClock.now - stopBegan < .seconds(60))
            #expect(f.transport.pendingRequests.map(\.id) == [stopRequest.id])
            #expect(!f.capture.isCaptureRequested && f.hardware.starts == 1 && !f.coordinator.didGo)
            #expect(f.transport.releaseReply(requestID: stopRequest.id))
            try #require(await f.waitForState(until: stopDeadline) { stopped })
            await stopping?.value; await f.coordinator.close()
            #expect(f.coordinator.phase == .terminal && !f.capture.isCaptureRequested && f.hardware.starts == 1)
            let facts = try f.savedEvidence(scope).facts
            #expect(facts.contains { if case .control(let control, _, .phone) = $0 { control == finalized } else { false } })
            #expect(facts.contains { if case .control(let control, _, .phone) = $0, control.sender == .phone,
                case .finalized = control.message { true } else { false } })
        } catch {
            await f.cleanupHeldStop(nil, refreshing: nil, stopping: stopping, arming: nil)
            throw error
        }
        await f.cleanupHeldStop(nil, refreshing: nil, stopping: stopping, arming: nil)
    }

}

private extension VMPhoneFixture {
    // Log only known categories. Native errors and interruption reasons may
    // otherwise embed local URLs, file names, sample details or identifiers.
    func firstSetFailureKind(_ value: String?) -> String {
        guard let value else { return "none" }
        let categories = ["native finish", "pre-verification identity", "native verification",
            "post-verification seal/publication", "invalidTiming", "unsupportedFormat", "integrity",
            "conflict", "capacity", "busy", "closed", "staleAuthority", "timedOut", "cancelled"]
        if let match = categories.first(where: { value.contains($0) }) { return match }
        if let code = value.range(of: #"(OwnerTransportFailure|VideoMotionError|OwnerPracticeError) error -?[0-9]{1,6}|Code=-?[0-9]{1,6}"#,
                                  options: .regularExpression) { return String(value[code]) }
        return "other error"
    }

    func firstSetStopStatus(waiting: Bool) -> String {
        let stops = transport.sentControls.filter { if case .stop = $0.message { return true }; return false }
        return "Synthetic Stop heldInTime=\(waiting) pendingReplies=\(transport.pendingReplyCount) " +
            "probes=\(transport.probes) sentStops=\(stops.count) state=\(coordinator.cameraState) " +
            "phase=\(coordinator.phase?.rawValue ?? "none") requested=\(capture.isCaptureRequested) " +
            "acquiring=\(capture.isAcquiring) sinkCleared=\(hardware.sink == nil) stops=\(hardware.stops) " +
            "coordinatorError=\(firstSetFailureKind(coordinator.lastError))"
    }

    func reportFirstSetFailure(_ scope: VideoMotionTransportScope, terminal: PhoneVideoMotionCoordinator.CameraState) async {
        let finalized = transport.sentControls.compactMap { message -> Bool? in
            if case .finalized(let fact) = message.message { return fact.interrupted }
            return nil
        }
        let interruption = finalized.last.map { String($0) } ?? "unknown"
        print("Synthetic Stop terminal=\(terminal) sentFinalizations=\(finalized.count) interrupted=\(interruption)")
        if let writer = hardware.writer {
            let snapshot = await writer.snapshot()
            print("Synthetic writer state=\(snapshot.manifest.state.rawValue) pending=\(snapshot.pendingFinalizations) " +
                  "acceptedVideo=\(snapshot.acceptedVideoSamples) acceptedAudio=\(snapshot.acceptedAudioSamples) " +
                  "dropped=\(snapshot.droppedSamples) writerError=\(firstSetFailureKind(snapshot.failureReason))")
        } else { print("Synthetic writer unavailable") }
        guard terminal == .partial || coordinator.cameraState == .partial else { return }
        do {
            guard let store = try VideoMotionStore.existingForDeletion(base: root) else {
                print("Synthetic media store missing")
                return
            }
            defer { store.close() }
            let current = authorization().current
            let manifest = try store.readMedia(scope.binding, current: current)
            let reasons = ["Native writer backpressure", "Source sample gap", "Incomplete common-cut coverage",
                "Native media failure", "Incomplete track coverage", "No verified both-track media",
                "Interrupted active media tail", "Finalization could not be verified", "Finalization backlog",
                "Common-cut buffer limit", "Source duration limit", "Writer closed before successful finish"]
            let gaps = manifest.gaps.map { "\(reasons.contains($0.reason) ? $0.reason : "other")=\($0.count)" }
            print("Synthetic persisted media state=\(manifest.state.rawValue) segments=\(manifest.segments.count) " +
                  "unverified=\(manifest.unverifiedFileNames.count) gaps=\(gaps.joined(separator: ", "))")
            let stored = try store.readRetained(scope.binding, current: current)
            print("Synthetic retained session=\(stored.retention.rawValue)")
        } catch { print("Synthetic media readback failed: \(firstSetFailureKind(String(describing: error)))") }
    }

    func waitForState(until deadline: ContinuousClock.Instant,
                      _ condition: @MainActor () async -> Bool) async -> Bool {
        let clock = ContinuousClock()
        while clock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    func expectRearmBlockedByFinalizer(_ hold: VMPhoneHold, scope: VideoMotionTransportScope,
                                      deadline: ContinuousClock.Instant) async throws {
        try #require(await waitForState(until: deadline) { await hold.hasEntered() })
        let writer = try #require(hardware.writer), creations = hardware.writerCreations
        let snapshot = await writer.snapshot()
        #expect(snapshot.pendingFinalizations == 1 && snapshot.manifest.state == .recording)
        #expect(coordinator.phase != .terminal && !capture.isCaptureRequested && hardware.sink == nil)
        let before = try await liveSession(scope)
        #expect(before.retention != .closed)
        await #expect(throws: VideoMotionError.busy) { try await coordinator.arm() }
        #expect(hardware.writer === writer && hardware.writerCreations == creations)
        #expect(coordinator.scope == scope && coordinator.phase != .terminal)
        #expect(try await liveSession(scope).digest == before.digest)
    }

    func expectDurableStop(_ scope: VideoMotionTransportScope) async throws {
        let writer = try #require(hardware.writer)
        let snapshot = await writer.snapshot()
        if snapshot.manifest.state != .complete || snapshot.manifest.segments.isEmpty ||
            snapshot.pendingFinalizations != 0 || snapshot.failureReason != nil {
            print(firstSetStopStatus(waiting: false))
            await reportFirstSetFailure(scope, terminal: coordinator.cameraState)
        }
        #expect(snapshot.manifest.state == .complete && !snapshot.manifest.segments.isEmpty)
        #expect(snapshot.pendingFinalizations == 0 && snapshot.failureReason == nil)
        let stored = try savedSession(scope)
        #expect(stored.retention == .closed && coordinator.phase == .terminal)
        let evidence = try #require(stored.evidence)
        #expect(evidence.facts.contains {
            if case .transition(let value) = $0 {
                return value.device == .phone && value.phase == .terminal && value.kind == .finalized
            }
            return false
        })
    }

    func cleanupHeldStop(_ hold: VMPhoneHold?, refreshing: Task<Void, any Error>?,
                         stopping: Task<Void, Never>?, arming: Task<VideoMotionTransportScope, any Error>?) async {
        await hold?.release()
        transport.releaseReplies()
        var finished = false
        // This task owns the fixture until native/store closure really completes.
        // A failed cleanup watchdog must never delete storage still used by a writer.
        Task {
            _ = await refreshing?.result; await stopping?.value; _ = await arming?.result
            await coordinator.close()
            remove(); finished = true
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        let completed = await waitForState(until: deadline) { finished }
        #expect(completed, "Held-test cleanup exceeded its watchdog; live fixture storage was retained")
    }

    func liveSession(_ scope: VideoMotionTransportScope) async throws -> VideoMotionSession {
        let writer = try #require(hardware.writer), current = authorization().current
        return try await writer.performStore { store in try store.readRetained(scope.binding, current: current) }
    }
    func liveEvidence(_ scope: VideoMotionTransportScope) async throws -> VideoMotionEvidence {
        let stored = try await liveSession(scope)
        return try #require(stored.evidence)
    }

    func appendUntilWriterAccepted() async throws {
        for frame in 0..<8 { try hardware.emit(frame: frame, track: .video); try hardware.emit(frame: frame, track: .audio) }
        let writer = try #require(hardware.writer)
        for _ in 0..<100 {
            let snapshot = await writer.snapshot()
            if snapshot.acceptedVideoSamples > 0 && snapshot.acceptedAudioSamples > 0 { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Real writer did not accept both tracks before transport hold")
        let snapshot = await writer.snapshot()
        try #require(snapshot.acceptedVideoSamples > 0 && snapshot.acceptedAudioSamples > 0)
    }
    func waitForPendingReply() async -> Bool {
        for _ in 0..<200 {
            if transport.pendingReplyCount == 1 { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("Expected held transport reply never arrived")
        return false
    }
    func peerControl(_ scope: VideoMotionTransportScope, sequence: Int,
                     message: VideoMotionControlMessage) throws -> VideoMotionControlEnvelope {
        try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
            armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
            sender: .watch, sequence: sequence, message: message)
    }
    func motionReady(_ scope: VideoMotionTransportScope) throws -> VideoMotionControlEnvelope {
        try peerControl(scope, sequence: 2, message: .motionReady(VideoMotionMotionReady(
            captureGeneration: UUID(), clockDomainID: UUID(), firstTimestamp: 6.21, lastTimestamp: 6.24,
            accelerationChunks: 1, deviceMotionChunks: 1, completedChunkCount: 2,
            manifestDigest: String(repeating: "b", count: 64))))
    }
    func savedEvidence(_ scope: VideoMotionTransportScope) throws -> VideoMotionEvidence {
        let store = try VideoMotionStore(base: root); defer { store.close() }
        return try #require(store.readRetained(scope.binding, current: authorization().current).evidence)
    }
    func savedSession(_ scope: VideoMotionTransportScope) throws -> VideoMotionSession {
        let store = try VideoMotionStore(base: root); defer { store.close() }
        return try store.readRetained(scope.binding, current: authorization().current)
    }
}

private extension VMPhoneTransport {
    var pendingReplyCount: Int { lock.withLock { heldReplies.count } }
    var pendingRequests: [VideoMotionTransportRequest] { lock.withLock { heldRequests } }
    var sentControls: [VideoMotionControlEnvelope] { lock.withLock { controls } }
    func generatedReceipt(for operationID: UUID) -> VideoMotionControlReceipt? {
        lock.withLock { generatedReceipts[operationID] }
    }
    func holdReplies(for kind: String) { lock.withLock { heldKind = kind } }
    func stopHoldingNewReplies() { lock.withLock { heldKind = nil } }
    func releaseReply(requestID: UUID) -> Bool {
        let finish: (@Sendable () -> Void)? = lock.withLock {
            guard let index = heldRequests.firstIndex(where: { $0.id == requestID }) else { return nil }
            heldRequests.remove(at: index)
            return heldReplies.remove(at: index)
        }
        guard let finish else { return false }
        finish(); return true
    }
    func releaseReplies() {
        let pending = lock.withLock {
            let pending = heldReplies; heldReplies = []; heldRequests = []; heldKind = nil; return pending
        }
        pending.forEach { $0() }
    }
    func delayReplyIfRequested(requestBytes: Data, result: Result<Data, OwnerTransportFailure>,
                               reply: @escaping @Sendable (Result<Data, OwnerTransportFailure>) -> Void) {
        let request = try? VideoMotionTransportRequest.decode(requestBytes)
        let kind: String
        if request?.phoneSent != nil { kind = "probe" }
        else {
            switch request?.control?.message {
            case .phoneStarted: kind = "phoneStarted"
            case .clockMapping: kind = "clockMapping"
            case .heartbeat: kind = "heartbeat"
            case .stop: kind = "stop"
            default: kind = "other"
            }
        }
        let finish: @Sendable () -> Void = { reply(result) }
        let held = lock.withLock {
            if case .success(let bytes) = result,
               let receipt = try? VideoMotionTransportReply.decode(bytes).receipt {
                generatedReceipts[receipt.operationID] = receipt
            }
            if heldKind == kind, let request {
                heldRequests.append(request); heldReplies.append(finish); return true
            }
            return false
        }
        if !held { finish() }
    }
}


// Step 2 native-drain contract. Caller admission/Intent orchestration is deliberately
// absent: these tests prove local resource closure on the existing native owner.
extension PhoneVideoMotionCoordinatorTests {
    @Test func deletionDrainWaitsForNativeFinalizerWhileOldReplyRemainsHeld() async throws {
        let f = try VMPhoneFixture(peerReplyTimeout: 60), hold = VMPhoneHold()
        f.hardware.verificationHold = hold
        var refreshing: Task<Void, any Error>?, draining: Task<Void, any Error>?
        var refreshFinished = false, drainFinished = false
        do {
            let original = try await f.ready(); _ = try await f.start(original)
            try await f.appendUntilWriterAccepted()
            f.transport.holdReplies(for: "phoneStarted")
            refreshing = Task { defer { refreshFinished = true }; try await f.coordinator.refresh() }
            try #require(await f.waitForPendingReply())
            let oldReply = try #require(f.transport.pendingRequests.first)
            let deadline = ContinuousClock.now.advanced(by: .seconds(30))
            f.clock.set(6.5)
            draining = Task {
                defer { drainFinished = true }
                try await f.coordinator.drainForDeletion(practiceID: original.binding.practiceID)
            }
            await f.waitUntilStopped()
            #expect(!f.capture.isCaptureRequested && f.hardware.sink == nil && f.hardware.stops > 0)
            try await f.expectRearmBlockedByFinalizer(hold, scope: original, deadline: deadline)
            #expect(!drainFinished && !refreshFinished)
            #expect(f.transport.pendingRequests.map(\.id) == [oldReply.id])
            let base = try RecordingPaths(base: f.root).rawRoot.deletingLastPathComponent().deletingLastPathComponent()
            #expect(throws: VideoMotionError.busy) { let store = try VideoMotionStore(base: base); store.close() }

            await hold.release()
            try #require(await f.waitForState(until: deadline) { drainFinished })
            try await draining?.value
            #expect(!refreshFinished && f.transport.pendingRequests.map(\.id) == [oldReply.id])
            try await f.expectDurableStop(original)
            let independent = try VideoMotionStore(base: base)
            #expect(try independent.read(original.binding).retention == .closed)
            independent.close()
            try await f.coordinator.drainForDeletion(practiceID: original.binding.practiceID)
            #expect(f.link.onVideoMotionRequest != nil)

            f.clock.set(12)
            let replacement = try await f.coordinator.arm()
            let replacementEvidence = try await f.liveEvidence(replacement)
            #expect(replacement != original && f.capture.isPreviewReady && f.hardware.starts == 1)
            #expect(!refreshFinished && f.transport.pendingRequests.map(\.id) == [oldReply.id])
            #expect(f.transport.releaseReply(requestID: oldReply.id))
            _ = await refreshing?.result
            #expect(f.coordinator.scope == replacement && f.coordinator.phase == .armed)
            #expect(f.coordinator.lastError == nil && !f.capture.isCaptureRequested)
            #expect(try await f.liveEvidence(replacement) == replacementEvidence)
            let handler = try #require(f.link.onVideoMotionRequest)
            let heartbeat = try f.peerControl(replacement, sequence: 1, message: .heartbeat)
            _ = try await handler(VideoMotionTransportRequest(control: heartbeat), OwnerPreparationWork(timeout: 5))
            #expect(f.coordinator.scope == replacement && f.hardware.writerCreations == 2)
        } catch {
            await hold.release(); f.transport.releaseReplies()
            _ = await draining?.result; _ = await refreshing?.result
            await f.coordinator.close(); f.remove(); throw error
        }
        await hold.release(); f.transport.releaseReplies()
        _ = await draining?.result; _ = await refreshing?.result
        await f.coordinator.close(); f.remove()
    }

    @Test func deletionDrainPreservesUnrelatedPhonePractice() async throws {
        let f = try VMPhoneFixture()
        do {
            let scope = try await f.ready(); _ = try await f.start(scope)
            try await f.appendUntilWriterAccepted()
            let writer = try #require(f.hardware.writer), before = try await f.liveSession(scope)
            let stops = f.hardware.stops
            await #expect(throws: VideoMotionError.busy) {
                try await f.coordinator.drainForDeletion(practiceID: UUID())
            }
            #expect(f.capture.isCaptureRequested && f.hardware.sink != nil && f.hardware.stops == stops)
            #expect(f.hardware.writer === writer && f.coordinator.scope == scope)
            #expect(try await f.liveSession(scope) == before)
            #expect(f.link.onVideoMotionRequest != nil)
        } catch { await f.coordinator.close(); f.remove(); throw error }
        await f.coordinator.close(); f.remove()
    }

    @Test func deletionDrainCannotClaimEmptySuccessWhileArmCreatesWriter() async throws {
        let f = try VMPhoneFixture(), hold = VMPhoneHold()
        f.hardware.writerHold = hold
        await f.coordinator.setSceneActive(true)
        let arming = Task { try await f.coordinator.arm() }
        do {
            let deadline = ContinuousClock.now.advanced(by: .seconds(10))
            try #require(await f.waitForState(until: deadline) { await hold.hasEntered() })
            #expect(f.hardware.writer == nil && f.coordinator.scope == nil)
            await #expect(throws: VideoMotionError.busy) {
                try await f.coordinator.drainForDeletion(practiceID: f.preparation.practiceID)
            }
            #expect(f.hardware.writerCreations == 0 && f.link.onVideoMotionRequest != nil)
            await hold.release()
            let scope = try await arming.value
            #expect(f.coordinator.scope == scope && f.hardware.writerCreations == 1)
        } catch {
            await hold.release(); _ = await arming.result
            await f.coordinator.close(); f.remove(); throw error
        }
        await f.coordinator.close(); f.remove()
    }
}
