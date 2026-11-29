import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var store: LibraryStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when launched via `swift run` (no bundle): become a regular foreground app.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        store?.saveNow()
        // Give the serial save queue a moment to flush.
        Thread.sleep(forTimeInterval: 0.3)
    }
}

@main
enum Entry {
    static func main() {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--selftest") {
            let outDir = args.count > i + 1 ? args[i + 1] : nil
            exit(SelfTest.run(outputDir: outDir))
        }
        PrintArchiveApp.main()
    }
}

struct PrintArchiveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = LibraryStore()
    @StateObject private var ui = UIState()

    var body: some Scene {
        Window("Print Archive", id: "main") {
            RootView()
                .environmentObject(store)
                .environmentObject(ui)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1120, minHeight: 700)
                .onAppear { delegate.store = store }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1440, height: 880)
        .commands { ArchiveCommands(store: store, ui: ui) }

        Settings {
            SettingsView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

struct ArchiveCommands: Commands {
    @ObservedObject var store: LibraryStore
    @ObservedObject var ui: UIState

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Add Location…") { store.promptAddSource() }
                .keyboardShortcut("o")
            Button("Rescan Locations") { store.rescanAll() }
                .keyboardShortcut("r")
                .disabled(store.isBusy)
            Divider()
            Button("Export Library CSV…") { Exporter.exportCSV(store: store) }
            Button("Export Print History CSV…") { Exporter.exportPrintHistory(store: store) }
            Button("Back Up Library…") { Exporter.backup(store: store) }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            Button("Restore Library…") { Exporter.restore(store: store) }
        }
        CommandMenu("Object") {
            Button("Open") { store.open(Array(ui.selection)) }
                .keyboardShortcut(.downArrow, modifiers: .command)
                .disabled(ui.selection.isEmpty)
            Button("Reveal in Finder") { store.reveal(Array(ui.selection)) }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(ui.selection.isEmpty)
            Button("Move To…") { store.promptMoveFiles(Array(ui.selection), undoManager: NSApp.keyWindow?.undoManager) }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(ui.selection.isEmpty)
            Button("Log Print Run…") { ui.logRequest = LogRequest(fileIDs: Array(ui.selection)) }
                .keyboardShortcut("l")
                .disabled(ui.selection.isEmpty)
            Button("Toggle Favorite") { store.toggleFavorite(Array(ui.selection)) }
                .keyboardShortcut("d")
                .disabled(ui.selection.isEmpty)
            Divider()
            Button("Move to Trash") { store.trash(Array(ui.selection), undoManager: NSApp.keyWindow?.undoManager) }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(ui.selection.isEmpty)
        }
        CommandGroup(after: .toolbar) {
            Button("As List") { ui.viewMode = .list }.keyboardShortcut("1")
            Button("As Grid") { ui.viewMode = .grid }.keyboardShortcut("2")
        }
    }
}
