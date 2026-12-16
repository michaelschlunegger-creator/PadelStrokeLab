@preconcurrency import AVFoundation
import Observation
import PadelCore
import SwiftUI
import UIKit

/// One open review owns one player. No detached work or native callback
/// may attach another item after the library has withdrawn the lease.
@MainActor @Observable final class VideoMotionReviewPlayback: VideoMotionReviewPlayer {
    let player = AVPlayer()
    private(set) var seconds = 0.0
    private(set) var ready = false
    private(set) var playing = false
    private(set) var seeking = false
    // The player's continuous clock drives transport. Only a decoded picture's
    // display timestamp can drive a label or an estimated wrist cursor.
    private(set) var frameSeconds: Double?
    var hasFrame: Bool { frameSeconds != nil }
    @ObservationIgnored private var output: AVPlayerItemVideoOutput?
    @ObservationIgnored private var sampledAt: CMTime?
    @ObservationIgnored private var pendingStep: (from: Double, direction: Int)?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var atEnd = false
    private(set) var issue: String?
    private var stopped = false
    private var duration = 0.0
    private var leadingAudio = 0.0
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var monitor: Task<Void, Never>?
    @ObservationIgnored private var seekingTask: Task<Void, Never>?
    @ObservationIgnored private var source: AVURLAsset?
    @ObservationIgnored private var replay: VideoMotionReplay?

    /// Preserve the playable source range and any gap on the shared clock.
    /// Adjacent encoded packets can overlap across the native common cut.
    static func clip(sourceStart: Double, duration: Double, destinationStart: Double,
                     previousEnd: Double) -> (sourceStart: Double, duration: Double, start: Double)? {
        guard [sourceStart, duration, destinationStart, previousEnd].allSatisfy(\.isFinite),
              sourceStart >= 0, previousEnd >= 0 else { return nil }
        let skip = max(0, previousEnd - destinationStart)
        guard skip < duration else { return nil }
        return (sourceStart + skip, duration - skip, max(destinationStart, previousEnd))
    }

    func prepare(_ content: VideoMotionReviewContent, urls: [Int: URL]) {
        guard !stopped, loadTask == nil else { return }
        let timeline = content.replay, media = content.media
        replay = timeline
        duration = timeline.durationSeconds
        player.allowsExternalPlayback = false
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        player.isMuted = false
        loadTask = Task { [weak self] in
            guard let self, !stopped else { return }
            do {
                let composition = try await compose(timeline, media: media, urls: urls)
                try checkOpen()
                let item = AVPlayerItem(asset: composition)
                let video = AVPlayerItemVideoOutput(outputSettings: nil)
                video.suppressesPlayerRendering = false
                item.add(video)
                output = video
                player.replaceCurrentItem(with: item)
                let deadline = ContinuousClock.now.advanced(by: .seconds(15))
                while item.status == .unknown && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(40))
                    try checkOpen()
                }
                guard item.status == .readyToPlay, player.currentItem === item else { throw VideoMotionError.integrity }
                ready = true
                updateTime()
                monitor = Task { [weak self] in
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
                        guard let self, !self.stopped else { return }
                        self.updateTime()
                    }
                }
            } catch {
                if !stopped { fail() }
            }
        }
    }

    private func checkOpen() throws {
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
    }

    private func compose(_ timeline: VideoMotionReplay, media: VideoMotionMediaManifest,
                         urls: [Int: URL]) async throws -> AVMutableComposition {
        let result = AVMutableComposition()
        guard let video = result.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audio = result.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid),
              let first = media.segments.first else { throw VideoMotionError.integrity }
        // Preserve audio before the first picture. The visible timebase still
        // starts at the first decoded frame, as do all saved label ranges.
        leadingAudio = max(0, first.playerVideoStart.seconds - first.playerAudioStart.seconds)
        var videoEnd = 0.0, audioEnd = 0.0
        for (slot, part) in zip(timeline.segments, media.segments) {
            try checkOpen()
            guard let url = urls[slot.sequence], url.isFileURL, slot.sequence == part.sequence,
                  url.lastPathComponent == part.fileName else { throw VideoMotionError.integrity }
            let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            source = asset
            let pictures = try await asset.loadTracks(withMediaType: .video)
            try checkOpen()
            let sound = try await asset.loadTracks(withMediaType: .audio)
            try checkOpen()
            guard pictures.count == 1, sound.count == 1, let picture = pictures.first,
                  let original = sound.first else { throw VideoMotionError.integrity }
            let transform = try await picture.load(.preferredTransform)
            try checkOpen()
            if slot.sequence == first.sequence { video.preferredTransform = transform }
            guard video.preferredTransform == transform else { throw VideoMotionError.integrity }
            let at = leadingAudio + slot.startSeconds
            videoEnd = try await insert(picture, into: video, local: part.playerVideoStart.seconds,
                length: slot.durationSeconds, at: at, previousEnd: videoEnd)
            audioEnd = try await insert(original, into: audio, local: part.playerAudioStart.seconds,
                length: part.playerAudioDuration.seconds,
                at: at + part.playerAudioStart.seconds - part.playerVideoStart.seconds, previousEnd: audioEnd)
            source = nil
        }
        return result
    }

    private func insert(_ track: AVAssetTrack, into destination: AVMutableCompositionTrack,
                        local: Double, length: Double, at start: Double, previousEnd: Double) async throws -> Double {
        try checkOpen()
        let range = try await track.load(.timeRange)
        try checkOpen()
        guard let clip = Self.clip(sourceStart: local, duration: length,
                                  destinationStart: start, previousEnd: previousEnd),
              range.start.isNumeric, range.end.isNumeric,
              clip.sourceStart >= range.start.seconds - 0.001,
              clip.sourceStart + clip.duration <= range.end.seconds + 0.001 else { throw VideoMotionError.integrity }
        let begin = max(range.start.seconds, clip.sourceStart)
        let end = min(range.end.seconds, clip.sourceStart + clip.duration)
        guard end > begin else { throw VideoMotionError.integrity }
        try destination.insertTimeRange(CMTimeRange(start: time(begin), end: time(end)),
                                        of: track, at: time(clip.start))
        return clip.start + end - begin
    }

    private func time(_ seconds: Double) -> CMTime {
        CMTime(seconds: seconds, preferredTimescale: 600_000_000)
    }

    /// A decoder can return the preceding image at a time between frames.
    /// Neither that image nor the requested clock may bridge a known hole.
    static func canUseFrame(requested: Double, displayed: Double?, segment: Range<Double>,
                            gaps: [ClosedRange<Double>]) -> Bool {
        guard requested.isFinite, let displayed, displayed.isFinite,
              segment.contains(requested), segment.contains(displayed),
              displayed <= requested + 0.000_000_01 else { return false }
        let span = min(displayed, requested)...max(displayed, requested)
        return !gaps.contains { $0.overlaps(span) }
    }

    func canSelect(_ position: Double) -> Bool {
        guard let replay, let segment = replay.segment(at: position) else { return false }
        return Self.canUseFrame(requested: position, displayed: position,
                                segment: segment.startSeconds..<segment.endSeconds, gaps: replay.gaps)
    }

    func canSaveFrame(_ displayed: Double) -> Bool {
        guard ready, !stopped, !seeking, !playing, pendingStep == nil, !atEnd,
              let sampledAt, frameSeconds == displayed, let item = player.currentItem,
              item.status == .readyToPlay, player.timeControlStatus == .paused,
              CMTimeCompare(item.currentTime(), sampledAt) == 0 else { return false }
        return canSelect(displayed)
    }

    /// Historical labels retain their exact stored time. Seek to it and wait
    /// for its picture, independently of the picture previously on screen.
    func frameForEdit(at position: Double) async -> Double? {
        guard ready, !stopped, !seeking, canSelect(position) else { return nil }
        pause()
        if let frameSeconds, frameSeconds == position, canSaveFrame(frameSeconds) { return frameSeconds }
        seek(to: position)
        let ticket = revision
        await seekingTask?.value
        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while !stopped, !Task.isCancelled, ticket == revision, !playing, ContinuousClock.now < deadline {
            if let frameSeconds, canSaveFrame(frameSeconds), abs(seconds - position) < 0.001 {
                return frameSeconds
            }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return nil }
        }
        if !stopped && ticket == revision { issue = "The saved picture could not be verified. Seek and try again." }
        return nil
    }

    private func clearFrame() {
        frameSeconds = nil
        sampledAt = nil
    }

    private func updateTime() {
        guard ready, !seeking, !stopped, let item = player.currentItem else { return }
        guard item.status != .failed, player.status != .failed else { fail(); return }
        let now = item.currentTime()
        guard now.isNumeric else { clearFrame(); return }
        if playing && player.timeControlStatus == .paused { playing = false }
        let position = CMTimeSubtract(now, time(leadingAudio)).seconds
        seconds = atEnd ? duration : min(duration, max(0, position))
        guard !atEnd, let replay, let segment = replay.segment(at: position),
              canSelect(position), let output else { clearFrame(); return }
        if let sampledAt, CMTimeCompare(now, sampledAt) == 0 { return }
        clearFrame()
        // The borrowed image is discarded in this synchronous call. The
        // layer still renders the original item, including its audio.
        let sample = output.pixelBufferAndDisplayTime(forItemTime: now)
        guard sample.pixelBuffer != nil, sample.itemTimeForDisplay.isNumeric else { return }
        let display = CMTimeSubtract(sample.itemTimeForDisplay, time(leadingAudio)).seconds
        guard Self.canUseFrame(requested: position, displayed: display,
                               segment: segment.startSeconds..<segment.endSeconds, gaps: replay.gaps) else { return }
        if let pendingStep {
            guard pendingStep.direction > 0 ? display > pendingStep.from : display < pendingStep.from else { return }
            self.pendingStep = nil
        }
        sampledAt = now
        frameSeconds = display
    }

    func toggle() {
        guard ready, !stopped, !seeking else { return }
        if playing { pause() }
        else if seconds >= duration { seek(to: 0, resume: true) }
        else {
            revision = UUID(); pendingStep = nil
            player.play(); playing = true
        }
    }

    func pause() {
        player.pause()
        playing = false
        updateTime()
    }

    func seek(to target: Double, resume: Bool = false) {
        guard ready, !stopped, !seeking, target.isFinite, (0...duration).contains(target) else { return }
        pause()
        seeking = true; clearFrame()
        revision = UUID(); pendingStep = nil; atEnd = target == duration
        issue = nil
        let destination = time(target + leadingAudio)
        seekingTask = Task { [weak self] in
            guard let self, !stopped, !Task.isCancelled else { return }
            let applied = await player.seek(to: destination, toleranceBefore: .zero, toleranceAfter: .zero)
            guard !stopped, !Task.isCancelled else { return }
            seeking = false
            guard applied else { fail(); return }
            updateTime()
            if resume { player.play(); playing = true }
        }
    }

    func step(_ direction: Int) {
        guard ready, !stopped, !seeking, abs(direction) == 1, let item = player.currentItem else { return }
        pause()
        guard direction < 0 ? item.canStepBackward : item.canStepForward else {
            issue = "Frame stepping is unavailable here. Use the timeline to seek."
            return
        }
        issue = nil
        revision = UUID()
        pendingStep = (frameSeconds ?? seconds, direction)
        atEnd = false
        clearFrame()
        item.step(byCount: direction)
        // step(byCount:) is asynchronous. Only a later decoded frame in the
        // requested direction can enable marking again.
    }

    private func fail() {
        issue = "The original movie couldn’t be played. Close review and reopen this set."
        stop()
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        player.pause()
        monitor?.cancel(); loadTask?.cancel(); seekingTask?.cancel()
        source?.cancelLoading(); source = nil
        player.currentItem?.cancelPendingSeeks()
        if let output { player.currentItem?.remove(output) }
        output = nil
        revision = UUID(); pendingStep = nil; atEnd = false
        player.replaceCurrentItem(with: nil)
        replay = nil; ready = false; playing = false; seeking = false
        clearFrame()
        seconds = 0; duration = 0; leadingAudio = 0
    }

    func waitForRelease() async {
        await loadTask?.value
        await seekingTask?.value
        await monitor?.value
        loadTask = nil; seekingTask = nil; monitor = nil
    }
}

struct ReviewPicture: UIViewRepresentable {
    let player: AVPlayer
    final class Screen: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var picture: AVPlayerLayer? { layer as? AVPlayerLayer }
    }
    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.picture?.videoGravity = .resizeAspect
        view.picture?.player = player
        return view
    }
    func updateUIView(_ view: Screen, context: Context) { view.picture?.player = player }
    static func dismantleUIView(_ view: Screen, coordinator: ()) { view.picture?.player = nil }
}
