import Darwin
import Foundation
import Observation
import PadelCore

nonisolated struct WatchVideoMotionAuthority: Sendable {
    let current: OwnerChannelSnapshot
    let isCurrent: @Sendable () -> Bool
    let commit: @Sendable (() throws -> Void) throws -> Void
}

/// One owner-bound reservation. Native evidence comes from the actual recorder and checked files.
/// Interactive peer loss never substitutes for local Stop or revokes an admitted local set.
@MainActor @Observable final class WatchVideoMotionCoordinator {
    private(set) var scope: VideoMotionTransportScope?
    private(set) var lastError: String?
    private(set) var countdownRemaining: Int?
    private(set) var didGo = false
    var phoneStart: VideoMotionPhoneStart? { protocolState?.phoneStart }
    var peerStatus: VideoMotionPeerStatus { protocolState?.peerStatus ?? .unknown }
    var phase: VideoMotionPhase? { ended ? .terminal : protocolState?.phase }
    var canStart: Bool { canStart(at: uptime()) }
    private func canStart(at time: Double) -> Bool {
        guard !closed, !closing, !deletionDraining, localOperation == nil, phase == .armed, let scope,
              protocolState?.clockMapping?.driftPPMRange != nil,
              protocolState?.isArmLive(at: time) == true else { return false }
        return recorder?.canStartVideoMotion(scope) == true
    }
    var canCountdown: Bool { !closed && !closing && !ended && protocolState?.canCountdown == true }
    @ObservationIgnored private weak var recorder: WatchRecorderModel?
    private let owner: OwnerCaptureCoordinator
    private let connectivity: RecordingConnectivity
    private let worker: WatchVideoMotionWorker
    private let uptime: () -> Double
    private let automaticallyPoll: Bool
    private let afterMotionInspection: (@MainActor () async -> Void)?
    private var protocolState: VideoMotionProtocol?
    private var evidence: VideoMotionEvidence?
    private var generation = UUID()
    private var sequence = 0
    private var localOperation: UUID?
    @ObservationIgnored private var pendingReceipts: [Int: PendingReceipt] = [:]
    private struct PendingReceipt {
        let control: VideoMotionControlEnvelope
        var outcome: Result<VideoMotionControlReceipt, OwnerTransportFailure>?
    }
    private var closing = false
    private var closed = false
    private var ended = false
private var deletionDraining = false
private var drainedScope: VideoMotionTransportScope?
    private var lastHeartbeat: Double?
    private var goAt: Double?
    private var ticker: Task<Void, Never>?
    private var stopping: Task<Void, Never>?

    init(base: URL, recorder: WatchRecorderModel, owner: OwnerCaptureCoordinator,
         connectivity: RecordingConnectivity, uptime: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime },
         automaticallyPoll: Bool = true, afterMotionInspection: (@MainActor () async -> Void)? = nil) {
        self.recorder = recorder; self.owner = owner; self.connectivity = connectivity
        self.uptime = uptime; self.automaticallyPoll = automaticallyPoll
        self.afterMotionInspection = recorder.allowsVideoMotionTestSeams ? afterMotionInspection : nil
        worker = WatchVideoMotionWorker(base: base)
        recorder.attachVideoMotion(self)
        connectivity.onVideoMotionRequest = { [weak self] request, work in
            guard let self else { throw OwnerTransportFailure.cancelled }
            return try await self.receive(request, work: work)
        }
    }
    isolated deinit { ticker?.cancel(); stopping?.cancel() }

    func requestStart() {
        let ticket = generation, requestedAt = uptime()
        Task { [weak self] in
            guard let self, self.generation == ticket else { return }
            do { try await self.start(at: requestedAt) }
            catch {
                guard !self.closed, self.generation == ticket else { return }
                self.lastError = error.localizedDescription
            }
        }
    }
    func start() async throws { try await start(at: uptime()) }
    private func start(at requestedAt: Double) async throws {
        guard canStart(at: requestedAt), let scope else { throw OwnerCaptureFailure.physicalCheck }
        let operation = UUID(); localOperation = operation; defer { release(operation) }
        let ticket = generation
        let permission = try await authorize(ticket: ticket, requireAcceptance: true)
        guard recorder?.canStartVideoMotion(scope) == true else { throw OwnerCaptureFailure.physicalCheck }
        try await send(.start, permission: permission, ticket: ticket, durable: true, startRequestedAt: requestedAt)
    }

    // Permission and engine admission can outlast the local acquisition window
    // even if the periodic refresh has not run. Never retire a replacement arm.
    func checkMotionStart(for requestedScope: VideoMotionTransportScope) throws {
        guard scope == requestedScope, !closed, !closing, !ended, !deletionDraining,
              var state = protocolState, state.phase == .starting, state.phoneStart != nil,
              state.motionReady == nil else { throw OwnerCaptureFailure.stale }
        guard try state.tick(at: uptime()).isEmpty else {
            scheduleStop(reason: "Watch motion acquisition deadline reached")
            throw OwnerCaptureFailure.stale
        }
    }

    func receive(_ request: VideoMotionTransportRequest, work: OwnerPreparationWork) async throws -> VideoMotionControlReceipt? {
        let terminalControl: Bool
        if let control = request.control {
            switch control.message { case .stop, .cancel, .finalized: terminalControl = true; default: terminalControl = false }
        } else { terminalControl = false }
        let discovering = request.control == nil && (scope == nil || ended)
guard !closed, !closing || terminalControl, !deletionDraining || terminalControl,
      request.scope != drainedScope, !work.isCancelled else { throw VideoMotionError.busy }
        let receiveGeneration = generation, operation = UUID()
        try await acquire(operation, ticket: receiveGeneration, work: work, duringStop: terminalControl || discovering)
        defer { release(operation) }
guard !closing || terminalControl, !deletionDraining || terminalControl,
      request.scope != drainedScope else { throw OwnerTransportFailure.cancelled }
        if request.control == nil, scope == nil || ended {
            guard request.scope.armGeneration != scope?.armGeneration,
                  request.scope.watchEpoch == owner.generations.runtimeGeneration,
                  request.scope.binding.preparation.draft.preferences.captureMode == .videoMotionMixedReferenceV1 else {
                throw OwnerCaptureFailure.stale
            }
            let permission = try await owner.videoMotionAuthority(for: request.scope.binding, requireAcceptance: true)
            guard !work.isCancelled else { throw OwnerTransportFailure.cancelled }
            let proposedEvidence = try VideoMotionEvidence(scope: request.scope)
            let proposedProtocol = try VideoMotionProtocol(binding: request.scope.binding, armGeneration: request.scope.armGeneration,
                phoneEpoch: request.scope.phoneEpoch, watchEpoch: request.scope.watchEpoch, device: .watch, armedAt: uptime())
            // This durable reservation is also the shared deletion inventory, even if no raw set starts.
            try await worker.create(request.scope.binding, permission: permission, work: work)
            // create used the request's single commit gate. A later cancellation leaves only
            // the retained reservation; it must not create an armed local session.
            guard !closed, !closing, generation == receiveGeneration, !work.isCancelled, permission.isCurrent() else {
                throw OwnerCaptureFailure.stale
            }
            generation = UUID(); scope = request.scope; ended = false; lastError = nil; didGo = false
            sequence = 0; lastHeartbeat = nil; countdownRemaining = nil; goAt = nil; pendingReceipts = [:]
            evidence = proposedEvidence; protocolState = proposedProtocol
            startTicker()
            return nil
        }
        guard request.scope == scope, !ended || terminalControl else { throw OwnerCaptureFailure.stale }
        let ticket = generation
        let permission = try await authorize(ticket: ticket,
            requireAcceptance: !terminalControl && (phase == .armed || phase == .starting), duringStop: terminalControl)
        guard let control = request.control else {
            try work.commit {
                try check(ticket)
                guard permission.isCurrent(), phase != .armed || protocolState?.isArmLive(at: uptime()) == true else {
                    throw OwnerCaptureFailure.stale
                }
            }
            return nil
        }
        let receivedAt = uptime()
        var state = try requiredProtocol()
        let result = try state.receive(control, at: receivedAt)
        if case .heartbeat = control.message {
            try work.commit {
                try check(ticket); guard permission.isCurrent() else { throw OwnerCaptureFailure.stale }
                try acceptPeerState(state, at: receivedAt)
            }
            if result.effects.contains(.stopLocalCapture) || phase == .terminal {
                scheduleStop(reason: "Finite recording or readiness limit reached")
            }
            return result.receipt
        }
        var facts: [VideoMotionEvidenceFact] = []
        if case .clockMapping(let mapping) = control.message {
            let retained = Set((evidence?.facts ?? []).compactMap { fact -> UUID? in
                if case .clockExchange(let value) = fact { return value.id }; return nil
            })
            facts += mapping.exchanges.filter { !retained.contains($0.id) }.map { .clockExchange($0) }
            facts.append(.clockMapping(mapping))
        }
        facts.append(.control(control, result.receipt, observer: .watch))
        try await retain(facts, permission: permission, ticket: ticket, work: work, duringStop: terminalControl)
        try check(ticket, duringStop: terminalControl)
        guard permission.isCurrent(), !work.isCancelled else { throw OwnerCaptureFailure.stale }
        if result.effects.contains(.beginLocalCapture) {
            // The proposed proof starts a new local clock. Check the original
            // wait for that proof through persistence before accepting it.
            var waiting = try requiredProtocol()
            let now = uptime()
            guard now >= receivedAt, try waiting.tick(at: now).isEmpty else {
                scheduleStop(reason: "Startup expired before Watch motion could start")
                throw OwnerCaptureFailure.stale
            }
        }
        try acceptPeerState(state, at: receivedAt)
        if result.effects.contains(.beginLocalCapture) {
            guard let scope, let recorder else { throw VideoMotionError.closed }
            do { try recorder.startVideoMotion(scope) }
            catch { scheduleStop(reason: "Watch preparation changed before motion could start"); throw error }
        }
        if result.effects.contains(.stopLocalCapture) || phase == .terminal { scheduleStop(reason: nil) }
        if result.effects.contains(.beginCountdown) { try await updateCountdown(permission: permission, ticket: ticket) }
        return result.receipt
    }

    func refresh() async throws {
guard !closed, !closing, !deletionDraining, localOperation == nil, let scope else { return }
        let operation = UUID(); localOperation = operation; defer { release(operation) }
        let ticket = generation
        do {
            let permission = try await authorize(ticket: ticket, requireAcceptance: phase == .armed || phase == .starting)
            var state = try requiredProtocol()
            let effects = try state.tick(at: uptime()); protocolState = state
            if goAt != nil && !canCountdown { resetCountdown() }
            if effects.contains(.stopLocalCapture) || phase == .terminal {
                scheduleStop(reason: "Finite recording or readiness limit reached"); return
            }
            if state.phoneStart != nil {
                guard let recorder else { throw VideoMotionError.closed }
                if recorder.state.isTerminal {
                    scheduleStop(reason: recorder.state == .saved ? nil : "Local motion capture ended incompletely"); return
                }
                if state.motionReady == nil,
                   let fact = try await recorder.videoMotionReadiness(scope, afterInspection: afterMotionInspection) {
                    try check(ticket); guard permission.isCurrent() else { throw OwnerCaptureFailure.stale }
                    try await send(.motionReady(fact), permission: permission, ticket: ticket, durable: true)
                }
            }
            if lastHeartbeat.map({ uptime() - $0 >= 2 }) ?? true {
                lastHeartbeat = uptime()
                try await send(.heartbeat, permission: permission, ticket: ticket, durable: false)
            }
            // A heartbeat can establish eligibility without a durable control effect.
            try await updateCountdown(permission: permission, ticket: ticket)
        } catch {
            if error is OwnerTransportFailure { return }
            lastError = error.localizedDescription; scheduleStop(reason: "Local authority or recording evidence is unavailable")
            throw error
        }
    }
    func stop() async { scheduleStop(reason: nil); await stopping?.value }
/// Local resource closure only: the caller retains the practice admission fence
/// and Core's exclusive acquisition still guards deletion against other owners.
func drainForDeletion(practiceID: UUID) async throws {
 try Task.checkCancellation()
 guard !deletionDraining else { throw VideoMotionError.busy }
 let retainedScope = scope
 let matching = retainedScope?.binding.practiceID == practiceID
 if !matching {
  // Never stop an unrelated live scope just to free this global sidecar lease.
  guard !closing, localOperation == nil, retainedScope == nil || ended else {
   throw VideoMotionError.busy
  }
  if retainedScope != nil, let recorder,
     recorder.state != .ready && !recorder.state.isTerminal { throw VideoMotionError.busy }
 }
 deletionDraining = true
 defer { deletionDraining = false }
 if matching { await stop() }
 try Task.checkCancellation()
 let ticket = generation, operation = UUID()
 try await acquire(operation, ticket: ticket, duringStop: true)
 defer { release(operation) }
 guard scope == retainedScope else { throw VideoMotionError.busy }
 if let retainedScope {
  guard let recorder else { throw OwnerCaptureFailure.resourcesOpen }
  try await recorder.drainVideoMotionForDeletion(retainedScope)
 }
 try Task.checkCancellation()
 try check(ticket, duringStop: true)
 guard scope == retainedScope else { throw VideoMotionError.busy }
 // Keep the local mutation slot until the worker's queue has drained and the
 // store is actually closed. Late same-recording work must not reopen it.
 await worker.releaseStore(retiring: matching ? retainedScope?.binding.recordingID : nil)
 if matching {
  drainedScope = retainedScope; generation = UUID(); pendingReceipts = [:]
 }
 try Task.checkCancellation()
}
    func close() async {
        if closed { return }
        await stop(); closed = true; pendingReceipts = [:]; ticker?.cancel(); ticker = nil
        connectivity.onVideoMotionRequest = nil; await worker.close()
    }
    private func scheduleStop(reason: String?) {
        guard stopping == nil, !ended, scope != nil else { return }
        if protocolState?.endedBeforeStart == true {
            lastError = "Readiness ended. Prepare the camera again on iPhone."
        }
        // Close native ingress now, before disk publication or an interactive peer reply can suspend.
        recorder?.stopVideoMotion(reason: reason)
        closing = true; generation = UUID(); pendingReceipts = [:]; goAt = nil; countdownRemaining = nil
        ticker?.cancel(); ticker = nil
        stopping = Task { [weak self] in guard let self else { return }; await self.finishStop(reason: reason) }
    }
    private func finishStop(reason: String?) async {
        defer { ended = true; closing = false; stopping = nil }
        guard let scope else { return }
        let ticket = generation, operation = UUID()
        defer { release(operation) }
        do {
            try await acquire(operation, ticket: ticket, duringStop: true)
            let permission = try await authorize(ticket: ticket, requireAcceptance: false, duringStop: true)
            try await send(.stop, permission: permission, ticket: ticket, durable: true, duringStop: true)
            if let finalization = try await recorder?.videoMotionFinalization(scope) {
                let fresh = try await authorize(ticket: ticket, requireAcceptance: false, duringStop: true)
                try await send(.finalized(finalization), permission: fresh, ticket: ticket, durable: true, duringStop: true)
                try await retain([.transition(VideoMotionLocalTransition(device: .watch, phase: .terminal,
                    kind: .finalized, timestamp: uptime()))], permission: fresh, ticket: ticket, duringStop: true)
                try await worker.finish(scope.binding, permission: fresh,
                    reason: reason ?? (finalization.interrupted ? "Raw motion recording is partial" : nil))
            } else {
                try await retain([.transition(VideoMotionLocalTransition(device: .watch, phase: .terminal,
                    kind: .phase, timestamp: uptime(), reason: reason ?? "No finalized Watch motion recording"))],
                    permission: permission, ticket: ticket, duringStop: true)
                try await worker.finish(scope.binding, permission: permission, reason: reason ?? "No finalized Watch motion recording")
            }
        } catch { lastError = error.localizedDescription }
    }
    private func send(_ message: VideoMotionControlMessage, permission: WatchVideoMotionAuthority,
                      ticket: UUID, durable: Bool, duringStop: Bool = false, startRequestedAt: Double? = nil) async throws {
        guard let scope, let operation = localOperation else { throw VideoMotionError.closed }
        try check(ticket, duringStop: duringStop); guard permission.isCurrent() else { throw OwnerCaptureFailure.stale }
        if durable, pendingReceipts.count >= VideoMotionEvidence.maximumFacts { throw VideoMotionError.capacity }
        sequence += 1
        let control = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
            armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
            sender: .watch, sequence: sequence, message: message)
        var state = try requiredProtocol()
        // Authorization and storage both consume the budget that began at the tap.
        let issuedAt = uptime()
        let result = try state.receive(control, at: startRequestedAt ?? issuedAt)
        if case .start = message {
            guard let startRequestedAt, issuedAt >= startRequestedAt,
                  protocolState?.isArmLive(at: issuedAt) == true,
                  try state.tick(at: issuedAt).isEmpty else {
                scheduleStop(reason: "Readiness changed before Start")
                throw OwnerCaptureFailure.stale
            }
        }
        // A preceding native or transport wait may have crossed a deadline.
        // The reducer emits the cutoff once, even on a maintenance control.
        if !duringStop, result.effects.contains(.stopLocalCapture) {
            scheduleStop(reason: "Finite recording or readiness limit reached")
            throw OwnerTransportFailure.cancelled
        }
        if durable { try await retain([.control(control, result.receipt, observer: .watch)], permission: permission,
            ticket: ticket, duringStop: duringStop) }
        try check(ticket, duringStop: duringStop)
        if case .start = message {
            // Storage can outlast either the original arm lease or the
            // proposed Start's independent acquisition deadline.
            let now = uptime()
            guard recorder?.canStartVideoMotion(scope) == true, permission.isCurrent(),
                  protocolState?.isArmLive(at: now) == true,
                  now >= issuedAt, try state.tick(at: now).isEmpty else {
                scheduleStop(reason: "Readiness changed before Start")
                throw OwnerCaptureFailure.stale
            }
        }
        protocolState = state
        if result.effects.contains(.beginCountdown), !duringStop { try await updateCountdown(permission: permission, ticket: ticket) }
        if durable { pendingReceipts[control.sequence] = PendingReceipt(control: control) }
        // The local transition is durable before sending. A peer can deliver its proof before
        // answering this request, so no transport wait may own the local mutation slot.
        release(operation)
        let outcome: Result<VideoMotionControlReceipt, OwnerTransportFailure> = await withCheckedContinuation { continuation in
            connectivity.sendVideoMotion(control) { continuation.resume(returning: $0) }
        }
        try await acquire(operation, ticket: ticket, duringStop: duringStop)
        let fresh = try await authorize(ticket: ticket, requireAcceptance: false, duringStop: duringStop)
        if durable {
            guard var pending = pendingReceipts[control.sequence], pending.control == control else {
                throw OwnerTransportFailure.cancelled
            }
            pending.outcome = outcome; pendingReceipts[control.sequence] = pending
            try await flushReceipts(permission: fresh, ticket: ticket, duringStop: duringStop)
        } else if case .failure(let failure) = outcome { lastError = failure.localizedDescription }
    }
    private func flushReceipts(permission: WatchVideoMotionAuthority, ticket: UUID, duringStop: Bool) async throws {
        var completed: [Int] = [], facts: [VideoMotionEvidenceFact] = []
        var failure: OwnerTransportFailure?
        // Keep original peer timestamps and sequences. A later completed reply waits for the
        // earlier result (or its explicit transport failure), rather than inventing a new time.
        for key in pendingReceipts.keys.sorted() {
            guard let pending = pendingReceipts[key], let outcome = pending.outcome else { break }
            completed.append(key)
            switch outcome {
            case .success(let receipt): facts.append(.control(pending.control, receipt, observer: .phone))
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
            var previous = try requiredProtocol()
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
        var state = try requiredProtocol()
        let effects = try state.tick(at: now); protocolState = state
        if effects.contains(.stopLocalCapture) {
            scheduleStop(reason: "Finite recording limit reached"); return nil
        }
        guard canCountdown, recorder?.state == .recording && !deletionDraining else { resetCountdown(); return nil }
        return now
    }
    private func updateCountdown(permission: WatchVideoMotionAuthority, ticket: UUID) async throws {
        try check(ticket)
        guard permission.isCurrent() else { throw OwnerCaptureFailure.stale }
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
            if case .transition(let value) = fact { return value.device == .watch && value.kind == kind }
            return false
        } == true
        if !retained {
            let fact = try VideoMotionLocalTransition(device: .watch, phase: .capturing,
                kind: kind, timestamp: now)
            try await retain([.transition(fact)], permission: permission, ticket: ticket)
        }
        try check(ticket); guard permission.isCurrent() else { throw OwnerCaptureFailure.stale }
        guard !Task.isCancelled, let readyAt = try countdownTime() else { resetCountdown(); return }
        if kind == .go {
            guard let goAt, readyAt >= goAt else { resetCountdown(); return }
            didGo = true; resetCountdown()
        } else {
            goAt = readyAt + 3; countdownRemaining = 3
        }
    }
    private func retain(_ facts: [VideoMotionEvidenceFact], permission: WatchVideoMotionAuthority, ticket: UUID,
                        work: OwnerPreparationWork? = nil, duringStop: Bool = false) async throws {
        try check(ticket, duringStop: duringStop)
        guard let scope else { throw VideoMotionError.closed }
        let next = try await worker.publish(facts, scope: scope, permission: permission, work: work)
        try check(ticket, duringStop: duringStop); guard permission.isCurrent() else { throw OwnerCaptureFailure.stale }
        evidence = next
    }
    private func authorize(ticket: UUID, requireAcceptance: Bool, duringStop: Bool = false) async throws -> WatchVideoMotionAuthority {
        guard let scope else { throw VideoMotionError.closed }
        let permission = try await owner.videoMotionAuthority(for: scope.binding, requireAcceptance: requireAcceptance)
        try check(ticket, duringStop: duringStop); return permission
    }
    private func check(_ ticket: UUID, duringStop: Bool = false) throws {
        guard !closed, ticket == generation, duringStop || (!closing && !ended) else { throw OwnerTransportFailure.cancelled }
    }
    private func acquire(_ operation: UUID, ticket: UUID, work: OwnerPreparationWork? = nil,
                         duringStop: Bool = false) async throws {
        let clock = ContinuousClock(), deadline = clock.now.advanced(by: .seconds(5))
        while localOperation != nil {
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
    private func requiredProtocol() throws -> VideoMotionProtocol {
        guard let protocolState else { throw VideoMotionError.closed }; return protocolState
    }
    private func startTicker() {
        guard automaticallyPoll else { return }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self else { return }; try? await self.refresh()
            }
        }
    }
    nonisolated static func measureClockBridge(runtimeEpoch: UUID, sourceClockDomainID: UUID) throws -> VideoMotionClockBridge {
        var ratio = mach_timebase_info_data_t()
        guard mach_timebase_info(&ratio) == KERN_SUCCESS, ratio.numer > 0, ratio.denom > 0 else { throw VideoMotionError.integrity }
        let before = ProcessInfo.processInfo.systemUptime
        let ticks = mach_absolute_time()
        let after = ProcessInfo.processInfo.systemUptime
        let source = Double(ticks) * Double(ratio.numer) / Double(ratio.denom) / 1_000_000_000
        let uncertainty = ([source.ulp, before.ulp, after.ulp].max() ?? Double.leastNormalMagnitude) * 16
        return try VideoMotionClockBridge(device: .watch, sourceClockDomainID: sourceClockDomainID,
            runtimeEpoch: runtimeEpoch, source: .machAbsolute(ticks: ticks, numerator: ratio.numer, denominator: ratio.denom),
            sourceBeforeSeconds: source.nextDown, sourceAfterSeconds: source.nextUp,
            runtimeBeforeSeconds: before, runtimeAfterSeconds: after, roundingUncertaintySeconds: uncertainty)
    }
}

/// The exclusive sidecar store remains off MainActor. Publication runs under the owner ingress fence.
private nonisolated final class WatchVideoMotionWorker: @unchecked Sendable {
 private let queue = DispatchQueue(label: "PadelStrokeLab.watch-video-evidence", qos: .userInitiated)
 private let base: URL
 private var store: VideoMotionStore?
 private var closed = false
 private var retiredRecordingID: UUID?
 init(base: URL) { self.base = base }
 private func run<T: Sendable>(_ binding: VideoMotionBinding, permission: WatchVideoMotionAuthority,
 work: OwnerPreparationWork? = nil,
 _ body: @escaping @Sendable (VideoMotionStore) throws -> T) async throws -> T {
 try await withCheckedThrowingContinuation { continuation in
 queue.async { [self] in
 do {
 guard !closed else { throw VideoMotionError.closed }
 guard retiredRecordingID != binding.recordingID else { throw OwnerCaptureFailure.stale }
 var result: T?
 let authorized = {
 try permission.commit {
 guard permission.current.authority == binding.preparation.authority else { throw OwnerCaptureFailure.stale }
 // Admission/work validation must precede even lazy lease acquisition. A
 // stale callback cannot retain a fresh global lease after deletion drain.
 if self.store == nil { self.store = try VideoMotionStore(base: self.base) }
 result = try body(self.store!)
 }
 }
 if let work { try work.commit(authorized) } else { try authorized() }
 guard let result else { throw VideoMotionError.integrity }
 continuation.resume(returning: result)
 } catch { continuation.resume(throwing: error) }
 }
 }
 }
 func create(_ binding: VideoMotionBinding, permission: WatchVideoMotionAuthority, work: OwnerPreparationWork) async throws {
 try await run(binding, permission: permission, work: work) { store in
 guard let authority = permission.current.authority else { throw OwnerCaptureFailure.stale }
 _ = try store.create(binding, authority: authority)
 }
 }
 func publish(_ facts: [VideoMotionEvidenceFact], scope: VideoMotionTransportScope,
 permission: WatchVideoMotionAuthority, work: OwnerPreparationWork?) async throws -> VideoMotionEvidence {
 try await run(scope.binding, permission: permission, work: work) { store in
 let current = try store.readRetained(scope.binding, current: permission.current)
 var next = try current.evidence ?? VideoMotionEvidence(scope: scope)
 guard next.scope == scope else { throw VideoMotionError.conflict }
 for fact in facts { next = try next.appending(fact) }
 if next != current.evidence {
 try store.publishRetained(current.next(evidence: next), expectedDigest: current.digest, current: permission.current)
 }
 return next
 }
 }
 func finish(_ binding: VideoMotionBinding, permission: WatchVideoMotionAuthority, reason: String?) async throws {
 try await run(binding, permission: permission) { store in
 let current = try store.readRetained(binding, current: permission.current)
 try store.publishRetained(current.next(retention: reason == nil ? .closed : .partial, interruptionReason: reason),
 expectedDigest: current.digest, current: permission.current)
 }
 }
 func releaseStore(retiring recordingID: UUID?) async {
 await withCheckedContinuation { continuation in
 queue.async { [self] in
 if let recordingID { retiredRecordingID = recordingID }
 store?.close(); store = nil
 continuation.resume()
 }
 }
 }
 func close() async {
 await withCheckedContinuation { continuation in
 queue.async { [self] in store?.close(); store = nil; closed = true; continuation.resume() }
 }
 }
}
