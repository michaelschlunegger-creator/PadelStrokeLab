import Foundation
import Observation
import PadelCore
import UIKit

/// stop() synchronously detaches playback and observers. The model keeps the
/// exclusive reader until waitForRelease() confirms all native work has ended.
@MainActor protocol VideoMotionReviewPlayer: AnyObject {
    func stop()
    func waitForRelease() async
}

@MainActor @Observable
final class VideoMotionReviewModel: NSObject {
    private(set) var content: VideoMotionReviewContent?
    private(set) var message: String?
    private(set) var busy = false
    var reserved: Bool { busy || content != nil }

    private struct Request {
        let id = UUID()
        let recordingID: UUID
        let receipt: OwnerPracticeReceipt
        let repository: RecordingLibraryRepository
        let setup: PracticeSetupModel
    }
    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var access: VideoReviewPermission?
    @ObservationIgnored private var files: [VideoMotionStore.PlaybackFile] = []
    @ObservationIgnored private var player: (any VideoMotionReviewPlayer)?
    @ObservationIgnored private var operation: Task<Bool, Never>?
    @ObservationIgnored private var cleanup: Task<Void, Never>?

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(backgrounded),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @objc private func backgrounded() { close() }

    func open(recordingID: UUID, snapshot: OwnerPracticeBundleSnapshot, repository: RecordingLibraryRepository,
              setup: PracticeSetupModel) async {
        guard !reserved, request == nil, cleanup == nil, !Task.isCancelled else { return }
        let value = Request(recordingID: recordingID, receipt: snapshot.receipt, repository: repository, setup: setup)
        request = value
        busy = true
        message = nil
        let work = Task {
            do {
                let permission = try await setup.reviewPermission(for: snapshot.scope)
                let result = try await repository.beginReview(id: value.id, recordingID: recordingID,
                                                               receipt: value.receipt, permission: permission)
                guard request?.id == value.id, setup.allowsOwnerAnalysis else { throw CancellationError() }
                _ = try permission.current()
                access = permission
                files = result.1
                content = result.0
                return true
            } catch {
                guard request?.id == value.id else { return false }
                close()
                if error as? VideoMotionError == .busy {
                    message = "No finished, verified movie is available for playback yet."
                } else if !(error is CancellationError) {
                    message = "This set could not be verified for replay. Check access and retained video."
                }
                return false
            }
        }
        _ = await run(work, id: value.id)
    }

    func attach(_ consumer: any VideoMotionReviewPlayer) -> [Int: URL]? {
        guard let request, let content, let access, player == nil, !busy else { return nil }
        do {
            guard request.setup.allowsOwnerAnalysis, files.count == content.replay.segments.count else {
                throw OwnerPracticeError.staleAuthority
            }
            var urls: [Int: URL] = [:]
            for file in files { urls[file.sequence] = try file.checkedURL() }
            // Do not call AVFoundation while the authority/ingress lock is held.
            // Registration precedes the first possible use of a movie URL.
            try access.authorize { player = consumer }
            return urls
        } catch {
            close()
            message = "Access changed or the movie is no longer verified. Close replay and reopen the set."
            return nil
        }
    }

    @discardableResult
    func saveAttempt(at seconds: Double, editing: VideoMotionAnnotation? = nil, stroke: VideoMotionStroke = .unclassified,
                     contact: VideoMotionContact = .unsure, evidence: VideoMotionLabelEvidence = .ownerRecall) async -> Bool {
        guard let content, !busy else { return false }
        guard content.replay.segment(at: seconds) != nil,
              !content.replay.gaps.contains(where: { $0.contains(seconds) }) else {
            message = "Choose a retained video frame."
            return false
        }
        guard editing.map({ content.session.latestAnnotations.contains($0) }) ?? true else {
            message = "The attempt has changed. Select the latest label and try again."
            return false
        }
        return await apply(.mark(seconds, editing, stroke, contact, evidence))
    }

    @discardableResult
    func correctAlignment(correctionSeconds: Double, reason: String) async -> Bool {
        guard let content, !busy else { return false }
        guard content.replay.mappingID != nil else {
            message = "Timing evidence is unavailable. Review video and wrist data separately."
            return false
        }
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        guard correctionSeconds.isFinite, abs(correctionSeconds) <= VideoMotionProtocol.phoneCaptureLimitSeconds,
              !trimmed.isEmpty, trimmed.utf8.count <= 512 else {
            message = "Enter an offset within the recording limit and a short reason."
            return false
        }
        return await apply(.alignment(correctionSeconds, trimmed))
    }

    private func apply(_ change: VideoMotionReviewChange) async -> Bool {
        guard let value = request, let content, let access, !busy, !Task.isCancelled else { return false }
        busy = true
        message = nil
        let work = Task {
            do {
                _ = try access.current()
                let permission = try await value.setup.reviewPermission(for: value.receipt.scope)
                _ = try access.current()
                let updated = try await value.repository.changeReview(id: value.id, expectedRevision: content.session.revision,
                                                                       change: change, permission: permission)
                guard request?.id == value.id, value.setup.allowsOwnerAnalysis else { throw CancellationError() }
                _ = try permission.current()
                self.access = permission
                self.content = updated
                return true
            } catch {
                guard request?.id == value.id else { return false }
                close()
                message = "The edit could not be confirmed. Reopen this set and check the saved revisions."
                return false
            }
        }
        return await run(work, id: value.id)
    }

    private func run(_ work: Task<Bool, Never>, id: UUID) async -> Bool {
        operation = work
        let success = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard request?.id == id else { return false }
        operation = nil
        if Task.isCancelled { close(); return false }
        busy = false
        return success
    }

    func close() {
        guard let previous = request else { return }
        request = nil
        busy = true
        let pending = operation, consumer = player
        operation = nil
        pending?.cancel()
        player = nil
        files = []
        access = nil
        content = nil
        message = nil
        consumer?.stop()
        cleanup = Task {
            _ = await pending?.value
            await consumer?.waitForRelease()
            await previous.repository.endReview(id: previous.id)
            cleanup = nil
            busy = false
        }
    }

    func waitForCleanup() async { await cleanup?.value }
}
