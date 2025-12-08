import SwiftUI

@main
struct SteadyFinderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var windowManager = FinderWindowManager.shared

    var body: some Scene {
        Window("SteadyFinder", id: "main") {
            ContentView()
                .environmentObject(windowManager)
        }
        .windowStyle(.titleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .defaultSize(width: 760, height: 620)
        .commands {
            CommandGroup(replacing: .appInfo) { }
            CommandGroup(replacing: .newItem) { }
        }
    }
}
