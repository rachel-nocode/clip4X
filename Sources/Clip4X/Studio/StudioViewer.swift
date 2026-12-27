import AVKit
import Clip4XCore
import SwiftUI

private struct NativeViewer: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) { view.player = nil }
}

struct StudioViewer: View {
    let project: StudioProject
    let cut: StudioCut
    @ObservedObject var deck: StudioDeck
    @EnvironmentObject private var model: StudioModel
    @State private var sourceIn: Int?
    @State private var sourceOut: Int?

    private var marked: StudioRange? {
        guard let sourceIn, let sourceOut, sourceOut - sourceIn >= StudioTime.minFrames else { return nil }
        return StudioRange(sourceIn, sourceOut)
    }

    private var output: Bool { deck.still != nil || deck.mode == .review }
    private var length: Int { deck.mode == .source ? project.source.length : cut.edit.timeline.count }
    private var size: CGSize {
        let canvas = cut.edit.settings.canvas
        return CGSize(width: output ? canvas.width : project.source.width,
                      height: output ? canvas.height : project.source.height)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                if deck.still != nil {
                    Text("Framing preview").fontWeight(.medium)
                    Button("Close", action: deck.hideStill).buttonStyle(.borderless)
                } else {
                    modeButton(.source) { model.inspectSource() }
                    modeButton(.assembly, action: model.assembly)
                    modeButton(.review, action: model.showReview).disabled(cut.review == nil)
                }
                Spacer(minLength: 2)
                Text("\(Int(size.width)) × \(Int(size.height))").font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
            }
            .font(.system(size: 12)).padding(.horizontal, 12).frame(height: 38).background(StudioStyle.surface)

            GeometryReader { proxy in
                let scale = max(0.001, min((proxy.size.width - 20) / size.width, (proxy.size.height - 20) / size.height))
                ZStack {
                    if let still = deck.still {
                        Image(nsImage: still).resizable().scaledToFit()
                    } else {
                        NativeViewer(player: deck.player).allowsHitTesting(false)
                        if deck.mode == .source, let pin = model.pin {
                            RegionCanvas(kind: pin, analysis: project.analysis)
                        } else {
                            Color.clear.contentShape(Rectangle()).onTapGesture { deck.toggle() }
                        }
                        if deck.loading { ProgressView().controlSize(.small) }
                        if let error = deck.issue {
                            Text(error).multilineTextAlignment(.center).padding(18)
                                .background(StudioStyle.surface, in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                }
                .frame(width: size.width * scale, height: size.height * scale)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
            }
            .background(Color(white: 0.045))
            .overlay(alignment: .top) {
                if let pin = model.pin {
                    Text("Drag around the \(pin.rawValue) · release to rescan").font(.caption)
                        .padding(7).background(StudioStyle.desk, in: RoundedRectangle(cornerRadius: 4))
                        .padding(10).allowsHitTesting(false)
                }
            }
            StudioLine()
            VStack(spacing: 4) {
                if deck.mode == .source && deck.still == nil && model.pin == nil { marks }
                Slider(value: Binding(get: { Double(deck.frame) }, set: { deck.seek(Int($0.rounded())) }),
                       in: 0...Double(max(1, length - 1)), step: 1)
                    .controlSize(.small).accessibilityLabel("Viewer playhead")
                HStack(spacing: 7) {
                    Text(StudioTime.code(deck.frame)).font(.system(size: 13, weight: .medium, design: .monospaced))
                    Spacer(minLength: 0)
                    transport("backward.end.fill", "Previous edit") { model.jump(-1) }
                        .keyboardShortcut("[", modifiers: [])
                    transport("chevron.left", "Back one frame") { deck.seek(deck.frame - 1) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Button(action: deck.toggle) {
                        Image(systemName: deck.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 13))
                            .frame(width: 30, height: 30).foregroundStyle(StudioStyle.desk)
                            .background(Color.white, in: Circle())
                    }.buttonStyle(.plain).keyboardShortcut(.space, modifiers: []).help("Play or pause · Space")
                    transport("chevron.right", "Forward one frame") { deck.seek(deck.frame + 1) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    transport("forward.end.fill", "Next edit") { model.jump(1) }
                        .keyboardShortcut("]", modifiers: [])
                    Spacer(minLength: 0)
                    if project.source.hasAudio {
                        transport(deck.muted ? "speaker.slash.fill" : "speaker.wave.2.fill", "Mute or unmute", deck.toggleMute)
                    }
                    Text(StudioTime.clock(length)).font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
                }
            }
            .padding(.horizontal, 15).padding(.vertical, 9)
            .disabled(deck.loading || model.pin != nil || deck.still != nil)
            .background(StudioStyle.surface)
        }
    }

    private var marks: some View {
        HStack(spacing: 8) {
            Button("In") { sourceIn = deck.frame }
                .keyboardShortcut("i", modifiers: []).help("Start at this frame · I")
            Text(sourceIn.map(StudioTime.code) ?? "––:––:––:––").font(StudioStyle.time)
            Button("Out") { sourceOut = deck.frame + 1 }
                .keyboardShortcut("o", modifiers: []).help("Include this frame and end on the next boundary · O")
            Text(sourceOut.map(StudioTime.code) ?? "––:––:––:––").font(StudioStyle.time)
            Button {
                sourceIn = nil
                sourceOut = nil
            } label: { Image(systemName: "xmark.circle") }
                .buttonStyle(.plain).help("Clear marks").disabled(sourceIn == nil && sourceOut == nil)
            Spacer(minLength: 2)
            Button("Append") {
                if let marked {
                    model.apply(.append([StudioClip(marked, label: "Marked range")]), at: cut.edit.timeline.count)
                }
            }
            .keyboardShortcut("e", modifiers: []).disabled(marked == nil).help("Append marked range · E")
            Button("New Short") {
                if let marked { model.makeShort(range: marked) }
            }.disabled(marked == nil).help("Create a vertical edit from the marked source range")
        }
        .controlSize(.small).padding(.bottom, 3)
        .foregroundStyle(sourceIn != nil && sourceOut != nil && marked == nil ? StudioStyle.amber : StudioStyle.accent)
    }

    private func modeButton(_ mode: StudioDeck.Mode, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(mode.rawValue).foregroundStyle(deck.mode == mode ? StudioStyle.accent : StudioStyle.dim)
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) {
                    if deck.mode == mode { StudioStyle.accent.frame(height: 2) }
                }
        }
        .buttonStyle(.plain)
        .help(mode == .assembly ? "Play the edit with original framing" : (mode == .review ? "Play the rendered MP4" : "Inspect original recording"))
    }

    private func transport(_ symbol: String, _ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 23, height: 27).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

/// This overlay is sized to the fitted video, excluding letterbox space.
private struct RegionCanvas: View {
    let kind: StudioModel.Pin
    let analysis: StudioAnalysis
    @EnvironmentObject private var model: StudioModel
    @State private var draft: CGRect?

    var body: some View {
        GeometryReader { proxy in
            let bounds = CGRect(origin: .zero, size: proxy.size)
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.10)
                if let demo = analysis.demo { mark(rect(demo, proxy.size), color: StudioStyle.accent) }
                if let face = analysis.face { mark(rect(face, proxy.size), color: StudioStyle.amber) }
                if let draft { mark(draft, color: kind == .demo ? StudioStyle.accent : StudioStyle.amber) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                draft = rectangle(value).intersection(bounds)
            }.onEnded { value in
                draft = nil
                let r = rectangle(value).intersection(bounds)
                guard !r.isNull, bounds.width > 0, bounds.height > 0 else { return }
                let pin = NormalizedRect(x: r.minX / bounds.width, y: r.minY / bounds.height,
                                         width: r.width / bounds.width, height: r.height / bounds.height)
                model.setPin(kind, rect: pin)
            })
        }
    }

    private func rect(_ pin: NormalizedRect, _ size: CGSize) -> CGRect {
        CGRect(x: pin.x * size.width, y: pin.y * size.height, width: pin.width * size.width, height: pin.height * size.height)
    }

    private func mark(_ r: CGRect, color: Color) -> some View {
        Rectangle().fill(color.opacity(0.1)).overlay(Rectangle().strokeBorder(color, lineWidth: 2))
            .frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
    }

    private func rectangle(_ value: DragGesture.Value) -> CGRect {
        CGRect(x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y),
               width: abs(value.translation.width), height: abs(value.translation.height))
    }
}
