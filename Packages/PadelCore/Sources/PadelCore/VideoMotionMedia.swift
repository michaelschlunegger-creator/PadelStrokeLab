import Foundation

public struct VideoMotionMediaConfiguration: Codable, Equatable, Sendable {
    public let width: Int, height: Int, framesPerSecond: Int, videoBitRate: Int, audioBitRate: Int
    public let maximumDuration: Double
    public var segmentDuration: Double { 5 }
    public var reserveBytes: Int64 { Int64(Double(videoBitRate + audioBitRate) / 8 * maximumDuration * 2) + 67_108_864 }
    public init(width: Int = 1_920, height: Int = 1_080, framesPerSecond: Int = 30,
                videoBitRate: Int = 12_000_000, audioBitRate: Int = 128_000, maximumDuration: Double = 132) throws {
        self.width = width; self.height = height; self.framesPerSecond = framesPerSecond
        self.videoBitRate = videoBitRate; self.audioBitRate = audioBitRate; self.maximumDuration = maximumDuration
        try validate()
    }
    func validate() throws {
        guard (16...3_840).contains(width), (16...2_160).contains(height), width % 2 == 0, height % 2 == 0,
              framesPerSecond == 30, (100_000...16_000_000).contains(videoBitRate),
              (32_000...256_000).contains(audioBitRate), maximumDuration.isFinite,
              maximumDuration > 0, maximumDuration <= 132 else { throw VideoMotionError.invalid("media configuration") }
    }
}

/// Original native time evidence. Host clock and uptime are deliberately separate.
public struct VideoMotionMediaSampleTime: Codable, Equatable, Sendable {
    public let pts: VideoMotionMediaTimestamp, hostTime: VideoMotionMediaTimestamp
    public let duration: VideoMotionMediaTimestamp?
    public let clockEpoch: UUID
    public let hostLower: Double, hostUpper: Double, uptimeLower: Double, uptimeUpper: Double
    public init(pts: VideoMotionMediaTimestamp, hostTime: VideoMotionMediaTimestamp, duration: VideoMotionMediaTimestamp?,
                clockEpoch: UUID, hostLower: Double, hostUpper: Double, uptimeLower: Double, uptimeUpper: Double) throws {
        self.pts = pts; self.hostTime = hostTime; self.duration = duration; self.clockEpoch = clockEpoch
        self.hostLower = hostLower; self.hostUpper = hostUpper; self.uptimeLower = uptimeLower; self.uptimeUpper = uptimeUpper
        try validate()
    }
    func validate() throws {
        try pts.validate(); try hostTime.validate(); try duration?.validate()
        guard [hostLower, hostUpper, uptimeLower, uptimeUpper].allSatisfy({ $0.isFinite && $0 >= 0 }),
              hostLower <= hostUpper, uptimeLower <= uptimeUpper else { throw VideoMotionError.invalid("media clock bracket") }
    }
}

public struct VideoMotionMediaTrackReceipt: Codable, Equatable, Sendable {
    public let first: VideoMotionMediaSampleTime, last: VideoMotionMediaSampleTime
    public let sampleBuffers: Int
    public init(first: VideoMotionMediaSampleTime, last: VideoMotionMediaSampleTime, sampleBuffers: Int) throws {
        self.first = first; self.last = last; self.sampleBuffers = sampleBuffers; try validate()
    }
    func validate() throws {
        try first.validate(); try last.validate()
        guard first.clockEpoch == last.clockEpoch, first.pts.epoch == last.pts.epoch,
              first.pts.seconds <= last.pts.seconds, (1...100_000).contains(sampleBuffers) else {
            throw VideoMotionError.invalid("media track receipt")
        }
    }
}

/// Accepted-input receipt is synced BEFORE finalization. It does not prove saved media.
public struct VideoMotionMediaReceipt: Codable, Equatable, Sendable {
    public let sequence: Int
    public let sourceStart: VideoMotionMediaTimestamp
    public let video: VideoMotionMediaTrackReceipt?, audio: VideoMotionMediaTrackReceipt?
    public init(sequence: Int, sourceStart: VideoMotionMediaTimestamp,
                video: VideoMotionMediaTrackReceipt?, audio: VideoMotionMediaTrackReceipt?) throws {
        self.sequence = sequence; self.sourceStart = sourceStart; self.video = video; self.audio = audio; try validate()
    }
    func validate() throws {
        try sourceStart.validate(); try video?.validate(); try audio?.validate()
        guard (0..<28).contains(sequence), video != nil || audio != nil,
              [video, audio].compactMap({ $0 }).allSatisfy({
                  $0.first.pts.epoch == sourceStart.epoch && $0.first.pts.seconds >= sourceStart.seconds &&
                  $0.last.pts.seconds - sourceStart.seconds <= 132
              }), video == nil || audio == nil || video?.first.clockEpoch == audio?.first.clockEpoch
        else { throw VideoMotionError.invalid("media receipt") }
    }
    public func encoded() throws -> Data {
        try validate(); return try OwnerCanonical.encode(self, domain: "PSLMediaReceipt1", limit: 16_384)
    }
    public static func decode(_ data: Data) throws -> Self {
        let value: Self = try OwnerCanonical.decode(data, domain: "PSLMediaReceipt1", limit: 16_384)
        try value.validate(); return value
    }
}

public struct VideoMotionMediaSegment: Codable, Equatable, Sendable {
    public let receipt: VideoMotionMediaReceipt
    public let fileName: String, sha256: String
    public let byteCount: Int
    public let playerVideoStart: VideoMotionMediaTimestamp, playerVideoDuration: VideoMotionMediaTimestamp
    public let playerAudioStart: VideoMotionMediaTimestamp, playerAudioDuration: VideoMotionMediaTimestamp
    /// Track ranges may include a leading empty edit. The Start fields above
    /// anchor the first actual decoded media sample, never the empty interval.
    public let playerVideoTrackStart: VideoMotionMediaTimestamp, playerVideoTrackDuration: VideoMotionMediaTimestamp
    public let playerAudioTrackStart: VideoMotionMediaTimestamp, playerAudioTrackDuration: VideoMotionMediaTimestamp
    public var sequence: Int { receipt.sequence }
    public var sourceVideoStart: VideoMotionMediaTimestamp { receipt.video!.first.pts }
    public var sourceVideoEnd: VideoMotionMediaTimestamp { receipt.video!.last.pts }
    public var sourceAudioStart: VideoMotionMediaTimestamp { receipt.audio!.first.pts }
    public var sourceAudioEnd: VideoMotionMediaTimestamp { receipt.audio!.last.pts }
    public var acceptedVideoSamples: Int { receipt.video!.sampleBuffers }
    public var acceptedAudioSamples: Int { receipt.audio!.sampleBuffers }
    public init(receipt: VideoMotionMediaReceipt, fileName: String, sha256: String, byteCount: Int,
                playerVideoStart: VideoMotionMediaTimestamp, playerVideoDuration: VideoMotionMediaTimestamp,
                playerAudioStart: VideoMotionMediaTimestamp, playerAudioDuration: VideoMotionMediaTimestamp,
                playerVideoTrackStart: VideoMotionMediaTimestamp, playerVideoTrackDuration: VideoMotionMediaTimestamp,
                playerAudioTrackStart: VideoMotionMediaTimestamp, playerAudioTrackDuration: VideoMotionMediaTimestamp) throws {
        self.receipt = receipt; self.fileName = fileName; self.sha256 = sha256; self.byteCount = byteCount
        self.playerVideoStart = playerVideoStart; self.playerVideoDuration = playerVideoDuration
        self.playerAudioStart = playerAudioStart; self.playerAudioDuration = playerAudioDuration
        self.playerVideoTrackStart = playerVideoTrackStart; self.playerVideoTrackDuration = playerVideoTrackDuration
        self.playerAudioTrackStart = playerAudioTrackStart; self.playerAudioTrackDuration = playerAudioTrackDuration; try validate()
    }
    func validate() throws {
        try receipt.validate()
        for time in [playerVideoStart, playerVideoDuration, playerAudioStart, playerAudioDuration,
                     playerVideoTrackStart, playerVideoTrackDuration, playerAudioTrackStart, playerAudioTrackDuration] { try time.validate() }
        guard receipt.video != nil, receipt.audio != nil, fileName == Self.name(sequence),
              VideoMotionValidation.digest(sha256), (1...536_870_912).contains(byteCount),
              playerVideoDuration.seconds > 0, playerAudioDuration.seconds > 0,
              playerVideoDuration.seconds <= 133, playerAudioDuration.seconds <= 133 else {
            throw VideoMotionError.invalid("verified media segment")
        }
    }
    public static func name(_ sequence: Int, pending: Bool = false) -> String {
        String(format: "segment-%04d", sequence) + (pending ? ".pending.mov" : ".mov")
    }
}

public struct VideoMotionMediaGap: Codable, Equatable, Sendable {
    public let reason: String
    public let first: VideoMotionMediaTimestamp?, last: VideoMotionMediaTimestamp?
    public let count: Int
    public init(reason: String, first: VideoMotionMediaTimestamp? = nil, last: VideoMotionMediaTimestamp? = nil, count: Int = 1) throws {
        self.reason = reason; self.first = first; self.last = last; self.count = count; try validate()
    }
    func validate() throws {
        try first?.validate(); try last?.validate()
        guard !reason.isEmpty, VideoMotionValidation.text(reason, maximum: 256), (1...1_000_000).contains(count),
              first == nil || last == nil || (first!.epoch == last!.epoch && first!.seconds <= last!.seconds)
        else { throw VideoMotionError.invalid("media gap") }
    }
}

public enum VideoMotionMediaState: String, Codable, Sendable { case recording, complete, partial }
public struct VideoMotionMediaManifest: Codable, Equatable, Sendable {
    public static let maximumBytes = 524_288
    private let schemaVersion: Int
    public let bindingDigest: String, generation: UUID, configuration: VideoMotionMediaConfiguration
    public let revision: Int, previousDigest: String?
    public let state: VideoMotionMediaState, segments: [VideoMotionMediaSegment], gaps: [VideoMotionMediaGap]
    public let unverifiedFileNames: [String]
    public init(binding: VideoMotionBinding, generation: UUID, configuration: VideoMotionMediaConfiguration) throws {
        schemaVersion = 1; bindingDigest = try binding.digest; self.generation = generation; self.configuration = configuration
        revision = 1; previousDigest = nil; state = .recording; segments = []; gaps = []; unverifiedFileNames = []; try validate()
    }
    private init(previous: Self, state: VideoMotionMediaState, segments: [VideoMotionMediaSegment],
                 gaps: [VideoMotionMediaGap], unverified: [String]) throws {
        schemaVersion = 1; bindingDigest = previous.bindingDigest; generation = previous.generation
        configuration = previous.configuration; revision = previous.revision + 1; previousDigest = try previous.digest
        self.state = state; self.segments = segments; self.gaps = gaps; unverifiedFileNames = unverified; try validate()
        try requireSuccessor(of: previous)
    }
    public func next(state: VideoMotionMediaState? = nil, segments: [VideoMotionMediaSegment]? = nil,
                     gaps: [VideoMotionMediaGap]? = nil, unverified: [String]? = nil) throws -> Self {
        try Self(previous: self, state: state ?? self.state, segments: segments ?? self.segments,
                 gaps: gaps ?? self.gaps, unverified: unverified ?? unverifiedFileNames)
    }
    func validate() throws {
        try configuration.validate()
        guard schemaVersion == 1, VideoMotionValidation.digest(bindingDigest), (1...96).contains(revision),
              revision == 1 ? previousDigest == nil : VideoMotionValidation.digest(previousDigest),
              segments.count <= 28, gaps.count <= 128, unverifiedFileNames.count <= 28,
              Set(segments.map(\.sequence)).count == segments.count,
              segments.map(\.sequence) == segments.map(\.sequence).sorted(),
              Set(unverifiedFileNames).count == unverifiedFileNames.count else { throw VideoMotionError.invalid("media manifest") }
        for segment in segments { try segment.validate() }; for gap in gaps { try gap.validate() }
        for name in unverifiedFileNames {
            guard (0..<28).contains(where: { name == VideoMotionMediaSegment.name($0) || name == VideoMotionMediaSegment.name($0, pending: true) })
            else { throw VideoMotionError.invalid("media file name") }
        }
        guard state != .complete || (!segments.isEmpty && gaps.isEmpty && unverifiedFileNames.isEmpty) else {
            throw VideoMotionError.invalid("incomplete media")
        }
    }
    func requireSuccessor(of previous: Self) throws {
        try validate()
        guard bindingDigest == previous.bindingDigest, generation == previous.generation, configuration == previous.configuration,
              revision == previous.revision + 1, try previousDigest == previous.digest,
              previous.segments.allSatisfy({ old in segments.contains(old) }),
              state == .partial || segments.starts(with: previous.segments), previous.state != .complete,
              previous.state != .partial || state == .partial else { throw VideoMotionError.conflict }
    }
    public func encoded() throws -> Data { try validate(); return try OwnerCanonical.encode(self, domain: "PSLMediaManifest1", limit: Self.maximumBytes) }
    public static func decode(_ data: Data) throws -> Self {
        let value: Self = try OwnerCanonical.decode(data, domain: "PSLMediaManifest1", limit: maximumBytes)
        try value.validate(); return value
    }
    public var digest: String { get throws { RecordingChunkCodec.digest(try encoded()) } }
}

public extension VideoMotionMediaTimestamp { var seconds: Double { Double(value) / Double(timescale) } }

/// Durable file facts, created only by the store after bounded hashing and fsync.
public struct VideoMotionMediaFile: Equatable, Sendable {
    public let fileName: String, sha256: String
    public let byteCount: Int
    let device: Int64, inode: UInt64, modifiedSeconds: Int64, modifiedNanoseconds: Int64
    func matchesIdentityAndBytes(_ other: Self) -> Bool {
        sha256 == other.sha256 && byteCount == other.byteCount && device == other.device && inode == other.inode &&
        modifiedSeconds == other.modifiedSeconds && modifiedNanoseconds == other.modifiedNanoseconds
    }
}
public struct VideoMotionMediaRecoveryCandidate: Sendable {
    public let sequence: Int
    public let receipt: VideoMotionMediaReceipt
    public let url: URL
}
