import CryptoKit
import Darwin
import Foundation

public enum OwnerPracticeDeletionStage: Sendable {
    case beforeIntent, intentPersisted, telemetryPrepared, videoRetired, receiptAcknowledgmentRemoved, rawRemoved, contextsRemoved, videoRemoved, beforeCompletion, acknowledgmentLocalComplete
}

public enum OwnerPracticeDeletionRejection: Error, Equatable, Sendable {
    case foreignScope
}

public struct OwnerPracticeDeletionCommand: Equatable, Sendable {
    public static let maximumWholePracticeRecordingIDs = 768
    private struct Body: Codable, Equatable, Sendable {
        let schemaVersion: Int
        let operationID: UUID, ownerID: UUID, phoneInstallationEpoch: UUID, watchInstallationEpoch: UUID, practiceID: UUID
        let recordingIDs: [UUID], revisionBytes: [Data], requester: String
    }
    private struct WholePracticeBody: Codable, Equatable, Sendable {
        let schemaVersion: Int
        let operationID: UUID, ownerID: UUID, phoneInstallationEpoch: UUID, watchInstallationEpoch: UUID, practiceID: UUID
        let recordingIDBytes: Data, requester: String
    }
    private let body: Body
    private let wholePracticeBody: WholePracticeBody?
    public var schemaVersion: Int { body.schemaVersion }
    public var operationID: UUID { body.operationID }
    public var ownerID: UUID { body.ownerID }
    public var phoneInstallationEpoch: UUID { body.phoneInstallationEpoch }
    public var watchInstallationEpoch: UUID { body.watchInstallationEpoch }
    public var practiceID: UUID { body.practiceID }
    public var recordingIDs: [UUID] { body.recordingIDs }
    public var requester: OwnerPracticeDevice { body.requester == "phone" ? .phone : .watch }
    public var revisions: [OwnerPracticeReceipt] { get throws {
        guard schemaVersion == 1 else { throw OwnerTelemetryError.integrity }
        return try body.revisionBytes.map(OwnerPracticeReceipt.decode)
    } }
    public init(operationID: UUID, authority: OwnerPracticeIdentity, practiceID: UUID,
                recordingIDs: [UUID], revisions: [OwnerPracticeReceipt], requester: OwnerPracticeDevice) throws {
        body = Body(schemaVersion: 1, operationID: operationID, ownerID: authority.ownerID,
            phoneInstallationEpoch: authority.phoneInstallationEpoch, watchInstallationEpoch: authority.watchInstallationEpoch,
            practiceID: practiceID, recordingIDs: recordingIDs.sorted { $0.uuidString < $1.uuidString },
            revisionBytes: try revisions.sorted { $0.revision < $1.revision }.map { try $0.encoded() },
            requester: requester == .phone ? "phone" : "watch")
        wholePracticeBody = nil
        try validate()
    }
    /// Whole-practice scope; IDs seed tombstones, not an assertion of peer inventory.
    /// Local ownership, exact ingress fencing and cleanup require a separate v2 executor.
    public static func wholePractice(operationID: UUID, authority: OwnerPracticeIdentity, practiceID: UUID,
                                     recordingIDs: [UUID], requester: OwnerPracticeDevice) throws -> Self {
        try Self(WholePracticeBody(schemaVersion: 2, operationID: operationID, ownerID: authority.ownerID,
            phoneInstallationEpoch: authority.phoneInstallationEpoch, watchInstallationEpoch: authority.watchInstallationEpoch,
            practiceID: practiceID, recordingIDBytes: OwnerPracticeDeletionIDs.pack(recordingIDs.sorted { $0.uuidString < $1.uuidString }),
            requester: requester == .phone ? "phone" : "watch"))
    }
    private init(_ body: Body) throws { self.body = body; wholePracticeBody = nil; try validate() }
    private init(_ value: WholePracticeBody) throws {
        let ids = try OwnerPracticeDeletionIDs.unpack(value.recordingIDBytes)
        guard value.schemaVersion == 2, ["phone", "watch"].contains(value.requester),
              value.phoneInstallationEpoch != value.watchInstallationEpoch else { throw OwnerTelemetryError.integrity }
        body = Body(schemaVersion: 2, operationID: value.operationID, ownerID: value.ownerID,
            phoneInstallationEpoch: value.phoneInstallationEpoch, watchInstallationEpoch: value.watchInstallationEpoch,
            practiceID: value.practiceID, recordingIDs: ids, revisionBytes: [], requester: value.requester)
        wholePracticeBody = value
        _ = try encoded()
        _ = try OwnerPracticeDeletionAcknowledgment(command: self, device: .phone)
    }
    private func validate() throws {
        guard body.schemaVersion == 1, ["phone", "watch"].contains(body.requester),
              phoneInstallationEpoch != watchInstallationEpoch, recordingIDs.count <= 20,
              Set(recordingIDs).count == recordingIDs.count,
              recordingIDs == recordingIDs.sorted(by: { $0.uuidString < $1.uuidString }),
              body.revisionBytes.count <= 20 else { throw OwnerTelemetryError.integrity }
        let receipts = try revisions
        guard Set(receipts.map(\.revision)).count == receipts.count,
              receipts.map(\.revision) == receipts.map(\.revision).sorted() else { throw OwnerTelemetryError.integrity }
        for receipt in receipts {
            guard receipt.practiceID == practiceID, receipt.scope.ownerID == ownerID,
                  receipt.scope.phoneInstallationEpoch == phoneInstallationEpoch,
                  receipt.scope.watchInstallationEpoch == watchInstallationEpoch,
                  Set(receipt.recordingIDs).isSubset(of: Set(recordingIDs)) else { throw OwnerTelemetryError.integrity }
        }
        _ = try encoded()
        // Every admitted command must also fit the same bounded wire when acknowledged.
        _ = try OwnerPracticeDeletionAcknowledgment(command: self, device: .phone)
    }
    public func encoded() throws -> Data {
        if let wholePracticeBody {
            return try OwnerCanonical.encode(wholePracticeBody, domain: "PSLOwnerPracticeDelete2", limit: 32_768)
        }
        return try OwnerCanonical.encode(body, domain: "PSLOwnerPracticeDelete1", limit: 32_768)
    }
    public static func decode(_ bytes: Data) throws -> Self {
        switch try OwnerPracticeDeletionIDs.version(bytes) {
        case 1:
            let body: Body = try OwnerCanonical.decode(bytes, domain: "PSLOwnerPracticeDelete1", limit: 32_768)
            return try Self(body)
        case 2:
            let body: WholePracticeBody = try OwnerCanonical.decode(bytes, domain: "PSLOwnerPracticeDelete2", limit: 32_768)
            return try Self(body)
        default: throw OwnerTelemetryError.integrity
        }
    }
    public func requireOwner(_ authority: OwnerPracticeIdentity) throws {
        guard authority.ownerID == ownerID, authority.phoneInstallationEpoch == phoneInstallationEpoch,
              authority.watchInstallationEpoch == watchInstallationEpoch else { throw OwnerTelemetryError.integrity }
    }
}

public struct OwnerPracticeDeletionAcknowledgment: Equatable, Sendable {
    public let command: OwnerPracticeDeletionCommand, device: OwnerPracticeDevice
    public let additionalRecordingIDs: [UUID]
    public var effectiveRecordingIDs: [UUID] {
        (command.recordingIDs + additionalRecordingIDs).sorted { $0.uuidString < $1.uuidString }
    }
    private struct Body: Codable { let schemaVersion: Int, commandBytes: Data, device: String }
    private struct WholePracticeBody: Codable {
        let schemaVersion: Int, commandBytes: Data, device: String, additionalRecordingIDBytes: Data
    }
    public init(command: OwnerPracticeDeletionCommand, device: OwnerPracticeDevice,
                additionalRecordingIDs: [UUID] = []) throws {
        guard command.schemaVersion == 2 || additionalRecordingIDs.isEmpty else { throw OwnerTelemetryError.integrity }
        if command.schemaVersion == 2 {
            guard command.recordingIDs.count + additionalRecordingIDs.count <= OwnerPracticeDeletionCommand.maximumWholePracticeRecordingIDs,
                  Set(additionalRecordingIDs).count == additionalRecordingIDs.count,
                  Set(command.recordingIDs).isDisjoint(with: additionalRecordingIDs) else { throw OwnerTelemetryError.integrity }
        }
        self.command = command; self.device = device
        self.additionalRecordingIDs = additionalRecordingIDs.sorted { $0.uuidString < $1.uuidString }
        _ = try encoded()
    }
    public func encoded() throws -> Data {
        if command.schemaVersion == 2 {
            return try OwnerCanonical.encode(WholePracticeBody(schemaVersion: 2, commandBytes: command.encoded(),
                device: device == .phone ? "phone" : "watch", additionalRecordingIDBytes: OwnerPracticeDeletionIDs.pack(additionalRecordingIDs)),
                domain: "PSLOwnerPracticeDeleteAck2", limit: 32_768)
        }
        return try OwnerCanonical.encode(Body(schemaVersion: 1, commandBytes: command.encoded(),
            device: device == .phone ? "phone" : "watch"), domain: "PSLOwnerPracticeDeleteAck1", limit: 32_768)
    }
    public static func decode(_ bytes: Data) throws -> Self {
        switch try OwnerPracticeDeletionIDs.version(bytes) {
        case 1:
            let body: Body = try OwnerCanonical.decode(bytes, domain: "PSLOwnerPracticeDeleteAck1", limit: 32_768)
            let command = try OwnerPracticeDeletionCommand.decode(body.commandBytes)
            guard body.schemaVersion == 1, command.schemaVersion == 1,
                  ["phone", "watch"].contains(body.device) else { throw OwnerTelemetryError.integrity }
            return try Self(command: command, device: body.device == "phone" ? .phone : .watch)
        case 2:
            let body: WholePracticeBody = try OwnerCanonical.decode(bytes, domain: "PSLOwnerPracticeDeleteAck2", limit: 32_768)
            let command = try OwnerPracticeDeletionCommand.decode(body.commandBytes)
            guard body.schemaVersion == 2, command.schemaVersion == 2,
                  ["phone", "watch"].contains(body.device) else { throw OwnerTelemetryError.integrity }
            let extras = try OwnerPracticeDeletionIDs.unpack(body.additionalRecordingIDBytes)
            return try Self(command: command, device: body.device == "phone" ? .phone : .watch, additionalRecordingIDs: extras)
        default: throw OwnerTelemetryError.integrity
        }
    }
}

/// RFC4122 bytes have a fixed order; neither native integer layout nor UUID text is on v2 wire.
private enum OwnerPracticeDeletionIDs {
    private struct Version: Decodable {
        struct Body: Decodable { let schemaVersion: Int }
        let body: Body
    }
    static func version(_ bytes: Data) throws -> Int {
        guard !bytes.isEmpty, bytes.count <= 32_768 else { throw OwnerTelemetryError.capacity }
        return try JSONDecoder().decode(Version.self, from: bytes).body.schemaVersion
    }
    static func pack(_ ids: [UUID]) throws -> Data {
        guard ids.count <= OwnerPracticeDeletionCommand.maximumWholePracticeRecordingIDs,
              Set(ids).count == ids.count, ids == ids.sorted(by: { $0.uuidString < $1.uuidString }) else {
            throw OwnerTelemetryError.integrity
        }
        var result = Data(); result.reserveCapacity(ids.count * 16)
        for id in ids { var value = id.uuid; withUnsafeBytes(of: &value) { result.append(contentsOf: $0) } }
        return result
    }
    static func unpack(_ data: Data) throws -> [UUID] {
        guard data.count.isMultiple(of: 16), data.count / 16 <= OwnerPracticeDeletionCommand.maximumWholePracticeRecordingIDs else {
            throw OwnerTelemetryError.integrity
        }
        let bytes = Array(data)
        let ids = stride(from: 0, to: bytes.count, by: 16).map { i in
            UUID(uuid: (bytes[i], bytes[i + 1], bytes[i + 2], bytes[i + 3], bytes[i + 4], bytes[i + 5],
                bytes[i + 6], bytes[i + 7], bytes[i + 8], bytes[i + 9], bytes[i + 10], bytes[i + 11],
                bytes[i + 12], bytes[i + 13], bytes[i + 14], bytes[i + 15]))
        }
        guard try pack(ids) == data else { throw OwnerTelemetryError.integrity }
        return ids
    }
}

public struct OwnerPracticeDeletionStatus: Equatable, Sendable {
    public let command: OwnerPracticeDeletionCommand
    public let localComplete: Bool, peerComplete: Bool
    public let effectiveRecordingIDs: [UUID]
    let localDevice: OwnerPracticeDevice?
    let peerAcknowledgmentBytes: Data?
    var wholePracticeRoleComplete: Bool {
        guard command.schemaVersion == 2, let localDevice else { return false }
        return localComplete && (localDevice != command.requester || peerComplete)
    }
    init(command: OwnerPracticeDeletionCommand, localComplete: Bool, peerComplete: Bool,
         effectiveRecordingIDs: [UUID]? = nil, localDevice: OwnerPracticeDevice? = nil,
         peerAcknowledgmentBytes: Data? = nil) {
        self.command = command; self.localComplete = localComplete; self.peerComplete = peerComplete
        self.effectiveRecordingIDs = effectiveRecordingIDs ?? command.recordingIDs
        self.localDevice = localDevice; self.peerAcknowledgmentBytes = peerAcknowledgmentBytes
    }
}

/// Run preflight and execution on the same serialized setup owner. Native
/// shutdown runs between them, without retaining a store or a worker lock.
public enum OwnerPracticeDeletionRequest: Sendable {
    case local(UUID)
    case incoming(OwnerPracticeDeletionCommand)
    case peer(OwnerPracticeDeletionAcknowledgment)

    public var practiceID: UUID {
        switch self {
        case .local(let id): id
        case .incoming(let command): command.practiceID
        case .peer(let ack): ack.command.practiceID
        }
    }

    public struct Result: Sendable {
        public let acknowledgment: OwnerPracticeDeletionAcknowledgment
        public let peerComplete: Bool
    }

    /// A completed local retry is a status read. It must not close a later
    /// practice, run removal a second time or change a completed result to busy.
    public func completedLocalReplay(base: URL, device: OwnerPracticeDevice, channel: PracticeSetupChannel,
                                     connectivity: RecordingConnectivity) throws -> Result? {
        guard case .local(let id) = self else { return nil }
        try connectivity.requirePracticeDeletionBase(base)
        guard let status = try OwnerPracticeDeletion.status(base: base, practiceID: id),
              status.command.schemaVersion == 2, status.command.requester == device,
              status.localDevice == device, status.localComplete, status.peerComplete else { return nil }
        guard let authority = try channel.readSnapshot().authority, let bytes = status.peerAcknowledgmentBytes else {
            throw OwnerPracticeBundleError.integrity
        }
        let peer = try OwnerPracticeDeletionAcknowledgment.decode(bytes)
        try status.command.requireOwner(authority)
        guard peer.command == status.command, peer.device != device, peer.effectiveRecordingIDs == status.effectiveRecordingIDs else {
            throw OwnerPracticeBundleError.integrity
        }
        let ack = try OwnerPracticeDeletionAcknowledgment(command: status.command, device: device,
            additionalRecordingIDs: peer.additionalRecordingIDs)
        return Result(acknowledgment: ack, peerComplete: true)
    }

    public func preflight(base: URL, channel: PracticeSetupChannel, connectivity: RecordingConnectivity) throws {
        try connectivity.requirePracticeDeletionBase(base)
        guard let authority = try channel.readSnapshot().authority else { throw OwnerPracticeBundleError.unavailable }
        switch self {
        case .local: return
        case .incoming(let command):
            guard [1, 2].contains(command.schemaVersion) else { throw OwnerPracticeBundleError.integrity }
            // Only a conclusive scope mismatch can release the ingress token.
            if command.schemaVersion == 2, command.ownerID != authority.ownerID ||
                command.phoneInstallationEpoch != authority.phoneInstallationEpoch ||
                command.watchInstallationEpoch != authority.watchInstallationEpoch {
                throw OwnerPracticeDeletionRejection.foreignScope
            }
            try command.requireOwner(authority)
        case .peer(let ack):
            try ack.command.requireOwner(authority)
            guard ack.command.schemaVersion == 2,
                  try OwnerPracticeDeletion.status(base: base, practiceID: practiceID)?.command == ack.command else {
                throw OwnerPracticeBundleError.integrity
            }
        }
    }

    public func execute(base: URL, device: OwnerPracticeDevice, channel: PracticeSetupChannel,
                        connectivity: RecordingConnectivity, fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil)
        throws -> Result {
        try connectivity.requirePracticeDeletionBase(base)
        guard let authority = try channel.readSnapshot().authority else { throw OwnerPracticeBundleError.unavailable }
        let selected: OwnerPracticeDeletionCommand
        switch self {
        case .peer(let ack):
            try ack.command.requireOwner(authority)
            try OwnerPracticeDeletion.acknowledgeWholePractice(ack, base: base, device: device,
                channel: channel, connectivity: connectivity, fault: fault)
            guard let status = try OwnerPracticeDeletion.status(base: base, practiceID: practiceID),
                  status.command == ack.command, status.localComplete, status.peerComplete,
                  status.effectiveRecordingIDs == ack.effectiveRecordingIDs,
                  try status.peerAcknowledgmentBytes == ack.encoded() else { throw OwnerPracticeBundleError.integrity }
            return Result(acknowledgment: ack, peerComplete: status.peerComplete)
        case .incoming(let command): selected = command
        case .local(let id):
            selected = try OwnerPracticeDeletion.status(base: base, practiceID: id)?.command ??
                OwnerPracticeDeletion.makeWholePracticeCommand(base: base, authority: authority, practiceID: id, requester: device)
        }
        guard selected.practiceID == practiceID else { throw OwnerPracticeBundleError.integrity }
        try selected.requireOwner(authority)
        let ack: OwnerPracticeDeletionAcknowledgment
        switch selected.schemaVersion {
        case 1:
            ack = try OwnerPracticeDeletion.perform(command: selected, base: base, device: device, channel: channel, fault: fault)
        case 2:
            ack = try OwnerPracticeDeletion.performWholePractice(command: selected, base: base, device: device,
                channel: channel, connectivity: connectivity, fault: fault)
        default: throw OwnerPracticeBundleError.integrity
        }
        guard let status = try OwnerPracticeDeletion.status(base: base, practiceID: practiceID),
              status.command == selected, status.localComplete, status.effectiveRecordingIDs == ack.effectiveRecordingIDs else {
            throw OwnerPracticeBundleError.integrity
        }
        return Result(acknowledgment: ack, peerComplete: status.peerComplete)
    }
}

/// Runs synchronously on the caller's existing channel owner. The durable intent
/// contains identities and owned relative paths only, never practice content.
public enum OwnerPracticeDeletion {
    public static let directoryName = "OwnerPracticeDeletionOperations-v1"
    public static func makeCommand(base: URL, authority: OwnerPracticeIdentity, practiceID: UUID,
                                   requester: OwnerPracticeDevice) throws -> OwnerPracticeDeletionCommand {
        if let retained = try status(base: base, practiceID: practiceID) {
            guard retained.command.schemaVersion == 1 else { throw OwnerTelemetryError.integrity }
            try retained.command.requireOwner(authority); return retained.command
        }
        let revisions = try OwnerPracticeTransferInventory.snapshots(base: base).filter { $0.receipt.practiceID == practiceID }.map(\.receipt)
        let known = Set(revisions.flatMap(\.recordingIDs))
        let candidate = try OwnerPracticeDeletionCommand(operationID: UUID(), authority: authority, practiceID: practiceID,
            recordingIDs: Array(known), revisions: revisions, requester: requester)
        let video = try VideoMotionStore.existingForDeletion(base: base); defer { video?.close() }
        let receipts = try OwnerPracticeReceiptStore(base: base), publication = try receipts.acquirePublicationLease()
        defer { withExtendedLifetime(publication) {} }
        try OwnerPracticeBundle.recoverEmptyStages(in: receipts, holding: publication)
        let discovered = try inventory(command: candidate, base: base, receipts: receipts, holding: publication,
            authority: authority, video: video, requireExact: false)
        return try .init(operationID: candidate.operationID, authority: authority, practiceID: practiceID,
            recordingIDs: Array(discovered.recordingIDs), revisions: revisions, requester: requester)
    }
    struct Target: Codable { let path: [String], node: OwnerBundleNode; let directory: Bool, preserve: Bool }
    private struct Intent: Codable {
        let schemaVersion: Int, commandBytes: Data, device: OwnerPracticeDevice
        let targets: [Target], telemetry: Bool
        var localComplete: Bool, peerComplete: Bool
        var command: OwnerPracticeDeletionCommand { get throws { try .decode(commandBytes) } }
    }
    private final class Ledger {
        let anchor: OwnerBundleAnchor, fd: Int32, node: OwnerBundleNode
        private struct Identity: Codable { let schemaVersion: Int, base: OwnerBundleNode, directory: OwnerBundleNode }
        init(_ base: URL, existingOnly: Bool = false) throws {
            anchor = try OwnerBundleAnchor(base)
            let created = !existingOnly && mkdirat(anchor.fd, directoryName, 0o700) == 0
            guard existingOnly || created || errno == EEXIST else { throw AnnotationFiles.error("create deletion ledger") }
            fd = try AnnotationFiles.directory(directoryName, parent: anchor.fd, create: false)
            do {
                node = try OwnerBundleNode(fd: fd, directory: true)
                if created {
                    let identity = Identity(schemaVersion: 1, base: try OwnerBundleNode(fd: anchor.fd, directory: true), directory: node)
                    try OwnerBundleIO.put(OwnerCanonical.encode(identity, domain: "PSLOwnerDeletionLedger1", limit: 4096), name: "identity.json", directory: fd)
                    try AnnotationFiles.sync(fd); try AnnotationFiles.sync(anchor.fd)
                }
                let identity: Identity = try OwnerCanonical.decode(OwnerBundleIO.required("identity.json", directory: fd, limit: 4096), domain: "PSLOwnerDeletionLedger1", limit: 4096)
                guard identity.schemaVersion == 1, identity.directory == node,
                      try identity.base == OwnerBundleNode(fd: anchor.fd, directory: true) else { throw OwnerTelemetryError.integrity }
            } catch { close(fd); throw error }
        }
        func check() throws {
            try anchor.check()
            guard try OwnerBundleNode.at(directoryName, parent: anchor.fd, directory: true) == node else { throw OwnerTelemetryError.integrity }
        }
        func load(_ id: UUID) throws -> Intent? {
            try check()
            guard let bytes = try AnnotationFiles.read(id.uuidString.lowercased() + ".json", directory: fd, limit: 32_768) else { return nil }
            let value: Intent = try OwnerCanonical.decode(bytes, domain: "PSLOwnerDeletionIntent1", limit: 32_768)
            guard value.schemaVersion == 1, try value.command.schemaVersion == 1,
                  try value.command.practiceID == id else { throw OwnerTelemetryError.integrity }
            return value
        }
        func save(_ value: Intent) throws {
            guard value.schemaVersion == 1, try value.command.schemaVersion == 1 else { throw OwnerTelemetryError.integrity }
            try check()
            try AnnotationFiles.publish(OwnerCanonical.encode(value, domain: "PSLOwnerDeletionIntent1", limit: 32_768),
                name: value.command.practiceID.uuidString.lowercased() + ".json", directory: fd, replace: true)
            try check()
        }
        deinit { close(fd) }
    }
    private static func legacyStatus(base: URL, practiceID: UUID) throws -> OwnerPracticeDeletionStatus? {
        let root = try AnnotationFiles.root(base); defer { close(root) }
        guard try OwnerBundleNode.at(directoryName, parent: root, directory: true) != nil,
              let value = try Ledger(base, existingOnly: true).load(practiceID) else { return nil }
        return try .init(command: value.command, localComplete: value.localComplete, peerComplete: value.peerComplete)
    }
    private static func legacyPending(base: URL, history: inout PracticeHistoryAdmission.History?) throws -> [OwnerPracticeDeletionStatus] {
        let root = try AnnotationFiles.root(base); defer { close(root) }
        guard try OwnerBundleNode.at(directoryName, parent: root, directory: true) != nil else { return [] }
        let ledger = try Ledger(base, existingOnly: true)
        return try AnnotationFiles.names(ledger.fd, limit: 513).filter { $0 != "identity.json" }.map { name in
            guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))),
                  name == id.uuidString.lowercased() + ".json", let value = try ledger.load(id) else { throw OwnerTelemetryError.integrity }
            let command = try value.command
            history?.record(command, ids: command.recordingIDs, targets: value.targets)
            return .init(command: command, localComplete: value.localComplete, peerComplete: value.peerComplete)
        }
    }
    public static func acknowledge(_ acknowledgment: OwnerPracticeDeletionAcknowledgment, base: URL, device: OwnerPracticeDevice) throws {
        guard acknowledgment.command.schemaVersion == 1 else { throw OwnerTelemetryError.integrity }
        let ledger = try Ledger(base)
        guard flock(ledger.fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }
        defer { flock(ledger.fd, LOCK_UN) }
        guard var intent = try ledger.load(acknowledgment.command.practiceID),
              try intent.command == acknowledgment.command, intent.device == device,
              acknowledgment.device != device, intent.localComplete else { throw OwnerTelemetryError.integrity }
        intent.peerComplete = true; try ledger.save(intent)
    }
    public static func perform(command: OwnerPracticeDeletionCommand, base: URL, device: OwnerPracticeDevice,
        channel: PracticeSetupChannel, fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil,
        onLeaseContention: (() -> Void)? = nil) throws -> OwnerPracticeDeletionAcknowledgment {
        guard command.schemaVersion == 1 else { throw OwnerTelemetryError.integrity }
        guard let authority = try channel.readSnapshot().authority else { throw OwnerTelemetryError.unavailable }
        try command.requireOwner(authority)
        let prior = try status(base: base, practiceID: command.practiceID)
        if let existing = prior {
            guard existing.command == command else { throw OwnerTelemetryError.integrity }
            if existing.localComplete { return try .init(command: command, device: device) }
        }
        try fault?(.beforeIntent)
        // The caller must await native writer/finalizer shutdown first. This actual
        // exclusive lease rejects premature cleanup, and spans the durable fence/removal.
        let video = try VideoMotionStore.existingForDeletion(base: base); defer { video?.close() }
        let paths = try RecordingPaths(base: base)
        let captures = try command.recordingIDs.map { try RecordingCaptureLease(recordingID: $0, rawRoot: paths.rawRoot) }
        defer { withExtendedLifetime(captures) {} }
        // Imports hold a recording transaction while publishing notes. Acquire the
        // already-sorted transactions before notes/publication to avoid a lock cycle.
        let transactions = try command.recordingIDs.map {
            try RecordingLocalTransaction(recordingID: $0, notesRoot: paths.notesRoot, onContention: onLeaseContention)
        }
        defer { withExtendedLifetime(transactions) {} }
        let notes = try AnnotationFiles.root(paths.notesRoot); defer { close(notes) }
        guard flock(notes, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }
        defer { flock(notes, LOCK_UN) }
        let receipts = try OwnerPracticeReceiptStore(base: base), publication = try receipts.acquirePublicationLease()
        defer { withExtendedLifetime(publication) {} }
        if prior == nil { try OwnerPracticeBundle.recoverEmptyStages(in: receipts, holding: publication) }
        let admission = try prior == nil ? PracticeHistoryAdmission(base: base, practiceID: command.practiceID,
            capacity: OwnerTelemetryError.capacity, intent: .legacy) : nil
        defer { admission?.release() }
        let ledger = try Ledger(base)
        guard flock(ledger.fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }
        defer { flock(ledger.fd, LOCK_UN) }
        var intent: Intent
        var proof: OwnerPracticeDeletionProof?
        if let retained = try ledger.load(command.practiceID) {
            guard try retained.command == command, retained.device == device else { throw OwnerTelemetryError.integrity }
            intent = retained
            if intent.telemetry { proof = try OwnerPracticeDeletionProof.resume(base: base, practiceID: command.practiceID, operationID: command.operationID) }
        } else {
            guard admission != nil else { throw OwnerTelemetryError.integrity }
            let inventory = try inventory(command: command, base: base, receipts: receipts, holding: publication,
                                          authority: authority, video: video)
            if let telemetry = inventory.telemetry {
                proof = try OwnerPracticeDeletionProof.resume(base: base, practiceID: command.practiceID, operationID: command.operationID)
                if proof == nil { proof = try OwnerPracticeDeletionProof.prepare(base: base, header: telemetry.header, operationID: command.operationID) }
            }
            intent = try Intent(schemaVersion: 1, commandBytes: command.encoded(), device: device, targets: inventory.targets,
                telemetry: inventory.telemetry != nil, localComplete: false, peerComplete: false)
            try ledger.save(intent)
        }
        try admission?.reserved()
        defer { proof?.cancel() }
        guard !intent.telemetry || proof != nil else { throw OwnerTelemetryError.integrity }
        try fault?(.intentPersisted)
        @discardableResult func checkReceipt(_ target: Target) throws -> [OwnerRecordingContext] {
            guard target.path.first == OwnerPracticeReceiptStore.directoryName else { return [] }
            return try revalidateReceipt(target, command: command, authority: authority,
                                         receipts: receipts, holding: publication)
        }
        if prior != nil {
            try checkReceiptNamespace(intent.targets, command: command, ids: command.recordingIDs,
                receipts: receipts, holding: publication, authority: authority, completing: false)
            if let video {
                guard try otherVideoRecordingIDs(video, command: command).isDisjoint(with: command.recordingIDs) else {
                    throw OwnerTelemetryError.integrity
                }
            }
        }
        let receiptContexts = try intent.targets.flatMap { try checkReceipt($0) }
        let emptyParents = try checkLegacyRaw(intent, base: base, paths: paths, receiptContexts: receiptContexts)
        let hasVideo = intent.targets.contains { $0.path.first == VideoMotionStore.directoryName }
        if hasVideo {
            guard let video else { throw OwnerTelemetryError.integrity }
            try video.retireForDeletion(practiceID: command.practiceID, authority: authority, operationID: command.operationID)
            try fault?(.videoRetired)
        }
        // The existing retained channel is the only authority-store owner.
        if device == .watch, try !channel.hasReplayGuard(scope: .practice, id: command.practiceID) {
            let current = try channel.readSnapshot().authority
            guard let current else { throw OwnerTelemetryError.unavailable }
            _ = try channel.sequence(.retirePractice(from: current, practiceID: command.practiceID, mutationID: command.operationID))
        }
        try removeEmptyLegacyParents(emptyParents, paths: paths)
        for transaction in transactions {
            try RecordingLocalCopies.removeForPracticeDeletion(recordingID: transaction.recordingID, paths: paths, transaction: transaction, device: device)
        }
        try fault?(.rawRemoved)
        for target in intent.targets where target.preserve {
            try checkReceipt(target)
            try remove(target, base: base)
        }
        try fault?(.contextsRemoved)
        for target in intent.targets where !target.preserve {
            try checkReceipt(target)
            try remove(target, base: base)
        }
        if hasVideo { try fault?(.videoRemoved) }
        if let proof {
            let root = try AnnotationFiles.root(base); defer { close(root) }
            let namespace = try AnnotationFiles.directory(OwnerTelemetryStore.directoryName, parent: root, create: false); defer { close(namespace) }
            let directory = try AnnotationFiles.directory(command.practiceID.uuidString.lowercased(), parent: namespace, create: false); defer { close(directory) }
            let names = try AnnotationFiles.names(directory, limit: 4)
            guard Set(names).isSubset(of: ["header.json", "telemetry.json", "manifest.json", ".lock"]) else { throw OwnerTelemetryError.integrity }
            for name in ["header.json", "telemetry.json", "manifest.json", ".lock"] where names.contains(name) {
                guard unlinkat(directory, name, 0) == 0 else { throw AnnotationFiles.error("remove practice telemetry") }
            }
            try AnnotationFiles.sync(directory); try proof.complete()
        }
        try fault?(.beforeCompletion)
        try checkReceiptNamespace(intent.targets, command: command, ids: command.recordingIDs,
            receipts: receipts, holding: publication, authority: authority, completing: true)
        _ = try channel.readSnapshot()
        intent.localComplete = true; try ledger.save(intent)
        return try .init(command: command, device: device)
    }
    private static func inventory(command: OwnerPracticeDeletionCommand, base: URL, receipts: OwnerPracticeReceiptStore,
                                  holding publication: OwnerPracticePublicationLease,
                                  authority: OwnerPracticeIdentity, video: VideoMotionStore?, requireExact: Bool = true)
        throws -> (targets: [Target], telemetry: OwnerPracticeTelemetry?, recordingIDs: Set<UUID>) {
        let root = try AnnotationFiles.root(base); defer { close(root) }
        var targets: [Target] = [], knownIDs: Set<UUID> = [], otherIDs: Set<UUID> = [], telemetry: OwnerPracticeTelemetry?
        func add(_ path: [String], directory: Bool, preserve: Bool = false) throws {
            var parent = dup(root); guard parent >= 0 else { throw AnnotationFiles.error("open inventory") }
            defer { close(parent) }
            for part in path.dropLast() {
                guard try OwnerBundleNode.at(part, parent: parent, directory: true) != nil else { return }
                let next = try AnnotationFiles.directory(part, parent: parent, create: false); close(parent); parent = next
            }
            guard let name = path.last, let node = try OwnerBundleNode.at(name, parent: parent, directory: directory) else { return }
            targets.append(Target(path: path, node: node, directory: directory, preserve: preserve))
        }
        if let video {
            for binding in try video.deletionInventory(practiceID: command.practiceID, authority: authority) {
                knownIDs.insert(binding.recordingID)
                try add([VideoMotionStore.directoryName, binding.sessionID.uuidString.lowercased()], directory: true)
            }
            otherIDs.formUnion(try otherVideoRecordingIDs(video, command: command))
        }
        if try OwnerBundleNode.at(OwnerTelemetryStore.directoryName, parent: root, directory: true) != nil {
            let ns = try AnnotationFiles.directory(OwnerTelemetryStore.directoryName, parent: root, create: false); defer { close(ns) }
            if try OwnerBundleNode.at(command.practiceID.uuidString.lowercased(), parent: ns, directory: true) != nil {
                let dir = try AnnotationFiles.directory(command.practiceID.uuidString.lowercased(), parent: ns, create: false); defer { close(dir) }
                let value = try OwnerPracticeTelemetry.decode(OwnerBundleIO.required("telemetry.json", directory: dir, limit: OwnerPracticeTelemetry.maximumBytes))
                guard value.header.practiceID == command.practiceID, value.header.ownerID == command.ownerID,
                      value.header.phoneInstallationEpoch == command.phoneInstallationEpoch,
                      value.header.watchInstallationEpoch == command.watchInstallationEpoch, value.finalization != nil else { throw OwnerTelemetryError.integrity }
                knownIDs.formUnion(value.sets.map { $0.context.recordingID }); telemetry = value
            }
        }
        let expected = try command.revisions
        for snapshot in try OwnerPracticeTransferInventory.snapshots(base: base) {
            guard snapshot.receipt.practiceID == command.practiceID else {
                otherIDs.formUnion(snapshot.receipt.recordingIDs)
                continue
            }
            guard expected.contains(snapshot.receipt) else { throw OwnerTelemetryError.integrity }
            knownIDs.formUnion(snapshot.receipt.recordingIDs)
            try add([OwnerPracticeReceiptStore.directoryName, OwnerPracticeReceiptStore.name(command.practiceID, snapshot.receipt.revision)], directory: true)
        }
        for name in try AnnotationFiles.names(receipts.namespaceFD, limit: 258) where name.hasPrefix(".stage-") {
            let stage = try OwnerPracticeBundle.inspectDeletionStage(name, in: receipts, holding: publication, authority: authority)
            let ids = stage.contexts.map(\.recordingID)
            guard stage.practiceID == command.practiceID else { otherIDs.formUnion(ids); continue }
            knownIDs.formUnion(ids)
            targets.append(Target(path: [OwnerPracticeReceiptStore.directoryName, name], node: stage.node,
                                  directory: true, preserve: false))
        }
        let ownerRoot = try AnnotationFiles.directory(OwnerPracticeStore.directoryName, parent: root, create: false)
        defer { close(ownerRoot) }
        let contexts = try AnnotationFiles.directory("contexts", parent: ownerRoot, create: false)
        defer { close(contexts) }
        for name in try AnnotationFiles.names(contexts, limit: OwnerPracticeStore.maximumContexts) {
            guard let id = UUID(uuidString: name), id.uuidString == name else { throw OwnerTelemetryError.integrity }
            let dir = try AnnotationFiles.directory(name, parent: contexts, create: false); defer { close(dir) }
            guard let bytes = try AnnotationFiles.read("context.json", directory: dir, limit: OwnerRecordingContext.maximumBytes) else {
                // Empty reservations are content-free. A partial payload has unknown scope.
                guard try AnnotationFiles.names(dir, limit: 4).isEmpty else { throw OwnerTelemetryError.integrity }
                continue
            }
            let context = try OwnerRecordingContext.decode(bytes,
                rawMetadataBytes: OwnerBundleIO.required("metadata.json", directory: dir, limit: RecordingLimits.metadataBytes))
            guard context.recordingID == id else { throw OwnerTelemetryError.integrity }
            if context.practiceID == command.practiceID {
                guard context.ownerID == command.ownerID,
                      context.phoneInstallationEpoch == command.phoneInstallationEpoch,
                      context.watchInstallationEpoch == command.watchInstallationEpoch else { throw OwnerTelemetryError.integrity }
                knownIDs.insert(id)
                try add([OwnerPracticeStore.directoryName, "contexts", name], directory: true, preserve: true)
            } else { otherIDs.insert(id) }
        }
        guard knownIDs.isDisjoint(with: otherIDs), !requireExact || knownIDs == Set(command.recordingIDs) else {
            throw OwnerTelemetryError.integrity
        }
        for area in ["inbox", "outbox"] {
            let paths = try RecordingPaths(base: base), url = area == "inbox" ? paths.inboxRoot : paths.outboxRoot
            let fd = try AnnotationFiles.root(url); defer { close(fd) }
            for name in try AnnotationFiles.names(fd, limit: 4096) {
                if area == "outbox", name.hasPrefix(".owner-readback-") || name.hasPrefix(".owner-export-") {
                    let manifest = try exportStage(name, parent: fd, url: url.appendingPathComponent(name))
                    if manifest.practiceID == command.practiceID {
                        guard manifest.ownerID == command.ownerID, manifest.phoneInstallationEpoch == command.phoneInstallationEpoch,
                              manifest.watchInstallationEpoch == command.watchInstallationEpoch,
                              Set(manifest.recordingIDs).isSubset(of: knownIDs) else { throw OwnerTelemetryError.integrity }
                        try add(["Recordings", area, name], directory: true)
                    }
                } else if name.hasSuffix(".pslpractice") || name.hasSuffix(".practice-staging") {
                    let (input, count) = try AnnotationFiles.openFile(name, directory: fd); defer { close(input) }
                    guard count <= OwnerPracticeBundle.maximumBytes else { throw OwnerTelemetryError.capacity }
                    let digest = try OwnerBundleIO.consume(input, count: count)
                    if expected.contains(where: { $0.byteCount == count && $0.bundleSHA256 == digest }) {
                        try add(["Recordings", area, name], directory: false)
                    }
                } else if name.hasSuffix(".practice-ack.json") || name.hasSuffix(".practice.json") {
                    struct AcknowledgmentRecord: Codable { let receiptBytes: Data, delivered: Bool }
                    struct TransferRecord: Codable {
                        let receiptBytes: Data, fileName: String
                        let state: RecordingTransferState, detail: String?
                    }
                    let bytes = try OwnerBundleIO.required(name, directory: fd, limit: 32_768)
                    let receipt: OwnerPracticeReceipt
                    if name.hasSuffix(".practice-ack.json") {
                        let record: AcknowledgmentRecord = try RecordingJSON.decode(bytes, limit: 32_768)
                        receipt = try OwnerPracticeReceipt.decode(record.receiptBytes)
                        let key = OwnerBundleIO.digest(Data("\(receipt.practiceID.uuidString):\(receipt.revision):\(receipt.bundleSHA256)".utf8))
                        guard name == key + ".practice-ack.json" else { throw OwnerTelemetryError.integrity }
                    } else {
                        let record: TransferRecord = try RecordingJSON.decode(bytes, limit: 32_768)
                        receipt = try OwnerPracticeReceipt.decode(record.receiptBytes)
                        let key = OwnerBundleIO.digest(Data("\(receipt.practiceID.uuidString):\(receipt.revision):\(receipt.bundleSHA256)".utf8))
                        guard name == key + ".practice.json", record.fileName == key + ".pslpractice",
                              record.state != .received, (record.detail?.utf8.count ?? 0) <= 512 else { throw OwnerTelemetryError.integrity }
                    }
                    if receipt.practiceID == command.practiceID {
                        guard expected.contains(receipt) else { throw OwnerTelemetryError.integrity }
                        try add(["Recordings", area, name], directory: false)
                    }
                }
            }
        }
        return (targets, telemetry, knownIDs)
    }
    /// Actual export scratch layouts have no standalone manifest. Attribute only complete,
    /// bounded checked content; interrupted or unknown payloads keep deletion incomplete.
    static func exportStage(_ name: String, parent: Int32, url: URL) throws -> OwnerBundleManifest {
        let readback = name.hasPrefix(".owner-readback-"), prefix = readback ? ".owner-readback-" : ".owner-export-"
        guard let id = UUID(uuidString: String(name.dropFirst(prefix.count))), name == prefix + id.uuidString else {
            throw OwnerTelemetryError.integrity
        }
        let fd = try AnnotationFiles.directory(name, parent: parent, create: false); defer { close(fd) }
        let node = try OwnerBundleNode(fd: fd, directory: true), names = try AnnotationFiles.names(fd, limit: 65)
        var bundled: OwnerBundleManifest?
        if names.contains("bundle") {
            let (input, count) = try AnnotationFiles.openFile("bundle", directory: fd); defer { close(input) }
            bundled = try OwnerPracticeBundle.parse(input, size: count).manifest
        }
        if readback {
            guard names == ["bundle"], let bundled,
                  try OwnerBundleNode.at(name, parent: parent, directory: true) == node else { throw OwnerTelemetryError.integrity }
            return bundled
        }
        let evidence: OwnerBundleEvidence = try OwnerCanonical.decode(
            OwnerBundleIO.required("evidence.json", directory: fd, limit: OwnerBundleEvidence.maximumBytes),
            domain: "PSLOwnerPracticeEvidence1", limit: OwnerBundleEvidence.maximumBytes)
        let projection = try OwnerPracticeTelemetry.decode(evidence.projection), header = projection.header
        var expected = ["evidence.json": ("PSLOwnerPracticeEvidence1", header.practiceID)]
        if evidence.heartRate != .excluded { expected["telemetry.json"] = ("PSLOwnerPracticeTelemetry1", header.practiceID) }
        for set in projection.sets {
            expected[OwnerPracticeBundle.rawName(set.context.recordingID)] = ("PSLBND01", set.context.recordingID)
            expected[OwnerPracticeBundle.contextName(set.context.recordingID)] = ("PSLOwnerContext1", set.context.recordingID)
        }
        guard names.filter({ $0 != "bundle" }) == expected.keys.sorted() else { throw OwnerTelemetryError.integrity }
        var total = 0, components: [OwnerBundleComponent] = []
        for name in expected.keys.sorted() {
            let (input, count) = try AnnotationFiles.openFile(name, directory: fd); defer { close(input) }
            guard count > 0, count <= OwnerPracticeBundle.maximumBytes - total else { throw OwnerTelemetryError.capacity }
            total += count
            let identity = expected[name]!
            components.append(.init(name: name, schema: identity.0, identity: identity.1, required: true,
                bytes: count, sha256: try OwnerBundleIO.consume(input, count: count)))
        }
        let manifest = OwnerBundleManifest(schemaVersion: 1, ownerID: header.ownerID,
            phoneInstallationEpoch: header.phoneInstallationEpoch, watchInstallationEpoch: header.watchInstallationEpoch,
            practiceID: header.practiceID, revision: bundled?.revision ?? 1, status: projection.status,
            heartRate: evidence.heartRate, recordingIDs: projection.sets.map { $0.context.recordingID }, components: components)
        try manifest.validate()
        guard bundled == nil || bundled == manifest else { throw OwnerTelemetryError.integrity }
        _ = try OwnerPracticeBundle.evidence(manifest, directory: fd)
        for set in projection.sets { try checkStagedRaw(set.context, directory: fd, url: url) }
        guard try OwnerBundleNode.at(name, parent: parent, directory: true) == node else { throw OwnerTelemetryError.integrity }
        return manifest
    }
    private static func checkStagedRaw(_ context: OwnerRecordingContext, directory: Int32, url: URL) throws {
        let name = OwnerPracticeBundle.rawName(context.recordingID)
        let index = try OwnerPracticeBundle.rawIndex(url.appendingPathComponent(name), expected: context.recordingID)
        guard index.entries.first(where: { $0.name == "raw/metadata.json" })?.sha256 == context.rawMetadataDigest else {
            throw OwnerTelemetryError.integrity
        }
        let (input, count) = try AnnotationFiles.openFile(name, directory: directory); defer { close(input) }
        var hash = SHA256(), consumed = 0
        func take(_ amount: Int) throws -> Data {
            guard amount >= 0, amount <= count - consumed else { throw OwnerTelemetryError.integrity }
            let data = try AnnotationFiles.readExactly(input, count: amount); consumed += amount; hash.update(data: data); return data
        }
        guard try take(8) == Data("PSLBND01".utf8) else { throw OwnerTelemetryError.integrity }
        let size = try take(4).enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
        guard size > 0, size <= 65_536 else { throw OwnerTelemetryError.capacity }
        let header: OwnerPracticeBundle.RawIndex = try RecordingJSON.decode(take(size), limit: 65_536)
        guard try RecordingJSON.encode(header, limit: 65_536) == RecordingJSON.encode(index, limit: 65_536) else {
            throw OwnerTelemetryError.integrity
        }
        for entry in index.entries {
            var remaining = entry.byteCount, part = SHA256()
            while remaining > 0 { let bytes = try take(min(remaining, 65_536)); part.update(data: bytes); remaining -= bytes.count }
            guard OwnerBundleIO.hex(part.finalize()) == entry.sha256 else { throw OwnerTelemetryError.integrity }
        }
        let footer = Data(hash.finalize())
        guard try take(32) == footer, consumed == count else { throw OwnerTelemetryError.integrity }
        try OwnerBundleIO.end(input)
    }
    private static func remove(_ target: Target, base: URL) throws {
        var parent = try AnnotationFiles.root(base); defer { close(parent) }
        for part in target.path.dropLast() {
            guard try OwnerBundleNode.at(part, parent: parent, directory: true) != nil else { throw OwnerTelemetryError.integrity }
            let next = try AnnotationFiles.directory(part, parent: parent, create: false); close(parent); parent = next
        }
        guard let name = target.path.last else { throw OwnerTelemetryError.integrity }
        guard let node = try OwnerBundleNode.at(name, parent: parent, directory: target.directory) else {
            guard !target.preserve else { throw OwnerTelemetryError.integrity }; return
        }
        guard node == target.node else { throw OwnerTelemetryError.integrity }
        if target.directory {
            let fd = try AnnotationFiles.directory(name, parent: parent, create: false); defer { close(fd) }
            var budget = 16_384; try OwnerBundleIO.removeTree(fd, remaining: &budget); try AnnotationFiles.sync(fd)
        }
        if !target.preserve, unlinkat(parent, name, target.directory ? AT_REMOVEDIR : 0) != 0 { throw AnnotationFiles.error("remove practice copy") }
        try AnnotationFiles.sync(parent)
    }
}


// V2 has a separate ledger and explicit entry points. Legacy wire, Intent and
// executor defaults above remain independent of the whole-practice contract.
extension OwnerPracticeDeletion {
    private static let wholeDirectory = "OwnerPracticeDeletionOperations-v2"
    struct RawMetadataProof: Codable { let recordingID: UUID, metadataSHA256: String }
    struct WholePracticeIntent: Codable {
        static let maximumBytes = 10 * 1024 * 1024
        let schemaVersion: Int, commandBytes: Data, device: OwnerPracticeDevice
        let effectiveRecordingIDs: [UUID], rawMetadataProofs: [RawMetadataProof], targets: [Target]
        let telemetry: Bool
        var telemetryProofBytes: Data?, localComplete: Bool, peerComplete: Bool
        let peerAcknowledgmentBytes: Data?, absentRawRecordingIDs: [UUID]?
        var command: OwnerPracticeDeletionCommand { get throws { try .decode(commandBytes) } }
        private enum CodingKeys: String, CodingKey {
            case schemaVersion, commandBytes, device, effectiveRecordingIDs, rawMetadataProofs, targets
            case telemetry, telemetryProofBytes, localComplete, peerComplete, peerAcknowledgmentBytes, absentRawRecordingIDs
        }
        init(schemaVersion: Int, commandBytes: Data, device: OwnerPracticeDevice, effectiveRecordingIDs: [UUID],
             rawMetadataProofs: [RawMetadataProof], targets: [Target], telemetry: Bool, telemetryProofBytes: Data?,
             localComplete: Bool, peerComplete: Bool, peerAcknowledgmentBytes: Data? = nil, absentRawRecordingIDs: [UUID]? = nil) {
            self.schemaVersion = schemaVersion; self.commandBytes = commandBytes; self.device = device
            self.effectiveRecordingIDs = effectiveRecordingIDs; self.rawMetadataProofs = rawMetadataProofs; self.targets = targets
            self.telemetry = telemetry; self.telemetryProofBytes = telemetryProofBytes
            self.localComplete = localComplete; self.peerComplete = peerComplete
            self.peerAcknowledgmentBytes = peerAcknowledgmentBytes; self.absentRawRecordingIDs = absentRawRecordingIDs
        }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
            guard schemaVersion == 2 || schemaVersion == 3 else { throw OwnerTelemetryError.integrity }
            if schemaVersion == 2 {
                guard !c.contains(.peerAcknowledgmentBytes), !c.contains(.absentRawRecordingIDs) else { throw OwnerTelemetryError.integrity }
            }
            commandBytes = try c.decode(Data.self, forKey: .commandBytes); device = try c.decode(OwnerPracticeDevice.self, forKey: .device)
            effectiveRecordingIDs = try c.decode([UUID].self, forKey: .effectiveRecordingIDs)
            rawMetadataProofs = try c.decode([RawMetadataProof].self, forKey: .rawMetadataProofs)
            targets = try c.decode([Target].self, forKey: .targets); telemetry = try c.decode(Bool.self, forKey: .telemetry)
            telemetryProofBytes = try c.decodeIfPresent(Data.self, forKey: .telemetryProofBytes)
            localComplete = try c.decode(Bool.self, forKey: .localComplete); peerComplete = try c.decode(Bool.self, forKey: .peerComplete)
            peerAcknowledgmentBytes = try c.decodeIfPresent(Data.self, forKey: .peerAcknowledgmentBytes)
            absentRawRecordingIDs = try c.decodeIfPresent([UUID].self, forKey: .absentRawRecordingIDs)
            try validate()
        }
        func encoded() throws -> Data {
            try validate()
            return try OwnerCanonical.encode(self, domain: "PSLOwnerDeletionIntent" + String(schemaVersion), limit: Self.maximumBytes)
        }
        static func decode(_ bytes: Data) throws -> Self {
            struct Version: Decodable { struct Body: Decodable { let schemaVersion: Int }; let body: Body }
            guard !bytes.isEmpty, bytes.count <= maximumBytes else { throw OwnerTelemetryError.capacity }
            let version = try JSONDecoder().decode(Version.self, from: bytes).body.schemaVersion
            guard version == 2 || version == 3 else { throw OwnerTelemetryError.integrity }
            let value: Self = try OwnerCanonical.decode(bytes, domain: "PSLOwnerDeletionIntent" + String(version), limit: maximumBytes)
            try value.validate(); return value
        }
        private func validate() throws {
            let command = try command, ids = effectiveRecordingIDs
            guard (schemaVersion == 2 || schemaVersion == 3), command.schemaVersion == 2, ids.count <= 768,
                  ids == Array(Set(ids)).sorted(by: { $0.uuidString < $1.uuidString }),
                  Set(command.recordingIDs).isSubset(of: Set(ids)), targets.count <= 18_176,
                  rawMetadataProofs.count <= 768,
                  rawMetadataProofs.map(\.recordingID) == Array(Set(rawMetadataProofs.map(\.recordingID))).sorted(by: { $0.uuidString < $1.uuidString }),
                  !peerComplete || localComplete, telemetry == (telemetryProofBytes != nil) else { throw OwnerTelemetryError.integrity }
            if schemaVersion == 2 {
                guard peerAcknowledgmentBytes == nil, absentRawRecordingIDs == nil else { throw OwnerTelemetryError.integrity }
            } else {
                guard let peerAcknowledgmentBytes, let absentRawRecordingIDs, device == command.requester else {
                    throw OwnerTelemetryError.integrity
                }
                let ack = try OwnerPracticeDeletionAcknowledgment.decode(peerAcknowledgmentBytes)
                let proofIDs = Set(rawMetadataProofs.map(\.recordingID))
                guard ack.command == command, ack.device != device, try ack.encoded() == peerAcknowledgmentBytes,
                      ack.effectiveRecordingIDs == ids, absentRawRecordingIDs.count <= 768,
                      absentRawRecordingIDs == ack.additionalRecordingIDs.filter({ !proofIDs.contains($0) }),
                      Set(absentRawRecordingIDs).isDisjoint(with: proofIDs) else { throw OwnerTelemetryError.integrity }
            }
            for proof in rawMetadataProofs {
                guard ids.contains(proof.recordingID), OwnerBundleIO.isDigest(proof.metadataSHA256) else { throw OwnerTelemetryError.integrity }
            }
            var seen: Set<[String]> = [], counts: [String: Int] = [:], children: [[String]: Int] = [:]
            for target in targets {
                for part in target.path { try AnnotationFiles.safeName(part) }
                guard seen.insert(target.path).inserted else { throw OwnerTelemetryError.integrity }
                let p = target.path, key: String
                if p.count == 3, p[0] == OwnerPracticeStore.directoryName, p[1] == "contexts",
                   let id = UUID(uuidString: p[2]), id.uuidString == p[2], ids.contains(id), target.directory, target.preserve { key = "context" }
                else if p.count == 2, p[0] == VideoMotionStore.directoryName,
                        UUID(uuidString: p[1])?.uuidString.lowercased() == p[1], target.directory, !target.preserve { key = "video" }
                else if p.count == 2, p[0] == OwnerPracticeReceiptStore.directoryName, target.directory, !target.preserve {
                    let pieces = p[1].components(separatedBy: "-r")
                    let revision = pieces.count == 2 ? Int64(pieces[1]) : nil
                    let final = pieces.count == 2 && pieces[0] == command.practiceID.uuidString.lowercased()
                        && revision.map { $0 > 0 && p[1] == pieces[0] + "-r" + String($0) } == true
                    let stage = p[1].hasPrefix(".stage-") && UUID(uuidString: String(p[1].dropFirst(7)))?.uuidString == String(p[1].dropFirst(7))
                    guard final || stage else { throw OwnerTelemetryError.integrity }; key = "receipt"
                }
                else if p.count >= 3, p.count <= 4, p[0] == "Recordings", !target.preserve {
                    key = p[1]
                    guard ["raw", "notes", "inbox", "outbox"].contains(key), p.count == 3 || key == "raw" else { throw OwnerTelemetryError.integrity }
                    if key == "raw" {
                        guard target.directory, UUID(uuidString: p[2])?.uuidString == p[2] || validStage(p[2]),
                              p.count == 3 || UUID(uuidString: p[3])?.uuidString == p[3] else { throw OwnerTelemetryError.integrity }
                    } else if key == "notes" {
                        guard p.count == 3, target.directory, let id = UUID(uuidString: p[2]), id.uuidString == p[2], ids.contains(id) else { throw OwnerTelemetryError.integrity }
                    }
                } else { throw OwnerTelemetryError.integrity }
                counts[key, default: 0] += 1
                if p.count == 4 { children[Array(p.prefix(3)), default: 0] += 1 }
            }
            for (key, maximum) in [("context",512),("video",256),("receipt",256),("raw",8192),("notes",768),("inbox",4096),("outbox",4096)] {
                guard counts[key, default: 0] <= maximum else { throw OwnerTelemetryError.capacity }
            }
            for target in targets where target.path.first == "Recordings" && target.path[1] == "raw" {
                let p = target.path
                if p.count == 4 {
                    guard let id = UUID(uuidString: p[3]), ids.contains(id), seen.contains(Array(p.dropLast())) else { throw OwnerTelemetryError.integrity }
                    let suffix = String(p[2].dropFirst(10))
                    guard suffix.count == 36 || suffix.hasPrefix(id.uuidString + "-") else { throw OwnerTelemetryError.integrity }
                } else if let id = UUID(uuidString: p[2]) {
                    guard ids.contains(id) else { throw OwnerTelemetryError.integrity }
                } else {
                    if children[p] != 1 {
                        let suffix = String(p[2].dropFirst(10)), text = String(suffix.prefix(36))
                        guard children[p] == nil, suffix.count == 73, let id = UUID(uuidString: text), ids.contains(id),
                              rawMetadataProofs.contains(where: { $0.recordingID == id }),
                              seen.contains(["Recordings","raw",id.uuidString]) else { throw OwnerTelemetryError.integrity }
                    }
                }
            }
            if let telemetryProofBytes {
                try OwnerPracticeDeletionProof.validateWholeRecord(telemetryProofBytes, command: command, requireComplete: localComplete)
            }
        }
    }
    private final class WholeLedger {
        let anchor: OwnerBundleAnchor, fd: Int32, node: OwnerBundleNode
        private struct Identity: Codable { let schemaVersion: Int, base: OwnerBundleNode, directory: OwnerBundleNode }
        init(_ base: URL, expectedBase: OwnerBundleNode? = nil, existingOnly: Bool = false) throws {
            anchor = try OwnerBundleAnchor(base)
            let openedBase = try OwnerBundleNode(fd: anchor.fd, directory: true)
            guard expectedBase == nil || expectedBase == openedBase else { throw OwnerTelemetryError.integrity }
            if try OwnerBundleNode.at(wholeDirectory, parent: anchor.fd, directory: true) == nil {
                guard !existingOnly else { throw OwnerTelemetryError.integrity }
                // Publish a fully initialized namespace with one rename. An
                // abandoned private stage contains coordination identity only.
                let stage = ".deletion-v2-" + UUID().uuidString
                let staged = try AnnotationFiles.directory(stage, parent: anchor.fd, create: true)
                defer { close(staged) }
                let identity = Identity(schemaVersion: 2, base: try OwnerBundleNode(fd: anchor.fd, directory: true),
                    directory: try OwnerBundleNode(fd: staged, directory: true))
                try OwnerBundleIO.put(OwnerCanonical.encode(identity, domain: "PSLOwnerDeletionLedger2", limit: 4096), name: "identity.json", directory: staged)
                try AnnotationFiles.sync(staged)
                guard renameatx_np(anchor.fd, stage, anchor.fd, wholeDirectory, UInt32(RENAME_EXCL)) == 0 else { throw AnnotationFiles.error("publish deletion ledger") }
                try AnnotationFiles.sync(anchor.fd)
            }
            fd = try AnnotationFiles.directory(wholeDirectory, parent: anchor.fd, create: false)
            do {
                node = try OwnerBundleNode(fd: fd, directory: true)
                let identity: Identity = try OwnerCanonical.decode(OwnerBundleIO.required("identity.json", directory: fd, limit: 4096), domain: "PSLOwnerDeletionLedger2", limit: 4096)
                guard identity.schemaVersion == 2, identity.directory == node,
                      try identity.base == OwnerBundleNode(fd: anchor.fd, directory: true) else { throw OwnerTelemetryError.integrity }
            } catch { close(fd); throw error }
        }
        func check() throws {
            try anchor.check()
            guard try OwnerBundleNode.at(wholeDirectory, parent: anchor.fd, directory: true) == node else { throw OwnerTelemetryError.integrity }
        }
        func load(_ id: UUID) throws -> WholePracticeIntent? {
            try check()
            guard let bytes = try AnnotationFiles.read(id.uuidString.lowercased() + ".json", directory: fd, limit: WholePracticeIntent.maximumBytes) else { return nil }
            let value = try WholePracticeIntent.decode(bytes)
            guard try value.command.practiceID == id else { throw OwnerTelemetryError.integrity }
            return value
        }
        func save(_ value: WholePracticeIntent) throws {
            try check()
            let name = try value.command.practiceID.uuidString.lowercased() + ".json"
            let names = try AnnotationFiles.names(fd, limit: 513)
            guard names.contains(name) || names.count < 513 else { throw OwnerTelemetryError.capacity }
            try AnnotationFiles.publish(value.encoded(), name: name, directory: fd, replace: true); try check()
        }
        deinit { close(fd) }
    }
    private static func existingWholeLedger(_ base: URL) throws -> WholeLedger? {
        let fd = try AnnotationFiles.root(base); defer { close(fd) }
        return try OwnerBundleNode.at(wholeDirectory, parent: fd, directory: true) == nil ? nil :
            WholeLedger(base, expectedBase: OwnerBundleNode(fd: fd, directory: true), existingOnly: true)
    }
    // A leftover session witness is attributable only to an exact completed
    // operation. Neither absence nor a mismatched ledger creates new evidence.
    static func withRetiredVideoProofs<T>(base: URL, practices: Set<UUID>,
        inspect: ([UUID: (OwnerPracticeDeletionCommand, Set<UUID>, [Target])]) throws -> T) throws -> T {
        let anchor = try OwnerBundleAnchor(base)
        let oldNode = try OwnerBundleNode.at(directoryName, parent: anchor.fd, directory: true)
        let newNode = try OwnerBundleNode.at(wholeDirectory, parent: anchor.fd, directory: true)
        let old = try oldNode.map { _ in try Ledger(base, existingOnly: true) }
        let new = try newNode.map { _ in try WholeLedger(base, expectedBase: OwnerBundleNode(fd: anchor.fd, directory: true), existingOnly: true) }
        func check() throws {
            try anchor.check()
            try old?.check()
            try new?.check()
            guard old?.node == oldNode, new?.node == newNode,
                  try OwnerBundleNode.at(directoryName, parent: anchor.fd, directory: true) == oldNode,
                  try OwnerBundleNode.at(wholeDirectory, parent: anchor.fd, directory: true) == newNode
            else { throw OwnerTelemetryError.integrity }
        }
        try check()
        if let old, flock(old.fd, LOCK_SH | LOCK_NB) != 0 { throw OwnerTelemetryError.unavailable }
        defer { if let old { flock(old.fd, LOCK_UN) } }
        if let new, flock(new.fd, LOCK_SH | LOCK_NB) != 0 { throw OwnerTelemetryError.unavailable }
        defer { if let new { flock(new.fd, LOCK_UN) } }
        var result: [UUID: (OwnerPracticeDeletionCommand, Set<UUID>, [Target])] = [:]
        for id in practices {
            let legacy = try old?.load(id), current = try new?.load(id)
            guard legacy == nil || current == nil else { throw OwnerTelemetryError.integrity }
            if let current, current.localComplete {
                result[id] = try (current.command, Set(current.effectiveRecordingIDs), current.targets)
            } else if let legacy, legacy.localComplete {
                let command = try legacy.command
                result[id] = (command, Set(command.recordingIDs), legacy.targets)
            }
        }
        let inspected = try inspect(result)
        try check()
        return inspected
    }

    static func wholeIntent(base: URL, practiceID: UUID) throws -> WholePracticeIntent? {
        let value = try existingWholeLedger(base)?.load(practiceID)
        if value != nil { guard try legacyStatus(base: base, practiceID: practiceID) == nil else { throw OwnerTelemetryError.integrity } }
        return value
    }
    public static func status(base: URL, practiceID: UUID) throws -> OwnerPracticeDeletionStatus? {
        let legacy = try legacyStatus(base: base, practiceID: practiceID), current = try wholeIntent(base: base, practiceID: practiceID)
        guard legacy == nil || current == nil else { throw OwnerTelemetryError.integrity }
        guard let current else { return legacy }
        return try .init(command: current.command, localComplete: current.localComplete,
            peerComplete: current.peerComplete, effectiveRecordingIDs: current.effectiveRecordingIDs,
            localDevice: current.device, peerAcknowledgmentBytes: current.peerAcknowledgmentBytes)
    }
    public static func pending(base: URL) throws -> [OwnerPracticeDeletionStatus] {
        var history: PracticeHistoryAdmission.History?
        return try pending(base: base, history: &history)
    }
    static func admissionHistory(base: URL) throws -> PracticeHistoryAdmission.History {
        var history: PracticeHistoryAdmission.History? = .init()
        _ = try pending(base: base, history: &history)
        guard let history else { throw OwnerTelemetryError.integrity }
        return history
    }
    private static func pending(base: URL, history: inout PracticeHistoryAdmission.History?) throws -> [OwnerPracticeDeletionStatus] {
        var result = try legacyPending(base: base, history: &history)
        var seen = Set(result.map { $0.command.practiceID })
        if let ledger = try existingWholeLedger(base) {
            for name in try AnnotationFiles.names(ledger.fd, limit: 513) where name != "identity.json" {
                guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))),
                      name == id.uuidString.lowercased() + ".json", let value = try ledger.load(id),
                      seen.insert(id).inserted else { throw OwnerTelemetryError.integrity }
                let command = try value.command
                history?.record(command, ids: value.effectiveRecordingIDs, targets: value.targets)
                result.append(.init(command: command, localComplete: value.localComplete,
                    peerComplete: value.peerComplete, effectiveRecordingIDs: value.effectiveRecordingIDs,
                    localDevice: value.device, peerAcknowledgmentBytes: value.peerAcknowledgmentBytes))
            }
        }
        guard result.count <= 512 else { throw OwnerTelemetryError.capacity }; return result
    }
    public static func makeWholePracticeCommand(base: URL, authority: OwnerPracticeIdentity, practiceID: UUID,
        requester: OwnerPracticeDevice) throws -> OwnerPracticeDeletionCommand {
        if let retained = try status(base: base, practiceID: practiceID) {
            guard retained.command.schemaVersion == 2 else { throw OwnerTelemetryError.integrity }
            try retained.command.requireOwner(authority); return retained.command
        }
        let candidate = try OwnerPracticeDeletionCommand.wholePractice(operationID: UUID(), authority: authority,
            practiceID: practiceID, recordingIDs: [], requester: requester)
        let video = try VideoMotionStore.existingForDeletion(base: base); defer { video?.close() }
        let receipts = try OwnerPracticeReceiptStore(base: base), publication = try receipts.acquirePublicationLease()
        defer { withExtendedLifetime(publication) {} }
        try OwnerPracticeBundle.recoverEmptyStages(in: receipts, holding: publication)
        let plan = try wholeInventory(candidate, base: base, authority: authority, receipts: receipts,
                                      holding: publication, video: video)
        return try .wholePractice(operationID: candidate.operationID, authority: authority, practiceID: practiceID,
            recordingIDs: Array(plan.ids), requester: requester)
    }
    private struct WholePlan {
        var targets: [Target] = [], ids: Set<UUID> = [], contexts: [UUID: OwnerRecordingContext] = [:]
        var telemetry: OwnerPracticeTelemetry?
        var digests: [UUID: String] { contexts.mapValues(\.rawMetadataDigest) }
    }
    private static func target(_ path: [String], base: URL, directory: Bool, preserve: Bool = false) throws -> Target? {
        var parent = try AnnotationFiles.root(base); defer { close(parent) }
        for part in path.dropLast() {
            guard try OwnerBundleNode.at(part, parent: parent, directory: true) != nil else { return nil }
            let next = try AnnotationFiles.directory(part, parent: parent, create: false); close(parent); parent = next
        }
        guard let name = path.last, let node = try OwnerBundleNode.at(name, parent: parent, directory: directory) else { return nil }
        return .init(path: path, node: node, directory: directory, preserve: preserve)
    }
    /// Both ledger versions must reject stage IDs already in another practice,
    /// even if the importer stopped before extracting the conflicting set.
    private static func otherVideoRecordingIDs(_ video: VideoMotionStore, command: OwnerPracticeDeletionCommand)
        throws -> Set<UUID> {
        var ids = Set<UUID>()
        let ns = try AnnotationFiles.root(video.directoryURL); defer { close(ns) }
        for name in try AnnotationFiles.names(ns, limit: 2048) where UUID(uuidString: name)?.uuidString.lowercased() == name {
            let dir = try AnnotationFiles.directory(name, parent: ns, create: false); defer { close(dir) }
            let binding = try VideoMotionSession.decode(OwnerBundleIO.required("revision-000001.json", directory: dir,
                limit: VideoMotionSession.maximumBytes)).binding
            try command.requireOwner(binding.preparation.authority)
            if binding.practiceID != command.practiceID { ids.insert(binding.recordingID) }
        }
        return ids
    }
    private static func wholeInventory(_ command: OwnerPracticeDeletionCommand, base: URL, authority: OwnerPracticeIdentity,
        receipts: OwnerPracticeReceiptStore, holding publication: OwnerPracticePublicationLease,
        video: VideoMotionStore?, completedTelemetryProof: Data? = nil) throws -> WholePlan {
        var plan = WholePlan(), otherIDs: Set<UUID> = [], bindings: [UUID: VideoMotionBinding] = [:]
        func scope(_ owner: UUID, _ phone: UUID, _ watch: UUID, _ practice: UUID) throws -> Bool {
            guard owner == command.ownerID, phone == command.phoneInstallationEpoch,
                  watch == command.watchInstallationEpoch else { throw OwnerTelemetryError.integrity }
            return practice == command.practiceID
        }
        func contexts(_ values: [OwnerRecordingContext]) throws {
            for value in values {
                if try scope(value.ownerID, value.phoneInstallationEpoch, value.watchInstallationEpoch, value.practiceID) {
                    guard plan.contexts[value.recordingID].map({ $0 == value }) ?? true else { throw OwnerTelemetryError.integrity }
                    plan.ids.insert(value.recordingID); plan.contexts[value.recordingID] = value
                } else { otherIDs.insert(value.recordingID) }
            }
        }
        func add(_ path: [String], directory: Bool, preserve: Bool = false) throws {
            guard let value = try target(path, base: base, directory: directory, preserve: preserve) else { throw OwnerTelemetryError.integrity }
            plan.targets.append(value)
        }
        let root = try AnnotationFiles.root(base); defer { close(root) }
        if let video {
            for binding in try video.deletionInventory(practiceID: command.practiceID, authority: authority) {
                bindings[binding.recordingID] = binding; plan.ids.insert(binding.recordingID)
                try add([VideoMotionStore.directoryName, binding.sessionID.uuidString.lowercased()], directory: true)
            }
            otherIDs.formUnion(try otherVideoRecordingIDs(video, command: command))
        }
        if let completedTelemetryProof {
            // ACK expansion retains the original completed Record. Only its
            // exact pinned, empty directory may lack the removed telemetry file.
            try OwnerPracticeDeletionProof.validateWholeRecord(completedTelemetryProof, command: command, requireComplete: true)
            let proof = try OwnerPracticeDeletionProof.resumeWhole(base: base, bytes: completedTelemetryProof, command: command)
            proof.cancel()
        } else if try OwnerBundleNode.at(OwnerTelemetryStore.directoryName, parent: root, directory: true) != nil {
            let ns = try AnnotationFiles.directory(OwnerTelemetryStore.directoryName, parent: root, create: false); defer { close(ns) }
            if try OwnerBundleNode.at(command.practiceID.uuidString.lowercased(), parent: ns, directory: true) != nil {
                let dir = try AnnotationFiles.directory(command.practiceID.uuidString.lowercased(), parent: ns, create: false); defer { close(dir) }
                let value = try OwnerPracticeTelemetry.decode(OwnerBundleIO.required("telemetry.json", directory: dir, limit: OwnerPracticeTelemetry.maximumBytes))
                guard try scope(value.header.ownerID, value.header.phoneInstallationEpoch, value.header.watchInstallationEpoch, value.header.practiceID),
                      value.finalization != nil else { throw OwnerTelemetryError.integrity }
                try contexts(value.sets.map(\.context)); plan.telemetry = value
            }
        }
        for snapshot in try OwnerPracticeTransferInventory.snapshots(base: base) {
            try contexts(snapshot.sets.map(\.context))
            let receipt = snapshot.receipt
            if try scope(receipt.scope.ownerID, receipt.scope.phoneInstallationEpoch, receipt.scope.watchInstallationEpoch, receipt.practiceID) {
                try add([OwnerPracticeReceiptStore.directoryName, OwnerPracticeReceiptStore.name(receipt.practiceID, receipt.revision)], directory: true)
            }
        }
        for name in try AnnotationFiles.names(receipts.namespaceFD, limit: 258) where name.hasPrefix(".stage-") {
            let stage = try OwnerPracticeBundle.inspectDeletionStage(name, in: receipts, holding: publication, authority: authority)
            try contexts(stage.contexts)
            if stage.practiceID == command.practiceID {
                plan.targets.append(Target(path: [OwnerPracticeReceiptStore.directoryName, name], node: stage.node,
                                           directory: true, preserve: false))
            }
        }
        let owner = try AnnotationFiles.directory(OwnerPracticeStore.directoryName, parent: root, create: false); defer { close(owner) }
        let retained = try AnnotationFiles.directory("contexts", parent: owner, create: false); defer { close(retained) }
        for name in try AnnotationFiles.names(retained, limit: OwnerPracticeStore.maximumContexts) {
            guard let id = UUID(uuidString: name), id.uuidString == name else { throw OwnerTelemetryError.integrity }
            let dir = try AnnotationFiles.directory(name, parent: retained, create: false); defer { close(dir) }
            guard let bytes = try AnnotationFiles.read("context.json", directory: dir, limit: OwnerRecordingContext.maximumBytes) else {
                guard try AnnotationFiles.names(dir, limit: 4).isEmpty else { throw OwnerTelemetryError.integrity }; continue
            }
            let value = try OwnerRecordingContext.decode(bytes, rawMetadataBytes: OwnerBundleIO.required("metadata.json", directory: dir, limit: RecordingLimits.metadataBytes))
            guard value.recordingID == id else { throw OwnerTelemetryError.integrity }
            guard try AnnotationFiles.names(dir, limit: 4) == ["context.json", "metadata.json"] else { throw OwnerTelemetryError.integrity }
            try contexts([value])
            if value.practiceID == command.practiceID { try add([OwnerPracticeStore.directoryName,"contexts",name], directory: true, preserve: true) }
        }
        let paths = try RecordingPaths(base: base)
        for (area, url) in [("inbox", paths.inboxRoot), ("outbox", paths.outboxRoot)] {
            let fd = try AnnotationFiles.root(url); defer { close(fd) }
            for name in try AnnotationFiles.names(fd, limit: 4096) {
                if area == "inbox", UUID(uuidString: name)?.uuidString == name { continue }
                if name.hasPrefix(".owner-readback-") || name.hasPrefix(".owner-export-") {
                    let stageURL = url.appendingPathComponent(name)
                    let manifest = try exportStage(name, parent: fd, url: stageURL)
                    let stage = try AnnotationFiles.directory(name, parent: fd, create: false); defer { close(stage) }
                    // For both layouts, verify the optional complete bundle semantically;
                    // unbundled exports use the already checked component/evidence join.
                    let stageNames = try AnnotationFiles.names(stage, limit: 65)
                    if stageNames.contains("bundle") {
                        let (input, size) = try AnnotationFiles.openFile("bundle", directory: stage); defer { close(input) }
                        let facts = try OwnerPracticeBundle.inspectOwnedArchiveFacts(input, size: size, authority: authority, practiceID: manifest.practiceID)
                        try contexts(facts.contexts)
                    } else { try contexts(OwnerPracticeBundle.evidence(manifest, directory: stage).projection.sets.map(\.context)) }
                    if try scope(manifest.ownerID, manifest.phoneInstallationEpoch, manifest.watchInstallationEpoch, manifest.practiceID) {
                        try add(["Recordings",area,name], directory: true)
                    }
                } else if name.hasSuffix(".practice.json") || name.hasSuffix(".practice-ack.json") {
                    struct Transfer: Codable { let receiptBytes: Data, fileName: String; let state: RecordingTransferState; let detail: String? }
                    struct Ack: Codable { let receiptBytes: Data, delivered: Bool }
                    let bytes = try OwnerBundleIO.required(name, directory: fd, limit: 32768), receipt: OwnerPracticeReceipt
                    if name.hasSuffix(".practice-ack.json") {
                        let record: Ack = try RecordingJSON.decode(bytes, limit: 32768)
                        receipt = try OwnerPracticeReceipt.decode(record.receiptBytes)
                    }
                    else {
                        let record: Transfer = try RecordingJSON.decode(bytes, limit: 32768)
                        receipt = try OwnerPracticeReceipt.decode(record.receiptBytes)
                        let key = OwnerBundleIO.digest(Data("\(receipt.practiceID.uuidString):\(receipt.revision):\(receipt.bundleSHA256)".utf8))
                        guard record.fileName == key + ".pslpractice", record.state != .received,
                              (record.detail?.utf8.count ?? 0) <= 512 else { throw OwnerTelemetryError.integrity }
                    }
                    let key = OwnerBundleIO.digest(Data("\(receipt.practiceID.uuidString):\(receipt.revision):\(receipt.bundleSHA256)".utf8))
                    guard name == key + (name.hasSuffix(".practice-ack.json") ? ".practice-ack.json" : ".practice.json") else { throw OwnerTelemetryError.integrity }
                    if try scope(receipt.scope.ownerID, receipt.scope.phoneInstallationEpoch, receipt.scope.watchInstallationEpoch, receipt.practiceID) {
                        // These are control records, not ownership evidence for raw IDs.
                        try add(["Recordings",area,name], directory: false)
                    }
                } else if !name.hasSuffix(".transfer.json") && !name.hasPrefix(".pending-auto-") {
                    let (input, size) = try AnnotationFiles.openFile(name, directory: fd); defer { close(input) }
                    guard size >= 8 else { throw OwnerTelemetryError.integrity }
                    let magic = try AnnotationFiles.readExactly(input, count: 8)
                    if unrelatedOutboxSibling(area: area, name: name, size: size, magic: magic) { continue }
                    if magic == OwnerPracticeBundle.magic {
                        let shallow = try OwnerPracticeBundle.parse(input, size: size)
                        let facts = try OwnerPracticeBundle.inspectOwnedArchiveFacts(input, size: size, authority: authority, practiceID: shallow.manifest.practiceID)
                        try contexts(facts.contexts)
                        if facts.parsed.manifest.practiceID == command.practiceID { try add(["Recordings",area,name], directory: false) }
                    } else { guard magic == Data("PSLBND01".utf8) else { throw OwnerTelemetryError.integrity } }
                }
            }
        }
        plan.ids.formUnion(command.recordingIDs)
        guard plan.ids.count <= 768, plan.ids.isDisjoint(with: otherIDs) else { throw OwnerTelemetryError.integrity }
        for (id, binding) in bindings {
            if let context = plan.contexts[id] {
                guard context.acceptedSetup == binding.preparation.draft else { throw OwnerTelemetryError.integrity }
            }
        }
        return plan
    }
    /// For bare UUID filenames in the outbox, preserve an unrelated
    /// tiny file that cannot contain either archive framing (8 + 4 + 32),
    /// and never treat a recognizable fragment, producer stage or inbox
    /// payload as unrelated. Both inventory passes use the same rule.
    private static func unrelatedOutboxSibling(area: String, name: String, size: Int, magic: Data) -> Bool {
        guard area == "outbox", size < 44, !magic.starts(with: "PSL".utf8),
              let id = UUID(uuidString: String(name.prefix(36))) else { return false }
        return name == id.uuidString + ".pslpractice"
    }

    private static func validStage(_ name: String) -> Bool {
        guard name.hasPrefix(".incoming-") else { return false }
        let text = String(name.dropFirst(10))
        if UUID(uuidString: text)?.uuidString == text { return true }
        guard text.count == 73 else { return false }
        let first = String(text.prefix(36)), last = String(text.suffix(36))
        return text == first + "-" + last && UUID(uuidString: first)?.uuidString == first && UUID(uuidString: last)?.uuidString == last
    }
    private final class WholeCapture {
        let fd: Int32
        init(_ id: UUID, paths: RecordingPaths) throws {
            let root = try AnnotationFiles.root(paths.rawRoot); defer { close(root) }
            let name = ".capture-" + id.uuidString + ".lock"
            guard let original = try OwnerBundleNode.at(name, parent: root, directory: false) else { fd = -1; return }
            let value = openat(root, name, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
            guard value >= 0 else { throw AnnotationFiles.error("open existing capture lease") }
            do {
                guard try OwnerBundleNode(fd: value, directory: false) == original,
                      flock(value, LOCK_EX | LOCK_NB) == 0,
                      try OwnerBundleNode.at(name, parent: root, directory: false) == original else { throw OwnerTelemetryError.unavailable }
            } catch { close(value); throw error }
            fd = value
        }
        deinit { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
    }
    private static func checkedRaw(_ fd: Int32, root: URL, id: UUID, digest: String?) throws {
        guard let digest else { throw OwnerTelemetryError.integrity }
        let bytes = try OwnerBundleIO.required("metadata.json", directory: fd, limit: RecordingLimits.metadataBytes)
        let metadata = try RecordingChunkCodec.decodeMetadata(bytes)
        guard metadata.recordingID == id, RecordingChunkCodec.digest(bytes) == digest,
              try RecordingChunkCodec.encodeMetadata(metadata) == bytes else { throw OwnerTelemetryError.integrity }
        let parent = try OwnerBundleAnchor(root)
        let node = try OwnerBundleNode(fd: fd, directory: true)
        guard try OwnerBundleNode.at(id.uuidString, parent: parent.fd, directory: true) == node else {
            throw OwnerTelemetryError.integrity
        }
        // Inspect chunks, their clock and their manifest under the actual
        // recording parent. A valid metadata file cannot vouch for siblings.
        let report = try RecordingStore.inspect(root: root, recordingID: id)
        guard report.metadata == metadata, report.status == .finalized || report.status == .interrupted else {
            throw OwnerTelemetryError.integrity
        }
        for name in try AnnotationFiles.names(fd, limit: RecordingLimits.directoryEntries) {
            if name.hasPrefix(".pending-") {
                guard let token = UUID(uuidString: String(name.dropFirst(9))),
                      name == ".pending-" + token.uuidString else { throw OwnerTelemetryError.integrity }
            }
            let (file, _) = try AnnotationFiles.openFile(name, directory: fd); close(file)
        }
        try parent.check()
        guard try OwnerBundleNode.at(id.uuidString, parent: parent.fd, directory: true) == node else {
            throw OwnerTelemetryError.integrity
        }
    }
    private static func checkedRawArchive(_ name: String, parent: Int32, id: UUID, digest: String?) throws {
        guard let digest else { throw OwnerTelemetryError.integrity }
        let (input, size) = try AnnotationFiles.openFile(name, directory: parent); defer { close(input) }
        let metadata = try RecordingArchive.inspectOwnedMetadata(size: size, expectedID: id) {
            try AnnotationFiles.readExactly(input, count: $0)
        }
        guard RecordingChunkCodec.digest(metadata) == digest else { throw OwnerTelemetryError.integrity }
    }
    /// Both executors can remove these private directories, including when
    /// the ordinary raw directory is missing. Outbox ownership differs by version.
    private static func privateCopies(_ id: UUID, base: URL, paths: RecordingPaths, digest: String?,
                                      retained: [Target]? = nil, legacyContext: OwnerRecordingContext? = nil) throws -> [Target] {
        var result: [Target] = []
        func add(_ path: [String], directory: Bool) throws {
            guard let value = try target(path, base: base, directory: directory) else { throw OwnerTelemetryError.integrity }
            result.append(value)
        }
        for (area, url) in [("raw", paths.rawRoot), ("notes", paths.notesRoot), ("inbox", paths.inboxRoot)] {
            let root = try AnnotationFiles.root(url); defer { close(root) }
            guard try OwnerBundleNode.at(id.uuidString, parent: root, directory: true) != nil else { continue }
            guard digest != nil else { throw OwnerTelemetryError.integrity }
            let dir = try AnnotationFiles.directory(id.uuidString, parent: root, create: false); defer { close(dir) }
            if area == "raw" { try checkedRaw(dir, root: url, id: id, digest: digest) }
            else if area == "inbox" {
                for name in try AnnotationFiles.names(dir, limit: 4096) { try checkedRawArchive(name, parent: dir, id: id, digest: digest) }
            } else {
                var allowed = Set(["capture-events.json","labels.json","receipt.json","receipt-ack.json"])
                if legacyContext != nil { allowed.insert("derived.json") }
                let names = try AnnotationFiles.names(dir, limit: allowed.count)
                guard Set(names).isSubset(of: allowed) else { throw OwnerTelemetryError.integrity }
                var timeline: CaptureTimeline?
                if let bytes = try AnnotationFiles.read("capture-events.json", directory: dir, limit: SessionAnnotationsStore.timelineLimit) {
                    let value: CaptureTimeline = try RecordingJSON.decode(bytes, limit: SessionAnnotationsStore.timelineLimit)
                    try value.validate(metadata: legacyContext?.metadata)
                    guard value.recordingID == id else { throw OwnerTelemetryError.integrity }; timeline = value
                }
                if let bytes = try AnnotationFiles.read("labels.json", directory: dir, limit: SessionAnnotationsStore.labelsLimit) {
                    let value: RecordingLabelHistory = try RecordingJSON.decode(bytes, limit: SessionAnnotationsStore.labelsLimit)
                    guard value.recordingID == id else { throw OwnerTelemetryError.integrity }; try value.validate(timeline: timeline)
                }
                var receipt: RecordingArchiveReceipt?
                if let bytes = try AnnotationFiles.read("receipt.json", directory: dir, limit: 8192) {
                    let value: RecordingArchiveReceipt = try RecordingJSON.decode(bytes, limit: 8192)
                    try value.validate(); guard value.recordingID == id else { throw OwnerTelemetryError.integrity }
                    receipt = value
                }
                if let bytes = try AnnotationFiles.read("receipt-ack.json", directory: dir, limit: 4096) {
                    let acknowledgment: RecordingReceiptAcknowledgment = try RecordingJSON.decode(bytes, limit: 4096)
                    guard let receipt, acknowledgment.recordingID == id,
                          acknowledgment.digest == receipt.bundleSHA256 else { throw OwnerTelemetryError.integrity }
                }
                if names.contains("derived.json") {
                    // Historical v1 private results accompanied the recording's
                    // checked timeline and receipt. Never extend v2's allowlist.
                    guard timeline != nil, receipt != nil else { throw OwnerTelemetryError.integrity }
                    let (file, _) = try AnnotationFiles.openFile("derived.json", directory: dir)
                    close(file)
                }
            }
            try add(["Recordings",area,id.uuidString], directory: true)
        }
        let raw = try AnnotationFiles.root(paths.rawRoot); defer { close(raw) }
        for name in try AnnotationFiles.names(raw, limit: 4096) {
            if UUID(uuidString: name)?.uuidString == name { continue }
            if name.hasPrefix(".capture-"), name.hasSuffix(".lock"),
               let captureID = UUID(uuidString: String(name.dropFirst(9).dropLast(5))),
               name == ".capture-" + captureID.uuidString + ".lock" {
                _ = try OwnerBundleNode.at(name, parent: raw, directory: false); continue
            }
            guard validStage(name) else { throw OwnerTelemetryError.integrity }
            let stage = try AnnotationFiles.directory(name, parent: raw, create: false); defer { close(stage) }
            let children = try AnnotationFiles.names(stage, limit: RecordingLimits.directoryEntries)
            let path = ["Recordings","raw",name]
            if children.isEmpty, let child = retained?.first(where: { $0.path.count == 4 && Array($0.path.prefix(3)) == path }) {
                if child.path[3] == id.uuidString { try add(path, directory: true) }
                continue
            }
            if children.isEmpty {
                let suffix = String(name.dropFirst(10)), text = String(suffix.prefix(36))
                guard suffix.count == 73, let stageID = UUID(uuidString: text), stageID.uuidString == text else { throw OwnerTelemetryError.integrity }
                if stageID != id { continue }
                let rawPath = ["Recordings","raw",id.uuidString]
                let original = retained?.contains(where: { $0.path == path }) == true
                guard digest != nil, original || result.contains(where: { $0.path == rawPath }) else { throw OwnerTelemetryError.integrity }
                let node = try OwnerBundleNode(fd: stage, directory: true)
                guard try OwnerBundleNode.at(name, parent: raw, directory: true) == node else { throw OwnerTelemetryError.integrity }
                result.append(Target(path: path, node: node, directory: true, preserve: false))
                continue
            }
            guard children.count == 1, UUID(uuidString: children[0])?.uuidString == children[0] else { throw OwnerTelemetryError.integrity }
            let stageIdentity = String(name.dropFirst(10))
            guard stageIdentity.count == 36 || stageIdentity.hasPrefix(children[0] + "-") else { throw OwnerTelemetryError.integrity }
            guard children[0] == id.uuidString else { continue }
            let child = try AnnotationFiles.directory(children[0], parent: stage, create: false); defer { close(child) }
            try checkedRaw(child, root: paths.rawRoot.appendingPathComponent(name), id: id, digest: digest)
            try add(path, directory: true); try add(path + [id.uuidString], directory: true)
        }
        return result
    }
    private static func wholeCopies(_ id: UUID, base: URL, paths: RecordingPaths, digest: String?,
                                    retained: [Target]? = nil) throws -> [Target] {
        var result = try privateCopies(id, base: base, paths: paths, digest: digest, retained: retained)
        func add(_ path: [String], directory: Bool) throws {
            guard let value = try target(path, base: base, directory: directory) else { throw OwnerTelemetryError.integrity }
            result.append(value)
        }
        for (area, url) in [("inbox", paths.inboxRoot), ("outbox", paths.outboxRoot)] {
        let outbox = try AnnotationFiles.root(url); defer { close(outbox) }
        for name in try AnnotationFiles.names(outbox, limit: 4096) {
            if area == "inbox", UUID(uuidString: name)?.uuidString == name { continue }
            if area == "outbox", name.hasSuffix(".transfer.json") {
                guard let candidate = UUID(uuidString: String(name.dropLast(14))), name == candidate.uuidString + ".transfer.json" else { throw OwnerTelemetryError.integrity }
                guard candidate == id else { continue }
                guard digest != nil, let record = try RecordingTransferLedger(root: paths.outboxRoot).load(id) else { throw OwnerTelemetryError.integrity }
                try record.validate(); try add(["Recordings",area,name], directory: false); continue
            }
            if name.hasPrefix(".owner-") || name.hasSuffix(".practice.json") || name.hasSuffix(".practice-ack.json") { continue }
            let (input, size) = try AnnotationFiles.openFile(name, directory: outbox); defer { close(input) }
            guard size >= 8 else { throw OwnerTelemetryError.integrity }
            let magic = try AnnotationFiles.readExactly(input, count: 8)
            if unrelatedOutboxSibling(area: area, name: name, size: size, magic: magic) { continue }
            if magic == OwnerPracticeBundle.magic { continue }
            guard magic == Data("PSLBND01".utf8) else { throw OwnerTelemetryError.integrity }
            let length = try AnnotationFiles.readExactly(input, count: 4).enumerated().reduce(0) { $0 | (Int($1.element) << (8 * $1.offset)) }
            guard length > 0, length <= 65536 else { throw OwnerTelemetryError.integrity }
            let index: OwnerPracticeBundle.RawIndex = try RecordingJSON.decode(AnnotationFiles.readExactly(input, count: length), limit: 65536)
            guard index.recordingID == id else { continue }
            _ = try OwnerPracticeBundle.rawIndex(url.appendingPathComponent(name), expected: id)
            try checkedRawArchive(name, parent: outbox, id: id, digest: digest)
            try add(["Recordings",area,name], directory: false)
        }
        }
        return result
    }
    private static func requireOriginalCopies(_ current: [Target], retained: [[String]: Target], base: URL) throws {
        for value in current {
            guard let original = retained[value.path], original.node == value.node, original.directory == value.directory else { throw OwnerTelemetryError.integrity }
        }
        // Compare original ancestors too. In particular, moving an original raw
        // child into a replacement staging parent does not bless that parent.
        for value in current where value.path.count == 4 {
            let parent = Array(value.path.dropLast())
            guard let original = retained[parent],
                  try target(parent, base: base, directory: true)?.node == original.node else { throw OwnerTelemetryError.integrity }
        }
    }
    private static func removeWhole(_ value: Target, baseFD: Int32, retained: [[String]: Target],
        requireRoot: () throws -> Void, afterAcknowledgment: (() throws -> Void)? = nil) throws {
        try requireRoot()
        // Traverse only the original opened base. Reopening its former URL here
        // could adopt a replacement container carrying the same child inodes.
        var parent = dup(baseFD)
        guard parent >= 0 else { throw AnnotationFiles.error("duplicate original deletion base") }
        defer { close(parent) }
        for index in 0..<(value.path.count - 1) {
            let prefix = Array(value.path.prefix(index + 1)), name = value.path[index]
            guard let node = try OwnerBundleNode.at(name, parent: parent, directory: true) else {
                guard retained[prefix]?.preserve == false else { throw OwnerTelemetryError.integrity }; return
            }
            if let original = retained[prefix] { guard original.node == node else { throw OwnerTelemetryError.integrity } }
            let next = try AnnotationFiles.directory(name, parent: parent, create: false)
            do { guard try OwnerBundleNode(fd: next, directory: true) == node else { throw OwnerTelemetryError.integrity } }
            catch { close(next); throw error }
            close(parent); parent = next
        }
        let name = value.path.last!
        guard let node = try OwnerBundleNode.at(name, parent: parent, directory: value.directory) else {
            guard !value.preserve else { throw OwnerTelemetryError.integrity }; return
        }
        guard node == value.node else { throw OwnerTelemetryError.integrity }
        if value.directory {
            let dir = try AnnotationFiles.directory(name, parent: parent, create: false); defer { close(dir) }
            guard try OwnerBundleNode(fd: dir, directory: true) == value.node else { throw OwnerTelemetryError.integrity }
            if value.path.count == 3, value.path[0] == "Recordings", value.path[1] == "raw", validStage(name) {
                guard try AnnotationFiles.names(dir, limit: RecordingLimits.directoryEntries).isEmpty else { throw OwnerTelemetryError.integrity }
            } else if value.path.count == 3, value.path[0] == "Recordings", value.path[1] == "notes" {
                let names = try AnnotationFiles.names(dir, limit: 4)
                let order = ["receipt-ack.json", "labels.json", "receipt.json", "capture-events.json"]
                guard Set(names).isSubset(of: Set(order)) else { throw OwnerTelemetryError.integrity }
                // Durably remove the ACK before its receipt, and labels before
                // their timeline. Every interrupted prefix remains verifiable.
                for note in order where names.contains(note) {
                    try requireRoot()
                    guard try OwnerBundleNode.at(name, parent: parent, directory: true) == value.node,
                          unlinkat(dir, note, 0) == 0 else { throw OwnerTelemetryError.integrity }
                    try AnnotationFiles.sync(dir)
                    if note == "receipt-ack.json" { try afterAcknowledgment?() }
                }
            } else {
                try requireRoot()
                var budget = 16_384; try OwnerBundleIO.removeTree(dir, remaining: &budget)
            }
            try AnnotationFiles.sync(dir)
        }
        try requireRoot()
        guard try OwnerBundleNode.at(name, parent: parent, directory: value.directory) == value.node else { throw OwnerTelemetryError.integrity }
        if !value.preserve, unlinkat(parent, name, value.directory ? AT_REMOVEDIR : 0) != 0 {
            throw AnnotationFiles.error("remove checked whole-practice copy")
        }
        try AnnotationFiles.sync(parent)
    }
    /// A moved or copied import can survive the disappearance of a pinned
    /// target. Never adopt its new name. Allow only verified, disjoint owners
    /// of other practice IDs on retry and before recording completion.
    private static func checkReceiptNamespace(_ targets: [Target], command: OwnerPracticeDeletionCommand, ids: [UUID],
        receipts: OwnerPracticeReceiptStore, holding publication: OwnerPracticePublicationLease,
        authority: OwnerPracticeIdentity, completing: Bool) throws {
        let pinned = targets.filter { $0.path.count == 2 && $0.path.first == OwnerPracticeReceiptStore.directoryName }
        let effective = Set(ids)
        try receipts.check()
        for name in try AnnotationFiles.names(receipts.namespaceFD, limit: 258)
            where name != "identity.json" && name != ".publication.lock" {
            guard let node = try OwnerBundleNode.at(name, parent: receipts.namespaceFD, directory: true) else {
                throw OwnerTelemetryError.integrity
            }
            if let original = pinned.first(where: { $0.path[1] == name || $0.node == node }) {
                guard !completing, original.path[1] == name, original.node == node else { throw OwnerTelemetryError.integrity }
                continue // Checked against the command before any local removal.
            }
            if name.hasPrefix(".stage-") {
                let stage = try OwnerPracticeBundle.inspectDeletionStage(name, in: receipts, holding: publication, authority: authority)
                guard stage.node == node, stage.practiceID != command.practiceID,
                      effective.isDisjoint(with: stage.contexts.map(\.recordingID)) else { throw OwnerTelemetryError.integrity }
            } else {
                let parts = name.components(separatedBy: "-r")
                guard parts.count == 2, let practice = UUID(uuidString: parts[0]), let revision = Int64(parts[1]),
                      practice != command.practiceID, name == OwnerPracticeReceiptStore.name(practice, revision) else {
                    throw OwnerTelemetryError.integrity
                }
                let receipt = try receipts.open(practiceID: practice, revision: revision).receipt
                guard effective.isDisjoint(with: receipt.recordingIDs),
                      receipt.scope.ownerID == command.ownerID,
                      receipt.scope.phoneInstallationEpoch == command.phoneInstallationEpoch,
                      receipt.scope.watchInstallationEpoch == command.watchInstallationEpoch,
                      try OwnerBundleNode.at(name, parent: receipts.namespaceFD, directory: true) == node else {
                    throw OwnerTelemetryError.integrity
                }
            }
        }
        try receipts.check()
    }
    /// V1 carries IDs but no metadata proofs. Rebuild the proof from still
    /// retained evidence while the recording transactions are held. Complete
    /// this pass for every ID before writing even the first tombstone.
    private static func checkLegacyRaw(_ intent: Intent, base: URL, paths: RecordingPaths,
                                       receiptContexts: [OwnerRecordingContext]) throws -> [Target] {
        let command = try intent.command
        var contexts: [UUID: OwnerRecordingContext] = [:]
        func include(_ context: OwnerRecordingContext) throws {
            let id = context.recordingID
            guard context.practiceID == command.practiceID, context.ownerID == command.ownerID,
                  context.phoneInstallationEpoch == command.phoneInstallationEpoch,
                  context.watchInstallationEpoch == command.watchInstallationEpoch,
                  command.recordingIDs.contains(id),
                  contexts[id].map({ $0 == context }) ?? true else { throw OwnerTelemetryError.integrity }
            contexts[id] = context
        }
        for context in receiptContexts { try include(context) }
        for target in intent.targets where target.path.first == OwnerPracticeStore.directoryName {
            let path = target.path
            guard target.directory, target.preserve, path.count == 3, path[1] == "contexts" else {
                throw OwnerTelemetryError.integrity
            }
            let dir = try OwnerBundleAnchor(path.reduce(base) { $0.appendingPathComponent($1) })
            guard try OwnerBundleNode(fd: dir.fd, directory: true) == target.node else { throw OwnerTelemetryError.integrity }
            let names = try AnnotationFiles.names(dir.fd, limit: 2)
            if names.isEmpty { continue }
            guard names == ["context.json", "metadata.json"] else { throw OwnerTelemetryError.integrity }
            let context = try OwnerRecordingContext.decode(OwnerBundleIO.required("context.json", directory: dir.fd,
                limit: OwnerRecordingContext.maximumBytes), rawMetadataBytes: OwnerBundleIO.required("metadata.json",
                    directory: dir.fd, limit: RecordingLimits.metadataBytes))
            guard context.recordingID.uuidString == path[2] else { throw OwnerTelemetryError.integrity }
            try include(context)
            try dir.check()
        }
        if intent.telemetry {
            let dir = try OwnerBundleAnchor(base.appendingPathComponent(OwnerTelemetryStore.directoryName)
                .appendingPathComponent(command.practiceID.uuidString.lowercased()))
            // An interrupted completion can already have removed the payload.
            // Absence supplies no authority for any remaining private copy.
            if let bytes = try AnnotationFiles.read("telemetry.json", directory: dir.fd, limit: OwnerPracticeTelemetry.maximumBytes) {
                let telemetry = try OwnerPracticeTelemetry.decode(bytes)
                guard telemetry.finalization != nil else { throw OwnerTelemetryError.integrity }
                for set in telemetry.sets { try include(set.context) }
            }
            try dir.check()
        }
        var emptyParents: [Target] = []
        for id in command.recordingIDs {
            let copies = try privateCopies(id, base: base, paths: paths, digest: contexts[id]?.rawMetadataDigest,
                                           legacyContext: contexts[id])
            let populated = Set(copies.filter { $0.path.count == 4 }.map { $0.path[2] })
            emptyParents += copies.filter { copy in
                copy.path.count == 3 && copy.path[1] == "raw" && copy.path[2].hasPrefix(".incoming-" + id.uuidString + "-")
                    && !populated.contains(copy.path[2])
            }
        }
        return emptyParents
    }
    /// A crash after the raw rename can leave the current-format parent
    /// empty. Remove it while the live raw evidence still proves ownership.
    /// V1 cannot reconstruct that proof after removing the live recording.
    private static func removeEmptyLegacyParents(_ parents: [Target], paths: RecordingPaths) throws {
        guard !parents.isEmpty else { return }
        let raw = try OwnerBundleAnchor(paths.rawRoot)
        for parent in parents {
            let name = parent.path[2]
            let stage = try AnnotationFiles.directory(name, parent: raw.fd, create: false)
            defer { close(stage) }
            try raw.check()
            guard try OwnerBundleNode(fd: stage, directory: true) == parent.node,
                  try AnnotationFiles.names(stage, limit: 0).isEmpty,
                  try OwnerBundleNode.at(name, parent: raw.fd, directory: true) == parent.node,
                  unlinkat(raw.fd, name, AT_REMOVEDIR) == 0 else { throw OwnerTelemetryError.integrity }
            try AnnotationFiles.sync(raw.fd)
        }
        try raw.check()
    }
    /// The persisted path alone never authorizes a recursive removal. An
    /// absent target may have been removed on an earlier attempt. Anything
    /// still present must match its original directory identity and scope.
    private static func revalidateReceipt(_ value: Target, command: OwnerPracticeDeletionCommand,
        authority: OwnerPracticeIdentity, receipts: OwnerPracticeReceiptStore,
        holding publication: OwnerPracticePublicationLease) throws -> [OwnerRecordingContext] {
        guard value.path.count == 2, value.path[0] == OwnerPracticeReceiptStore.directoryName,
              value.directory, !value.preserve else { throw OwnerTelemetryError.integrity }
        try receipts.check()
        let name = value.path[1]
        guard let node = try OwnerBundleNode.at(name, parent: receipts.namespaceFD, directory: true) else { return [] }
        guard node == value.node else { throw OwnerTelemetryError.integrity }
        let contexts: [OwnerRecordingContext]
        if name.hasPrefix(".stage-") {
            let stage = try OwnerPracticeBundle.inspectDeletionStage(name, in: receipts, holding: publication, authority: authority)
            guard stage.node == node, stage.practiceID == command.practiceID else { throw OwnerTelemetryError.integrity }
            contexts = stage.contexts
        } else {
            let fd = try AnnotationFiles.directory(name, parent: receipts.namespaceFD, create: false)
            defer { close(fd) }
            guard try OwnerBundleNode(fd: fd, directory: true) == node else { throw OwnerTelemetryError.integrity }
            let snapshot = try OwnerPracticeBundle.verify(directory: receipts.directoryURL.appendingPathComponent(name), fd: fd)
            let receipt = snapshot.receipt, scope = receipt.scope
            guard name == OwnerPracticeReceiptStore.name(command.practiceID, receipt.revision),
                  receipt.practiceID == command.practiceID, scope.ownerID == command.ownerID,
                  scope.phoneInstallationEpoch == command.phoneInstallationEpoch,
                  scope.watchInstallationEpoch == command.watchInstallationEpoch else { throw OwnerTelemetryError.integrity }
            if command.schemaVersion == 1 {
                guard try command.revisions.contains(receipt) else { throw OwnerTelemetryError.integrity }
            }
            contexts = snapshot.sets.map(\.context)
        }
        if command.schemaVersion == 1 {
            guard contexts.allSatisfy({ command.recordingIDs.contains($0.recordingID) }) else { throw OwnerTelemetryError.integrity }
        }
        try receipts.check()
        guard try OwnerBundleNode.at(name, parent: receipts.namespaceFD, directory: true) == node else {
            throw OwnerTelemetryError.integrity
        }
        return contexts
    }
    private static func revalidateWholeTarget(_ value: Target, intent: WholePracticeIntent, base: URL,
        authority: OwnerPracticeIdentity, receipts: OwnerPracticeReceiptStore, holding publication: OwnerPracticePublicationLease) throws {
        guard let current = try target(value.path, base: base, directory: value.directory) else { return }
        guard current.node == value.node else { throw OwnerTelemetryError.integrity }
        let command = try intent.command, path = value.path
        let digests = Dictionary(uniqueKeysWithValues: intent.rawMetadataProofs.map { ($0.recordingID, $0.metadataSHA256) })
        func check(_ contexts: [OwnerRecordingContext]) throws {
            for context in contexts {
                guard context.ownerID == command.ownerID, context.phoneInstallationEpoch == command.phoneInstallationEpoch,
                      context.watchInstallationEpoch == command.watchInstallationEpoch, context.practiceID == command.practiceID,
                      digests[context.recordingID] == context.rawMetadataDigest else { throw OwnerTelemetryError.integrity }
            }
        }
        let url = path.reduce(base) { $0.appendingPathComponent($1) }
        if path[0] == OwnerPracticeStore.directoryName {
            let fd = try AnnotationFiles.root(url); defer { close(fd) }
            let names = try AnnotationFiles.names(fd, limit: 4)
            if names.isEmpty { return }
            guard names == ["context.json","metadata.json"] else { throw OwnerTelemetryError.integrity }
            try check([OwnerRecordingContext.decode(OwnerBundleIO.required("context.json", directory: fd, limit: OwnerRecordingContext.maximumBytes),
                rawMetadataBytes: OwnerBundleIO.required("metadata.json", directory: fd, limit: RecordingLimits.metadataBytes))])
        } else if path[0] == OwnerPracticeReceiptStore.directoryName {
            try check(revalidateReceipt(value, command: command, authority: authority, receipts: receipts, holding: publication))
        } else if path[0] == "Recordings", ["inbox","outbox"].contains(path[1]) {
            if value.directory {
                if UUID(uuidString: path[2]) != nil { return } // rechecked under its actual transaction
                let parent = try AnnotationFiles.root(url.deletingLastPathComponent()); defer { close(parent) }
                let manifest = try exportStage(path[2], parent: parent, url: url)
                guard manifest.ownerID == command.ownerID, manifest.phoneInstallationEpoch == command.phoneInstallationEpoch,
                      manifest.watchInstallationEpoch == command.watchInstallationEpoch, manifest.practiceID == command.practiceID else { throw OwnerTelemetryError.integrity }
                let fd = try AnnotationFiles.root(url); defer { close(fd) }
                if try AnnotationFiles.names(fd, limit: 65).contains("bundle") {
                    let (input, size) = try AnnotationFiles.openFile("bundle", directory: fd); defer { close(input) }
                    try check(OwnerPracticeBundle.inspectOwnedArchiveFacts(input, size: size, authority: authority, practiceID: command.practiceID).contexts)
                } else { try check(OwnerPracticeBundle.evidence(manifest, directory: fd).projection.sets.map(\.context)) }
            } else {
                let parent = try AnnotationFiles.root(url.deletingLastPathComponent()); defer { close(parent) }
                let (input, size) = try AnnotationFiles.openFile(path[2], directory: parent); defer { close(input) }
                if size >= 8, try AnnotationFiles.readExactly(input, count: 8) == OwnerPracticeBundle.magic {
                    try check(OwnerPracticeBundle.inspectOwnedArchiveFacts(input, size: size, authority: authority, practiceID: command.practiceID).contexts)
                } else if path[2].hasSuffix(".practice.json") || path[2].hasSuffix(".practice-ack.json") {
                    struct Control: Decodable { let receiptBytes: Data }
                    guard size <= 32768, lseek(input, 0, SEEK_SET) == 0 else { throw OwnerTelemetryError.integrity }
                    let record = try JSONDecoder().decode(Control.self, from: AnnotationFiles.readExactly(input, count: size))
                    let receipt = try OwnerPracticeReceipt.decode(record.receiptBytes), scope = receipt.scope
                    guard scope.ownerID == command.ownerID, scope.phoneInstallationEpoch == command.phoneInstallationEpoch,
                          scope.watchInstallationEpoch == command.watchInstallationEpoch, receipt.practiceID == command.practiceID else { throw OwnerTelemetryError.integrity }
                } else { throw OwnerTelemetryError.integrity } // raw originals were removed under their transactions
            }
        }
    }
    /// Accepts the receiver's exact union on the existing serialized channel owner.
    /// ACK IDs install a denial first; only scoped metadata or checked absence can
    /// authorize the durable expansion. The original plan remains a pinned witness.
    public static func acknowledgeWholePractice(_ acknowledgment: OwnerPracticeDeletionAcknowledgment,
        base: URL, device: OwnerPracticeDevice, channel: PracticeSetupChannel, connectivity: RecordingConnectivity,
        fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws {
        let command = acknowledgment.command, bytes = try acknowledgment.encoded()
        guard command.schemaVersion == 2, command.requester == device, acknowledgment.device != device,
              let authority = try channel.readSnapshot().authority else { throw OwnerTelemetryError.integrity }
        try command.requireOwner(authority)
        try connectivity.requirePracticeDeletionBase(base)
        guard let ledger = try existingWholeLedger(base), let original = try ledger.load(command.practiceID),
              try original.command == command, original.device == device else { throw OwnerTelemetryError.integrity }
        if original.schemaVersion == 3 {
            guard original.peerAcknowledgmentBytes == bytes, original.effectiveRecordingIDs == acknowledgment.effectiveRecordingIDs else {
                throw OwnerTelemetryError.integrity
            }
        } else {
            guard original.localComplete, !original.peerComplete, original.effectiveRecordingIDs == command.recordingIDs else {
                throw OwnerTelemetryError.integrity
            }
        }
        let ids = acknowledgment.effectiveRecordingIDs
        let fence = try connectivity.beginWholePracticeDeletion(command, effectiveRecordingIDs: ids)
        func requireOwner() throws {
            try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
            try ledger.check()
            guard let current = try channel.readSnapshot().authority else { throw OwnerTelemetryError.integrity }
            try command.requireOwner(current)
        }
        try requireOwner()
        if original.peerComplete { return }
        try fault?(.beforeIntent); try requireOwner()
        func expand() throws {
            let video = try VideoMotionStore.existingForDeletion(base: base); defer { video?.close() }
            let paths = try RecordingPaths(base: base), notes = try AnnotationFiles.root(paths.notesRoot); defer { close(notes) }
            guard flock(notes, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }; defer { flock(notes, LOCK_UN) }
            let receipts = try OwnerPracticeReceiptStore(base: base), publication = try receipts.acquirePublicationLease()
            defer { withExtendedLifetime(publication) {} }
            guard flock(ledger.fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }; defer { flock(ledger.fd, LOCK_UN) }
            func requireRoot() throws {
                try requireOwner()
                let recordings = try AnnotationFiles.directory("Recordings", parent: ledger.anchor.fd, create: false); defer { close(recordings) }
                let currentNotes = try AnnotationFiles.directory("notes", parent: recordings, create: false); defer { close(currentNotes) }
                guard try OwnerBundleNode(fd: currentNotes, directory: true) == OwnerBundleNode(fd: notes, directory: true) else {
                    throw OwnerTelemetryError.integrity
                }
            }
            try requireRoot()
            guard let retained = try ledger.load(command.practiceID), try retained.encoded() == original.encoded() else {
                throw OwnerTelemetryError.integrity
            }
            var plan = try wholeInventory(command, base: base, authority: authority, receipts: receipts,
                                          holding: publication, video: video,
                completedTelemetryProof: retained.telemetryProofBytes)
            guard plan.ids.isSubset(of: Set(ids)), plan.telemetry == nil else { throw OwnerTelemetryError.integrity }
            var digests = Dictionary(uniqueKeysWithValues: retained.rawMetadataProofs.map { ($0.recordingID, $0.metadataSHA256) })
            for (id, digest) in plan.digests {
                guard digests[id].map({ $0 == digest }) ?? true else { throw OwnerTelemetryError.integrity }
                digests[id] = digest
            }
            for id in ids {
                try requireRoot()
                let capture = try WholeCapture(id, paths: paths)
                let transaction = try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot, nonblocking: true)
                defer { withExtendedLifetime((capture, transaction)) {} }
                let copies = try wholeCopies(id, base: base, paths: paths, digest: digests[id], retained: retained.targets)
                // Without scoped metadata, wholeCopies must prove every supported
                // raw/notes/staging source absent; it never treats UUIDs as ownership.
                guard digests[id] != nil || copies.isEmpty else { throw OwnerTelemetryError.integrity }
                plan.targets += copies
            }
            var targets = Dictionary(uniqueKeysWithValues: retained.targets.map { ($0.path, $0) })
            for target in plan.targets {
                if let old = targets[target.path] {
                    guard old.node == target.node, old.directory == target.directory, old.preserve == target.preserve else {
                        throw OwnerTelemetryError.integrity
                    }
                } else { targets[target.path] = target }
            }
            let expanded = WholePracticeIntent(schemaVersion: 3, commandBytes: retained.commandBytes, device: retained.device,
                effectiveRecordingIDs: ids,
                rawMetadataProofs: digests.sorted { $0.key.uuidString < $1.key.uuidString }.map { .init(recordingID: $0.key, metadataSHA256: $0.value) },
                targets: targets.values.sorted { $0.path.joined(separator: "/") < $1.path.joined(separator: "/") },
                telemetry: retained.telemetry, telemetryProofBytes: retained.telemetryProofBytes, localComplete: false, peerComplete: false,
                peerAcknowledgmentBytes: bytes, absentRawRecordingIDs: acknowledgment.additionalRecordingIDs.filter { digests[$0] == nil })
            try requireRoot(); try ledger.save(expanded)
        }
        if original.schemaVersion == 2 { try expand() }
        _ = try performWholePractice(command: command, base: base, device: device, channel: channel, connectivity: connectivity,
            fault: { stage in if stage != .beforeIntent { try fault?(stage) } })
        // Retain the original ledger witness across cleanup and both completion
        // writes. A restarted caller reaches here only with the same persisted ACK.
        guard flock(ledger.fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }; defer { flock(ledger.fd, LOCK_UN) }
        try requireOwner()
        guard var complete = try ledger.load(command.practiceID), complete.schemaVersion == 3,
              try complete.command == command, complete.device == device, complete.localComplete,
              complete.peerAcknowledgmentBytes == bytes, complete.effectiveRecordingIDs == ids else { throw OwnerTelemetryError.integrity }
        try fault?(.acknowledgmentLocalComplete); try requireOwner()
        complete.peerComplete = true; try ledger.save(complete)
    }
    public static func performWholePractice(command: OwnerPracticeDeletionCommand, base: URL, device: OwnerPracticeDevice,
        channel: PracticeSetupChannel, connectivity: RecordingConnectivity,
        fault: ((OwnerPracticeDeletionStage) throws -> Void)? = nil) throws -> OwnerPracticeDeletionAcknowledgment {
        guard command.schemaVersion == 2, let authority = try channel.readSnapshot().authority else { throw OwnerTelemetryError.integrity }
        try command.requireOwner(authority)
        let prior = try status(base: base, practiceID: command.practiceID)
        guard prior == nil || prior?.command == command else { throw OwnerTelemetryError.integrity }
        var ids = prior?.effectiveRecordingIDs ?? command.recordingIDs
        var fence = try connectivity.beginWholePracticeDeletion(command, effectiveRecordingIDs: ids)
        try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
        // A requester interrupted between its two completion writes must still
        // reject late unscoped arrivals before completing the persisted ACK.
        if prior?.localComplete == true && (prior?.peerAcknowledgmentBytes == nil || prior?.peerComplete == true) {
            guard try wholeIntent(base: base, practiceID: command.practiceID)?.device == device else { throw OwnerTelemetryError.integrity }
            return try .init(command: command, device: device, additionalRecordingIDs: ids.filter { !command.recordingIDs.contains($0) })
        }
        let originalBaseFD = try AnnotationFiles.root(base); defer { close(originalBaseFD) }
        let originalBase = try OwnerBundleNode(fd: originalBaseFD, directory: true)
        try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
        try fault?(.beforeIntent)
        try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
        let video = try VideoMotionStore.existingForDeletion(base: base); defer { video?.close() }
        let paths = try RecordingPaths(base: base), notes = try AnnotationFiles.root(paths.notesRoot); defer { close(notes) }
        guard flock(notes, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }; defer { flock(notes, LOCK_UN) }
        let receipts = try OwnerPracticeReceiptStore(base: base), publication = try receipts.acquirePublicationLease()
        defer { withExtendedLifetime(publication) {} }
        if prior == nil { try OwnerPracticeBundle.recoverEmptyStages(in: receipts, holding: publication) }
        let admission = try prior == nil ? PracticeHistoryAdmission(base: base, practiceID: command.practiceID,
            capacity: OwnerTelemetryError.capacity, intent: .whole) : nil
        defer { admission?.release() }
        let ledger = try WholeLedger(base, expectedBase: originalBase)
        guard flock(ledger.fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }; defer { flock(ledger.fd, LOCK_UN) }
        func requireRoot() throws {
            try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
            try ledger.check()
            guard try OwnerBundleNode(fd: ledger.anchor.fd, directory: true) == originalBase else { throw OwnerTelemetryError.integrity }
            let recordings = try AnnotationFiles.directory("Recordings", parent: ledger.anchor.fd, create: false)
            defer { close(recordings) }
            let boundNotes = try AnnotationFiles.directory("notes", parent: recordings, create: false)
            defer { close(boundNotes) }
            guard try OwnerBundleNode(fd: boundNotes, directory: true) == OwnerBundleNode(fd: notes, directory: true) else {
                throw OwnerTelemetryError.integrity
            }
        }
        func checkedFault(_ stage: OwnerPracticeDeletionStage) throws {
            try fault?(stage); try requireRoot()
        }
        try requireRoot()
        var intent: WholePracticeIntent, proof: OwnerPracticeDeletionProof?
        defer { proof?.cancel() }
        if let retained = try ledger.load(command.practiceID) {
            guard try retained.command == command, retained.device == device else { throw OwnerTelemetryError.integrity }
            intent = retained
            if let bytes = retained.telemetryProofBytes { proof = try OwnerPracticeDeletionProof.resumeWhole(base: base, bytes: bytes, command: command) }
        } else {
            guard admission != nil else { throw OwnerTelemetryError.integrity }
            var plan = try wholeInventory(command, base: base, authority: authority, receipts: receipts,
                                          holding: publication, video: video)
            if command.requester == device {
                guard plan.ids.isSubset(of: Set(command.recordingIDs)) else { throw OwnerTelemetryError.integrity }
            }
            try requireRoot()
            ids = plan.ids.sorted { $0.uuidString < $1.uuidString }
            fence = try connectivity.beginWholePracticeDeletion(command, effectiveRecordingIDs: ids)
            try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
            for id in ids {
                try requireRoot()
                let capture = try WholeCapture(id, paths: paths)
                let transaction = try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot, nonblocking: true)
                defer { withExtendedLifetime((capture, transaction)) {} }
                plan.targets += try wholeCopies(id, base: base, paths: paths, digest: plan.digests[id])
            }
            if let telemetry = plan.telemetry { proof = try OwnerPracticeDeletionProof.prepareWhole(base: base, telemetry: telemetry, operationID: command.operationID) }
            let unique = Dictionary(grouping: plan.targets, by: \.path)
            guard unique.values.allSatisfy({ group in group.allSatisfy { $0.node == group[0].node } }) else { throw OwnerTelemetryError.integrity }
            let targets = unique.values.map { $0[0] }.sorted { $0.path.joined(separator: "/") < $1.path.joined(separator: "/") }
            intent = try .init(schemaVersion: 2, commandBytes: command.encoded(), device: device, effectiveRecordingIDs: ids,
                rawMetadataProofs: plan.digests.sorted { $0.key.uuidString < $1.key.uuidString }.map { .init(recordingID: $0.key, metadataSHA256: $0.value) },
                targets: targets, telemetry: proof != nil, telemetryProofBytes: proof?.wholeBytes, localComplete: false, peerComplete: false)
            try requireRoot(); try ledger.save(intent)
        }
        try admission?.reserved()
        ids = intent.effectiveRecordingIDs
        fence = try connectivity.beginWholePracticeDeletion(command, effectiveRecordingIDs: ids)
        try fence.requireWholePractice(command, base: base, connectivity: connectivity, effectiveRecordingIDs: ids)
        try checkedFault(.intentPersisted)
        if proof != nil { try checkedFault(.telemetryPrepared) }
        if prior != nil {
            try checkReceiptNamespace(intent.targets, command: command, ids: ids, receipts: receipts,
                holding: publication, authority: authority, completing: false)
            if let video {
                guard try otherVideoRecordingIDs(video, command: command).isDisjoint(with: ids) else {
                    throw OwnerTelemetryError.integrity
                }
            }
            for value in intent.targets where value.path.first == OwnerPracticeReceiptStore.directoryName {
                try revalidateWholeTarget(value, intent: intent, base: base, authority: authority,
                                          receipts: receipts, holding: publication)
            }
        }
        let hasVideo = intent.targets.contains { $0.path.first == VideoMotionStore.directoryName }
        if hasVideo {
            guard let video else { throw OwnerTelemetryError.integrity }
            try requireRoot()
            try video.retireForDeletion(practiceID: command.practiceID, authority: authority, operationID: command.operationID)
            try checkedFault(.videoRetired)
        }
        if device == .watch, try !channel.hasReplayGuard(scope: .practice, id: command.practiceID) {
            guard let current = try channel.readSnapshot().authority else { throw OwnerTelemetryError.unavailable }
            try requireRoot()
            _ = try channel.sequence(.retirePractice(from: current, practiceID: command.practiceID, mutationID: command.operationID))
        }
        let digests = Dictionary(uniqueKeysWithValues: intent.rawMetadataProofs.map { ($0.recordingID, $0.metadataSHA256) })
        let pinned = Dictionary(uniqueKeysWithValues: intent.targets.map { ($0.path, $0) })
        var removed: Set<[String]> = []
        for id in ids {
            try requireRoot()
            let capture = try WholeCapture(id, paths: paths)
            let transaction = try RecordingLocalTransaction(recordingID: id, notesRoot: paths.notesRoot, nonblocking: true)
            defer { withExtendedLifetime((capture, transaction)) {} }
            let copies = try wholeCopies(id, base: base, paths: paths, digest: digests[id], retained: intent.targets)
            try requireOriginalCopies(copies, retained: pinned, base: base)
            try requireRoot()
            try transaction.markDeleted(device: device.rawValue)
            for value in copies.sorted(by: { $0.path.count > $1.path.count }) {
                try removeWhole(value, baseFD: ledger.anchor.fd, retained: pinned, requireRoot: requireRoot,
                    afterAcknowledgment: { try checkedFault(.receiptAcknowledgmentRemoved) })
                removed.insert(value.path)
            }
        }
        try checkedFault(.rawRemoved)
        for value in intent.targets where value.preserve {
            try revalidateWholeTarget(value, intent: intent, base: base, authority: authority,
                                      receipts: receipts, holding: publication)
            try removeWhole(value, baseFD: ledger.anchor.fd, retained: pinned, requireRoot: requireRoot)
        }
        try checkedFault(.contextsRemoved)
        for value in intent.targets.sorted(by: { $0.path.count > $1.path.count }) where !value.preserve && !removed.contains(value.path) {
            if value.path.first == "Recordings", value.path[1] == "raw" || value.path[1] == "notes"
                || (value.path[1] == "inbox" && value.directory && UUID(uuidString: value.path[2]) != nil) {
                guard try target(value.path, base: base, directory: value.directory) == nil else { throw OwnerTelemetryError.integrity }
                continue
            }
            try revalidateWholeTarget(value, intent: intent, base: base, authority: authority,
                                      receipts: receipts, holding: publication)
            try removeWhole(value, baseFD: ledger.anchor.fd, retained: pinned, requireRoot: requireRoot)
        }
        if hasVideo { try checkedFault(.videoRemoved) }
        if let proof {
            try requireRoot()
            try proof.removeWholePayload()
            intent.telemetryProofBytes = proof.wholeBytes
            try ledger.save(intent)
        }
        try checkedFault(.beforeCompletion)
        try checkReceiptNamespace(intent.targets, command: command, ids: ids, receipts: receipts,
            holding: publication, authority: authority, completing: true)
        _ = try channel.readSnapshot(); intent.localComplete = true; try ledger.save(intent)
        return try .init(command: command, device: device, additionalRecordingIDs: ids.filter { !command.recordingIDs.contains($0) })
    }
}

/// Content-free evidence of completed telemetry removal. Preparation retains the real
/// telemetry lease; callers must remove payloads before completing this proof.
public final class OwnerPracticeDeletionProof {
    public static let directoryName = "OwnerPracticeDeletion-v1"
    private static let marker = ".OwnerPracticeDeletion-v1"
    private static let domain = "PSLOwnerPracticeDeletion1"
    private struct Node: Codable, Equatable { let device: Int64, inode: UInt64 }
    private struct Root: Codable { let schemaVersion: Int; let directory: Node }
    private struct ProofRoot: Codable { let schemaVersion: Int; let base: Node, directory: Node }
    private struct Witness: Codable {
        let schemaVersion: Int, practiceID: UUID, headerDigest: String
        let directory: Node, lock: Node, lockDigest: String
    }
    private struct Record: Codable, Equatable {
        let schemaVersion: Int
        let operationID: UUID, practiceID: UUID, ownerID: UUID
        let phoneInstallationEpoch: UUID, watchInstallationEpoch: UUID
        let base: Node, telemetryNamespace: Node, directory: Node, witness: Node
        let rootDigest: String, witnessDigest: String, headerDigest: String
        var completed: Bool
    }
    private let base: URL
    private var store: OwnerTelemetryStore?
    private var context: Context?
    private var record: Record
    private var proofBytes: Data
    private var proofNode: Node
    private var resumedLease: Int32?
    private var active = true
    private var wholeMode = false

    private init(base: URL, store: OwnerTelemetryStore?, context: Context,
                 record: Record, bytes: Data, node: Node) {
        self.base = base; self.store = store; self.context = context
        self.record = record; proofBytes = bytes; proofNode = node
    }

    public static func prepare(base: URL, header: OwnerTelemetryHeader,
                               operationID: UUID) throws -> OwnerPracticeDeletionProof {
        let store = try OwnerTelemetryStore.open(base: base, practiceID: header.practiceID, expectedHeader: header)
        var transferred = false
        defer { if !transferred { store.close() } }
        let c = try Context(base: base, practiceID: header.practiceID, createProofRoot: true)
        let headerDigest = OwnerTelemetryHeader.digest(try header.encoded())
        guard c.witness.headerDigest == headerDigest else { throw OwnerTelemetryError.integrity }
        let record = Record(schemaVersion: 1, operationID: operationID, practiceID: header.practiceID,
            ownerID: header.ownerID, phoneInstallationEpoch: header.phoneInstallationEpoch,
            watchInstallationEpoch: header.watchInstallationEpoch, base: c.baseNode,
            telemetryNamespace: c.namespaceNode, directory: c.directoryNode, witness: c.witnessFile.0,
            rootDigest: OwnerTelemetryHeader.digest(c.rootFile.1),
            witnessDigest: OwnerTelemetryHeader.digest(c.witnessFile.1), headerDigest: headerDigest, completed: false)
        let bytes = try OwnerCanonical.encode(record, domain: domain, limit: 4096)
        try c.validate(base: base)
        try exclusive(bytes, name: c.proofName, parent: c.proofFD)
        let saved = try file(c.proofName, parent: c.proofFD)
        guard saved.1 == bytes else { throw OwnerTelemetryError.integrity }
        let result = OwnerPracticeDeletionProof(base: base, store: store, context: c,
            record: record, bytes: bytes, node: saved.0)
        transferred = true
        return result
    }

    public func complete() throws {
        guard active, !wholeMode, let c = context else { throw OwnerTelemetryError.closed }
        try c.validate(base: base)
        let current = try Self.file(c.proofName, parent: c.proofFD)
        guard current.0 == proofNode, current.1 == proofBytes,
              try Self.empty(c.directoryFD) else { throw OwnerTelemetryError.integrity }
        try AnnotationFiles.sync(c.directoryFD)
        var completed = record; completed.completed = true
        let bytes = try OwnerCanonical.encode(completed, domain: Self.domain, limit: 4096)
        try AnnotationFiles.publish(bytes, name: c.proofName, directory: c.proofFD, replace: true)
        let saved = try Self.file(c.proofName, parent: c.proofFD)
        guard saved.1 == bytes else { throw OwnerTelemetryError.integrity }
        proofNode = saved.0; proofBytes = bytes; record = completed
        try c.validate(base: base)
        guard try Self.empty(c.directoryFD) else { throw OwnerTelemetryError.integrity }
    }

    /// Cancellation releases ownership but leaves pending evidence fail-closed.
    public func cancel() {
        store?.close(); store = nil; context = nil; active = false
        if let resumedLease { flock(resumedLease, LOCK_UN); Darwin.close(resumedLease); self.resumedLease = nil }
    }
    deinit { cancel() }

    static func resume(base: URL, practiceID: UUID, operationID: UUID) throws -> OwnerPracticeDeletionProof? {
        let baseFD = try AnnotationFiles.root(base); defer { Darwin.close(baseFD) }
        guard try exists(marker, parent: baseFD) else { return nil }
        let c = try Context(base: base, practiceID: practiceID, createProofRoot: false)
        guard try exists(c.proofName, parent: c.proofFD) else { return nil }
        _ = try isCompleted(base: base, practiceID: practiceID)
        let saved = try file(c.proofName, parent: c.proofFD)
        let record: Record = try OwnerCanonical.decode(saved.1, domain: domain, limit: 4096)
        guard record.operationID == operationID else { throw OwnerTelemetryError.integrity }
        let value = OwnerPracticeDeletionProof(base: base, store: nil, context: c, record: record, bytes: saved.1, node: saved.0)
        if try exists(".lock", parent: c.directoryFD) {
            let lock = try file(".lock", parent: c.directoryFD)
            guard lock.0 == c.witness.lock, OwnerTelemetryHeader.digest(lock.1) == c.witness.lockDigest else {
                throw OwnerTelemetryError.integrity
            }
            let fd = openat(c.directoryFD, ".lock", O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw AnnotationFiles.error("resume deletion lease") }
            value.resumedLease = fd
            guard try node(fd) == lock.0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }
        } else {
            guard try empty(c.directoryFD) else { throw OwnerTelemetryError.integrity }
        }
        return value
    }

    public static func isCompleted(base: URL, practiceID: UUID) throws -> Bool {
        if let intent = try OwnerPracticeDeletion.wholeIntent(base: base, practiceID: practiceID) {
            guard let bytes = intent.telemetryProofBytes else { return false }
            let record = try wholeRecord(bytes, command: intent.command, requireComplete: intent.localComplete)
            let c = try Context(base: base, practiceID: practiceID, createProofRoot: false, wholeOnly: true)
            try validateOriginal(record, context: c, base: base)
            if record.completed { guard try empty(c.directoryFD) else { throw OwnerTelemetryError.integrity } }
            return record.completed
        }
        let baseFD = try AnnotationFiles.root(base)
        defer { Darwin.close(baseFD) }
        guard try exists(marker, parent: baseFD) else {
            guard try !exists(directoryName, parent: baseFD) else { throw OwnerTelemetryError.integrity }
            return false
        }
        let c = try Context(base: base, practiceID: practiceID, createProofRoot: false)
        guard try exists(c.proofName, parent: c.proofFD) else { return false }
        let saved = try file(c.proofName, parent: c.proofFD)
        let record: Record = try OwnerCanonical.decode(saved.1, domain: domain, limit: 4096)
        guard record.schemaVersion == 1, record.practiceID == practiceID,
              record.base == c.baseNode, record.telemetryNamespace == c.namespaceNode,
              record.directory == c.directoryNode, record.witness == c.witnessFile.0,
              record.witnessDigest == OwnerTelemetryHeader.digest(c.witnessFile.1),
              record.rootDigest == OwnerTelemetryHeader.digest(c.rootFile.1),
              record.headerDigest == c.witness.headerDigest else { throw OwnerTelemetryError.integrity }
        try c.validate(base: base)
        if record.completed, try !empty(c.directoryFD) { throw OwnerTelemetryError.integrity }
        return record.completed
    }

    // V2 persists this exact witness in its Intent, never in the legacy proof
    // namespace. These helpers neither create that namespace nor infer ownership.
    var wholeBytes: Data { proofBytes }
    private static func wholeRecord(_ bytes: Data, command: OwnerPracticeDeletionCommand, requireComplete: Bool) throws -> Record {
        let value: Record = try OwnerCanonical.decode(bytes, domain: domain, limit: 4096)
        guard value.schemaVersion == 1, value.operationID == command.operationID, value.practiceID == command.practiceID,
              value.ownerID == command.ownerID, value.phoneInstallationEpoch == command.phoneInstallationEpoch,
              value.watchInstallationEpoch == command.watchInstallationEpoch,
              [value.rootDigest,value.witnessDigest,value.headerDigest].allSatisfy(OwnerBundleIO.isDigest),
              !requireComplete || value.completed else { throw OwnerTelemetryError.integrity }
        return value
    }
    static func validateWholeRecord(_ bytes: Data, command: OwnerPracticeDeletionCommand, requireComplete: Bool) throws {
        _ = try wholeRecord(bytes, command: command, requireComplete: requireComplete)
    }
    private static func validateOriginal(_ value: Record, context c: Context, base: URL) throws {
        try c.validate(base: base)
        guard value.base == c.baseNode, value.telemetryNamespace == c.namespaceNode,
              value.directory == c.directoryNode, value.witness == c.witnessFile.0,
              value.rootDigest == OwnerTelemetryHeader.digest(c.rootFile.1),
              value.witnessDigest == OwnerTelemetryHeader.digest(c.witnessFile.1),
              value.headerDigest == c.witness.headerDigest else { throw OwnerTelemetryError.integrity }
    }
    static func prepareWhole(base: URL, telemetry: OwnerPracticeTelemetry, operationID: UUID) throws -> OwnerPracticeDeletionProof {
        let header = telemetry.header
        let store = try OwnerTelemetryStore.open(base: base, practiceID: header.practiceID, expectedHeader: header)
        var transferred = false; defer { if !transferred { store.close() } }
        guard try store.snapshot.encoded() == telemetry.encoded() else { throw OwnerTelemetryError.integrity }
        let c = try Context(base: base, practiceID: header.practiceID, createProofRoot: false, wholeOnly: true)
        let record = Record(schemaVersion: 1, operationID: operationID, practiceID: header.practiceID,
            ownerID: header.ownerID, phoneInstallationEpoch: header.phoneInstallationEpoch,
            watchInstallationEpoch: header.watchInstallationEpoch, base: c.baseNode,
            telemetryNamespace: c.namespaceNode, directory: c.directoryNode, witness: c.witnessFile.0,
            rootDigest: OwnerTelemetryHeader.digest(c.rootFile.1), witnessDigest: OwnerTelemetryHeader.digest(c.witnessFile.1),
            headerDigest: OwnerTelemetryHeader.digest(try header.encoded()), completed: false)
        try validateOriginal(record, context: c, base: base)
        let bytes = try OwnerCanonical.encode(record, domain: domain, limit: 4096)
        let value = OwnerPracticeDeletionProof(base: base, store: store, context: c, record: record, bytes: bytes, node: c.witnessFile.0)
        value.wholeMode = true; transferred = true; return value
    }
    static func resumeWhole(base: URL, bytes: Data, command: OwnerPracticeDeletionCommand) throws -> OwnerPracticeDeletionProof {
        let record = try wholeRecord(bytes, command: command, requireComplete: false)
        let c = try Context(base: base, practiceID: record.practiceID, createProofRoot: false, wholeOnly: true)
        try validateOriginal(record, context: c, base: base)
        let value = OwnerPracticeDeletionProof(base: base, store: nil, context: c, record: record, bytes: bytes, node: c.witnessFile.0)
        value.wholeMode = true
        if try exists(".lock", parent: c.directoryFD) {
            guard !record.completed else { throw OwnerTelemetryError.integrity }
            let lock = try file(".lock", parent: c.directoryFD)
            guard lock.0 == c.witness.lock, OwnerTelemetryHeader.digest(lock.1) == c.witness.lockDigest else { throw OwnerTelemetryError.integrity }
            let fd = openat(c.directoryFD, ".lock", O_RDWR | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw AnnotationFiles.error("resume original telemetry lease") }
            value.resumedLease = fd
            guard try node(fd) == lock.0, flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }
        } else { guard try empty(c.directoryFD) else { throw OwnerTelemetryError.integrity } }
        return value
    }
    func removeWholePayload() throws {
        guard active, wholeMode, let c = context else { throw OwnerTelemetryError.closed }
        try Self.validateOriginal(record, context: c, base: base)
        let names = try AnnotationFiles.names(c.directoryFD, limit: 4)
        guard Set(names).isSubset(of: ["header.json","telemetry.json","manifest.json",".lock"]),
              !record.completed || names.isEmpty else { throw OwnerTelemetryError.integrity }
        if names.contains("header.json") {
            let bytes = try OwnerBundleIO.required("header.json", directory: c.directoryFD, limit: 4096)
            guard OwnerTelemetryHeader.digest(bytes) == record.headerDigest else { throw OwnerTelemetryError.integrity }
        }
        if names.contains("telemetry.json") {
            let value = try OwnerPracticeTelemetry.decode(OwnerBundleIO.required("telemetry.json", directory: c.directoryFD, limit: OwnerPracticeTelemetry.maximumBytes))
            guard try OwnerTelemetryHeader.digest(value.header.encoded()) == record.headerDigest,
                  value.finalization != nil else { throw OwnerTelemetryError.integrity }
        }
        if names.contains("manifest.json") {
            struct Part: Codable { let name: String, bytes: Int, sha256: String }
            struct Manifest: Codable {
                let schemaVersion: Int, practiceID: UUID, headerDigest: String
                let status: OwnerTelemetryStatus, components: [Part], recordingIDs: [UUID], sampleCount: Int, eventCount: Int
            }
            let value: Manifest = try OwnerCanonical.decode(OwnerBundleIO.required("manifest.json", directory: c.directoryFD, limit: 16384),
                domain: "PSLOwnerTelemetryManifest1", limit: 16384)
            guard value.schemaVersion == 1, value.practiceID == record.practiceID, value.headerDigest == record.headerDigest else { throw OwnerTelemetryError.integrity }
        }
        if names.contains(".lock") {
            let lock = try Self.file(".lock", parent: c.directoryFD)
            guard lock.0 == c.witness.lock, OwnerTelemetryHeader.digest(lock.1) == c.witness.lockDigest else { throw OwnerTelemetryError.integrity }
        }
        // Keep the original lock until every payload file is gone. A crash with
        // the lock absent can therefore resume only the original empty directory.
        for name in ["telemetry.json","manifest.json","header.json",".lock"] where names.contains(name) {
            guard unlinkat(c.directoryFD, name, 0) == 0 else { throw AnnotationFiles.error("remove v2 telemetry payload") }
            try AnnotationFiles.sync(c.directoryFD)
        }
        try Self.validateOriginal(record, context: c, base: base)
        guard try Self.empty(c.directoryFD) else { throw OwnerTelemetryError.integrity }
        record.completed = true; proofBytes = try OwnerCanonical.encode(record, domain: Self.domain, limit: 4096)
    }

    private final class Context {
        let baseFD: Int32, namespaceFD: Int32, directoryFD: Int32, proofFD: Int32
        let baseNode: Node, namespaceNode: Node, directoryNode: Node
        let proofNamespaceNode: Node?
        let rootFile: (Node, Data), witnessFile: (Node, Data)
        let proofRootFile: (Node, Data)?
        let witness: Witness
        let name: String, proofName: String
        init(base: URL, practiceID: UUID, createProofRoot: Bool, wholeOnly: Bool = false) throws {
            var owned: [Int32] = []; var transferred = false
            defer { if !transferred { owned.reversed().forEach { Darwin.close($0) } } }
            baseFD = try AnnotationFiles.root(base); owned.append(baseFD)
            baseNode = try node(baseFD, directory: true)
            namespaceFD = try AnnotationFiles.directory(OwnerTelemetryStore.directoryName, parent: baseFD, create: false)
            owned.append(namespaceFD); namespaceNode = try node(namespaceFD, directory: true)
            rootFile = try file(".OwnerTelemetry-v1", parent: baseFD)
            let root: Root = try OwnerCanonical.decode(rootFile.1, domain: "PSLOwnerTelemetryRoot1", limit: 4096)
            guard root.schemaVersion == 1, root.directory == namespaceNode else { throw OwnerTelemetryError.integrity }
            name = practiceID.uuidString.lowercased(); proofName = name + ".json"
            directoryFD = try AnnotationFiles.directory(name, parent: namespaceFD, create: false)
            owned.append(directoryFD); directoryNode = try node(directoryFD, directory: true)
            witnessFile = try file(".used-" + name, parent: namespaceFD)
            witness = try OwnerCanonical.decode(witnessFile.1, domain: "PSLOwnerTelemetryWitness1", limit: 4096)
            guard witness.schemaVersion == 1, witness.practiceID == practiceID,
                  witness.directory == directoryNode else { throw OwnerTelemetryError.integrity }
            if wholeOnly {
                proofFD = -1; proofNamespaceNode = nil; proofRootFile = nil
                transferred = true; return
            }
            if try !exists(marker, parent: baseFD) {
                guard createProofRoot, try !exists(directoryName, parent: baseFD) else { throw OwnerTelemetryError.integrity }
                try exclusive(Data("pending\n".utf8), name: marker, parent: baseFD)
                guard mkdirat(baseFD, directoryName, 0o700) == 0 else { throw AnnotationFiles.error("create deletion namespace") }
                let fd = try AnnotationFiles.directory(directoryName, parent: baseFD, create: false)
                defer { Darwin.close(fd) }
                let root = ProofRoot(schemaVersion: 1, base: baseNode, directory: try node(fd, directory: true))
                try AnnotationFiles.publish(OwnerCanonical.encode(root, domain: "PSLOwnerDeletionRoot1", limit: 4096),
                    name: marker, directory: baseFD, replace: true)
            }
            proofFD = try AnnotationFiles.directory(directoryName, parent: baseFD, create: false)
            owned.append(proofFD); proofNamespaceNode = try node(proofFD, directory: true)
            let rootProof = try file(marker, parent: baseFD); proofRootFile = rootProof
            let proofRoot: ProofRoot = try OwnerCanonical.decode(rootProof.1, domain: "PSLOwnerDeletionRoot1", limit: 4096)
            guard proofRoot.schemaVersion == 1, proofRoot.base == baseNode,
                  proofRoot.directory == proofNamespaceNode else { throw OwnerTelemetryError.integrity }
            transferred = true
        }
        func validate(base: URL) throws {
            let fresh = try AnnotationFiles.root(base); defer { Darwin.close(fresh) }
            guard try node(fresh, directory: true) == baseNode,
                  try named(OwnerTelemetryStore.directoryName, parent: baseFD) == namespaceNode,
                  try named(name, parent: namespaceFD) == directoryNode else { throw OwnerTelemetryError.integrity }
            var files = [(".OwnerTelemetry-v1", baseFD, rootFile), (".used-" + name, namespaceFD, witnessFile)]
            if let proofNamespaceNode, let proofRootFile {
                guard try named(directoryName, parent: baseFD) == proofNamespaceNode else { throw OwnerTelemetryError.integrity }
                files.append((marker, baseFD, proofRootFile))
            }
            for (name, parent, expected) in files {
                let actual = try file(name, parent: parent)
                guard actual.0 == expected.0, actual.1 == expected.1 else { throw OwnerTelemetryError.integrity }
            }
        }
        deinit { [proofFD, directoryFD, namespaceFD, baseFD].filter { $0 >= 0 }.forEach { Darwin.close($0) } }
    }

    private static func node(_ fd: Int32, directory: Bool = false) throws -> Node {
        var s = stat()
        guard fstat(fd, &s) == 0, s.st_uid == geteuid(),
              s.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG), directory || s.st_nlink == 1 else {
            throw OwnerTelemetryError.integrity
        }
        return Node(device: Int64(s.st_dev), inode: UInt64(s.st_ino))
    }
    private static func named(_ name: String, parent: Int32) throws -> Node {
        let fd = try AnnotationFiles.directory(name, parent: parent, create: false)
        defer { Darwin.close(fd) }; return try node(fd, directory: true)
    }
    private static func exists(_ name: String, parent: Int32) throws -> Bool {
        var s = stat()
        if fstatat(parent, name, &s, AT_SYMLINK_NOFOLLOW) == 0 { return true }
        guard errno == ENOENT else { throw AnnotationFiles.error("inspect deletion path") }; return false
    }
    private static func file(_ name: String, parent: Int32) throws -> (Node, Data) {
        let (fd, count) = try AnnotationFiles.openFile(name, directory: parent)
        defer { Darwin.close(fd) }
        guard count <= 4096 else { throw OwnerTelemetryError.capacity }
        let identity = try node(fd), bytes = try AnnotationFiles.readExactly(fd, count: count)
        var extra: UInt8 = 0
        let (check, _) = try AnnotationFiles.openFile(name, directory: parent)
        defer { Darwin.close(check) }
        guard Darwin.read(fd, &extra, 1) == 0, try node(fd) == identity,
              try node(check) == identity else { throw OwnerTelemetryError.integrity }
        return (identity, bytes)
    }
    private static func exclusive(_ bytes: Data, name: String, parent: Int32) throws {
        let fd = openat(parent, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw AnnotationFiles.error("reserve deletion proof") }
        defer { Darwin.close(fd) }
        try AnnotationFiles.write(bytes, fd: fd); try AnnotationFiles.sync(fd); try AnnotationFiles.sync(parent)
    }
    private static func empty(_ fd: Int32) throws -> Bool {
        let copy = openat(fd, ".", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard copy >= 0 else { throw AnnotationFiles.error("inspect reserved directory") }
        guard let stream = fdopendir(copy) else { Darwin.close(copy); throw AnnotationFiles.error("read reserved directory") }
        defer { closedir(stream) }
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                guard errno == 0 else { throw AnnotationFiles.error("enumerate reserved directory") }; return true
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if name != ".", name != ".." { return false }
        }
    }
}
