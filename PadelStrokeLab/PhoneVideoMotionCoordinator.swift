import Foundation
import CoreMedia
import CryptoKit
import Observation
import PadelCore

nonisolated struct PhoneVideoMotionAuthority: Sendable {
    let current: OwnerChannelSnapshot
    let isCurrent: @Sendable () -> Bool
}
nonisolated struct PhoneVideoMotionAdmission: Sendable {
    let preparation: OwnerPreparation
    let watchRuntimeEpoch: UUID
    let authority: PhoneVideoMotionAuthority
}

/// One foreground reservation and one native writer. The acquisition callback never grants Go.
/// Heartbeats remain ephemeral; critical decisions and accepted raw clock observations are durable.
@MainActor @Observable final class PhoneVideoMotionCoordinator {
    private(set) var scope: VideoMotionTransportScope?
    private(set) var lastError: String?
    private(set) var countdownRemaining: Int?
    private(set) var didGo = false
    var onPreparationLockChanged: (@MainActor (Bool) -> Void)?
    var phase: VideoMotionPhase? { ended ? .terminal : protocolState?.phase }
    var peerStatus: VideoMotionPeerStatus { protocolState?.peerStatus ?? .unknown }
    private var capturePrepared: Bool {
        sceneActive && capture.isPreviewReady && mappingUsable && armTimingConfirmed
    }
    var isReadyForWatch: Bool {
        phase == .armed && capturePrepared && localOperation == nil && !closing && !closed
            && protocolState?.isArmLive(at: uptime()) == true
    }
    var canCountdown: Bool { mappingUsable && protocolState?.canCountdown == true && !ended && !closing && !closed }
    let capture: PhoneVideoCapture
    private let base: URL, connectivity: RecordingConnectivity?
    private let admission: @MainActor () async throws -> PhoneVideoMotionAdmission
    private let currentAuthority: @MainActor (VideoMotionBinding) async throws -> PhoneVideoMotionAuthority
    private let uptime: () -> Double
    private let automaticallyPoll: Bool
    private let peerReplyTimeout: TimeInterval
    private let phoneRuntime = UUID()
    private var protocolState: VideoMotionProtocol?
    private var writer: PhoneVideoWriter?
    private var evidence: VideoMotionEvidence?
    private var observations: [VideoMotionClockExchange] = []
    private var mappingUsable = false
    private var armTimingConfirmed = false
    private static let probeInterval = 5.0
    // Start may immediately need a fresh measurement. Leave room for the
    // full phone capture window at this cadence, plus one final Stop probe.
    private static let armProbeLimit = VideoMotionClockMapping.maximumExchanges - 1
        - Int(ceil(VideoMotionProtocol.phoneCaptureLimitSeconds / probeInterval))
    private var sceneActive = false
    private var localOperation: UUID?
    private var probeOperation: UUID?
    private var stopPreparation: UUID?
    @ObservationIgnored private var pendingReceipts: [Int: PendingReceipt] = [:]
    private struct PendingReceipt {
        let control: VideoMotionControlEnvelope
        var outcome: Result<VideoMotionControlReceipt, OwnerTransportFailure>?
    }
    private var closing = false
    private var closed = false
    private var ended = false
    private var generation = UUID()
    private var writerGeneration = UUID()
    private var phoneSequence = 0
    private var lastProbe: Double?
    private var lastHeartbeat: Double?
    private var goAt: Double?
    private var requestedStopAt: Double?
    private var receivedStop: (VideoMotionControlEnvelope, VideoMotionControlReceipt)?
    private var ticker: Task<Void, Never>?
    private var stopping: Task<Void, Never>?
    private var cameraVisit: UUID?
    private var previewAdmission: PhoneVideoMotionAdmission?
    private var previewing = false
    private var verifiedVideoDigest: String?
    private var verifiedMotion = false
    private var cancelledBeforeStart = false

    enum CameraState: Equatable {
        case idle, preparing, preview, synchronizing, ready, starting
        case waitingMotion, waitingTiming, recording, peerUnknown, saving
        case cancelled, partial, motionPending, received, review
    }

    var cameraState: CameraState {
        if closing || phase == .stopping { return .saving }
        if previewing { return .preparing }
        if previewAdmission != nil && capture.isPreviewReady { return .preview }
        if ended {
            if cancelledBeforeStart { return .cancelled }
            guard verifiedVideoDigest != nil else { return .partial }
            guard verifiedMotion else { return .motionPending }
            return protocolState?.peerFinalization?.interrupted == false ? .review : .received
        }
        switch phase {
        case .armed:
            return mappingUsable && armTimingConfirmed && capture.isPreviewReady && peerStatus == .recent
                && protocolState?.isArmLive(at: uptime()) == true ? .ready : .synchronizing
        case .starting: return .starting
        case .capturing:
            guard capture.isCaptureRequested else { return .saving }
            guard peerStatus == .recent else { return .peerUnknown }
            guard protocolState?.motionReady != nil else { return .waitingMotion }
            return didGo && canCountdown ? .recording : .waitingTiming
        case .stopping, .terminal: return .saving
        case nil: return localOperation == nil ? .idle : .preparing
        }
    }

    var canPrepareCamera: Bool {
        sceneActive && !closed && !closing && !previewing && localOperation == nil && writer == nil &&
            !capture.busy && !capture.isStopping && !capture.isPreviewReady && !capture.isCaptureRequested
    }

    var requiredStorage: Int64? {
        guard let format = capture.format, capture.isPreviewReady else { return nil }
        return try? VideoMotionMediaConfiguration(width: format.width, height: format.height,
            framesPerSecond: format.framesPerSecond, maximumDuration: VideoMotionProtocol.phoneCaptureLimitSeconds).reserveBytes
    }

    func enterCamera(_ visit: UUID) -> Bool {
        if cameraVisit == visit { return true }
        guard cameraVisit == nil, !closed, !closing, !previewing, writer == nil, localOperation == nil else { return false }
        cameraVisit = visit
        return true
    }

    /// A preview requests permissions only on an explicit tap. It neither
    /// starts audio nor creates a writer, and cannot stand in for Watch Start.
    func prepareCamera(_ visit: UUID) async throws {
        guard cameraVisit == visit, canPrepareCamera else { throw VideoMotionError.busy }
        let ticket = generation
        previewing = true; previewAdmission = nil; lastError = nil
        defer { previewing = false }
        do {
            let checked = try await admission()
            guard cameraVisit == visit, sceneActive, generation == ticket, !closed,
                  checked.preparation.draft.preferences.captureMode == .videoMotionMixedReferenceV1 else {
                throw OwnerPracticeError.staleAuthority
            }
            try require(checked.authority, preparation: checked.preparation)
            try await capture.preparePreview()
            guard cameraVisit == visit, sceneActive, generation == ticket, !closed,
                  !Task.isCancelled, checked.authority.isCurrent() else { throw OwnerPracticeError.staleAuthority }
            previewAdmission = checked
        } catch {
            if capture.isPreviewReady { await capture.stop() }
            throw error
        }
    }

    @discardableResult func armCamera(_ visit: UUID) async throws -> VideoMotionTransportScope {
        guard cameraVisit == visit, !previewing, capture.isPreviewReady, let previewAdmission,
              previewAdmission.authority.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        self.previewAdmission = nil
        return try await arm(expectedPreview: previewAdmission)
    }

    func leaveCamera(_ visit: UUID) async {
        guard cameraVisit == visit else { return }
        cameraVisit = nil; previewAdmission = nil
        if writer != nil {
            scheduleStop(reason: "Camera screen closed")
            await stopping?.value
        } else {
            // An arm can be suspended in a permission, preview or writer call
            // before it owns a writer. Retire that ticket as well.
            generation = UUID()
            await capture.stop()
        }
    }

    func checkMotionReceipt(using repository: RecordingLibraryRepository) async {
        guard ended, !closed, let scope, let digest = verifiedVideoDigest else { return }
        let ticket = generation
        do {
            let permission = try await currentAuthority(scope.binding)
            guard generation == ticket, permission.isCurrent(), ended else { return }
            let received = try await repository.matchesTransfer(scope, localVideoDigest: digest,
                finalization: protocolState?.peerFinalization, permission: permission)
            guard generation == ticket, self.scope == scope, ended, permission.isCurrent() else { return }
            verifiedMotion = received
        } catch {
            if generation == ticket { verifiedMotion = false }
        }
    }

    init(base: URL, capture: PhoneVideoCapture, connectivity: RecordingConnectivity?,
         admission: @escaping @MainActor () async throws -> PhoneVideoMotionAdmission,
         currentAuthority: @escaping @MainActor (VideoMotionBinding) async throws -> PhoneVideoMotionAuthority,
         uptime: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }, automaticallyPoll: Bool = true,
         peerReplyTimeout: TimeInterval = 5) {
        self.base = base; self.capture = capture; self.connectivity = connectivity
        self.admission = admission; self.currentAuthority = currentAuthority
        self.uptime = uptime; self.automaticallyPoll = automaticallyPoll
        self.peerReplyTimeout = peerReplyTimeout
        connectivity?.onVideoMotionRequest = { [weak self] request, work in
            guard let self else { throw OwnerTransportFailure.cancelled }
            return try await self.receive(request, work: work)
        }
    }
    isolated deinit { ticker?.cancel(); stopping?.cancel() }

    func setSceneActive(_ active: Bool) async {
        sceneActive = active
        if !active {
            generation = UUID(); mappingUsable = false; goAt = nil; countdownRemaining = nil
            previewAdmission = nil
            if scope != nil { scheduleStop(reason: "iPhone left the foreground") }
        }
        await capture.setSceneActive(active)
    }
    func ownerAuthorityChanged() {
        generation = UUID(); mappingUsable = false; goAt = nil; countdownRemaining = nil
        previewAdmission = nil; verifiedMotion = false; verifiedVideoDigest = nil
        if cameraVisit != nil, writer == nil, capture.isPreviewReady || capture.busy {
            let ticket = generation
            Task { [weak self] in
                guard let self, ticket == generation, writer == nil else { return }
                await capture.stop()
            }
        }
        scheduleStop(reason: "Owner authority or practice changed")
    }

    @discardableResult func arm() async throws -> VideoMotionTransportScope {
        try await arm(expectedPreview: nil)
    }
    private func arm(expectedPreview: PhoneVideoMotionAdmission?) async throws -> VideoMotionTransportScope {
        guard !closed, !closing, !previewing, localOperation == nil, sceneActive, connectivity != nil,
              !capture.isCaptureRequested, !capture.busy, !capture.isStopping,
              scope == nil || phase == .terminal else { throw VideoMotionError.busy }
        let operation = UUID(); localOperation = operation; defer { release(operation) }
        generation = UUID(); let ticket = generation
        scope = nil; evidence = nil; protocolState = nil
        verifiedVideoDigest = nil; verifiedMotion = false; cancelledBeforeStart = false
        lastError = nil; didGo = false; ended = false; countdownRemaining = nil; observations = []
        phoneSequence = 0; lastProbe = nil; lastHeartbeat = nil; mappingUsable = false
        armTimingConfirmed = false
        pendingReceipts = [:]; probeOperation = nil
        stopPreparation = nil
        requestedStopAt = nil; receivedStop = nil
        onPreparationLockChanged?(true)
        do {
            let admitted = try await admission(); try check(ticket)
            if let expectedPreview {
                guard admitted.preparation == expectedPreview.preparation,
                      admitted.watchRuntimeEpoch == expectedPreview.watchRuntimeEpoch,
                      expectedPreview.authority.isCurrent() else { throw OwnerPracticeError.staleAuthority }
            }
            try require(admitted.authority, preparation: admitted.preparation)
            guard admitted.preparation.draft.preferences.captureMode == .videoMotionMixedReferenceV1 else {
                throw VideoMotionError.invalid("mixed preparation required")
            }
            if capture.isPreviewReady {
                // Recheck permissions, native availability and format through the existing
                // preparation path. Retire only the idle preview, never the shared capture object.
                await capture.stop()
                try check(ticket)
                guard admitted.authority.isCurrent() else { throw OwnerPracticeError.staleAuthority }
            }
            try await capture.preparePreview(); try check(ticket)
            guard admitted.authority.isCurrent() else { throw OwnerPracticeError.staleAuthority }
            let fresh = try await admission(); try check(ticket)
            guard fresh.preparation == admitted.preparation, fresh.watchRuntimeEpoch == admitted.watchRuntimeEpoch else {
                throw OwnerPracticeError.staleAuthority
            }
            try require(fresh.authority, preparation: fresh.preparation)
            let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: UUID(), preparation: fresh.preparation,
                createdAtUnixSeconds: Date().timeIntervalSince1970,
                appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "development")
            let format = try requireFormat()
            let configuration = try VideoMotionMediaConfiguration(width: format.width, height: format.height,
                framesPerSecond: format.framesPerSecond, maximumDuration: VideoMotionProtocol.phoneCaptureLimitSeconds)
            writerGeneration = UUID()
            let created = try await capture.makeWriter(base: base, binding: binding,
                authority: fresh.preparation.authority, configuration: configuration, generation: writerGeneration)
            writer = created
            try check(ticket); guard fresh.authority.isCurrent() else { throw OwnerPracticeError.staleAuthority }
            let value = try VideoMotionTransportScope(binding: binding, armGeneration: UUID(),
                phoneEpoch: phoneRuntime, watchEpoch: fresh.watchRuntimeEpoch)
            scope = value; evidence = try VideoMotionEvidence(scope: value)
            protocolState = try VideoMotionProtocol(binding: binding, armGeneration: value.armGeneration,
                phoneEpoch: value.phoneEpoch, watchEpoch: value.watchEpoch, device: .phone, armedAt: uptime())
            try await probe(ticket: ticket, permission: fresh.authority)
            try check(ticket)
            startTicker()
            return value
        } catch {
            // A suspended old arm may resume after Stop and a replacement arm. Only an arm
            // still owning its local transaction may clean up the current capture/writer.
            guard localOperation == operation else { throw error }
            lastError = error.localizedDescription
            if let writer { await writer.abort(reason: "Arm could not complete"); await writer.close() }
            writer = nil; protocolState = nil; scope = nil; evidence = nil; mappingUsable = false
            await capture.stop(reason: .interrupted("Arm could not complete"))
            onPreparationLockChanged?(false)
            throw error
        }
    }

    func receive(_ request: VideoMotionTransportRequest, work: OwnerPreparationWork) async throws -> VideoMotionControlReceipt? {
        guard let scope, request.scope == scope, let control = request.control else { throw VideoMotionError.integrity }
        guard !closed, !work.isCancelled else { throw OwnerTransportFailure.cancelled }
        let terminalControl: Bool
        switch control.message { case .stop, .cancel, .finalized: terminalControl = true; default: terminalControl = false }
        // The first Stop preempts local disk/native waits. Subsequent terminal controls
        // serialize with shutdown, so they cannot overwrite its suspended reducer update.
        if !closing {
            if case .stop = control.message { return try await acceptStop(control, work: work) }
            if case .cancel = control.message { return try await acceptStop(control, work: work) }
        }
        guard !closing || terminalControl, !ended else { throw VideoMotionError.busy }
        let ticket = generation, operation = UUID()
        try await acquire(operation, ticket: ticket, work: work, duringStop: terminalControl)
        defer { release(operation) }
        guard request.scope == self.scope, !closing || terminalControl, !ended else { throw OwnerTransportFailure.cancelled }
        let permission = try await authorization(ticket: ticket, duringStop: terminalControl)
        let receivedAt = uptime()
        if case .heartbeat = control.message {
            var candidate = try requireProtocol()
            let result = try candidate.receive(control, at: receivedAt)
            try work.commit {
                try check(ticket); guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
                try acceptPeerState(candidate, at: receivedAt)
            }
            if result.effects.contains(.stopLocalCapture) || phase == .terminal {
                scheduleStop(reason: "Finite recording or readiness limit reached")
            }
            return result.receipt
        }
        guard !work.isCancelled else { throw OwnerTransportFailure.cancelled }
        var candidate = try requireProtocol()
        let result = try candidate.receive(control, at: receivedAt)
        let beginsCapture = result.effects.contains(.beginLocalCapture)
        if beginsCapture && !capturePrepared { throw VideoMotionError.invalid("phone not armed") }
        try await retain(.control(control, result.receipt, observer: .phone), permission: permission,
                         ticket: ticket, work: work, duringStop: terminalControl)
        try check(ticket, duringStop: terminalControl)
        guard permission.isCurrent(), !work.isCancelled else { throw OwnerTransportFailure.cancelled }
        if beginsCapture {
            // Storage can outlast either deadline. The original arm owns the lease,
            // while the proposed Start owns the separate acquisition deadline.
            let now = uptime()
            guard capturePrepared, protocolState?.isArmLive(at: now) == true,
                  now >= receivedAt, try candidate.tick(at: now).isEmpty else {
                scheduleStop(reason: "Readiness changed before Start")
                throw VideoMotionError.retired
            }
        }
        try acceptPeerState(candidate, at: receivedAt)
        if beginsCapture {
            let writer = try requireWriter(), writerGeneration = self.writerGeneration
            try await capture.beginCapture(generation: writerGeneration, sampleSink: { sample in _ = writer.append(sample) })
            try check(ticket); guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        }
        if result.effects.contains(.beginCountdown) { try await updateCountdown(permission: permission, ticket: ticket) }
        if result.effects.contains(.stopLocalCapture) { scheduleStop(reason: "Watch stopped the combined recording") }
        return result.receipt
    }

    func refresh() async throws {
        guard !closed, !closing, localOperation == nil, let scope, let writer else { return }
        let operation = UUID(); localOperation = operation; defer { release(operation) }
        let ticket = generation
        do {
            let permission = try await authorization(ticket: ticket)
            var state = try requireProtocol()
            let deadlineEffects = try state.tick(at: uptime()); protocolState = state
            if goAt != nil && !canCountdown { resetCountdown() }
            if phase == .armed && !capture.isPreviewReady {
                scheduleStop(reason: "Camera preview interrupted"); return
            }
            if deadlineEffects.contains(.stopLocalCapture) || phase == .terminal {
                // A completed refresh at the cutoff must already have closed native ingress.
                // Finalization remains asynchronous and may wait for storage or the peer.
                await capture.stop(reason: .durationLimit)
                scheduleStop(reason: "Finite recording limit reached"); return
            }
            if phase == .starting || phase == .capturing {
                if !capture.isCaptureRequested { scheduleStop(reason: "Local camera or microphone stopped"); return }
                let snapshot = await writer.snapshot(); try check(ticket)
                guard permission.isCurrent(), snapshot.generation == writerGeneration else { throw OwnerPracticeError.staleAuthority }
                if let failure = snapshot.failureReason { scheduleStop(reason: failure); return }
                if state.phoneStart == nil, snapshot.acceptedVideoSamples > 0, snapshot.acceptedAudioSamples > 0,
                   let video = snapshot.firstAcceptedVideo, let audio = snapshot.firstAcceptedAudio {
                    guard video.clockEpoch == audio.clockEpoch else { throw VideoMotionError.integrity }
                    let uncertainty = ([video.hostBracket.lowerBound.ulp, video.hostBracket.upperBound.ulp,
                        video.uptimeBracket.lowerBound.ulp, video.uptimeBracket.upperBound.ulp].max() ?? Double.leastNormalMagnitude) * 8
                    let bridge = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: video.clockEpoch,
                        runtimeEpoch: scope.phoneEpoch, source: .coreMediaHost,
                        sourceBeforeSeconds: video.hostBracket.lowerBound, sourceAfterSeconds: video.hostBracket.upperBound,
                        runtimeBeforeSeconds: video.uptimeBracket.lowerBound, runtimeAfterSeconds: video.uptimeBracket.upperBound,
                        roundingUncertaintySeconds: max(uncertainty, Double.leastNormalMagnitude))
                    let phone = try VideoMotionPhoneStart(writerGeneration: writerGeneration, clockDomainID: video.clockEpoch,
                        firstVideoPTS: .init(value: video.presentationTime.value, timescale: video.presentationTime.timescale,
                                            epoch: video.presentationTime.epoch),
                        firstAudioPTS: .init(value: audio.presentationTime.value, timescale: audio.presentationTime.timescale,
                                            epoch: audio.presentationTime.epoch), firstHostTime: video.hostTime.seconds, clockBridge: bridge)
                    try await send(.phoneStarted(phone), durable: true, permission: permission, ticket: ticket)
                }
            }
            // Heartbeats keep the arm live. They must not spend the measurements
            // required after Start to cover the actual camera and Watch timestamps.
            let probeLimit = phase == .armed ? Self.armProbeLimit : VideoMotionClockMapping.maximumExchanges - 1
            if (phase != .armed || !armTimingConfirmed), observations.count < probeLimit,
               lastProbe.map({ uptime() - $0 >= (observations.count < 3 ? 2.5 : Self.probeInterval) }) ?? true {
                try await probe(ticket: ticket, permission: permission)
            }
            if phase == .armed, !armTimingConfirmed, probeOperation == nil, observations.count >= Self.armProbeLimit {
                scheduleStop(reason: "Watch timing was not confirmed. Prepare the camera again.")
                return
            }
            if lastHeartbeat.map({ uptime() - $0 >= 2 }) ?? true {
                lastHeartbeat = uptime()
                try await send(.heartbeat, durable: false, permission: permission, ticket: ticket)
            }
            // A heartbeat can establish eligibility without a durable control effect.
            try await updateCountdown(permission: permission, ticket: ticket)
        } catch {
            guard !closed, generation == ticket else { return }
            if error is OwnerTransportFailure {
                // Interactive transport loss changes peer knowledge; it never stops local capture.
                return
            }
            lastError = error.localizedDescription
            scheduleStop(reason: "Local authority, storage or timing check failed")
            throw error
        }
    }

    func stop() async { scheduleStop(reason: nil); await stopping?.value }
/// The caller fences this practice first; Core still must acquire its exclusive
/// store after this local drain. An unrelated/replacement capture is never stopped.
func drainForDeletion(practiceID: UUID) async throws {
 try Task.checkCancellation()
 guard let retainedScope = scope, retainedScope.binding.practiceID == practiceID else {
  // An arm may still be suspended before publishing scope/writer. It is not idle.
  guard localOperation == nil, writer == nil, !closing,
        !capture.isCaptureRequested, !capture.busy, !capture.isStopping else {
   throw VideoMotionError.busy
  }
  return
 }
 await stop()
 try Task.checkCancellation()
 // Stop awaits finish/abort/close, including the actual native finalizer. A
 // replacement that appeared across the await belongs to its new owner.
 guard scope == retainedScope, writer == nil, localOperation == nil, !closing,
       !capture.isCaptureRequested, !capture.busy, !capture.isStopping else {
  throw VideoMotionError.busy
 }
}
    func close() async {
        if closed { return }
        await stop(); closed = true; pendingReceipts = [:]; probeOperation = nil; ticker?.cancel(); ticker = nil
        await capture.close(); connectivity?.onVideoMotionRequest = nil
    }
    private func scheduleStop(reason: String?) {
        guard stopping == nil, !ended, writer != nil else { return }
        cancelledBeforeStart = (phase == .armed || protocolState?.endedBeforeStart == true) && !capture.isCaptureRequested
        requestedStopAt = uptime()
        closing = true; generation = UUID(); mappingUsable = false; goAt = nil; countdownRemaining = nil
        pendingReceipts = [:]; probeOperation = nil
        ticker?.cancel(); ticker = nil
        let operation = UUID(); stopPreparation = operation
        stopping = Task { [weak self] in
            guard let self else { return }; await self.finishStop(reason: reason, operation: operation)
        }
    }
    private func finishStop(reason: String?, operation: UUID) async {
        // Local stop is safety-critical and precedes disk/peer waits. Shutdown remains possible
        // when permission has just been withdrawn or protected storage is no longer writable.
        await capture.stop(reason: reason.map { .interrupted($0) } ?? .user)
        defer {
            if stopPreparation == operation { stopPreparation = nil }
            ended = true; closing = false; stopping = nil; onPreparationLockChanged?(false)
        }
        guard let scope, let writer else { return }
        let ticket = generation
        defer { release(operation) }
        do {
            try await acquire(operation, ticket: ticket, duringStop: true)
            let permission = try await authorization(ticket: ticket, duringStop: true)
            if let receivedStop {
                try await retain(.control(receivedStop.0, receivedStop.1, observer: .phone), permission: permission,
                                 ticket: ticket, duringStop: true)
            }
            // A Watch Stop can retire an idle arm before the next poll. Its
            // terminal receipt must not be followed by a backwards transition.
            let cutoffPhase: VideoMotionPhase = protocolState?.endedBeforeStart == true ? .terminal : .stopping
            try await retain(.transition(VideoMotionLocalTransition(device: .phone, phase: cutoffPhase,
                kind: .stop, timestamp: requestedStopAt ?? uptime(), reason: reason)), permission: permission,
                ticket: ticket, duringStop: true)
            // Publish the initial cutoff before admitting later terminal receipts. Their
            // real acceptance times must not precede this earlier requested-stop fact.
            stopPreparation = nil
            if observations.count < VideoMotionClockMapping.maximumExchanges {
                try? await probe(ticket: ticket, permission: permission, duringStop: true)
            }
            if localOperation != operation { try await acquire(operation, ticket: ticket, duringStop: true) }
            let fresh = try await authorization(ticket: ticket, duringStop: true)
            try await send(.stop, durable: true, permission: fresh, ticket: ticket, duringStop: true)
        } catch {
            if stopPreparation == operation { stopPreparation = nil }
            lastError = error.localizedDescription
        }
        do {
            if localOperation != operation { try await acquire(operation, ticket: ticket, duringStop: true) }
            let manifest = try await writer.finish(reason: reason)
            let permission = try await authorization(ticket: ticket, duringStop: true)
            let finalization = try VideoMotionFinalization(manifestDigest: manifest.digest,
                interrupted: reason != nil || manifest.state != .complete)
            try await send(.finalized(finalization), durable: true, permission: permission, ticket: ticket, duringStop: true)
            let fresh = try await authorization(ticket: ticket, duringStop: true)
            try await retain(.transition(VideoMotionLocalTransition(device: .phone, phase: .terminal,
                kind: .finalized, timestamp: uptime())), permission: fresh, ticket: ticket, duringStop: true)
            let verified = try await writer.performStore { store -> Bool in
                guard fresh.isCurrent(), let authority = fresh.current.authority else { throw OwnerPracticeError.staleAuthority }
                let stored = try store.readRetained(scope.binding, current: fresh.current)
                _ = try store.publish(stored.next(retention: reason == nil ? .closed : .partial, interruptionReason: reason),
                    expectedDigest: stored.digest, authority: authority)
                guard !finalization.interrupted, !manifest.segments.isEmpty else { return false }
                return try store.readRetained(scope.binding, current: fresh.current).retention == .closed &&
                    store.readMedia(scope.binding, current: fresh.current) == manifest
            }
            if verified, generation == ticket, fresh.isCurrent() { verifiedVideoDigest = finalization.manifestDigest }
        } catch { lastError = error.localizedDescription; await writer.abort(reason: "Finalization could not be verified") }
        await writer.close(); self.writer = nil
    }
    private func acceptStop(_ control: VideoMotionControlEnvelope, work: OwnerPreparationWork) async throws -> VideoMotionControlReceipt? {
        var state = try requireProtocol()
        let result = try state.receive(control, at: uptime())
        try work.commit {
            guard !closed else { throw OwnerTransportFailure.cancelled }
            protocolState = state; receivedStop = (control, result.receipt)
        }
        scheduleStop(reason: nil)
        return result.receipt
    }

    private func probe(ticket: UUID, permission: PhoneVideoMotionAuthority, duringStop: Bool = false) async throws {
        guard let connectivity, let scope, let operation = localOperation else { throw OwnerTransportFailure.unavailable }
        try check(ticket, duringStop: duringStop)
        guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        guard probeOperation == nil else { return }
        // Do not create an exchange before the actual clock has advanced beyond the
        // previous receive sample. Preserve strict ordering without adjusting timestamps.
        guard observations.last.map({ uptime() > $0.phoneReceived }) ?? true else { return }
        let reservation = UUID(); probeOperation = reservation
        // Stop/rearm can replace this reservation while the old reply is still in flight.
        defer { if probeOperation == reservation { probeOperation = nil } }
        lastProbe = uptime()
        release(operation)
        let outcome: Result<VideoMotionClockExchange, OwnerTransportFailure> = await withCheckedContinuation { continuation in
            connectivity.probeVideoMotionClock(scope, timeout: peerReplyTimeout) { continuation.resume(returning: $0) }
        }
        try await acquire(operation, ticket: ticket, duringStop: duringStop)
        let fresh = try await authorization(ticket: ticket, duringStop: duringStop)
        guard probeOperation == reservation else { throw OwnerTransportFailure.cancelled }
        let exchange = try outcome.get()
        try await retain(.clockExchange(exchange), permission: fresh, ticket: ticket, duringStop: duringStop)
        observations.append(exchange)
        let mapping: VideoMotionClockMapping
        do { mapping = try VideoMotionClockMapping(exchanges: observations) }
        catch { mappingUsable = false; resetCountdown(); return } // The raw observation remains retained.
        mappingUsable = mapping.driftPPMRange != nil
        try await retain(.clockMapping(mapping), permission: fresh, ticket: ticket, duringStop: duringStop)
        try await send(.clockMapping(mapping), durable: false, permission: fresh, ticket: ticket, duringStop: duringStop)
    }
    private func send(_ message: VideoMotionControlMessage, durable: Bool, permission: PhoneVideoMotionAuthority,
                      ticket: UUID, duringStop: Bool = false) async throws {
        guard let scope, let connectivity, let operation = localOperation else { throw OwnerTransportFailure.unavailable }
        try check(ticket, duringStop: duringStop); guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        if durable, pendingReceipts.count >= VideoMotionEvidence.maximumFacts { throw VideoMotionError.capacity }
        phoneSequence += 1
        let control = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
            armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
            sender: .phone, sequence: phoneSequence, message: message)
        var state = try requireProtocol(); let result = try state.receive(control, at: uptime())
        // A preceding native or transport wait may have crossed a deadline.
        // The reducer emits the cutoff once, even on a maintenance control.
        if !duringStop, result.effects.contains(.stopLocalCapture) {
            await capture.stop(reason: .durationLimit)
            scheduleStop(reason: "Finite recording or readiness limit reached")
            throw OwnerTransportFailure.cancelled
        }
        if durable { try await retain(.control(control, result.receipt, observer: .phone), permission: permission,
                                    ticket: ticket, duringStop: duringStop) }
        try check(ticket, duringStop: duringStop); protocolState = state
        if result.effects.contains(.beginCountdown), !duringStop { try await updateCountdown(permission: permission, ticket: ticket) }
        if durable { pendingReceipts[control.sequence] = PendingReceipt(control: control) }
        // A peer may send its next fact before acknowledging this one. Only the durable
        // local transition owns the slot; awaiting an interactive reply never does.
        release(operation)
        let outcome: Result<VideoMotionControlReceipt, OwnerTransportFailure> = await withCheckedContinuation { continuation in
            connectivity.sendVideoMotion(control, timeout: peerReplyTimeout) { continuation.resume(returning: $0) }
        }
        try await acquire(operation, ticket: ticket, duringStop: duringStop)
        let fresh = try await authorization(ticket: ticket, duringStop: duringStop)
        // A locally usable mapping alone does not establish that Watch received
        // it. A failed handoff can use the remaining calibration slot.
        if !duringStop, phase == .armed, case .clockMapping = message, mappingUsable,
           case .success(let receipt) = outcome, receipt.phase == .armed {
            armTimingConfirmed = true
        }
        if durable {
            guard var pending = pendingReceipts[control.sequence], pending.control == control else {
                throw OwnerTransportFailure.cancelled
            }
            pending.outcome = outcome; pendingReceipts[control.sequence] = pending
            try await flushReceipts(permission: fresh, ticket: ticket, duringStop: duringStop)
        } else if case .failure(let failure) = outcome { lastError = failure.localizedDescription }
    }
    private func flushReceipts(permission: PhoneVideoMotionAuthority, ticket: UUID, duringStop: Bool) async throws {
        var completed: [Int] = [], facts: [VideoMotionEvidenceFact] = []
        var failure: OwnerTransportFailure?
        // Preserve the completed prefix's original peer sequence, phase and timestamp.
        // ACKs append evidence; they never replace the current local reducer state.
        for key in pendingReceipts.keys.sorted() {
            guard let pending = pendingReceipts[key], let outcome = pending.outcome else { break }
            completed.append(key)
            switch outcome {
            case .success(let receipt): facts.append(.control(pending.control, receipt, observer: .watch))
            case .failure(let error): failure = error
            }
        }
        if !facts.isEmpty { try await retain(facts, permission: permission, ticket: ticket, duringStop: duringStop) }
        try check(ticket, duringStop: duringStop)
        for key in completed { pendingReceipts.removeValue(forKey: key) }
        if let failure { lastError = failure.localizedDescription }
    }
    private func resetCountdown() {
        goAt = nil; countdownRemaining = nil
    }
    // A new incoming control refreshes the peer timestamp. Inspect the old
    // timestamp first so a reply held across a gap cannot hide that gap.
    private func acceptPeerState(_ next: VideoMotionProtocol, at time: Double) throws {
        if goAt != nil {
            var previous = try requireProtocol()
            _ = try previous.tick(at: time)
            if !previous.canCountdown || !next.canCountdown { resetCountdown() }
        }
        protocolState = next
    }
    // Re-sample after transport or storage waits. A receipt alone cannot
    // extend peer freshness or the finite local capture window.
    private func countdownTime() throws -> Double? {
        guard !didGo, phase == .capturing else { return nil }
        let now = uptime()
        var state = try requireProtocol()
        let effects = try state.tick(at: now); protocolState = state
        if effects.contains(.stopLocalCapture) {
            scheduleStop(reason: "Finite recording limit reached"); return nil
        }
        guard canCountdown, capture.isCaptureRequested && sceneActive else { resetCountdown(); return nil }
        return now
    }
    private func updateCountdown(permission: PhoneVideoMotionAuthority, ticket: UUID) async throws {
        try check(ticket)
        guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        guard !Task.isCancelled, let now = try countdownTime() else { return }
        let kind: VideoMotionTransitionKind
        if let goAt {
            guard now >= goAt else { countdownRemaining = max(1, Int(ceil(goAt - now))); return }
            kind = .go
        } else {
            kind = .countdown
        }
        // A saved cue can outlive the healthy interval that authorized its
        // write. Reuse its original timestamp, never a second durable marker.
        let retained = evidence?.facts.contains { fact in
            if case .transition(let value) = fact { return value.device == .phone && value.kind == kind }
            return false
        } == true
        if !retained {
            let fact = try VideoMotionLocalTransition(device: .phone, phase: .capturing,
                kind: kind, timestamp: now)
            try await retain(.transition(fact), permission: permission, ticket: ticket)
        }
        try check(ticket); guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        guard !Task.isCancelled, let readyAt = try countdownTime() else { resetCountdown(); return }
        if kind == .go {
            guard let goAt, readyAt >= goAt else { resetCountdown(); return }
            didGo = true; resetCountdown()
        } else {
            goAt = readyAt + 3; countdownRemaining = 3
        }
    }
    private func retain(_ fact: VideoMotionEvidenceFact, permission: PhoneVideoMotionAuthority, ticket: UUID,
                        work: OwnerPreparationWork? = nil, duringStop: Bool = false) async throws {
        try await retain([fact], permission: permission, ticket: ticket, work: work, duringStop: duringStop)
    }
    private func retain(_ facts: [VideoMotionEvidenceFact], permission: PhoneVideoMotionAuthority, ticket: UUID,
                        work: OwnerPreparationWork? = nil, duringStop: Bool = false) async throws {
        try check(ticket, duringStop: duringStop)
        guard let scope, let writer else { throw VideoMotionError.closed }
        let next = try await writer.performStore { store in
            var retained: VideoMotionEvidence?
            let publish = {
                guard permission.isCurrent(), let authority = permission.current.authority else { throw OwnerPracticeError.staleAuthority }
                let stored = try store.readRetained(scope.binding, current: permission.current)
                var next = try stored.evidence ?? VideoMotionEvidence(scope: scope)
                guard next.scope == scope else { throw VideoMotionError.conflict }
                for fact in facts { next = try next.appending(fact) }
                if next != stored.evidence {
                    _ = try store.publish(stored.next(evidence: next), expectedDigest: stored.digest, authority: authority)
                }
                retained = next
            }
            // One caller-work commit covers the fresh read, successor validation and
            // publication. A no-op duplicate consumes the same single commit fence.
            if let work { try work.commit(publish) } else { try publish() }
            guard let retained else { throw VideoMotionError.integrity }; return retained
        }
        try check(ticket, duringStop: duringStop)
        guard permission.isCurrent() else { throw OwnerPracticeError.staleAuthority }
        self.evidence = next
    }
    private func authorization(ticket: UUID, duringStop: Bool = false) async throws -> PhoneVideoMotionAuthority {
        guard let scope else { throw VideoMotionError.closed }
        let permission = try await currentAuthority(scope.binding); try check(ticket, duringStop: duringStop)
        try require(permission, preparation: scope.binding.preparation); return permission
    }
    private func require(_ permission: PhoneVideoMotionAuthority, preparation: OwnerPreparation) throws {
        guard permission.isCurrent(), let current = permission.current.authority,
              current == preparation.authority, current.isCollectionAllowed,
              !permission.current.admissionBlocked, !permission.current.motionAccessBlocked else { throw OwnerPracticeError.staleAuthority }
    }
    private func check(_ ticket: UUID, duringStop: Bool = false) throws {
        guard !closed, ticket == generation, duringStop || (!closing && !ended && sceneActive) else { throw OwnerTransportFailure.cancelled }
    }
    private func acquire(_ operation: UUID, ticket: UUID, work: OwnerPreparationWork? = nil,
                         duringStop: Bool = false) async throws {
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(5))
        while localOperation != nil || (stopPreparation != nil && stopPreparation != operation) {
            try check(ticket, duringStop: duringStop)
            guard work?.isCancelled != true else { throw OwnerTransportFailure.cancelled }
            guard clock.now < deadline else { throw OwnerTransportFailure.timedOut }
            try await Task.sleep(for: .milliseconds(5))
        }
        try check(ticket, duringStop: duringStop)
        guard work?.isCancelled != true else { throw OwnerTransportFailure.cancelled }
        localOperation = operation
    }
    private func release(_ operation: UUID) {
        if localOperation == operation { localOperation = nil }
    }
    private func requireProtocol() throws -> VideoMotionProtocol {
        guard let protocolState else { throw VideoMotionError.closed }; return protocolState
    }
    private func requireWriter() throws -> PhoneVideoWriter { guard let writer else { throw VideoMotionError.closed }; return writer }
    private func requireFormat() throws -> PhoneVideoFormat { guard let format = capture.format else { throw PhoneVideoCaptureError.unavailable }; return format }
    private func startTicker() {
        guard automaticallyPoll else { return }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled else { return }
                try? await self.refresh()
            }
        }
    }
}

extension RecordingLibraryRepository {
    /// This is a receipt check, independent of a control ACK or the status
    /// of an unrelated transfer. Keep all archive I/O on the library actor.
    func matchesTransfer(_ scope: VideoMotionTransportScope, localVideoDigest: String,
                         finalization: VideoMotionFinalization?, permission: PhoneVideoMotionAuthority) throws -> Bool {
        let binding = scope.binding, id = binding.recordingID
        guard permission.isCurrent(), let snapshot = try ownerPractice(id),
              snapshot.receipt.practiceID == binding.practiceID, snapshot.status == .ended,
              Self.matches(snapshot, owner: permission.current.authority),
              let context = snapshot.sets.first(where: { $0.context.recordingID == id })?.context,
              context.captureMode == .videoMotionMixedReferenceV1, context.acceptedSetup == binding.preparation.draft,
              context.authorityDigest == SHA256.hash(data: try binding.preparation.authority.encoded())
                .map({ String(format: "%02x", $0) }).joined(),
              try VideoMotionStore.retainedBinding(base: base, recordingID: id, current: permission.current) == binding
        else { return false }
        let raw = try RecordingStore.inspect(root: snapshot.rawRoot, recordingID: id)
        guard raw.metadata == context.metadata, let digest = raw.verifiedManifestDigest,
              raw.finalization?.reason == .userStopped, finalization == nil || finalization?.manifestDigest == digest,
              permission.isCurrent() else { return false }
        let store = try VideoMotionStore(base: base)
        defer { store.close() }
        return try store.readRetained(binding, current: permission.current).retention == .closed &&
            store.readMedia(binding, current: permission.current).digest == localVideoDigest && permission.isCurrent()
    }
}
