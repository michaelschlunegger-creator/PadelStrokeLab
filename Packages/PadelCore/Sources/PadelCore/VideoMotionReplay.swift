import Foundation

/// An absolute adjustment in raw Watch seconds. The original estimate stays
/// reproducible from the identified clock mapping and native receipts.
public struct VideoMotionAlignmentRevision: Codable, Equatable, Sendable {
    public let id: UUID, mappingID: UUID, mediaID: UUID, clockDomainID: UUID
    public let author: RecordingLabelAuthor
    public let correctionSeconds: Double, changedAtUnixSeconds: Double
    public let reason: String
    let bindingDigest: String

    static func validate(_ history: [Self], evidence: VideoMotionEvidence, bindingDigest: String) throws {
        guard let facts = ReplayClocks(evidence) else { throw VideoMotionError.integrity }
        var ids = Set(evidence.facts.compactMap { fact -> UUID? in
            if case .clockMapping(let mapping) = fact { return mapping.id }
            return nil
        })
        for entry in history {
            guard ids.insert(entry.id).inserted, entry.bindingDigest == bindingDigest,
                  entry.mappingID == facts.mapping.id, entry.mediaID == facts.phone.writerGeneration,
                  entry.clockDomainID == facts.motion.clockDomainID, entry.author == .ownerSelf,
                  entry.changedAtUnixSeconds.isFinite, entry.changedAtUnixSeconds >= 0,
                  entry.correctionSeconds.isFinite,
                  abs(entry.correctionSeconds) <= VideoMotionProtocol.phoneCaptureLimitSeconds,
                  VideoMotionValidation.text(entry.reason, maximum: 512),
                  !entry.reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw VideoMotionError.invalid("alignment revision")
            }
        }
    }
}

/// Only retained, validated phone observations establish a replay clock.
/// A remote acknowledgment is never a local source measurement.
private struct ReplayClocks: Sendable {
    let phone: VideoMotionPhoneStart, motion: VideoMotionMotionReady
    let mapping: VideoMotionClockMapping
    private(set) var phoneOffset: ClosedRange<Double>
    let watchOffset: ClosedRange<Double>
    private(set) var captureOffset: ClosedRange<Double>?

    init?(_ evidence: VideoMotionEvidence) {
        var started = false, phone: VideoMotionPhoneStart?, motion: VideoMotionMotionReady?
        var mapping: VideoMotionClockMapping?, bridges: [VideoMotionClockBridge] = []
        var exchanges: [VideoMotionClockExchange] = []
        for fact in evidence.facts {
            switch fact {
            case .control(let control, let receipt, .phone):
                switch control.message {
                case .start:
                    guard !started, receipt.phase == .starting else { return nil }
                    started = true
                case .phoneStarted(let value):
                    guard started, receipt.phase == .starting || receipt.phase == .capturing else { return nil }
                    phone = value
                    if let bridge = value.clockBridge { bridges.append(bridge) }
                case .motionReady(let value):
                    guard phone != nil, receipt.phase == .capturing else { return nil }
                    motion = value
                    if let bridge = value.clockBridge { bridges.append(bridge) }
                default: break
                }
            case .clockMapping(let value): mapping = value
            case .clockExchange(let value): exchanges.append(value)
            case .clockBridge(let value): bridges.append(value)
            default: break
            }
        }
        func offset(_ device: VideoMotionDevice, _ domain: UUID) -> ClosedRange<Double>? {
            let values = bridges.filter { $0.device == device && $0.sourceClockDomainID == domain }
            guard let lower = values.map(\.offsetRange.lowerBound).max(),
                  let upper = values.map(\.offsetRange.upperBound).min(), lower <= upper else { return nil }
            return lower...upper
        }
        guard let phone, let motion, let mapping, mapping.exchanges == exchanges,
              mapping.driftPPMRange != nil,
              let phoneOffset = offset(.phone, phone.clockDomainID),
              let watchOffset = offset(.watch, motion.clockDomainID),
              VideoMotionEvidence.supports(phoneStart: phone, motionReady: motion,
                                           mapping: mapping, bridges: bridges) else { return nil }
        self.phone = phone; self.motion = motion; self.mapping = mapping
        self.phoneOffset = phoneOffset; self.watchOffset = watchOffset
    }

    mutating func bindMedia(_ segments: [VideoMotionMediaSegment], generation: UUID, domain: UUID?) -> Bool {
        guard let first = segments.first, first.sequence == 0,
              phone.writerGeneration == generation, motion.clockDomainID == domain,
              first.sourceVideoStart == phone.firstVideoPTS, first.sourceAudioStart == phone.firstAudioPTS,
              let firstHost = first.receipt.video?.first.hostTime,
              firstHost.seconds == phone.firstHostTime else { return false }
        var previous: Double?
        var runtime = phoneOffset, capture: ClosedRange<Double>?
        for segment in segments {
            guard let video = segment.receipt.video, let audio = segment.receipt.audio,
                  (video.last.pts.seconds == video.first.pts.seconds
                   ? video.last.hostTime.seconds == video.first.hostTime.seconds
                   : video.last.hostTime.seconds > video.first.hostTime.seconds),
                  previous.map({ $0 < video.first.hostTime.seconds }) ?? true else { return false }
            for sample in [video.first, video.last, audio.first, audio.last] {
                // Callback brackets relate host to uptime only. Require a
                // single common offset across all brackets, not merely
                // pairwise overlap with the first, wider observation.
                let lower = max(runtime.lowerBound, (sample.uptimeLower.nextDown - sample.hostUpper.nextUp).nextDown)
                let upper = min(runtime.upperBound, (sample.uptimeUpper.nextUp - sample.hostLower.nextDown).nextUp)
                guard sample.clockEpoch == phone.clockDomainID, sample.hostTime.epoch == firstHost.epoch,
                      sample.pts.epoch == phone.firstVideoPTS.epoch,
                      lower <= upper else { return false }
                runtime = lower...upper

                // Separately check the measured CMSyncConvertTime pairs.
                // With no retained native rate model, support only a common
                // PTS-to-host offset consistent with the conversion precision
                // of every audio and video endpoint, including across cuts.
                let host = sample.hostTime.seconds, source = sample.pts.seconds
                let tick = (1 / Double(sample.hostTime.timescale)).nextUp
                let minimum = ((host.nextDown - source.nextUp).nextDown - tick).nextDown
                let maximum = ((host.nextUp - source.nextDown).nextUp + tick).nextUp
                let start = max(capture?.lowerBound ?? minimum, minimum)
                let end = min(capture?.upperBound ?? maximum, maximum)
                guard start <= end else { return false }
                capture = start...end
            }
            previous = video.last.hostTime.seconds
        }
        guard let capture else { return false }
        phoneOffset = runtime
        captureOffset = capture
        return true
    }
}

/// Global seconds begin at the first verified video frame. A movie's local
/// player time may have a leading empty edit. Never concatenate away a gap.
/// Callers still check the actual selected raw sample coverage and owner access.
public struct VideoMotionReplay: Sendable {
    public struct Segment: Equatable, Sendable {
        public let sequence: Int
        public let startSeconds: Double, durationSeconds: Double, playerStartSeconds: Double
        public var endSeconds: Double { startSeconds + durationSeconds }
        fileprivate let track: VideoMotionMediaTrackReceipt
    }
    public let segments: [Segment]
    public let durationSeconds: Double
    public let gaps: [ClosedRange<Double>]
    public let hasUnlocatedGaps: Bool
    public let mediaID: UUID
    public var mappingID: UUID? { clocks?.mapping.id }
    public var correctionSeconds: Double { session.alignmentHistory.last?.correctionSeconds ?? 0 }
    private let session: VideoMotionSession
    private let clocks: ReplayClocks?

    public init(session: VideoMotionSession, media: VideoMotionMediaManifest, rawClockDomainID: UUID?) throws {
        try session.validate()
        try media.validate()
        guard try session.binding.digest == media.bindingDigest, media.state != .recording,
              session.retention != .reserved, let first = media.segments.first else {
            throw VideoMotionError.integrity
        }
        let origin = first.sourceVideoStart
        var timeline: [Segment] = [], holes: [ClosedRange<Double>] = []
        for (index, segment) in media.segments.enumerated() {
            let start = segment.sourceVideoStart.seconds - origin.seconds
            let expected = segment.sourceVideoStart.seconds - segment.receipt.sourceStart.seconds
            let trackEnd = segment.playerVideoTrackStart.seconds + segment.playerVideoTrackDuration.seconds
            // The native writer verifies first and last decoded video PTS
            // against source time to strictly less than one millisecond.
            guard let track = segment.receipt.video, !media.unverifiedFileNames.contains(segment.fileName),
                  track.first.pts.epoch == origin.epoch, start >= 0,
                  start <= media.configuration.maximumDuration,
                  segment.playerVideoStart.epoch == segment.playerVideoTrackStart.epoch,
                  abs(segment.playerVideoStart.seconds - expected) < 0.001,
                  segment.playerVideoStart.seconds >= segment.playerVideoTrackStart.seconds - 0.001,
                  segment.playerVideoStart.seconds + segment.playerVideoDuration.seconds <= trackEnd + 0.001,
                  track.last.pts.seconds - track.first.pts.seconds < segment.playerVideoDuration.seconds + 0.001 else {
                throw VideoMotionError.invalid("video replay timeline")
            }
            var duration = segment.playerVideoDuration.seconds
            if index + 1 < media.segments.count {
                let next = media.segments[index + 1].sourceVideoStart.seconds
                guard next > track.last.pts.seconds else { throw VideoMotionError.invalid("overlapping video samples") }
                // A final packet duration may extend into the next decoded frame.
                duration = min(duration, next - track.first.pts.seconds)
            }
            if let end = timeline.last?.endSeconds, end < start {
                holes.append(end...start.nextDown)
            }
            timeline.append(Segment(sequence: segment.sequence, startSeconds: start, durationSeconds: duration,
                playerStartSeconds: segment.playerVideoStart.seconds, track: track))
        }
        guard let duration = timeline.last?.endSeconds, duration > 0,
              duration <= VideoMotionProtocol.phoneCaptureLimitSeconds + 1 else { throw VideoMotionError.integrity }
        var unlocated = false
        for gap in media.gaps {
            guard let first = gap.first, let last = gap.last, first.epoch == origin.epoch,
                  last.epoch == origin.epoch else { unlocated = true; continue }
            let lower = max(0, first.seconds - origin.seconds)
            let upper = min(duration, last.seconds - origin.seconds)
            if first.seconds == last.seconds {
                // Native drops can record only the next buffer. The absent
                // span is then unknown within that segment, not a zero-width gap.
                for segment in timeline where lower < segment.endSeconds && upper >= segment.startSeconds {
                    holes.append(segment.startSeconds...segment.endSeconds.nextDown)
                }
            } else if lower <= upper { holes.append(lower...upper) }
        }
        self.session = session; mediaID = media.generation
        durationSeconds = duration; segments = timeline
        gaps = holes.sorted { $0.lowerBound < $1.lowerBound }; hasUnlocatedGaps = unlocated
        if !unlocated, let evidence = session.evidence, var checked = ReplayClocks(evidence),
           checked.bindMedia(media.segments, generation: media.generation, domain: rawClockDomainID) {
            clocks = checked
        } else { clocks = nil }
    }

    /// Locate playable video independently of whether a motion link exists.
    public func segment(at seconds: Double) -> Segment? {
        guard seconds.isFinite, seconds >= 0, seconds < durationSeconds else { return nil }
        return segments.last { seconds >= $0.startSeconds && seconds < $0.endSeconds }
    }

    public func match(at seconds: Double) -> VideoMotionMatch? {
        guard let clocks, let capture = clocks.captureOffset, let segment = segment(at: seconds),
              !gaps.contains(where: { $0.contains(seconds) }) else { return nil }
        let first = segment.track.first, last = segment.track.last
        let elapsed = seconds - segment.startSeconds
        let span = last.pts.seconds - first.pts.seconds
        // The last packet's presentation duration is playable; its tail
        // contains no later source-to-host observation to interpolate to.
        guard elapsed >= 0, elapsed <= span else { return nil }
        // Propagate both the writer's <1 ms decoded-PTS tolerance and the
        // measured conversion interval. Never fit a rate to two endpoints.
        let source = first.pts.seconds + elapsed
        let hostLower = ((source.nextDown - 0.001).nextDown + capture.lowerBound).nextDown
        let hostUpper = ((source.nextUp + 0.001).nextUp + capture.upperBound).nextUp
        let lower = (hostLower + clocks.phoneOffset.lowerBound).nextDown
        let upper = (hostUpper + clocks.phoneOffset.upperBound).nextUp
        guard let earliest = try? clocks.mapping.estimateWatch(atPhone: lower),
              let latest = try? clocks.mapping.estimateWatch(atPhone: upper) else { return nil }
        let minimum = (earliest.timestamp - earliest.uncertaintySeconds - clocks.watchOffset.upperBound).nextDown
        let maximum = (latest.timestamp + latest.uncertaintySeconds - clocks.watchOffset.lowerBound).nextUp
        guard minimum >= 0, maximum >= minimum, minimum + correctionSeconds >= 0 else { return nil }
        let uncertainty = (maximum - minimum) / 2
        // If the uncertainty band can reach a known hole, keep the
        // timelines separate. Use the slowest supported Watch clock when
        // expressing the band back in video seconds.
        if !gaps.isEmpty {
            guard let rates = clocks.mapping.driftPPMRange else { return nil }
            let slowest = (1 + rates.lowerBound / 1_000_000).nextDown
            guard slowest > 0 else { return nil }
            let margin = (uncertainty / slowest).nextUp
            let window = (seconds - margin).nextDown...(seconds + margin).nextUp
            guard !gaps.contains(where: { $0.overlaps(window) }) else { return nil }
        }
        let timestamp = minimum + uncertainty + correctionSeconds
        let revision = session.alignmentHistory.last?.id ?? clocks.mapping.id
        return try? VideoMotionMatch(clockDomainID: clocks.motion.clockDomainID, startTimestamp: timestamp,
            endTimestamp: timestamp, mappingRevisionID: revision, uncertaintySeconds: uncertainty)
    }

    public func adjustedSession(correctionSeconds: Double, changedAtUnixSeconds: Double,
                                reason: String) throws -> VideoMotionSession {
        guard let clocks else { throw VideoMotionError.invalid("no measured alignment") }
        let revision = try VideoMotionAlignmentRevision(id: UUID(), mappingID: clocks.mapping.id, mediaID: mediaID,
            clockDomainID: clocks.motion.clockDomainID, author: .ownerSelf, correctionSeconds: correctionSeconds,
            changedAtUnixSeconds: changedAtUnixSeconds, reason: reason, bindingDigest: session.binding.digest)
        return try session.appendingAlignment(revision)
    }
}
