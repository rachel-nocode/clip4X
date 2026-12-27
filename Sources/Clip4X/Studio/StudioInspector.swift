import AppKit
import Clip4XCore
import SwiftUI

struct StudioInspector: View {
    let project: StudioProject
    let cut: StudioCut
    let store: StudioStore
    @EnvironmentObject private var model: StudioModel
    @State private var showingOutline = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $model.inspector) {
                ForEach(StudioModel.Inspector.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(12)
            StudioLine()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch model.inspector {
                    case .edit:
                        if let select = model.select { evidence(select) }
                        framing
                        if let clip = model.clip {
                            SourceTrim(clip: clip, index: model.clipIndex)
                                .id(clip).padding(14)
                            StudioLine()
                        }
                        captions
                    case .notes:
                        SourceNotes(project: project, cut: cut, deck: model.deck).id(project.id).padding(14)
                    case .episode:
                        episode
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            StudioLine()
            ReviewGate(cut: cut, deck: model.deck)
        }.background(StudioStyle.surface)
        .sheet(isPresented: $showingOutline) {
            EpisodeOutlineView(outline: StudioOutline(project: project, edit: cut.edit))
                .environmentObject(model)
        }
    }

    private func evidence(_ item: StudioSelect) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Select evidence").fontWeight(.semibold)
                Spacer()
                if let cue = item.cue {
                    Text(StudioTime.code(cue.frame)).font(StudioStyle.time).foregroundStyle(StudioStyle.amber)
                }
            }
            if let cue = item.cue {
                HStack(spacing: 9) {
                    comparison("Before", frame: cue.before)
                    comparison("After", frame: cue.after)
                }
            }
            Text(item.evidence).font(.caption).foregroundStyle(StudioStyle.dim)
                .lineSpacing(2).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            if let quote = item.quote, let frame = item.quoteFrame {
                Button { model.inspectSource(frame) } label: {
                    Text("“\(quote)”").lineLimit(3).multilineTextAlignment(.leading).font(.caption)
                        .foregroundStyle(StudioStyle.accent)
                }.buttonStyle(.plain).help("Jump to \(StudioTime.code(frame))")
            }
        }
        .padding(14).overlay(alignment: .bottom) { StudioLine() }
    }

    private func comparison(_ title: String, frame: Int) -> some View {
        Button { model.inspectSource(frame) } label: {
            VStack(alignment: .leading, spacing: 5) {
                StudioStill(url: project.analysis.evidence(in: store.root, at: frame), fit: true)
                    .frame(height: 70).clipShape(RoundedRectangle(cornerRadius: 4))
                Text(title).font(.caption)
                Text(StudioTime.code(frame)).font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
            }
        }.buttonStyle(.plain).help("Inspect source frame")
    }

    private var framing: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Framing").fontWeight(.semibold)
            Picker("Canvas", selection: Binding(
                get: { cut.edit.settings.canvas },
                set: { value in model.change { $0.settings.canvas = value } }
            )) {
                ForEach(StudioCanvas.allCases, id: \.self) { canvas in
                    Text(canvas == .vertical ? "9:16 Short" : "16:9 Wide").tag(canvas)
                }
            }.labelsHidden().pickerStyle(.segmented)
            Picker("Layout", selection: Binding(
                get: { cut.edit.settings.layout },
                set: { value in model.change { $0.settings.layout = value } }
            )) {
                Text(StudioLayout.source.label).tag(StudioLayout.source)
                if project.analysis.demo != nil {
                    Text(StudioLayout.demo.label).tag(StudioLayout.demo)
                    if project.analysis.face != nil { Text(StudioLayout.pair.label).tag(StudioLayout.pair) }
                }
            }
            HStack(spacing: 8) {
                pinButton(.demo, set: project.analysis.demo != nil)
                pinButton(.face, set: project.analysis.face != nil)
            }
            if model.pin != nil {
                Text("Drag on the original frame. Rescanning keeps your edits and clears reviews.")
                    .font(.caption).foregroundStyle(StudioStyle.amber).fixedSize(horizontal: false, vertical: true)
            }
            Button(action: model.previewStill) { Label("Preview framing", systemImage: "viewfinder") }
                .buttonStyle(DeskButton())
        }
        .padding(14).overlay(alignment: .bottom) { StudioLine() }
    }

    private func pinButton(_ kind: StudioModel.Pin, set: Bool) -> some View {
        Button { model.togglePin(kind) } label: {
            Label(model.pin == kind ? "Cancel" : "\(set ? "Edit" : "Pin") \(kind.rawValue)",
                  systemImage: set ? "pin.fill" : "pin")
        }
        .buttonStyle(DeskButton(primary: model.pin == kind))
        .contextMenu {
            if set { Button("Clear \(kind.rawValue) pin") { model.setPin(kind, rect: nil) } }
        }
        .help("Draw on the source to pin the \(kind.rawValue) and refresh selects")
    }

    private var captions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Burn in captions", isOn: Binding(
                get: { cut.edit.settings.captions },
                set: { enabled in model.change { $0.settings.captions = enabled } }
            )).toggleStyle(.switch).controlSize(.small).disabled(project.analysis.transcript.isEmpty)
            Text(project.analysis.transcript.isEmpty ? "Add timecoded speech to link promises and enable captions." :
                    "\(project.analysis.transcript.count) segments · Original recording audio")
                .font(.caption).foregroundStyle(StudioStyle.dim).fixedSize(horizontal: false, vertical: true)
            Menu(project.analysis.transcript.isEmpty ? "Add transcript" : "Transcript options") {
                Button("Import timed JSON…") { model.attachTranscript(model: false) }
                Button("Use installed Whisper model…") { model.attachTranscript(model: true) }
                    .disabled(!project.source.hasAudio)
                if !project.analysis.transcript.isEmpty {
                    Button("Remove transcript and clear reviews", action: model.detachTranscript)
                }
            }
            Toggle("Read screen text locally", isOn: Binding(
                get: { project.analysis.screenTextEnabled ?? true }, set: model.updateScreenText
            )).toggleStyle(.switch).controlSize(.small)
            Text("Changing the transcript or text detection refreshes selects and clears reviews.")
                .font(.caption).foregroundStyle(StudioStyle.dim).fixedSize(horizontal: false, vertical: true)
        }.padding(14)
    }

    private var episode: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(project.title).font(.headline).textSelection(.enabled)
            if let url = project.confirmedURL { Text(url).font(.caption).textSelection(.enabled) }
            if let maker = project.confirmedMaker { Text(maker).font(.callout).textSelection(.enabled) }
            Button("Title & credits…") { model.isEditingDetails = true }.buttonStyle(DeskButton())
            StudioLine()
            CutName(cut: cut).id(cut.edit.name)
            PosterControl(cut: cut, deck: model.deck)
            StudioLine()
            if let gaps = project.analysis.omittedSwitches, !gaps.isEmpty {
                Text("Suggested window cuts").fontWeight(.semibold)
                Text("Studio found brief, quiet switches back to the same screen. Check the source around each time.")
                    .font(.caption).foregroundStyle(StudioStyle.dim).fixedSize(horizontal: false, vertical: true)
                ForEach(gaps.indices, id: \.self) { i in
                    Button(gaps[i].label) { model.inspectSource(max(0, gaps[i].start - 15)) }
                        .buttonStyle(.plain).font(StudioStyle.time).foregroundStyle(StudioStyle.accent)
                }
            }
            Button("Reset cut to full recording") {
                let range = StudioRange(0, project.source.length)
                model.apply(.replace([StudioClip(range, label: "Original recording")]), at: 0)
            }
            .buttonStyle(DeskButton())
            .disabled(cut.edit.timeline.clips.map(\.range) == [StudioRange(0, project.source.length)])
            .help("Replace the active timeline. Use Undo to return to the previous edit.")
            StudioLine()
            Text("Episode package").fontWeight(.semibold)
            Button("Review titles, copy & chapters…") { showingOutline = true }.buttonStyle(DeskButton())
            Text("Includes approved MP4s, thumbnails, chapters, copy, offline review and an editable source timeline. FCPXML includes the original file path.")
                .font(.caption).lineSpacing(3).foregroundStyle(StudioStyle.dim).fixedSize(horizontal: false, vertical: true)
            Button("Package all cuts…") { model.export(all: true) }
                .buttonStyle(DeskButton(primary: true)).disabled(!project.cuts.allSatisfy(\.approved))
            Button("Local task drafts…") { model.isShowingBriefs = true }.buttonStyle(DeskButton())
            Button("Show project in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.document]) }
                .buttonStyle(.borderless)
        }.padding(14)
    }
}

private struct EpisodeOutlineView: View {
    let outline: StudioOutline
    @EnvironmentObject private var model: StudioModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Episode outline").font(.title2.weight(.semibold))
            Text("Drafted from your title, notes and transcript. Select a time to check the recording.")
                .foregroundStyle(StudioStyle.dim)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Title options").font(.headline)
                    ForEach(outline.titles, id: \.self) { text in
                        Text(text).textSelection(.enabled)
                    }
                    StudioLine()
                    Text("Suggested social copy").font(.headline)
                    Text(outline.social).lineSpacing(4).textSelection(.enabled)
                    if let source = outline.quoteSource {
                        sourceLink(source, title: "Check transcript quote")
                    }
                    StudioLine()
                    Text("Chapters").font(.headline)
                    ForEach(outline.chapters.indices, id: \.self) { i in
                        let chapter = outline.chapters[i]
                        VStack(alignment: .leading, spacing: 5) {
                            Text(chapter.title).textSelection(.enabled)
                            sourceLink(chapter.source, title: "Edit \(StudioTime.code(chapter.frame))")
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Text("Edit the episode title, notes or poster to update the draft.")
                    .font(.caption).foregroundStyle(StudioStyle.dim)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 540, height: 540)
    }

    private func sourceLink(_ frame: Int, title: String) -> some View {
        Button {
            dismiss()
            model.inspectSource(frame)
        } label: {
            Text("\(title) · Source \(StudioTime.code(frame))").font(StudioStyle.time)
        }.buttonStyle(.plain).foregroundStyle(StudioStyle.accent)
    }
}

private struct SourceTrim: View {
    let clip: StudioClip
    let index: Int
    @State private var start: String
    @State private var end: String
    @EnvironmentObject private var model: StudioModel

    init(clip: StudioClip, index: Int) {
        self.clip = clip
        self.index = index
        _start = State(initialValue: StudioTime.seconds(clip.range.start))
        _end = State(initialValue: StudioTime.seconds(clip.range.end))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Source range · \(index + 1)").fontWeight(.semibold)
            Text(clip.range.label).font(StudioStyle.time)
            HStack {
                VStack(alignment: .leading) {
                    Text("In · seconds").font(.caption).foregroundStyle(StudioStyle.dim)
                    TextField("In", text: $start).onSubmit(commit)
                }
                VStack(alignment: .leading) {
                    Text("Out · exclusive").font(.caption).foregroundStyle(StudioStyle.dim)
                    TextField("Out", text: $end).onSubmit(commit)
                }
                Button("Trim", action: commit).buttonStyle(DeskButton()).padding(.top, 15)
            }.textFieldStyle(.roundedBorder)
        }
    }

    private func commit() {
        guard let a = Double(start), let b = Double(end),
              let first = try? StudioTime.frame(a), let last = try? StudioTime.frame(b) else {
            model.issue = "Enter valid source times in seconds."
            return
        }
        model.trim(index: index, range: StudioRange(first, last), fromStart: first != clip.range.start)
    }
}

private struct CutName: View {
    let cut: StudioCut
    @State private var text = ""
    @EnvironmentObject private var model: StudioModel
    var body: some View {
        HStack {
            TextField("Timeline name", text: $text).textFieldStyle(.roundedBorder).onSubmit(rename)
            Button("Rename", action: rename).disabled(text.isEmpty || text == cut.edit.name)
        }.onAppear { text = cut.edit.name }
    }
    private func rename() { model.change { $0.name = text } }
}

private struct PosterControl: View {
    let cut: StudioCut
    @ObservedObject var deck: StudioDeck
    @EnvironmentObject private var model: StudioModel
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Thumbnail · \(StudioTime.code(cut.edit.posterFrame))").font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
            Button("Use current frame") {
                let source = deck.sourceFrame(cut.edit.timeline)
                model.change { $0.poster = source }
            }.buttonStyle(DeskButton()).disabled(deck.timelineFrame(cut.edit.timeline) == nil)
        }
    }
}

private struct SourceNotes: View {
    let project: StudioProject
    let cut: StudioCut
    @ObservedObject var deck: StudioDeck
    @EnvironmentObject private var model: StudioModel
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Source notes").fontWeight(.semibold)
            Text("At \(StudioTime.code(deck.sourceFrame(cut.edit.timeline)))")
                .font(StudioStyle.time).foregroundStyle(StudioStyle.accent)
            TextField("What happens here?", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(2...5)
            Button("Add note") {
                model.addNote(note)
                if model.issue == nil { note = "" }
            }.buttonStyle(DeskButton()).disabled(note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Text("Included notes become chapter suggestions. Changing notes clears all reviews.")
                .font(.caption).foregroundStyle(StudioStyle.dim).fixedSize(horizontal: false, vertical: true)
            StudioLine()
            ForEach(project.notes) { item in
                HStack(alignment: .top) {
                    Button { model.inspectSource(item.sourceFrame) } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(StudioTime.code(item.sourceFrame)).font(StudioStyle.time).foregroundStyle(StudioStyle.accent)
                            Text(item.text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }.buttonStyle(.plain)
                    Spacer()
                    Button { model.removeNote(item.id) } label: { Image(systemName: "trash") }
                        .buttonStyle(.plain).foregroundStyle(StudioStyle.dim).help("Remove note")
                }
            }
        }
    }
}

private struct ReviewGate: View {
    let cut: StudioCut
    @ObservedObject var deck: StudioDeck
    @EnvironmentObject private var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if cut.approved {
                Label("Approved file", systemImage: "checkmark.circle.fill").foregroundStyle(StudioStyle.accent)
                Button("Export approved cut…") { model.export(all: false) }.buttonStyle(DeskButton(primary: true))
            } else if let review = cut.review {
                if deck.mode == .review && deck.still == nil {
                    Text("Check screen, voice, timing and captions.").font(.caption).foregroundStyle(StudioStyle.dim)
                    Button("Approve reviewed MP4", action: model.approve)
                        .buttonStyle(DeskButton(primary: true))
                        .disabled(deck.played != review.id || deck.issue != nil)
                } else {
                    Button("Watch rendered cut", action: model.showReview).buttonStyle(DeskButton(primary: true))
                }
            } else {
                Text("Assembly uses source framing. Render the final layout to review it.")
                    .font(.caption).foregroundStyle(StudioStyle.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(13).background(StudioStyle.bar)
    }
}

struct EpisodeDetails: View {
    @EnvironmentObject private var model: StudioModel
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var link: String
    @State private var maker: String
    @State private var confirmed = false
    @State private var message: String?

    init(project: StudioProject) {
        _title = State(initialValue: project.title)
        _link = State(initialValue: project.confirmedURL ?? "")
        _maker = State(initialValue: project.confirmedMaker ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Episode details").font(.title2.weight(.semibold))
            TextField("Title", text: $title)
            TextField("Exact HTTPS link · optional", text: $link)
            TextField("Maker credit · optional", text: $maker)
            if !link.isEmpty || !maker.isEmpty {
                Toggle("I checked the supplied link and credit", isOn: $confirmed)
            }
            Text("Details stay local. Changes clear reviews for all cuts.").foregroundStyle(StudioStyle.dim)
            if let message { Text(message).foregroundStyle(StudioStyle.amber) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        try model.details(title, url: link, maker: maker)
                        dismiss()
                    } catch { message = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(title.isEmpty || ((!link.isEmpty || !maker.isEmpty) && !confirmed))
            }
        }
        .onChange(of: link) { _, _ in confirmed = false }
        .onChange(of: maker) { _, _ in confirmed = false }
        .textFieldStyle(.roundedBorder).padding(24).frame(width: 440)
    }
}

struct StudioBriefs: View {
    let project: StudioProject
    let index: Int
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Local task drafts").font(.title2.weight(.semibold))
            Text("These drafts stay here. Nothing is sent to an agent.").foregroundStyle(StudioStyle.dim)
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    ForEach(project.briefs(for: index)) { brief in
                        Text(brief.role).font(.headline)
                        Text(brief.text).textSelection(.enabled).lineSpacing(3)
                        StudioLine()
                    }
                }
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.defaultAction) }
        }
        .padding(24).frame(width: 510, height: 440)
    }
}
