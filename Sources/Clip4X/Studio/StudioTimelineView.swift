import Clip4XCore
import SwiftUI

struct StudioTimelineView: View {
    let project: StudioProject
    let cut: StudioCut
    let store: StudioStore
    @ObservedObject var deck: StudioDeck
    @EnvironmentObject private var model: StudioModel
    @State private var zoom = 1.0

    private var timeline: StudioTimeline { cut.edit.timeline }
    private var playhead: Int? { deck.timelineFrame(timeline) }

    var body: some View {
        VStack(spacing: 0) {
            tools
            StudioLine()
            GeometryReader { proxy in
                let width = max(1, proxy.size.width - 36) * zoom
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: true) {
                        ZStack(alignment: .topLeading) {
                            // Scroll by viewport pages even when an entire zoomed
                            // recording is a single clip.
                            HStack(spacing: 0) {
                                ForEach(0..<Int(ceil(zoom)), id: \.self) { page in
                                    Color.clear.frame(width: min(width / zoom, width - CGFloat(page) * width / zoom), height: 1)
                                        .id("viewport-\(page)")
                                }
                            }.allowsHitTesting(false).accessibilityHidden(true)
                            StudioRuler(frames: timeline.count)
                                .frame(width: width, height: 32)
                                .contentShape(Rectangle())
                                .gesture(scrub(width))
                            HStack(spacing: 0) {
                                ForEach(Array(timeline.clips.enumerated()), id: \.element.id) { i, clip in
                                    let w = width * CGFloat(clip.range.count) / CGFloat(timeline.count)
                                    TimelineSegment(clip: clip, width: w, analysis: project.analysis, root: store.root,
                                                    selected: model.clipIndex == i)
                                        .frame(width: w, height: 102)
                                        .contentShape(Rectangle())
                                        .gesture(scrub(width))
                                        .id(clip.id)
                                        .accessibilityLabel("\(clip.label), \(clip.range.label)")
                                        .accessibilityAddTraits(.isButton)
                                        .accessibilityAction { model.seekClip(i) }
                                }
                            }.offset(y: 36)
                            ForEach(Array(timeline.clips.enumerated()), id: \.element.id) { i, clip in
                                let x = width * CGFloat(timeline.offset(of: i)) / CGFloat(timeline.count)
                                let w = width * CGFloat(clip.range.count) / CGFloat(timeline.count)
                                if w >= 29 && i == model.clipIndex {
                                    StudioHandle(clip: clip, index: i, fromStart: true, sourceLength: project.source.length,
                                                 framesPerPoint: CGFloat(timeline.count) / width)
                                        .offset(x: x, y: 36)
                                    StudioHandle(clip: clip, index: i, fromStart: false, sourceLength: project.source.length,
                                                 framesPerPoint: CGFloat(timeline.count) / width)
                                        .offset(x: x + w - 11, y: 36)
                                }
                            }
                            ForEach(project.notes) { note in
                                ForEach(timeline.offsets(forSource: note.sourceFrame), id: \.self) { frame in
                                    Button { model.seekEdit(frame) } label: {
                                        Image(systemName: "bookmark.fill").font(.system(size: 11))
                                            .foregroundStyle(StudioStyle.accent)
                                    }
                                    .buttonStyle(.plain).help(note.text)
                                    .offset(x: width * CGFloat(frame) / CGFloat(timeline.count) - 4, y: 21)
                                }
                            }
                            if let playhead {
                                needle.offset(x: width * CGFloat(playhead) / CGFloat(timeline.count) - 5, y: 21)
                                    .allowsHitTesting(false)
                            }
                        }
                        .frame(width: width, height: 153, alignment: .topLeading)
                        .coordinateSpace(name: "studio-lane")
                        .padding(.horizontal, 18)
                    }
                    .onChange(of: model.clipIndex) { _, i in
                        if zoom > 1, !deck.isPlaying, timeline.clips.indices.contains(i) {
                            reader.scrollTo(timeline.clips[i].id)
                        }
                    }
                    .onChange(of: playhead) { prior, next in
                        guard let next else { return }
                        model.followPlayhead(next)
                        guard zoom > 1, deck.isPlaying else { return }
                        let page = Int(Double(next) * zoom / Double(timeline.count))
                        if prior.map({ Int(Double($0) * zoom / Double(timeline.count)) }) != page {
                            reader.scrollTo("viewport-\(page)", anchor: .leading)
                        }
                    }
                    .onChange(of: zoom) { _, value in
                        if let playhead {
                            let page = Int(Double(playhead) * value / Double(timeline.count))
                            reader.scrollTo("viewport-\(page)", anchor: .leading)
                        }
                    }
                }
            }
        }
        .background(Color(white: 0.092))
    }

    private var needle: some View {
        VStack(spacing: -1) {
            Image(systemName: "arrowtriangle.down.fill").font(.system(size: 10))
            Rectangle().frame(width: 1.5, height: 119)
        }.frame(width: 10).foregroundStyle(StudioStyle.amber)
    }

    private func scrub(_ width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("studio-lane")).onChanged { value in
            let frame = Int((value.location.x / width * CGFloat(timeline.count)).rounded())
            model.seekEdit(frame)
        }
    }

    private var tools: some View {
        HStack(spacing: 11) {
            Text("Timeline").fontWeight(.semibold)
            Text("\(timeline.clips.count) \(timeline.clips.count == 1 ? "clip" : "clips")").foregroundStyle(StudioStyle.dim)
            StudioLine(vertical: true).frame(height: 15)
            action("arrow.uturn.backward", "Undo edit") { model.undo() }
                .keyboardShortcut("z", modifiers: .command).disabled(!model.history.canUndo)
            action("arrow.uturn.forward", "Redo edit") { model.undo(redo: true) }
                .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(!model.history.canRedo)
            StudioLine(vertical: true).frame(height: 15)
            action("scissors", "Split at playhead · ⌘B", model.split)
                .keyboardShortcut("b", modifiers: .command).disabled(!canSplit)
            action("arrow.left.to.line", "Move earlier") { model.move(-1) }
                .keyboardShortcut(.leftArrow, modifiers: .option).disabled(model.clipIndex == 0)
            action("arrow.right.to.line", "Move later") { model.move(1) }
                .keyboardShortcut(.rightArrow, modifiers: .option).disabled(model.clipIndex + 1 >= timeline.clips.count)
            action("trash", "Remove clip and close gap") {
                model.apply(.remove(index: model.clipIndex), at: timeline.offset(of: model.clipIndex))
            }.disabled(timeline.clips.count == 1)
            Spacer(minLength: 5)
            if let head = playhead {
                Text("Edit \(StudioTime.code(head))").font(StudioStyle.time).foregroundStyle(StudioStyle.amber)
            } else {
                Text("Outside edit").foregroundStyle(StudioStyle.dim)
            }
            Text("Duration \(StudioTime.code(timeline.count))").font(StudioStyle.time)
            Spacer(minLength: 5)
            Text(cut.edit.settings.canvas.label).foregroundStyle(StudioStyle.dim)
            StudioLine(vertical: true).frame(height: 15)
            Image(systemName: "magnifyingglass").foregroundStyle(StudioStyle.dim)
            Slider(value: $zoom, in: 1...12).controlSize(.small).frame(width: 100).accessibilityLabel("Timeline zoom")
            Button("Fit") { zoom = 1 }.buttonStyle(.plain).disabled(zoom == 1)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 18).frame(height: 42)
    }

    private var canSplit: Bool {
        guard let frame = playhead, let pos = timeline.position(at: frame) else { return false }
        let r = timeline.clips[pos.index].range
        return pos.source - r.start >= StudioTime.minFrames && r.end - pos.source >= StudioTime.minFrames
    }

    private func action(_ icon: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).frame(width: 22, height: 26).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

private struct StudioRuler: View {
    let frames: Int

    var body: some View {
        Canvas { context, size in
            let unit = size.width / CGFloat(frames)
            let choices = [1, 3, 6, 15, 30, 60, 150, 300, 450, 900, 1800, 3600, 9000, 18000, 36000, 108000, 216000]
            let step = choices.first { CGFloat($0) * unit >= 85 } ?? 216000
            var ticks = Path()
            for f in stride(from: 0, to: frames, by: step) {
                let x = CGFloat(f) * unit
                if x < size.width - 70 {
                    let value = step < 30 ? StudioTime.code(f) : StudioTime.clock(f)
                    let text = Text(value).font(.system(size: 10, design: .monospaced)).foregroundColor(StudioStyle.dim)
                    context.draw(text, at: CGPoint(x: x, y: 7), anchor: .topLeading)
                }
                for j in 0..<5 {
                    let start = x + CGFloat(j * step) * unit / 5
                    ticks.move(to: CGPoint(x: start, y: j == 0 ? 22 : 26))
                    ticks.addLine(to: CGPoint(x: start, y: 30))
                }
            }
            context.stroke(ticks, with: .color(StudioStyle.dim.opacity(0.45)), lineWidth: 1)
        }
    }
}

private struct TimelineSegment: View {
    let clip: StudioClip
    let width: CGFloat
    let analysis: StudioAnalysis
    let root: URL
    let selected: Bool

    var body: some View {
        let count = min(180, max(1, Int(ceil(width / 104))))
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    let frame = clip.range.start + clip.range.count * i / count
                    StudioStill(url: analysis.still(in: root, sourceFrame: frame))
                        .frame(width: width / CGFloat(count), height: 60)
                }
            }
            .frame(height: 60)
            .overlay(alignment: .topLeading) {
                if width > 76 {
                    Text(clip.label).font(.system(size: 11, weight: .medium))
                        .lineLimit(1).padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 3))
                        .padding(.horizontal, 14).padding(.top, 5)
                }
            }
            Envelope(clip: clip, peaks: analysis.peaks).frame(height: 42)
        }
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5)
            .strokeBorder(selected ? StudioStyle.accent : Color(white: 0.4), lineWidth: selected ? 2 : 1))
    }
}

private struct Envelope: View {
    let clip: StudioClip
    let peaks: [UInt8]
    @EnvironmentObject private var model: StudioModel

    var body: some View {
        let length = max(1, model.project?.source.length ?? 1)
        Canvas { context, size in
            guard !peaks.isEmpty else { return }
            var wave = Path()
            let center = size.height / 2
            let step = max(1, Int(size.width / 3))
            for i in 0..<step {
                let source = clip.range.start + clip.range.count * i / step
                let sourceEnd = clip.range.start + clip.range.count * (i + 1) / step
                let a = min(peaks.count - 1, source * peaks.count / length)
                let b = min(peaks.count, max(a + 1, sourceEnd * peaks.count / length))
                let amount = CGFloat(peaks[a..<b].max() ?? 0) / 255
                let h = max(1, sqrt(amount) * (center - 2))
                let x = CGFloat(i) * size.width / CGFloat(step)
                wave.move(to: CGPoint(x: x, y: center - h))
                wave.addLine(to: CGPoint(x: x, y: center + h))
            }
            context.stroke(wave, with: .color(StudioStyle.accent.opacity(0.84)), lineWidth: 1.7)
        }
        .background(Color(red: 0.08, green: 0.22, blue: 0.225))
    }
}

private struct StudioHandle: View {
    let clip: StudioClip
    let index: Int
    let fromStart: Bool
    let sourceLength: Int
    let framesPerPoint: CGFloat
    @EnvironmentObject private var model: StudioModel
    @GestureState private var movement: CGFloat = 0

    private func proposed(_ delta: CGFloat) -> StudioRange {
        let change = Int((delta * framesPerPoint).rounded())
        let base = clip.range
        if fromStart {
            return StudioRange(max(0, min(base.start + change, base.end - StudioTime.minFrames)), base.end)
        } else {
            return StudioRange(base.start, max(base.start + StudioTime.minFrames, min(sourceLength, base.end + change)))
        }
    }

    var body: some View {
        let range = proposed(movement)
        let time = fromStart ? range.start : range.end
        let delta = time - (fromStart ? clip.range.start : clip.range.end)
        RoundedRectangle(cornerRadius: 3).fill(StudioStyle.accent)
            .frame(width: 11, height: 102)
            .overlay(RoundedRectangle(cornerRadius: 1).fill(StudioStyle.desk).frame(width: 2, height: 21))
            .overlay {
                if movement != 0 {
                    Text(StudioTime.code(time)).font(StudioStyle.time).fixedSize().padding(5)
                        .background(StudioStyle.desk).offset(x: fromStart ? 54 : -54)
                }
            }
            .offset(x: CGFloat(delta) / framesPerPoint)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("studio-lane"))
                .updating($movement) { value, state, _ in state = value.translation.width }
                .onEnded { value in
                    model.trim(index: index, range: proposed(value.translation.width), fromStart: fromStart)
                })
            .help(fromStart ? "Trim source in" : "Trim source out")
            .accessibilityLabel(fromStart ? "Source in" : "Source out")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 1 : -1
                model.trim(index: index, range: proposed(step / framesPerPoint), fromStart: fromStart)
            }
    }
}
