import AppKit
import SwiftUI

@main
struct Clip4XApp: App {
    var body: some Scene {
        WindowGroup("Clip4X Studio") {
            StudioView()
                .frame(minWidth: 1120, minHeight: 720)
                .preferredColorScheme(.dark)
                .onAppear {
                    NSApp.appearance = NSAppearance(named: .darkAqua)
                    NSApplication.shared.activate(ignoringOtherApps: true)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 930)

        Window("Quick Clips", id: "quick-clips") {
            QuickClipsWindow()
                .frame(minWidth: 1040, minHeight: 720)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1160, height: 760)
    }
}

/// Keep the original UI and account machinery out of the local studio's lifecycle.
private struct QuickClipsWindow: View {
    @StateObject private var model = AppModel()
    var body: some View { ContentView().environmentObject(model) }
}
