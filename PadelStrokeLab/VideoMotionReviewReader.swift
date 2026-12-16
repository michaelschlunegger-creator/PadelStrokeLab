import CryptoKit
import Foundation
import PadelCore

nonisolated struct VideoReviewPermission: Sendable {
    let current: @Sendable () throws -> OwnerChannelSnapshot
    let authorize: @Sendable (_ operation: () throws -> Void) throws -> Void
}

/// A bounded projection of the device-motion channel. Only derived magnitudes
/// remain in memory. Original samples and timestamps on disk are untouched.
nonisolated struct VideoMotionChart: Sendable {
    struct Point: Identifiable, Sendable {
        let id: Int
        let timestamp: Double
        let acceleration: Double   // user acceleration magnitude in g
        let rotation: Double       // angular speed in degrees per second
        let segment: Int
    }
    struct Summary: Sendable {
        let count: Int
        let meanAcceleration: Double, peakAcceleration: Double
        let meanRotation: Double, peakRotation: Double
    }
    static let maximumSamples = 65_536
    private let exact: [Point]
    let points: [Point]
    let bounds: ClosedRange<Double>?

    struct Measurement: Sendable {
        let timestamp: Double, acceleration: Double, rotation: Double
        let interval: Int
    }

    init(_ measurements: [Measurement]) {
        guard let first = measurements.first, let last = measurements.last else {
            exact = []; points = []; bounds = nil
            return
        }
        bounds = first.timestamp...last.timestamp
        // A drawing rule, not a measured Watch rate or alignment tolerance.
        // Break at pauses, absent packets relative to observed cadence and
        // spans above 50 ms even if too few samples establish a useful cadence.
        var intervals: [Double] = []
        for (a, b) in zip(measurements, measurements.dropFirst()) where a.interval == b.interval {
            intervals.append(b.timestamp - a.timestamp)
        }
        intervals.sort()
        let limit = intervals.isEmpty ? 0 : min(0.05, 1.5 * intervals[(intervals.count - 1) / 2])
        var samples: [Point] = [], segment = 0
        for (index, sample) in measurements.enumerated() {
            if index > 0 {
                let previous = measurements[index - 1]
                if sample.interval != previous.interval || sample.timestamp - previous.timestamp > limit {
                    segment += 1
                }
            }
            samples.append(.init(id: index, timestamp: sample.timestamp, acceleration: sample.acceleration,
                                 rotation: sample.rotation, segment: segment))
        }
        exact = samples
        if samples.count <= 1_024 { points = samples; return }
        // Preserve both extrema per measurement and both ends of every
        // bucket. Even if a bucket spans gaps, distinct series stay distinct.
        var result: [Point] = []
        let width = (samples.count + 169) / 170
        for index in stride(from: 0, to: samples.count, by: width) {
            let end = min(index + width, samples.count)
            var lowA = index, highA = index, lowR = index, highR = index
            for i in index..<end {
                if samples[i].acceleration < samples[lowA].acceleration { lowA = i }
                if samples[i].acceleration > samples[highA].acceleration { highA = i }
                if samples[i].rotation < samples[lowR].rotation { lowR = i }
                if samples[i].rotation > samples[highR].rotation { highR = i }
            }
            for i in Set([index, lowA, highA, lowR, highR, end - 1]).sorted() { result.append(samples[i]) }
        }
        points = result
    }

    private func lowerBound(_ timestamp: Double) -> Int {
        var lo = 0, hi = exact.count
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if exact[mid].timestamp < timestamp { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    func covers(_ interval: ClosedRange<Double>) -> Bool {
        guard let bounds, bounds.contains(interval.lowerBound), bounds.contains(interval.upperBound) else { return false }
        let start = lowerBound(interval.lowerBound), end = lowerBound(interval.upperBound)
        let before = exact[start].timestamp == interval.lowerBound ? start : start - 1
        return exact[before].segment == exact[end].segment
    }

    func summary(in interval: ClosedRange<Double>) -> Summary? {
        guard covers(interval) else { return nil }
        // Never average the decimated display samples. Use a numerically
        // stable online mean for the selected raw timestamps only.
        var count = 0, meanA = 0.0, meanR = 0.0, peakA = 0.0, peakR = 0.0
        for sample in exact[lowerBound(interval.lowerBound)...] {
            if sample.timestamp > interval.upperBound { break }
            count += 1
            meanA += (sample.acceleration - meanA) / Double(count)
            meanR += (sample.rotation - meanR) / Double(count)
            peakA = max(peakA, sample.acceleration)
            peakR = max(peakR, sample.rotation)
        }
        guard count > 0 else { return nil }
        return .init(count: count, meanAcceleration: meanA, peakAcceleration: peakA,
                     meanRotation: meanR, peakRotation: peakR)
    }
}

nonisolated struct VideoMotionReviewContent: Sendable {
    let session: VideoMotionSession
    let media: VideoMotionMediaManifest
    let replay: VideoMotionReplay
    let chart: VideoMotionChart

    func match(at seconds: Double) -> VideoMotionMatch? {
        guard let match = replay.match(at: seconds) else { return nil }
        let first = match.startTimestamp - match.uncertaintySeconds
        let last = match.endTimestamp + match.uncertaintySeconds
        guard first.isFinite, last.isFinite, chart.covers(first...last) else { return nil }
        return match
    }
}

nonisolated struct VideoMotionReviewStorage {
    let id: UUID
    let store: VideoMotionStore
    let receipt: OwnerPracticeReceipt
    let domain: UUID?
    let files: [VideoMotionStore.PlaybackFile]
    var content: VideoMotionReviewContent
}

nonisolated enum VideoMotionReviewChange: Sendable {
    case mark(Double, VideoMotionAnnotation?, VideoMotionStroke, VideoMotionContact, VideoMotionLabelEvidence)
    case alignment(Double, String)
}

extension RecordingLibraryRepository {
    private func reviewSource(_ binding: VideoMotionBinding, receipt: OwnerPracticeReceipt,
                              permission: VideoReviewPermission) throws -> (OwnerPracticeBundleSnapshot, RecordingMetadata) {
        let current = try permission.current()
        guard let snapshot = try ownerPractice(binding.recordingID), snapshot.receipt == receipt,
              binding.practiceID == receipt.practiceID, Self.matches(snapshot, owner: current.authority),
              let context = snapshot.sets.first(where: { $0.context.recordingID == binding.recordingID })?.context,
              context.practiceID == binding.practiceID, context.captureMode == .videoMotionMixedReferenceV1,
              context.acceptedSetup == binding.preparation.draft,
              context.authorityDigest == SHA256.hash(data: try binding.preparation.authority.encoded())
                .map({ String(format: "%02x", $0) }).joined() else { throw VideoMotionError.integrity }
        _ = try permission.current()
        return (snapshot, context.metadata)
    }

    func beginReview(id: UUID, recordingID: UUID, receipt: OwnerPracticeReceipt,
                     permission: VideoReviewPermission) throws -> (VideoMotionReviewContent, [VideoMotionStore.PlaybackFile]) {
        guard reviewStorage == nil, copyStorage == nil,
              let binding = try VideoMotionStore.retainedBinding(base: base, recordingID: recordingID,
                                                                  current: permission.current()),
              binding.recordingID == recordingID else { throw VideoMotionError.integrity }
        let (snapshot, metadata) = try reviewSource(binding, receipt: receipt, permission: permission)
        let store = try VideoMotionStore.openRetainedReader(base: base, binding: binding, current: permission.current())
        do {
            let session = try store.readRetained(binding, current: permission.current())
            guard session.retention != .reserved else { throw VideoMotionError.busy }
            let (media, files) = try store.playbackMedia(binding, current: permission.current()) {
                _ = try permission.current()
            }
            let report = try verifiedRaw(snapshot: snapshot, metadata: metadata, session: session, media: media)
            let chart = try wristChart(snapshot: snapshot, metadata: metadata, report: report, permission: permission)
            let domain = chart.bounds == nil ? nil : metadata.clock.domainID
            let replay = try VideoMotionReplay(session: session, media: media, rawClockDomainID: domain)
            let content = VideoMotionReviewContent(session: session, media: media, replay: replay, chart: chart)
            _ = try permission.current()
            reviewStorage = .init(id: id, store: store, receipt: receipt, domain: domain, files: files, content: content)
            return (content, files)
        } catch { store.close(); throw error }
    }

    /// motionReady names an earlier, still-growing Watch manifest. Only
    /// finalized controls bind terminal bytes. Either control may be missing
    /// after link loss, but every retained claim must agree with its sender.
    private func verifiedRaw(snapshot: OwnerPracticeBundleSnapshot, metadata: RecordingMetadata,
                             session: VideoMotionSession, media: VideoMotionMediaManifest) throws -> RecordingRecoveryReport {
        let report = try RecordingStore.inspect(root: snapshot.rawRoot, recordingID: metadata.recordingID)
        guard report.metadata == metadata, report.status != .corrupt, report.status != .limited else {
            throw VideoMotionError.integrity
        }
        let mediaDigest = try media.digest
        for fact in session.evidence?.facts ?? [] {
            guard case let .control(command, _, _) = fact, case let .finalized(final) = command.message else { continue }
            switch command.sender {
            case .watch:
                guard report.finalization != nil, report.verifiedManifestDigest == final.manifestDigest else {
                    throw VideoMotionError.integrity
                }
            case .phone:
                guard final.manifestDigest == mediaDigest else { throw VideoMotionError.integrity }
            }
        }
        return report
    }

    private func wristChart(snapshot: OwnerPracticeBundleSnapshot, metadata: RecordingMetadata,
                            report: RecordingRecoveryReport, permission: VideoReviewPermission) throws -> VideoMotionChart {
        let id = metadata.recordingID
        let notes = try SessionAnnotationsStore(root: snapshot.notesRoot)
        let timeline = try notes.loadTimeline(recordingID: id)
        guard timeline?.clockDomainID == metadata.clock.domainID else { return .init([]) }
        let segments = Self.segments(timeline: timeline, report: report)
        let descriptors = report.chunks.filter { $0.stream == .deviceMotion }.sorted { $0.sequence < $1.sequence }
        guard !segments.isEmpty, segments.count <= 256,
              descriptors.reduce(0, { $0 + $1.sampleCount }) <= VideoMotionChart.maximumSamples else { return .init([]) }
        var measurements: [VideoMotionChart.Measurement] = [], cursor = 0
        var previous: Double?
        for (sequence, descriptor) in descriptors.enumerated() {
            _ = try permission.current()
            let bytes = try readChunk(id: id, descriptor: descriptor, rawRoot: snapshot.rawRoot)
            let chunk = try RecordingChunkCodec.decode(bytes)
            guard chunk.recordingID == id, chunk.clockDomainID == metadata.clock.domainID,
                  chunk.stream == .deviceMotion, chunk.sequence == sequence, descriptor.sequence == sequence,
                  chunk.samples.count == descriptor.sampleCount else { throw VideoMotionError.integrity }
            for (index, sample) in chunk.samples.enumerated() {
                if index.isMultiple(of: 256) { _ = try permission.current() }
                guard previous.map({ $0 < sample.timestamp }) ?? true, sample.timestamp.isFinite,
                      sample.values.count == RecordingStream.deviceMotion.componentCount,
                      sample.values.allSatisfy(\.isFinite) else { throw VideoMotionError.integrity }
                previous = sample.timestamp
                while cursor < segments.count && segments[cursor].end < sample.timestamp { cursor += 1 }
                guard cursor < segments.count && segments[cursor].start <= sample.timestamp else { continue }
                let values = sample.values
                let acceleration = hypot(hypot(values[6], values[7]), values[8])
                let speed = hypot(hypot(values[0], values[1]), values[2])
                guard acceleration.isFinite, let rotation = MotionStatisticMetric.rotationRate.displayValue(speed) else {
                    return .init([])
                }
                measurements.append(.init(timestamp: sample.timestamp, acceleration: acceleration,
                                          rotation: rotation, interval: cursor))
            }
        }
        _ = try permission.current()
        return .init(measurements)
    }

    func changeReview(id: UUID, expectedRevision: Int, change: VideoMotionReviewChange,
                      permission: VideoReviewPermission) throws -> VideoMotionReviewContent {
        guard let held = reviewStorage, held.id == id, held.content.session.revision == expectedRevision else {
            throw VideoMotionError.conflict
        }
        let original = held.content, session = original.session
        let (snapshot, metadata) = try reviewSource(session.binding, receipt: held.receipt, permission: permission)
        _ = try verifiedRaw(snapshot: snapshot, metadata: metadata, session: session, media: original.media)
        for file in held.files { _ = try file.checkedURL() }
        let now = Date().timeIntervalSince1970
        let updated: VideoMotionSession
        switch change {
        case let .mark(seconds, existing, stroke, contact, evidence):
            guard original.replay.segment(at: seconds) != nil,
                  !original.replay.gaps.contains(where: { $0.contains(seconds) }),
                  existing.map({ session.latestAnnotations.contains($0) }) ?? true else { throw VideoMotionError.conflict }
            let annotation = try VideoMotionAnnotation(binding: session.binding, attemptID: existing?.attemptID ?? UUID(),
                revision: (existing?.revision ?? 0) + 1, previousDigest: existing?.digest, stroke: stroke,
                contact: contact, evidence: evidence, changedAtUnixSeconds: now, note: existing?.note,
                videoRange: .init(mediaID: original.replay.mediaID, startSeconds: seconds, endSeconds: seconds),
                motionMatch: original.match(at: seconds))
            updated = try session.next(annotations: session.annotations + [annotation])
        case let .alignment(seconds, reason):
            updated = try original.replay.adjustedSession(correctionSeconds: seconds,
                                                         changedAtUnixSeconds: now, reason: reason)
        }
        let replay = try VideoMotionReplay(session: updated, media: original.media, rawClockDomainID: held.domain)
        try held.store.publishRetained(updated, expectedDigest: session.digest,
                                       current: permission.current(), withPublication: permission.authorize)
        _ = try permission.current()
        let result = VideoMotionReviewContent(session: updated, media: original.media, replay: replay, chart: original.chart)
        reviewStorage?.content = result
        return result
    }

    func endReview(id: UUID) {
        guard reviewStorage?.id == id else { return }
        reviewStorage?.store.close()
        reviewStorage = nil
    }
}
