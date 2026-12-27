import Clip4XCore
import Foundation

/// The terminal and window use the same project, edit and review operations.
enum StudioCommand {
    static let help = """
    clip4x studio — local recording and review workspace

      create PROJECT VIDEO [--title TEXT] [--demo X,Y,W,H] [--face X,Y,W,H]
                           [--transcript JSON | --model /path/to/trusted.pt] [--no-ocr]
      rescan PROJECT [--demo X,Y,W,H|none] [--face X,Y,W,H|none] [--ocr on|off]
                     [--transcript JSON|none | --model /path/to/trusted.pt]
      show PROJECT [--json]
      edit PROJECT [--cut N] OPTION VALUE ...
      outline PROJECT [--cut N]       Inspect titles, copy and chapters as JSON
      preview PROJECT [--cut N] --at TIMELINE_SECONDS --out NEW.png
      review PROJECT [--cut N]
      approve PROJECT [--cut N] --review ID
      package PROJECT --out DIRECTORY [--cut N | --all]

    Indices start at zero. Use seconds for times. Edits run left to right.
      --select N              Use the suggested ranges in this cut
      --append N              Append a select to the current timeline
      --new-short N           Create a separate cut from a select
      --trim INDEX,IN,OUT     Source in/out, exclusive end
      --range IN,OUT          Append a source range
      --short IN,OUT          Start a new vertical edit from a source range
      --restore source        Restore the complete recording in this cut
      --move FROM,TO          Reorder clips
      --split TIME            Blade at a timeline position
      --remove INDEX          Ripple-delete a clip
      --canvas vertical|horizontal   --layout source|demo|pair
      --captions on|off       --poster SOURCE_TIME    --name TEXT
      --note SOURCE_TIME,TEXT --title TEXT
      --confirmed-url HTTPS_URL    --confirmed-maker TEXT

    PROJECT is a folder, not studio.json. Use show to inspect its selects.
    Render and watch the full review file before approving its ID. Package
    copies only approved bytes. Nothing is sent to a service.
    """

    private static func path(_ raw: String) -> URL {
        URL(fileURLWithPath: (raw as NSString).expandingTildeInPath).standardizedFileURL
    }

    private static func index(_ raw: String) throws -> Int {
        guard let n = Int(raw), n >= 0 else { throw Clip4XError.invalidMedia("Use a nonnegative index.") }
        return n
    }

    private static func frame(_ raw: String) throws -> Int {
        guard let seconds = Double(raw) else { throw Clip4XError.invalidMedia("Use seconds for time.") }
        return try StudioTime.frame(seconds)
    }

    static func run(_ arguments: [String]) async throws {
        guard let command = arguments.first, !["help", "-h", "--help"].contains(command) else { print(help); return }
        guard arguments.count >= 2 else { throw Clip4XError.invalidMedia("Pass a project folder. See clip4x studio help.") }
        let store = StudioStore(root: path(arguments[1]))
        let status: StudioStatus = { FileHandle.standardError.write(Data("\($0)\n".utf8)) }
        var args = Array(arguments.dropFirst(2))
        let video = command == "create" && !args.isEmpty ? args.removeFirst() : nil
        var options = [(String, String)]()
        var flags = Set<String>()
        while !args.isEmpty {
            let flag = args.removeFirst()
            if ["--all", "--json", "--no-ocr"].contains(flag) {
                flags.insert(flag)
            } else {
                guard flag.hasPrefix("--"), !args.isEmpty else {
                    throw Clip4XError.invalidMedia("Missing value or invalid option \(flag).")
                }
                options.append((flag, args.removeFirst()))
            }
        }
        func take(_ name: String) -> String? {
            guard let i = options.firstIndex(where: { $0.0 == name }) else { return nil }
            return options.remove(at: i).1
        }
        func done() throws {
            if let flag = options.first?.0 ?? flags.first { throw Clip4XError.invalidMedia("Unexpected option \(flag).") }
        }
        if command == "create" {
            guard let video, !video.hasPrefix("--") else { throw Clip4XError.invalidMedia("Pass a local video.") }
            let demo = try take("--demo").map(NormalizedRect.pin)
            let face = try take("--face").map(NormalizedRect.pin)
            let title = take("--title")
            let readScreenText = flags.remove("--no-ocr") == nil
            var speech = StudioSpeech.none
            if let json = take("--transcript") { speech = .json(path(json)) }
            else if let model = take("--model") { speech = .localWhisperModel(path(model)) }
            try done()
            let p = try await store.create(source: path(video), title: title, demo: demo, face: face,
                                           speech: speech, readScreenText: readScreenText, status: status)
            describe(p, store)
            return
        }
        var p = try store.load()
        if command == "rescan" {
            func pin(_ field: String?, previous: NormalizedRect?) throws -> NormalizedRect? {
                guard let field else { return previous }
                return field == "none" ? nil : try NormalizedRect.pin(field)
            }
            let demo = try pin(take("--demo"), previous: p.analysis.demo)
            let face = try pin(take("--face"), previous: p.analysis.face)
            var speech: StudioSpeech?
            if let json = take("--transcript") { speech = json == "none" ? StudioSpeech.none : .json(path(json)) }
            else if let model = take("--model") { speech = .localWhisperModel(path(model)) }
            var read: Bool?
            if let mode = take("--ocr") {
                guard ["on", "off"].contains(mode) else { throw Clip4XError.invalidMedia("Use --ocr on or off.") }
                read = mode == "on"
            }
            try done()
            let updated = try await store.rescan(p, demo: demo, face: face, speech: speech, readScreenText: read, status: status)
            describe(updated, store)
            return
        }
        if command == "show" {
            let json = flags.remove("--json") != nil
            try done()
            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                print(String(decoding: try encoder.encode(p), as: UTF8.self))
            } else { describe(p, store) }
            return
        }
        let hasCut = options.contains { $0.0 == "--cut" }
        var cut = try index(take("--cut") ?? "0")
        _ = try p.cut(cut)
        switch command {
        case "outline":
            try done()
            let outline = StudioOutline(project: p, edit: p.cuts[cut].edit)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(outline), as: UTF8.self))
        case "edit":
            guard !options.isEmpty, flags.isEmpty else { throw Clip4XError.invalidMedia("Provide an edit option and value.") }
            for (key, value) in options { try edit(key, value, project: &p, cut: &cut) }
            describe(try store.save(p), store)
        case "review":
            try done()
            describe(try await store.renderReview(p, index: cut, status: status), store)
        case "preview":
            guard let at = take("--at"), let out = take("--out"), path(out).pathExtension.lowercased() == "png" else {
                throw Clip4XError.invalidMedia("Use --at in timeline seconds and --out with a new PNG path.")
            }
            try done()
            let frame = try frame(at)
            let image = try await store.previewStill(p, index: cut, at: frame)
            try image.write(to: path(out), options: .withoutOverwriting)
            print(path(out).path)
        case "package":
            let all = flags.remove("--all") != nil
            guard let out = take("--out"), !(hasCut && all) else {
                throw Clip4XError.invalidMedia("Choose --out and either --cut or --all.")
            }
            try done()
            let url = try await store.package(p, indices: all ? Array(p.cuts.indices) : [cut], into: path(out), status: status)
            print(url.path)
        case "approve":
            guard let id = UUID(uuidString: take("--review") ?? "") else {
                throw Clip4XError.invalidMedia("Pass the ID of the file you reviewed.")
            }
            try done()
            describe(try await store.approve(p, index: cut, reviewID: id), store)
        default:
            throw Clip4XError.invalidMedia("Unknown Studio command. See clip4x studio help.")
        }
    }

    private static func edit(_ key: String, _ value: String, project p: inout StudioProject, cut: inout Int) throws {
        func fields(_ n: Int) throws -> [String] {
            let parts = value.split(separator: ",", maxSplits: n - 1, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == n else { throw Clip4XError.invalidMedia("Expected \(n) fields for \(key).") }
            return parts
        }
        switch key {
        case "--new-short", "--select", "--append":
            let i = try index(value)
            guard p.analysis.selects.indices.contains(i) else { throw Clip4XError.invalidMedia("Invalid select index.") }
            let select = p.analysis.selects[i]
            if key == "--new-short" {
                cut = try p.addShort(from: select)
            } else {
                try p.apply(key == "--select" ? .replace(select.clips) : .append(select.clips), to: cut)
                if key == "--select" { try p.change(cut) { $0.poster = select.focus } }
            }
        case "--split": try p.apply(.split(at: frame(value)), to: cut)
        case "--remove": try p.apply(.remove(index: index(value)), to: cut)
        case "--trim":
            let parts = try fields(3)
            try p.apply(.trim(index: index(parts[0]), range: StudioRange(frame(parts[1]), frame(parts[2]))), to: cut)
        case "--move":
            let parts = try fields(2)
            try p.apply(.move(from: index(parts[0]), to: index(parts[1])), to: cut)
        case "--restore":
            guard value == "source" else { throw Clip4XError.invalidMedia("Use --restore source.") }
            try p.apply(.replace([StudioClip(StudioRange(0, p.source.length), label: "Original recording")]), to: cut)
        case "--short":
            let parts = try fields(2)
            cut = try p.addShort(range: StudioRange(frame(parts[0]), frame(parts[1])))
        case "--range":
            let parts = try fields(2)
            try p.apply(.append([StudioClip(StudioRange(frame(parts[0]), frame(parts[1])), label: "Source range")]), to: cut)
        case "--name": try p.change(cut) { $0.name = value }
        case "--poster":
            let source = try frame(value)
            guard !p.cuts[cut].edit.timeline.offsets(forSource: source).isEmpty else {
                throw Clip4XError.invalidMedia("The poster must be a source frame used in this cut.")
            }
            try p.change(cut) { $0.poster = source }
        case "--canvas":
            guard let canvas = StudioCanvas(rawValue: value) else { throw Clip4XError.invalidMedia("Use vertical or horizontal.") }
            try p.change(cut) { $0.settings.canvas = canvas }
        case "--layout":
            guard let layout = StudioLayout(rawValue: value) else { throw Clip4XError.invalidMedia("Use source, demo or pair.") }
            try p.change(cut) { $0.settings.layout = layout }
        case "--captions":
            guard ["on", "off"].contains(value) else { throw Clip4XError.invalidMedia("Use on or off.") }
            try p.change(cut) { $0.settings.captions = value == "on" }
        case "--note":
            let parts = try fields(2)
            try p.addNote(StudioNote(sourceFrame: frame(parts[0]), text: parts[1]))
        case "--confirmed-url", "--confirmed-maker", "--title":
            try p.setDetails(title: key == "--title" ? value : p.title,
                             confirmedURL: key == "--confirmed-url" ? value : p.confirmedURL,
                             confirmedMaker: key == "--confirmed-maker" ? value : p.confirmedMaker)
        default: throw Clip4XError.invalidMedia("Unknown Studio edit \(key).")
        }
    }

    private static func describe(_ project: StudioProject, _ store: StudioStore) {
        print("\(project.title) · \(StudioTime.code(project.source.length)) · 30 fps edit")
        for gap in project.analysis.omittedSwitches ?? [] {
            print("Suggested silent window-switch omission  \(gap.label)  ·  --restore source to keep everything")
        }
        for (i, item) in project.analysis.selects.enumerated() {
            let stamp = item.cue.map { StudioTime.code($0.frame) } ?? "—"
            print("Select \(i)  \(stamp)  \(item.title)\(item.ambiguous ? " · compare" : "")")
            print("  " + item.evidence)
            if let quote = item.quote { print("  “\(quote)”") }
            print("  " + item.ranges.map(\.label).joined(separator: " + "))
        }
        for (i, cut) in project.cuts.enumerated() {
            print("Cut \(i)  \(cut.edit.name)  \(cut.edit.settings.canvas.label)  \(StudioTime.code(cut.edit.timeline.count))")
            for (j, clip) in cut.edit.timeline.clips.enumerated() { print("  [\(j)] \(clip.range.label)  \(clip.label)") }
            if let receipt = cut.review {
                print("  \(receipt.approved ? "Approved" : "Review") \(receipt.id)  \(receipt.video(in: store.root).path)")
            }
        }
    }
}
