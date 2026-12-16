import PadelCore
import PadelDesign
import SwiftUI

struct VideoMotionReviewView: View {
    let recordingID: UUID
    @Environment(RecordingLibraryModel.self) private var library
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @State private var playback = VideoMotionReviewPlayback()
    @State private var editor: AttemptSelection?
    @State private var choosingAttempt = false
    @State private var scrub: Double?
    @State private var closing = false
    private var review: VideoMotionReviewModel { library.videoReview }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if closing {
                        ProgressView("Closing the recording…")
                    } else if let content = review.content {
                        #if DEBUG
                        if library.isSyntheticUIReview {
                            Text("SYNTHETIC UI REVIEW").font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        #endif
                        playerSection(content)
                        if let issue = playback.issue {
                            Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                        let match = scrub == nil ? playback.frameSeconds.flatMap { content.match(at: $0) } : nil
                        ReviewMotionPanel(content: content, match: match)
                        attempts(content)
                        ReviewAlignmentPanel(review: review, replay: content.replay, session: content.session,
                                             enabled: playback.ready && !playback.seeking, pause: playback.pause)
                    } else if review.busy || review.message == nil {
                        ProgressView("Checking the recording…")
                    }
                    if let issue = review.message {
                        Label(issue, systemImage: "info.circle").fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: 760, alignment: .leading).frame(maxWidth: .infinity)
                .padding(16)
            }
            .accessibilityIdentifier("review.screen")
            .background(PracticeTheme.canvas(scheme))
            .navigationTitle("Video and motion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark", action: finish)
                        .disabled(closing).accessibilityIdentifier("review.close")
                }
            }
        }
        .tint(PracticeTheme.accentColor)
        .preferredColorScheme(.dark)
        .task {
            guard !closing, phase == .active else { return }
            await library.openVideoReview(recordingID)
            guard !Task.isCancelled, !closing, phase == .active, let content = review.content,
                  let urls = review.attach(playback) else { return }
            playback.prepare(content, urls: urls)
        }
        .onChange(of: review.content == nil) { _, absent in
            if absent { editor = nil; scrub = nil; playback.stop() }
        }
        .onChange(of: phase) { _, next in if next != .active { finish() } }
        .onDisappear {
            if !closing {
                review.close()
                playback.stop()
                Task { await review.waitForCleanup() }
            }
        }
        .sheet(item: $editor) { selection in
            ReviewAttemptEditor(review: review, playback: playback, selection: selection)
                .presentationDetents([.large]).interactiveDismissDisabled(review.busy)
        }
    }

    private func finish() {
        guard !closing else { return }
        closing = true; editor = nil; scrub = nil
        review.close()
        playback.stop()
        Task {
            await review.waitForCleanup()
            dismiss()
        }
    }

    private func playerSection(_ content: VideoMotionReviewContent) -> some View {
        let duration = content.replay.durationSeconds
        return VStack(spacing: 8) {
            ReviewPicture(player: playback.player)
                .aspectRatio(16 / 9, contentMode: .fit)
                .background(.black)
                .overlay {
                    if !playback.ready, playback.issue == nil { ProgressView("Opening movie…") }
                    else if playback.ready && !playback.hasFrame && !playback.seeking {
                        Text(playback.seconds >= duration ? "End of video" : "No video frame here")
                            .font(.callout.bold()).padding(10).background(.black, in: .capsule)
                    }
                }
                .clipShape(.rect(cornerRadius: 18))
                .accessibilityLabel("Practice video with original audio")
            Slider(value: Binding(get: { scrub ?? playback.seconds }, set: { scrub = $0 }),
                   in: 0...duration, onEditingChanged: { editing in
                if editing { playback.pause() }
                else if let value = scrub { scrub = nil; playback.seek(to: value) }
            })
            .accessibilityLabel("Video time")
            .accessibilityValue("\(timeLabel(scrub ?? playback.seconds)) of \(timeLabel(duration))")
            .accessibilityIdentifier("review.seek")
            .accessibilityAdjustableAction { change in
                playback.seek(to: max(0, min(duration, playback.seconds + (change == .increment ? 0.1 : -0.1))))
            }
            .disabled(!playback.ready || playback.seeking)
            HStack {
                Text(timeLabel(scrub ?? playback.seconds)).monospacedDigit()
                Spacer()
                Label("Original audio", systemImage: "waveform")
                Spacer()
                Text(timeLabel(duration)).monospacedDigit()
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 22) {
                Button { playback.step(-1) } label: {
                    Image(systemName: "backward.frame.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Previous frame").accessibilityIdentifier("review.previousFrame")
                Button { playback.toggle() } label: {
                    Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                        .frame(width: 48, height: 48)
                        .foregroundStyle(PracticeTheme.onAccent)
                        .background(PracticeTheme.accentColor, in: .circle)
                }
                .accessibilityLabel(playback.playing ? "Pause" : "Play")
                .accessibilityIdentifier("review.play")
                Button { playback.step(1) } label: {
                    Image(systemName: "forward.frame.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Next frame").accessibilityIdentifier("review.nextFrame")
            }
            .font(.title2).disabled(!playback.ready || playback.seeking || scrub != nil)
            if content.media.state == .partial || content.session.retention == .partial {
                Label("Partial recording", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
            if !content.replay.gaps.isEmpty || content.replay.hasUnlocatedGaps {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Media gaps", systemImage: "rectangle.split.2x1")
                    if content.replay.hasUnlocatedGaps {
                        Text("Some missing footage has no reliable timing. Use the separate motion chart.")
                    }
                    ForEach(Array(content.replay.gaps.enumerated()), id: \.offset) { _, gap in
                        Text("\(timeLabel(gap.lowerBound)) – \(timeLabel(gap.upperBound))").monospacedDigit()
                    }
                }
                .font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine).accessibilityIdentifier("review.gaps")
            }
        }
    }

    private func attempts(_ content: VideoMotionReviewContent) -> some View {
        let latest = content.session.latestAnnotations
        let active = content.replay.mappingID.map { content.session.alignmentHistory.last?.id ?? $0 }
        return VStack(alignment: .leading, spacing: 12) {
            PracticeEyebrow("Owner labels")
            Button {
                guard let frame = playback.frameSeconds, playback.canSaveFrame(frame) else { return }
                editor = AttemptSelection(seconds: frame, displayed: frame, existing: nil)
            } label: {
                let title = playback.playing ? "Pause to add an attempt" :
                    playback.frameSeconds.map { "Add attempt at \(timeLabel($0))" } ?? "Add attempt"
                Label(title, systemImage: "plus.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PracticeActionStyle()).accessibilityIdentifier("review.add")
            .disabled(playback.frameSeconds.map { playback.canSaveFrame($0) } != true ||
                      review.busy || choosingAttempt || scrub != nil)
            Text(ReviewLabelText.count(latest.count)).font(.subheadline).foregroundStyle(PracticeTheme.secondaryInk(scheme))
            ForEach(Array(latest.enumerated()), id: \.element.attemptID) { index, value in
                let time = value.videoRange?.startSeconds
                let sameMedia = value.videoRange?.mediaID == content.replay.mediaID
                let label = "\(value.stroke.title) · \(value.contact.title)"
                let link = ReviewLabelText.link(saved: value.motionMatch?.mappingRevisionID, current: sameMedia ? active : nil)
                let details = [time.map(timeLabel) ?? "No video time", "Revision \(value.revision)", link].joined(separator: " · ")
                HStack {
                    Button {
                        guard let time, sameMedia, playback.canSelect(time), !choosingAttempt else { return }
                        choosingAttempt = true
                        Task {
                            defer { choosingAttempt = false }
                            guard let frame = await playback.frameForEdit(at: time),
                                  !closing, phase == .active, review.content != nil,
                                  playback.canSaveFrame(frame) else { return }
                            editor = AttemptSelection(seconds: time, displayed: frame, existing: value)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(label).font(.headline)
                            Text(details).font(.caption).foregroundStyle(PracticeTheme.secondaryInk(scheme))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(label), edit attempt \(index + 1)")
                    .accessibilityValue(details)
                    .accessibilityIdentifier("review.attempt.\(index)")
                    .disabled(!sameMedia || time.map { playback.canSelect($0) } != true ||
                              !playback.ready || playback.seeking || review.busy || choosingAttempt || scrub != nil)
                    if sameMedia, let time {
                        Button { playback.seek(to: time) } label: {
                            Image(systemName: "scope").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel("Seek to attempt \(index + 1)")
                        .disabled(!playback.ready || playback.seeking)
                    }
                }
                Divider()
            }
            if !content.session.annotations.isEmpty {
                DisclosureGroup("Label history") {
                    ForEach(Array(content.session.annotations.enumerated().reversed()), id: \.offset) { _, value in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(value.stroke.title) · \(value.contact.title) · Revision \(value.revision)")
                                .font(.subheadline.bold())
                            Text("Owner · \(value.evidence.title) · \(value.videoRange.map { timeLabel($0.startSeconds) } ?? "No video time")")
                            Text(Date(timeIntervalSince1970: value.changedAtUnixSeconds), format: .dateTime.day().month().hour().minute().second())
                            if value.isDeleted { Text("Removed") }
                            if let note = value.note { Text(note) }
                        }
                        .font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
                    }
                }
            }
        }.practiceCard()
    }
}

enum ReviewLabelText {
    static func count(_ count: Int) -> String {
        count == 1 ? "1 manually labelled attempt" : "\(count) manually labelled attempts"
    }
    static func link(saved: UUID?, current: UUID?) -> String {
        guard let saved else { return "Unmatched" }
        guard let current else { return "Saved match unavailable" }
        return saved == current ? "Motion linked" : "Linked at an earlier alignment"
    }
}

private struct ReviewMotionPanel: View {
    let content: VideoMotionReviewContent
    let match: VideoMotionMatch?
    @State private var cursor: Double?
    @State private var width = 0.5
    private var chart: VideoMotionChart { content.chart }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(match == nil ? "Separate timelines" : "Estimated alignment")
                .font(.headline).accessibilityIdentifier("review.alignment")
            if let match, let origin = chart.bounds?.lowerBound {
                Text("\(timeLabel(match.startTimestamp - origin)) since first Watch reading · ±\(milliseconds(match.uncertaintySeconds)) ms")
                    .font(.subheadline.monospacedDigit())
                    .accessibilityLabel("\(number(match.startTimestamp - origin)) seconds since first Watch reading, plus or minus \(milliseconds(match.uncertaintySeconds)) milliseconds")
                if !content.session.alignmentHistory.isEmpty {
                    Text("Owner correction \(signedOffset(content.replay.correctionSeconds))")
                        .font(.caption).foregroundStyle(PracticeTheme.accentColor)
                }
            } else {
                Text("There’s no verified motion match at this video time. Explore the Watch readings independently.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let bounds = chart.bounds, bounds.upperBound > bounds.lowerBound, !chart.points.isEmpty {
                let center = match?.startTimestamp ?? cursor ?? (bounds.lowerBound + bounds.upperBound) / 2
                let window = (center - width / 2)...(center + width / 2)
                VStack(alignment: .leading, spacing: 12) {
                    trace("Acceleration", unit: "g", series: \.acceleration, tint: PracticeTheme.accentColor,
                          bounds: bounds, center: center, window: window)
                    trace("Rotation", unit: "°/s", series: \.rotation, tint: .white,
                          bounds: bounds, center: center, window: window)
                }
                .accessibilityElement(children: .contain).accessibilityIdentifier("review.motion")
                if match == nil {
                    Slider(value: Binding(get: { center }, set: { cursor = $0 }), in: bounds)
                        .accessibilityLabel("Time since first Watch reading")
                        .accessibilityValue("\(number(center - bounds.lowerBound)) seconds")
                    Text("\(timeLabel(center - bounds.lowerBound)) since first Watch reading").font(.caption.monospacedDigit())
                }
                Picker("Window", selection: $width) {
                    Text("0.25 s").tag(0.25)
                    Text("0.5 s").tag(0.5)
                    Text("1 s").tag(1.0)
                }.pickerStyle(.segmented)
                if let summary = chart.summary(in: window) {
                    Text("\(summary.count) samples over \(timeLabel(width))").font(.caption.bold())
                    metric("Acceleration", unit: "g", mean: summary.meanAcceleration, peak: summary.peakAcceleration)
                    metric("Rotation", unit: "°/s", mean: summary.meanRotation, peak: summary.peakRotation)
                } else {
                    Text("This window crosses a gap or a recording boundary. No summary is available.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else { Text("Watch motion is unavailable for this set.").foregroundStyle(.secondary) }
        }.practiceCard()
    }

    private func trace(_ name: String, unit: String, series: KeyPath<VideoMotionChart.Point, Double>,
                       tint: Color, bounds: ClosedRange<Double>, center: Double, window: ClosedRange<Double>) -> some View {
        let values = chart.points
        let maximum = values.map { $0[keyPath: series] }.max() ?? 0
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(name, systemImage: "waveform.path").foregroundStyle(tint)
                Spacer()
                Text("0 – \(number(maximum)) \(unit)").monospacedDigit()
            }.font(.caption.bold())
            Canvas { context, size in
                func x(_ time: Double) -> CGFloat {
                    CGFloat((time - bounds.lowerBound) / (bounds.upperBound - bounds.lowerBound)) * size.width
                }
                let start = x(window.lowerBound)
                let band = CGRect(x: start, y: 0, width: x(window.upperBound) - start, height: size.height)
                context.fill(Path(band), with: .color(tint.opacity(0.12)))
                var line = Path(), previous: Int?
                for value in values {
                    let point = CGPoint(x: x(value.timestamp), y: size.height * (1 - value[keyPath: series] / max(maximum, 0.000_001)))
                    if value.segment != previous { line.move(to: point) } else { line.addLine(to: point) }
                    previous = value.segment
                }
                context.stroke(line, with: .color(tint), lineWidth: 1.5)
                let mark = CGRect(x: x(center) - 1, y: 0, width: 2, height: size.height)
                context.fill(Path(mark), with: .color(.white))
            }
            .frame(height: 60).clipped().background(Color.black.opacity(0.25))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name), range zero to \(number(maximum)) \(unit)")
    }

    private func metric(_ name: String, unit: String, mean: Double, peak: Double) -> some View {
        Text("\(name) · mean \(number(mean)) \(unit) · peak \(number(peak)) \(unit)")
            .font(.caption.monospacedDigit()).fixedSize(horizontal: false, vertical: true)
    }
}

private struct ReviewAlignmentPanel: View {
    let review: VideoMotionReviewModel
    let replay: VideoMotionReplay
    let session: VideoMotionSession
    let enabled: Bool
    let pause: () -> Void
    @State private var correction = 0.0
    @State private var reason = ""
    @State private var expanded = false

    var body: some View {
        DisclosureGroup("Adjust alignment", isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Use a visible tap to compare the two timelines. Positive values select a later Watch reading. The original estimate stays in the recording.")
                Text("Current correction \(signedOffset(replay.correctionSeconds))").font(.subheadline.bold())
                if replay.mappingID != nil {
                    Stepper(signedOffset(correction), value: $correction, in: -120...120, step: 0.01)
                        .monospacedDigit().accessibilityLabel("Watch correction, \(signedOffset(correction))")
                    Button("Return to original estimate") { correction = 0 }
                    TextField("Why change the alignment?", text: $reason, axis: .vertical)
                        .textFieldStyle(.roundedBorder).lineLimit(1...4)
                    Button("Save correction") {
                        pause()
                        Task {
                            if await review.correctAlignment(correctionSeconds: correction, reason: reason) {
                                reason = ""
                            }
                        }
                    }
                    .buttonStyle(PracticeActionStyle())
                    .disabled(!enabled || review.busy || reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || reason.utf8.count > 512 || correction == replay.correctionSeconds)
                } else { Text("A measured clock mapping is required for correction.").foregroundStyle(.secondary) }
                ForEach(Array(session.alignmentHistory.reversed()), id: \.id) { item in
                    Divider()
                    Text("Owner · \(signedOffset(item.correctionSeconds))").font(.subheadline.bold())
                    Text(item.reason)
                    Text(Date(timeIntervalSince1970: item.changedAtUnixSeconds), format: .dateTime.day().month().hour().minute().second())
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout).padding(.top, 10)
        }
        .practiceCard()
        .onChange(of: expanded) { _, open in
            if open { pause(); correction = replay.correctionSeconds }
        }
    }
}

private struct AttemptSelection: Identifiable {
    let id = UUID()
    let seconds: Double
    let displayed: Double
    let existing: VideoMotionAnnotation?
}

private struct ReviewAttemptEditor: View {
    let review: VideoMotionReviewModel
    let playback: VideoMotionReviewPlayback
    let selection: AttemptSelection
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var stroke: VideoMotionStroke
    @State private var contact: VideoMotionContact
    @State private var evidence: VideoMotionLabelEvidence
    @State private var saving = false

    init(review: VideoMotionReviewModel, playback: VideoMotionReviewPlayback, selection: AttemptSelection) {
        self.review = review; self.playback = playback; self.selection = selection
        _stroke = State(initialValue: selection.existing?.stroke ?? .unclassified)
        _contact = State(initialValue: selection.existing?.contact ?? .unsure)
        _evidence = State(initialValue: selection.existing?.evidence ?? .ownerRecall)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Video time \(timeLabel(selection.seconds))").font(.title3.bold().monospacedDigit())
                    if abs(selection.seconds - selection.displayed) >= 0.001 {
                        Text("Frame at \(timeLabel(selection.displayed)). Editing keeps the original label time.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    PracticeEyebrow("Stroke")
                    choices([VideoMotionStroke.forehand, .backhand, .unclassified], selection: $stroke,
                            title: { $0.title }, identifier: "review.stroke")
                    PracticeEyebrow("How did contact feel?")
                    choices([VideoMotionContact.clean, .mishit, .unsure], selection: $contact,
                            title: { $0.title }, identifier: "review.contact")
                    Picker("Based on", selection: $evidence) {
                        ForEach([VideoMotionLabelEvidence.ownerRecall, .audioAndVideo, .video], id: \.self) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.menu)
                    Text("Your label is a personal reference. Earlier revisions and spoken labels are kept.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let message = review.message { Text(message).font(.callout) }
                    Button {
                        saving = true
                        Task {
                            guard playback.canSaveFrame(selection.displayed), playback.canSelect(selection.seconds) else {
                                saving = false
                                return
                            }
                            let saved = await review.saveAttempt(at: selection.seconds, editing: selection.existing,
                                stroke: stroke, contact: contact, evidence: evidence)
                            saving = false
                            if saved { dismiss() }
                        }
                    } label: {
                        Text(saving ? "Saving…" : "Save attempt").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(PracticeActionStyle()).accessibilityIdentifier("review.save")
                    .disabled(!playback.canSaveFrame(selection.displayed) || !playback.canSelect(selection.seconds))
                }
                .disabled(saving || review.busy || review.content == nil)
                .padding(20)
            }
            .accessibilityIdentifier("review.editor")
            .background(PracticeTheme.canvas(scheme))
            .navigationTitle(selection.existing == nil ? "New attempt" : "Edit attempt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) }
            }
        }
        .preferredColorScheme(.dark).tint(PracticeTheme.accentColor)
    }

    private func choices<Value: RawRepresentable & Hashable>(_ values: [Value], selection: Binding<Value>,
        title: @escaping (Value) -> String, identifier: String) -> some View where Value.RawValue == String {
        VStack(spacing: 6) {
            ForEach(values, id: \.self) { item in
                let selected = item == selection.wrappedValue
                Button {
                    selection.wrappedValue = item
                } label: {
                    HStack {
                        Text(title(item))
                        Spacer()
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    }
                    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 44)
                    .background(selected ? PracticeTheme.accentColor : PracticeTheme.elevatedSurface,
                                in: .rect(cornerRadius: 12))
                    .foregroundStyle(selected ? PracticeTheme.onAccent : PracticeTheme.ink(scheme))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier(identifier + "." + item.rawValue)
            }
        }
    }
}

private extension VideoMotionStroke {
    var title: String { switch self { case .forehand: "Forehand"; case .backhand: "Backhand"; case .unclassified: "Unclassified" } }
}
private extension VideoMotionContact {
    var title: String { switch self { case .clean: "Clean"; case .mishit: "Mishit"; case .unsure: "Unsure" } }
}
private extension VideoMotionLabelEvidence {
    var title: String { switch self { case .ownerRecall: "My recollection"; case .audioAndVideo: "Audio and video"; case .video: "Video" } }
}
private func number(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(2))) }
private func timeLabel(_ value: Double) -> String { number(value) + " s" }
private func signedOffset(_ value: Double) -> String { (value > 0 ? "+" : "") + timeLabel(value) }
private func milliseconds(_ value: Double) -> String { (value * 1_000).rounded(.up).formatted(.number.precision(.fractionLength(0))) }
