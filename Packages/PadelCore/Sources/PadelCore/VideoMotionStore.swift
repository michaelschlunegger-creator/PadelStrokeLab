import Darwin
import CryptoKit
import Foundation

public enum VideoMotionStoreStage: Equatable, Sendable { case temporarySynced, revisionPublished, directorySynced }

/// Synchronous exclusive owner: call on one serial executor. The lease spans every read/write.
/// Revisions are immutable commit records; complete records survive interrupted publication.
/// This store proves retained metadata bytes, never camera playability or sensor acquisition.
public final class VideoMotionStore {
    public static let directoryName = "VideoMotion-v1"
    private static let markerName = ".VideoMotion-v1"
    private static let maximumSessions = 256
    public let directoryURL: URL
    var failureInjector: ((VideoMotionStoreStage) throws -> Void)?
    private let baseURL: URL
    private let baseFD: Int32, directoryFD: Int32, leaseFD: Int32
    private let witness: RootWitness
    private let markerBytes: Data
    private var closed = false, poisoned = false

    private struct Node: Codable, Equatable { let device: Int64, inode: UInt64 }
    private struct RootWitness: Codable {
        let schemaVersion: Int, base: Node, directory: Node, lease: Node
        let leaseDigest: String
    }
    private struct SessionWitness: Codable {
        let schemaVersion: Int, sessionID: UUID, bindingDigest: String, directory: Node
    }
    private struct MediaWitness: Codable {
        let bindingDigest: String
        let media: Node, index: Node
    }
    private struct Retirement: Codable {
        let schemaVersion: Int, ownerID: UUID, phoneEpoch: UUID, watchEpoch: UUID, practiceID: UUID, operationID: UUID
        func matches(_ binding: VideoMotionBinding) -> Bool {
            let identity = binding.preparation.identity
            return schemaVersion == 1 && ownerID == identity.ownerID && phoneEpoch == identity.phoneEpoch
                && watchEpoch == identity.watchEpoch && practiceID == binding.practiceID
        }
    }

    public convenience init(base: URL) throws {
        try self.init(base: base, existingOnly: false)
    }

    private init(base: URL, existingOnly: Bool) throws {
        let baseFD = try AnnotationFiles.root(base)
        var owned = [baseFD], transferred = false
        defer { if !transferred { for fd in owned.reversed() { Darwin.close(fd) } } }
        let initialMarker = try AnnotationFiles.read(Self.markerName, directory: baseFD, limit: 4_096)
        let namespace: Int32
        if initialMarker == nil {
            guard !existingOnly, try !Self.exists(Self.directoryName, in: baseFD) else { throw VideoMotionError.integrity }
            // A failed bootstrap remains fenced, not silently reinitialized over retained data.
            try Self.exclusive(Data("pending\n".utf8), name: Self.markerName, directory: baseFD)
            guard mkdirat(baseFD, Self.directoryName, 0o700) == 0 else { throw AnnotationFiles.error("create video namespace") }
            try AnnotationFiles.sync(baseFD)
            namespace = try AnnotationFiles.directory(Self.directoryName, parent: baseFD, create: false)
            owned.append(namespace)
            try Self.exclusive(Data(("PSLVideoMotionLease1\n" + UUID().uuidString + "\n").utf8),
                               name: ".lease", directory: namespace)
        } else {
            namespace = try AnnotationFiles.directory(Self.directoryName, parent: baseFD, create: false)
            owned.append(namespace)
        }
        let (lease, _) = try AnnotationFiles.openFile(".lease", directory: namespace)
        owned.append(lease)
        guard flock(lease, LOCK_EX | LOCK_NB) == 0 else { throw VideoMotionError.busy }
        let leaseBytes = try Self.required(".lease", directory: namespace, limit: 256)
        let root: RootWitness, bytes: Data
        if let initialMarker {
            root = try OwnerCanonical.decode(initialMarker, domain: "PSLVideoMotionRoot1", limit: 4_096)
            bytes = initialMarker
        } else {
            root = RootWitness(schemaVersion: 1, base: try Self.node(baseFD, directory: true),
                directory: try Self.node(namespace, directory: true), lease: try Self.node(lease),
                leaseDigest: RecordingChunkCodec.digest(leaseBytes))
            bytes = try OwnerCanonical.encode(root, domain: "PSLVideoMotionRoot1", limit: 4_096)
            try AnnotationFiles.publish(bytes, name: Self.markerName, directory: baseFD)
        }
        guard root.schemaVersion == 1, root.base == (try Self.node(baseFD, directory: true)),
              root.directory == (try Self.node(namespace, directory: true)), root.lease == (try Self.node(lease)),
              root.leaseDigest == RecordingChunkCodec.digest(leaseBytes) else { throw VideoMotionError.integrity }
        let namedLease = try AnnotationFiles.openFile(".lease", directory: namespace).0
        defer { Darwin.close(namedLease) }
        guard try Self.node(namedLease) == root.lease else { throw VideoMotionError.integrity }
        var namespaceURL = base.appendingPathComponent(Self.directoryName, isDirectory: true)
        if !existingOnly {
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try namespaceURL.setResourceValues(values)
        }
        self.baseURL = base; self.baseFD = baseFD; directoryFD = namespace; leaseFD = lease
        directoryURL = namespaceURL; witness = root; markerBytes = bytes
        transferred = true
    }

    deinit { close() }
    public func close() {
        guard !closed else { return }
        closed = true; flock(leaseFD, LOCK_UN)
        Darwin.close(leaseFD); Darwin.close(directoryFD); Darwin.close(baseFD)
    }

    public func create(_ binding: VideoMotionBinding, authority: OwnerPracticeIdentity) throws -> VideoMotionSession {
        try checkLive(); try binding.requireCurrent(authority); try requireNotRetired(binding)
        let value = try VideoMotionSession(binding: binding), bytes = try value.encoded()
        let name = binding.sessionID.uuidString.lowercased(), used = ".used-" + name
        let recording = "recording-" + binding.recordingID.uuidString.lowercased()
        guard try !Self.exists(name, in: directoryFD), try !Self.exists(used, in: directoryFD),
              try !Self.exists(recording, in: directoryFD) else { throw VideoMotionError.conflict }
        let inventory = try AnnotationFiles.names(directoryFD, limit: 2_048)
        guard inventory.filter({ $0.hasPrefix(".used-") }).count < Self.maximumSessions else { throw VideoMotionError.capacity }
        let admission = try rootAdmission(inventory)
        let previous = admission.practices[binding.practiceID]
        if let previous, !Self.samePractice(previous, binding) { throw VideoMotionError.integrity }
        let additional = previous == nil ? 1 : 0
        // Three retained create names, all owed retirement markers, and last-marker scratch.
        guard inventory.count <= 2_044,
              admission.obligations <= 2_044 - inventory.count - additional else { throw VideoMotionError.capacity }
        let lifetime = try PracticeHistoryAdmission(base: baseURL, practiceID: binding.practiceID,
            capacity: VideoMotionError.capacity, standaloneStore: Self.directoryName)
        defer { lifetime.release() }
        let transaction = try RecordingLocalTransaction.admitOwnership(base: baseURL, id: binding.recordingID)
        defer { withExtendedLifetime(transaction) {} }
        do {
            // Both reservations survive failed creation. Neither UUID may be silently reused.
            try transaction?.requireAvailable()
            try Self.exclusive(Data((try binding.digest).utf8), name: recording, directory: directoryFD)
            try lifetime.reserved()
            try Self.exclusive(Data("pending\n".utf8), name: used, directory: directoryFD)
            guard mkdirat(directoryFD, name, 0o700) == 0 else { throw AnnotationFiles.error("create video session") }
            try AnnotationFiles.sync(directoryFD)
            let session = try AnnotationFiles.directory(name, parent: directoryFD, create: false)
            defer { Darwin.close(session) }
            let staging = try AnnotationFiles.directory("staging", parent: session, create: true)
            Darwin.close(staging)
            try publishImmutable(bytes, revision: 1, directory: session)
            let marker = SessionWitness(schemaVersion: 1, sessionID: binding.sessionID,
                bindingDigest: try binding.digest, directory: try Self.node(session, directory: true))
            try AnnotationFiles.publish(OwnerCanonical.encode(marker, domain: "PSLVideoMotionSessionWitness1", limit: 4_096),
                                        name: used, directory: directoryFD)
            try checkLive()
            return value
        } catch { poisoned = true; throw error }
    }

    public func read(_ binding: VideoMotionBinding) throws -> VideoMotionSession {
        let session = try openSession(binding)
        defer { Darwin.close(session) }
        let value = try load(binding, directory: session)
        try checkLive(); try requireNotRetired(binding)
        return value
    }

    public func publish(_ value: VideoMotionSession, expectedDigest: String,
                        authority: OwnerPracticeIdentity) throws {
        try value.binding.requireCurrent(authority)
        try publishRevision(value, expectedDigest: expectedDigest)
    }

    /// The caller supplies a freshly read channel snapshot under its serialized owner/publication
    /// fences. This retained-access check does not authorize native capture or restore preparation.
    public func readRetained(_ binding: VideoMotionBinding, current: OwnerChannelSnapshot) throws -> VideoMotionSession {
        try binding.requireRetainedAccess(current)
        return try read(binding)
    }

    /// Open only the existing, identity-checked namespace. Keep this lease alive
    /// through the last native read. Nothing here can create a replacement store.
    public static func openRetainedReader(base: URL, binding: VideoMotionBinding,
                                          current: OwnerChannelSnapshot) throws -> VideoMotionStore {
        try binding.requireRetainedAccess(current)
        guard let store = try existingForDeletion(base: base) else { throw VideoMotionError.integrity }
        do {
            guard try OwnerPracticeDeletion.status(base: base, practiceID: binding.practiceID) == nil else {
                throw VideoMotionError.retired
            }
            let session = try store.openSession(binding)
            Darwin.close(session)
            return store
        } catch { store.close(); throw error }
    }

    /// Only the final no-overwrite rename runs under the caller's authority
    /// fence. Reading history and syncing files must never hold the UI lock.
    public func publishRetained(_ value: VideoMotionSession, expectedDigest: String,
                                current: OwnerChannelSnapshot,
                                withPublication: (_ rename: () throws -> Void) throws -> Void = { try $0() }) throws {
        try value.binding.requireRetainedAccess(current)
        try publishRevision(value, expectedDigest: expectedDigest, withPublication: withPublication)
    }

    private func publishRevision(_ value: VideoMotionSession, expectedDigest: String,
                                 withPublication: (_ rename: () throws -> Void) throws -> Void = { try $0() }) throws {
        let session = try openSession(value.binding)
        defer { Darwin.close(session) }
        let previous = try load(value.binding, directory: session)
        guard try previous.digest == expectedDigest else { throw VideoMotionError.conflict }
        try value.requireSuccessor(of: previous)
        let bytes = try value.encoded()
        try checkLive(); try requireNotRetired(value.binding)
        do {
            try publishImmutable(bytes, revision: value.revision, directory: session, withPublication: withPublication)
            try checkLive(); try requireNotRetired(value.binding)
        } catch { poisoned = true; throw error }
    }

    /// A durable fence only; the whole-practice deletion coordinator owns cleanup and acknowledgment.
    /// Revoked collection consent does not prevent the same owner from retiring their retained practice.
    public func retirePractice(_ binding: VideoMotionBinding, authority: OwnerPracticeIdentity,
                               operationID: UUID) throws {
        try checkLive(); try binding.requireSameOwner(authority)
        try retireForDeletion(practiceID: binding.practiceID, authority: authority, operationID: operationID,
                              binding: binding)
    }

    /// Deletion never bootstraps a new media namespace for a legacy practice.
    static func existingForDeletion(base: URL) throws -> VideoMotionStore? {
        let root = try AnnotationFiles.root(base); defer { Darwin.close(root) }
        let marker = try Self.exists(markerName, in: root), namespace = try Self.exists(directoryName, in: root)
        guard marker || namespace else { return nil }
        guard marker && namespace else { throw VideoMotionError.integrity }
        return try VideoMotionStore(base: base, existingOnly: true)
    }

    /// Identity only. Withdrawal must leave the owner able to request deletion
    /// without granting access to media, labels or an old capture authority.
    public struct DeletionSet: Equatable, Sendable {
        public let practiceID: UUID, recordingID: UUID
        public let createdAtUnixSeconds: Double
        fileprivate let bindingDigest: String
    }

    public static func retainedSetsForDeletion(base: URL, current: OwnerChannelSnapshot,
        transfers: [OwnerPracticeBundleSnapshot]) throws -> [DeletionSet] {
        guard let owner = current.authority else { throw OwnerPracticeError.staleAuthority }
        let anchor = try OwnerBundleAnchor(base)
        guard let store = try existingForDeletion(base: base) else {
            try anchor.check()
            return []
        }
        defer { store.close() }
        let names = try AnnotationFiles.names(store.directoryFD, limit: 2_048)
        let checked = try store.rootAdmission(names, readOnly: true)
        if !checked.unresolved.isEmpty {
            // A removed session can leave the same two reservations as a
            // completed deletion. Only the latter has a pinned ledger proof.
            var owed = PracticeHistoryAdmission.Obligations()
            try admissionPractices(names, directory: store.directoryFD, base: store.baseFD,
                history: OwnerPracticeDeletion.admissionHistory(base: base), owed: &owed)
            guard owed.unknown == 0 else { throw VideoMotionError.integrity }
        }
        for transfer in transfers {
            for set in transfer.sets {
                let context = set.context
                guard let binding = checked.byRecordingID[context.recordingID] else { continue }
                guard context.practiceID == binding.practiceID, context.acceptedSetup == binding.preparation.draft,
                      context.authorityDigest == RecordingChunkCodec.digest(try binding.preparation.authority.encoded())
                else { throw VideoMotionError.integrity }
            }
        }
        var result: [DeletionSet] = []
        for binding in checked.byRecordingID.values where checked.practices[binding.practiceID] != nil {
            try binding.requireSameOwner(owner)
            result.append(.init(practiceID: binding.practiceID, recordingID: binding.recordingID,
                createdAtUnixSeconds: binding.createdAtUnixSeconds, bindingDigest: try binding.digest))
        }
        try store.checkLive()
        try anchor.check()
        return result.sorted { $0.recordingID.uuidString < $1.recordingID.uuidString }
    }

    /// Find exactly one retained set. No namespace creation or adoption of
    /// pending revisions. Callers must reauthorize before exporting any bytes.
    public static func retainedBinding(base: URL, recordingID: UUID,
                                       current: OwnerChannelSnapshot) throws -> VideoMotionBinding? {
        guard current.authority != nil, !current.motionAccessBlocked else { throw OwnerPracticeError.staleAuthority }
        let anchor = try OwnerBundleAnchor(base)
        guard let store = try existingForDeletion(base: base) else {
            try anchor.check()
            guard try !exists(markerName, in: anchor.fd), try !exists(directoryName, in: anchor.fd) else {
                throw VideoMotionError.integrity
            }
            return nil
        }
        defer { store.close() }
        let names = try AnnotationFiles.names(store.directoryFD, limit: 2_048)
        let checked = try store.rootAdmission(names, readOnly: true)
        guard let binding = checked.byRecordingID[recordingID] else {
            guard try store.recordingEvidence(recordingID, names: names, checked: checked) == .absent else {
                throw VideoMotionError.integrity
            }
            try store.checkLive()
            try anchor.check()
            return nil
        }
        try binding.requireRetainedAccess(current)
        try store.requireNotRetired(binding)
        guard try OwnerPracticeDeletion.status(base: base, practiceID: binding.practiceID) == nil else {
            throw VideoMotionError.retired
        }
        try store.checkLive()
        try anchor.check()
        return binding
    }

    public enum RecordingEvidence: Equatable, Sendable { case present, absent, indeterminate }

    /// Denial evidence only. Never bootstrap a missing namespace or treat a
    /// failed inspection as proof that raw-only operations are safe.
    public static func retainedRecordingEvidence(base: URL, recordingID: UUID) -> RecordingEvidence {
        do {
            let baseAnchor = try OwnerBundleAnchor(base)
            guard let store = try existingForDeletion(base: base) else {
                try baseAnchor.check()
                guard try !exists(markerName, in: baseAnchor.fd), try !exists(directoryName, in: baseAnchor.fd)
                else { return .indeterminate }
                return .absent
            }
            defer { store.close() }
            let value = try store.recordingEvidence(recordingID)
            try store.checkLive()
            try baseAnchor.check()
            return value
        } catch { return .indeterminate }
    }

    private func recordingEvidence(_ id: UUID) throws -> RecordingEvidence {
        let names = try AnnotationFiles.names(directoryFD, limit: 2_048)
        // The shared scanner validates every revision, root entry, linked
        // reservation, retirement marker and session node before classification.
        let checked = try rootAdmission(names, readOnly: true)
        return try recordingEvidence(id, names: names, checked: checked)
    }

    private func recordingEvidence(_ id: UUID, names: [String], checked: RootAdmission) throws -> RecordingEvidence {
        if names.contains("recording-" + id.uuidString.lowercased()) { return .present }
        let unresolved = checked.unresolved.filter { $0.hasPrefix(".used-") }
        guard !unresolved.isEmpty || names.contains(where: { $0.hasPrefix("retired-") }) else { return .absent }
        var retired: [UUID: Retirement] = [:]
        var byDigest: [String: UUID] = [:]
        for name in names {
            if name.hasPrefix("retired-") {
                let value: Retirement = try OwnerCanonical.decode(Self.required(name, directory: directoryFD, limit: 4_096),
                    domain: "PSLVideoMotionRetirement1", limit: 4_096)
                retired[value.practiceID] = value
            } else if name.hasPrefix("recording-") {
                let bytes = try Self.required(name, directory: directoryFD, limit: 64)
                guard let uuid = UUID(uuidString: String(name.dropFirst(10))), let hash = String(data: bytes, encoding: .utf8),
                      byDigest.updateValue(uuid, forKey: hash) == nil else { throw VideoMotionError.integrity }
            }
        }
        guard !retired.isEmpty else { return .indeterminate }
        return try OwnerPracticeDeletion.withRetiredVideoProofs(base: baseURL, practices: Set(retired.keys)) { proofs in
            guard Set(proofs.keys) == Set(retired.keys) else { return .indeterminate }
            var requiredWitnesses = Set<String>()
            for (practice, proof) in proofs {
                let (command, ids, targets) = proof
                guard let stamp = retired[practice], stamp.operationID == command.operationID,
                      stamp.ownerID == command.ownerID, stamp.phoneEpoch == command.phoneInstallationEpoch,
                      stamp.watchEpoch == command.watchInstallationEpoch else { return .indeterminate }
                for target in targets where target.path.first == Self.directoryName {
                    guard target.path.count == 2, target.directory, !target.preserve, !ids.contains(id),
                          requiredWitnesses.insert(".used-" + target.path[1]).inserted else { return .indeterminate }
                }
            }
            guard requiredWitnesses == unresolved else { return .indeterminate }
            var covered = Set<UUID>()
            for name in unresolved {
                let bytes = try Self.required(name, directory: directoryFD, limit: 4_096)
                guard bytes != Data("pending\n".utf8) else { return .indeterminate }
                let marker: SessionWitness = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionSessionWitness1", limit: 4_096)
                guard let recording = byDigest[marker.bindingDigest], covered.insert(recording).inserted else { return .indeterminate }
                let path = [Self.directoryName, marker.sessionID.uuidString.lowercased()]
                var matches = 0
                for (practice, proof) in proofs {
                    let (command, ids, targets) = proof
                    guard let stamp = retired[practice], stamp.operationID == command.operationID,
                          stamp.ownerID == command.ownerID, stamp.phoneEpoch == command.phoneInstallationEpoch,
                          stamp.watchEpoch == command.watchInstallationEpoch, ids.contains(recording) else { continue }
                    for target in targets where target.path == path && target.directory && !target.preserve &&
                        target.node.device == marker.directory.device && target.node.inode == marker.directory.inode {
                        matches += 1
                    }
                }
                guard matches == 1 else { return .indeterminate }
            }
            try checkLive()
            return .absent
        }
    }

    /// Checked identity inventory only. This deliberately bypasses the read tombstone;
    /// it grants no playback, export, recovery or publication access to retained content.
    func deletionInventory(practiceID: UUID, authority: OwnerPracticeIdentity) throws -> [VideoMotionBinding] {
        try checkLive()
        var result: [VideoMotionBinding] = []
        for name in try AnnotationFiles.names(directoryFD, limit: 2_048) {
            if let id = UUID(uuidString: name), name == id.uuidString.lowercased() {
                let directory = try AnnotationFiles.directory(name, parent: directoryFD, create: false)
                defer { Darwin.close(directory) }
                let first = try VideoMotionSession.decode(Self.required(Self.revisionName(1), directory: directory,
                                                                        limit: VideoMotionSession.maximumBytes))
                guard first.binding.sessionID == id else { throw VideoMotionError.integrity }
                let checked = try openSession(first.binding, forDeletion: true); defer { Darwin.close(checked) }
                guard try Self.node(checked, directory: true) == Self.node(directory, directory: true) else {
                    throw VideoMotionError.integrity
                }
                _ = try load(first.binding, directory: checked)
                if first.binding.practiceID == practiceID {
                    try first.binding.requireSameOwner(authority); result.append(first.binding)
                }
            } else if name == ".lease" || name.hasPrefix(".used-") || name.hasPrefix("recording-") || name.hasPrefix("retired-") {
                // Content-free identity reservations survive deletion and cannot be reused.
                let bytes = try Self.required(name, directory: directoryFD, limit: 4_096)
                if name.hasPrefix("recording-") {
                    guard let id = UUID(uuidString: String(name.dropFirst(10))), name == "recording-" + id.uuidString.lowercased(),
                          let value = String(data: bytes, encoding: .utf8), VideoMotionValidation.digest(value) else {
                        throw VideoMotionError.integrity
                    }
                } else if name.hasPrefix(".used-") {
                    guard let id = UUID(uuidString: String(name.dropFirst(6))), name == ".used-" + id.uuidString.lowercased() else {
                        throw VideoMotionError.integrity
                    }
                    if bytes != Data("pending\n".utf8) {
                        let marker: SessionWitness = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionSessionWitness1", limit: 4_096)
                        guard marker.schemaVersion == 1, marker.sessionID == id, VideoMotionValidation.digest(marker.bindingDigest) else {
                            throw VideoMotionError.integrity
                        }
                    }
                } else if name.hasPrefix("retired-") {
                    let marker: Retirement = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionRetirement1", limit: 4_096)
                    guard marker.schemaVersion == 1, name == "retired-" + marker.practiceID.uuidString.lowercased() + ".json" else {
                        throw VideoMotionError.integrity
                    }
                }
            } else { throw VideoMotionError.integrity }
        }
        try checkLive()
        guard Set(result.map(\.recordingID)).count == result.count else { throw VideoMotionError.integrity }
        return result.sorted { $0.sessionID.uuidString < $1.sessionID.uuidString }
    }

    /// Called only after the checked inventory/command is durably fixed. The identity-only
    /// fence remains verifiable on retry after all session payloads have been removed.
    func retireForDeletion(practiceID: UUID, authority: OwnerPracticeIdentity, operationID: UUID,
                           binding: VideoMotionBinding? = nil) throws {
        try checkLive()
        let name = "retired-" + practiceID.uuidString.lowercased() + ".json"
        if let bytes = try AnnotationFiles.read(name, directory: directoryFD, limit: 4_096) {
            let existing: Retirement = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionRetirement1", limit: 4_096)
            guard existing.schemaVersion == 1, existing.practiceID == practiceID, existing.ownerID == authority.ownerID,
                  existing.phoneEpoch == authority.phoneInstallationEpoch, existing.watchEpoch == authority.watchInstallationEpoch else {
                throw VideoMotionError.integrity
            }
            return
        }
        let names = try AnnotationFiles.names(directoryFD, limit: 2_048)
        guard names.count <= 2_046 else { throw VideoMotionError.capacity }
        if let binding {
            guard binding.practiceID == practiceID else { throw VideoMotionError.integrity }
            try binding.requireSameOwner(authority)
        }
        // Every new marker requires a complete checked inventory. Reservation credit
        // bypasses only the conservative headroom calculation, never identity checks.
        let admission = try rootAdmission(names)
        if let existing = admission.practices[practiceID] {
            try existing.requireSameOwner(authority)
        }
        let attributed = try binding.map { try consumesReservation($0) } ?? false
        if !attributed, admission.practices[practiceID] == nil {
            guard admission.obligations <= 2_046 - names.count else { throw VideoMotionError.capacity }
        }
        let marker = Retirement(schemaVersion: 1, ownerID: authority.ownerID, phoneEpoch: authority.phoneInstallationEpoch,
            watchEpoch: authority.watchInstallationEpoch, practiceID: practiceID, operationID: operationID)
        do {
            try AnnotationFiles.publish(OwnerCanonical.encode(marker, domain: "PSLVideoMotionRetirement1", limit: 4_096),
                                        name: name, directory: directoryFD, replace: false)
            try checkLive()
        } catch { poisoned = true; throw error }
    }

    /// For native media integration. The caller must retain this exclusive store and serialize file work.
    /// Returning a path is not a capture, playback, export, or deletion authorization.
    public func sessionDirectoryURL(_ binding: VideoMotionBinding) throws -> URL {
        let session = try openSession(binding); Darwin.close(session)
        return directoryURL.appendingPathComponent(binding.sessionID.uuidString.lowercased(), isDirectory: true)
    }

    /// Export must pin the identities already owned by this Store before creating output.
    func exportDirectoryNodes(_ binding: VideoMotionBinding) throws -> [OwnerBundleNode] {
        let session = try openSession(binding); defer { Darwin.close(session) }
        let nodes = try [OwnerBundleNode(fd: baseFD, directory: true),
                         OwnerBundleNode(fd: directoryFD, directory: true),
                         OwnerBundleNode(fd: session, directory: true)]
        try checkLive()
        return nodes
    }

    public func beginMedia(_ binding: VideoMotionBinding, authority: OwnerPracticeIdentity,
                           configuration: VideoMotionMediaConfiguration, generation: UUID) throws -> VideoMotionMediaManifest {
        try binding.requireCurrent(authority)
        let manifest = try VideoMotionMediaManifest(binding: binding, generation: generation, configuration: configuration)
        let session = try openSession(binding); defer { Darwin.close(session) }
        let staging = try AnnotationFiles.directory("staging", parent: session, create: false); defer { Darwin.close(staging) }
        guard try !Self.exists("media", in: staging), try !Self.exists("media-index", in: staging),
              try !Self.exists(".media-witness", in: staging) else { throw VideoMotionError.conflict }
        let media = try AnnotationFiles.directory("media", parent: staging, create: true); defer { Darwin.close(media) }
        let index = try AnnotationFiles.directory("media-index", parent: staging, create: true); defer { Darwin.close(index) }
        let witness = MediaWitness(bindingDigest: try binding.digest, media: try Self.node(media, directory: true),
                                   index: try Self.node(index, directory: true))
        try Self.exclusive(OwnerCanonical.encode(witness, domain: "PSLMediaWitness1", limit: 4_096),
                           name: ".media-witness", directory: staging)
        try protectMediaURL(rawMediaURL(binding))
        try protectMediaURL(rawMediaURL(binding).deletingLastPathComponent().appendingPathComponent("media-index"))
        try Self.requireMediaIndexSlot(index)
        try publishImmutable(manifest.encoded(), revision: 1, directory: index)
        return manifest
    }

    /// A checked path still needs this store's lease and serial executor for all
    /// native work. Native writers are the only callers allowed to create files.
    public func mediaDirectoryURL(_ binding: VideoMotionBinding) throws -> URL {
        let (media, index) = try openMedia(binding); Darwin.close(media); Darwin.close(index)
        return rawMediaURL(binding)
    }
    public func mediaOutputURL(_ binding: VideoMotionBinding, sequence: Int) throws -> URL {
        guard (0..<28).contains(sequence) else { throw VideoMotionError.capacity }
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        let name = VideoMotionMediaSegment.name(sequence, pending: true)
        guard try !Self.exists(name, in: media), try !Self.exists(VideoMotionMediaSegment.name(sequence), in: media),
              try !Self.exists(Self.receiptName(sequence), in: index) else { throw VideoMotionError.conflict }
        return rawMediaURL(binding).appendingPathComponent(name)
    }
    public func publishMediaReceipt(_ receipt: VideoMotionMediaReceipt, binding: VideoMotionBinding) throws {
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        let name = VideoMotionMediaSegment.name(receipt.sequence, pending: true)
        guard try Self.exists(name, in: media) else { throw VideoMotionError.integrity }
        try Self.requireMediaIndexSlot(index)
        let receiptName = Self.receiptName(receipt.sequence)
        // Reject duplicates before staging. The final exclusive rename also covers races.
        guard try !Self.exists(receiptName, in: index) else { throw VideoMotionError.conflict }
        try publishImmutable(receipt.encoded(), name: receiptName, directory: index)
    }
    /// File witnesses name only sealed, receipt-verified media. The owner of
    /// this exclusive Store rechecks the witness immediately before handing
    /// the URL to AVFoundation. No independent temporary movie is needed.
    public struct PlaybackFile: Sendable {
        fileprivate let url: URL
        fileprivate let identity: VideoMotionMediaFile
        public let sequence: Int

        public func checkedURL() throws -> URL {
            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_nlink == 1, Int64(info.st_dev) == identity.device,
                  info.st_ino == identity.inode, info.st_size == identity.byteCount,
                  Int64(info.st_mtimespec.tv_sec) == identity.modifiedSeconds,
                  Int64(info.st_mtimespec.tv_nsec) == identity.modifiedNanoseconds else {
                throw VideoMotionError.integrity
            }
            return url
        }
    }

    public func playbackMedia(_ binding: VideoMotionBinding, current: OwnerChannelSnapshot,
                              checkAccess: () throws -> Void) throws -> (VideoMotionMediaManifest, [PlaybackFile]) {
        try binding.requireRetainedAccess(current)
        let (media, index) = try openMedia(binding)
        defer { Darwin.close(media); Darwin.close(index) }
        let directory = rawMediaURL(binding)
        var verified: [PlaybackFile] = []
        let manifest = try loadMedia(binding, media: media, index: index, checkAccess: checkAccess) { sequence, identity in
            verified.append(.init(url: directory.appendingPathComponent(identity.fileName),
                                  identity: identity, sequence: sequence))
        }
        try checkAccess()
        guard manifest.state != .recording, !verified.isEmpty else { throw VideoMotionError.busy }
        return (manifest, verified)
    }

    public func readMedia(_ binding: VideoMotionBinding, current: OwnerChannelSnapshot,
                          checkAccess: () throws -> Void = {}) throws -> VideoMotionMediaManifest {
        try binding.requireRetainedAccess(current)
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        return try loadMedia(binding, media: media, index: index, checkAccess: checkAccess)
    }
    public func publishMedia(_ manifest: VideoMotionMediaManifest, binding: VideoMotionBinding, expectedDigest: String,
                             checkAccess: () throws -> Void = {},
                             withPublication: (_ rename: () throws -> Void) throws -> Void = { try $0() }) throws {
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        let previous = try loadMedia(binding, media: media, index: index, checkAccess: checkAccess)
        guard try previous.digest == expectedDigest else { throw VideoMotionError.conflict }
        try manifest.requireSuccessor(of: previous)
        for segment in manifest.segments where !previous.segments.contains(where: { $0.sequence == segment.sequence }) {
            try validateSegment(segment, media: media, index: index, checkAccess: checkAccess)
        }
        try requireNotRetired(binding); try checkLive()
        try Self.requireMediaIndexSlot(index)
        try publishImmutable(manifest.encoded(), revision: manifest.revision, directory: index,
                             withPublication: withPublication)
        try requireNotRetired(binding); try checkLive()
    }
    public func inspectMediaFile(_ binding: VideoMotionBinding, sequence: Int,
                                 checkAccess: () throws -> Void = {}) throws -> VideoMotionMediaFile {
        guard (0..<28).contains(sequence) else { throw VideoMotionError.capacity }
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        let final = VideoMotionMediaSegment.name(sequence), pending = VideoMotionMediaSegment.name(sequence, pending: true)
        let finalExists = try Self.exists(final, in: media), pendingExists = try Self.exists(pending, in: media)
        guard finalExists != pendingExists else { throw VideoMotionError.integrity }
        return try Self.mediaHash(finalExists ? final : pending, directory: media, checkAccess: checkAccess)
    }
    public func sealMediaFile(_ binding: VideoMotionBinding, sequence: Int,
                              verifiedIdentity: VideoMotionMediaFile, checkAccess: () throws -> Void = {},
                              withPublication: (_ rename: () throws -> Void) throws -> Void = { try $0() }) throws -> VideoMotionMediaFile {
        guard (0..<28).contains(sequence) else { throw VideoMotionError.capacity }
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        _ = try VideoMotionMediaReceipt.decode(Self.required(Self.receiptName(sequence), directory: index, limit: 16_384))
        let final = VideoMotionMediaSegment.name(sequence), pending = VideoMotionMediaSegment.name(sequence, pending: true)
        let finalExists = try Self.exists(final, in: media), pendingExists = try Self.exists(pending, in: media)
        guard finalExists != pendingExists else { throw VideoMotionError.integrity }
        let source = finalExists ? final : pending
        let facts = try Self.mediaHash(source, directory: media, checkAccess: checkAccess)
        guard facts == verifiedIdentity else { throw VideoMotionError.integrity }
        try protectMediaURL(rawMediaURL(binding).appendingPathComponent(source))
        try checkLive(); try requireNotRetired(binding)
        if pendingExists {
            var sealed = false
            try withPublication {
                guard !sealed else { throw VideoMotionError.conflict }
                guard renameatx_np(media, pending, media, final, UInt32(RENAME_EXCL)) == 0 else { throw AnnotationFiles.error("seal media segment") }
                sealed = true
            }
            guard sealed else { throw VideoMotionError.conflict }
        }
        try AnnotationFiles.sync(media)
        let verified = try Self.mediaHash(final, directory: media, checkAccess: checkAccess)
        guard facts.matchesIdentityAndBytes(verified) else { throw VideoMotionError.integrity }
        return verified
    }

    /// A live writer can leave an output before its first receipt. Inventory every
    /// retained name, including nonplayable bytes, under the original media witness.
    /// Only a last, unreceipted, zero-byte pending output has no bytes to copy.
    public func mediaRecoveryInventory(_ binding: VideoMotionBinding, current: OwnerChannelSnapshot) throws
        -> (names: [String], emptyTail: (name: String, gap: VideoMotionMediaGap)?) {
        try binding.requireRetainedAccess(current)
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        let names = try AnnotationFiles.names(media, limit: 56)
        for sequence in (0..<28).reversed() {
            let final = VideoMotionMediaSegment.name(sequence), pending = VideoMotionMediaSegment.name(sequence, pending: true)
            guard names.contains(final) || names.contains(pending) else { continue }
            guard names.contains(pending), !names.contains(final),
                  try !Self.exists(Self.receiptName(sequence), in: index) else { break }
            let (fd, size) = try AnnotationFiles.openFile(pending, directory: media)
            defer { Darwin.close(fd) }
            guard size == 0 else { break }
            let gap = try VideoMotionMediaGap(reason: "Interrupted recording, unknown active tail. Empty \(pending) omitted.")
            return (names, (pending, gap))
        }
        return (names, nil)
    }

    public func mediaRecoveryCandidates(_ binding: VideoMotionBinding) throws -> [VideoMotionMediaRecoveryCandidate] {
        let (media, index) = try openMedia(binding); defer { Darwin.close(media); Darwin.close(index) }
        var result: [VideoMotionMediaRecoveryCandidate] = []
        for sequence in 0..<28 {
            let final = VideoMotionMediaSegment.name(sequence), pending = VideoMotionMediaSegment.name(sequence, pending: true)
            let finalExists = try Self.exists(final, in: media), pendingExists = try Self.exists(pending, in: media)
            guard !(finalExists && pendingExists) else { throw VideoMotionError.integrity }
            if let bytes = try AnnotationFiles.read(Self.receiptName(sequence), directory: index, limit: 16_384), finalExists || pendingExists {
                let receipt = try VideoMotionMediaReceipt.decode(bytes)
                guard receipt.sequence == sequence else { throw VideoMotionError.integrity }
                result.append(.init(sequence: sequence, receipt: receipt,
                    url: rawMediaURL(binding).appendingPathComponent(finalExists ? final : pending)))
            }
        }
        return result
    }
    private func rawMediaURL(_ binding: VideoMotionBinding) -> URL {
        directoryURL.appendingPathComponent(binding.sessionID.uuidString.lowercased()).appendingPathComponent("staging/media", isDirectory: true)
    }
    private func protectMediaURL(_ url: URL) throws {
        var url = url, values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        #if os(iOS) || os(watchOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
        #endif
    }
    private func openMedia(_ binding: VideoMotionBinding) throws -> (Int32, Int32) {
        let session = try openSession(binding); defer { Darwin.close(session) }
        let staging = try AnnotationFiles.directory("staging", parent: session, create: false); defer { Darwin.close(staging) }
        let bytes = try Self.required(".media-witness", directory: staging, limit: 4_096)
        let marker: MediaWitness = try OwnerCanonical.decode(bytes, domain: "PSLMediaWitness1", limit: 4_096)
        let media = try AnnotationFiles.directory("media", parent: staging, create: false)
        do {
            let index = try AnnotationFiles.directory("media-index", parent: staging, create: false)
            do {
                guard try marker.bindingDigest == binding.digest, try Self.node(media, directory: true) == marker.media,
                      try Self.node(index, directory: true) == marker.index else { throw VideoMotionError.integrity }
                for name in try AnnotationFiles.names(media, limit: 56) {
                    guard (0..<28).contains(where: { name == VideoMotionMediaSegment.name($0) || name == VideoMotionMediaSegment.name($0, pending: true) })
                    else { throw VideoMotionError.integrity }
                    let (fd, count) = try AnnotationFiles.openFile(name, directory: media); Darwin.close(fd)
                    guard count <= 536_870_912 else { throw VideoMotionError.capacity }
                }
                return (media, index)
            } catch { Darwin.close(index); throw error }
        } catch { Darwin.close(media); throw error }
    }
    private func loadMedia(_ binding: VideoMotionBinding, media: Int32, index: Int32,
                           checkAccess: () throws -> Void = {},
                           verified: (Int, VideoMotionMediaFile) -> Void = { _, _ in }) throws -> VideoMotionMediaManifest {
        let names = try AnnotationFiles.names(index, limit: 188)
        var revisionNames: [String] = []
        for name in names {
            if name.hasPrefix("revision-") { revisionNames.append(name) }
            else if (0..<28).contains(where: { name == Self.receiptName($0) }) {
                _ = try VideoMotionMediaReceipt.decode(Self.required(name, directory: index, limit: 16_384))
            } else if name.hasPrefix(".pending-"), UUID(uuidString: String(name.dropFirst(9))) != nil {
                let (fd, count) = try AnnotationFiles.openFile(name, directory: index); Darwin.close(fd)
                guard count <= VideoMotionMediaManifest.maximumBytes else { throw VideoMotionError.capacity }
            } else { throw VideoMotionError.integrity }
        }
        guard !revisionNames.isEmpty, revisionNames.count <= 96 else { throw VideoMotionError.integrity }
        var previous: VideoMotionMediaManifest?
        for (offset, name) in revisionNames.enumerated() {
            guard name == Self.revisionName(offset + 1) else { throw VideoMotionError.integrity }
            let value = try VideoMotionMediaManifest.decode(Self.required(name, directory: index, limit: VideoMotionMediaManifest.maximumBytes))
            guard value.revision == offset + 1, try value.bindingDigest == binding.digest else { throw VideoMotionError.integrity }
            if let previous { try value.requireSuccessor(of: previous) }
            previous = value
        }
        guard let previous else { throw VideoMotionError.integrity }
        for segment in previous.segments {
            try checkAccess()
            let identity = try validateSegment(segment, media: media, index: index, checkAccess: checkAccess)
            verified(segment.sequence, identity)
        }
        try AnnotationFiles.sync(index); try checkLive(); try requireNotRetired(binding)
        return previous
    }
    @discardableResult
    private func validateSegment(_ segment: VideoMotionMediaSegment, media: Int32, index: Int32,
                                 checkAccess: () throws -> Void = {}) throws -> VideoMotionMediaFile {
        let receipt = try VideoMotionMediaReceipt.decode(Self.required(Self.receiptName(segment.sequence), directory: index, limit: 16_384))
        guard receipt == segment.receipt else { throw VideoMotionError.integrity }
        let facts = try Self.mediaHash(segment.fileName, directory: media, checkAccess: checkAccess)
        guard facts.sha256 == segment.sha256, facts.byteCount == segment.byteCount else { throw VideoMotionError.integrity }
        return facts
    }
    private static func receiptName(_ sequence: Int) -> String { String(format: "receipt-%04d.json", sequence) }
    private static func mediaHash(_ name: String, directory: Int32,
                                  checkAccess: () throws -> Void = {}) throws -> VideoMotionMediaFile {
        let (fd, count) = try AnnotationFiles.openFile(name, directory: directory); defer { Darwin.close(fd) }
        guard count > 0, count <= 536_870_912 else { throw VideoMotionError.integrity }
        let identity = try Self.node(fd)
        var before = stat(), after = stat()
        guard fstat(fd, &before) == 0 else { throw VideoMotionError.integrity }
        var hasher = SHA256(), buffer = [UInt8](repeating: 0, count: 65_536), total = 0
        while true {
            try checkAccess()
            let amount = Darwin.read(fd, &buffer, buffer.count)
            if amount < 0 && errno == EINTR { continue }
            guard amount >= 0 else { throw AnnotationFiles.error("hash media") }
            if amount == 0 { break }
            total += amount; guard total <= count else { throw VideoMotionError.integrity }
            hasher.update(data: Data(buffer.prefix(amount)))
        }
        try AnnotationFiles.sync(fd)
        let (named, namedCount) = try AnnotationFiles.openFile(name, directory: directory); defer { Darwin.close(named) }
        guard total == count, namedCount == count, try Self.node(named) == identity, fstat(fd, &after) == 0,
              before.st_size == after.st_size, before.st_mtimespec.tv_sec == after.st_mtimespec.tv_sec,
              before.st_mtimespec.tv_nsec == after.st_mtimespec.tv_nsec else { throw VideoMotionError.integrity }
        return .init(fileName: name, sha256: hasher.finalize().map { String(format: "%02x", $0) }.joined(), byteCount: count,
                     device: identity.device, inode: identity.inode,
                     modifiedSeconds: Int64(after.st_mtimespec.tv_sec), modifiedNanoseconds: Int64(after.st_mtimespec.tv_nsec))
    }

    private func openSession(_ binding: VideoMotionBinding, forDeletion: Bool = false) throws -> Int32 {
        try checkLive(); try binding.validate()
        if !forDeletion { try requireNotRetired(binding) }
        let name = binding.sessionID.uuidString.lowercased()
        let bytes = try Self.required(".used-" + name, directory: directoryFD, limit: 4_096)
        let marker: SessionWitness = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionSessionWitness1", limit: 4_096)
        guard marker.schemaVersion == 1, marker.sessionID == binding.sessionID,
              try marker.bindingDigest == binding.digest else { throw VideoMotionError.integrity }
        let reservation = try Self.required("recording-" + binding.recordingID.uuidString.lowercased(),
                                            directory: directoryFD, limit: 64)
        guard reservation == Data(marker.bindingDigest.utf8) else { throw VideoMotionError.integrity }
        let session = try AnnotationFiles.directory(name, parent: directoryFD, create: false)
        do {
            guard try Self.node(session, directory: true) == marker.directory else { throw VideoMotionError.integrity }
            return session
        } catch { Darwin.close(session); throw error }
    }

    private func load(_ binding: VideoMotionBinding, directory: Int32, adoptRevision: Bool = true) throws -> VideoMotionSession {
        let names = try AnnotationFiles.names(directory, limit: VideoMotionSession.maximumRevisions + 65)
        var revisions: [String] = []
        for name in names {
            if name == "staging" {
                let staging = try AnnotationFiles.directory(name, parent: directory, create: false)
                Darwin.close(staging)
            } else if name.hasPrefix(".pending-"), UUID(uuidString: String(name.dropFirst(9))) != nil {
                let (fd, count) = try AnnotationFiles.openFile(name, directory: directory)
                Darwin.close(fd)
                guard count <= VideoMotionSession.maximumBytes else { throw VideoMotionError.capacity }
            } else if name.hasPrefix("revision-") { revisions.append(name) }
            else { throw VideoMotionError.integrity }
        }
        guard !revisions.isEmpty, revisions.count <= VideoMotionSession.maximumRevisions,
              names.contains("staging") else { throw VideoMotionError.integrity }
        var last: VideoMotionSession?
        for (offset, name) in revisions.enumerated() {
            guard name == Self.revisionName(offset + 1) else { throw VideoMotionError.integrity }
            let bytes = try Self.required(name, directory: directory, limit: VideoMotionSession.maximumBytes)
            let value = try VideoMotionSession.decode(bytes)
            guard value.binding == binding, value.revision == offset + 1 else { throw VideoMotionError.integrity }
            if let last { try value.requireSuccessor(of: last) }
            last = value
        }
        // A complete published revision whose directory sync was interrupted is durably adopted.
        // Unpublished temporary bytes are retained and are never promoted by this read.
        if adoptRevision { try AnnotationFiles.sync(directory) }
        guard let last else { throw VideoMotionError.integrity }
        return last
    }

    private func publishImmutable(_ bytes: Data, revision: Int, directory: Int32,
                                  withPublication: (_ rename: () throws -> Void) throws -> Void = { try $0() }) throws {
        try publishImmutable(bytes, name: Self.revisionName(revision), directory: directory,
                             withPublication: withPublication)
    }

    private func publishImmutable(_ bytes: Data, name: String, directory: Int32,
                                  withPublication: (_ rename: () throws -> Void) throws -> Void = { try $0() }) throws {
        try AnnotationFiles.safeName(name)
        let temporary = ".pending-" + UUID().uuidString
        let fd = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw AnnotationFiles.error("stage video metadata") }
        defer { Darwin.close(fd) }
        try AnnotationFiles.write(bytes, fd: fd); try AnnotationFiles.sync(fd)
        try failureInjector?(.temporarySynced)
        // Atomic no-overwrite publication avoids a crash leaving temporary/final hard links
        // to the same inode, which the strict single-link reader must reject.
        var published = false
        try withPublication {
            guard !published else { throw VideoMotionError.conflict }
            guard renameatx_np(directory, temporary, directory, name, UInt32(RENAME_EXCL)) == 0 else {
                throw AnnotationFiles.error("publish video metadata")
            }
            published = true
        }
        guard published else { throw VideoMotionError.conflict }
        try failureInjector?(.revisionPublished)
        try AnnotationFiles.sync(directory)
        try failureInjector?(.directorySynced)
    }

    private static func requireMediaIndexSlot(_ index: Int32) throws {
        // Keep historical reads at188; every retained pending name also consumes export capacity.
        guard try AnnotationFiles.names(index, limit: 188).count < 160 else { throw VideoMotionError.capacity }
    }

    private static func samePractice(_ lhs: VideoMotionBinding, _ rhs: VideoMotionBinding) -> Bool {
        let a = lhs.preparation.identity, b = rhs.preparation.identity
        return lhs.practiceID == rhs.practiceID && a.ownerID == b.ownerID
            && a.phoneEpoch == b.phoneEpoch && a.watchEpoch == b.watchEpoch
    }

    /// Identity evidence only. The video owner can already hold its exclusive
    /// lease, so do not open a second Store or adopt any revision during admission.
    static func admissionPractices(_ names: [String], directory: Int32, base: Int32,
                                   history: PracticeHistoryAdmission.History,
                                   owed: inout PracticeHistoryAdmission.Obligations) throws {
        let root: RootWitness = try OwnerCanonical.decode(required(markerName, directory: base, limit: 4096),
            domain: "PSLVideoMotionRoot1", limit: 4096)
        let (lease, _) = try AnnotationFiles.openFile(".lease", directory: directory)
        defer { Darwin.close(lease) }
        guard root.schemaVersion == 1, try root.base == node(base, directory: true),
              try root.directory == node(directory, directory: true), try root.lease == node(lease),
              try root.leaseDigest == RecordingChunkCodec.digest(required(".lease", directory: directory, limit: 256))
        else { throw VideoMotionError.integrity }

        var reservations: [UUID: String] = [:], witnesses: [UUID: SessionWitness] = [:]
        var retired: [UUID: Retirement] = [:], live: [UUID: VideoMotionBinding] = [:]
        for name in names where name != ".lease" {
            if let id = UUID(uuidString: name), name == id.uuidString.lowercased() {
                let session = try AnnotationFiles.directory(name, parent: directory, create: false)
                defer { Darwin.close(session) }
                let first = try VideoMotionSession.decode(required(revisionName(1), directory: session,
                                                                   limit: VideoMotionSession.maximumBytes))
                guard first.binding.sessionID == id else { throw VideoMotionError.integrity }
                live[id] = first.binding
            } else if name.hasPrefix("recording-") {
                guard let id = UUID(uuidString: String(name.dropFirst(10))), name == "recording-" + id.uuidString.lowercased(),
                      let digest = String(data: try required(name, directory: directory, limit: 64), encoding: .utf8),
                      VideoMotionValidation.digest(digest) else { throw VideoMotionError.integrity }
                reservations[id] = digest
            } else if name.hasPrefix(".used-") {
                let bytes = try required(name, directory: directory, limit: 4_096)
                if bytes == Data("pending\n".utf8) { owed.unknown += 1; continue }
                let marker: SessionWitness = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionSessionWitness1", limit: 4_096)
                guard marker.schemaVersion == 1, name == ".used-" + marker.sessionID.uuidString.lowercased(),
                      VideoMotionValidation.digest(marker.bindingDigest) else { throw VideoMotionError.integrity }
                witnesses[marker.sessionID] = marker
            } else if name.hasPrefix("retired-") {
                let marker: Retirement = try OwnerCanonical.decode(required(name, directory: directory, limit: 4096),
                    domain: "PSLVideoMotionRetirement1", limit: 4096)
                guard marker.schemaVersion == 1, name == "retired-" + marker.practiceID.uuidString.lowercased() + ".json"
                else { throw VideoMotionError.integrity }
                retired[marker.practiceID] = marker
            } else { throw VideoMotionError.integrity }
        }
        for (id, binding) in live {
            let digest = try binding.digest
            guard let marker = witnesses.removeValue(forKey: id), marker.bindingDigest == digest,
                  reservations.removeValue(forKey: binding.recordingID) == digest,
                  let original = try OwnerBundleNode.at(id.uuidString.lowercased(), parent: directory, directory: true),
                  original.device == marker.directory.device, original.inode == marker.directory.inode
            else { throw VideoMotionError.integrity }
            owed.ids.insert(binding.practiceID)
        }
        // Successful deletion keeps both immutable UUID reservations. Match
        // the original directory and operation before crediting either name.
        for (id, marker) in witnesses {
            guard let proof = history.sessions[id], proof.node.device == marker.directory.device,
                  proof.node.inode == marker.directory.inode, retired[proof.practice]?.operationID == proof.operation,
                  let match = reservations.first(where: {
                      $0.value == marker.bindingDigest && history.recordings[$0.key] == proof.practice
                  }) else { owed.unknown += 1; continue }
            reservations.removeValue(forKey: match.key)
        }
        owed.unknown += reservations.count
    }

    private struct RootAdmission {
        let practices: [UUID: VideoMotionBinding]
        let byRecordingID: [UUID: VideoMotionBinding]
        let obligations: Int
        let unresolved: Set<String>
    }

    private func rootAdmission(_ names: [String], readOnly: Bool = false) throws -> RootAdmission {
        var groups: [UUID: VideoMotionBinding] = [:], retired: [UUID: Retirement] = [:]
        var byRecordingID: [UUID: VideoMotionBinding] = [:]
        var reservations = Set<String>(), accounted = Set<String>()
        for name in names {
            if name == ".lease" { continue }
            if let id = UUID(uuidString: name), name == id.uuidString.lowercased() {
                let directory = try AnnotationFiles.directory(name, parent: directoryFD, create: false)
                defer { Darwin.close(directory) }
                let first = try VideoMotionSession.decode(Self.required(Self.revisionName(1), directory: directory,
                    limit: VideoMotionSession.maximumBytes))
                let binding = first.binding
                guard binding.sessionID == id else { throw VideoMotionError.integrity }
                let checked = try openSession(binding, forDeletion: true); defer { Darwin.close(checked) }
                guard try Self.node(directory, directory: true) == Self.node(checked, directory: true) else {
                    throw VideoMotionError.integrity
                }
                _ = try load(binding, directory: checked, adoptRevision: !readOnly)
                if let existing = groups[binding.practiceID], !Self.samePractice(existing, binding) {
                    throw VideoMotionError.integrity
                }
                guard byRecordingID.updateValue(binding, forKey: binding.recordingID) == nil else {
                    throw VideoMotionError.integrity
                }
                groups[binding.practiceID] = binding
                accounted.insert(".used-" + name)
                accounted.insert("recording-" + binding.recordingID.uuidString.lowercased())
            } else if name.hasPrefix("recording-") {
                guard let id = UUID(uuidString: String(name.dropFirst(10))),
                      name == "recording-" + id.uuidString.lowercased(),
                      let digest = String(data: try Self.required(name, directory: directoryFD, limit: 64), encoding: .utf8),
                      VideoMotionValidation.digest(digest) else { throw VideoMotionError.integrity }
                reservations.insert(name)
            } else if name.hasPrefix(".used-") {
                guard let id = UUID(uuidString: String(name.dropFirst(6))),
                      name == ".used-" + id.uuidString.lowercased() else { throw VideoMotionError.integrity }
                let bytes = try Self.required(name, directory: directoryFD, limit: 4_096)
                if bytes != Data("pending\n".utf8) {
                    let marker: SessionWitness = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionSessionWitness1", limit: 4_096)
                    guard marker.schemaVersion == 1, marker.sessionID == id,
                          VideoMotionValidation.digest(marker.bindingDigest) else { throw VideoMotionError.integrity }
                }
                reservations.insert(name)
            } else if name.hasPrefix("retired-") {
                let marker: Retirement = try OwnerCanonical.decode(Self.required(name, directory: directoryFD, limit: 4_096),
                    domain: "PSLVideoMotionRetirement1", limit: 4_096)
                guard marker.schemaVersion == 1, name == "retired-" + marker.practiceID.uuidString.lowercased() + ".json" else {
                    throw VideoMotionError.integrity
                }
                retired[marker.practiceID] = marker
            } else { throw VideoMotionError.integrity }
        }
        for (id, binding) in groups {
            if let marker = retired[id] {
                guard marker.matches(binding) else { throw VideoMotionError.integrity }
                groups.removeValue(forKey: id)
            }
        }
        try checkLive()
        let unresolved = reservations.subtracting(accounted)
        return RootAdmission(practices: groups, byRecordingID: byRecordingID, obligations: groups.count + unresolved.count, unresolved: unresolved)
    }

    private func consumesReservation(_ binding: VideoMotionBinding) throws -> Bool {
        try binding.validate()
        let digest = try binding.digest, name = binding.sessionID.uuidString.lowercased()
        var attributed = false
        if let bytes = try AnnotationFiles.read("recording-" + binding.recordingID.uuidString.lowercased(),
                                                directory: directoryFD, limit: 64) {
            guard bytes == Data(digest.utf8) else { throw VideoMotionError.integrity }
            attributed = true
        }
        if let bytes = try AnnotationFiles.read(".used-" + name, directory: directoryFD, limit: 4_096),
           bytes != Data("pending\n".utf8) {
            let marker: SessionWitness = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionSessionWitness1", limit: 4_096)
            guard marker.schemaVersion == 1, marker.sessionID == binding.sessionID,
                  marker.bindingDigest == digest else { throw VideoMotionError.integrity }
            attributed = true
        }
        if try Self.exists(name, in: directoryFD) {
            let session = try openSession(binding, forDeletion: true); defer { Darwin.close(session) }
            _ = try load(binding, directory: session)
        }
        try checkLive()
        return attributed
    }

    private func retirementName(_ binding: VideoMotionBinding) -> String {
        "retired-" + binding.practiceID.uuidString.lowercased() + ".json"
    }
    private func requireNotRetired(_ binding: VideoMotionBinding) throws {
        if let bytes = try AnnotationFiles.read(retirementName(binding), directory: directoryFD, limit: 4_096) {
            let marker: Retirement = try OwnerCanonical.decode(bytes, domain: "PSLVideoMotionRetirement1", limit: 4_096)
            guard marker.matches(binding) else { throw VideoMotionError.integrity }
            throw VideoMotionError.retired
        }
    }

    private func checkLive() throws {
        guard !closed, !poisoned else { throw VideoMotionError.closed }
        do {
            let currentBase = try AnnotationFiles.root(baseURL)
            defer { Darwin.close(currentBase) }
            let currentDirectory = try AnnotationFiles.directory(Self.directoryName, parent: currentBase, create: false)
            defer { Darwin.close(currentDirectory) }
            let (currentLease, _) = try AnnotationFiles.openFile(".lease", directory: currentDirectory)
            defer { Darwin.close(currentLease) }
            guard try Self.node(currentBase, directory: true) == witness.base,
                  try Self.node(baseFD, directory: true) == witness.base,
                  try Self.node(currentDirectory, directory: true) == witness.directory,
                  try Self.node(directoryFD, directory: true) == witness.directory,
                  try Self.node(currentLease) == witness.lease, try Self.node(leaseFD) == witness.lease,
                  try Self.required(Self.markerName, directory: currentBase, limit: 4_096) == markerBytes,
                  try RecordingChunkCodec.digest(Self.required(".lease", directory: currentDirectory, limit: 256)) == witness.leaseDigest
            else { throw VideoMotionError.integrity }
        } catch { poisoned = true; throw error }
    }

    private static func revisionName(_ revision: Int) -> String { String(format: "revision-%06d.json", revision) }
    private static func node(_ fd: Int32, directory: Bool = false) throws -> Node {
        var value = stat()
        guard fstat(fd, &value) == 0,
              value.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
              directory ? value.st_nlink > 0 : value.st_nlink == 1 else { throw VideoMotionError.integrity }
        return Node(device: Int64(value.st_dev), inode: UInt64(value.st_ino))
    }
    private static func exists(_ name: String, in directory: Int32) throws -> Bool {
        try AnnotationFiles.safeName(name)
        var value = stat()
        if fstatat(directory, name, &value, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw AnnotationFiles.error("inspect video namespace") }
        return false
    }
    private static func required(_ name: String, directory: Int32, limit: Int) throws -> Data {
        guard let bytes = try AnnotationFiles.read(name, directory: directory, limit: limit) else { throw VideoMotionError.integrity }
        return bytes
    }
    private static func exclusive(_ bytes: Data, name: String, directory: Int32) throws {
        try AnnotationFiles.safeName(name)
        let fd = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw AnnotationFiles.error("reserve video identity") }
        defer { Darwin.close(fd) }
        try AnnotationFiles.write(bytes, fd: fd); try AnnotationFiles.sync(fd); try AnnotationFiles.sync(directory)
    }
}
