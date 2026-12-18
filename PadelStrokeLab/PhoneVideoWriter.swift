@preconcurrency import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation
import PadelCore

nonisolated enum PhoneVideoAppendResult: Sendable { case accepted, buffered, dropped, ignored, failed }
nonisolated struct PhoneVideoWriterFaults: Sendable {
    var beforeAppend: (@Sendable (Int, PhoneVideoTrack) throws -> Void)? = nil
    var beforePublish: (@Sendable (Int) throws -> Void)? = nil
    var beforeVerification: (@Sendable (Int) async -> Void)? = nil
}
nonisolated struct PhoneVideoWriterSnapshot: Sendable {
    let generation: UUID
    let firstAcceptedVideo: PhoneVideoSampleTiming?, firstAcceptedAudio: PhoneVideoSampleTiming?
    let manifest: VideoMotionMediaManifest
    let maximumResidentWriters: Int, pendingFinalizations: Int, droppedSamples: Int
    let acceptedVideoSamples: Int, acceptedAudioSamples: Int
    let failureReason: String?
}

/// One serial owner for native ingress and the exclusive metadata lease. No raw
/// sample is retained or asynchronously enqueued. Only bounded segments finalize.
nonisolated final class PhoneVideoWriter: @unchecked Sendable {
    private let queue: DispatchQueue
    private let key = DispatchSpecificKey<UUID>(), queueID = UUID()
    private let store: VideoMotionStore
    private let binding: VideoMotionBinding, generation: UUID
    private let configuration: VideoMotionMediaConfiguration, faults: PhoneVideoWriterFaults
    private var manifest: VideoMotionMediaManifest
    private var active: Segment?, finalizing: Segment?
    // At most one unaccepted sample per track, only at startup/common cuts.
    private var pendingVideo: PhoneVideoSample?, pendingAudio: PhoneVideoSample?
    private var seenVideo: PhoneVideoSampleTiming?, seenAudio: PhoneVideoSampleTiming?
    private var videoFormat: CMFormatDescription?, audioFormat: CMFormatDescription?
    private var firstVideo: PhoneVideoSampleTiming?, firstAudio: PhoneVideoSampleTiming?
    private var lastVideo: PhoneVideoSampleTiming?, lastAudio: PhoneVideoSampleTiming?
    private var origin: PhoneVideoSampleTiming?
    private var nextSequence = 0, maximumResident = 0, dropped = 0
    private var acceptedVideo = 0, acceptedAudio = 0
    private var terminal = false, closed = false
    private var failure: String?, fatalError: (any Error)?
    private var gaps: [VideoMotionMediaGap] = [], unverified: [String] = []
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    init(base: URL, binding: VideoMotionBinding, authority: OwnerPracticeIdentity,
         configuration: VideoMotionMediaConfiguration, generation: UUID,
         faults: PhoneVideoWriterFaults = .init(),
         availableBytes: (@Sendable () throws -> Int64)? = nil,
         queue: DispatchQueue? = nil) throws {
        // Validate and reserve BEFORE consuming either session identity.
        _ = try VideoMotionMediaConfiguration(width: configuration.width, height: configuration.height,
            framesPerSecond: configuration.framesPerSecond, videoBitRate: configuration.videoBitRate,
            audioBitRate: configuration.audioBitRate, maximumDuration: configuration.maximumDuration)
        guard try (availableBytes?() ?? Self.availableCapacity(base)) >= configuration.reserveBytes else { throw VideoMotionError.capacity }
        let store = try VideoMotionStore(base: base)
        do {
            _ = try store.create(binding, authority: authority)
            manifest = try store.beginMedia(binding, authority: authority, configuration: configuration, generation: generation)
        } catch { store.close(); throw error }
        self.store = store; self.binding = binding; self.configuration = configuration
        self.generation = generation; self.faults = faults
        self.queue = queue ?? DispatchQueue(label: "PadelStrokeLab.video-writer", qos: .userInitiated)
        self.queue.setSpecific(key: key, value: queueID)
    }

    static func availableCapacity(_ base: URL) throws -> Int64 {
        let values = try base.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let capacity = values.volumeAvailableCapacityForImportantUsage else { throw VideoMotionError.capacity }
        return capacity
    }
    private func sync<T>(_ work: () throws -> T) rethrows -> T {
        if DispatchQueue.getSpecific(key: key) == queueID { return try work() }
        return try queue.sync(execute: work)
    }
    private func serialized<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work() }) }
        }
    }
    func performStore<T: Sendable>(_ work: @escaping @Sendable (VideoMotionStore) throws -> T) async throws -> T {
        try await serialized { guard !self.closed else { throw VideoMotionError.closed }; return try work(self.store) }
    }
    func snapshot() async -> PhoneVideoWriterSnapshot {
        sync { PhoneVideoWriterSnapshot(generation: generation, firstAcceptedVideo: firstVideo,
            firstAcceptedAudio: firstAudio, manifest: manifest, maximumResidentWriters: maximumResident,
            pendingFinalizations: finalizing == nil ? 0 : 1, droppedSamples: dropped,
            acceptedVideoSamples: acceptedVideo, acceptedAudioSamples: acceptedAudio, failureReason: failure) }
    }
    func append(_ sample: PhoneVideoSample) -> PhoneVideoAppendResult {
        sync {
            guard sample.generation == generation, !terminal, !closed else { return .ignored }
            guard failure == nil else { return .failed }
            do {
                _ = try store.mediaDirectoryURL(binding)
                try validate(sample)
                if let reference = origin ?? pendingVideo?.timing ?? pendingAudio?.timing,
                   CMTimeGetSeconds(CMTimeSubtract(sample.timing.presentationTime, reference.presentationTime)) >= configuration.maximumDuration {
                    noteGap("Source duration limit", sample: sample); terminal = true; return .dropped
                }
                if sample.track == .video { seenVideo = sample.timing } else { seenAudio = sample.timing }
                if let active, CMTimeGetSeconds(CMTimeSubtract(sample.timing.presentationTime, active.start)) < configuration.segmentDuration {
                    return try appendAccepted(sample, to: active)
                }
                if active != nil, finalizing != nil { noteGap("Finalization backlog", sample: sample); return .dropped }
                if sample.track == .video {
                    guard pendingVideo == nil else { noteGap("Common-cut buffer limit", sample: sample); return .dropped }
                    pendingVideo = sample
                } else {
                    guard pendingAudio == nil else { noteGap("Common-cut buffer limit", sample: sample); return .dropped }
                    pendingAudio = sample
                }
                guard let video = pendingVideo, let audio = pendingAudio else { return .buffered }
                let ordered = [video, audio].sorted { CMTimeCompare($0.timing.presentationTime, $1.timing.presentationTime) < 0 }
                if let active { try beginFinalization(active) }
                guard nextSequence < 28 else { throw VideoMotionError.capacity }
                let url = try store.mediaOutputURL(binding, sequence: nextSequence)
                let segment = try Segment(sequence: nextSequence, url: url, start: ordered[0].timing.presentationTime, configuration: configuration)
                active = segment; nextSequence += 1
                maximumResident = max(maximumResident, (finalizing == nil ? 0 : 1) + 1)
                _ = try store.mediaDirectoryURL(binding)
                pendingVideo = nil; pendingAudio = nil
                if origin == nil { origin = ordered[0].timing }
                var result: PhoneVideoAppendResult = .failed
                for buffered in ordered {
                    let appended = try appendAccepted(buffered, to: segment)
                    if buffered.track == sample.track { result = appended }
                }
                return result
            } catch {
                fail(error)
                return .failed
            }
        }
    }

    private func appendAccepted(_ sample: PhoneVideoSample, to segment: Segment) throws -> PhoneVideoAppendResult {
        guard CMTimeCompare(sample.timing.presentationTime, segment.start) >= 0 else { throw PhoneVideoCaptureError.invalidTiming }
        try faults.beforeAppend?(segment.sequence, sample.track)
        guard try segment.append(sample) else { noteGap("Native writer backpressure", sample: sample); return .dropped }
        if let previous = sample.track == .video ? lastVideo : lastAudio {
            let interval = CMTimeGetSeconds(CMTimeSubtract(sample.timing.presentationTime, previous.presentationTime))
            let expected = sample.track == .video ? 1.0 / Double(configuration.framesPerSecond) : CMTimeGetSeconds(previous.duration)
            if expected.isFinite && expected > 0 && interval > expected + 0.001 {
                noteGap("Source sample gap", sample: sample, droppedInput: false)
            }
        }
        if sample.track == .video {
            if firstVideo == nil { firstVideo = sample.timing }; lastVideo = sample.timing; acceptedVideo += 1
            videoFormat = CMSampleBufferGetFormatDescription(sample.buffer)
        } else {
            if firstAudio == nil { firstAudio = sample.timing }; lastAudio = sample.timing; acceptedAudio += 1
            audioFormat = CMSampleBufferGetFormatDescription(sample.buffer)
        }
        return .accepted
    }

    private func validate(_ sample: PhoneVideoSample) throws {
        let time = sample.timing
        guard CMSampleBufferIsValid(sample.buffer), CMSampleBufferDataIsReady(sample.buffer),
              CMSampleBufferGetNumSamples(sample.buffer) > 0,
              PhoneVideoSampleTiming.valid(time.presentationTime), PhoneVideoSampleTiming.valid(time.hostTime),
              CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample.buffer), time.presentationTime) == 0,
              let format = CMSampleBufferGetFormatDescription(sample.buffer),
              CMFormatDescriptionGetMediaType(format) == (sample.track == .video ? kCMMediaType_Video : kCMMediaType_Audio)
        else { throw PhoneVideoCaptureError.invalidTiming }
        _ = try Self.retained(time)
        if let reference = origin ?? pendingVideo?.timing ?? pendingAudio?.timing {
            guard time.clockEpoch == reference.clockEpoch, time.presentationTime.epoch == reference.presentationTime.epoch,
                  time.hostTime.epoch == reference.hostTime.epoch else { throw PhoneVideoCaptureError.invalidTiming }
        }
        if let previous = sample.track == .video ? seenVideo : seenAudio {
            guard CMTimeCompare(time.presentationTime, previous.presentationTime) > 0,
                  CMTimeCompare(time.hostTime, previous.hostTime) > 0 else { throw PhoneVideoCaptureError.invalidTiming }
        }
        if let previous = sample.track == .video ? videoFormat : audioFormat,
           !CMFormatDescriptionEqual(previous, otherFormatDescription: format) { throw PhoneVideoCaptureError.unsupportedFormat }
        if sample.track == .video {
            let size = CMVideoFormatDescriptionGetDimensions(format)
            guard size.width == configuration.width, size.height == configuration.height,
                  CMSampleBufferGetImageBuffer(sample.buffer) != nil else { throw PhoneVideoCaptureError.unsupportedFormat }
        } else {
            guard let audio = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
                  audio.mFormatID == kAudioFormatLinearPCM, (8_000...192_000).contains(audio.mSampleRate),
                  (1...2).contains(audio.mChannelsPerFrame) else { throw PhoneVideoCaptureError.unsupportedFormat }
        }
    }
    private func noteGap(_ reason: String, sample: PhoneVideoSample? = nil, droppedInput: Bool = true) {
        dropped += sample == nil || !droppedInput ? 0 : 1
        let timestamp = sample.flatMap { try? Self.timestamp($0.timing.presentationTime) }
        let clean = String(String.UnicodeScalarView(reason.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(64)))
        let reason = clean.isEmpty ? "Media interruption" : clean
        do {
            if let last = gaps.last, last.reason == reason, last.count < 1_000_000 {
                let times = [last.first, last.last, timestamp].compactMap { $0 }.sorted { $0.seconds < $1.seconds }
                gaps[gaps.count - 1] = try .init(reason: reason, first: times.first, last: times.last, count: last.count + 1)
            } else if gaps.count < 128 { gaps.append(try .init(reason: reason, first: timestamp, last: timestamp)) }
        } catch { fatalError = error; failure = "Invalid media gap evidence" }
    }
    private func discardBuffered() {
        for sample in [pendingVideo, pendingAudio].compactMap({ $0 }) { noteGap("Incomplete common-cut coverage", sample: sample) }
        pendingVideo = nil; pendingAudio = nil
    }
    private func fail(_ error: any Error, fatal: Bool = false) {
        if failure == nil { failure = String(String(describing: error).prefix(768)); noteGap("Native media failure") }
        if fatal { fatalError = error }
    }
    private func beginFinalization(_ segment: Segment) throws {
        guard finalizing == nil else { throw VideoMotionError.busy }
        active = nil
        guard segment.video != nil, segment.audio != nil else {
            segment.writer.cancelWriting(); noteGap("Incomplete track coverage"); return
        }
        let receipt = try segment.receipt()
        try store.publishMediaReceipt(receipt, binding: binding)
        finalizing = segment
        segment.videoReceiver.finish(); segment.audioReceiver.finish()
        segment.writer.finishWriting { [self, segment] in
            Task {
                await faults.beforeVerification?(segment.sequence)
                var stage = "native finish"
                do {
                    guard segment.writer.status == .completed else { throw segment.writer.error ?? VideoMotionError.integrity }
                    stage = "pre-verification identity"
                    let identity = try await serialized { try self.store.inspectMediaFile(self.binding, sequence: segment.sequence) }
                    stage = "native verification"
                    let facts = try await Self.verify(segment.url, receipt: receipt)
                    stage = "post-verification seal/publication"
                    try await serialized {
                        guard try self.store.inspectMediaFile(self.binding, sequence: segment.sequence) == identity else { throw VideoMotionError.integrity }
                        try self.faults.beforePublish?(segment.sequence)
                        let file = try self.store.sealMediaFile(self.binding, sequence: segment.sequence, verifiedIdentity: identity)
                        let verified = try facts.segment(receipt: receipt, file: file)
                        let next = try self.manifest.next(segments: self.manifest.segments + [verified], gaps: self.gaps, unverified: self.unverified)
                        try self.store.publishMedia(next, binding: self.binding, expectedDigest: self.manifest.digest)
                        self.manifest = next
                    }
                } catch {
                    self.sync {
                        self.fail(VideoMotionError.invalid("\(stage): \(error)"))
                        let name = VideoMotionMediaSegment.name(segment.sequence, pending: true)
                        if !self.unverified.contains(name) { self.unverified.append(name) }
                    }
                }
                self.sync {
                    self.finalizing = nil
                    let waiters = self.idleWaiters; self.idleWaiters = []
                    for waiter in waiters { waiter.resume() }
                }
            }
        }
    }
    private func waitForFinalizer() async {
        await withCheckedContinuation { continuation in
            sync { if finalizing == nil { continuation.resume() } else { idleWaiters.append(continuation) } }
        }
    }
    func finish(reason: String?) async throws -> VideoMotionMediaManifest {
        sync { terminal = true; discardBuffered(); if let reason { noteGap(String(reason.prefix(240))) } }
        await waitForFinalizer()
        try sync {
            guard !closed else { throw VideoMotionError.closed }
            if manifest.state == .complete || manifest.state == .partial { return }
            _ = try store.mediaDirectoryURL(binding)
            if let active { try beginFinalization(active) }
        }
        await waitForFinalizer()
        return try sync {
            guard !closed else { throw VideoMotionError.closed }
            if let fatalError { throw fatalError }
            _ = try store.mediaDirectoryURL(binding)
            if manifest.state != .recording { return manifest }
            let complete = failure == nil && gaps.isEmpty && unverified.isEmpty && !manifest.segments.isEmpty
            if !complete && gaps.isEmpty { noteGap("No verified both-track media") }
            let next = try manifest.next(state: complete ? .complete : .partial, gaps: gaps, unverified: unverified)
            try store.publishMedia(next, binding: binding, expectedDigest: manifest.digest)
            manifest = next; return next
        }
    }
    func abort(reason: String) async {
        sync {
            terminal = true
            discardBuffered()
            if let active { active.writer.cancelWriting(); self.active = nil; noteGap("Interrupted active media tail") }
            noteGap(String(reason.prefix(240)))
        }
        await waitForFinalizer()
        do { _ = try await finish(reason: nil) } catch { sync { fail(error, fatal: true) } }
    }
    func close() async {
        if sync({ closed }) { return }
        if sync({ manifest.state == .recording }) { await abort(reason: "Writer closed before successful finish") }
        await waitForFinalizer()
        sync { if !closed { closed = true; store.close() } }
    }

    private static func timestamp(_ time: CMTime) throws -> VideoMotionMediaTimestamp {
        guard PhoneVideoSampleTiming.valid(time) else { throw PhoneVideoCaptureError.invalidTiming }
        return try .init(value: time.value, timescale: time.timescale, epoch: time.epoch)
    }
    private static func retained(_ time: PhoneVideoSampleTiming) throws -> VideoMotionMediaSampleTime {
        try .init(pts: timestamp(time.presentationTime), hostTime: timestamp(time.hostTime),
            duration: time.duration.isNumeric ? timestamp(time.duration) : nil, clockEpoch: time.clockEpoch,
            hostLower: time.hostBracket.lowerBound, hostUpper: time.hostBracket.upperBound,
            uptimeLower: time.uptimeBracket.lowerBound, uptimeUpper: time.uptimeBracket.upperBound)
    }
    private final class Segment: @unchecked Sendable {
        let sequence: Int, url: URL, start: CMTime, writer: AVAssetWriter
        let videoReceiver: AVAssetWriterInput.SampleBufferReceiver, audioReceiver: AVAssetWriterInput.SampleBufferReceiver
        var video: VideoMotionMediaTrackReceipt?, audio: VideoMotionMediaTrackReceipt?
        private var videoFormat: CMFormatDescription?, audioFormat: CMFormatDescription?
        init(sequence: Int, url: URL, start: CMTime, configuration: VideoMotionMediaConfiguration) throws {
            self.sequence = sequence; self.url = url; self.start = start
            writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: configuration.width, AVVideoHeightKey: configuration.height,
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: configuration.videoBitRate,
                    AVVideoMaxKeyFrameIntervalKey: 30, AVVideoAllowFrameReorderingKey: false]])
            let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: configuration.audioBitRate])
            // The native regression exposed offline interleaving stalls with
            // appendImmediately alone. This still-available input setting is
            // required for the synchronous real-time push source on SDK 27.
            video.expectsMediaDataInRealTime = true; audio.expectsMediaDataInRealTime = true
            guard writer.canAdd(video), writer.canAdd(audio) else { throw PhoneVideoCaptureError.unsupportedFormat }
            writer.add(video); writer.add(audio)
            videoReceiver = writer.inputReceiver(for: video); audioReceiver = writer.inputReceiver(for: audio)
            try writer.start(); writer.startSession(atSourceTime: start)
        }
        func append(_ sample: PhoneVideoSample) throws -> Bool {
            guard let format = CMSampleBufferGetFormatDescription(sample.buffer) else { throw PhoneVideoCaptureError.unsupportedFormat }
            if let previous = sample.track == .video ? videoFormat : audioFormat,
               !CMFormatDescriptionEqual(previous, otherFormatDescription: format) { throw PhoneVideoCaptureError.unsupportedFormat }
            let buffer = CMReadySampleBuffer<CMSampleBuffer.DynamicContent>(unsafeBuffer: sample.buffer)
            let receiver = sample.track == .video ? videoReceiver : audioReceiver
            guard try receiver.appendImmediately(buffer) else { return false }
            let time = try PhoneVideoWriter.retained(sample.timing)
            let previous = sample.track == .video ? video : audio
            let receipt = try VideoMotionMediaTrackReceipt(first: previous?.first ?? time, last: time,
                sampleBuffers: (previous?.sampleBuffers ?? 0) + 1)
            if sample.track == .video { video = receipt; videoFormat = format } else { audio = receipt; audioFormat = format }
            return true
        }
        func receipt() throws -> VideoMotionMediaReceipt {
            try .init(sequence: sequence, sourceStart: PhoneVideoWriter.timestamp(start), video: video, audio: audio)
        }
    }

    private struct PlayableFacts: Sendable {
        let videoStart: VideoMotionMediaTimestamp, videoDuration: VideoMotionMediaTimestamp
        let audioStart: VideoMotionMediaTimestamp, audioDuration: VideoMotionMediaTimestamp
        let videoTrackStart: VideoMotionMediaTimestamp, videoTrackDuration: VideoMotionMediaTimestamp
        let audioTrackStart: VideoMotionMediaTimestamp, audioTrackDuration: VideoMotionMediaTimestamp
        func segment(receipt: VideoMotionMediaReceipt, file: VideoMotionMediaFile) throws -> VideoMotionMediaSegment {
            try .init(receipt: receipt, fileName: file.fileName, sha256: file.sha256, byteCount: file.byteCount,
                playerVideoStart: videoStart, playerVideoDuration: videoDuration,
                playerAudioStart: audioStart, playerAudioDuration: audioDuration,
                playerVideoTrackStart: videoTrackStart, playerVideoTrackDuration: videoTrackDuration,
                playerAudioTrackStart: audioTrackStart, playerAudioTrackDuration: audioTrackDuration)
        }
    }
    /// Read the entire bounded segment independently: compressed first video frame
    /// must be a sync frame, decoded counts/PTS and decoded PCM must cover receipts.
    private static func verify(_ url: URL, receipt: VideoMotionMediaReceipt) async throws -> PlayableFacts {
        guard let videoReceipt = receipt.video, let audioReceipt = receipt.audio else { throw VideoMotionError.invalid("verify missing receipt tracks") }
        let asset = AVURLAsset(url: url)
        let videos = try await asset.loadTracks(withMediaType: .video), audios = try await asset.loadTracks(withMediaType: .audio)
        guard videos.count == 1, audios.count == 1 else { throw VideoMotionError.invalid("verify track counts \(videos.count)/\(audios.count)") }
        let videoRange = try await videos[0].load(.timeRange), audioRange = try await audios[0].load(.timeRange)
        let videoMedia = try await actualMediaRange(videos[0]), audioMedia = try await actualMediaRange(audios[0])
        let compressed = try AVAssetReader(asset: asset)
        let compressedOutput = AVAssetReaderTrackOutput(track: videos[0], outputSettings: nil)
        guard compressed.canAdd(compressedOutput) else { throw VideoMotionError.invalid("verify compressed reader setup") }
        compressed.add(compressedOutput); try compressed.start()
        var packets: [(pts: CMTime, duration: CMTime)] = []
        while let sample = compressedOutput.copyNextSampleBuffer() {
            if readerMarker(sample) { continue }
            let pts = CMSampleBufferGetOutputPresentationTimeStamp(sample), duration = CMSampleBufferGetOutputDuration(sample)
            guard CMSampleBufferGetNumSamples(sample) == 1, PhoneVideoSampleTiming.valid(pts),
                  PhoneVideoSampleTiming.valid(duration), CMTimeGetSeconds(duration) > 0,
                  packets.last == nil || CMTimeCompare(pts, packets.last!.pts) > 0 else {
                throw VideoMotionError.invalid("verify compressed packet: \(sampleDetails(sample))")
            }
            if packets.isEmpty {
                let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[String: Any]]
                guard attachments?.first?[kCMSampleAttachmentKey_NotSync as String] as? Bool != true else {
                    throw VideoMotionError.invalid("verify first actual packet not sync")
                }
            }
            packets.append((pts, duration))
            guard packets.count <= 4_000 else { throw VideoMotionError.capacity }
        }
        guard compressed.status == .completed, packets.count == videoReceipt.sampleBuffers,
              let lastPacket = packets.last,
              abs(CMTimeGetSeconds(CMTimeSubtract(CMTimeAdd(lastPacket.pts, lastPacket.duration), CMTimeRangeGetEnd(videoMedia)))) < 0.001
        else { throw VideoMotionError.invalid("verify compressed coverage/native target endpoint") }
        let reader = try AVAssetReader(asset: asset)
        let audioReader = try AVAssetReader(asset: asset)
        reader.timeRange = videoMedia; audioReader.timeRange = audioMedia
        let video = AVAssetReaderTrackOutput(track: videos[0], outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        let audio = AVAssetReaderTrackOutput(track: audios[0], outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
        guard reader.canAdd(video), audioReader.canAdd(audio) else { throw VideoMotionError.invalid("verify decoded reader setup") }
        reader.add(video); audioReader.add(audio); try reader.start(); try audioReader.start()
        var videoCount = 0, audioFrames = 0
        var firstVideo: CMTime?, lastVideo: CMTime?, lastVideoEnd: CMTime?, firstAudio: CMTime?, lastAudioEnd: CMTime?
        while let sample = video.copyNextSampleBuffer() {
            if readerMarker(sample) { continue }
            let pts = CMSampleBufferGetOutputPresentationTimeStamp(sample)
            guard PhoneVideoSampleTiming.valid(pts), CMSampleBufferGetImageBuffer(sample) != nil,
                  lastVideo == nil || CMTimeCompare(pts, lastVideo!) > 0 else { throw VideoMotionError.invalid("verify video sample: \(sampleDetails(sample))") }
            guard videoCount < packets.count,
                  abs(CMTimeGetSeconds(CMTimeSubtract(pts, packets[videoCount].pts))) < 0.001 else {
                throw VideoMotionError.invalid("verify decoded image does not match actual packet PTS")
            }
            if firstVideo == nil { firstVideo = pts }; lastVideo = pts
            // Decoded image durations are legitimately invalid. The coded packet
            // duration and native nonempty target end independently agree above.
            lastVideoEnd = CMTimeAdd(packets[videoCount].pts, packets[videoCount].duration); videoCount += 1
            guard videoCount <= 4_000 else { throw VideoMotionError.capacity }
        }
        while let sample = audio.copyNextSampleBuffer() {
            if readerMarker(sample) { continue }
            let pts = CMSampleBufferGetOutputPresentationTimeStamp(sample), duration = CMSampleBufferGetOutputDuration(sample)
            guard PhoneVideoSampleTiming.valid(pts), PhoneVideoSampleTiming.valid(duration),
                  CMTimeGetSeconds(duration) > 0 else { throw VideoMotionError.invalid("verify audio sample: \(sampleDetails(sample))") }
            if firstAudio == nil { firstAudio = pts }
            lastAudioEnd = CMTimeAdd(pts, duration); audioFrames += CMSampleBufferGetNumSamples(sample)
            guard audioFrames <= 6_400_000 else { throw VideoMotionError.capacity }
        }
        guard reader.status == .completed, audioReader.status == .completed, videoCount == videoReceipt.sampleBuffers,
              let firstVideo, let lastVideo, let lastVideoEnd, let firstAudio, let lastAudioEnd else {
            throw VideoMotionError.invalid("Decoded track counts: video \(videoCount)/\(videoReceipt.sampleBuffers), audioFrames \(audioFrames), reader \(reader.status.rawValue)")
        }
        let expectedVideoStart = videoReceipt.first.pts.seconds - receipt.sourceStart.seconds
        let expectedVideoEnd = videoReceipt.last.pts.seconds - receipt.sourceStart.seconds
        let expectedAudioStart = audioReceipt.first.pts.seconds - receipt.sourceStart.seconds
        guard let lastAudioDuration = audioReceipt.last.duration else { throw VideoMotionError.invalid("verify missing source audio duration") }
        let expectedAudioEnd = audioReceipt.last.pts.seconds + lastAudioDuration.seconds - receipt.sourceStart.seconds
        let expectedFrames = (expectedAudioEnd - expectedAudioStart) * 48_000
        guard abs(CMTimeGetSeconds(firstVideo) - expectedVideoStart) < 0.001,
              abs(CMTimeGetSeconds(lastVideo) - expectedVideoEnd) < 0.001,
              abs(CMTimeGetSeconds(firstAudio) - expectedAudioStart) <= 4_096.0 / 48_000,
              abs(CMTimeGetSeconds(lastAudioEnd) - expectedAudioEnd) <= 4_096.0 / 48_000,
              abs(Double(audioFrames) - expectedFrames) <= 4_096 else {
            throw VideoMotionError.invalid("Decoded coverage: video \(CMTimeGetSeconds(firstVideo))...\(CMTimeGetSeconds(lastVideo)) expected \(expectedVideoStart)...\(expectedVideoEnd); audio \(CMTimeGetSeconds(firstAudio))...\(CMTimeGetSeconds(lastAudioEnd)) expected \(expectedAudioStart)...\(expectedAudioEnd); frames \(audioFrames)/\(expectedFrames)")
        }
        return try .init(videoStart: timestamp(firstVideo), videoDuration: timestamp(CMTimeSubtract(lastVideoEnd, firstVideo)),
            audioStart: timestamp(firstAudio), audioDuration: timestamp(CMTimeSubtract(lastAudioEnd, firstAudio)),
            videoTrackStart: timestamp(videoRange.start), videoTrackDuration: timestamp(videoRange.duration),
            audioTrackStart: timestamp(audioRange.start), audioTrackDuration: timestamp(audioRange.duration))
    }

    private static func readerMarker(_ sample: CMSampleBuffer) -> Bool {
        let declared = CMGetAttachment(sample, key: kCMSampleBufferAttachmentKey_EmptyMedia, attachmentModeOut: nil) as? Bool == true
        return declared || CMSampleBufferGetNumSamples(sample) == 0
    }
    private static func actualMediaRange(_ track: AVAssetTrack) async throws -> CMTimeRange {
        let edits = try await track.load(.segments)
        let ranges = edits.filter { !$0.isEmpty }.map { $0.timeMapping.target }
        guard (1...64).contains(ranges.count), let first = ranges.first, let last = ranges.last,
              ranges.allSatisfy({ PhoneVideoSampleTiming.valid($0.start) && PhoneVideoSampleTiming.valid($0.duration) && CMTimeGetSeconds($0.duration) > 0 })
        else { throw VideoMotionError.invalid("verify native actual-media target ranges") }
        return CMTimeRange(start: first.start, end: CMTimeRangeGetEnd(last))
    }
    private static func sampleDetails(_ sample: CMSampleBuffer) -> String {
        let empty = CMGetAttachment(sample, key: kCMSampleBufferAttachmentKey_EmptyMedia, attachmentModeOut: nil) as? Bool
        return "pts=\(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample))) outPTS=\(CMTimeGetSeconds(CMSampleBufferGetOutputPresentationTimeStamp(sample))) dur=\(CMTimeGetSeconds(CMSampleBufferGetDuration(sample))) outDur=\(CMTimeGetSeconds(CMSampleBufferGetOutputDuration(sample))) n=\(CMSampleBufferGetNumSamples(sample)) empty=\(String(describing: empty)) image=\(CMSampleBufferGetImageBuffer(sample) != nil)"
    }

    /// Recovery never recreates a namespace or starts a writer. The nonblocking
    /// exclusive lease must survive every native await, including publication.
    static func recover(base: URL, binding: VideoMotionBinding,
                        permission: VideoReviewPermission) async throws -> VideoMotionMediaManifest {
        let recovery = try Recovery(base: base, binding: binding, current: permission.current())
        defer { recovery.perform { $0.close() } }
        let session = try recovery.perform { try $0.readRetained(binding, current: permission.current()) }
        let manifest = try recovery.perform {
            try $0.readMedia(binding, current: permission.current()) { _ = try permission.current() }
        }
        guard session.retention == .reserved else { return manifest }
        // A finalization may already bind the exact bytes even though the
        // process died before its retention revision. Never invalidate that fact.
        var finalized = false
        for case let .control(command, _, _) in session.evidence?.facts ?? [] where command.sender == .phone {
            guard case let .finalized(fact) = command.message else { continue }
            guard manifest.state != .recording, try fact.manifestDigest == manifest.digest else {
                throw VideoMotionError.integrity
            }
            finalized = true
        }
        let retained: VideoMotionMediaManifest
        if manifest.state == .complete || finalized {
            retained = manifest
        } else {
            retained = try await recoverMedia(manifest, binding: binding, recovery: recovery, permission: permission)
        }
        let reason = retained.state == .complete
            ? "Interrupted before session completion was confirmed."
            : "Interrupted before session completion was confirmed. Active tail unknown."
        let interrupted = try session.next(retention: .partial, interruptionReason: reason)
        try recovery.perform {
            try $0.publishRetained(interrupted, expectedDigest: session.digest,
                                   current: permission.current(), withPublication: permission.authorize)
        }
        _ = try permission.current()
        return retained
    }

    private static func recoverMedia(_ manifest: VideoMotionMediaManifest, binding: VideoMotionBinding,
                                     recovery: Recovery, permission: VideoReviewPermission) async throws -> VideoMotionMediaManifest {
        func checkAccess() throws { _ = try permission.current() }
        try checkAccess()
        let candidates = try recovery.perform { try $0.mediaRecoveryCandidates(binding) }
        var segments = manifest.segments
        for candidate in candidates where !segments.contains(where: { $0.sequence == candidate.sequence }) {
            let identity: VideoMotionMediaFile, facts: PlayableFacts
            try checkAccess()
            do {
                identity = try recovery.perform {
                    try $0.inspectMediaFile(binding, sequence: candidate.sequence, checkAccess: checkAccess)
                }
                try checkAccess()
                facts = try await verify(candidate.url, receipt: candidate.receipt)
            } catch {
                // A truncated or unreadable candidate remains in the inventory.
                // Never turn cancellation or authority loss into a media gap.
                try checkAccess()
                continue
            }
            try checkAccess()
            let file = try recovery.perform {
                try $0.sealMediaFile(binding, sequence: candidate.sequence, verifiedIdentity: identity,
                                     checkAccess: checkAccess, withPublication: permission.authorize)
            }
            segments.append(try facts.segment(receipt: candidate.receipt, file: file))
        }
        segments.sort { $0.sequence < $1.sequence }
        let inventory = try recovery.perform { try $0.mediaRecoveryInventory(binding, current: permission.current()) }
        var unknown = Set(inventory.names).subtracting(segments.map(\.fileName))
        var gaps = manifest.gaps
        if let empty = inventory.emptyTail, gaps.count < 128 || gaps.contains(empty.gap) {
            if !gaps.contains(empty.gap) { gaps.append(empty.gap) }
            unknown.remove(empty.name)
        } else if manifest.state == .recording, gaps.count < 128 {
            gaps.append(try .init(reason: "Recovered interrupted media, unknown active tail"))
        }
        // An earlier recovery may have published media before losing access
        // to the session. Preserve that exact revision on the next open.
        if manifest.state == .partial, manifest.segments == segments, manifest.gaps == gaps,
           Set(manifest.unverifiedFileNames) == unknown { return manifest }
        let next = try manifest.next(state: .partial, segments: segments, gaps: gaps, unverified: unknown.sorted())
        try checkAccess()
        try recovery.perform {
            try $0.publishMedia(next, binding: binding, expectedDigest: manifest.digest,
                                checkAccess: checkAccess, withPublication: permission.authorize)
        }
        return next
    }
    private final class Recovery: @unchecked Sendable {
        private let store: VideoMotionStore
        private let queue = DispatchQueue(label: "PadelStrokeLab.video-recovery", qos: .utility)
        init(base: URL, binding: VideoMotionBinding, current: OwnerChannelSnapshot) throws {
            store = try VideoMotionStore.openRetainedReader(base: base, binding: binding, current: current)
        }
        func perform<T>(_ work: (VideoMotionStore) throws -> T) rethrows -> T { try queue.sync { try work(store) } }
    }
}
