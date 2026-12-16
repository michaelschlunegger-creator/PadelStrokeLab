import AVFoundation
import PadelCore
import PadelDesign
import SwiftUI
import UIKit

/// One visit borrows the running app's coordinator. Leaving the screen cuts
/// off this visit without retiring the camera or its transport handler.
struct VideoCaptureView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(RecordingLibraryModel.self) private var library
    let coordinator: PhoneVideoMotionCoordinator
    let setup: PracticeSetupModel
    @State private var visit = UUID()
    @State private var ownsVisit = false
    @State private var leaving = false
    @State private var issue: String?
    @State private var checking = false

    private var capture: PhoneVideoCapture { coordinator.capture }
    private var state: PhoneVideoMotionCoordinator.CameraState { coordinator.cameraState }
    private var live: Bool {
        switch state {
        case .synchronizing, .ready, .starting, .waitingMotion, .waitingTiming, .recording, .peerUnknown: true
        default: false
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PracticeTheme.Space.large) {
                #if targetEnvironment(simulator)
                Text("Simulator • Camera unavailable").font(.caption.bold())
                    .accessibilityIdentifier("simulatorCameraNotice")
                #endif
                PracticeEyebrow("Video + Motion")
                Text(status).font(.title2.bold()).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("phoneCameraStatus")
                if let count = coordinator.countdownRemaining, coordinator.canCountdown {
                    Text("Get ready · \(count)").font(.largeTitle.monospacedDigit().bold())
                        .accessibilityIdentifier("phoneCameraCountdown")
                }
                if ownsVisit, !leaving {
                    if live {
                        Button(stopTitle, systemImage: "stop.fill", role: .destructive) {
                            Task { await coordinator.stop() }
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("phoneCameraEmergencyStop")
                    }
                    if capture.isPreviewReady, let session = capture.previewSession {
                        PhoneCameraPreview(session: session)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 16))
                            .accessibilityLabel("Rear camera preview")
                    }
                    facts
                    if let issue = issue ?? capture.lastError {
                        Label(issue, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("phoneCameraIssue")
                    }
                    controls
                } else if leaving {
                    ProgressView("Closing camera…")
                }
            }
            .padding(PracticeTheme.Space.large)
            .frame(maxWidth: 760).frame(maxWidth: .infinity)
        }
        .background(PracticeTheme.canvas(scheme))
        .foregroundStyle(PracticeTheme.ink(scheme))
        .tint(PracticeTheme.accent(scheme))
        .navigationTitle("Camera")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if !live && state != .saving || !ownsVisit {
                    Button(state == .preparing || state == .preview ? "Cancel" : "Close") { leave() }
                        .disabled(leaving).accessibilityIdentifier("closePracticeCamera")
                }
            }
        }
        .onAppear { ownsVisit = coordinator.enterCamera(visit) }
        .onDisappear {
            guard ownsVisit, !leaving else { return }
            let old = visit
            Task { await coordinator.leaveCamera(old) }
        }
    }

    private var stopTitle: String {
        state == .synchronizing || state == .ready ? "Cancel readiness" : "Stop recording"
    }

    private var status: String {
        guard ownsVisit else { return "Camera is busy. Close this screen and try again." }
        switch state {
        case .idle: return "Frame your practice"
        case .preparing: return "Preparing camera…"
        case .preview: return "Check the framing"
        case .synchronizing: return "Waiting for Watch and timing checks"
        case .ready: return "Ready for Watch"
        case .starting: return "Waiting for video and audio"
        case .waitingMotion: return "Video and audio recording. Waiting for saved motion samples."
        case .waitingTiming: return "Both recorders started. Checking timing."
        case .recording: return "Go · Recording video and motion"
        case .peerUnknown: return "Recording on iPhone. Watch status unknown."
        case .saving: return "Saving on iPhone…"
        case .cancelled: return "Readiness cancelled. Frame another set to try again."
        case .partial: return "Recording interrupted or incomplete. Check retained data."
        case .motionPending: return "Video saved on iPhone. Motion transfer unverified."
        case .received: return "Video saved and motion received. Watch completion unconfirmed."
        case .review: return "Ready to review in Sessions"
        }
    }

    private var facts: some View {
        VStack(alignment: .leading, spacing: 12) {
            if live {
                Text("On Watch, begin practice if needed. Check your wrist and fit, then tap Start set. Wait for Go before swinging.")
                Text("Stop each set on Watch. Motion is limited to 120 active seconds. iPhone stops within 132 seconds.")
            } else if state == .motionPending || state == .received || state == .review {
                Text("Finish the practice on Watch when you are done. Keep both apps available for transfer.")
            } else if state != .saving {
                Text("Secure your iPhone in landscape with the rear camera facing you. Keep Padel Master open and iPhone unlocked.")
            }
            if let format = capture.format, capture.isPreviewReady, let required = coordinator.requiredStorage {
                Label("\(format.width) × \(format.height) · \(format.framesPerSecond) fps", systemImage: "camera")
                Label(capture.isCaptureRequested
                      ? (capture.isAcquiring ? "Receiving video and audio" : "Waiting for both tracks")
                      : "Microphone access allowed · audio off", systemImage: "mic")
                let amount = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
                Label(live ? "Storage checked when armed · \(amount) required" : "\(amount) required · checked when you arm",
                      systemImage: "internaldrive")
            } else if state == .idle {
                Text("Prepare camera requests camera and microphone access. Preview uses the camera only. Recording starts from Watch.")
            }
        }
        .foregroundStyle(PracticeTheme.secondaryInk(scheme))
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var controls: some View {
        if state == .saving || state == .preparing {
            ProgressView()
        } else if state == .preview {
            Button("Ready for Watch") { prepare(arm: true) }
                .buttonStyle(PracticeActionStyle()).disabled(!setup.canOpenCamera || library.busy)
                .accessibilityIdentifier("phoneCameraArm")
        } else if !live {
            if state == .motionPending, let repository = library.repository {
                Button("Check motion transfer") {
                    checking = true
                    Task {
                        defer { checking = false }
                        await coordinator.checkMotionReceipt(using: repository)
                    }
                }.disabled(checking || library.busy).accessibilityIdentifier("checkMotionTransfer")
            }
            Button(state == .idle ? "Prepare camera" : "Frame another set") { prepare(arm: false) }
                .buttonStyle(PracticeActionStyle())
                .disabled(!setup.canOpenCamera || library.busy || !coordinator.canPrepareCamera || checking)
                .accessibilityIdentifier("phoneCameraPrepare")
            if !setup.canOpenCamera { Text("Return to setup and review your choices with Watch again.") }
            Button("Use motion only") { leave(motionOnly: true) }
                .accessibilityIdentifier("cameraMotionOnly")
        }
    }

    private func prepare(arm: Bool) {
        guard ownsVisit, !leaving, !library.busy, setup.canOpenCamera else { return }
        issue = nil
        Task {
            do {
                guard !leaving, !library.busy else { return }
                if arm { try await coordinator.armCamera(visit) }
                else { try await coordinator.prepareCamera(visit) }
            } catch {
                guard !leaving else { return }
                switch error {
                case PhoneVideoCaptureError.permission: issue = "Allow Camera and Microphone in Settings, or choose motion only."
                case PhoneVideoCaptureError.unavailable: issue = "Camera unavailable. You can still prepare motion only."
                case VideoMotionError.capacity: issue = "Storage or recording history is full. No new set was armed."
                case VideoMotionError.busy: issue = "Recording or file access is still in progress."
                default: issue = "Camera setup did not finish. Check Watch, permissions and storage before retrying."
                }
            }
        }
    }

    private func leave(motionOnly: Bool = false) {
        guard !leaving else { return }
        leaving = true
        Task {
            if ownsVisit { await coordinator.leaveCamera(visit) }
            if motionOnly { setup.setVideoMode(false) }
            dismiss()
        }
    }
}

private struct PhoneCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewSurface {
        let view = PreviewSurface(); view.previewLayer.videoGravity = .resizeAspect
        view.previewLayer.session = session; return view
    }
    func updateUIView(_ view: PreviewSurface, context: Context) {
        if view.previewLayer.session !== session { view.previewLayer.session = session }
    }
    static func dismantleUIView(_ view: PreviewSurface, coordinator: ()) { view.previewLayer.session = nil }
}

private final class PreviewSurface: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
}
