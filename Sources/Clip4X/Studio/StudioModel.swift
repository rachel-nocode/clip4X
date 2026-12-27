import AppKit
import Clip4XCore
import Combine
import UniformTypeIdentifiers

struct RecentEpisode: Codable, Identifiable {
    let title: String
    let root: URL
    var id: URL { root }
}

@MainActor
final class StudioModel: ObservableObject {
    enum Pin: String { case demo = "demo", face = "face" }
    enum Inspector: String, CaseIterable { case edit = "Edit", notes = "Notes", episode = "Episode" }
    enum Browser: String, CaseIterable { case selects = "Selects", episodes = "Episodes" }

    @Published private(set) var project: StudioProject?
    @Published private(set) var store: StudioStore?
    @Published private(set) var recent: [RecentEpisode] = []
    @Published private(set) var cutIndex = 0
    @Published private(set) var clipIndex = 0
    @Published private(set) var selectIndex = 0
    @Published private(set) var history = StudioHistory()
    @Published private(set) var busy = false
    @Published private(set) var status = "Local workspace"
    @Published var issue: String?
    @Published var browser = Browser.selects
    @Published var inspector = Inspector.edit
    @Published var pin: Pin?
    @Published var isEditingDetails = false
    @Published var isShowingBriefs = false
    let deck = StudioDeck()
    private var workID: UUID?
    private var cutHistory = [UUID: StudioHistory]()
    private var playheads = [UUID: Int]()
    private let recentKey = "Clip4X.studio.recent.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: recentKey),
           let entries = try? JSONDecoder().decode([RecentEpisode].self, from: data) {
            recent = entries.filter { $0.root.isFileURL }
        }
    }

    var cut: StudioCut? {
        guard let project, project.cuts.indices.contains(cutIndex) else { return nil }
        return project.cuts[cutIndex]
    }

    var select: StudioSelect? {
        guard let list = project?.analysis.selects, list.indices.contains(selectIndex) else { return nil }
        return list[selectIndex]
    }

    var clip: StudioClip? {
        guard let items = cut?.edit.timeline.clips, items.indices.contains(clipIndex) else { return nil }
        return items[clipIndex]
    }

    private func remember() {
        guard let project, let store else { return }
        recent.removeAll { $0.root == store.root }
        recent.insert(RecentEpisode(title: project.title, root: store.root), at: 0)
        recent = Array(recent.prefix(24))
        persistRecents()
    }

    func forget(_ episode: RecentEpisode) {
        recent.removeAll { $0.id == episode.id }
        persistRecents()
    }

    private func persistRecents() {
        if let data = try? JSONEncoder().encode(recent) { UserDefaults.standard.set(data, forKey: recentKey) }
    }

    private func run(_ label: String, action: @escaping @MainActor (StudioStatus) async throws -> Void) {
        guard !busy else { return }
        busy = true
        deck.pause()
        pin = nil
        status = label
        let id = UUID()
        workID = id
        let progress: StudioStatus = { [weak self] text in
            Task { @MainActor [weak self] in
                if self?.workID == id { self?.status = text }
            }
        }
        Task {
            defer { busy = false; workID = nil }
            do { try await action(progress) }
            catch {
                status = "Action stopped"
                issue = error.localizedDescription
            }
        }
    }

    func importRecording() {
        let panel = NSOpenPanel()
        panel.title = "Choose a recording you own"
        panel.allowedContentTypes = [.movie, .video, .mpeg4Movie, .quickTimeMovie]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        create(url)
    }

    func create(_ url: URL) {
        guard url.isFileURL else { issue = "Choose a local recording."; return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let name = String(ClipFileName.safe(url.deletingPathExtension().lastPathComponent).prefix(50))
        let root = home.appendingPathComponent("Movies/Clip4X Studio")
            .appendingPathComponent("\(name) - \(UUID().uuidString.prefix(8))")
        let store = StudioStore(root: root)
        run("Creating episode") { progress in
            let project = try await store.create(source: url, status: progress)
            self.install(project, store: store)
        }
    }

    func openFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose the folder containing studio.json"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let root = panel.url { open(root) }
    }

    func open(_ url: URL) {
        let store = StudioStore(root: url)
        run("Checking recording and reviews") { _ in
            let p = try await store.reopen()
            self.install(p, store: store)
        }
    }

    private func install(_ project: StudioProject, store: StudioStore) {
        cutHistory.removeAll()
        playheads.removeAll()
        self.project = project
        self.store = store
        inspector = .edit
        browser = .selects
        selectIndex = 0
        chooseCut(0, rememberCurrent: false)
        remember()
        status = "Saved locally"
    }

    func chooseCut(_ index: Int, rememberCurrent: Bool = true) {
        guard let project, project.cuts.indices.contains(index), let store else { return }
        if rememberCurrent, let active = cut {
            cutHistory[active.id] = history
            if let frame = deck.timelineFrame(active.edit.timeline) {
                playheads[active.id] = frame
            }
        }
        pin = nil
        cutIndex = index
        let item = project.cuts[index]
        let frame = min(playheads[item.id] ?? 0, item.edit.timeline.count - 1)
        clipIndex = item.edit.timeline.position(at: frame)?.index ?? 0
        history = cutHistory[item.id] ?? StudioHistory()
        if let review = item.review {
            deck.review(review, root: store.root, at: frame)
        } else {
            deck.assembly(item.edit.timeline, source: project.source, at: frame)
        }
    }

    func followPlayhead(_ frame: Int) {
        guard deck.mode != .source, let pos = cut?.edit.timeline.position(at: frame), clipIndex != pos.index else { return }
        clipIndex = pos.index
    }

    func chooseSelect(_ index: Int) {
        guard let project, project.analysis.selects.indices.contains(index) else { return }
        selectIndex = index
        inspector = .edit
        inspectSource(project.analysis.selects[index].focus)
    }

    func inspectSource(_ frame: Int? = nil) {
        guard let project, let timeline = cut?.edit.timeline else { return }
        let position = frame ?? deck.sourceFrame(timeline)
        if deck.mode == .source { deck.seek(position) }
        else { deck.source(project.source, at: position) }
    }

    func assembly() {
        guard let project, let timeline = cut?.edit.timeline else { return }
        pin = nil
        let at = deck.timelineFrame(timeline) ?? timeline.offset(of: clipIndex)
        deck.assembly(timeline, source: project.source, at: at)
    }

    func showReview() {
        guard let store, let review = cut?.review else { return }
        pin = nil
        deck.review(review, root: store.root)
    }

    func seekEdit(_ frame: Int) {
        guard !busy, let project, let t = cut?.edit.timeline else { return }
        let at = min(max(0, frame), t.count - 1)
        pin = nil
        if let pos = t.position(at: at) { clipIndex = pos.index }
        if deck.mode == .source {
            deck.assembly(t, source: project.source, at: at)
        } else {
            deck.seek(at)
        }
    }

    func seekClip(_ index: Int) {
        guard let t = cut?.edit.timeline, t.clips.indices.contains(index) else { return }
        seekEdit(t.offset(of: index))
    }

    func jump(_ direction: Int) {
        guard let t = cut?.edit.timeline else { return }
        let current = deck.timelineFrame(t) ?? 0
        let offsets = t.clips.indices.map { t.offset(of: $0) }
        let at = direction > 0 ? (offsets.first { $0 > current } ?? t.count - 1) : (offsets.last { $0 < current } ?? 0)
        seekEdit(at)
    }

    private func commit(_ next: StudioProject, at frame: Int? = nil, record: Bool = true) throws {
        guard let store, let previous = project, next != previous else { return }
        let old = previous.cuts[cutIndex]
        let saved = try store.save(next)
        let edit = saved.cuts[cutIndex].edit
        if record && old.edit != edit { history.record(old.edit) }
        let pos = min(edit.timeline.count - 1, max(0, frame ?? deck.timelineFrame(old.edit.timeline) ?? 0))
        project = saved
        pin = nil
        clipIndex = edit.timeline.position(at: pos)?.index ?? 0
        if deck.mode != .source || old.edit.timeline != edit.timeline {
            deck.assembly(edit.timeline, source: saved.source, at: pos)
        } else {
            deck.hideStill()
        }
        status = "Saved locally · review needed"
    }

    func change(at frame: Int? = nil, _ update: (inout StudioEdit) throws -> Void) {
        guard !busy, var next = project else { return }
        do {
            try next.change(cutIndex, update)
            try commit(next, at: frame)
        } catch { issue = error.localizedDescription }
    }

    func apply(_ edit: StudioTimeline.Edit, at frame: Int? = nil) {
        guard let project else { return }
        change(at: frame) { try $0.timeline.apply(edit, length: project.source.length) }
    }

    func split() {
        guard let t = cut?.edit.timeline, let frame = deck.timelineFrame(t) else { return }
        apply(.split(at: frame), at: frame)
    }

    func move(_ delta: Int) {
        guard let t = cut?.edit.timeline, let clip else { return }
        let destination = clipIndex + delta
        guard t.clips.indices.contains(destination) else { return }
        let at = delta < 0 ? t.offset(of: destination) : t.offset(of: destination + 1) - clip.range.count
        apply(.move(from: clipIndex, to: destination), at: at)
    }

    func trim(index: Int, range: StudioRange, fromStart: Bool) {
        guard let t = cut?.edit.timeline else { return }
        let frame = t.offset(of: index) + (fromStart ? 0 : max(0, range.count - 1))
        apply(.trim(index: index, range: range), at: frame)
    }

    func useSelect(append: Bool) {
        guard let select, let project, let t = cut?.edit.timeline else { return }
        change(at: append ? t.count : 0) { edit in
            try edit.timeline.apply(append ? .append(select.clips) : .replace(select.clips), length: project.source.length)
            if !append { edit.poster = select.focus }
        }
    }

    func makeShort(range: StudioRange? = nil) {
        guard !busy, var p = project, let store else { return }
        do {
            let index: Int
            if let range { index = try p.addShort(range: range) }
            else if let select { index = try p.addShort(from: select) }
            else { return }
            project = try store.save(p)
            chooseCut(index)
            status = "Short added"
        } catch { issue = error.localizedDescription }
    }

    func undo(redo: Bool = false) {
        guard !busy, let cut, var p = project else { return }
        var next = history
        let replacement = redo ? next.redo(cut.edit) : next.undo(cut.edit)
        guard let replacement else { return }
        do {
            try p.change(cutIndex) { $0 = replacement }
            try commit(p, record: false)
            history = next
        } catch { issue = error.localizedDescription }
    }

    func addNote(_ text: String) {
        guard !busy, var p = project, let t = cut?.edit.timeline else { return }
        do {
            try p.addNote(StudioNote(sourceFrame: deck.sourceFrame(t), text: text))
            try commit(p)
        } catch { issue = error.localizedDescription }
    }

    func removeNote(_ id: UUID) {
        guard !busy, var p = project else { return }
        p.removeNote(id)
        do { try commit(p) } catch { issue = error.localizedDescription }
    }

    func details(_ title: String, url: String, maker: String) throws {
        guard var p = project else { return }
        try p.setDetails(title: title, confirmedURL: url.isEmpty ? nil : url, confirmedMaker: maker.isEmpty ? nil : maker)
        try commit(p)
        remember()
    }

    func togglePin(_ kind: Pin) {
        inspectSource()
        pin = pin == kind ? nil : kind
    }

    func setPin(_ kind: Pin, rect: NormalizedRect?) {
        guard let analysis = project?.analysis else { return }
        rescan(demo: kind == .demo ? rect : analysis.demo, face: kind == .face ? rect : analysis.face)
    }

    func attachTranscript(model: Bool) {
        guard let analysis = project?.analysis else { return }
        let panel = NSOpenPanel()
        panel.title = model ? "Choose a trusted, installed Whisper model (.pt)" : "Choose a Whisper or Clip4X transcript"
        panel.allowedContentTypes = model ? [UTType(filenameExtension: "pt") ?? .data] : [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        rescan(demo: analysis.demo, face: analysis.face, speech: model ? .localWhisperModel(url) : .json(url))
    }

    func updateScreenText(_ enabled: Bool) {
        guard let a = project?.analysis else { return }
        rescan(demo: a.demo, face: a.face, readScreenText: enabled)
    }

    func detachTranscript() {
        guard let a = project?.analysis else { return }
        rescan(demo: a.demo, face: a.face, speech: StudioSpeech.none)
    }

    private func rescan(demo: NormalizedRect?, face: NormalizedRect?, speech: StudioSpeech? = nil, readScreenText: Bool? = nil) {
        guard let p = project, let store else { return }
        run("Refreshing evidence") { progress in
            let updated = try await store.rescan(p, demo: demo, face: face, speech: speech,
                                                 readScreenText: readScreenText, status: progress)
            self.project = updated
            self.cutHistory.removeAll()
            self.history = StudioHistory()
            self.selectIndex = 0
            self.browser = .selects
            self.inspectSource(updated.analysis.selects.first?.focus ?? 0)
            self.status = "Updated selects · current cuts kept"
        }
    }

    func previewStill() {
        guard let p = project, let store, let t = cut?.edit.timeline else { return }
        guard let frame = deck.timelineFrame(t) else {
            issue = "This source frame is outside the cut. Choose a frame in the timeline to preview its layout."
            return
        }
        let index = cutIndex
        run("Composing frame") { _ in
            let image = try await store.previewStill(p, index: index, at: frame)
            guard let still = NSImage(data: image) else { throw Clip4XError.exportFailed("Could not display the frame.") }
            self.deck.show(still)
            self.status = "Framing preview · render the cut to approve"
        }
    }

    func render() {
        guard let p = project, let store else { return }
        let index = cutIndex
        run("Preparing review") { progress in
            self.project = try await store.renderReview(p, index: index, status: progress)
            self.showReview()
            self.status = "Play the rendered cut before approving"
        }
    }

    func approve() {
        guard let p = project, let store, let review = cut?.review,
              deck.mode == .review, deck.still == nil, deck.issue == nil,
              deck.reviewID == review.id, deck.played == review.id else { return }
        let index = cutIndex
        run("Checking reviewed file") { _ in
            self.project = try await store.approve(p, index: index, reviewID: review.id)
            self.status = "Approved · ready for local export"
        }
    }

    func export(all: Bool) {
        guard let p = project, let store else { return }
        let panel = NSOpenPanel()
        panel.title = "Save a new episode package"
        panel.prompt = "Export here"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let directory = panel.url else { return }
        let cuts = all ? Array(p.cuts.indices) : [cutIndex]
        run("Verifying approvals") { progress in
            let folder = try await store.package(p, indices: cuts, into: directory, status: progress)
            self.status = "Exported · \(folder.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        }
    }
}
