import AppKit
import Clip4XCore
import SwiftUI

enum StudioStyle {
    static let desk = Color(white: 0.075)
    static let surface = Color(red: 0.107, green: 0.114, blue: 0.13)
    static let bar = Color(red: 0.126, green: 0.134, blue: 0.15)
    static let line = Color.white.opacity(0.085)
    static let dim = Color(red: 0.68, green: 0.71, blue: 0.75)
    static let accent = Color(red: 0.54, green: 0.88, blue: 0.79)
    static let amber = Color(red: 1.0, green: 0.78, blue: 0.43)
    static let chosen = Color(red: 0.133, green: 0.216, blue: 0.21)
    static let time = Font.system(size: 11, weight: .medium, design: .monospaced)
}

struct DeskButton: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 10).frame(minHeight: 28)
            .foregroundStyle(primary ? StudioStyle.desk : Color.primary)
            .background(primary ? StudioStyle.accent : Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(StudioStyle.line))
            .opacity(!enabled ? 0.38 : (configuration.isPressed ? 0.66 : 1))
    }
}

struct StudioStill: View {
    let url: URL
    var fit = false
    @MainActor private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 210
        return cache
    }()

    @MainActor private var image: NSImage? {
        if let cached = Self.cache.object(forKey: url as NSURL) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        Self.cache.setObject(image, forKey: url as NSURL)
        return image
    }

    var body: some View {
        GeometryReader { proxy in
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
                    .frame(width: proxy.size.width, height: proxy.size.height).clipped()
            } else {
                Color.black.overlay(Image(systemName: "film").foregroundStyle(StudioStyle.dim))
            }
        }
        .background(StudioStyle.desk)
        .accessibilityHidden(true)
    }
}

struct StudioLine: View {
    var vertical = false
    var body: some View {
        if vertical { StudioStyle.line.frame(width: 1) } else { StudioStyle.line.frame(height: 1) }
    }
}

struct StudioView: View {
    @StateObject private var model = StudioModel()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            header
            StudioLine()
            if let project = model.project, let store = model.store, let cut = model.cut {
                HStack(spacing: 0) {
                    StudioBrowser(project: project, store: store).frame(width: 256)
                    StudioLine(vertical: true)
                    StudioViewer(project: project, cut: cut, deck: model.deck)
                        .id(project.id)
                    StudioLine(vertical: true)
                    StudioInspector(project: project, cut: cut, store: store).frame(width: 292)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                StudioLine()
                StudioTimelineView(project: project, cut: cut, store: store, deck: model.deck)
                    .frame(height: 216)
            } else {
                start
            }
            StudioLine()
            HStack(spacing: 9) {
                if model.busy { ProgressView().controlSize(.small).scaleEffect(0.8) }
                else { Image(systemName: "internaldrive").foregroundStyle(StudioStyle.accent) }
                Text(model.status).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("Local only").foregroundStyle(StudioStyle.dim)
                if model.project != nil {
                    Text("•").foregroundStyle(StudioStyle.dim)
                    Text("30 fps edit").font(StudioStyle.time)
                }
            }
            .font(.system(size: 11)).padding(.horizontal, 15).frame(height: 28).background(StudioStyle.bar)
        }
        .environmentObject(model)
        .font(.system(size: 13))
        .background(StudioStyle.desk.ignoresSafeArea())
        .tint(StudioStyle.accent)
        .disabled(model.busy)
        .onAppear { model.deck.startObserving() }
        .onDisappear { model.deck.close() }
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            if url.hasDirectoryPath { model.open(url) } else { model.create(url) }
            return true
        }
        .alert("Clip4X Studio", isPresented: Binding(get: { model.issue != nil }, set: { if !$0 { model.issue = nil } })) {
            Button("OK") { model.issue = nil }
        } message: {
            Text(model.issue ?? "")
        }
        .sheet(isPresented: $model.isEditingDetails) {
            if let project = model.project { EpisodeDetails(project: project).environmentObject(model) }
        }
        .sheet(isPresented: $model.isShowingBriefs) {
            if let project = model.project { StudioBriefs(project: project, index: model.cutIndex) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                StudioMark().fill(StudioStyle.accent).frame(width: 23, height: 21)
                Text("Clip4X").font(.system(size: 16, weight: .semibold))
            }
            StudioLine(vertical: true).frame(height: 21)
            Button(action: model.importRecording) { Label("Import", systemImage: "square.and.arrow.down") }
                .buttonStyle(DeskButton()).keyboardShortcut("i", modifiers: .command)
            Menu {
                Button("Open project folder…", action: model.openFolder).keyboardShortcut("o", modifiers: .command)
                ForEach(model.recent) { item in Button(item.title) { model.open(item.root) } }
                Divider()
                Button("Quick Clips…") { openWindow(id: "quick-clips") }
            } label: { Label("Projects", systemImage: "folder") }
                .fixedSize()
            Spacer(minLength: 6)
            if let project = model.project, let cut = model.cut {
                Button { model.isEditingDetails = true } label: {
                    HStack(spacing: 7) {
                        Text(project.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "pencil").foregroundStyle(StudioStyle.dim)
                    }
                }.buttonStyle(.plain).help("Episode title and verified credits")
                Spacer(minLength: 6)
                Button(action: cut.review == nil ? model.render : model.showReview) {
                    Label(cut.review == nil ? "Render review" : "Watch review", systemImage: "play.rectangle")
                }
                    .buttonStyle(DeskButton(primary: cut.review == nil))
                    .keyboardShortcut("r", modifiers: .command)
                    .contextMenu {
                        if cut.review != nil {
                            Button("Render again and clear approval", action: model.render)
                        }
                    }
                Menu {
                    Button("Export this cut…") { model.export(all: false) }.disabled(!cut.approved)
                    Button("Package all cuts…") { model.export(all: true) }.disabled(!project.cuts.allSatisfy(\.approved))
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(!cut.approved)
                    .fixedSize()
            } else {
                Button("Quick Clips…") { openWindow(id: "quick-clips") }.buttonStyle(DeskButton())
            }
        }
        .padding(.leading, 82).padding(.trailing, 16).frame(height: 52).background(StudioStyle.bar)
    }

    private var start: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Episodes").font(.headline)
                Button(action: model.openFolder) { Label("Open project…", systemImage: "folder") }
                    .buttonStyle(DeskButton())
                RecentList().environmentObject(model)
            }
            .padding(20).frame(width: 274, height: nil, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading).background(StudioStyle.surface)
            StudioLine(vertical: true)
            VStack(spacing: 17) {
                StudioMark().fill(StudioStyle.accent).frame(width: 51, height: 46)
                Text("Start an episode").font(.system(size: 25, weight: .semibold))
                Text("Drop a local recording to find screen changes.\nAdd a transcript or pin the demo to refine the selects.")
                    .multilineTextAlignment(.center).foregroundStyle(StudioStyle.dim).lineSpacing(4)
                Button(action: model.importRecording) { Label("Choose recording…", systemImage: "film") }
                    .buttonStyle(DeskButton(primary: true))
                Text("Projects save in Movies / Clip4X Studio").font(.caption).foregroundStyle(StudioStyle.dim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct StudioMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        func piece(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ y: CGFloat) {
            path.move(to: CGPoint(x: rect.width * a, y: rect.height * y))
            path.addLine(to: CGPoint(x: rect.width * b, y: rect.height * y))
            path.addLine(to: CGPoint(x: rect.width * c, y: rect.height * (y + 0.42)))
            path.addLine(to: CGPoint(x: rect.width * d, y: rect.height * (y + 0.42)))
            path.closeSubpath()
        }
        piece(0, 0.65, 0.39, 0, 0)
        piece(0.79, 1, 1, 0.53, 0)
        piece(0, 0.32, 0.06, 0, 0.58)
        piece(0.46, 1, 1, 0.20, 0.58)
        return path
    }
}
