import AudioToolbox
import AVFoundation
import CoreMedia
import CoreVideo
import CryptoKit
import Darwin
import Foundation
import Testing
@testable import PadelCore
@testable import PadelStrokeLab

/// Actual AVAssetWriter/reader fixtures, without camera/microphone access. Faults
/// surround production append/publication boundaries; no fake writer can pass.
@Suite(.serialized) @MainActor struct PhoneVideoWriterTests {
    @Test(arguments: ["seal", "manifest", "session"])
    func lateOwnerDenialBlocksEachRecoveryRename(stage: String) async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let before: VideoMotionMediaManifest
        if stage == "manifest" {
            let store = try VideoMotionStore(base: f.root)
            defer { store.close() }
            _ = try store.create(f.binding, authority: f.authority)
            before = try store.beginMedia(f.binding, authority: f.authority,
                                          configuration: f.configuration, generation: f.generation)
            try Data("interrupted".utf8).write(to: store.mediaOutputURL(f.binding, sequence: 0))
        } else {
            let writer = try f.writer(faults: .init(beforePublish: { _ in
                if stage == "seal" { throw WriterInjectedFailure() }
            }))
            _ = try await feed(writer, f: f, frames: 18)
            before = try await writer.finish(reason: nil)
            await writer.close()
            try #require(before.state == (stage == "seal" ? .partial : .complete))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: f.mediaDirectory.path).sorted()
        let denied = VideoReviewPermission(current: f.recoveryPermission.current,
            authorize: { _ in throw OwnerPracticeError.staleAuthority })
        await #expect(throws: OwnerPracticeError.staleAuthority) {
            try await PhoneVideoWriter.recover(base: f.root, binding: f.binding, permission: denied)
        }
        let reopened = try VideoMotionStore(base: f.root)
        defer { reopened.close() }
        #expect(try reopened.read(f.binding).retention == .reserved)
        #expect(try reopened.readMedia(f.binding, current: f.current) == before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.mediaDirectory.path).sorted() == names)
    }

    @Test func originalAudioVideoRollOverIntoIndependentlyDecodableSegments() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        let accepted = try await feed(writer, f: f, frames: 216)
        let beforeStop = await writer.snapshot()
        #expect(beforeStop.firstAcceptedVideo != nil && beforeStop.firstAcceptedAudio != nil)
        #expect(beforeStop.firstAcceptedVideo?.clockEpoch == f.clockEpoch)
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .complete && manifest.segments.count == 2)
        #expect(manifest.segments.reduce(0) { $0 + $1.acceptedVideoSamples } == accepted.video)
        #expect(manifest.segments.reduce(0) { $0 + $1.acceptedAudioSamples } == accepted.audio)
        #expect(manifest.segments.first?.sourceVideoStart == (try timestamp(100)))
        #expect(manifest.segments.last?.sourceVideoEnd == accepted.lastVideo)
        #expect(manifest.segments.last?.sourceAudioEnd == accepted.lastAudio)
        #expect(await writer.snapshot().maximumResidentWriters <= 2)
        #expect(manifest.segments.map(\.acceptedVideoSamples) == [150, 66])
        #expect(manifest.segments.map(\.acceptedAudioSamples) == [150, 66])
        for segment in manifest.segments {
            #expect(Double(segment.sourceVideoStart.value) / Double(segment.sourceVideoStart.timescale)
                == 100 + Double(segment.sequence) * 5)
            try await verifyNativeSegment(segment, directory: f.mediaDirectory,
                                          knownFrameCount: segment.sequence == 0 ? 150 : 66)
        }
        #expect(writer.append(try f.sample(frame: 217, track: .video)) == .ignored)
        await writer.close()
        let reopened = try VideoMotionStore(base: f.root); defer { reopened.close() }
        #expect(try reopened.readMedia(f.binding, current: f.current).digest == manifest.digest)
    }

    @Test func boundedFinalizationBacklogDropsWithExplicitGapInsteadOfQueuingBuffers() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let hold = WriterVerificationHold()
        let writer = try f.writer(faults: .init(beforeVerification: { sequence in
            if sequence == 0 { await hold.wait() }
        }))
        _ = try await feed(writer, f: f, frames: 336)
        let waiting = await writer.snapshot()
        #expect(await hold.entered)
        #expect(waiting.maximumResidentWriters <= 2 && waiting.pendingFinalizations == 1)
        #expect(waiting.droppedSamples > 0)
        await hold.release()
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .partial && !manifest.gaps.isEmpty)
        #expect(await writer.snapshot().maximumResidentWriters <= 2)
        for segment in manifest.segments { try await verifyNativeSegment(segment, directory: f.mediaDirectory) }
        await writer.close()
    }

    @Test func appendFailureKeepsPriorVerifiedSegmentAndNeverInventsAcceptedTrackPTS() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer(faults: .init(beforeAppend: { sequence, _ in
            if sequence == 1 { throw WriterInjectedFailure() }
        }))
        _ = try await feed(writer, f: f, frames: 186)
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .partial && manifest.segments.count == 1)
        #expect(await writer.snapshot().failureReason != nil)
        let retained = try #require(manifest.segments.first)
        #expect(retained.sourceVideoEnd.value < 105 * Int64(retained.sourceVideoEnd.timescale))
        try await verifyNativeSegment(retained, directory: f.mediaDirectory)
        await writer.close()
    }

    @Test func completedNativeFileIsNotPublishedBeforeVerificationAndCanRecoverOnlyAsPartial() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer(faults: .init(beforePublish: { _ in throw WriterInjectedFailure() }))
        _ = try await feed(writer, f: f, frames: 30)
        let interrupted = try await writer.finish(reason: nil)
        #expect(interrupted.state == .partial && interrupted.segments.isEmpty)
        #expect(!interrupted.unverifiedFileNames.isEmpty)
        await writer.close()
        let recovered = try await PhoneVideoWriter.recover(base: f.root, binding: f.binding, permission: f.recoveryPermission)
        #expect(recovered.state == .partial && recovered.segments.count == 1)
        for segment in recovered.segments { try await verifyNativeSegment(segment, directory: f.mediaDirectory) }
    }

    @Test func interruptedTailAndCorruptMediaNeverBecomeCompleteDuringRecovery() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        _ = try await feed(writer, f: f, frames: 186)
        await writer.abort(reason: "Synthetic process interruption")
        let before = await writer.snapshot()
        #expect(before.manifest.state == .partial && before.manifest.segments.count == 1)
        await writer.close()
        let recovered = try await PhoneVideoWriter.recover(base: f.root, binding: f.binding, permission: f.recoveryPermission)
        #expect(recovered.state == .partial)
        #expect(recovered.segments.first?.sha256 == before.manifest.segments.first?.sha256)
        #expect(!recovered.unverifiedFileNames.isEmpty || !recovered.gaps.isEmpty)
        let first = try #require(recovered.segments.first)
        try Data("not a movie".utf8).write(to: f.mediaDirectory.appendingPathComponent(first.fileName))
        await #expect(throws: (any Error).self) {
            try await PhoneVideoWriter.recover(base: f.root, binding: f.binding, permission: f.recoveryPermission)
        }
    }

    @Test func reserveDurationGenerationAndExclusiveStoreBoundsFailClosed() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        #expect(throws: (any Error).self) {
            try PhoneVideoWriter(base: f.root, binding: f.binding, authority: f.authority,
                configuration: f.configuration, generation: f.generation, availableBytes: { 0 })
        }
        #expect(throws: (any Error).self) {
            try VideoMotionMediaConfiguration(width: 64, height: 64, framesPerSecond: 30,
                videoBitRate: 500_000, audioBitRate: 64_000, maximumDuration: 133)
        }
        let writer = try f.writer()
        #expect(throws: (any Error).self) { try VideoMotionStore(base: f.root) }
        let sample = try f.sample(frame: 0, track: .video)
        let stale = PhoneVideoSample(buffer: sample.buffer, track: sample.track, timing: sample.timing, generation: UUID())
        #expect(writer.append(stale) == .ignored)
        #expect(await writer.snapshot().firstAcceptedVideo == nil)
        #expect(writer.append(sample) == .buffered)
        #expect(await writer.snapshot().firstAcceptedVideo == nil)
        #expect(writer.append(try f.sample(frame: 0, track: .audio)) == .accepted)
        #expect(writer.append(try f.sample(frame: 4_000, track: .video)) != .accepted)
        await writer.abort(reason: "Bounds test finished")
        await writer.close()
    }

    @Test func replacedMediaDirectoryCannotWriteThroughSymlink() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        let outside = f.root.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: false)
        try FileManager.default.moveItem(at: f.mediaDirectory, to: f.root.appendingPathComponent("detached-media"))
        try FileManager.default.createSymbolicLink(at: f.mediaDirectory, withDestinationURL: outside)
        #expect(writer.append(try f.sample(frame: 0, track: .video)) != .accepted)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
        await #expect(throws: (any Error).self) { try await writer.finish(reason: nil) }
        await writer.close()
    }

    @Test func reversedInitialTrackDeliveryUsesSourceOrderWithoutPrematureAcceptance() async throws {
        for leading in [PhoneVideoTrack.video, .audio] {
            let f = try WriterFixture(); defer { f.remove() }
            let writer = try f.writer()
            let other: PhoneVideoTrack = leading == .video ? .audio : .video
            #expect(writer.append(try f.sample(frame: 2, track: leading)) == .buffered)
            let before = await writer.snapshot()
            #expect(before.firstAcceptedVideo == nil && before.firstAcceptedAudio == nil)
            #expect(writer.append(try f.sample(frame: 0, track: other)) == .accepted)
            for frame in 1..<12 {
                try await Task.sleep(for: .milliseconds(34))
                #expect(writer.append(try f.sample(frame: frame + 2, track: leading)) == .accepted)
                #expect(writer.append(try f.sample(frame: frame, track: other)) == .accepted)
            }
            let manifest = try await writer.finish(reason: nil)
            if manifest.state != .complete {
                let diagnostic = await writer.snapshot()
                print("Reversed-start native diagnostic: leading=\(leading), accepted=\(diagnostic.acceptedVideoSamples)/\(diagnostic.acceptedAudioSamples), failure=\(diagnostic.failureReason ?? "none"), manifest=\(manifest)")
                for name in manifest.unverifiedFileNames {
                    let retained = FileManager.default.temporaryDirectory.appendingPathComponent("padel-video-motion-leading-edit-" + UUID().uuidString + ".mov")
                    try FileManager.default.copyItem(at: f.mediaDirectory.appendingPathComponent(name), to: retained)
                    print("Retained generated native diagnostic movie: \(retained.path)")
                }
            }
            #expect(manifest.state == .complete && manifest.segments.count == 1)
            let segment = try #require(manifest.segments.first)
            #expect(segment.acceptedVideoSamples == 12 && segment.acceptedAudioSamples == 12)
            #expect(segment.receipt.sourceStart == (try timestamp(100)))
            let early = leading == .video ? segment.sourceAudioStart : segment.sourceVideoStart
            #expect(early == (try timestamp(100)))
            let delayedAnchor = leading == .video ? segment.playerVideoStart : segment.playerAudioStart
            #expect(abs(delayedAnchor.seconds - 2.0 / 30) < 0.001)
            try await verifyNativeSegment(segment, directory: f.mediaDirectory)
            await writer.close()
        }
    }

    @Test func staggeredRolloverKeepsLateOldAudioInItsOriginalSegment() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        _ = try await feed(writer, f: f, frames: 149)
        #expect(writer.append(try f.sample(frame: 149, track: .video)) == .accepted)
        try await Task.sleep(for: .milliseconds(34))
        #expect(writer.append(try f.sample(frame: 150, track: .video)) == .buffered)
        #expect(writer.append(try f.sample(frame: 149, track: .audio)) == .accepted)
        #expect(writer.append(try f.sample(frame: 150, track: .audio)) == .accepted)
        for frame in 151..<216 {
            try await Task.sleep(for: .milliseconds(34))
            _ = writer.append(try f.sample(frame: frame, track: .video))
            _ = writer.append(try f.sample(frame: frame, track: .audio))
        }
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .complete)
        #expect(manifest.segments.map(\.acceptedVideoSamples) == [150, 66])
        #expect(manifest.segments.map(\.acceptedAudioSamples) == [150, 66])
        for segment in manifest.segments {
            try await verifyNativeSegment(segment, directory: f.mediaDirectory, knownFrameCount: segment.sequence == 0 ? 150 : 66)
        }
        await writer.close()
    }

    @Test func replacementAfterNativeVerificationCannotPublishOldPlayableFacts() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer(faults: .init(beforePublish: { sequence in
            let url = f.mediaDirectory.appendingPathComponent(VideoMotionMediaSegment.name(sequence, pending: true))
            try Data("replacement is not playable media".utf8).write(to: url, options: .atomic)
        }))
        _ = try await feed(writer, f: f, frames: 12)
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .partial && manifest.segments.isEmpty)
        #expect(!manifest.unverifiedFileNames.isEmpty)
        await writer.close()
    }

    @Test func missingSourceSampleIsAnExplicitGapEvenWithinAACPaddingTolerance() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        for frame in 0..<20 where frame != 10 {
            _ = writer.append(try f.sample(frame: frame, track: .video))
            _ = writer.append(try f.sample(frame: frame, track: .audio))
            try await Task.sleep(for: .milliseconds(34))
        }
        let facts = await writer.snapshot()
        #expect(facts.acceptedVideoSamples == 19 && facts.acceptedAudioSamples == 19)
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .partial)
        #expect(manifest.gaps.contains { $0.reason.contains("Source") && $0.first != nil })
        await writer.close()
    }

    @Test func recoveryCanInsertEarlierIntactSegmentWithoutChangingPublishedLaterSegment() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let hold = WriterVerificationHold()
        let writer = try f.writer(faults: .init(beforePublish: { sequence in
            if sequence == 0 { throw WriterInjectedFailure() }
        }, beforeVerification: { sequence in if sequence == 0 { await hold.wait() } }))
        _ = try await feed(writer, f: f, frames: 216)
        await hold.release()
        let before = try await writer.finish(reason: nil)
        #expect(before.segments.map(\.sequence) == [1])
        let later = try #require(before.segments.first)
        #expect(later.acceptedVideoSamples == 66 && later.acceptedAudioSamples == 66)
        await writer.close()
        let after = try await PhoneVideoWriter.recover(base: f.root, binding: f.binding, permission: f.recoveryPermission)
        #expect(after.state == .partial && after.segments.map(\.sequence) == [0, 1])
        #expect(after.segments.last == later)
        for segment in after.segments {
            try await verifyNativeSegment(segment, directory: f.mediaDirectory, knownFrameCount: segment.sequence == 0 ? 150 : 66)
        }
    }

    @Test func bufferedOnlyTrackCannotBecomeAcceptedOrComplete() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        #expect(writer.append(try f.sample(frame: 0, track: .video)) == .buffered)
        let before = await writer.snapshot()
        #expect(before.firstAcceptedVideo == nil && before.acceptedVideoSamples == 0)
        let manifest = try await writer.finish(reason: nil)
        #expect(manifest.state == .partial && manifest.segments.isEmpty)
        #expect(manifest.gaps.contains { $0.first == (try? timestamp(100)) })
        await writer.close()
    }

    @Test func practiceTombstoneFencesAppendAndFinalPublication() async throws {
        let f = try WriterFixture(); defer { f.remove() }
        let writer = try f.writer()
        _ = try await feed(writer, f: f, frames: 3)
        try await writer.performStore { store in
            try store.retirePractice(f.binding, authority: f.authority, operationID: UUID())
        }
        #expect(writer.append(try f.sample(frame: 4, track: .video)) != .accepted)
        await #expect(throws: (any Error).self) { try await writer.finish(reason: nil) }
        await writer.close()
        await #expect(throws: (any Error).self) {
            try await PhoneVideoWriter.recover(base: f.root, binding: f.binding, permission: f.recoveryPermission)
        }
    }

    @Test func rejectedInitialTrackCannotBecomeSuccessfullyAppendedStartEvidence() async throws {
        for rejected in [PhoneVideoTrack.video, .audio] {
            let f = try WriterFixture(); defer { f.remove() }
            let writer = try f.writer(faults: .init(beforeAppend: { _, track in
                if track == rejected { throw WriterInjectedFailure() }
            }))
            _ = writer.append(try f.sample(frame: 0, track: .video))
            _ = writer.append(try f.sample(frame: 0, track: .audio))
            let facts = await writer.snapshot()
            if rejected == .video { #expect(facts.firstAcceptedVideo == nil) }
            else { #expect(facts.firstAcceptedAudio == nil) }
            #expect(facts.firstAcceptedVideo == nil || facts.firstAcceptedAudio == nil)
            let manifest = try await writer.finish(reason: nil)
            #expect(manifest.state == .partial)
            await writer.close()
        }
    }

    @Test func missingAudioOrVideoFinishesAsPartialWithoutBothTrackEvidence() async throws {
        for onlyTrack in [PhoneVideoTrack.video, .audio] {
            let f = try WriterFixture(); defer { f.remove() }
            let writer = try f.writer()
            for frame in 0..<12 {
                _ = writer.append(try f.sample(frame: frame, track: onlyTrack))
                try await Task.sleep(for: .milliseconds(34))
            }
            let facts = await writer.snapshot()
            #expect(facts.firstAcceptedVideo == nil || facts.firstAcceptedAudio == nil)
            let manifest = try await writer.finish(reason: nil)
            #expect(manifest.state == .partial && manifest.segments.isEmpty)
            #expect(!manifest.unverifiedFileNames.isEmpty || !manifest.gaps.isEmpty)
            await writer.close()
        }
    }
}

private struct WriterInjectedFailure: Error {}
private actor WriterVerificationHold {
    private var continuation: CheckedContinuation<Void, Never>?
    private(set) var entered = false
    func wait() async {
        entered = true
        await withCheckedContinuation { continuation = $0 }
    }
    func release() { continuation?.resume(); continuation = nil }
}

private struct WriterFixture: Sendable {
    var recoveryPermission: VideoReviewPermission {
        let state = current
        return .init(current: { state }, authorize: { try $0() })
    }
    let root: URL
    let authority: OwnerPracticeIdentity
    let binding: VideoMotionBinding
    let configuration: VideoMotionMediaConfiguration
    let generation = UUID(), clockEpoch = UUID()
    var mediaDirectory: URL {
        root.appendingPathComponent(VideoMotionStore.directoryName)
            .appendingPathComponent(binding.sessionID.uuidString.lowercased())
            .appendingPathComponent("staging/media", isDirectory: true)
    }
    var current: OwnerChannelSnapshot {
        .init(storeInstanceID: UUID(), authority: authority, acknowledged: nil, latest: nil,
              retainedTransitionCount: 0, journalByteCount: 0, pending: nil, phonePractice: nil,
              unqueuedRestriction: .none, admissionBlocked: false, motionAccessBlocked: false,
              heartRateAccessBlocked: false)
    }
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("phone-video-writer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        authority = try .enrolled(ownerID: UUID(), phoneInstallationEpoch: UUID(), watchInstallationEpoch: UUID(),
            attestsWatchAccountOwner: true, acceptsMotionStudy: true, includesHeartRate: false,
            decisionID: UUID(), confirmedAtUnixSeconds: 1_800_000_000, policyDigest: OwnerPracticePolicy.digest)
        let draft = try PracticeSetupDraft(originInstallationEpoch: authority.phoneInstallationEpoch,
            preparationID: UUID(), revision: 1, preferences: .init(currentRacketArm: .right, usualHand: .right,
                intendedDrill: .otherUnclassified, captureMode: .videoMotionMixedReferenceV1))
        binding = try .init(sessionID: UUID(), recordingID: UUID(), preparation: .init(authority: authority,
            practiceID: UUID(), draft: draft), createdAtUnixSeconds: 1_800_000_001, appBuild: "synthetic-native-media")
        configuration = try .init(width: 64, height: 64, framesPerSecond: 30, videoBitRate: 500_000, audioBitRate: 64_000)
    }
    func writer(faults: PhoneVideoWriterFaults = .init()) throws -> PhoneVideoWriter {
        try PhoneVideoWriter(base: root, binding: binding, authority: authority, configuration: configuration,
                             generation: generation, faults: faults)
    }
    func remove() { try? FileManager.default.removeItem(at: root) }
    func sample(frame: Int, track: PhoneVideoTrack) throws -> PhoneVideoSample {
        let pts = CMTime(value: 4_800_000 + Int64(frame) * 1_600, timescale: 48_000)
        let buffer = try track == .video ? writerVideoBuffer(pts: pts, frame: frame) : writerAudioBuffer(pts: pts)
        return PhoneVideoSample(buffer: buffer, track: track,
            timing: try PhoneVideoSampleTiming.read(buffer, synchronizationClock: CMClockGetHostTimeClock(),
                                                    clockEpoch: clockEpoch), generation: generation)
    }
}

@MainActor private func feed(_ writer: PhoneVideoWriter, f: WriterFixture, frames: Int) async throws
    -> (video: Int, audio: Int, lastVideo: VideoMotionMediaTimestamp?, lastAudio: VideoMotionMediaTimestamp?) {
    var lastVideo: VideoMotionMediaTimestamp?, lastAudio: VideoMotionMediaTimestamp?
    for frame in 0..<frames {
        for track in [PhoneVideoTrack.video, .audio] {
            let sample = try f.sample(frame: frame, track: track)
            if writer.append(sample) == .accepted {
                let pts = sample.timing.presentationTime
                let value = try VideoMotionMediaTimestamp(value: pts.value, timescale: pts.timescale, epoch: pts.epoch)
                if track == .video { lastVideo = value } else { lastAudio = value }
            }
        }
        // A deterministic real-time producer; rejected samples are never retried.
        try await Task.sleep(for: .milliseconds(34))
    }
    let successful = await writer.snapshot()
    // Buffered ingress is not accepted evidence. Reconcile only actual native
    // append totals; independent known 150/66 counts and decoded PTS stay strict.
    return (successful.acceptedVideoSamples, successful.acceptedAudioSamples, lastVideo, lastAudio)
}

private func timestamp(_ seconds: Int64) throws -> VideoMotionMediaTimestamp {
    try .init(value: seconds * 48_000, timescale: 48_000, epoch: 0)
}

func writerVideoBuffer(pts: CMTime, frame: Int) throws -> CMSampleBuffer {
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

func writerAudioBuffer(pts: CMTime) throws -> CMSampleBuffer {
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

@MainActor private func verifyNativeSegment(_ segment: VideoMotionMediaSegment, directory: URL,
                                           knownFrameCount: Int? = nil) async throws {
    let url = directory.appendingPathComponent(segment.fileName)
    let bytes = try Data(contentsOf: url)
    #expect(bytes.count == segment.byteCount)
    #expect(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == segment.sha256)
    #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
    let asset = AVURLAsset(url: url)
    #expect(try await asset.load(.isPlayable))
    let videos = try await asset.loadTracks(withMediaType: .video), audios = try await asset.loadTracks(withMediaType: .audio)
    #expect(videos.count == 1 && audios.count == 1)
    let keyframeReader = try AVAssetReader(asset: asset)
    let compressed = AVAssetReaderTrackOutput(track: try #require(videos.first), outputSettings: nil)
    try #require(keyframeReader.canAdd(compressed)); keyframeReader.add(compressed)
    try #require(keyframeReader.startReading())
    var firstCompressed: CMSampleBuffer?, codedVideoEnd: CMTime?
    while let candidate = compressed.copyNextSampleBuffer() {
        if nativeEmptyEdit(candidate) { continue }
        if firstCompressed == nil { firstCompressed = candidate }
        let duration = CMSampleBufferGetOutputDuration(candidate)
        #expect(duration.isNumeric && CMTimeGetSeconds(duration) > 0)
        codedVideoEnd = CMTimeAdd(CMSampleBufferGetOutputPresentationTimeStamp(candidate), duration)
    }
    let first = try #require(firstCompressed)
    let attachments = CMSampleBufferGetSampleAttachmentsArray(first, createIfNecessary: false) as? [[CFString: Any]]
    #expect((attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) != true)
    keyframeReader.cancelReading()
    for track in videos + audios {
        let edits = try await track.load(.segments)
        let actual = edits.filter { !$0.isEmpty }.map { $0.timeMapping.target }
        let range = CMTimeRange(start: try #require(actual.first).start, end: CMTimeRangeGetEnd(try #require(actual.last)))
        #expect(range.duration.isNumeric && CMTimeGetSeconds(range.duration) > 0)
        if track.mediaType == .video {
            #expect(abs(CMTimeGetSeconds(try #require(codedVideoEnd)) - CMTimeGetSeconds(CMTimeRangeGetEnd(range))) < 0.001)
        }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: track.mediaType == .video
            ? [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            : [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false])
        try #require(reader.canAdd(output)); reader.add(output); try #require(reader.startReading())
        var count = 0, audioHasSignal = false, decodedAudioFrames = 0
        while let sample = output.copyNextSampleBuffer() {
            if nativeEmptyEdit(sample) { continue }
            #expect(CMSampleBufferDataIsReady(sample))
            if track.mediaType == .video { #expect(CMSampleBufferGetImageBuffer(sample) != nil) }
            if track.mediaType == .video, knownFrameCount != nil {
                // Independent fixture oracle: source frames are exactly 1/30 s
                // apart and each five-second segment begins at player time zero.
                #expect(abs(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)) - Double(count) / 30) < 0.001)
            }
            count += 1
            if track.mediaType == .audio, let buffer = CMSampleBufferGetDataBuffer(sample) {
                decodedAudioFrames += CMSampleBufferGetNumSamples(sample)
                var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(buffer))
                let copied = bytes.withUnsafeMutableBytes {
                    CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!)
                }
                try #require(copied == noErr)
                audioHasSignal = audioHasSignal || bytes.contains { $0 != 0 }
            }
        }
        #expect(count > 0 && reader.status == .completed && reader.error == nil)
        if track.mediaType == .audio { #expect(audioHasSignal) }
        if track.mediaType == .video { #expect(count == segment.acceptedVideoSamples) }
        if let knownFrameCount {
            if track.mediaType == .video {
                #expect(count == knownFrameCount)
                #expect(abs(CMTimeGetSeconds(range.duration) - Double(knownFrameCount) / 30) < 0.001)
            } else {
                // AAC priming + final packet padding may affect decoder output.
                // Bound the discrepancy explicitly to 4096 PCM frames (85.4 ms),
                // independent of the manifest's own duration/count declarations.
                #expect(abs(decodedAudioFrames - knownFrameCount * 1_600) <= 4_096)
                #expect(abs(CMTimeGetSeconds(range.duration) - Double(knownFrameCount) / 30) <= 4_096.0 / 48_000)
            }
        }
        let expectedStart = track.mediaType == .video ? segment.playerVideoStart : segment.playerAudioStart
        let expectedDuration = track.mediaType == .video ? segment.playerVideoDuration : segment.playerAudioDuration
        #expect(CMTimeCompare(range.start, CMTime(value: expectedStart.value, timescale: expectedStart.timescale)) == 0)
        #expect(CMTimeCompare(range.duration, CMTime(value: expectedDuration.value, timescale: expectedDuration.timescale)) == 0)
    }
}

private func nativeEmptyEdit(_ sample: CMSampleBuffer) -> Bool {
    let empty = CMGetAttachment(sample, key: kCMSampleBufferAttachmentKey_EmptyMedia, attachmentModeOut: nil) as? Bool == true
    // AVAssetReaderOutput.h defines zero-sample marker buffers separately from
    // media samples; this never discounts a real decoded frame or PCM sample.
    guard empty || CMSampleBufferGetNumSamples(sample) == 0 else { return false }
    return true
}
