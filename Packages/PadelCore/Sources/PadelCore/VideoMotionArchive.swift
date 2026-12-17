import CryptoKit
import Darwin
import Foundation

public struct VideoMotionArchiveEntry: Codable, Equatable, Sendable {
    public let name: String, byteCount: Int, sha256: String
}

public struct VideoMotionArchiveInspection: Sendable {
    public let binding: VideoMotionBinding
    public let isPartial: Bool, mediaOmitted: Bool, rawOmitted: Bool
    public let unverifiedMedia: [String]
    public let entries: [VideoMotionArchiveEntry]
    /// Selected raw motion/context archives never contain Health telemetry.
    public var includesHeartRate: Bool { false }
}

public struct VideoMotionPreparedArchive: Sendable {
    public let url: URL, sha256: String, byteCount: Int
    fileprivate let binding: VideoMotionBinding, sessionDigest: String, mediaDigest: String?
    fileprivate let base: URL, directoryNodes: [VideoMotionExportNode], fileNode: VideoMotionExportNode
}

/// The serialized caller retains this owner until its share consumer has stopped.
/// Explicit close cleans only this prepared file; deinit merely releases ownership.
public final class VideoMotionExportLease {
    public let url: URL
    private let prepared: VideoMotionPreparedArchive
    private var store: VideoMotionStore?, directory: VideoMotionExportDirectory?
    private var closed = false, failure: (any Error)?

    fileprivate init(_ prepared: VideoMotionPreparedArchive, store: VideoMotionStore,
                     directory: VideoMotionExportDirectory) {
        self.prepared = prepared; url = prepared.url; self.store = store; self.directory = directory
    }
    public func close() throws {
        if closed { if let failure { throw failure }; return }
        closed = true
        defer { store?.close(); store = nil; directory = nil }
        do {
            guard let directory else { throw VideoMotionError.closed }
            try VideoMotionArchive.removePrepared(prepared, directory: directory)
        } catch { failure = error; throw error }
    }
    deinit { store?.close() }
}

// Value witnesses keep the prepared value Sendable without transferring descriptors.
fileprivate struct VideoMotionExportNode: Equatable, Sendable {
    let device: Int64, inode: UInt64
    init(_ node: OwnerBundleNode) { device = node.device; inode = node.inode }
    init(_ fd: Int32, directory: Bool) throws { self.init(try OwnerBundleNode(fd: fd, directory: directory)) }
    static func at(_ name: String, parent: Int32, directory: Bool) throws -> Self? {
        try OwnerBundleNode.at(name, parent: parent, directory: directory).map(Self.init)
    }
}

// One export's checked base/namespace/session/staging/exports chain, never a sweeper.
fileprivate final class VideoMotionExportDirectory {
    let anchor: OwnerBundleAnchor, nodes: [VideoMotionExportNode], url: URL
    private let names: [String], descriptors: [Int32]
    var fd: Int32 { descriptors.last! }
    init(base: URL, binding: VideoMotionBinding, create: Bool = false,
         expected: [VideoMotionExportNode]? = nil) throws {
        let anchor = try OwnerBundleAnchor(base)
        let names = [VideoMotionStore.directoryName, binding.sessionID.uuidString.lowercased(), "staging", "exports"]
        var held: [Int32] = [], nodes = [try VideoMotionExportNode(anchor.fd, directory: true)]
        var parent = anchor.fd, complete = false
        defer { if !complete { held.reversed().forEach { Darwin.close($0) } } }
        if let expected {
            guard expected.count == (create ? 4 : 5), expected[0] == nodes[0] else { throw VideoMotionError.integrity }
        }
        for (index, name) in names.enumerated() {
            let child = try AnnotationFiles.directory(name, parent: parent, create: create && index == names.count - 1)
            held.append(child); nodes.append(try VideoMotionExportNode(child, directory: true)); parent = child
            if let expected, index + 1 < expected.count {
                guard nodes[index + 1] == expected[index + 1] else { throw VideoMotionError.integrity }
            }
        }
        self.anchor = anchor; self.names = names; descriptors = held; self.nodes = nodes
        url = names.reduce(base) { $0.appendingPathComponent($1, isDirectory: true) }
        complete = true
        try check()
        if create { try AnnotationFiles.sync(descriptors[descriptors.count - 2]) }
    }
    func check() throws {
        try anchor.check()
        guard try VideoMotionExportNode(anchor.fd, directory: true) == nodes[0] else { throw VideoMotionError.integrity }
        for index in names.indices {
            let parent = index == 0 ? anchor.fd : descriptors[index - 1]
            guard try VideoMotionExportNode.at(names[index], parent: parent, directory: true) == nodes[index + 1],
                  try VideoMotionExportNode(descriptors[index], directory: true) == nodes[index + 1] else {
                throw VideoMotionError.integrity
            }
        }
    }
    func remove(_ name: String, node: VideoMotionExportNode) throws {
        try check()
        guard let observed = try VideoMotionExportNode.at(name, parent: fd, directory: false) else {
            try AnnotationFiles.sync(fd); return
        }
        guard observed == node else { throw VideoMotionError.integrity }
        guard unlinkat(fd, name, 0) == 0 else { throw AnnotationFiles.error("remove owned prepared export") }
        try AnnotationFiles.sync(fd)
    }
    deinit { descriptors.reversed().forEach { Darwin.close($0) } }
}

private struct VideoMotionExportCleanupFailure: Error {
    let original: any Error, cleanup: any Error
}

/// Private, bounded export only. Caller holds its serialized owner/ingress fence and
/// supplies fresh snapshots; sharing retains acquirePublication's lease until consumer close.
/// Digests verify retained bytes, not native playability or correctness of self labels.
public enum VideoMotionArchive {
    public static let maximumBytes = 1_073_741_824
    private static let headerLimit = 262_144, maximumEntries = 512
    private static let magic = Data("PSLVID01".utf8)
    private struct Header: Codable {
        let schemaVersion: Int, bindingBytes: Data, isPartial: Bool, mediaOmitted: Bool, rawOmitted: Bool
        let entries: [VideoMotionArchiveEntry]
    }
    private struct Token: Equatable {
        let node: OwnerBundleNode, bytes: Int64, seconds: Int64, nanos: Int64
        init(_ fd: Int32) throws {
            var value = stat()
            guard fstat(fd, &value) == 0 else { throw VideoMotionError.integrity }
            node = try OwnerBundleNode(fd: fd, directory: false); bytes = value.st_size
            seconds = Int64(value.st_mtimespec.tv_sec); nanos = Int64(value.st_mtimespec.tv_nsec)
        }
    }
    private struct Source {
        let url: URL, token: Token, entry: VideoMotionArchiveEntry
    }
    private final class Input {
        let anchor: OwnerBundleAnchor, fd: Int32, size: Int, token: Token, name: String
        private let checkingCancellation: Bool
        var offset = 0, hash = SHA256()
        init(_ url: URL, cap: Int, checkingCancellation: Bool = false) throws {
            self.checkingCancellation = checkingCancellation
            anchor = try OwnerBundleAnchor(url.deletingLastPathComponent()); name = url.lastPathComponent
            let opened = try AnnotationFiles.openFile(name, directory: anchor.fd)
            fd = opened.0; size = opened.1
            do {
                guard size > 0, size <= cap else { throw VideoMotionError.capacity }
                token = try Token(fd)
            } catch { close(fd); throw error }
        }
        func take(_ count: Int) throws -> Data {
            if checkingCancellation { try Task.checkCancellation() }
            guard count >= 0, count <= size - offset else { throw VideoMotionError.integrity }
            let data = try AnnotationFiles.readExactly(fd, count: count)
            hash.update(data: data); offset += count; return data
        }
        func finish() throws {
            guard offset == size, try Token(fd) == token,
                  try OwnerBundleNode.at(name, parent: anchor.fd, directory: false) == token.node else {
                throw VideoMotionError.integrity
            }
            try OwnerBundleIO.end(fd); try anchor.check()
        }
        deinit { close(fd) }
    }

    private static func entryLimit(_ name: String) throws -> Int {
        if name == "raw.pslrecording" { return RecordingArchive.maximumBytes }
        if name == "context.json" { return OwnerRecordingContext.maximumBytes }
        let parts = name.split(separator: "/").map(String.init)
        guard parts.count == 2 else { throw VideoMotionError.integrity }
        let file = parts[1]
        func revision(_ maximum: Int) -> Bool {
            (1...maximum).contains { file == String(format: "revision-%06d.json", $0) }
        }
        switch parts[0] {
        case "session": guard revision(VideoMotionSession.maximumRevisions) else { throw VideoMotionError.integrity }
            return VideoMotionSession.maximumBytes
        case "media-index":
            if revision(96) { return VideoMotionMediaManifest.maximumBytes }
            guard (0..<28).contains(where: { file == String(format: "receipt-%04d.json", $0) }) else { throw VideoMotionError.integrity }
            return 16_384
        case "media":
            guard (0..<28).contains(where: { file == VideoMotionMediaSegment.name($0) || file == VideoMotionMediaSegment.name($0, pending: true) }) else {
                throw VideoMotionError.integrity
            }
            return 536_870_912
        default: throw VideoMotionError.integrity
        }
    }

    private static func source(_ name: String, _ url: URL) throws -> Source {
        let input = try Input(url, cap: entryLimit(name), checkingCancellation: true)
        while input.offset < input.size { _ = try input.take(min(65_536, input.size - input.offset)) }
        try input.finish()
        return Source(url: url, token: input.token,
            entry: .init(name: name, byteCount: input.size, sha256: OwnerBundleIO.hex(input.hash.finalize())))
    }

    private static func checkContext(_ context: OwnerRecordingContext, binding: VideoMotionBinding) throws {
        let authority = binding.preparation.authority
        guard context.recordingID == binding.recordingID, context.practiceID == binding.practiceID,
              context.ownerID == authority.ownerID, context.phoneInstallationEpoch == authority.phoneInstallationEpoch,
              context.watchInstallationEpoch == authority.watchInstallationEpoch,
              context.captureMode == .videoMotionMixedReferenceV1, context.acceptedSetup == binding.preparation.draft,
              context.authorityDigest == RecordingChunkCodec.digest(try authority.encoded()) else { throw VideoMotionError.integrity }
    }

    private struct RawManifest: Codable {
        let schemaVersion: Int, recordingID: UUID, metadataSHA256: String
        let chunks: [RecordingChunkDescriptor], finalization: RecordingFinalization?
    }
    private struct RawFacts { let metadata: Data; let partial: Bool }

    /// Independently parse the embedded legacy archive without importing into mutable
    /// roots or altering its codec. Full inner checksums and raw identities are retained.
    private static func rawFacts(size: Int, expected: UUID, read: (Int) throws -> Data) throws -> RawFacts {
        var used = 0, hash = SHA256()
        func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= size - used else { throw VideoMotionError.integrity }
            let data = try read(count); used += count; hash.update(data: data); return data
        }
        guard try take(8) == Data("PSLBND01".utf8) else { throw VideoMotionError.integrity }
        let length = try take(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
        guard length > 0, length <= 65_536 else { throw VideoMotionError.capacity }
        let index: OwnerPracticeBundle.RawIndex = try RecordingJSON.decode(take(length), limit: 65_536)
        guard index.schemaVersion == 1, index.recordingID == expected, ["finalized", "interrupted"].contains(index.status),
              index.entries.count <= RecordingLimits.directoryEntries + 2,
              index.entries.map(\.name) == index.entries.map(\.name).sorted(),
              Set(index.entries.map(\.name)).count == index.entries.count else { throw VideoMotionError.integrity }
        var metadataBytes: Data?, manifest: RawManifest?, timeline: CaptureTimeline?, labels: RecordingLabelHistory?
        var descriptors: [RecordingChunkDescriptor] = [], domains: Set<UUID> = []
        for entry in index.entries {
            let limit: Int
            switch entry.name {
            case "raw/metadata.json": limit = RecordingLimits.metadataBytes
            case "raw/manifest.json": limit = RecordingLimits.manifestBytes
            case "notes/capture-events.json": limit = SessionAnnotationsStore.timelineLimit
            case "notes/labels.json": limit = SessionAnnotationsStore.labelsLimit
            default:
                guard entry.name.hasPrefix("raw/chunk-"), entry.name.hasSuffix(".bin") else { throw VideoMotionError.integrity }
                limit = RecordingLimits.chunkBytes
            }
            guard entry.byteCount > 0, entry.byteCount <= limit, entry.byteCount <= size - used - 32 else { throw VideoMotionError.capacity }
            let data = try take(entry.byteCount)
            guard RecordingChunkCodec.digest(data) == entry.sha256 else { throw VideoMotionError.integrity }
            switch entry.name {
            case "raw/metadata.json": metadataBytes = data
            case "raw/manifest.json": manifest = try RecordingJSON.decode(data, limit: RecordingLimits.manifestBytes)
            case "notes/capture-events.json": timeline = try RecordingJSON.decode(data, limit: SessionAnnotationsStore.timelineLimit)
            case "notes/labels.json": labels = try RecordingJSON.decode(data, limit: SessionAnnotationsStore.labelsLimit)
            default:
                let chunk = try RecordingChunkCodec.decode(data), descriptor = RecordingChunkCodec.descriptor(chunk, data: data)
                guard chunk.recordingID == expected, entry.name == "raw/" + descriptor.fileName else { throw VideoMotionError.integrity }
                descriptors.append(descriptor); domains.insert(chunk.clockDomainID)
            }
        }
        let footer = Data(hash.finalize())
        guard try take(32) == footer, used == size, let metadataBytes, let manifest, let timeline, let labels else {
            throw VideoMotionError.integrity
        }
        let metadata = try RecordingChunkCodec.decodeMetadata(metadataBytes)
        try timeline.validate(metadata: metadata); try labels.validate(timeline: timeline)
        guard metadata.recordingID == expected, timeline.recordingID == expected, labels.recordingID == expected,
              domains.isSubset(of: [metadata.clock.domainID]), manifest.schemaVersion == 1, manifest.recordingID == expected,
              manifest.metadataSHA256 == RecordingChunkCodec.digest(metadataBytes) else { throw VideoMotionError.integrity }
        descriptors.sort { $0.stream == $1.stream ? $0.sequence < $1.sequence : $0.stream.rawValue < $1.stream.rawValue }
        guard descriptors.count <= RecordingLimits.chunks, descriptors == manifest.chunks else { throw VideoMotionError.integrity }
        var coverage: [RecordingCoverage] = []
        for stream in RecordingStream.allCases {
            let chunks = descriptors.filter { $0.stream == stream }
            guard chunks.isEmpty || metadata.streams.contains(where: { $0.stream == stream && $0.supported }) else { throw VideoMotionError.integrity }
            for (index, chunk) in chunks.enumerated() {
                guard chunk.sequence == index, index == 0 || chunks[index - 1].lastTimestamp < chunk.firstTimestamp else { throw VideoMotionError.integrity }
            }
            if let first = chunks.first, let last = chunks.last {
                coverage.append(.init(stream: stream, sampleCount: chunks.reduce(0) { $0 + $1.sampleCount },
                    firstTimestamp: first.firstTimestamp, lastTimestamp: last.lastTimestamp))
            }
        }
        if let finalization = manifest.finalization {
            guard finalization.stopRequestTimestamp.isFinite, finalization.stopRequestTimestamp >= 0,
                  finalization.retainedCoverage == coverage,
                  descriptors.allSatisfy({ $0.lastTimestamp <= finalization.stopRequestTimestamp }), index.status == "finalized" else {
                throw VideoMotionError.integrity
            }
        } else { guard index.status == "interrupted" else { throw VideoMotionError.integrity } }
        return RawFacts(metadata: metadataBytes, partial: manifest.finalization == nil || manifest.finalization?.reason != .userStopped)
    }

    public static func inspect(_ url: URL) throws -> VideoMotionArchiveInspection {
        try inspection(url).report
    }

    private static func inspection(_ url: URL, checkingCancellation: Bool = false)
        throws -> (report: VideoMotionArchiveInspection, sha256: String, bytes: Int) {
        let input = try Input(url, cap: maximumBytes, checkingCancellation: checkingCancellation)
        guard try input.take(8) == magic else { throw VideoMotionError.integrity }
        let length = try input.take(4).enumerated().reduce(0) { $0 | (Int($1.element) << ($1.offset * 8)) }
        guard length > 0, length <= headerLimit else { throw VideoMotionError.capacity }
        let header: Header = try RecordingJSON.decode(input.take(length), limit: headerLimit)
        let binding = try VideoMotionBinding.decode(header.bindingBytes)
        guard header.schemaVersion == 1, !header.entries.isEmpty, header.entries.count <= maximumEntries,
              header.entries.map(\.name) == header.entries.map(\.name).sorted(),
              Set(header.entries.map(\.name)).count == header.entries.count else { throw VideoMotionError.integrity }
        var total = 44 + length
        for entry in header.entries {
            guard entry.byteCount > 0, entry.byteCount <= (try entryLimit(entry.name)),
                  entry.byteCount <= maximumBytes - total, VideoMotionValidation.digest(entry.sha256) else { throw VideoMotionError.capacity }
            total += entry.byteCount
        }
        guard total == input.size else { throw VideoMotionError.integrity }
        var session: VideoMotionSession?, media: VideoMotionMediaManifest?, contextBytes: Data?, raw: RawFacts?
        var receipts: [Int: VideoMotionMediaReceipt] = [:], mediaFiles: [String: VideoMotionArchiveEntry] = [:]
        for entry in header.entries {
            var remaining = entry.byteCount, part = SHA256()
            func take(_ count: Int) throws -> Data {
                guard count >= 0, count <= remaining else { throw VideoMotionError.integrity }
                let bytes = try input.take(count); part.update(data: bytes); remaining -= count; return bytes
            }
            if entry.name == "raw.pslrecording" {
                raw = try rawFacts(size: entry.byteCount, expected: binding.recordingID, read: take)
            } else if entry.name.hasPrefix("media/") {
                while remaining > 0 { _ = try take(min(65_536, remaining)) }
                mediaFiles[String(entry.name.dropFirst(6))] = entry
            } else {
                let bytes = try take(remaining)
                if entry.name == "context.json" { contextBytes = bytes }
                else if entry.name.hasPrefix("session/") {
                    let next = try VideoMotionSession.decode(bytes)
                    guard next.binding == binding, next.revision == (session?.revision ?? 0) + 1,
                          entry.name == "session/" + String(format: "revision-%06d.json", next.revision) else { throw VideoMotionError.integrity }
                    if let session { try next.requireSuccessor(of: session) }
                    session = next
                } else if entry.name.hasPrefix("media-index/revision-") {
                    let next = try VideoMotionMediaManifest.decode(bytes)
                    guard try next.bindingDigest == binding.digest, next.revision == (media?.revision ?? 0) + 1,
                          entry.name == "media-index/" + String(format: "revision-%06d.json", next.revision) else { throw VideoMotionError.integrity }
                    if let media { try next.requireSuccessor(of: media) }
                    media = next
                } else {
                    let receipt = try VideoMotionMediaReceipt.decode(bytes)
                    guard entry.name == "media-index/" + String(format: "receipt-%04d.json", receipt.sequence),
                          receipts[receipt.sequence] == nil else { throw VideoMotionError.integrity }
                    receipts[receipt.sequence] = receipt
                }
            }
            guard remaining == 0, OwnerBundleIO.hex(part.finalize()) == entry.sha256 else { throw VideoMotionError.integrity }
        }
        let footer = Data(input.hash.finalize())
        guard try input.take(32) == footer else { throw VideoMotionError.integrity }
        try input.finish()
        guard let session, session.retention != .reserved, media?.state != .recording,
              header.rawOmitted == (raw == nil), (raw == nil) == (contextBytes == nil) else { throw VideoMotionError.integrity }
        if let raw, let contextBytes { try checkContext(OwnerRecordingContext.decode(contextBytes, rawMetadataBytes: raw.metadata), binding: binding) }
        if let media {
            for segment in media.segments {
                guard receipts[segment.sequence] == segment.receipt else { throw VideoMotionError.integrity }
                if !header.mediaOmitted {
                    guard let file = mediaFiles[segment.fileName], file.sha256 == segment.sha256,
                          file.byteCount == segment.byteCount else { throw VideoMotionError.integrity }
                }
            }
            let expected = Set(media.segments.map(\.fileName) + media.unverifiedFileNames)
            guard header.mediaOmitted ? mediaFiles.isEmpty : Set(mediaFiles.keys) == expected else { throw VideoMotionError.integrity }
        } else { guard header.mediaOmitted, mediaFiles.isEmpty, receipts.isEmpty else { throw VideoMotionError.integrity } }
        let partial = session.retention != .closed || header.mediaOmitted || header.rawOmitted || media?.state != .complete || raw?.partial == true
        guard header.isPartial == partial else { throw VideoMotionError.integrity }
        return (.init(binding: binding, isPartial: partial, mediaOmitted: header.mediaOmitted, rawOmitted: header.rawOmitted,
            unverifiedMedia: media?.unverifiedFileNames ?? [], entries: header.entries), OwnerBundleIO.hex(input.hash.finalize()), input.size)
    }

    private static func checkedRaw(_ snapshot: OwnerPracticeBundleSnapshot, base: URL,
                                   binding: VideoMotionBinding, store: OwnerPracticeReceiptStore) throws -> OwnerPracticeBundleSnapshot {
        guard snapshot.directoryURL.deletingLastPathComponent() == base.appendingPathComponent(OwnerPracticeReceiptStore.directoryName),
              snapshot.receipt.practiceID == binding.practiceID else { throw VideoMotionError.integrity }
        let checked = try store.open(practiceID: snapshot.receipt.practiceID, revision: snapshot.receipt.revision)
        guard checked.receipt == snapshot.receipt, checked.scope == snapshot.scope, checked.status == snapshot.status,
              checked.heartRate == snapshot.heartRate, checked.absenceReasons == snapshot.absenceReasons,
              checked.sets == snapshot.sets, checked.directoryURL == snapshot.directoryURL,
              checked.rawRoot == snapshot.rawRoot, checked.notesRoot == snapshot.notesRoot,
              try checked.telemetry?.encoded() == snapshot.telemetry?.encoded(),
              let set = checked.sets.first(where: { $0.context.recordingID == binding.recordingID }) else { throw VideoMotionError.integrity }
        try checkContext(set.context, binding: binding)
        return checked
    }

    private static func sources(store: VideoMotionStore, binding: VideoMotionBinding, current: OwnerChannelSnapshot,
                                raw: OwnerPracticeBundleSnapshot?, includeMedia: Bool)
        throws -> (session: VideoMotionSession, media: VideoMotionMediaManifest?, files: [Source], stagingNode: VideoMotionExportNode) {
        let session = try store.readRetained(binding, current: current)
        guard session.retention != .reserved else { throw VideoMotionError.busy }
        let directory = try store.sessionDirectoryURL(binding), root = try OwnerBundleAnchor(directory)
        var files: [Source] = []
        for name in try AnnotationFiles.names(root.fd, limit: VideoMotionSession.maximumRevisions + 65) where name.hasPrefix("revision-") {
            files.append(try source("session/" + name, directory.appendingPathComponent(name)))
        }
        let staging = try OwnerBundleAnchor(directory.appendingPathComponent("staging"))
        let mediaExists = try OwnerBundleNode.at("media", parent: staging.fd, directory: true) != nil
        let indexExists = try OwnerBundleNode.at("media-index", parent: staging.fd, directory: true) != nil
        let witnessExists = try OwnerBundleNode.at(".media-witness", parent: staging.fd, directory: false) != nil
        guard mediaExists == indexExists, mediaExists == witnessExists else { throw VideoMotionError.integrity }
        var media: VideoMotionMediaManifest?
        if mediaExists {
            let value = try store.readMedia(binding, current: current)
            guard value.state != .recording else { throw VideoMotionError.busy }
            media = value
            let index = try OwnerBundleAnchor(directory.appendingPathComponent("staging/media-index"))
            for name in try AnnotationFiles.names(index.fd, limit: 160) {
                // Unpublished index writes remain private; they are not committed evidence.
                if name.hasPrefix(".pending-") { continue }
                files.append(try source("media-index/" + name, directory.appendingPathComponent("staging/media-index").appendingPathComponent(name)))
            }
            let path = try store.mediaDirectoryURL(binding), content = try OwnerBundleAnchor(path)
            var names = try AnnotationFiles.names(content.fd, limit: 56)
            let expected = Set(value.segments.map(\.fileName) + value.unverifiedFileNames)
            // Recovery preserved this empty placeholder on the phone. Require the
            // same explicit omission and independently verify it is still empty.
            if session.retention == .partial, value.state == .partial, names.count == expected.count + 1,
               let tail = try store.mediaRecoveryInventory(binding, current: current).emptyTail,
               value.gaps.contains(tail.gap), !expected.contains(tail.name) {
                names.removeAll { $0 == tail.name }
            }
            guard Set(names) == expected else { throw VideoMotionError.integrity }
            if includeMedia { for name in names { files.append(try source("media/" + name, path.appendingPathComponent(name))) } }
            try content.check(); try index.check()
        }
        if let raw {
            let parts = raw.directoryURL.appendingPathComponent("components")
            files.append(try source("raw.pslrecording", parts.appendingPathComponent(OwnerPracticeBundle.rawName(binding.recordingID))))
            files.append(try source("context.json", parts.appendingPathComponent(OwnerPracticeBundle.contextName(binding.recordingID))))
        }
        try root.check(); try staging.check()
        files.sort { $0.entry.name < $1.entry.name }
        guard files.count <= maximumEntries else { throw VideoMotionError.capacity }
        return (session, media, files, try VideoMotionExportNode(staging.fd, directory: true))
    }

    public static func prepare(base: URL, binding: VideoMotionBinding, raw: OwnerPracticeBundleSnapshot?,
                               includeMedia: Bool, allowPartial: Bool,
                               current: () throws -> OwnerChannelSnapshot) throws -> VideoMotionPreparedArchive {
        try Task.checkCancellation()
        guard let store = try VideoMotionStore.existingForDeletion(base: base) else { throw VideoMotionError.integrity }
        defer { store.close() }
        let initial = try current()
        try Task.checkCancellation()
        try binding.requireRetainedAccess(initial)
        var receipts: OwnerPracticeReceiptStore?, publication: OwnerPracticePublicationLease?, checked: OwnerPracticeBundleSnapshot?
        if let raw {
            let owner = try OwnerPracticeReceiptStore(base: base)
            publication = try owner.acquirePublicationLease(); receipts = owner
            checked = try checkedRaw(raw, base: base, binding: binding, store: owner)
        }
        defer { withExtendedLifetime(publication) {} }
        let gathered = try sources(store: store, binding: binding, current: initial, raw: checked, includeMedia: includeMedia)
        let mediaOmitted = !includeMedia || gathered.media == nil
        var rawPartial = true
        if let checked {
            let report = try RecordingStore.inspect(root: checked.rawRoot, recordingID: binding.recordingID)
            guard report.issues.isEmpty, report.verifiedManifestDigest != nil else { throw VideoMotionError.integrity }
            rawPartial = report.status != .finalized || report.finalization?.reason != .userStopped
        }
        let partial = gathered.session.retention != .closed || mediaOmitted || checked == nil || gathered.media?.state != .complete || rawPartial
        guard !partial || allowPartial else { throw VideoMotionError.invalid("Explicit partial export required") }
        let header = Header(schemaVersion: 1, bindingBytes: try binding.encoded(), isPartial: partial,
            mediaOmitted: mediaOmitted, rawOmitted: checked == nil, entries: gathered.files.map(\.entry))
        let bytes = try RecordingJSON.encode(header, limit: headerLimit)
        var total = 44 + bytes.count
        for file in gathered.files {
            guard file.entry.byteCount <= maximumBytes - total else { throw VideoMotionError.capacity }
            total += file.entry.byteCount
        }
        let directoryNodes = try store.exportDirectoryNodes(binding).map(VideoMotionExportNode.init) + [gathered.stagingNode]
        let directory = try VideoMotionExportDirectory(base: base, binding: binding, create: true, expected: directoryNodes)
        guard try AnnotationFiles.names(directory.fd, limit: 64).count < 64 else { throw VideoMotionError.capacity }
        try protect(directory.url)
        try directory.check(); try Task.checkCancellation()
        let id = UUID().uuidString.lowercased(), temporary = ".pending-export-" + id, final = "archive-" + id + ".pslvideo"
        let out = try OwnerBundleIO.create(temporary, directory: directory.fd); defer { close(out) }
        let fileNode = try VideoMotionExportNode(out, directory: false)
        var ownedName = temporary
        do {
            try directory.check()
            guard try VideoMotionExportNode.at(temporary, parent: directory.fd, directory: false) == fileNode else {
                throw VideoMotionError.integrity
            }
            try protect(directory.url.appendingPathComponent(temporary))
            var hash = SHA256()
            func emit(_ data: Data) throws {
                try Task.checkCancellation()
                try AnnotationFiles.write(data, fd: out); hash.update(data: data)
            }
            try emit(magic)
            var size = UInt32(bytes.count).littleEndian
            try withUnsafeBytes(of: &size) { try emit(Data($0)) }; try emit(bytes)
            for file in gathered.files {
                let input = try Input(file.url, cap: entryLimit(file.entry.name), checkingCancellation: true)
                guard input.token == file.token, input.size == file.entry.byteCount else { throw VideoMotionError.integrity }
                while input.offset < input.size { try emit(input.take(min(65_536, input.size - input.offset))) }
                try input.finish()
                guard OwnerBundleIO.hex(input.hash.finalize()) == file.entry.sha256 else { throw VideoMotionError.integrity }
            }
            try emit(Data(hash.finalize())); try AnnotationFiles.sync(out)
            let readback = try inspection(directory.url.appendingPathComponent(temporary), checkingCancellation: true)
            guard readback.sha256 == OwnerBundleIO.hex(hash.finalize()), readback.bytes == total,
                  readback.report.binding == binding, readback.report.isPartial == partial else { throw VideoMotionError.integrity }
            let fresh = try current()
            try Task.checkCancellation()
            guard try store.readRetained(binding, current: fresh).digest == gathered.session.digest else { throw VideoMotionError.conflict }
            if let media = gathered.media {
                guard try store.readMedia(binding, current: fresh).digest == media.digest else { throw VideoMotionError.conflict }
            }
            if let checked, let receipts { _ = try checkedRaw(checked, base: base, binding: binding, store: receipts) }
            try directory.check(); try Task.checkCancellation()
            guard try VideoMotionExportNode.at(temporary, parent: directory.fd, directory: false) == fileNode,
                  try VideoMotionExportNode(out, directory: false) == fileNode,
                  renameatx_np(directory.fd, temporary, directory.fd, final, UInt32(RENAME_EXCL)) == 0 else {
                throw VideoMotionError.integrity
            }
            ownedName = final
            try AnnotationFiles.sync(directory.fd)
            let prepared = VideoMotionPreparedArchive(url: directory.url.appendingPathComponent(final), sha256: readback.sha256,
                byteCount: readback.bytes, binding: binding, sessionDigest: try gathered.session.digest,
                mediaDigest: try gathered.media?.digest, base: base, directoryNodes: directory.nodes, fileNode: fileNode)
            try directory.check(); try Task.checkCancellation()
            return prepared
        } catch {
            let original = error
            do { try directory.remove(ownedName, node: fileNode) }
            catch { throw VideoMotionExportCleanupFailure(original: original, cleanup: error) }
            throw original
        }
    }

    /// Synchronous compatibility check only. Retain acquirePublication's lease for sharing.
    public static func publicationURL(_ prepared: VideoMotionPreparedArchive, base: URL,
                                      current: () throws -> OwnerChannelSnapshot) throws -> URL {
        guard let store = try VideoMotionStore.existingForDeletion(base: base) else { throw VideoMotionError.integrity }
        defer { store.close() }
        let directory = try publicationDirectory(prepared, base: base, store: store, current: current)
        defer { withExtendedLifetime(directory) {} }
        return prepared.url
    }

    public static func acquirePublication(_ prepared: VideoMotionPreparedArchive, base: URL,
                                          current: () throws -> OwnerChannelSnapshot) throws -> VideoMotionExportLease {
        try Task.checkCancellation()
        guard let store = try VideoMotionStore.existingForDeletion(base: base) else { throw VideoMotionError.integrity }
        var transferred = false
        defer { if !transferred { store.close() } }
        let directory = try publicationDirectory(prepared, base: base, store: store, current: current)
        let lease = VideoMotionExportLease(prepared, store: store, directory: directory)
        transferred = true
        return lease
    }

    /// Cleanup remains available after withdrawal/cancellation; it grants no read access.
    public static func discard(_ prepared: VideoMotionPreparedArchive, base: URL) throws {
        guard base == prepared.base,
              let store = try VideoMotionStore.existingForDeletion(base: base) else { throw VideoMotionError.integrity }
        defer { store.close() }
        do {
            let directory = try VideoMotionExportDirectory(base: base, binding: prepared.binding, expected: prepared.directoryNodes)
            try removePrepared(prepared, directory: directory)
        } catch RecordingError.io(_, let code) where code == ENOENT {
            guard try removedByCompletedDeletion(prepared, base: base) else { throw VideoMotionError.integrity }
        }
    }

    fileprivate static func removePrepared(_ prepared: VideoMotionPreparedArchive, directory: VideoMotionExportDirectory) throws {
        let name = try preparedName(prepared, directory: directory)
        try directory.remove(name, node: prepared.fileNode)
    }

    private static func preparedName(_ prepared: VideoMotionPreparedArchive, directory: VideoMotionExportDirectory) throws -> String {
        let name = prepared.url.lastPathComponent
        guard directory.nodes == prepared.directoryNodes, prepared.url.deletingLastPathComponent() == directory.url,
              name.hasPrefix("archive-"), name.hasSuffix(".pslvideo"),
              let id = UUID(uuidString: String(name.dropFirst(8).dropLast(9))),
              name == "archive-" + id.uuidString.lowercased() + ".pslvideo" else { throw VideoMotionError.integrity }
        return name
    }

    private static func removedByCompletedDeletion(_ prepared: VideoMotionPreparedArchive, base: URL) throws -> Bool {
        let anchor = try OwnerBundleAnchor(base)
        guard prepared.directoryNodes.count == 5,
              try VideoMotionExportNode(anchor.fd, directory: true) == prepared.directoryNodes[0] else { throw VideoMotionError.integrity }
        let namespace = try AnnotationFiles.directory(VideoMotionStore.directoryName, parent: anchor.fd, create: false)
        defer { close(namespace) }
        guard try VideoMotionExportNode(namespace, directory: true) == prepared.directoryNodes[1],
              try VideoMotionExportNode.at(prepared.binding.sessionID.uuidString.lowercased(), parent: namespace, directory: true) == nil,
              let status = try OwnerPracticeDeletion.status(base: base, practiceID: prepared.binding.practiceID), status.localComplete,
              status.effectiveRecordingIDs.contains(prepared.binding.recordingID) else { return false }
        let authority = prepared.binding.preparation.authority
        guard status.command.practiceID == prepared.binding.practiceID,
              status.command.ownerID == authority.ownerID,
              status.command.phoneInstallationEpoch == authority.phoneInstallationEpoch,
              status.command.watchInstallationEpoch == authority.watchInstallationEpoch else { throw VideoMotionError.integrity }
        try anchor.check()
        guard try VideoMotionExportNode.at(VideoMotionStore.directoryName, parent: anchor.fd, directory: true) == prepared.directoryNodes[1] else {
            throw VideoMotionError.integrity
        }
        return true
    }

    private static func publicationDirectory(_ prepared: VideoMotionPreparedArchive, base: URL, store: VideoMotionStore,
                                             current: () throws -> OwnerChannelSnapshot) throws -> VideoMotionExportDirectory {
        try Task.checkCancellation()
        guard base == prepared.base else { throw VideoMotionError.integrity }
        let binding = prepared.binding, before = try current()
        guard try store.readRetained(binding, current: before).digest == prepared.sessionDigest else { throw VideoMotionError.conflict }
        let directory = try VideoMotionExportDirectory(base: base, binding: binding, expected: prepared.directoryNodes)
        let name = try preparedName(prepared, directory: directory)
        guard try VideoMotionExportNode.at(name, parent: directory.fd, directory: false) == prepared.fileNode else { throw VideoMotionError.integrity }
        let checked = try inspection(prepared.url, checkingCancellation: true)
        guard checked.sha256 == prepared.sha256, checked.bytes == prepared.byteCount, checked.report.binding == binding else {
            throw VideoMotionError.integrity
        }
        let fresh = try current()
        guard try store.readRetained(binding, current: fresh).digest == prepared.sessionDigest else { throw VideoMotionError.conflict }
        if let digest = prepared.mediaDigest {
            guard try store.readMedia(binding, current: fresh).digest == digest else { throw VideoMotionError.conflict }
        }
        try directory.check(); try Task.checkCancellation()
        guard try VideoMotionExportNode.at(name, parent: directory.fd, directory: false) == prepared.fileNode else { throw VideoMotionError.integrity }
        return directory
    }

    private static func protect(_ input: URL) throws {
        var url = input, values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #if os(iOS) || os(watchOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: input.path)
        #endif
    }
}
