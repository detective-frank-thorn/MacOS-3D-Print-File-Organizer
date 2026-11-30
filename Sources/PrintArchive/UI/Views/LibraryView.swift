import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        let items = FilterEngine.apply(store: store, ui: ui)
        VStack(spacing: 0) {
            LibraryHeader(count: items.count, totalBytes: items.reduce(Int64(0)) { $0 + $1.fileSize },
                          selectAll: { ui.selection = Set(items.map(\.id)) })
            Rectangle().fill(Theme.line).frame(height: 1)
            if items.isEmpty {
                EmptyLibraryState()
            } else if ui.viewMode == .list {
                FileTable(items: items, undoManager: undoManager)
            } else {
                FileGrid(items: items, undoManager: undoManager)
            }
        }
        .background(Theme.void)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            // Dropping folders anywhere on the library adds them as locations.
            DropHelper.loadURLs(providers) { urls in
                for u in urls {
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue,
                       store.sourceRoot(for: u.path) == nil {
                        store.addSource(u)
                    }
                }
            }
        }
    }
}

// MARK: - Header

struct LibraryHeader: View {
    let count: Int
    let totalBytes: Int64
    var selectAll: () -> Void = {}
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState

    private var title: String {
        switch ui.sidebar ?? .all {
        case .all: return "ALL OBJECTS"
        case .favorites: return "FAVORITES"
        case .recent: return "RECENT INTAKE · 7 DAYS"
        case .missing: return "MISSING ON DISK"
        case .duplicates: return "DUPLICATE CANDIDATES"
        case .status(let s): return s.label
        case .category(let id): return store.categoryName(id).uppercased()
        case .tag(let t): return "#" + t.uppercased()
        case .folder(let p): return Fmt.shortPath(p, keep: 3).uppercased()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("// " + title)
                    .font(Theme.mono(14, .bold))
                    .tracking(2)
                    .foregroundStyle(Theme.amber)
                    .glow(Theme.amber, radius: 6)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text("\(Fmt.number(count)) RECORDS · \(Fmt.bytes(totalBytes))")
                    .hudLabel(Theme.textDim, size: 9)
            }
            HStack(spacing: 8) {
                HUDTextField(placeholder: "SEARCH  ·  tag:  type:  cat:  status:  is:fav", text: $ui.search, symbol: "magnifyingglass")
                Menu {
                    Button("All Types") { ui.kindFilter = nil }
                    Divider()
                    ForEach(FileKind.allCases.filter { $0 != .other }) { kind in
                        Button(kind.label) { ui.kindFilter = kind }
                    }
                } label: {
                    Text("TYPE: \(ui.kindFilter?.label ?? "ALL")").font(Theme.mono(10, .bold))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .foregroundStyle(Theme.cyan)

                Menu {
                    sortButton("Name", KeyPathComparator(\PrintFile.fileName))
                    sortButton("Date Added (newest)", KeyPathComparator(\PrintFile.dateAdded, order: .reverse))
                    sortButton("Last Printed (recent)", KeyPathComparator(\PrintFile.lastPrintedSort, order: .reverse))
                    sortButton("Print Count", KeyPathComparator(\PrintFile.printCount, order: .reverse))
                    sortButton("Size (largest)", KeyPathComparator(\PrintFile.fileSize, order: .reverse))
                    sortButton("Type", KeyPathComparator(\PrintFile.fileExtension))
                    sortButton("Location", KeyPathComparator(\PrintFile.folderPath))
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort")

                IconButton(symbol: "checklist", color: Theme.amber, help: "Select all shown (then edit them together)") { selectAll() }
                    .disabled(count == 0)
                IconButton(symbol: "list.bullet", color: ui.viewMode == .list ? Theme.amber : Theme.textDim, help: "List (⌘1)") { ui.viewMode = .list }
                IconButton(symbol: "square.grid.2x2", color: ui.viewMode == .grid ? Theme.amber : Theme.textDim, help: "Grid (⌘2)") { ui.viewMode = .grid }
                IconButton(symbol: "arrow.clockwise", color: Theme.cyan, help: "Rescan locations (⌘R)") { store.rescanAll() }
                    .disabled(store.isBusy)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 30)
        .padding(.bottom, 12)
        .background(Theme.panel)
    }

    private func sortButton(_ title: String, _ comparator: KeyPathComparator<PrintFile>) -> some View {
        Button(title) { ui.sortOrder = [comparator] }
    }
}

struct EmptyLibraryState: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        VStack(spacing: 18) {
            ScanSweep(label: store.sources.isEmpty ? "NO LOCATIONS INDEXED" : (store.isBusy ? store.activity : "NO MATCHING RECORDS"),
                      color: store.sources.isEmpty ? Theme.amber : Theme.cyan)
            if store.sources.isEmpty {
                Text("Add the folders, drives or NAS shares that hold your models.\nFiles stay where they are; the archive only indexes them.")
                    .multilineTextAlignment(.center)
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.textDim)
                Button("+ ADD LOCATION") { store.promptAddSource() }
                    .buttonStyle(HUDButtonStyle(filled: true))
                Text("OR DROP A FOLDER HERE").hudLabel(Theme.textDim, size: 8)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Table

struct FileTable: View {
    let items: [PrintFile]
    let undoManager: UndoManager?
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState

    var body: some View {
        let store = self.store
        let ui = self.ui
        Table(of: PrintFile.self, selection: $ui.selection, sortOrder: $ui.sortOrder) {
            TableColumn("") { (f: PrintFile) in
                ThumbnailView(file: f, size: 28)
            }
            .width(36)

            TableColumn("DESIGNATION", value: \PrintFile.fileName) { (f: PrintFile) in
                HStack(spacing: 5) {
                    if f.isFavorite {
                        Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(Theme.amber)
                    }
                    Text(f.fileName)
                        .foregroundStyle(f.isMissing ? Theme.magenta : Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .help(f.title.isEmpty ? f.fileName : f.title)
            }
            .width(min: 150, ideal: 240)

            TableColumn("TYPE", value: \PrintFile.fileExtension) { (f: PrintFile) in
                KindBadge(kind: f.kind)
            }
            .width(min: 50, ideal: 58)

            TableColumn("CATEGORY") { (f: PrintFile) in
                Text(store.categoryName(f.categoryID)).foregroundStyle(Theme.text).lineLimit(1)
            }
            .width(min: 70, ideal: 110)

            TableColumn("TAGS") { (f: PrintFile) in
                Text(f.tags.map { "#" + $0 }.joined(separator: " ")).foregroundStyle(Theme.cyan).lineLimit(1)
            }
            .width(min: 60, ideal: 130)

            TableColumn("STATUS", value: \PrintFile.status.rawValue) { (f: PrintFile) in
                StatusPill(status: f.status)
            }
            .width(min: 80, ideal: 92)

            TableColumn("LAST RUN", value: \PrintFile.lastPrintedSort) { (f: PrintFile) in
                Text(f.lastPrinted.map(Fmt.date) ?? "—").foregroundStyle(Theme.textDim)
            }
            .width(min: 70, ideal: 84)

            TableColumn("RUNS", value: \PrintFile.printCount) { (f: PrintFile) in
                Text("\(f.printCount)").foregroundStyle(f.printCount > 0 ? Theme.text : Theme.textDim)
            }
            .width(min: 36, ideal: 44)

            TableColumn("SIZE", value: \PrintFile.fileSize) { (f: PrintFile) in
                Text(Fmt.bytes(f.fileSize)).foregroundStyle(Theme.textDim)
            }
            .width(min: 56, ideal: 70)

            TableColumn("LOCATION", value: \PrintFile.folderPath) { (f: PrintFile) in
                Text(Fmt.shortPath(f.folderPath)).foregroundStyle(Theme.textDim).lineLimit(1).truncationMode(.head)
                    .help(f.folderPath)
            }
            .width(min: 90, ideal: 160)
        } rows: {
            ForEach(items) { (f: PrintFile) in
                TableRow(f)
                    .itemProvider { NSItemProvider(object: f.url as NSURL) }
            }
        }
        .contextMenu(forSelectionType: PrintFile.ID.self) { ids in
            FileContextMenu(ids: Array(ids), undoManager: undoManager, store: store, ui: ui)
        } primaryAction: { ids in
            store.open(Array(ids))
        }
        .font(Theme.mono(11))
        .scrollContentBackground(.hidden)
        .alternatingRowBackgrounds(.disabled)
        .background(Theme.void)
        .environmentObject(store)
        .environmentObject(ui)
    }
}

// MARK: - Grid

struct FileGrid: View {
    let items: [PrintFile]
    let undoManager: UndoManager?
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @AppStorage("gridSize") private var gridSize = 170.0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: gridSize, maximum: gridSize * 1.4), spacing: 14)], spacing: 14) {
                    ForEach(items) { f in
                        FileCard(file: f, selected: ui.selection.contains(f.id))
                            .contentShape(Rectangle())
                            .onTapGesture(count: 2) { store.open([f.id]) }
                            .onTapGesture { select(f) }
                            .onDrag { NSItemProvider(object: f.url as NSURL) }
                            .contextMenu {
                                FileContextMenu(ids: ui.selection.contains(f.id) ? Array(ui.selection) : [f.id], undoManager: undoManager, store: store, ui: ui)
                            }
                    }
                }
                .padding(16)
            }
            .environmentObject(store)
            .environmentObject(ui)
            HStack {
                Spacer()
                Image(systemName: "square.grid.3x3").font(.system(size: 9)).foregroundStyle(Theme.textDim)
                Slider(value: $gridSize, in: 120...280).frame(width: 120).controlSize(.mini)
                Image(systemName: "square.grid.2x2").font(.system(size: 11)).foregroundStyle(Theme.textDim)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(Theme.panel)
        }
    }

    private func select(_ f: PrintFile) {
        let mods = NSEvent.modifierFlags
        if mods.contains(.command) {
            if ui.selection.contains(f.id) { ui.selection.remove(f.id) } else { ui.selection.insert(f.id) }
        } else if mods.contains(.shift), let anchor = ui.lastClicked,
                  let a = items.firstIndex(where: { $0.id == anchor }),
                  let b = items.firstIndex(where: { $0.id == f.id }) {
            ui.selection.formUnion(items[min(a, b)...max(a, b)].map(\.id))
        } else {
            ui.selection = [f.id]
        }
        ui.lastClicked = f.id
    }
}

struct FileCard: View {
    let file: PrintFile
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        let accent = selected ? Theme.amber : (hovering ? Theme.cyan : Theme.line)
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Theme.panelHi, Theme.void], startPoint: .top, endPoint: .bottom)
                ThumbnailView(file: file)
                    .padding(8)
                HStack {
                    KindBadge(kind: file.kind)
                    Spacer()
                    if file.isFavorite {
                        Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(Theme.amber).glow(Theme.amber, radius: 4)
                    }
                }
                .padding(6)
            }
            .aspectRatio(1, contentMode: .fit)
            .clipped()

            Text(file.displayName)
                .font(Theme.mono(11, .semibold))
                .foregroundStyle(file.isMissing ? Theme.magenta : Theme.text)
                .lineLimit(1)
                .truncationMode(.middle)
            HStack {
                StatusPill(status: file.status)
                Spacer()
                Text(file.printCount > 0 ? "×\(file.printCount)" : "").hudLabel(Theme.textDim, size: 9)
            }
        }
        .padding(8)
        .background(Theme.panel)
        .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        .overlay(CornerBrackets(length: 12).stroke(accent, lineWidth: selected ? 2 : 1))
        .glow(selected ? Theme.amber : .clear, radius: selected ? 6 : 0)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
    }
}

// MARK: - Context menu

/// Menus are rendered by AppKit (NSMenu), so the store and UI state are passed in
/// explicitly rather than read from the SwiftUI environment.
struct FileContextMenu: View {
    let ids: [UUID]
    let undoManager: UndoManager?
    @ObservedObject var store: LibraryStore
    @ObservedObject var ui: UIState

    var body: some View {
        let files = ids.compactMap { store.file($0) }
        Button("Open\(store.defaultApp.map { " in " + $0.name } ?? "")") { store.open(ids) }
        if !store.externalApps.isEmpty {
            Menu("Open With") {
                ForEach(store.externalApps) { app in
                    Button(app.name) { store.open(ids, with: app) }
                }
            }
        }
        Button("Reveal in Finder") { store.reveal(ids) }
        Divider()
        Button("Move To…") { store.promptMoveFiles(ids, undoManager: undoManager) }
        if !store.recentDestinations.isEmpty || !store.sources.isEmpty {
            Menu("Move To") {
                if !store.recentDestinations.isEmpty {
                    Section("Recent") {
                        ForEach(store.recentDestinations, id: \.self) { dest in
                            Button(Fmt.shortPath(dest, keep: 3)) {
                                store.moveFiles(ids, to: URL(fileURLWithPath: dest, isDirectory: true), undoManager: undoManager)
                            }
                        }
                    }
                }
                Section("Locations") {
                    ForEach(store.sources) { src in
                        Button(src.name) { store.moveFiles(ids, to: src.url, undoManager: undoManager) }
                    }
                }
            }
        }
        if ids.count == 1, let f = files.first {
            Button("Rename…") {
                ui.textPrompt = TextPrompt(title: "Rename File", message: f.folderPath, initial: f.fileName, confirm: "Rename") {
                    store.rename(f.id, to: $0, undoManager: undoManager)
                }
            }
        }
        Divider()
        Menu("Category") {
            Button("None") { store.setCategory(ids, nil) }
            Divider()
            ForEach(store.categories) { c in
                Button(c.name) { store.setCategory(ids, c.id) }
            }
        }
        Menu("Status") {
            ForEach(PrintStatus.allCases) { s in
                Button(s.label) { store.setStatus(ids, s) }
            }
        }
        if !store.allTags.isEmpty {
            Menu("Add Tag") {
                ForEach(store.allTags, id: \.self) { t in
                    Button("#" + t) { store.addTag(t, to: ids) }
                }
            }
        }
        Button(files.allSatisfy(\.isFavorite) ? "Remove Favorite" : "Mark Favorite") { store.toggleFavorite(ids) }
        Button("Log Print Run…") { ui.logRequest = LogRequest(fileIDs: ids) }
        Divider()
        Button("Copy Path") { store.copyPaths(ids) }
        Menu("Finder Tags") {
            Button("Write Tags to Finder") { store.writeFinderTags(ids) }
            Button("Import Tags from Finder") { store.importFinderTags(ids) }
        }
        Button("Export Selection as CSV…") { Exporter.exportCSV(store: store, ids: ids) }
        Divider()
        if ids.count == 1, let f = files.first, f.isMissing {
            Button("Locate…") { store.locate(f.id) }
        }
        Button("Remove From Library") { store.removeFromLibrary(ids) }
        Button("Move to Trash", role: .destructive) { store.trash(ids, undoManager: undoManager) }
    }
}
