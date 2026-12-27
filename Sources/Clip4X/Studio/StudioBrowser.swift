import AppKit
import Clip4XCore
import SwiftUI

struct StudioBrowser: View {
    let project: StudioProject
    let store: StudioStore
    @EnvironmentObject private var model: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.inspectSource() } label: {
                HStack(spacing: 10) {
                    StudioStill(url: project.analysis.still(in: store.root, sourceFrame: 0), fit: true)
                        .frame(width: 70, height: 46).clipShape(RoundedRectangle(cornerRadius: 4))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(project.source.url.lastPathComponent).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        Text(StudioTime.code(project.source.length)).font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
                        Text("\(project.source.width) × \(project.source.height)").font(.caption).foregroundStyle(StudioStyle.dim)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("View original recording")
            StudioLine()
            HStack {
                Text("Timelines").fontWeight(.semibold)
                Spacer()
                Text("\(project.cuts.count)").font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
            }.padding(.horizontal, 14).padding(.top, 11)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(project.cuts.enumerated()), id: \.element.id) { i, cut in
                        Button { model.chooseCut(i) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: cut.edit.settings.canvas == .vertical ? "rectangle.portrait" : "rectangle")
                                    .frame(width: 16).foregroundStyle(StudioStyle.accent)
                                Text(cut.edit.name).lineLimit(1)
                                Spacer(minLength: 3)
                                Text(StudioTime.clock(cut.edit.timeline.count)).font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
                                Image(systemName: cut.approved ? "checkmark.circle.fill" : (cut.review != nil ? "play.circle" : "circle"))
                                    .foregroundStyle(cut.approved ? StudioStyle.accent : StudioStyle.dim)
                            }
                            .padding(.horizontal, 8).frame(height: 29)
                            .background(model.cutIndex == i ? StudioStyle.chosen : Color.clear, in: RoundedRectangle(cornerRadius: 4))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("\(cut.edit.settings.canvas.label) · \(cut.approved ? "Approved" : (cut.review == nil ? "Draft" : "Rendered"))")
                    }
                }.padding(.horizontal, 8)
            }.frame(height: min(108, CGFloat(project.cuts.count) * 33)).padding(.vertical, 8)
            StudioLine()
            Picker("Browse", selection: $model.browser) {
                ForEach(StudioModel.Browser.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(12)
            if model.browser == .selects {
                selects
            } else {
                RecentList().padding(.horizontal, 14)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(StudioStyle.surface)
    }

    private var selects: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if project.analysis.selects.isEmpty {
                        Text("No clear changes. Open Source and press I and O to mark a range, pin the demo, or add a timed transcript.")
                            .font(.callout).lineSpacing(3).foregroundStyle(StudioStyle.dim).padding(11)
                    } else {
                        ForEach(Array(project.analysis.selects.enumerated()), id: \.element.id) { i, item in
                            selectRow(item, selected: i == model.selectIndex, index: i)
                        }
                    }
                }.padding(.horizontal, 9).padding(.bottom, 12)
            }
            if model.select != nil {
                StudioLine()
                HStack(spacing: 7) {
                    Button { model.makeShort() } label: { Label("New Short", systemImage: "plus") }
                        .buttonStyle(DeskButton(primary: true))
                    Menu("Use in cut") {
                        Button("Append to timeline") { model.useSelect(append: true) }
                        Button("Replace timeline") { model.useSelect(append: false) }
                    }.fixedSize()
                }.padding(.vertical, 12)
            }
        }
    }

    private func selectRow(_ item: StudioSelect, selected: Bool, index: Int) -> some View {
        let image = item.cue.map { project.analysis.evidence(in: store.root, at: $0.after) }
            ?? project.analysis.still(in: store.root, sourceFrame: item.focus)
        return Button { model.chooseSelect(index) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    StudioStill(url: image).frame(width: 67, height: 44).clipShape(RoundedRectangle(cornerRadius: 3))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.system(size: 12, weight: .medium)).lineLimit(2)
                        Text(StudioTime.code(item.cue?.frame ?? item.focus)).font(StudioStyle.time)
                            .foregroundStyle(selected ? StudioStyle.accent : StudioStyle.dim)
                    }
                    Spacer(minLength: 0)
                }
                if let quote = item.quote, selected {
                    Text("“\(quote)”").font(.caption).lineLimit(3).foregroundStyle(StudioStyle.dim).lineSpacing(2)
                }
                if selected {
                    ForEach(item.ranges.indices, id: \.self) { i in
                        Text(item.ranges[i].label).font(StudioStyle.time).foregroundStyle(StudioStyle.dim)
                            .lineLimit(1).minimumScaleFactor(0.85)
                    }
                    HStack {
                        Text(item.ambiguous ? "Compare manually" : "Check the result")
                            .foregroundStyle(item.ambiguous ? StudioStyle.amber : StudioStyle.accent)
                        Spacer()
                        Text("\(item.ranges.count) \(item.ranges.count == 1 ? "range" : "ranges")")
                            .foregroundStyle(StudioStyle.dim)
                    }.font(.caption)
                }
            }
            .padding(9)
            .background(selected ? StudioStyle.chosen : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? StudioStyle.accent.opacity(0.48) : StudioStyle.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item.ranges.map(\.label).joined(separator: "  +  "))
    }
}

struct RecentList: View {
    @EnvironmentObject private var model: StudioModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if model.recent.isEmpty { Text("Recent episodes appear here.").foregroundStyle(StudioStyle.dim).font(.callout) }
                ForEach(model.recent) { entry in
                    Button { model.open(entry.root) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "folder").foregroundStyle(StudioStyle.dim)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.title).lineLimit(2).multilineTextAlignment(.leading)
                                Text(entry.root.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    .font(.caption).foregroundStyle(StudioStyle.dim)
                            }
                            Spacer(minLength: 0)
                        }.padding(.vertical, 8).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.root]) }
                        Button("Remove from Recents") { model.forget(entry) }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
