import SwiftUI
import PadelCore
import PadelDesign

struct RecordingLibraryView: View {
    @Environment(RecordingLibraryModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var deletionCandidate: IncompleteVideoPractice?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 12) {
                    PracticeEyebrow("Your recordings")
                    Text("Small sets.\nUseful evidence.")
                        .font(.largeTitle.bold())
                    Text("Record on your Watch, then review and label your attempts here.")
                }
                .foregroundStyle(.white)
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PracticeTheme.hero, in: .rect(cornerRadius: 28))

                Label(model.transferMessage, systemImage: "applewatch.radiowaves.left.and.right")
                    .font(.footnote)
                    .foregroundStyle(PracticeTheme.secondaryInk(scheme))
                    .accessibilityIdentifier("transferStatus")
                if let message = model.practiceDeletionMessage {
                    Text(message).fixedSize(horizontal: false, vertical: true).practiceCard()
                        .accessibilityIdentifier("practiceDeletionStatus")
                }
                if model.loading && model.recordings.isEmpty { ProgressView("Inspecting recordings…") }
                if let error = model.error {
                    Label(error, systemImage: "exclamationmark.triangle")
                        .font(.callout).practiceCard()
                }
                ForEach(model.incompletePractices) { card in
                    incompletePractice(card)
                }
                if !model.loading && model.recordings.isEmpty && model.incompletePractices.isEmpty &&
                    model.error == nil && model.practiceSetup?.videoMotionPreparationLocked != true {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "applewatch").font(.largeTitle).foregroundStyle(PracticeTheme.accent(scheme))
                        Text("Record your first set on your Watch").font(.title2.bold())
                        Text("Wear your Watch on your racket arm. In Video + Motion, play several strokes and say clean, mishit or unsure after each. Review them here after the set.")
                            .accessibilityIdentifier("firstSetRecordingGuidance")
                        Text("Keep both apps available for transfer. Your Watch keeps its original recording.")
                            .font(.footnote).foregroundStyle(PracticeTheme.secondaryInk(scheme))
                    }
                    .practiceCard()
                    .accessibilityIdentifier("recordingsEmptyState")
                }
                ForEach(model.recordings) { recording in
                    NavigationLink {
                        RecordingDetailView(recordingID: recording.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(recordingDate(recording)).font(.headline)
                                Spacer()
                                Image(systemName: "chevron.right").accessibilityHidden(true)
                            }
                            Text("\(recording.status) · \(recording.streams.reduce(0) { $0 + $1.count }) retained samples")
                                .font(.subheadline)
                            Text("\(recording.latestLabels.count) owner attempts · \(recording.receiptVerified ? "Verified receipt" : "Receipt not verified")")
                                .font(.footnote).foregroundStyle(PracticeTheme.secondaryInk(scheme))
                        }
                        .practiceCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("recording-\(recording.id.uuidString)")
                }
            }
            .padding(24)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(PracticeTheme.canvas(scheme))
        .accessibilityIdentifier("recordingsScreen")
        .navigationTitle("Sessions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
                .disabled(model.loading || model.busy)
                .accessibilityIdentifier("refreshRecordings")
        }
        .task { await model.refresh() }
        .onChange(of: model.practiceSetup?.videoMotionPreparationLocked) { _, locked in
            if locked == false { Task { await model.refresh() } }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.refresh() } }
        }
        .onChange(of: model.incompletePractices) { _, current in
            if let deletionCandidate, !current.contains(deletionCandidate) { self.deletionCandidate = nil }
        }
        .alert("Delete entire practice?", isPresented: Binding(
            get: { deletionCandidate != nil },
            set: { if !$0 { deletionCandidate = nil } }
        ), presenting: deletionCandidate) { card in
            Button("Delete entire practice", role: .destructive) {
                Task { await model.confirmIncompletePracticeDeletion(card) }
            }
            .accessibilityIdentifier("confirmIncompletePracticeDeletion")
            Button("Cancel", role: .cancel) {}
        } message: { card in
            Text("\(practiceReference(card))\n\nThis permanently removes every set in the practice, including any video, audio, motion, labels, app heart rate data and local exports. Watch cleanup stays pending until confirmed. Shared copies and Apple Health originals remain.")
        }
    }

    private func incompletePractice(_ card: IncompleteVideoPractice) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(card.retryOperationID == nil ? "Incomplete Video + Motion practice" : "Practice deletion incomplete",
                  systemImage: "exclamationmark.triangle")
                .font(.headline).accessibilityAddTraits(.isHeader)
            Text(practiceReference(card)).font(.subheadline)
            if card.retryOperationID == nil {
                Text(card.missingCount == 1
                    ? "One iPhone reservation has no verified Watch transfer. Video and audio may be missing or interrupted."
                    : "\(card.missingCount) iPhone reservations have no verified Watch transfer. Video and audio may be missing or interrupted.")
                if !card.received.isEmpty {
                    Text("Deleting this practice also removes its transferred sets.")
                }
            } else {
                Text("Retry to finish removing all sets in this practice.")
            }
            Button(card.retryOperationID == nil ? "Delete entire practice" : "Retry practice deletion",
                   role: .destructive) { deletionCandidate = card }
                .disabled(model.busy || model.loading)
                .accessibilityIdentifier("deleteIncompletePractice")
        }
        .practiceCard()
        .accessibilityIdentifier("incompleteVideoPractice")
    }

    private func practiceReference(_ card: IncompleteVideoPractice) -> String {
        let reference = "Practice \(card.id.uuidString.prefix(8))"
        guard let seconds = card.firstReservation else { return reference }
        return Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .standard) + " · " + reference
    }

    private func recordingDate(_ recording: RecordingReview) -> String {
        guard let seconds = recording.report.metadata?.clock.wallAnchorUnixSeconds else { return "Recording needs attention" }
        return Date(timeIntervalSince1970: seconds).formatted(date: .abbreviated, time: .shortened)
    }
}
