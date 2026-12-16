import Foundation
import Testing
@testable import PadelCore

@Suite struct VideoMotionEvidenceTests {
    private struct OriginalEvidence: Codable {
        let schemaVersion: Int
        let scope: VideoMotionTransportScope
        let facts: [VideoMotionEvidenceFact]
    }

    @Test(arguments: ["zero", "negative", "future", "tooMany", "controlCount", "controlID", "controlReceipt", "sameID"])
    func fullClockSeriesRejectsResealedInvalidReferences(mutation: String) throws {
        let scope = try scope(videoTestBinding())
        let exchanges = try [1.0, 4, 7].map { time in
            try VideoMotionClockExchange(phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                phoneSent: time, watchReceived: time + 0.25, watchSent: time + 0.25, phoneReceived: time + 0.125)
        }
        let mapping = try VideoMotionClockMapping(exchanges: Array(exchanges.prefix(2)))
        let command = try control(scope, message: .clockMapping(mapping), sender: .phone)
        let reply = try receipt(command, phase: .armed)
        let value = try retained(scope, [.clockExchange(exchanges[0]), .clockExchange(exchanges[1]),
            .clockMapping(mapping), .control(command, reply, observer: .watch), .clockExchange(exchanges[2])])
        let bytes = try value.encoded()
        let envelope = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let body = try #require(envelope["body"] as? [String: Any])
        let facts = try #require(body["facts"] as? [[String: Any]])
        var reference = try #require(facts[2]["mapping"] as? [String: Any])
        var observed = try #require(facts[3]["mappedControl"] as? [String: Any])
        let unchanged = try ownerTestResealed(bytes, domain: "PSLVideoMotionEvidence1") { _ in }
        #expect(unchanged == bytes)
        switch mutation {
        case "zero": reference["count"] = 0
        case "negative": reference["count"] = -1
        case "future": reference["count"] = 3
        case "tooMany": reference["count"] = VideoMotionClockMapping.maximumExchanges + 1
        case "controlCount": observed["count"] = 1
        case "controlID": observed["operationID"] = UUID().uuidString
        case "sameID":
            // One exchange is a valid supported prefix on its own. The
            // unchanged control receipt commits to two under this exact ID.
            reference["count"] = 1
        default:
            var receipt = try #require(observed["receipt"] as? [String: Any])
            receipt["messageDigest"] = String(repeating: "a", count: 64)
            observed["receipt"] = receipt
        }
        let damaged = try ownerTestResealed(bytes, domain: "PSLVideoMotionEvidence1") { body in
            var changed = facts
            changed[2]["mapping"] = reference
            changed[3]["mappedControl"] = observed
            body["facts"] = changed
        }
        #expect(throws: (any Error).self) { try VideoMotionEvidence.decode(damaged) }
    }

    @Test(arguments: [VideoMotionDevice.phone, .watch])
    func fullClockSeriesRetainsTerminalControlsAndArchive(device: VideoMotionDevice) throws {
        let fixture = try VideoMotionG1Fixture()
        let scope = try scope(fixture.binding)
        let base = device == .phone ? fixture.phoneBase : fixture.watchBase
        let channel = device == .phone ? fixture.phone : fixture.watch
        var exchanges: [VideoMotionClockExchange] = [], expected: [VideoMotionEvidenceFact] = []
        var phoneSequence = 0, watchSequence = 0
        let origin = 123_456.123_456_789
        func observed(_ message: VideoMotionControlMessage, sender: VideoMotionDevice,
                      phase: VideoMotionPhase, at time: Double, both: Bool = false) throws {
            if sender == .phone { phoneSequence += 1 } else { watchSequence += 1 }
            let control = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: sender, sequence: sender == .phone ? phoneSequence : watchSequence, message: message)
            for observer in both ? [VideoMotionDevice.phone, .watch] : [device] {
                let receipt = try VideoMotionControlReceipt(operationID: control.operationID,
                    messageDigest: RecordingChunkCodec.digest(control.encoded()), phase: phase,
                    acceptedAt: time + (observer == .watch ? 0.25 : 0))
                expected.append(.control(control, receipt, observer: observer))
            }
        }
        let phoneDomain = UUID(), watchDomain = UUID()
        let phoneBridge = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: phoneDomain,
            runtimeEpoch: scope.phoneEpoch, source: .coreMediaHost, sourceBeforeSeconds: 100, sourceAfterSeconds: 100,
            runtimeBeforeSeconds: 100, runtimeAfterSeconds: 100, roundingUncertaintySeconds: 1e-9)
        let watchBridge = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: watchDomain,
            runtimeEpoch: scope.watchEpoch, source: .machAbsolute(ticks: 100_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 100, sourceAfterSeconds: 100, runtimeBeforeSeconds: 100, runtimeAfterSeconds: 100,
            roundingUncertaintySeconds: 1e-9)
        let pts = try VideoMotionMediaTimestamp(value: 6_000, timescale: 1_000, epoch: 0)
        var original: VideoMotionEvidence?
        for index in 0..<32 {
            let sent = origin + Double(index) * 3.567_891_234
            let exchange = try VideoMotionClockExchange(phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                phoneSent: sent, watchReceived: sent + 0.260_123_456, watchSent: sent + 0.261_098_765,
                phoneReceived: sent + 0.024_567_891)
            exchanges.append(exchange)
            let mapping = try VideoMotionClockMapping(exchanges: exchanges)
            expected += [.clockExchange(exchange), .clockMapping(mapping)]
            if device == .watch {
                try observed(.clockMapping(mapping), sender: .phone, phase: index < 3 ? .armed : .capturing, at: sent + 0.03)
            }
            if index == 1 {
                let bytes = try OwnerCanonical.encode(OriginalEvidence(schemaVersion: 1, scope: scope, facts: expected),
                    domain: "PSLVideoMotionEvidence1", limit: VideoMotionEvidence.maximumBytes)
                let historical = try VideoMotionEvidence.decode(bytes)
                #expect(try historical.encoded() == bytes)
                original = historical
            }
            if index == 2 {
                try observed(.start, sender: .watch, phase: .starting, at: sent + 0.1, both: true)
                try observed(.phoneStarted(.init(writerGeneration: UUID(), clockDomainID: phoneDomain,
                    firstVideoPTS: pts, firstAudioPTS: pts, firstHostTime: sent + 0.15, clockBridge: phoneBridge)),
                    sender: .phone, phase: .starting, at: sent + 0.2, both: true)
                try observed(.motionReady(.init(captureGeneration: UUID(), clockDomainID: watchDomain,
                    firstTimestamp: sent + 0.5, lastTimestamp: sent + 1.5, accelerationChunks: 2, deviceMotionChunks: 2,
                    completedChunkCount: 4, manifestDigest: String(repeating: "e", count: 64), clockBridge: watchBridge)),
                    sender: .watch, phase: .capturing, at: sent + 1.6, both: true)
            }
            if index == 3 {
                expected.append(.transition(try .init(device: device, phase: .capturing, kind: .countdown, timestamp: sent + 0.5)))
                expected.append(.transition(try .init(device: device, phase: .capturing, kind: .go, timestamp: sent + 3.5)))
            }
        }
        let historical = try #require(original)
        let oldBytes = try historical.encoded()
        let end = origin + 112
        try observed(.stop, sender: .watch, phase: .stopping, at: end, both: true)
        try observed(.stop, sender: .phone, phase: .stopping, at: end + 0.1, both: true)
        for (i, sender) in [VideoMotionDevice.watch, .phone].enumerated() {
            try observed(.finalized(.init(manifestDigest: String(repeating: "f", count: 64), interrupted: false)),
                         sender: sender, phase: .terminal, at: end + 1 + Double(i), both: true)
        }
        expected.append(.transition(try .init(device: device, phase: .terminal, kind: .finalized, timestamp: end + 3)))
        let expanded = try OwnerCanonical.encode(OriginalEvidence(schemaVersion: 1, scope: scope, facts: expected),
            domain: "PSLVideoMotionEvidence1", limit: 1_048_576)
        print("F5 \(device) original \(expanded.count) bytes, \(expected.count) facts")
        if device == .watch { #expect(expanded.count > VideoMotionEvidence.maximumBytes) }
        var current = historical
        for fact in expected.dropFirst(historical.facts.count) { current = try current.appending(fact) }
        try current.requireSuccessor(of: historical)
        #expect(try historical.encoded() == oldBytes)
        let retained = try current.encoded()
        let decoded = try VideoMotionEvidence.decode(retained)
        #expect(decoded.facts == expected)
        #expect(decoded.phase(for: device) == .terminal)
        #expect(try decoded.encoded() == retained)
        #expect(retained.count < VideoMotionEvidence.maximumBytes && expected.count < VideoMotionEvidence.maximumFacts)
        let store = try VideoMotionStore(base: base)
        let initial = try store.read(fixture.binding), old = try initial.next(evidence: historical)
        try store.publish(old, expectedDigest: initial.digest, authority: fixture.authority)
        let final = try old.next(retention: .closed, evidence: decoded)
        try store.publish(final, expectedDigest: old.digest, authority: fixture.authority)
        let stored = try store.read(fixture.binding)
        let bytes = try stored.encoded()
        print("F5 \(device) retained \(retained.count) bytes, nested session \(bytes.count) bytes")
        #expect(stored.evidence?.facts == expected && bytes.count <= VideoMotionSession.maximumBytes)
        store.close()
        let archive = try VideoMotionArchive.prepare(base: base, binding: fixture.binding, raw: nil,
            includeMedia: false, allowPartial: true, current: { try channel.readSnapshot() })
        let readback = try VideoMotionArchive.inspect(archive.url)
        let last = try #require(readback.entries.first { $0.name == "session/revision-000003.json" })
        #expect(last.sha256 == RecordingChunkCodec.digest(bytes) && last.byteCount == bytes.count)
    }

    private func scope(_ binding: VideoMotionBinding) throws -> VideoMotionTransportScope {
        try .init(binding: binding, armGeneration: videoTestArm,
                  phoneEpoch: videoTestPhoneRun, watchEpoch: videoTestWatchRun)
    }
    private func control(_ scope: VideoMotionTransportScope, message: VideoMotionControlMessage = .start,
                         sequence: Int = 1, sender: VideoMotionDevice = .watch) throws -> VideoMotionControlEnvelope {
        try .init(operationID: UUID(), binding: scope.binding, armGeneration: scope.armGeneration,
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch, sender: sender, sequence: sequence, message: message)
    }
    private func receipt(_ control: VideoMotionControlEnvelope, phase: VideoMotionPhase = .starting) throws -> VideoMotionControlReceipt {
        VideoMotionControlReceipt(operationID: control.operationID,
            messageDigest: RecordingChunkCodec.digest(try control.encoded()), phase: phase, acceptedAt: 1)
    }

    @Test func nilEvidencePreservesHistoricalCanonicalBytesAndNewHistoryOnlyAppends() throws {
        let binding = try videoTestBinding(), original = try VideoMotionSession(binding: binding)
        let bytes = try original.encoded(), decoded = try VideoMotionSession.decode(bytes)
        let decodedBytes = try decoded.encoded()
        #expect(decoded.evidence == nil && decoded == original && decodedBytes == bytes)
        let envelope = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let body = try #require(envelope["body"] as? [String: Any]); #expect(body["evidence"] == nil)
        let empty = try VideoMotionEvidence(scope: scope(binding)), command = try control(empty.scope)
        let first = try empty.appending(.control(command, receipt(command), observer: .phone))
        let recorded = try original.next(evidence: first)
        let originalDigest = try original.digest
        #expect(recorded.binding == binding && recorded.previousDigest == originalDigest)
        #expect(try VideoMotionSession.decode(recorded.encoded()) == recorded)
        #expect(throws: (any Error).self) { try recorded.next(evidence: empty) }
        #expect(throws: (any Error).self) {
            try recorded.next(evidence: VideoMotionEvidence(scope: scope(videoTestBinding())))
        }
        #expect(try recorded.next().evidence == first)
    }

    @Test func exactDuplicateControlIsIdempotentConflictingReceiptAndForeignScopeFail() throws {
        let scope = try scope(videoTestBinding()), empty = try VideoMotionEvidence(scope: scope)
        let command = try control(scope), fact = try VideoMotionEvidenceFact.control(command, receipt(command), observer: .phone)
        let once = try empty.appending(fact)
        #expect(try once.appending(fact) == once && once.facts.count == 1)
        #expect(throws: (any Error).self) {
            try once.appending(.control(command, receipt(command, phase: .capturing), observer: .phone))
        }
        let other = try control(self.scope(videoTestBinding()))
        #expect(throws: (any Error).self) { try once.appending(.control(other, receipt(other), observer: .phone)) }
        let altered = VideoMotionControlReceipt(operationID: command.operationID,
            messageDigest: String(repeating: "a", count: 64), phase: .starting, acceptedAt: 1)
        #expect(throws: (any Error).self) { try empty.appending(.control(command, altered, observer: .phone)) }
        #expect(try VideoMotionEvidence.decode(once.encoded()) == once)
        let unknown = try ownerTestResealed(once.encoded(), domain: "PSLVideoMotionEvidence1") { $0["schemaVersion"] = 2 }
        #expect(throws: (any Error).self) { try VideoMotionEvidence.decode(unknown) }
    }

    @Test func observationsMustBeRetainedBeforeDerivedMappingAndEpochsMustMatch() throws {
        var evidence = try VideoMotionEvidence(scope: scope(videoTestBinding()))
        let mapping = try videoTestClockMapping()
        #expect(throws: (any Error).self) { try evidence.appending(.clockMapping(mapping)) }
        for exchange in mapping.exchanges { evidence = try evidence.appending(.clockExchange(exchange)) }
        evidence = try evidence.appending(.clockMapping(mapping))
        #expect(try evidence.appending(.clockMapping(mapping)) == evidence)
        #expect(throws: (any Error).self) {
            try evidence.appending(.clockExchange(videoTestClockExchange(at: 15, watchEpoch: UUID())))
        }
        #expect(try VideoMotionEvidence.decode(evidence.encoded()) == evidence)
    }

    @Test func nativeClockBridgeRetainsMeasuredBracketsAndMachTimebaseWithoutAssumingZeroOffset() throws {
        let source = UUID()
        let bridge = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: source, runtimeEpoch: videoTestWatchRun,
            source: .machAbsolute(ticks: 100_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 100, sourceAfterSeconds: 100,
            runtimeBeforeSeconds: 200.01, runtimeAfterSeconds: 200.03, roundingUncertaintySeconds: 0.000_000_001)
        #expect(bridge.offsetRange.contains(100.02) && !bridge.offsetRange.contains(0))
        #expect(bridge.offsetRange.lowerBound < 100.01 && bridge.offsetRange.upperBound > 100.03)
        var evidence = try VideoMotionEvidence(scope: scope(videoTestBinding()))
        evidence = try evidence.appending(.clockBridge(bridge))
        #expect(try VideoMotionEvidence.decode(evidence.encoded()) == evidence)
        #expect(throws: (any Error).self) {
            try VideoMotionClockBridge(device: .watch, sourceClockDomainID: source, runtimeEpoch: videoTestWatchRun,
                source: .machAbsolute(ticks: 100, numerator: 1, denominator: 0), sourceBeforeSeconds: 100,
                sourceAfterSeconds: 100, runtimeBeforeSeconds: 200, runtimeAfterSeconds: 201, roundingUncertaintySeconds: 0.001)
        }
        #expect(throws: (any Error).self) {
            try VideoMotionClockBridge(device: .phone, sourceClockDomainID: source, runtimeEpoch: videoTestPhoneRun,
                source: .coreMediaHost, sourceBeforeSeconds: 1, sourceAfterSeconds: 2,
                runtimeBeforeSeconds: 3, runtimeAfterSeconds: 4, roundingUncertaintySeconds: .nan)
        }
    }

    @Test func terminalDeviceCannotReviveAndLocalObservationsRemainMonotonic() throws {
        var evidence = try VideoMotionEvidence(scope: scope(videoTestBinding()))
        let command = try control(evidence.scope)
        evidence = try evidence.appending(.control(command, receipt(command), observer: .phone))
        let ended = try VideoMotionLocalTransition(device: .phone, phase: .terminal, kind: .stop, timestamp: 2)
        evidence = try evidence.appending(.transition(ended))
        #expect(evidence.phase(for: .phone) == .terminal)
        #expect(throws: (any Error).self) {
            try evidence.appending(.transition(VideoMotionLocalTransition(device: .phone, phase: .capturing, kind: .go, timestamp: 3)))
        }
        #expect(throws: (any Error).self) {
            try evidence.appending(.transition(VideoMotionLocalTransition(device: .phone, phase: .terminal, kind: .finalized, timestamp: 1)))
        }
        let delayed = try control(evidence.scope, sequence: 2)
        #expect(throws: (any Error).self) { try evidence.appending(.control(delayed, receipt(delayed), observer: .phone)) }
    }

    @Test func evidenceHistoryIsBoundedAndGoIsNotAFreeStandingClaim() throws {
        var evidence = try VideoMotionEvidence(scope: scope(videoTestBinding()))
        #expect(throws: (any Error).self) {
            try evidence.appending(.transition(VideoMotionLocalTransition(device: .phone, phase: .capturing, kind: .go, timestamp: 1)))
        }
        for index in 0..<VideoMotionEvidence.maximumFacts {
            evidence = try evidence.appending(.transition(VideoMotionLocalTransition(device: .phone, phase: .armed,
                kind: .phase, timestamp: Double(index))))
        }
        #expect(throws: (any Error).self) {
            try evidence.appending(.transition(VideoMotionLocalTransition(device: .phone, phase: .armed,
                kind: .phase, timestamp: Double(VideoMotionEvidence.maximumFacts))))
        }
        #expect(throws: (any Error).self) {
            try VideoMotionEvidence.decode(Data(repeating: 0, count: VideoMotionEvidence.maximumBytes + 1))
        }
    }
}


extension VideoMotionEvidenceTests {
    private func readyFacts(phoneSourceOffset: Double = 0, watchSourceOffset: Double = 0) throws
        -> (VideoMotionTransportScope, [VideoMotionEvidenceFact]) {
        let scope = try scope(videoTestBinding()), phoneSource = UUID(), watchSource = UUID()
        func observed(_ message: VideoMotionControlMessage, sender: VideoMotionDevice, sequence: Int,
                      phase: VideoMotionPhase, at time: Double) throws -> VideoMotionEvidenceFact {
            let command = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: sender, sequence: sequence, message: message)
            let receipt = VideoMotionControlReceipt(operationID: command.operationID,
                messageDigest: RecordingChunkCodec.digest(try command.encoded()), phase: phase, acceptedAt: time)
            return .control(command, receipt, observer: .phone)
        }
        let phone = try VideoMotionPhoneStart(writerGeneration: UUID(), clockDomainID: phoneSource,
            firstVideoPTS: .init(value: 6_000, timescale: 1_000, epoch: 0),
            firstAudioPTS: .init(value: 5_990, timescale: 1_000, epoch: 0), firstHostTime: 6 + phoneSourceOffset)
        let motion = try VideoMotionMotionReady(captureGeneration: UUID(), clockDomainID: watchSource,
            firstTimestamp: 6.3 + watchSourceOffset, lastTimestamp: 8.3 + watchSourceOffset,
            accelerationChunks: 1, deviceMotionChunks: 1, completedChunkCount: 2,
            manifestDigest: String(repeating: "a", count: 64))
        let mapping = try videoTestClockMapping()
        var facts: [VideoMotionEvidenceFact] = [
            try observed(.start, sender: .watch, sequence: 1, phase: .starting, at: 1),
            try observed(.phoneStarted(phone), sender: .phone, sequence: 1, phase: .starting, at: 6),
            try observed(.motionReady(motion), sender: .watch, sequence: 2, phase: .capturing, at: 9)]
        facts += mapping.exchanges.map { .clockExchange($0) }; facts.append(.clockMapping(mapping))
        facts.append(.clockBridge(try VideoMotionClockBridge(device: .phone,
            sourceClockDomainID: phoneSource, runtimeEpoch: scope.phoneEpoch, source: .coreMediaHost,
            sourceBeforeSeconds: phoneSourceOffset, sourceAfterSeconds: phoneSourceOffset,
            runtimeBeforeSeconds: 0, runtimeAfterSeconds: 0, roundingUncertaintySeconds: 0.000_000_001)))
        facts.append(.clockBridge(try VideoMotionClockBridge(device: .watch,
            sourceClockDomainID: watchSource, runtimeEpoch: scope.watchEpoch,
            source: .machAbsolute(ticks: UInt64(watchSourceOffset * 1_000_000_000), numerator: 1, denominator: 1),
            sourceBeforeSeconds: watchSourceOffset, sourceAfterSeconds: watchSourceOffset,
            runtimeBeforeSeconds: 0, runtimeAfterSeconds: 0, roundingUncertaintySeconds: 0.000_000_001)))
        return (scope, facts)
    }

    private func retained(_ scope: VideoMotionTransportScope, _ facts: [VideoMotionEvidenceFact]) throws -> VideoMotionEvidence {
        try facts.reduce(VideoMotionEvidence(scope: scope)) { try $0.appending($1) }
    }

    @Test func supportedGoRequiresEveryNativeAndClockFactThenCannotRepeatOrRevive() throws {
        let (scope, facts) = try readyFacts()
        let countdown = try VideoMotionEvidenceFact.transition(VideoMotionLocalTransition(device: .phone,
            phase: .capturing, kind: .countdown, timestamp: 10.04))
        let go = try VideoMotionEvidenceFact.transition(VideoMotionLocalTransition(device: .phone,
            phase: .capturing, kind: .go, timestamp: 10.05))
        let ready = try retained(scope, facts)
        #expect(throws: (any Error).self) { try ready.appending(go) }
        let running = try ready.appending(countdown).appending(go)
        #expect(running.phase(for: .phone) == .capturing)
        #expect(try running.appending(go) == running)
        #expect(try VideoMotionEvidence.decode(running.encoded()) == running)
        let anotherGo = try VideoMotionEvidenceFact.transition(VideoMotionLocalTransition(device: .phone,
            phase: .capturing, kind: .go, timestamp: 10.06))
        #expect(throws: (any Error).self) { try running.appending(anotherGo) }
        let ended = try running.appending(.transition(VideoMotionLocalTransition(device: .phone,
            phase: .terminal, kind: .stop, timestamp: 11)))
        #expect(ended.phase(for: .phone) == .terminal)
        #expect(throws: (any Error).self) { try ended.appending(anotherGo) }
        let lateStart = try control(scope, sequence: 3)
        let lateReceipt = VideoMotionControlReceipt(operationID: lateStart.operationID,
            messageDigest: RecordingChunkCodec.digest(try lateStart.encoded()), phase: .starting, acceptedAt: 12)
        #expect(throws: (any Error).self) { try ended.appending(.control(lateStart, lateReceipt, observer: .phone)) }
        // Independently omit phone append, durable motion, mapping, phone bridge, and Watch bridge.
        for omitted in [1, 2, 6, 7, 8] {
            let incomplete = try retained(scope, facts.enumerated().filter { $0.offset != omitted }.map(\.element))
            #expect(throws: (any Error).self) { try incomplete.appending(countdown) }
        }
    }

    @Test func supportedGoConvertsMeasuredNonzeroSourceOffsetsBeforeMappingCoverage() throws {
        let (scope, facts) = try readyFacts(phoneSourceOffset: 100, watchSourceOffset: 200)
        let ready = try retained(scope, facts)
        let countdown = try ready.appending(.transition(VideoMotionLocalTransition(device: .phone,
            phase: .capturing, kind: .countdown, timestamp: 10.04)))
        let running = try countdown.appending(.transition(VideoMotionLocalTransition(device: .phone,
            phase: .capturing, kind: .go, timestamp: 10.05)))
        #expect(running.phase(for: .phone) == .capturing)
    }

    @Test func bridgeRejectsWrongRuntimeAndMachTicksOutsideStatedSourceBracket() throws {
        let scope = try scope(videoTestBinding()), empty = try VideoMotionEvidence(scope: scope)
        let forged = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: UUID(), runtimeEpoch: UUID(),
            source: .machAbsolute(ticks: 100_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 100, sourceAfterSeconds: 100,
            runtimeBeforeSeconds: 200, runtimeAfterSeconds: 200, roundingUncertaintySeconds: 0.000_000_001)
        #expect(throws: (any Error).self) { try empty.appending(.clockBridge(forged)) }
        #expect(throws: (any Error).self) {
            try VideoMotionClockBridge(device: .watch, sourceClockDomainID: UUID(), runtimeEpoch: scope.watchEpoch,
                source: .machAbsolute(ticks: 101_000_000_000, numerator: 1, denominator: 1),
                sourceBeforeSeconds: 100, sourceAfterSeconds: 100,
                runtimeBeforeSeconds: 200, runtimeAfterSeconds: 200, roundingUncertaintySeconds: 0.000_000_001)
        }
    }
}


extension VideoMotionEvidenceTests {
    @Test func nilEvidencePreservesFrozenPreEvidenceSessionBytes() throws {
        // Generated from public APIs in isolated source archive, before this field existed.
        // Source commit: ce9fde847bf158e0df3af219edf442c0780b0d77
        // Old VideoMotionSession.swift SHA256: 152819b7909f67e9569b99b407bd37cdd28ee8c1e99193ebcbc824be40bebd08.
        // Fixture SHA256: 967a0c24892713490b39c551e3c1a40dbd88f8d4a4259bff8c508ab1ff752775.
        let bytes = Data(#"{"body":{"annotations":[],"binding":{"appBuild":"synthetic-8","createdAtUnixSeconds":1800000000,"preparation":{"authority":"eyJib2R5Ijp7ImF0dGVzdHNXYXRjaEFjY291bnRPd25lciI6dHJ1ZSwiY29sbGVjdGlvbkFsbG93ZWQiOnRydWUsImNvbnNlbnRHZW5lcmF0aW9uIjoxLCJoZWFydFJhdGVDb25zZW50Ijp0cnVlLCJsYXN0RGVjaXNpb24iOnsiYWNrbm93bGVkZ2VzV2l0aGRyYXdhbCI6ZmFsc2UsImNvbmZpcm1lZEF0VW5peFNlY29uZHMiOjE4MDAwMDAwMDAsImV4cGVjdGVkQ29uc2VudEdlbmVyYXRpb24iOjAsImV4cGVjdGVkUmV2aXNpb24iOjAsImlkIjoiNDQ0NDQ0NDQtNDQ0NC00NDQ0LTQ0NDQtNDQ0NDQ0NDQ0NDQ0IiwiaW5jbHVkZXNIZWFydFJhdGUiOnRydWUsImtpbmQiOiJlbnJvbGwiLCJvYnNlcnZlZFdpdGhkcmF3YWxCYXJyaWVyIjowLCJvd25lcklEIjoiMTExMTExMTEtMTExMS0xMTExLTExMTEtMTExMTExMTExMTExIiwicGhvbmVFcG9jaCI6IjIyMjIyMjIyLTIyMjItMjIyMi0yMjIyLTIyMjIyMjIyMjIyMiIsInBvbGljeURpZ2VzdCI6IjdiYjhjNjVlMTQwNzhmYTJjYjE2MjE0NDkwMDU0NDhhYmQxZTQ1MDg0OGVhZGVkYWYzYTY2NDdlODk3NzY5ZGQiLCJ3YXRjaEVwb2NoIjoiMzMzMzMzMzMtMzMzMy0zMzMzLTMzMzMtMzMzMzMzMzMzMzMzIn0sIm93bmVySUQiOiIxMTExMTExMS0xMTExLTExMTEtMTExMS0xMTExMTExMTExMTEiLCJwaG9uZUVwb2NoIjoiMjIyMjIyMjItMjIyMi0yMjIyLTIyMjItMjIyMjIyMjIyMjIyIiwicG9saWN5RGlnZXN0IjoiN2JiOGM2NWUxNDA3OGZhMmNiMTYyMTQ0OTAwNTQ0OGFiZDFlNDUwODQ4ZWFkZWRhZjNhNjY0N2U4OTc3NjlkZCIsInBvbGljeVZlcnNpb24iOjEsInJldmlzaW9uIjoxLCJzY2hlbWFWZXJzaW9uIjoxLCJzdHVkeUlEIjoiUFNMLU9XTkVSLUZILUJILTEiLCJ1c2VkRGVjaXNpb25JRHMiOlsiNDQ0NDQ0NDQtNDQ0NC00NDQ0LTQ0NDQtNDQ0NDQ0NDQ0NDQ0Il0sIndhdGNoRXBvY2giOiIzMzMzMzMzMy0zMzMzLTMzMzMtMzMzMy0zMzMzMzMzMzMzMzMiLCJ3aXRoZHJhd2FsQmFycmllciI6MH0sInNoYTI1NiI6IjY2NDFlYjYwNmNlNTkyN2RmZDlmY2M1OTkwMzA3YjY3YjBiYzQ2M2E2YjdiYTc3MWRlM2NlYWEwNmU4MjAwYWQifQ==","draft":{"canonicalDigest":"39790c825277d2838d85a53700050b5886d307b532d3c9931f238a550b9f0de9","captureMode":"videoMotionMixedReferenceV1","currentRacketArm":"right","intendedDrill":"otherUnclassified","originInstallationEpoch":"22222222-2222-2222-2222-222222222222","preparationID":"88888888-8888-8888-8888-888888888888","revision":1,"usualHand":"right"},"practiceID":"55555555-5555-5555-5555-555555555555"},"recordingID":"A0000000-0000-0000-0000-000000000002","schemaVersion":1,"sessionID":"A0000000-0000-0000-0000-000000000001"},"retention":"reserved","revision":1,"schemaVersion":1},"sha256":"82605eb498a30f8f1bad44b445ea760c3f04cc76529fe1813544d0dbc4ca5dd1"}"#.utf8)
        #expect(RecordingChunkCodec.digest(bytes) == "967a0c24892713490b39c551e3c1a40dbd88f8d4a4259bff8c508ab1ff752775")
        let decoded = try VideoMotionSession.decode(bytes)
        #expect(decoded.evidence == nil && decoded.revision == 1)
        #expect(try decoded.encoded() == bytes)
        #expect(try VideoMotionSession(binding: decoded.binding).encoded() == bytes)
    }
}

extension VideoMotionEvidenceTests {
    @Test func missingStartReplyRetainsExactLaterMotionReceiptWithoutInventingStart() throws {
        let scope = try scope(videoTestBinding())
        var watch = try VideoMotionProtocol(binding: scope.binding, armGeneration: scope.armGeneration,
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch, device: .watch)
        var phone = try VideoMotionProtocol(binding: scope.binding, armGeneration: scope.armGeneration,
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch, device: .phone)
        let start = try control(scope)
        let localStart = try VideoMotionEvidenceFact.control(start, watch.receive(start, at: 1).receipt, observer: .watch)
        let lost = try VideoMotionEvidenceFact.control(start, phone.receive(start, at: 1.1).receipt, observer: .phone)
        let phoneID = UUID(), watchID = UUID()
        let pts = try VideoMotionMediaTimestamp(value: 120, timescale: 100, epoch: 0)
        let phoneBridge = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: phoneID,
            runtimeEpoch: scope.phoneEpoch, source: .coreMediaHost, sourceBeforeSeconds: 1, sourceAfterSeconds: 1,
            runtimeBeforeSeconds: 1, runtimeAfterSeconds: 1, roundingUncertaintySeconds: 0.000_001)
        let watchBridge = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: watchID,
            runtimeEpoch: scope.watchEpoch, source: .machAbsolute(ticks: 1_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 1, sourceAfterSeconds: 1, runtimeBeforeSeconds: 1, runtimeAfterSeconds: 1,
            roundingUncertaintySeconds: 0.000_001)
        func phoneProof(_ bridge: VideoMotionClockBridge?) throws -> VideoMotionControlEnvelope {
            try control(scope, message: .phoneStarted(.init(writerGeneration: UUID(), clockDomainID: phoneID,
                firstVideoPTS: pts, firstAudioPTS: pts, firstHostTime: 1.2, clockBridge: bridge)), sender: .phone)
        }
        func motionProof(_ bridge: VideoMotionClockBridge?) throws -> VideoMotionControlEnvelope {
            try control(scope, message: .motionReady(.init(captureGeneration: UUID(), clockDomainID: watchID,
                firstTimestamp: 1.6, lastTimestamp: 3.6, accelerationChunks: 1, deviceMotionChunks: 1,
                completedChunkCount: 2, manifestDigest: String(repeating: "a", count: 64), clockBridge: bridge)), sequence: 2)
        }
        let proof = try phoneProof(phoneBridge), motion = try motionProof(watchBridge)
        let localPhone = try VideoMotionEvidenceFact.control(proof, phone.receive(proof, at: 1.3).receipt, observer: .phone)
        let acceptedPhone = try VideoMotionEvidenceFact.control(proof, watch.receive(proof, at: 1.5).receipt, observer: .watch)
        let localMotion = try VideoMotionEvidenceFact.control(motion, watch.receive(motion, at: 3.7).receipt, observer: .watch)
        let acknowledgement = try phone.receive(motion, at: 4).receipt
        let later = VideoMotionEvidenceFact.control(motion, acknowledgement, observer: .phone)
        let prefix: [VideoMotionEvidenceFact] = [localStart, acceptedPhone, localMotion]
        let local = try retained(scope, prefix)
        let mapping = try videoTestClockMapping()

        // Each individual fact below has a valid scope, message digest and phase.
        // Removing any of the three earlier observations must still fail closed.
        for omitted in prefix.indices {
            var incomplete = prefix
            incomplete.remove(at: omitted)
            #expect(throws: VideoMotionError.retired) { try retained(scope, incomplete + [later]) }
        }
        let legacyPhone = try phoneProof(nil), legacyMotion = try motionProof(nil)
        let oldPhone = try VideoMotionEvidenceFact.control(legacyPhone, receipt(legacyPhone), observer: .watch)
        let oldLocal = try VideoMotionEvidenceFact.control(legacyMotion, .init(operationID: legacyMotion.operationID,
            messageDigest: RecordingChunkCodec.digest(legacyMotion.encoded()), phase: .capturing, acceptedAt: 3.7), observer: .watch)
        let oldRemote = try VideoMotionEvidenceFact.control(legacyMotion, receipt(legacyMotion, phase: .capturing), observer: .phone)
        #expect(throws: VideoMotionError.retired) { try retained(scope, [localStart, oldPhone, localMotion, later]) }
        #expect(throws: VideoMotionError.retired) { try retained(scope, [localStart, acceptedPhone, oldLocal, oldRemote]) }
        let changedID = try control(scope, message: motion.message, sequence: 2)
        let changedSequence = try VideoMotionControlEnvelope(operationID: motion.operationID, binding: scope.binding,
            armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
            sender: .watch, sequence: 3, message: motion.message)
        for other in [changedID, changedSequence] {
            let unmatched = try VideoMotionEvidenceFact.control(other, receipt(other, phase: .capturing), observer: .phone)
            #expect(throws: VideoMotionError.retired) { try local.appending(unmatched) }
        }
        let corrupt = VideoMotionControlReceipt(operationID: motion.operationID,
            messageDigest: String(repeating: "b", count: 64), phase: .capturing, acceptedAt: 4)
        #expect(throws: VideoMotionError.integrity) { try local.appending(.control(motion, corrupt, observer: .phone)) }
        let foreign = try control(self.scope(videoTestBinding()), message: motion.message, sequence: 2)
        #expect(throws: VideoMotionError.integrity) {
            try local.appending(.control(foreign, receipt(foreign, phase: .capturing), observer: .phone))
        }
        let newer = try VideoMotionEvidenceFact.transition(.init(device: .phone, phase: .armed, kind: .phase, timestamp: 5))
        #expect(throws: VideoMotionError.invalid("reordered device observations")) { try local.appending(newer).appending(later) }
        for device in [VideoMotionDevice.phone, .watch] {
            let ended = try VideoMotionEvidenceFact.transition(.init(device: device, phase: .terminal, kind: .stop, timestamp: 3.8))
            #expect(throws: VideoMotionError.retired) { try local.appending(ended).appending(later) }
        }
        // A generic phase transition, a heartbeat and a reverse-direction
        // mapping receipt cannot claim a missing Start acknowledgement.
        let jump = try VideoMotionEvidenceFact.transition(.init(device: .phone, phase: .capturing, kind: .phase, timestamp: 4))
        #expect(throws: VideoMotionError.retired) { try local.appending(jump) }
        let beat = try control(scope, message: .heartbeat, sequence: 3)
        #expect(throws: VideoMotionError.retired) {
            try local.appending(.control(beat, receipt(beat, phase: .capturing), observer: .phone))
        }
        let reverse = try control(scope, message: .clockMapping(mapping), sequence: 2, sender: .phone)
        let reverseReply = try VideoMotionEvidenceFact.control(reverse, receipt(reverse, phase: .capturing), observer: .watch)
        #expect(throws: VideoMotionError.retired) { try retained(scope, [lost, localPhone, later, reverseReply]) }

        let remote = try local.appending(later)
        #expect(remote.facts == prefix + [later])
        #expect(remote.phase(for: .phone) == .capturing && remote.phase(for: .watch) == .capturing)
        #expect(try remote.appending(later) == remote)
        #expect(try VideoMotionEvidence.decode(remote.encoded()) == remote)
        #expect(throws: VideoMotionError.conflict) { try remote.appending(lost) }
        #expect(throws: (any Error).self) {
            try remote.appending(.transition(.init(device: .phone, phase: .capturing, kind: .countdown, timestamp: 5)))
        }
        let exchanges: [VideoMotionEvidenceFact] = mapping.exchanges.map { .clockExchange($0) }
        let compact = try retained(scope, exchanges + [.clockMapping(mapping)] + prefix + [later])
        #expect(try VideoMotionEvidence.decode(compact.encoded()) == compact)
    }
}
