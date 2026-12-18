import Foundation
import Testing
@testable import PadelCore

// Legacy v1 limit regressions; v2 expansion is covered by separate tests.
// Synthetic persistence evidence only; no native or physical capture claims.
@Suite(.serialized) struct OwnerPracticeDeletionV1LimitTests {
    @Test(arguments: [20, 21])
    func v1ReservationLimitPreservesTwentyAndRejectsTwentyOne(count: Int) throws {
        let f = try VideoMotionG1Fixture()
        var expectedIDs: Set<UUID> = [f.binding.recordingID]
        let store = try VideoMotionStore(base: f.phoneBase)
        do {
            for ordinal in 1..<count {
                let binding = try VideoMotionBinding(sessionID: o6ID(930_000 + ordinal),
                    recordingID: o6ID(940_000 + ordinal), preparation: f.binding.preparation,
                    createdAtUnixSeconds: o6Wall + Double(ordinal + 10), appBuild: "capacity-probe")
                _ = try store.create(binding, authority: f.authority)
                expectedIDs.insert(binding.recordingID)
            }
            store.close()
        } catch { store.close(); throw error }
        // Establish the normal empty receipt namespace before the payload snapshot.
        _ = try OwnerPracticeReceiptStore(base: f.phoneBase)
        print("STEP2-CAPACITY retained-video-reservations=\(count)")
        let before = try payload(f)
        if count == 21 {
            #expect(throws: OwnerTelemetryError.integrity) { _ = try f.command() }
            try requireUnchangedBeforeIntent(f, before: before)
            return
        }
        let command: OwnerPracticeDeletionCommand
        do { command = try f.command() } catch {
            print("STEP2-CAPACITY reservations=\(count) failedStage=makeCommand error=\(error)")
            try requireUnchangedBeforeIntent(f, before: before)
            throw error
        }
        let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .phone)
        print("STEP2-CAPACITY ids=\(command.recordingIDs.count) command=\(try command.encoded().count) ack=\(try ack.encoded().count)")
        #expect(command.schemaVersion == 1)
        #expect(Set(command.recordingIDs) == expectedIDs && command.recordingIDs.count == count)
        do { _ = try f.delete(command) } catch {
            print("STEP2-CAPACITY reservations=\(count) failedStage=perform error=\(error)")
            try requireUnchangedBeforeIntent(f, before: before)
            throw error
        }
        let ledger = f.phoneBase.appendingPathComponent(OwnerPracticeDeletion.directoryName)
            .appendingPathComponent(command.practiceID.uuidString.lowercased() + ".json")
        print("STEP2-CAPACITY reservations=\(count) intent=\(try Data(contentsOf: ledger).count)")
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: command.practiceID)?.localComplete == true)
    }

    // Twelve is specific to these real twenty-set receipts and the nested v1 wire;
    // it is not a universal revision-count limit or a max-width-history claim.
    @Test func v1ReceiptFixtureHonorsNestedWireLimit() throws {
        let temporary = try RecordingDirectoryFixture()
        let source = try O8Fixture(o8Directory(temporary.root, "source"), count: 20,
            heartRate: false, samples: false, withLabels: false)
        let authority = try o6Authority(heartRate: false)
        let expectedIDs = source.contexts.map(\.recordingID).sorted { $0.uuidString < $1.uuidString }
        var receipts: [OwnerPracticeReceipt] = []
        for revision in 1...20 {
            let (_, receipt) = try source.write("r\(revision).pslpractice", revision: Int64(revision),
                heartRate: .excludedByOwner)
            receipts.append(receipt)
            let makeCommand = {
                try OwnerPracticeDeletionCommand(operationID: o6ID(950_000), authority: authority,
                    practiceID: o6Practice, recordingIDs: expectedIDs,
                    revisions: receipts, requester: .phone)
            }
            if revision >= 13 {
                #expect(throws: OwnerPracticeError.capacity, performing: makeCommand)
                continue
            }
            let command = try makeCommand()
            let ack = try OwnerPracticeDeletionAcknowledgment(command: command, device: .phone)
            let commandBytes = try command.encoded(), ackBytes = try ack.encoded()
            #expect(command.schemaVersion == 1 && command.recordingIDs == expectedIDs)
            #expect(try command.revisions == receipts)
            #expect(commandBytes.count <= 32_768 && ackBytes.count <= 32_768)
            let decoded = try OwnerPracticeDeletionCommand.decode(commandBytes)
            #expect(decoded == command && decoded.recordingIDs == expectedIDs && decoded.schemaVersion == 1)
            #expect(try decoded.revisions == receipts)
            #expect(try OwnerPracticeDeletionAcknowledgment.decode(ackBytes) == ack)
            print("STEP2-CAPACITY sets=20 revisions=\(revision) receipt=\(try receipt.encoded().count) command=\(commandBytes.count) ack=\(ackBytes.count)")
        }
    }

    @Test(arguments: [1, 160, 192])
    func v1OwnedExportLimitPreservesLegalCopiesAndRejectsOversizedIntent(copies: Int) throws {
        let f = try VideoMotionG1Fixture()
        _ = try f.addRaw()
        let source = f.temporary.root.appendingPathComponent("source.pslpractice")
        for ordinal in 0..<copies {
            let destination = f.phonePaths.outboxRoot.appendingPathComponent(
                "export-" + o6ID(960_000 + ordinal).uuidString + ".pslpractice")
            try FileManager.default.copyItem(at: source, to: destination)
        }
        let command = try f.command()
        #expect(command.schemaVersion == 1 && command.recordingIDs == [f.binding.recordingID])
        print("STEP2-CAPACITY owned-export-copies=\(copies) ids=\(command.recordingIDs.count) command=\(try command.encoded().count)")
        let before = try payload(f)
        var reachedIntent = false
        let perform = {
            try f.delete(command, fault: { stage in
                if case .intentPersisted = stage { reachedIntent = true }
            })
        }
        if copies == 192 {
            #expect(throws: OwnerPracticeError.capacity, performing: perform)
            #expect(!reachedIntent)
            try requireUnchangedBeforeIntent(f, before: before)
            return
        }
        let ack: OwnerPracticeDeletionAcknowledgment
        do { ack = try perform() } catch {
            print("STEP2-CAPACITY owned-export-copies=\(copies) failedStage=\(reachedIntent ? "afterIntent" : "beforeIntent") error=\(error)")
            #expect(!reachedIntent)
            try requireUnchangedBeforeIntent(f, before: before)
            throw error
        }
        #expect(reachedIntent && ack.command == command)
        let ledger = f.phoneBase.appendingPathComponent(OwnerPracticeDeletion.directoryName)
            .appendingPathComponent(command.practiceID.uuidString.lowercased() + ".json")
        print("STEP2-CAPACITY owned-export-copies=\(copies) intent=\(try Data(contentsOf: ledger).count)")
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: command.practiceID)?.localComplete == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.phonePaths.outboxRoot.path).isEmpty)
    }

    private func payload(_ f: VideoMotionG1Fixture) throws -> [String: Data] {
        try f.files(f.phoneBase).filter { entry in
            // Exclude only coordination metadata created by an unsuccessful probe;
            // all pre-existing private bytes and retirement markers remain checked.
            !entry.key.hasPrefix(OwnerPracticeDeletion.directoryName + "/") &&
            !coordinationLock(entry.key)
        }
    }

    private func coordinationLock(_ path: String) -> Bool {
        for prefix in ["Recordings/notes/.transactions/", "Recordings/raw/.capture-"] {
            guard path.hasPrefix(prefix), path.hasSuffix(".lock") else { continue }
            let identity = String(path.dropFirst(prefix.count).dropLast(5))
            if let id = UUID(uuidString: identity), identity == id.uuidString { return true }
        }
        return false
    }

    private func requireUnchangedBeforeIntent(_ f: VideoMotionG1Fixture,
                                             before: [String: Data]) throws {
        #expect(try OwnerPracticeDeletion.status(base: f.phoneBase, practiceID: f.binding.practiceID) == nil)
        #expect(try payload(f) == before, "Capacity rejection must preserve every private payload and create no retirement marker")
        let store = try VideoMotionStore(base: f.phoneBase); defer { store.close() }
        #expect(try store.read(f.binding).binding == f.binding, "Capacity rejection must not retire the original session")
    }
}
