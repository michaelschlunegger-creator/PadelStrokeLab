#if DEBUG && targetEnvironment(simulator)
@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import CoreVideo
import Foundation
import PadelCore

/// Offline UI fixture. Only the test's temporary root is eligible. A moving
/// ball and a soft generated tone exercise the native writer without sensors.
nonisolated struct VideoMotionReviewFixture: Sendable {
    private let phone: URL
    private let scope: VideoMotionTransportScope
    private let motion: VideoMotionMotionReady
    private let generation = UUID(), domain = UUID()

    init(phone: URL, rawStore: RecordingStore, rawRoot: URL, preparation: OwnerPreparation, watchEpoch: UUID) throws {
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
        guard phone.resolvingSymlinksInPath().path.hasPrefix(temporary),
              rawRoot.resolvingSymlinksInPath().path.hasPrefix(temporary) else { throw VideoMotionError.integrity }
        self.phone = phone
        let metadata = rawStore.metadata
        let binding = try VideoMotionBinding(sessionID: UUID(), recordingID: metadata.recordingID,
            preparation: preparation, createdAtUnixSeconds: metadata.clock.wallAnchorUnixSeconds, appBuild: "synthetic")
        scope = try VideoMotionTransportScope(binding: binding, armGeneration: UUID(), phoneEpoch: UUID(), watchEpoch: watchEpoch)
        // 50 Hz synthetic set with a stronger excursion at the centre of each pass.
        func append(_ range: Range<Int>, sequence: Int) throws {
            for stream in RecordingStream.allCases {
                let samples = range.map { index -> RecordingSample in
                    let time = Double(index) / 50
                    let rate = sin((time - 0.2) * .pi)
                    let values: [Double] = stream == .accelerometer ? [rate, 0, -1]
                        : [0, 2 * rate, 0, 0, 0, -1, rate, 0, 0, 0, 0, 0, 1]
                    return .init(timestamp: metadata.clock.monotonicAnchorSeconds + time, values: values)
                }
                try rawStore.append(.init(recordingID: metadata.recordingID, clockDomainID: metadata.clock.domainID,
                    stream: stream, sequence: sequence, samples: samples))
            }
        }
        try append(0..<20, sequence: 0)
        let ready = try RecordingStore.inspect(root: rawRoot, recordingID: metadata.recordingID)
        guard ready.issues.isEmpty, ready.chunks.count == 2, let digest = ready.verifiedManifestDigest,
              let first = ready.chunks.map(\.firstTimestamp).min(), let last = ready.chunks.map(\.lastTimestamp).max()
        else { throw VideoMotionError.integrity }
        let bridge = try VideoMotionClockBridge(device: .watch, sourceClockDomainID: metadata.clock.domainID,
            runtimeEpoch: watchEpoch, source: .machAbsolute(ticks: 100_000_000_000, numerator: 1, denominator: 1),
            sourceBeforeSeconds: 100, sourceAfterSeconds: 100, runtimeBeforeSeconds: 2, runtimeAfterSeconds: 2,
            roundingUncertaintySeconds: 1e-9)
        motion = try VideoMotionMotionReady(captureGeneration: UUID(), clockDomainID: metadata.clock.domainID,
            firstTimestamp: first, lastTimestamp: last, accelerationChunks: 1, deviceMotionChunks: 1,
            completedChunkCount: ready.chunks.count, manifestDigest: digest, clockBridge: bridge)
        try append(20..<250, sequence: 1)
    }

    func write() async throws {
        let binding = scope.binding, authority = binding.preparation.authority
        let writer = try PhoneVideoWriter(base: phone, binding: binding, authority: authority,
            configuration: .init(width: 320, height: 180, videoBitRate: 500_000, maximumDuration: 5),
            generation: generation)
        do {
            for frame in 0..<120 {
                try Task.checkCancellation()
                let pts = CMTime(value: 102 * 48_000 + Int64(frame) * 1_600, timescale: 48_000)
                let host = pts.seconds, uptime = host - 100
                let timing = PhoneVideoSampleTiming(presentationTime: pts, duration: .init(value: 1, timescale: 30),
                    hostTime: pts, clockEpoch: domain, hostBracket: host...(host + 0.001), uptimeBracket: uptime...(uptime + 0.001))
                for track in [PhoneVideoTrack.video, .audio] {
                    let buffer = try track == .video ? video(pts, frame) : audio(pts, frame)
                    let status = writer.append(.init(buffer: buffer, track: track, timing: timing, generation: generation))
                    guard status == .accepted || status == .buffered else { throw VideoMotionError.integrity }
                }
                try await Task.sleep(for: .milliseconds(34))
            }
            let manifest = try await writer.finish(reason: nil)
            guard manifest.state == .complete, let segment = manifest.segments.first,
                  segment.acceptedAudioSamples == 120, segment.acceptedVideoSamples == 120
            else { throw VideoMotionError.integrity }
            let evidence = try evidenceForReplay(segment)
            try await writer.performStore { store in
                let session = try store.read(binding)
                let closed = try session.next(retention: .closed, evidence: evidence)
                try store.publish(closed, expectedDigest: session.digest, authority: authority)
            }
            await writer.close()
        } catch {
            await writer.close()
            throw error
        }
    }

    private func evidenceForReplay(_ segment: VideoMotionMediaSegment) throws -> VideoMotionEvidence {
        // Corresponding readings at the first video frame are 102 s host,
        // 2 s phone uptime, 2.2 s Watch uptime and 100.2 s raw motion.
        var evidence = try VideoMotionEvidence(scope: scope)
        var state = try VideoMotionProtocol(binding: scope.binding, armGeneration: scope.armGeneration,
            phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch, device: .phone)
        func observe(_ sender: VideoMotionDevice, _ sequence: Int, _ message: VideoMotionControlMessage, at time: Double) throws {
            let command = try VideoMotionControlEnvelope(operationID: UUID(), binding: scope.binding,
                armGeneration: scope.armGeneration, phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                sender: sender, sequence: sequence, message: message)
            let result = try state.receive(command, at: time)
            evidence = try evidence.appending(.control(command, result.receipt, observer: .phone))
        }
        let bridge = try VideoMotionClockBridge(device: .phone, sourceClockDomainID: domain, runtimeEpoch: scope.phoneEpoch,
            source: .coreMediaHost, sourceBeforeSeconds: 102, sourceAfterSeconds: 102.001,
            runtimeBeforeSeconds: 2, runtimeAfterSeconds: 2.001, roundingUncertaintySeconds: 1e-9)
        try observe(.watch, 1, .start, at: 1.9)
        try observe(.phone, 1, .phoneStarted(.init(writerGeneration: generation, clockDomainID: domain,
            firstVideoPTS: segment.sourceVideoStart, firstAudioPTS: segment.sourceAudioStart,
            firstHostTime: 102, clockBridge: bridge)), at: 2.1)
        try observe(.watch, 2, .motionReady(motion), at: 2.5)
        let exchanges = try [0.5, 3.5, 6.5].map { time in
            try VideoMotionClockExchange(phoneEpoch: scope.phoneEpoch, watchEpoch: scope.watchEpoch,
                phoneSent: time, watchReceived: time + 0.202, watchSent: time + 0.203, phoneReceived: time + 0.005)
        }
        for exchange in exchanges { evidence = try evidence.appending(.clockExchange(exchange)) }
        return try evidence.appending(.clockMapping(.init(exchanges: exchanges)))
    }

    private func video(_ pts: CMTime, _ frame: Int) throws -> CMSampleBuffer {
        var pixel: CVPixelBuffer?
        guard CVPixelBufferCreate(kCFAllocatorDefault, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixel) == kCVReturnSuccess,
              let pixel, CVPixelBufferLockBaseAddress(pixel, []) == kCVReturnSuccess else { throw VideoMotionError.integrity }
        do {
            defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
            guard let address = CVPixelBufferGetBaseAddress(pixel) else { throw VideoMotionError.integrity }
            let x = 160 - Int(132 * cos(Double(frame) * .pi / 30))
            let y = 126 - Int(80 * abs(sin(Double(frame) * .pi / 30)))
            for row in 0..<180 {
                let pixels = address.advanced(by: row * CVPixelBufferGetBytesPerRow(pixel)).assumingMemoryBound(to: UInt32.self)
                for column in 0..<320 {
                    let dx = column - x, dy = row - y
                    let line = abs(row - 136) <= 1 || abs(column - 160) <= 1
                    pixels[column] = dx * dx + dy * dy < 100 ? 0xFFDEFF51 : (line ? 0xFF94D1CC : 0xFF104852)
                }
            }
        }
        var format: CMVideoFormatDescription?, sample: CMSampleBuffer?
        var time = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel,
                formatDescriptionOut: &format) == noErr, let format,
              CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixel,
                formatDescription: format, sampleTiming: &time, sampleBufferOut: &sample) == noErr, let sample
        else { throw VideoMotionError.integrity }
        return sample
    }

    private func audio(_ pts: CMTime, _ frame: Int) throws -> CMSampleBuffer {
        var pcm = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 2,
            mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?, block: CMBlockBuffer?, sample: CMSampleBuffer?
        guard CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &pcm, layoutSize: 0,
                layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
              let format, CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil,
                blockLength: 3_200, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                dataLength: 3_200, flags: 0, blockBufferOut: &block) == noErr, let block else { throw VideoMotionError.integrity }
        let samples: [Int16] = (0..<1_600).map { index in
            let t = Double(frame * 1_600 + index) / 48_000
            return Int16(sin(2 * .pi * 330 * t) * 1_200)
        }
        let status = samples.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes.count)
        }
        var time = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var size = 2
        guard status == noErr, CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: block,
                formatDescription: format, sampleCount: 1_600, sampleTimingEntryCount: 1, sampleTimingArray: &time,
                sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample
        else { throw VideoMotionError.integrity }
        return sample
    }
}
#endif
