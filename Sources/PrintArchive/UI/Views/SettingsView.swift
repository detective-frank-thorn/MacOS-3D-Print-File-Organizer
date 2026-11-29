import SwiftUI
import AppKit

struct SettingsView: View {
    @EnvironmentObject private var store: LibraryStore
    @AppStorage("defaultAppPath") private var defaultAppPath = ""
    @AppStorage("moveCompanions") private var moveCompanions = false
    @AppStorage("rescanOnLaunch") private var rescanOnLaunch = true
    @AppStorage("scanlines") private var scanlines = true
    @AppStorage("scanlineAmount") private var scanlineAmount = 0.5
    @AppStorage("glowAmount") private var glowAmount = 1.0
    @AppStorage("bootSequence") private var bootSequence = true
    @AppStorage("autoRotate") private var autoRotate = true
    @State private var cacheSize: Int64 = 0

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            interface.tabItem { Label("Interface", systemImage: "sparkles.tv") }
            locations.tabItem { Label("Locations", systemImage: "externaldrive") }
            data.tabItem { Label("Data", systemImage: "cylinder.split.1x2") }
        }
        .frame(width: 560, height: 400)
        .font(Theme.mono(11))
    }

    private var general: some View {
        Form {
            Picker("Open files with", selection: $defaultAppPath) {
                Text("System default").tag("")
                ForEach(store.externalApps) { app in Text(app.name).tag(app.url.path) }
            }
            Button("Re-detect slicers & CAD apps") { store.externalApps = SlicerLauncher.installedApps() }
            Toggle("Move companion files with a model (same name, any extension)", isOn: $moveCompanions)
            Text("e.g. moving bracket.stl also moves bracket.3mf, bracket.png and bracket.gcode.3mf from the same folder.")
                .font(Theme.mono(9)).foregroundStyle(.secondary)
            Toggle("Rescan locations on launch", isOn: $rescanOnLaunch)
        }
        .padding(20)
    }

    private var interface: some View {
        Form {
            Toggle("CRT scanlines", isOn: $scanlines)
            Slider(value: $scanlineAmount, in: 0...1) { Text("Scanline intensity") }
                .disabled(!scanlines)
            Slider(value: $glowAmount, in: 0...1.5) { Text("Neon glow") }
            Toggle("Boot sequence on launch", isOn: $bootSequence)
            Toggle("Spin 3D previews", isOn: $autoRotate)
        }
        .padding(20)
    }

    private var locations: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Indexed locations").font(Theme.mono(11, .bold))
            List {
                ForEach(store.sources) { src in
                    HStack {
                        Image(systemName: "externaldrive")
                        Text(src.path).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Rescan") { store.rescan(roots: [src.path]) }
                        Button("Remove") { store.removeSource(src) }
                    }
                }
            }
            HStack {
                Button("Add Location…") { store.promptAddSource() }
                Spacer()
                Text("Removing a location only clears its index — files are never touched.")
                    .font(Theme.mono(9)).foregroundStyle(.secondary)
            }
        }
        .padding(20)
    }

    private var data: some View {
        Form {
            LabeledContent("Library file") {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.supportDir.appendingPathComponent("library.json")]) }
            }
            LabeledContent("Back up / restore") {
                HStack {
                    Button("Back Up…") { Exporter.backup(store: store) }
                    Button("Restore…") { Exporter.restore(store: store) }
                }
            }
            LabeledContent("Export") {
                HStack {
                    Button("Library CSV…") { Exporter.exportCSV(store: store) }
                    Button("Print History CSV…") { Exporter.exportPrintHistory(store: store) }
                }
            }
            LabeledContent("Thumbnail cache (\(Fmt.bytes(cacheSize)))") {
                Button("Clear") {
                    store.thumbnails.clear()
                    cacheSize = 0
                }
            }
        }
        .padding(20)
        .onAppear { cacheSize = store.thumbnails.diskUsage() }
    }
}
