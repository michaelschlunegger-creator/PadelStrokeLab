import Darwin
import Foundation

extension OwnerTelemetryStore {
    /// A crashed replacement may leave an exact duplicate of a committed
    /// witness. Reuse the canonical admission scanner, including root and
    /// directory identity, then require the durable witness to match byte for
    /// byte. A pending-only reservation never authorizes recovery.
    public static func verifiedRecoveryWitness(base: URL, pending name: String, bytes: Data) throws -> UUID {
        guard let token = UUID(uuidString: String(name.dropFirst(9))), name == ".pending-" + token.uuidString,
              !bytes.isEmpty, bytes.count <= 4096, bytes != Data("pending\n".utf8) else {
            throw OwnerTelemetryError.integrity
        }
        let anchor = try OwnerBundleAnchor(base)
        let directory = try AnnotationFiles.directory(directoryName, parent: anchor.fd, create: false)
        defer { Darwin.close(directory) }
        let names = try AnnotationFiles.names(directory, limit: 1025)
        guard names.filter({ $0.hasPrefix(".pending-") }) == [name],
              try AnnotationFiles.read(name, directory: directory, limit: 4096) == bytes else {
            throw OwnerTelemetryError.integrity
        }
        var owed = PracticeHistoryAdmission.Obligations()
        try admissionPractices(directory, base: anchor.fd, owed: &owed)
        guard owed.unknown == 0, owed.ids.count <= 512 else { throw OwnerTelemetryError.integrity }
        var match: UUID?
        for id in owed.ids {
            let witness = ".used-" + id.uuidString.lowercased()
            if try AnnotationFiles.read(witness, directory: directory, limit: 4096) == bytes {
                guard match == nil else { throw OwnerTelemetryError.integrity }
                match = id
            }
        }
        try anchor.check()
        guard let match, try OwnerBundleNode.at(directoryName, parent: anchor.fd, directory: true)
                == OwnerBundleNode(fd: directory, directory: true),
              try AnnotationFiles.read(name, directory: directory, limit: 4096) == bytes else {
            throw OwnerTelemetryError.integrity
        }
        return match
    }
}
