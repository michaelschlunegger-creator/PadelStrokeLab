import PadelCore
import PadelDesign
import SwiftUI
import UIKit

struct VideoMotionCopyPanel: View {
    let recordingID: UUID
    let host: VideoMotionCopyHost
    @Environment(RecordingLibraryModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var options = VideoMotionCopyOptions()

    var body: some View {
        let copy = model.videoCopy
        VStack(alignment: .leading, spacing: 16) {
            Text("Save a set to Files").font(.title2.bold())
            Text("This copy contains the selected set, its timing information and label history. Heart rate is excluded.")
                .font(.subheadline)
            switch copy.phase {
            case .idle:
                Group {
                    Toggle("Video and original audio", isOn: $options.includeMedia)
                    Toggle("Watch motion samples", isOn: $options.includeMotion)
                    Toggle("Allow a partial copy", isOn: $options.allowPartial)
                }
                .disabled(model.busy || !model.ownerAnalysisAvailable)
                if !options.includeMotion && !options.includeMedia {
                    Text("Select video or motion to continue.")
                } else if !options.valid {
                    Text("Leaving out video or motion requires a partial copy.")
                } else if options.allowPartial {
                    Text("Interrupted recordings may contain gaps or unplayable clips. Check the contents before saving.")
                }
                Button("Check copy", systemImage: "checkmark.shield") {
                    Task {
                        guard scenePhase == .active else { return }
                        await model.prepareVideoCopy(recordingID, options: options)
                    }
                }
                .buttonStyle(PracticeActionStyle())
                .disabled(model.busy || !model.ownerAnalysisAvailable || !options.valid || scenePhase != .active)
                .accessibilityIdentifier("checkVideoMotionCopy")
                if let message = copy.message { Text(message).font(.callout) }
            case .ready:
                if let preview = copy.preview, preview.report.binding.recordingID == recordingID {
                    contents(preview)
                    Button("Save Copy…", systemImage: "folder") {
                        Task { await copy.save(using: host) }
                    }
                    .buttonStyle(PracticeActionStyle())
                    .disabled(!model.ownerAnalysisAvailable || scenePhase != .active)
                    .accessibilityIdentifier("saveVideoMotionCopy")
                    Button("Cancel") { copy.cancel() }
                }
            case .preparing, .checking:
                ProgressView(copy.phase == .preparing ? "Checking archive contents…" : "Verifying the copy…")
                Button("Cancel") { copy.cancel() }
            case .saving: Text(copy.message ?? "Choose a destination or cancel in Files.")
            case .waiting:
                Text("Waiting for Files to finish before removing the temporary copy. Use Cancel in Files if it is still open.")
                Button("Check Files again") { copy.recheckDismissal() }
            case .cleaning: ProgressView("Removing the temporary copy…")
            case .cleanupPending: EmptyView()
            }
            Text("Choose On My iPhone to keep the copy on this device. Cloud folders can sync. Deleting this practice leaves your saved copy in Files.")
                .font(.footnote).foregroundStyle(PracticeTheme.secondaryInk(scheme))
        }
        .tint(PracticeTheme.accent(scheme))
        .practiceCard()
    }

    @ViewBuilder private func contents(_ preview: VideoMotionCopyPreview) -> some View {
        let report = preview.report
        let media = report.entries.filter { $0.name.hasPrefix("media/") }.count
        let bytes = ByteCountFormatter.string(fromByteCount: Int64(preview.byteCount), countStyle: .file)
        Text(report.isPartial ? "Partial copy · \(bytes)" : "Video and motion copy · \(bytes)")
            .font(.headline).accessibilityIdentifier("videoMotionCopySummary")
        Text(report.rawOmitted ? "Motion samples omitted." : "Original Watch motion samples included.")
        if report.mediaOmitted {
            Text("Video and audio omitted.")
        } else {
            Text("Original media files included: \(media).")
            if !report.unverifiedMedia.isEmpty {
                Text("Unverified media files: \(report.unverifiedMedia.count). These files may not play.")
            }
        }
        Text("The .pslvideo archive includes session history, available timing mappings and SHA-256 checksums. File checks cannot confirm playback or alignment.")
            .font(.footnote).foregroundStyle(PracticeTheme.secondaryInk(scheme))
    }
}

/// Keep the presenter in this detail's own window. Avoid presenting from an
/// unrelated scene or handing a URL to a SwiftUI sheet waiting to appear.
struct VideoMotionCopyAnchor: UIViewControllerRepresentable {
    let host: VideoMotionCopyHost
    func makeUIViewController(context: Context) -> VideoMotionCopyHost { host }
    func updateUIViewController(_ controller: VideoMotionCopyHost, context: Context) {}
}

final class VideoMotionCopyHost: UIViewController, VideoMotionCopyPresentation {
    private weak var opening: UIDocumentPickerViewController?
    private var pendingCancellationNotice = false
    private var detachCheck: Task<Void, Never>?

    var isReady: Bool {
        guard viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive else { return false }
        var ancestor: UIViewController? = self
        while let current = ancestor {
            guard current.presentedViewController == nil, current.transitionCoordinator == nil, !current.isBeingDismissed,
                  !current.isBeingPresented, !current.isMovingFromParent else { return false }
            ancestor = current.parent
        }
        return true
    }

    func presentCopyPicker(_ picker: UIDocumentPickerViewController) -> Bool {
        guard isReady, opening == nil else { return false }
        opening = picker
        present(picker, animated: true) { [weak self, weak picker] in
            guard let self, let picker, self.opening === picker else { return }
            self.opening = nil
            if self.pendingCancellationNotice {
                self.requestOwnerCancellation(picker)
            }
        }
        // UIKit can attach the picker after present returns. Once invoked,
        // retain the copy until its native result and observed detachment.
        return true
    }

    private func hasPresentation(_ picker: UIDocumentPickerViewController) -> Bool {
        picker.presentingViewController != nil || picker.presentedViewController != nil
            || picker.parent != nil || picker.viewIfLoaded?.window != nil
            || picker.isBeingPresented || picker.isBeingDismissed || picker.transitionCoordinator != nil
    }

    func hasDetached(_ picker: UIDocumentPickerViewController) -> Bool {
        opening !== picker && !hasPresentation(picker)
    }

    func requestOwnerCancellation(_ picker: UIDocumentPickerViewController) {
        if opening === picker {
            pendingCancellationNotice = true
            return
        }
        pendingCancellationNotice = false
        let message = "Access changed or deletion was requested. Tap Cancel in Files to finish. A copy already saved stays outside the app."
        guard picker.presentedViewController == nil, picker.viewIfLoaded?.window != nil,
              !picker.isBeingDismissed else {
            UIAccessibility.post(notification: .announcement, argument: message)
            return
        }
        let notice = UIAlertController(title: "Cancel this copy in Files", message: message, preferredStyle: .alert)
        notice.addAction(UIAlertAction(title: "Return to Files", style: .default))
        picker.present(notice, animated: true)
    }

    func dismissCopyPicker(_ picker: UIDocumentPickerViewController, completion: @escaping @MainActor () -> Void) {
        pendingCancellationNotice = false
        // Only a terminal delegate result reaches here. It can precede the
        // presentation completion, which must then ignore this picker.
        if opening === picker { opening = nil }
        if let transition = picker.transitionCoordinator, picker.isBeingPresented || picker.isBeingDismissed {
            let attached = transition.animate(alongsideTransition: nil) { [weak self] _ in
                self?.finishDismissal(picker, completion: completion)
            }
            if attached { return }
        }
        finishDismissal(picker, completion: completion)
    }

    private func finishDismissal(_ picker: UIDocumentPickerViewController, completion: @escaping @MainActor () -> Void) {
        let stopped: @MainActor @Sendable () -> Void = { [weak self, weak picker] in
            guard let self, let picker else { return }
            if self.hasDetached(picker) { completion(); return }
            self.detachCheck?.cancel()
            self.detachCheck = Task { [weak self, weak picker] in
                // A transition or nested controller can outlive the first UIKit
                // completion. Only observation of real detachment releases it.
                // The UI and foreground recheck remain available afterwards.
                for _ in 0..<30 {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard let self, let picker else { return }
                    if self.hasDetached(picker) { completion(); return }
                }
            }
        }
        if picker.presentingViewController != nil, !picker.isBeingDismissed, !picker.isBeingPresented {
            picker.dismiss(animated: true, completion: stopped)
        } else {
            stopped()
        }
    }
}
