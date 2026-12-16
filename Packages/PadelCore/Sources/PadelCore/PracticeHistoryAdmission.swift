import Darwin
import Foundation

/// Every producer that can introduce a practice takes the same base-directory
/// lease until its first reservation is visible. No second registry, recovery
/// writes or eviction. Call reserved() before any callback or suspension.
final class PracticeHistoryAdmission {
    enum Intent { case legacy, whole }
    struct History {
        var ids = Set<UUID>()
        var legacy = 0
        var contexts: [String: OwnerBundleNode] = [:]
        var sessions: [UUID: (practice: UUID, operation: UUID, node: OwnerBundleNode)] = [:]
        var recordings: [UUID: UUID] = [:]

        mutating func record(_ command: OwnerPracticeDeletionCommand, ids recordingIDs: [UUID],
                             targets: [OwnerPracticeDeletion.Target]) {
            ids.insert(command.practiceID)
            if command.schemaVersion == 1 { legacy += 1 }
            for target in targets where target.directory {
                let path = target.path
                if target.preserve, path.count == 3, path[0] == OwnerPracticeStore.directoryName, path[1] == "contexts" {
                    contexts[path[2]] = target.node
                } else if !target.preserve, path.count == 2, path[0] == VideoMotionStore.directoryName,
                          let session = UUID(uuidString: path[1]), path[1] == session.uuidString.lowercased() {
                    sessions[session] = (command.practiceID, command.operationID, target.node)
                }
            }
            for id in recordingIDs { recordings[id] = command.practiceID }
        }
    }

    struct Obligations {
        var ids = Set<UUID>()
        var unknown = 0
        mutating func include(_ id: UUID?) {
            if let id { ids.insert(id) } else { unknown += 1 }
        }
    }

    private let anchor: OwnerBundleAnchor
    private var held = false

    init(base: URL, practiceID: UUID, capacity: any Error, intent: Intent? = nil,
         standaloneStore: String? = nil, retry: RecordingConnectivity.CheckedPracticePrefix? = nil) throws {
        anchor = try OwnerBundleAnchor(base)
        guard flock(anchor.fd, LOCK_EX | LOCK_NB) == 0 else { throw OwnerTelemetryError.unavailable }
        held = true
        do {
            try anchor.check()
            let history = try OwnerPracticeDeletion.admissionHistory(base: base)
            guard !history.ids.contains(practiceID) else { throw OwnerTelemetryError.integrity }
            // A standalone metadata store may predate every other app namespace.
            // Preserve its original store limits until an app or history exists.
            if let standaloneStore, history.ids.isEmpty {
                let roots = ["Recordings", PracticeSetupChannel.directoryName, OwnerPracticeStore.directoryName,
                             VideoMotionStore.directoryName, OwnerTelemetryStore.directoryName, OwnerPracticeReceiptStore.directoryName]
                if try !roots.contains(where: { name in
                    guard name != standaloneStore else { return false }
                    return try OwnerBundleNode.at(name, parent: anchor.fd, directory: true) != nil
                }) { return }
            }

            // Project the first intent into its destination, then remove its own
            // practice from the outstanding set. Either ledger may be needed by
            // every remaining practice. Each needs one identity and one scratch
            // name for atomic replacement within the existing 513-name reader.
            let legacy = history.legacy + (intent == .legacy ? 1 : 0)
            let whole = history.ids.count - history.legacy + (intent == .whole ? 1 : 0)
            let room = min(512 - legacy - whole, 511 - max(legacy, whole))
            guard room >= 0, intent != nil || room >= 1 else { throw capacity }
            var covered = history.ids
            var owed = Obligations()
            if intent != nil { covered.insert(practiceID) } else { owed.ids.insert(practiceID) }
            try Self.inventory(base: base, root: anchor.fd, history: history, covered: covered,
                               room: room, retry: retry, owed: &owed)
            guard owed.ids.subtracting(covered).count + owed.unknown <= room else { throw capacity }
            try anchor.check()
        } catch {
            release()
            throw error
        }
    }

    deinit { release() }
    func release() {
        if held { flock(anchor.fd, LOCK_UN); held = false }
    }
    func reserved() throws {
        defer { release() }
        try anchor.check()
    }

    private static func managedExportBase(_ destination: URL) -> URL? {
        let parent = destination.deletingLastPathComponent(), recordings = parent.deletingLastPathComponent()
        guard ["inbox", "outbox"].contains(parent.lastPathComponent),
              recordings.lastPathComponent == "Recordings" else { return nil }
        return recordings.deletingLastPathComponent()
    }

    /// Match transport lock order. Neither lease crosses a blocking transaction,
    /// an application callback or any work on raw recording contents.
    static func makeExportStage(anchor: OwnerBundleAnchor, destination: URL,
                                practiceID: UUID) throws -> OwnerBundleTemporary {
        guard let base = managedExportBase(destination) else {
            return try OwnerBundleTemporary(parent: anchor.fd, prefix: ".owner-export-")
        }
        return try RecordingNamespace.withLock(anchor) { scope in
            try scope.reserve(2)
            let admission = try PracticeHistoryAdmission(base: base, practiceID: practiceID,
                capacity: OwnerPracticeBundleError.capacity)
            defer { admission.release() }
            try scope.check(anchor.fd)
            let stage = try OwnerBundleTemporary(parent: scope.fd, prefix: ".owner-export-")
            try admission.reserved()
            return stage
        }
    }

    static func publishExport(anchor: OwnerBundleAnchor, destination: URL,
                              stage: OwnerBundleTemporary, output: Int32) throws {
        func publish() throws {
            try anchor.check()
            guard try OwnerBundleNode.at(stage.name, parent: anchor.fd, directory: true) == stage.node,
                  try OwnerBundleNode.at("bundle", parent: stage.fd, directory: false)
                    == OwnerBundleNode(fd: output, directory: false) else { throw OwnerPracticeBundleError.integrity }
            guard renameatx_np(stage.fd, "bundle", anchor.fd, destination.lastPathComponent, UInt32(RENAME_EXCL)) == 0 else {
                throw AnnotationFiles.error("publish owner export")
            }
            try AnnotationFiles.sync(anchor.fd)
        }
        guard managedExportBase(destination) != nil else { return try publish() }
        try RecordingNamespace.withLock(anchor) { scope in
            // A competing writer may have used the free name while the
            // components were encoded. The live stage itself already counts.
            try scope.reserve(1)
            try publish()
        }
    }

    private static func inventory(base: URL, root: Int32, history: History, covered: Set<UUID>,
                                  room: Int, retry: RecordingConnectivity.CheckedPracticePrefix?, owed: inout Obligations) throws {
        var opened: [Int32] = []
        defer { for fd in opened.reversed() { close(fd) } }
        func directory(_ name: String, in parent: Int32?) throws -> Int32? {
            guard let parent, try OwnerBundleNode.at(name, parent: parent, directory: true) != nil else { return nil }
            let fd = try AnnotationFiles.directory(name, parent: parent, create: false)
            opened.append(fd)
            return fd
        }
        if let channel = try directory(PracticeSetupChannel.directoryName, in: root) {
            try PracticeSetupChannel.admissionPractices(channel, owed: &owed)
        }
        if let telemetry = try directory(OwnerTelemetryStore.directoryName, in: root) {
            try OwnerTelemetryStore.admissionPractices(telemetry, base: root, owed: &owed)
        }
        let owner = try directory(OwnerPracticeStore.directoryName, in: root)
        let contexts = try directory("contexts", in: owner)
        let videos = try directory(VideoMotionStore.directoryName, in: root)
        let bundles = try directory(OwnerPracticeReceiptStore.directoryName, in: root)
        let recordings = try directory("Recordings", in: root)
        let inbox = try directory("inbox", in: recordings), outbox = try directory("outbox", in: recordings)
        let reservations = try owner.map { try OwnerPracticeStore.admissionReservations($0) } ?? []
        let contextNames = try contexts.map { try AnnotationFiles.names($0, limit: OwnerPracticeStore.maximumContexts) } ?? []
        let videoNames = try videos.map { try AnnotationFiles.names($0, limit: 2_048) } ?? []
        let receiptNames = try bundles.map { try AnnotationFiles.names($0, limit: 258) } ?? []
        let incoming = try inbox.map { try AnnotationFiles.names($0, limit: 4096) } ?? []
        let outgoing = try outbox.map { try AnnotationFiles.names($0, limit: 4096) } ?? []
        // One practice at most per name. Do not rehash a library of archives,
        // or decode every previous context on each set, unless IDs can affect
        // the decision. Missing, uncommitted reservations still owe one slot.
        owed.unknown += reservations.subtracting(contextNames).count
        let potential = contextNames.count + videoNames.count + receiptNames.count + incoming.count + outgoing.count
        if owed.ids.subtracting(covered).count + owed.unknown + potential <= room { return }

        if let contexts {
            for name in contextNames {
                guard UUID(uuidString: name)?.uuidString == name else { throw OwnerTelemetryError.integrity }
                let dir = try AnnotationFiles.directory(name, parent: contexts, create: false)
                defer { close(dir) }
                if let bytes = try AnnotationFiles.read("context.json", directory: dir, limit: OwnerRecordingContext.maximumBytes) {
                    let metadata = try OwnerBundleIO.required("metadata.json", directory: dir, limit: RecordingLimits.metadataBytes)
                    let value = try OwnerRecordingContext.decode(bytes, rawMetadataBytes: metadata)
                    guard value.recordingID.uuidString == name else { throw OwnerTelemetryError.integrity }
                    owed.ids.insert(value.practiceID)
                } else if try history.contexts[name] != OwnerBundleNode(fd: dir, directory: true) ||
                            !AnnotationFiles.names(dir, limit: 4).isEmpty {
                    owed.unknown += 1
                }
            }
        }
        if let videos {
            try VideoMotionStore.admissionPractices(videoNames, directory: videos, base: root, history: history, owed: &owed)
        }
        if let bundles {
            for name in receiptNames where name != ".publication.lock" && name != "identity.json" {
                let dir = try AnnotationFiles.directory(name, parent: bundles, create: false)
                defer { close(dir) }
                let stage = name.hasPrefix(".stage-")
                guard let bytes = try AnnotationFiles.read("manifest.json", directory: dir, limit: 65_536) else {
                    guard stage else { throw OwnerTelemetryError.integrity }
                    owed.unknown += 1
                    continue
                }
                let manifest: OwnerBundleManifest
                do {
                    manifest = try OwnerCanonical.decode(bytes, domain: "PSLOwnerPracticeManifest1", limit: 65_536)
                    try manifest.validate()
                } catch {
                    guard stage else { throw error }
                    owed.unknown += 1
                    continue
                }
                if !stage {
                    let receipt = try OwnerPracticeReceipt.decode(OwnerBundleIO.required("receipt.json", directory: dir, limit: 16_384))
                    guard name == OwnerPracticeReceiptStore.name(manifest.practiceID, manifest.revision),
                          receipt.practiceID == manifest.practiceID, receipt.revision == manifest.revision,
                          receipt.inventorySHA256 == OwnerBundleIO.digest(bytes) else { throw OwnerTelemetryError.integrity }
                }
                owed.ids.insert(manifest.practiceID)
            }
        }
        let transport = base.appendingPathComponent("Recordings")
        if let inbox { try transfers(incoming, in: inbox, url: transport.appendingPathComponent("inbox"), retry: retry, owed: &owed) }
        if let outbox { try transfers(outgoing, in: outbox, url: transport.appendingPathComponent("outbox"), retry: retry, owed: &owed) }
    }

    private static func transfers(_ names: [String], in parent: Int32, url: URL,
                                  retry: RecordingConnectivity.CheckedPracticePrefix?, owed: inout Obligations) throws {
        for name in names {
            if let retry, try retry.matches(name, in: parent) {
                owed.ids.insert(retry.practiceID)
                continue
            }
            if name.hasPrefix(".owner-export-") || name.hasPrefix(".owner-readback-") {
                // A producer may still be writing the components. Its unknown
                // practice cannot be credited to a different live identity.
                let value = try? OwnerPracticeDeletion.exportStage(name, parent: parent, url: url.appendingPathComponent(name))
                owed.include(value?.practiceID)
                continue
            }
            if name.hasSuffix(".practice.json") || name.hasSuffix(".practice-ack.json") {
                owed.ids.insert(try RecordingConnectivity.admissionPractice(name, parent: parent))
                continue
            }
            if name.hasPrefix(".pending-auto-") || name.hasSuffix(".transfer.json") { continue }
            if url.lastPathComponent == "inbox", UUID(uuidString: name)?.uuidString == name,
               try OwnerBundleNode.at(name, parent: parent, directory: true) != nil { continue }
            let (fd, size) = try AnnotationFiles.openFile(name, directory: parent)
            defer { close(fd) }
            let magic = size >= 8 ? try AnnotationFiles.readExactly(fd, count: 8) : Data()
            if magic == OwnerPracticeBundle.magic {
                // A crash can strand an incomplete private copy. It still
                // costs a slot but grants neither an ID nor deletion rights.
                do { owed.ids.insert(try OwnerPracticeBundle.parse(fd, size: size).receipt.practiceID) }
                catch {
                    guard name.hasSuffix(".practice-staging") || name.hasSuffix(".pslpractice") else { throw error }
                    owed.unknown += 1
                }
            } else if name.hasSuffix(".pslpractice") || name.hasSuffix(".practice-staging") || name.hasPrefix(".pending-") {
                owed.unknown += 1
            }
        }
    }
}
