import Foundation
import Testing
@testable import PadelCore

@Suite struct VideoMotionProtocolTests {
    private func envelope(_ message: VideoMotionControlMessage, binding: VideoMotionBinding,
                          sender: VideoMotionDevice = .watch, sequence: Int = 1,
                          operationID: UUID = UUID(), arm: UUID = videoTestArm,
                          phoneEpoch: UUID = videoTestPhoneRun) throws -> VideoMotionControlEnvelope {
        try VideoMotionControlEnvelope(operationID: operationID, binding: binding, armGeneration: arm,
            phoneEpoch: phoneEpoch, watchEpoch: videoTestWatchRun, sender: sender, sequence: sequence, message: message)
    }

    private func reducer(_ binding: VideoMotionBinding, device: VideoMotionDevice = .watch) throws -> VideoMotionProtocol {
        try VideoMotionProtocol(binding: binding, armGeneration: videoTestArm,
            phoneEpoch: videoTestPhoneRun, watchEpoch: videoTestWatchRun, device: device)
    }

    private func phoneFact(at time: Double = 6) throws -> VideoMotionPhoneStart {
        let domain = UUID()
        let milliseconds = Int64(time * 1_000)
        return try VideoMotionPhoneStart(writerGeneration: UUID(), clockDomainID: domain,
            firstVideoPTS: .init(value: milliseconds, timescale: 1_000, epoch: 0),
            firstAudioPTS: .init(value: milliseconds - 10, timescale: 1_000, epoch: 0), firstHostTime: time,
            clockBridge: VideoMotionClockBridge(device: .phone, sourceClockDomainID: domain, runtimeEpoch: videoTestPhoneRun,
                source: .coreMediaHost, sourceBeforeSeconds: 0, sourceAfterSeconds: 0,
                runtimeBeforeSeconds: 0, runtimeAfterSeconds: 0, roundingUncertaintySeconds: 0.000_000_001))
    }

    private func motionFact(first: Double = 6.3, last: Double = 8.3) throws -> VideoMotionMotionReady {
        try VideoMotionMotionReady(captureGeneration: UUID(), clockDomainID: recordingTestClockID,
            firstTimestamp: first, lastTimestamp: last, accelerationChunks: 1, deviceMotionChunks: 1,
            completedChunkCount: 2, manifestDigest: String(repeating: "a", count: 64),
            clockBridge: VideoMotionClockBridge(device: .watch, sourceClockDomainID: recordingTestClockID, runtimeEpoch: videoTestWatchRun,
                source: .machAbsolute(ticks: 0, numerator: 1, denominator: 1), sourceBeforeSeconds: 0, sourceAfterSeconds: 0,
                runtimeBeforeSeconds: 0, runtimeAfterSeconds: 0, roundingUncertaintySeconds: 0.000_000_001))
    }

    @Test(arguments: [VideoMotionDevice.phone, .watch])
    func longArmExpiresBeforeStartWithoutSpendingStopCapacity(device: VideoMotionDevice) throws {
        let binding = try videoTestBinding()
        let peer: VideoMotionDevice = device == .phone ? .watch : .phone
        // Local sends have no delivery guarantee. Neither they nor duplicate
        // deliveries can substitute for a fresh heartbeat from this arm's peer.
        for firstPeerBeat in [false, true] {
            var isolated = try reducer(binding, device: device)
            let beat = try envelope(.heartbeat, binding: binding, sender: peer)
            if firstPeerBeat { _ = try isolated.receive(beat, at: 10) }
            let deadline = VideoMotionProtocol.armLeaseSeconds + (firstPeerBeat ? 10 : 0)
            let local = try envelope(.heartbeat, binding: binding, sender: device)
            _ = try isolated.receive(local, at: deadline - 2)
            if firstPeerBeat {
                let replay = try isolated.receive(beat, at: deadline - 1)
                #expect(replay.receipt.acceptedAt == 10 && replay.effects.isEmpty)
            }
            let stale = try envelope(.heartbeat, binding: binding, sender: peer, sequence: 2, arm: UUID())
            #expect(throws: VideoMotionError.integrity) { try isolated.receive(stale, at: deadline - 0.5) }
            _ = try isolated.tick(at: deadline.nextDown)
            #expect(isolated.phase == .armed && isolated.isArmLive(at: deadline.nextDown))
            #expect(!isolated.isArmLive(at: deadline))
            #expect(throws: VideoMotionError.conflict) {
                try isolated.receive(envelope(.start, binding: binding, sequence: 3), at: deadline)
            }
            let late = try envelope(.heartbeat, binding: binding, sender: peer, sequence: 2)
            _ = try isolated.receive(late, at: deadline)
            #expect(isolated.endedBeforeStart)
            #expect(throws: VideoMotionError.conflict) {
                try isolated.receive(envelope(.start, binding: binding, sequence: 3), at: deadline)
            }
        }
        for asymmetric in [false, true] {
            var state = try reducer(binding, device: device)
            // Independent two-second clocks. A slow peer misses some deliveries,
            // but the next sequence still accounts for operations at the sender.
            for index in 1...128 {
                for source in [VideoMotionDevice.phone, .watch] {
                    if asymmetric && source != device && index.isMultiple(of: 3) { continue }
                    let time = Double(index * 2)
                    let beat = try envelope(.heartbeat, binding: binding, sender: source, sequence: index)
                    let initial = try state.receive(beat, at: time)
                    let replay = try state.receive(beat, at: time)
                    try #require(replay.receipt == initial.receipt && replay.effects.isEmpty)
                    if index < 128 { try #require(state.phase == .armed) }
                }
            }
            try #require(state.phase == .terminal)
            #expect(throws: (any Error).self) {
                try state.receive(envelope(.start, binding: binding, sequence: 129), at: 257)
            }
            #expect(throws: (any Error).self) {
                try state.receive(envelope(.heartbeat, binding: binding, sequence: 129), at: 258)
            }
            let late = try state.receive(envelope(.stop, binding: binding, sequence: 129), at: 400)
            #expect(late.receipt.phase == .terminal && !late.effects.contains(.beginLocalCapture))
            let fresh = try VideoMotionProtocol(binding: binding, armGeneration: UUID(),
                phoneEpoch: videoTestPhoneRun, watchEpoch: videoTestWatchRun, device: device, armedAt: 401)
            #expect(fresh.phase == .armed)
        }
    }

    @Test(arguments: [VideoMotionDevice.phone, .watch])
    func lastAdmissibleStartRetainsFullCaptureAndBothFinalizations(device: VideoMotionDevice) throws {
        let binding = try videoTestBinding()
        var state = try reducer(binding, device: device)
        let mapping = try videoTestClockMapping()
        _ = try state.receive(envelope(.clockMapping(mapping), binding: binding, sender: .phone), at: 10.1)
        for index in 1...127 {
            let time = 10 + Double(index * 2)
            _ = try state.receive(envelope(.heartbeat, binding: binding, sender: .phone, sequence: index + 1), at: time)
            _ = try state.receive(envelope(.heartbeat, binding: binding, sequence: index), at: time)
        }
        // 255 unique operations, then Start. Keep both heartbeats and the
        // complete set of remaining five-second timing revisions in budget.
        let start = try state.receive(envelope(.start, binding: binding, sequence: 128), at: 265)
        #expect(start.effects.contains(device == .phone ? .beginLocalCapture : .requestPhoneStart))
        _ = try state.receive(envelope(.phoneStarted(phoneFact(at: 265)), binding: binding,
            sender: .phone, sequence: 129), at: 265.1)
        _ = try state.receive(envelope(.motionReady(motionFact(first: 265.4, last: 265.6)),
            binding: binding, sequence: 129), at: 265.5)
        var phone = 129, watch = 129, clocks = mapping.exchanges
        for second in 1...132 {
            let time = 265 + Double(second)
            if second.isMultiple(of: 2) {
                phone += 1
                _ = try state.receive(envelope(.heartbeat, binding: binding, sender: .phone, sequence: phone), at: time)
                watch += 1
                _ = try state.receive(envelope(.heartbeat, binding: binding, sequence: watch), at: time)
            }
            if second.isMultiple(of: 5) {
                clocks.append(try videoTestClockExchange(at: time))
                phone += 1
                _ = try state.receive(envelope(.clockMapping(.init(exchanges: clocks)), binding: binding,
                    sender: .phone, sequence: phone), at: time + 0.03)
            }
            if second == 5 { try #require(state.canCountdown) }
            if second < 120 { try #require(state.phase == .capturing) }
        }
        #expect(state.phase == .stopping)
        let final = try VideoMotionFinalization(manifestDigest: String(repeating: "b", count: 64), interrupted: false)
        for source in [VideoMotionDevice.phone, .watch] {
            let sequence = source == .phone ? phone : watch
            _ = try state.receive(envelope(.stop, binding: binding, sender: source, sequence: sequence + 1), at: 398)
        }
        for source in [VideoMotionDevice.phone, .watch] {
            let sequence = source == .phone ? phone : watch
            _ = try state.receive(envelope(.finalized(final), binding: binding, sender: source, sequence: sequence + 2), at: 399)
        }
        #expect(state.phase == .terminal && state.localFinalization == final && state.peerFinalization == final)
        #expect(VideoMotionProtocol.maximumOperations == 512)
    }

    @Test func unexpectedControlBurstCannotConsumeStopAndFinalizationReserve() throws {
        let binding = try videoTestBinding()
        var state = try reducer(binding, device: .phone)
        _ = try state.receive(envelope(.start, binding: binding), at: 0)
        _ = try state.receive(envelope(.phoneStarted(phoneFact()), binding: binding, sender: .phone), at: 6)
        for sequence in 2...503 {
            _ = try state.receive(envelope(.heartbeat, binding: binding, sequence: sequence), at: 7)
        }
        #expect(throws: VideoMotionError.capacity) {
            try state.receive(envelope(.heartbeat, binding: binding, sequence: 504), at: 8)
        }
        let stop = try state.receive(envelope(.stop, binding: binding, sequence: 505), at: 9)
        #expect(stop.effects.contains(.stopLocalCapture))
        let final = try VideoMotionFinalization(manifestDigest: String(repeating: "c", count: 64), interrupted: false)
        _ = try state.receive(envelope(.finalized(final), binding: binding, sequence: 506), at: 10)
        _ = try state.receive(envelope(.stop, binding: binding, sender: .phone, sequence: 2), at: 11)
        _ = try state.receive(envelope(.finalized(final), binding: binding, sender: .phone, sequence: 3), at: 12)
        #expect(state.phase == .terminal && state.localFinalization == final && state.peerFinalization == final)
    }

    @Test func exactEnvelopeRoundTripAndStrictVersionIdentityLimits() throws {
        let binding = try videoTestBinding(), message = try envelope(.start, binding: binding)
        let bytes = try message.encoded()
        #expect(try VideoMotionControlEnvelope.decode(bytes) == message)
        let unknown = try ownerTestResealed(bytes, domain: "PSLVideoMotionControl1") { $0["schemaVersion"] = 2 }
        #expect(throws: (any Error).self) { try VideoMotionControlEnvelope.decode(unknown) }
        #expect(throws: (any Error).self) { try VideoMotionControlEnvelope.decode(Data([32]) + bytes) }
        #expect(throws: (any Error).self) {
            try VideoMotionControlEnvelope.decode(Data(repeating: 0, count: VideoMotionControlEnvelope.maximumBytes + 1))
        }
        var state = try reducer(binding)
        for invalid in [try envelope(.start, binding: videoTestBinding()),
                        try envelope(.start, binding: binding, arm: UUID()),
                        try envelope(.start, binding: binding, phoneEpoch: UUID())] {
            #expect(throws: (any Error).self) { try state.receive(invalid, at: 0) }
        }
        #expect(state.phase == .armed)
    }

    @Test func duplicateOperationReturnsOriginalReceiptWithoutRepeatingEffects() throws {
        let binding = try videoTestBinding(), start = try envelope(.start, binding: binding)
        var state = try reducer(binding)
        let accepted = try state.receive(start, at: 0)
        #expect(accepted.effects == [.requestPhoneStart])
        let repeated = try state.receive(start, at: 1)
        #expect(repeated.receipt == accepted.receipt && repeated.effects.isEmpty)
        #expect(throws: (any Error).self) {
            try state.receive(envelope(.stop, binding: binding, operationID: start.operationID), at: 2)
        }
        #expect(throws: (any Error).self) {
            try state.receive(envelope(.heartbeat, binding: binding, sequence: 1), at: 2)
        }
    }

    @Test func countdownRequiresBothNativeFactsCompletedMotionAndUsableMapping() throws {
        let binding = try videoTestBinding()
        var state = try reducer(binding)
        _ = try state.receive(envelope(.start, binding: binding), at: 0)
        #expect(!state.canCountdown)
        let phone = try state.receive(envelope(.phoneStarted(phoneFact()), binding: binding,
            sender: .phone, sequence: 1), at: 7)
        #expect(phone.effects.contains(.beginLocalCapture))
        #expect(!state.canCountdown)
        _ = try state.receive(envelope(.motionReady(motionFact()), binding: binding, sequence: 2), at: 9)
        #expect(!state.canCountdown)
        let ready = try state.receive(envelope(.clockMapping(videoTestClockMapping()), binding: binding,
            sender: .phone, sequence: 2), at: 11)
        #expect(state.canCountdown)
        #expect(ready.effects.filter { $0 == .beginCountdown }.count == 1)
        let heartbeat = try state.receive(envelope(.heartbeat, binding: binding, sender: .phone, sequence: 3), at: 12)
        #expect(!heartbeat.effects.contains(.beginCountdown))
        #expect(throws: (any Error).self) {
            try VideoMotionMotionReady(captureGeneration: UUID(), clockDomainID: UUID(), firstTimestamp: 1,
                lastTimestamp: 2, accelerationChunks: 1, deviceMotionChunks: 0, completedChunkCount: 1,
                manifestDigest: String(repeating: "a", count: 64))
        }
        #expect(throws: (any Error).self) {
            try VideoMotionMotionReady(captureGeneration: UUID(), clockDomainID: UUID(), firstTimestamp: 1,
                lastTimestamp: 2, accelerationChunks: 1, deviceMotionChunks: 1, completedChunkCount: 1,
                manifestDigest: String(repeating: "a", count: 64))
        }
    }

    @Test func linkLossKeepsAlreadyRunningLocalCaptureAndDoesNotReplayStart() throws {
        let binding = try videoTestBinding(), start = try envelope(.start, binding: binding)
        var state = try reducer(binding, device: .phone)
        #expect(try state.receive(start, at: 0).effects == [.beginLocalCapture])
        _ = try state.receive(envelope(.phoneStarted(phoneFact()), binding: binding, sender: .phone), at: 7)
        let loss = try state.tick(at: 20)
        #expect(state.phase == .capturing && state.peerStatus == .unknown)
        #expect(!loss.contains(.stopLocalCapture) && !state.canCountdown)
        #expect(try state.receive(start, at: 21).effects.isEmpty)
        #expect(!state.canCountdown)
        #expect(try state.tick(at: 131).contains(.stopLocalCapture) == false)
        #expect(try state.tick(at: 132).contains(.stopLocalCapture))
        #expect(state.phase == .stopping)

        var watch = try reducer(binding)
        _ = try watch.receive(start, at: 0)
        _ = try watch.receive(envelope(.phoneStarted(phoneFact()), binding: binding, sender: .phone), at: 7)
        _ = try watch.receive(envelope(.motionReady(motionFact()), binding: binding, sequence: 2), at: 9)
        #expect(try watch.tick(at: 126).isEmpty)
        #expect(watch.phase == .capturing && watch.peerStatus == .unknown && !watch.canCountdown)
        #expect(try watch.tick(at: 127).contains(.stopLocalCapture))
    }

    @Test func stopIsImmediateLocalWhileMissingPeerReplyStaysUnknown() throws {
        let binding = try videoTestBinding()
        var state = try reducer(binding, device: .phone)
        _ = try state.receive(envelope(.start, binding: binding), at: 0)
        _ = try state.receive(envelope(.phoneStarted(phoneFact()), binding: binding, sender: .phone), at: 7)
        let stopped = try state.receive(envelope(.stop, binding: binding, sender: .phone, sequence: 2), at: 8)
        #expect(stopped.effects.contains(.stopLocalCapture) && stopped.effects.contains(.requestPeerStop))
        #expect(state.phase == .stopping)
        _ = try state.tick(at: 13)
        #expect(state.stopAcknowledgmentOverdue)
        let final = try VideoMotionFinalization(manifestDigest: String(repeating: "b", count: 64), interrupted: true)
        _ = try state.receive(envelope(.finalized(final), binding: binding, sender: .phone, sequence: 3), at: 14)
        #expect(state.phase == .terminal && state.stopAcknowledgmentOverdue)
        #expect(throws: (any Error).self) {
            try state.receive(envelope(.start, binding: binding, sequence: 2), at: 15)
        }
    }

    @Test func cancelBeforeCaptureAndStartupTimeoutFenceDelayedStarts() throws {
        let binding = try videoTestBinding()
        var cancelled = try reducer(binding)
        _ = try cancelled.receive(envelope(.cancel, binding: binding), at: 0)
        #expect(cancelled.phase == .terminal)
        #expect(throws: (any Error).self) {
            try cancelled.receive(envelope(.start, binding: binding, sequence: 2), at: 1)
        }
        var timedOut = try reducer(binding)
        _ = try timedOut.receive(envelope(.start, binding: binding), at: 0)
        _ = try timedOut.tick(at: 12)
        #expect(timedOut.phase == .terminal)
        let late = try timedOut.receive(envelope(.phoneStarted(phoneFact()), binding: binding, sender: .phone), at: 13)
        #expect(!late.effects.contains(.beginLocalCapture) && !timedOut.canCountdown)
        #expect(throws: (any Error).self) { try timedOut.tick(at: 11) }
    }
}
