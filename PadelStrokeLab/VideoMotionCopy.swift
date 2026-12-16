import CryptoKit
import Foundation
import Observation
import PadelCore
import UIKit

nonisolated struct VideoCopyPermission: Sendable {
    let current: @Sendable () throws -> OwnerChannelSnapshot
    let claim: @MainActor @Sendable (VideoCopyHandoff) throws -> Void
    func callAsFunction() throws -> OwnerChannelSnapshot { try current() }
}

/// A one-use receipt for the exact prepared operation. This object has no
/// observation, delegates or callbacks. Its commit is the handoff boundary.
@MainActor final class VideoCopyHandoff {
    let attempt = UUID()
    let scope: OwnerPracticePublicationScope
    private(set) var committed = false

    init(scope: OwnerPracticePublicationScope) { self.scope = scope }
    func commit(scope: OwnerPracticePublicationScope) throws {
        guard !committed, self.scope == scope else { throw VideoMotionError.conflict }
        committed = true
    }
}

nonisolated struct VideoMotionCopyOptions: Sendable {
    var includeMotion = true
    var includeMedia = true
    var allowPartial = false
    var valid: Bool { (includeMotion || includeMedia) && (allowPartial || (includeMotion && includeMedia)) }
}

nonisolated struct VideoMotionCopyPreview: Sendable {
    let report: VideoMotionArchiveInspection
    let byteCount: Int
}

/// Only the recording library actor can hold or release the native consumer's Core lease.
nonisolated struct VideoMotionCopyStorage {
    let attempt: UUID
    let prepared: VideoMotionPreparedArchive
    var lease: VideoMotionExportLease?
}

extension RecordingLibraryRepository {
    func prepareCopy(attempt: UUID, recordingID: UUID, receipt: OwnerPracticeReceipt,
                     options: VideoMotionCopyOptions, current: VideoCopyPermission) throws -> VideoMotionCopyPreview {
        let state = try current()
        guard options.valid, copyStorage == nil, let snapshot = try ownerPractice(recordingID),
              snapshot.receipt == receipt, Self.matches(snapshot, owner: state.authority),
              let binding = try VideoMotionStore.retainedBinding(base: base, recordingID: recordingID, current: state),
              binding.recordingID == recordingID, binding.practiceID == receipt.practiceID,
              let context = snapshot.sets.first(where: { $0.context.recordingID == recordingID })?.context,
              context.captureMode == .videoMotionMixedReferenceV1, context.acceptedSetup == binding.preparation.draft,
              context.authorityDigest == SHA256.hash(data: try binding.preparation.authority.encoded())
                .map({ String(format: "%02x", $0) }).joined() else { throw VideoMotionError.integrity }
        // Compare the exact raw context even for a media-only copy. Core reopens and
        // verifies the immutable revision again when the raw bytes are selected.
        let prepared = try VideoMotionArchive.prepare(base: base, binding: binding,
            raw: options.includeMotion ? snapshot : nil, includeMedia: options.includeMedia,
            allowPartial: options.allowPartial, current: current.current)
        copyStorage = .init(attempt: attempt, prepared: prepared)
        _ = try current()
        let report = try VideoMotionArchive.inspect(prepared.url)
        guard report.binding == binding, report.rawOmitted == !options.includeMotion,
              options.includeMedia || report.mediaOmitted, options.allowPartial || !report.isPartial,
              !report.includesHeartRate else { throw VideoMotionError.integrity }
        _ = try current()
        return .init(report: report, byteCount: prepared.byteCount)
    }

    func acquireCopy(attempt: UUID, recordingID: UUID, receipt: OwnerPracticeReceipt,
                     current: VideoCopyPermission) throws -> URL {
        guard let storage = copyStorage, storage.attempt == attempt, storage.lease == nil,
              try ownerPractice(recordingID)?.receipt == receipt else { throw VideoMotionError.conflict }
        let lease = try VideoMotionArchive.acquirePublication(storage.prepared, base: base, current: current.current)
        copyStorage?.lease = lease
        return lease.url
    }

    func finishCopy(attempt: UUID) throws {
        guard let storage = copyStorage else { return }
        guard storage.attempt == attempt else { throw VideoMotionError.conflict }
        if let lease = storage.lease {
            // A failed close still releases the Store. A later explicit retry must
            // re-establish the exact original namespace and file identity via discard.
            copyStorage?.lease = nil
            try lease.close()
        } else {
            try VideoMotionArchive.discard(storage.prepared, base: base)
        }
        copyStorage = nil
    }
}

/// The presentation host supplies UIKit's dismissal completion independently of
/// the UIDocumentPickerDelegate result. Neither signal by itself ends ownership.
@MainActor protocol VideoMotionCopyPresentation: AnyObject {
    var isReady: Bool { get }
    /// Return false only if no native presentation was accepted.
    func presentCopyPicker(_ picker: UIDocumentPickerViewController) -> Bool
    func hasDetached(_ picker: UIDocumentPickerViewController) -> Bool
    func requestOwnerCancellation(_ picker: UIDocumentPickerViewController)
    func dismissCopyPicker(_ picker: UIDocumentPickerViewController, completion: @escaping @MainActor () -> Void)
}

@MainActor @Observable
final class VideoMotionCopy: NSObject, UIDocumentPickerDelegate {
    enum Phase { case idle, preparing, ready, checking, saving, waiting, cleaning, cleanupPending }
    private(set) var phase = Phase.idle
    private(set) var preview: VideoMotionCopyPreview?
    private(set) var message: String?

    private struct Request {
        let handoff: VideoCopyHandoff
        var id: UUID { handoff.attempt }
        let recordingID: UUID
        let receipt: OwnerPracticeReceipt
        let repository: RecordingLibraryRepository
        let setup: PracticeSetupModel
    }
    @ObservationIgnored private var request: Request?
    @ObservationIgnored private var permission: VideoCopyPermission?
    @ObservationIgnored private var operation: Task<Void, Never>?
    @ObservationIgnored private var operationID: UUID?
    @ObservationIgnored private var cleanup: Task<Void, Never>?
    @ObservationIgnored private var picker: UIDocumentPickerViewController?
    @ObservationIgnored private var host: (any VideoMotionCopyPresentation)?
    @ObservationIgnored private var terminal = false
    @ObservationIgnored private var dismissed = false
    @ObservationIgnored private var interrupted = false
    @ObservationIgnored private var incoming: [CheckedContinuation<Void, Never>] = []
    var hasClaimedHandoff: Bool { request?.handoff.committed == true }
    var hasWaitingDeletion: Bool { !incoming.isEmpty }

    func prepare(recordingID: UUID, snapshot: OwnerPracticeBundleSnapshot, options: VideoMotionCopyOptions,
                 repository: RecordingLibraryRepository, setup: PracticeSetupModel) async {
        guard phase == .idle, !Task.isCancelled else { return }
        let value = Request(handoff: VideoCopyHandoff(scope: snapshot.scope),
            recordingID: recordingID, receipt: snapshot.receipt, repository: repository, setup: setup)
        request = value
        phase = .preparing
        message = nil
        interrupted = false
        let work = Task {
            do {
                let current = try await setup.videoCopyPermission(for: snapshot.scope)
                let result = try await repository.prepareCopy(attempt: value.id, recordingID: recordingID,
                    receipt: value.receipt, options: options, current: current)
                _ = try current()
                guard setup.allowsOwnerAnalysis else { throw OwnerPracticeError.staleAuthority }
                permission = current
                preview = result
                phase = .ready
            } catch {
                let reason: String
                switch error {
                case is CancellationError: reason = "Copy cancelled."
                case VideoMotionError.invalid: reason = "This set needs a partial copy. Check what is available before saving."
                case VideoMotionError.busy: reason = "Recording or file access is still in progress. Try again when it finishes."
                case VideoMotionError.capacity: reason = "This set exceeds the archive limit. Try a partial copy."
                default: reason = "The copy could not be verified. Check access, storage and the selected recording."
                }
                startCleanup(message: reason)
            }
        }
        await run(work)
    }

    func save(using presenter: any VideoMotionCopyPresentation) async {
        guard phase == .ready, let value = request, let permission, !Task.isCancelled else { return }
        phase = .checking
        let work = Task {
            do {
                _ = try permission()
                let current = try await value.setup.videoCopyPermission(for: value.receipt.scope)
                let url = try await value.repository.acquireCopy(attempt: value.id, recordingID: value.recordingID,
                    receipt: value.receipt, current: current)
                // Recheck durable authority after potentially lengthy file verification.
                let latest = try await value.setup.videoCopyPermission(for: value.receipt.scope)
                guard presenter.isReady else { throw VideoMotionError.busy }
                _ = try permission()
                _ = try latest()
                // Final admission and native publication share one MainActor turn.
                // No provider or presentation callback runs under a consent/transport lock.
                preview = nil
                phase = .saving
                guard presenter.isReady, !interrupted, value.setup.allowsOwnerAnalysis else {
                    throw OwnerPracticeError.staleAuthority
                }
                // UIKit first receives the private URL after the atomic claim.
                try permission.claim(value.handoff)
                let controller = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
                controller.delegate = self
                controller.isModalInPresentation = true
                controller.shouldShowFileExtensions = true
                controller.modalPresentationStyle = .formSheet
                picker = controller
                host = presenter
                terminal = false
                dismissed = false
                if !presenter.presentCopyPicker(controller), picker === controller {
                    controller.delegate = nil
                    picker = nil
                    host = nil
                    startCleanup(message: "Files could not open. Return to this set and try again.")
                }
            } catch {
                startCleanup(message: "Copy stopped before opening Files. Review the recording and try again.")
            }
        }
        await run(work)
    }

    private func run(_ work: Task<Void, Never>) async {
        let id = UUID()
        operationID = id
        operation = work
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
        // An older caller can resume after the owner has already tapped Save Copy.
        guard operationID == id else { return }
        operation = nil
        operationID = nil
        await cleanup?.value
    }

    func leaveDetail() {
        if phase == .idle { message = nil }
        else { suspend() }
    }

    /// Files owns the presented interaction. Switching apps is not a Cancel
    /// result. Keep the native buttons available when the owner returns.
    func suspend() {
        if phase != .saving && phase != .waiting { cancel() }
    }

    func cancel(for practiceID: UUID? = nil) {
        if let practiceID, request?.receipt.practiceID != practiceID { return }
        switch phase {
        case .preparing, .checking:
            // The work task owns cleanup even when cancellation races its return.
            operation?.cancel()
            preview = nil
        case .ready:
            startCleanup(message: "Copy cancelled.")
        case .saving, .waiting:
            guard !interrupted else { return }
            interrupted = true
            message = "Tap Cancel in Files to finish. Any saved copy stays outside the app."
            // UIKit does not guarantee a Cancel delegate callback for a
            // programmatic dismissal. Once handed off, ask the owner to cancel
            // in Files. Keep the retained lease and any pending deletion alive.
            if !terminal, let picker { host?.requestOwnerCancellation(picker) }
        case .idle, .cleaning, .cleanupPending: break
        }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        receivedResult(controller, saved: false)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        receivedResult(controller, saved: urls.count == 1)
    }

    private func receivedResult(_ controller: UIDocumentPickerViewController, saved: Bool) {
        guard controller === picker, !terminal else { return }
        terminal = true
        if !interrupted {
            message = saved ? "Files reported a saved copy. Check the destination in Files." : "Copy cancelled."
        }
        requestDismissal()
        finishIfStopped()
    }

    private func requestDismissal() {
        guard terminal, phase == .saving, let picker, let host else { return }
        phase = .waiting
        host.dismissCopyPicker(picker) { [weak self, weak picker] in
            guard let self, let picker, picker === self.picker else { return }
            self.recheckDismissal()
        }
    }

    func recheckDismissal() {
        guard phase == .waiting, let picker, host?.hasDetached(picker) == true else { return }
        dismissed = true
        finishIfStopped()
    }

    private func finishIfStopped() {
        guard phase == .waiting, terminal, dismissed, let controller = picker,
              host?.hasDetached(controller) == true else { return }
        picker?.delegate = nil
        picker = nil
        host = nil
        startCleanup(message: interrupted ? "Copy interrupted. Check Files for any independently saved copy." : message)
    }

    private func startCleanup(message: String?) {
        guard let value = request, picker == nil else { return }
        phase = .cleaning
        permission = nil
        preview = nil
        self.message = nil
        cleanup = Task {
            do {
                try await value.repository.finishCopy(attempt: value.id)
                request = nil
                self.message = message
                phase = .idle
                let requests = incoming
                incoming.removeAll()
                for waiter in requests { waiter.resume() }
            } catch {
                self.message = "Temporary copy cleanup is incomplete. Retry before exporting or deleting this practice."
                phase = .cleanupPending
            }
        }
    }

    func retryCleanup() {
        guard phase == .cleanupPending else { return }
        startCleanup(message: "Temporary copy removed.")
    }

    func waitForCleanup() async {
        await operation?.value
        await cleanup?.value
    }

    /// The incoming handler owns the original acknowledgment and ingress token.
    /// Leave it suspended, without holding the setup worker or file locks, until
    /// native termination and exact cleanup. Local deletion returns busy instead.
    func drainForIncomingDeletion() async {
        guard request != nil else { return }
        await withCheckedContinuation { incoming.append($0) }
    }
}
