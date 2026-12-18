import Foundation
import Testing
@testable import PadelCore

// Every clock has a distinct origin. The source starts at 100, host at
// 1,002, phone uptime at 2, Watch uptime at 2.2 and raw Watch time at 52.2.
private struct ReplayFixture {
    let session: VideoMotionSession
    let media: VideoMotionMediaManifest
    let mapping: VideoMotionClockMapping
    let domain: UUID

    init(variation: String = "") throws {
        let binding = try videoTestBinding(), writer = UUID(), phone = UUID(), watch = UUID()
        let scope = try VideoMotionTransportScope(binding: binding, armGeneration: videoTestArm,
            phoneEpoch: videoTestPhoneRun, watchEpoch: videoTestWatchRun)
        let full = try videoTestClockMapping()
        let clock = try VideoMotionClockMapping(exchanges: Array(full.exchanges.prefix(variation == "brief" ? 2 : 3)))
        func time(_ ms: Int64) throws -> VideoMotionMediaTimestamp {
            try .init(value: ms, timescale: 1_000, epoch: 0)
        }
        let native = variation == "native"
        func sample(_ ms: Int64, atEnd: Bool = false, audio: Bool = false) throws -> VideoMotionMediaSampleTime {
            let seconds = Double(ms) / 1_000
            if native {
                // F4 uses converted host equal to source PTS at 48 kHz,
                // with a fixed zero-width callback bracket. No exchange uses PTS.
                let pts = try VideoMotionMediaTimestamp(value: (ms + 2_000) * 48, timescale: 48_000, epoch: 0)
                return try .init(pts: pts, hostTime: pts, duration: time(50), clockEpoch: phone,
                    hostLower: 100, hostUpper: 100, uptimeLower: 0, uptimeUpper: 0)
            }
            let runtime = seconds - 98 + (variation == "discontinuity" && atEnd ? 8 : 0)
            var host = variation == "frozen" && atEnd ? ms + 900_000 : ms + 902_000
            // Deliberately preserve the independent callback clock brackets.
            if variation == "hostRate" && atEnd { host += 1_000 }
            if variation == "hostStep" && ms >= 103_900 { host += 500 }
            if variation == "audioStep" && audio { host += 500 }
            if variation == "hostTick" && atEnd { host += 1 }
            if variation == "splitOffset" {
                // Both ranges overlap the initial ±1 ms offset. Their joint
                // intersection is empty, even though each alone looks valid.
                let shift = atEnd ? 0.0007 : -0.0007
                return try .init(pts: time(ms), hostTime: time(host), duration: time(50),
                    clockEpoch: phone, hostLower: seconds + 902.01, hostUpper: seconds + 902.0101,
                    uptimeLower: runtime + 0.01 + shift, uptimeUpper: runtime + 0.0101 + shift)
            }
            return try .init(pts: time(ms), hostTime: time(host), duration: time(50),
                clockEpoch: phone, hostLower: seconds + 902.01, hostUpper: seconds + 902.011,
                uptimeLower: runtime + 0.01, uptimeUpper: runtime + 0.011)
        }
        func segment(_ sequence: Int, _ ms: Int64) throws -> VideoMotionMediaSegment {
            let video = try VideoMotionMediaTrackReceipt(first: sample(ms), last: sample(ms + 2_000, atEnd: true), sampleBuffers: 41)
            let audio = try VideoMotionMediaTrackReceipt(first: sample(ms - 100, audio: true),
                last: sample(ms + 2_000, audio: true), sampleBuffers: 43)
            let receipt = try VideoMotionMediaReceipt(sequence: sequence, sourceStart: audio.first.pts, video: video, audio: audio)
            return try .init(receipt: receipt, fileName: VideoMotionMediaSegment.name(sequence),
                sha256: String(repeating: "d", count: 64), byteCount: 8_000,
                playerVideoStart: time(variation == "edit" ? 200 : 100), playerVideoDuration: time(2_050),
                playerAudioStart: time(0), playerAudioDuration: time(2_150),
                playerVideoTrackStart: time(0), playerVideoTrackDuration: time(2_150),
                playerAudioTrackStart: time(0), playerAudioTrackDuration: time(2_150))
        }
        var evidence = try VideoMotionEvidence(scope: scope)
        func observe(_ message: VideoMotionControlMessage, _ sender: VideoMotionDevice, _ sequence: Int,
                     _ phase: VideoMotionPhase, _ at: Double) throws {
            let control = try VideoMotionControlEnvelope(operationID: UUID(), binding: binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: sender, sequence: sequence, message: message)
            let receipt = VideoMotionControlReceipt(operationID: control.operationID,
                messageDigest: RecordingChunkCodec.digest(try control.encoded()), phase: phase, acceptedAt: at)
            evidence = try evidence.appending(.control(control, receipt, observer: .phone))
        }
        let phoneBridge = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: phone,
            runtimeEpoch: scope.phoneEpoch, source: .coreMediaHost, sourceBeforeSeconds: native ? 100 : 1002.01,
            sourceAfterSeconds: native ? 100 : 1002.011, runtimeBeforeSeconds: native ? 0 : 2.01,
            runtimeAfterSeconds: native ? 0 : 2.011,
            roundingUncertaintySeconds: 0.000_000_001)
        let watchBridge = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: watch,
            runtimeEpoch: scope.watchEpoch, source: .machAbsolute(ticks: 53_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 53, sourceAfterSeconds: 53, runtimeBeforeSeconds: 2.999,
            runtimeAfterSeconds: 3.001, roundingUncertaintySeconds: 0.000_000_001)
        try observe(.start, .watch, 1, .starting, 1)
        try observe(.phoneStarted(.init(writerGeneration: variation == "writer" ? UUID() : writer,
            clockDomainID: phone, firstVideoPTS: sample(100_000).pts, firstAudioPTS: sample(99_900, audio: true).pts,
            firstHostTime: native ? 102 : 1002, clockBridge: phoneBridge)), .phone, 1, .starting, 2.1)
        if variation != "noReady" {
            try observe(.motionReady(.init(captureGeneration: UUID(), clockDomainID: watch,
                firstTimestamp: 52.2, lastTimestamp: 53.2, accelerationChunks: 1, deviceMotionChunks: 1,
                completedChunkCount: 2, manifestDigest: String(repeating: "a", count: 64),
                clockBridge: variation == "noBridge" ? nil : watchBridge)), .watch, 2, .capturing, 3.3)
        }
        for exchange in clock.exchanges { evidence = try evidence.appending(.clockExchange(exchange)) }
        evidence = try evidence.appending(.clockMapping(clock))
        let initial = try VideoMotionSession(binding: binding)
        session = try initial.next(retention: .closed, evidence: variation == "history" ? nil : evidence)
        let gaps: [VideoMotionMediaGap]
        switch variation {
        case "gap": gaps = [try .init(reason: "Dropped", first: time(101_000), last: time(101_500))]
        case "point": gaps = [try .init(reason: "Source sample gap", first: time(101_000), last: time(101_000))]
        case "unknown": gaps = [try .init(reason: "Interrupted with unknown coverage")]
        default: gaps = []
        }
        let manifest = try VideoMotionMediaManifest(binding: binding, generation: writer, configuration: .init())
        media = try manifest.next(state: gaps.isEmpty ? .complete : .partial,
            segments: [segment(0, 100_000), segment(1, 104_000), segment(2, 107_000)], gaps: gaps)
        domain = watch
        mapping = clock
    }

    func replay() throws -> VideoMotionReplay {
        try .init(session: session, media: media, rawClockDomainID: domain)
    }
}

@Suite struct VideoMotionReplayTests {
    @Test(arguments: ["hostRate", "hostStep", "audioStep", "splitOffset"])
    func rejectsInconsistentNativeConversionWithoutLosingPlayback(variation: String) throws {
        let replay = try ReplayFixture(variation: variation).replay()
        #expect(replay.segment(at: 1)?.playerStartSeconds == 0.1)
        #expect(replay.mappingID == nil)
        #expect(replay.match(at: 1) == nil)
        #expect(replay.match(at: 4.5) == nil)
    }

    @Test func nativeConversionAndLeadingEditsRespectTimingAndGapBounds() throws {
        let native = try ReplayFixture(variation: "native").replay()
        #expect(native.segment(at: 0)?.playerStartSeconds == 0.1)
        let estimate = try #require(native.match(at: 1))
        #expect(abs(estimate.startTimestamp - 53.2) < 0.001)
        let bounded = try ReplayFixture(variation: "hostTick").replay()
        let midpoint = try #require(bounded.match(at: 1))
        #expect(abs(midpoint.startTimestamp - 53.2) <= midpoint.uncertaintySeconds)
        #expect(midpoint.uncertaintySeconds > 0.0135)
        let gap = try ReplayFixture(variation: "gap").replay()
        #expect(gap.match(at: 0.9995) == nil)
        #expect(gap.match(at: 1.5005) == nil)
        #expect(gap.match(at: 0.5) != nil)
    }

    @Test func mapsVerifiedVideoThroughMeasuredOffsetsAndRetainsHoles() throws {
        let f = try ReplayFixture(), replay = try f.replay()
        #expect(replay.mediaID == f.media.generation)
        #expect(replay.mappingID == f.mapping.id)
        #expect(replay.segments.count == 3 && replay.durationSeconds == 9.05)
        #expect(replay.segment(at: 0)?.playerStartSeconds == 0.1)
        #expect(replay.segment(at: 2.5) == nil)
        #expect(replay.gaps.contains { $0.contains(2.5) })
        #expect(replay.segment(at: 4.5)?.sequence == 1)
        let match = try #require(replay.match(at: 4.5))
        #expect(match.clockDomainID == f.domain && match.mappingRevisionID == f.mapping.id)
        #expect(abs(match.startTimestamp - 56.7) < 0.001)
        #expect(match.startTimestamp == match.endTimestamp)
        #expect(match.uncertaintySeconds > 0.0129 && match.uncertaintySeconds < 0.04)
        for value in [-1, .nan, .infinity, 2.03, 3, 8.9, 9.5] as [Double] {
            #expect(replay.match(at: value) == nil)
        }
    }

    @Test(arguments: ["noReady", "noBridge", "writer", "discontinuity", "frozen", "history", "brief", "unknown"])
    func unsupportedEvidenceAllowsOnlySeparateReplay(variation: String) throws {
        let f = try ReplayFixture(variation: variation), replay = try f.replay()
        #expect(replay.segment(at: 1)?.sequence == 0)
        #expect(replay.match(at: 1) == nil)
        #expect(replay.mappingID == nil)
        #expect(throws: (any Error).self) {
            _ = try replay.adjustedSession(correctionSeconds: 0.1, changedAtUnixSeconds: o6Wall, reason: "Tap")
        }
    }

    @Test func missingOrUnrelatedMotionAndUnverifiedEditsCannotCreateLinks() throws {
        let f = try ReplayFixture()
        for id in [nil, UUID()] as [UUID?] {
            let replay = try VideoMotionReplay(session: f.session, media: f.media, rawClockDomainID: id)
            #expect(replay.match(at: 1) == nil)
        }
        let foreign = try ReplayFixture()
        #expect(throws: (any Error).self) {
            _ = try VideoMotionReplay(session: f.session, media: foreign.media, rawClockDomainID: f.domain)
        }
        let edit = try ReplayFixture(variation: "edit")
        #expect(throws: (any Error).self) { _ = try edit.replay() }
        let gaps = try ReplayFixture(variation: "gap").replay()
        #expect(gaps.match(at: 1.1) == nil)
        #expect(gaps.match(at: 4.5) != nil)
        let point = try ReplayFixture(variation: "point").replay()
        #expect(point.match(at: 0.9) == nil)
        #expect(point.match(at: 4.5) != nil)
    }

    @Test func alignmentIsAbsoluteAppendOnlyAndDoesNotRewriteOriginalEstimate() throws {
        let f = try ReplayFixture(), replay = try f.replay()
        let original = try #require(replay.match(at: 1))
        let historical = try f.session.encoded()
        let envelope = try #require(JSONSerialization.jsonObject(with: historical) as? [String: Any])
        let body = try #require(envelope["body"] as? [String: Any])
        #expect(body["alignmentRevisions"] == nil)
        #expect(try VideoMotionSession.decode(historical).encoded() == historical)
        let first = try replay.adjustedSession(correctionSeconds: 0.125, changedAtUnixSeconds: o6Wall, reason: "Opening tap")
        try first.requireSuccessor(of: f.session)
        let review = try VideoMotionReplay(session: first, media: f.media, rawClockDomainID: f.domain)
        let moved = try #require(review.match(at: 1))
        let revision = try #require(first.alignmentHistory.first)
        #expect(revision.author == .ownerSelf && revision.mappingID == f.mapping.id)
        #expect(moved.mappingRevisionID == revision.id && moved.uncertaintySeconds == original.uncertaintySeconds)
        #expect(abs(moved.startTimestamp - original.startTimestamp - 0.125) < 0.000_001)
        let second = try review.adjustedSession(correctionSeconds: -0.05, changedAtUnixSeconds: o6Wall + 2, reason: "Closing tap")
        try second.requireSuccessor(of: first)
        #expect(second.alignmentHistory.count == 2 && second.alignmentHistory.first == revision)
        let decoded = try VideoMotionSession.decode(second.encoded())
        let reread = try VideoMotionReplay(session: decoded, media: f.media, rawClockDomainID: f.domain)
        let updated = try #require(reread.match(at: 1))
        #expect(abs(updated.startTimestamp - original.startTimestamp + 0.05) < 0.000_001)
        #expect(try decoded.next().alignmentHistory == second.alignmentHistory)
        #expect(try f.session.encoded() == historical)
        #expect(replay.match(at: 1) == original)
        // Encode the historical shape directly. JSONSerialization round trips
        // can change the floating-point spelling of retained clock evidence.
        struct Historical: Codable {
            let schemaVersion: Int, binding: VideoMotionBinding, revision: Int, previousDigest: String?
            let retention: VideoMotionRetention, annotations: [VideoMotionAnnotation], evidence: VideoMotionEvidence?
        }
        let erased = try OwnerCanonical.encode(Historical(schemaVersion: 1, binding: second.binding,
            revision: second.revision, previousDigest: second.previousDigest, retention: second.retention,
            annotations: second.annotations, evidence: second.evidence), domain: "PSLVideoMotionSession1", limit: VideoMotionSession.maximumBytes)
        let erasedSession = try VideoMotionSession.decode(erased)
        #expect(throws: (any Error).self) { try erasedSession.requireSuccessor(of: first) }
        for amount in [Double.nan, .infinity, -500] {
            #expect(throws: (any Error).self) {
                _ = try review.adjustedSession(correctionSeconds: amount, changedAtUnixSeconds: o6Wall + 3, reason: "Tap")
            }
        }
        #expect(throws: (any Error).self) {
            _ = try review.adjustedSession(correctionSeconds: 0, changedAtUnixSeconds: o6Wall + 4, reason: "  ")
        }
    }
}
