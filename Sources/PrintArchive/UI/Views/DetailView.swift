import SwiftUI
import AppKit

struct DetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @AppStorage("folderIncludeSubfolders") private var includeSubfolders = true

    var body: some View {
        let ids = ui.selection.filter { store.file($0) != nil }
        Group {
            if ids.count == 1, let id = ids.first {
                FileDossier(id: id).id(id)
            } else if ids.count > 1 {
                BatchPanel(ids: Array(ids))
            } else if case .folder(let path)? = ui.sidebar {
                // Clicking a folder with nothing selected edits everything in it.
                BatchPanel(ids: store.fileIDs(inFolder: path, recursive: includeSubfolders), scope: .folder(path))
                    .id(path)
            } else {
                IdlePanel()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.panel)
    }
}

// MARK: - Single file dossier

enum PreviewMode: String, CaseIterable, Identifiable {
    case hologram, solid, wireframe, image
    var id: String { rawValue }
    var label: String { self == .image ? "IMG" : (renderStyle?.label ?? "") }
    var renderStyle: RenderStyle? {
        switch self {
        case .hologram: return .hologram
        case .solid: return .solid
        case .wireframe: return .wireframe
        case .image: return nil
        }
    }
}

struct FileDossier: View {
    let id: UUID
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.undoManager) private var undoManager
    @AppStorage("autoRotate") private var autoRotate = true
    @State private var mode: PreviewMode?
    @State private var newTag = ""

    var body: some View {
        if let file = store.file(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(file)
                    preview(file)
                    actions(file)
                    readouts(file)
                    classification
                    tags(file)
                    provenance
                    NotesEditor(id: id)
                    PrintLogPanel(id: id)
                    if let entries = file.archiveEntries, !entries.isEmpty {
                        archive(entries)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 30)
                .padding(.bottom, 20)
            }
        }
    }

    private var binding: Binding<PrintFile> { store.binding(id) }

    // Header

    private func header(_ f: PrintFile) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("SUBJECT FILE · " + String(f.id.uuidString.prefix(8))).hudLabel(Theme.textDim, size: 8)
            Text(f.displayName)
                .font(Theme.mono(15, .bold))
                .foregroundStyle(Theme.amber)
                .glow(Theme.amber, radius: 6)
                .lineLimit(2)
                .textSelection(.enabled)
            if !f.title.isEmpty {
                Text(f.fileName).font(Theme.mono(10)).foregroundStyle(Theme.text)
            }
            Text(f.path)
                .font(Theme.mono(9))
                .foregroundStyle(f.isMissing ? Theme.magenta : Theme.cyan.opacity(0.8))
                .lineLimit(3)
                .textSelection(.enabled)
            if f.isMissing {
                HStack {
                    Text("⚠ FILE NOT FOUND AT LAST KNOWN LOCATION").hudLabel(Theme.magenta, size: 9)
                    Spacer()
                    Button("LOCATE") { store.locate(f.id) }.buttonStyle(HUDButtonStyle(color: Theme.magenta))
                }
            }
        }
    }

    // Preview

    private func defaultMode(_ f: PrintFile) -> PreviewMode {
        switch f.kind {
        case .stl, .obj, .ply: return .hologram
        default: return .image
        }
    }

    private func preview(_ f: PrintFile) -> some View {
        let current = mode ?? defaultMode(f)
        return HUDPanel(title: "VISUAL RECON", code: f.kind.label, accent: Theme.cyan) {
            VStack(spacing: 8) {
                ZStack {
                    RadialGradient(colors: [Theme.cyan.opacity(0.08), .clear], center: .center, startRadius: 10, endRadius: 220)
                    if let style = current.renderStyle, f.kind.hasMesh, !f.isMissing {
                        ModelViewer(file: f, style: style, autoRotate: autoRotate) { id, stats in
                            store.setMeshStats(id, stats)
                        }
                    } else {
                        ThumbnailView(file: f).padding(10)
                    }
                }
                .frame(height: 280)
                .background(Theme.void)
                .clipped()

                HStack(spacing: 6) {
                    if f.kind.hasMesh {
                        ForEach(PreviewMode.allCases) { m in
                            Button(m.label) { mode = m }
                                .buttonStyle(HUDButtonStyle(color: Theme.cyan, filled: m == current))
                        }
                        Spacer()
                        Toggle(isOn: $autoRotate) { Text("SPIN").hudLabel(Theme.textDim, size: 9) }
                            .toggleStyle(.checkbox)
                            .disabled(current == .image)
                    } else {
                        Text("DRAG TO ROTATE · SCROLL TO ZOOM").hudLabel(Theme.textDim, size: 8).opacity(0)
                    }
                }
            }
        }
    }

    // Actions

    private func actions(_ f: PrintFile) -> some View {
        HStack(spacing: 6) {
            Button("OPEN") { store.open([f.id]) }.buttonStyle(HUDButtonStyle(filled: true))
            Button("REVEAL") { store.reveal([f.id]) }.buttonStyle(HUDButtonStyle())
            Button("MOVE…") { store.promptMoveFiles([f.id], undoManager: undoManager) }.buttonStyle(HUDButtonStyle())
            Button("LOG RUN") { ui.logRequest = LogRequest(fileIDs: [f.id]) }.buttonStyle(HUDButtonStyle(color: Theme.cyan))
            Spacer()
            Button { store.toggleFavorite([f.id]) } label: {
                Image(systemName: f.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(Theme.amber)
                    .glow(Theme.amber, radius: f.isFavorite ? 6 : 0)
            }
            .buttonStyle(.plain)
            .help("Favorite")
        }
    }

    // Readouts

    private func readouts(_ f: PrintFile) -> some View {
        HUDPanel(title: "TELEMETRY") {
            let columns = [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                Readout(label: "FORMAT", value: f.fileExtension.uppercased())
                Readout(label: "SIZE", value: Fmt.bytes(f.fileSize))
                Readout(label: "MODIFIED", value: f.modified.map(Fmt.dateTime) ?? "—")
                Readout(label: "INDEXED", value: Fmt.date(f.dateAdded))
                if let m = f.meshStats {
                    Readout(label: "DIMENSIONS (MM)", value: "\(Fmt.mm(m.width)) × \(Fmt.mm(m.depth)) × \(Fmt.mm(m.height))", color: Theme.cyan)
                    Readout(label: "TRIANGLES", value: Fmt.number(m.triangles))
                }
                if let s = f.slicerInfo {
                    if let secs = s.estimatedSeconds { Readout(label: "EST. PRINT TIME", value: Fmt.duration(seconds: secs), color: Theme.cyan) }
                    if let g = s.filamentGrams { Readout(label: "FILAMENT", value: Fmt.grams(g), color: Theme.cyan) }
                    if let p = s.printerModel { Readout(label: "SLICED FOR", value: p.uppercased()) }
                    if let lh = s.layerHeight { Readout(label: "LAYER HEIGHT", value: String(format: "%.2f MM", lh)) }
                    if let plates = s.plateCount { Readout(label: "PLATES", value: "\(plates)") }
                }
                Readout(label: "PRINT RUNS", value: "\(f.printCount)", color: f.printCount > 0 ? Theme.amber : Theme.textDim)
                Readout(label: "LAST PRINTED", value: f.lastPrinted.map(Fmt.date) ?? "NEVER")
            }
        }
    }

    // Classification

    private var classification: some View {
        HUDPanel(title: "CLASSIFICATION") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("CATEGORY").hudLabel(Theme.textDim, size: 8).frame(width: 70, alignment: .leading)
                    Picker("", selection: binding.categoryID) {
                        Text("— NONE —").tag(UUID?.none)
                        ForEach(store.categories) { c in
                            Text(c.name.uppercased()).tag(UUID?.some(c.id))
                        }
                    }
                    .labelsHidden()
                    Button {
                        ui.textPrompt = TextPrompt(title: "New Category", message: "", initial: "", confirm: "Create") { name in
                            if let c = store.addCategory(name) { store.setCategory([id], c.id) }
                        }
                    } label: { Image(systemName: "plus") }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.amber)
                }
                HStack {
                    Text("STATUS").hudLabel(Theme.textDim, size: 8).frame(width: 70, alignment: .leading)
                    Picker("", selection: binding.status) {
                        ForEach(PrintStatus.allCases) { s in Text(s.label).tag(s) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
                HStack {
                    Text("RATING").hudLabel(Theme.textDim, size: 8).frame(width: 70, alignment: .leading)
                    RatingControl(rating: binding.rating)
                }
            }
        }
    }

    // Tags

    private func tags(_ f: PrintFile) -> some View {
        HUDPanel(title: "TAGS", accent: Theme.cyan) {
            VStack(alignment: .leading, spacing: 8) {
                if f.tags.isEmpty {
                    Text("NO TAGS ASSIGNED").hudLabel(Theme.textDim, size: 8)
                } else {
                    FlowLayout(spacing: 6) {
                        ForEach(f.tags, id: \.self) { t in
                            TagChip(tag: t) { store.removeTag(t, from: [id]) }
                        }
                    }
                }
                HUDTextField(placeholder: "ADD TAG + RETURN", text: $newTag, symbol: "tag") {
                    commitTag()
                }
                let suggestions = store.allTags.filter { !f.tags.contains($0) && (newTag.isEmpty || $0.hasPrefix(newTag.lowercased())) }.prefix(8)
                if !suggestions.isEmpty {
                    FlowLayout(spacing: 5) {
                        ForEach(Array(suggestions), id: \.self) { t in
                            Button("+" + t) { store.addTag(t, to: [id]); newTag = "" }
                                .buttonStyle(.plain)
                                .font(Theme.mono(9))
                                .foregroundStyle(Theme.textDim)
                        }
                    }
                }
            }
        }
    }

    private func commitTag() {
        // Comma-separated input adds several tags at once.
        for t in newTag.split(separator: ",") { store.addTag(String(t), to: [id]) }
        newTag = ""
    }

    // Provenance

    private var provenance: some View {
        HUDPanel(title: "PROVENANCE") {
            VStack(alignment: .leading, spacing: 8) {
                LabeledField(label: "TITLE", text: binding.title, placeholder: "Display title (optional)")
                LabeledField(label: "CREATOR", text: binding.creator, placeholder: "Designer / author")
                LabeledField(label: "LICENSE", text: binding.license, placeholder: "e.g. CC BY-NC 4.0")
                HStack(spacing: 6) {
                    LabeledField(label: "SOURCE", text: binding.sourceURL, placeholder: "https://…")
                    if let url = URL(string: binding.wrappedValue.sourceURL), url.scheme?.hasPrefix("http") == true {
                        IconButton(symbol: "arrow.up.right.square", color: Theme.cyan, help: "Open source page") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
    }

    // Archive contents

    private func archive(_ entries: [String]) -> some View {
        HUDPanel(title: "ARCHIVE CONTENTS", code: "\(entries.count)", accent: Theme.cyan) {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(entries.prefix(60), id: \.self) { e in
                    HStack(spacing: 6) {
                        Image(systemName: FileKind(ext: FileKind.extensionOf(e)).symbol).font(.system(size: 9)).foregroundStyle(Theme.cyanDim)
                        Text(e).font(Theme.mono(10)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                    }
                }
                if entries.count > 60 { Text("+ \(entries.count - 60) MORE").hudLabel(Theme.textDim, size: 8) }
            }
        }
    }
}

// MARK: - Small controls

struct LabeledField: View {
    let label: String
    @Binding var text: String
    var placeholder = ""

    var body: some View {
        HStack(spacing: 8) {
            Text(label).hudLabel(Theme.textDim, size: 8).frame(width: 62, alignment: .leading)
            HUDTextField(placeholder: placeholder, text: $text)
        }
    }
}

struct RatingControl: View {
    @Binding var rating: Int

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...5, id: \.self) { i in
                Button { rating = (rating == i ? 0 : i) } label: {
                    Image(systemName: i <= rating ? "diamond.fill" : "diamond")
                        .font(.system(size: 11))
                        .foregroundStyle(i <= rating ? Theme.amber : Theme.textDim)
                        .glow(Theme.amber, radius: i <= rating ? 4 : 0)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Notes edit locally and commit after a short pause so typing stays fast on big libraries.
struct NotesEditor: View {
    let id: UUID
    @EnvironmentObject private var store: LibraryStore
    @State private var draft = ""
    @State private var loaded = false
    @State private var commitTask: Task<Void, Never>?

    var body: some View {
        HUDPanel(title: "FIELD NOTES") {
            TextEditor(text: $draft)
                .font(Theme.mono(11))
                .foregroundStyle(Theme.text)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: 90)
                .background(Theme.void.opacity(0.8))
                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        }
        .onAppear {
            draft = store.file(id)?.notes ?? ""
            loaded = true
        }
        .onChange(of: draft) { _, newValue in
            guard loaded else { return }
            commitTask?.cancel()
            commitTask = Task {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard !Task.isCancelled else { return }
                store.mutate([id]) { $0.notes = newValue }
            }
        }
        .onDisappear {
            commitTask?.cancel()
            if store.file(id)?.notes != draft { store.mutate([id]) { $0.notes = draft } }
        }
    }
}

// MARK: - Print log panel

struct PrintLogPanel: View {
    let id: UUID
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState

    var body: some View {
        let logs = store.file(id)?.printLogs ?? []
        HUDPanel(title: "PRINT HISTORY", code: "\(logs.count) RUNS", accent: Theme.amber) {
            VStack(alignment: .leading, spacing: 8) {
                if logs.isEmpty {
                    Text("NO RUNS ON RECORD").hudLabel(Theme.textDim, size: 8)
                }
                ForEach(logs) { log in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(Fmt.dateTime(log.date)).font(Theme.mono(10, .semibold)).foregroundStyle(Theme.text)
                            Spacer()
                            Text(log.result.label).hudLabel(Theme.color(for: log.result), size: 9)
                        }
                        let details = [
                            log.printer,
                            [log.material, log.color].filter { !$0.isEmpty }.joined(separator: " "),
                            log.durationMinutes.map { Fmt.duration(seconds: $0 * 60) } ?? "",
                            log.filamentGrams.map { Fmt.grams($0) } ?? ""
                        ].filter { !$0.isEmpty }
                        if !details.isEmpty {
                            Text(details.joined(separator: " · ").uppercased()).font(Theme.mono(9)).foregroundStyle(Theme.cyan)
                        }
                        if !log.notes.isEmpty {
                            Text(log.notes).font(Theme.mono(10)).foregroundStyle(Theme.textDim)
                        }
                    }
                    .padding(8)
                    .background(Theme.void.opacity(0.6))
                    .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                    .contextMenu {
                        Button("Delete Entry", role: .destructive) { store.deleteLog(log.id, from: id) }
                    }
                }
                Button("+ LOG PRINT RUN") { ui.logRequest = LogRequest(fileIDs: [id]) }
                    .buttonStyle(HUDButtonStyle(color: Theme.cyan))
            }
        }
    }
}

// MARK: - Batch panel (multi-select or a whole folder)

enum BatchScope: Equatable {
    case selection
    case folder(String)
}

struct BatchPanel: View {
    let ids: [UUID]
    var scope: BatchScope = .selection
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.undoManager) private var undoManager
    @AppStorage("folderIncludeSubfolders") private var includeSubfolders = true

    @State private var newTag = ""
    @State private var notesDraft = ""
    @State private var printDate = Date()
    @State private var creator = ""
    @State private var license = ""
    @State private var source = ""
    @State private var confirmReplaceNotes = false
    @State private var confirmClearHistory = false

    var body: some View {
        let files = ids.compactMap { store.file($0) }
        let commonTags = files.dropFirst().reduce(Set(files.first?.tags ?? [])) { $0.intersection($1.tags) }
        let withNotes = files.filter { !$0.notes.isEmpty }.count
        let runs = files.reduce(0) { $0 + $1.printCount }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header(files)

                if files.isEmpty {
                    Text("NO INDEXED FILES IN THIS FOLDER").hudLabel(Theme.textDim, size: 9)
                } else {
                    contactSheet(files)

                    // Print run — date first, since that's the common batch job
                    HUDPanel(title: "PRINT RUN", code: "\(runs) ON RECORD", accent: Theme.cyan) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text("PRINTED").hudLabel(Theme.textDim, size: 8).frame(width: 62, alignment: .leading)
                                DatePicker("", selection: $printDate).labelsHidden()
                            }
                            HStack(spacing: 6) {
                                Button("LOG RUN ON THIS DATE") { quickLog() }
                                    .buttonStyle(HUDButtonStyle(color: Theme.cyan, filled: true))
                                Button("DETAILED LOG…") { ui.logRequest = LogRequest(fileIDs: ids) }
                                    .buttonStyle(HUDButtonStyle(color: Theme.cyan))
                            }
                            Text("Adds one run per file, with your last printer and material.")
                                .font(Theme.mono(9)).foregroundStyle(Theme.textDim)
                            if runs > 0 {
                                Button("CLEAR PRINT HISTORY…") { confirmClearHistory = true }
                                    .buttonStyle(HUDButtonStyle(color: Theme.magenta))
                            }
                        }
                    }

                    // Notes
                    HUDPanel(title: "FIELD NOTES", code: withNotes > 0 ? "\(withNotes) HAVE NOTES" : nil) {
                        VStack(alignment: .leading, spacing: 8) {
                            TextEditor(text: $notesDraft)
                                .font(Theme.mono(11))
                                .foregroundStyle(Theme.text)
                                .scrollContentBackground(.hidden)
                                .padding(6)
                                .frame(minHeight: 70)
                                .background(Theme.void.opacity(0.8))
                                .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                            HStack(spacing: 6) {
                                Button("APPEND TO ALL") {
                                    store.appendNotes(notesDraft, to: ids, undoManager: undoManager)
                                    notesDraft = ""
                                }
                                .buttonStyle(HUDButtonStyle(filled: true))
                                .disabled(notesDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                Button("REPLACE ALL") {
                                    if withNotes > 0 { confirmReplaceNotes = true } else { replaceNotes() }
                                }
                                .buttonStyle(HUDButtonStyle())
                                .disabled(notesDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                Spacer()
                                if withNotes > 0 {
                                    Button("CLEAR") { notesDraft = ""; confirmReplaceNotes = true }
                                        .buttonStyle(HUDButtonStyle(color: Theme.magenta))
                                }
                            }
                        }
                    }

                    // Classification
                    HUDPanel(title: "CLASSIFICATION") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text("CATEGORY").hudLabel(Theme.textDim, size: 8).frame(width: 62, alignment: .leading)
                                Menu(commonCategoryLabel(files)) {
                                    Button("None") { apply("Set Category") { $0.categoryID = nil } }
                                    Divider()
                                    ForEach(store.categories) { c in
                                        Button(c.name) { apply("Set Category") { $0.categoryID = c.id } }
                                    }
                                }
                                .fixedSize()
                            }
                            HStack(spacing: 8) {
                                Text("STATUS").hudLabel(Theme.textDim, size: 8).frame(width: 62, alignment: .leading)
                                ForEach(PrintStatus.allCases) { s in
                                    let all = files.allSatisfy { $0.status == s }
                                    Button(s.label) { apply("Set Status") { $0.status = s } }
                                        .buttonStyle(HUDButtonStyle(color: Theme.color(for: s), filled: all))
                                }
                            }
                            HStack(spacing: 8) {
                                Text("RATING").hudLabel(Theme.textDim, size: 8).frame(width: 62, alignment: .leading)
                                RatingControl(rating: Binding(
                                    get: { files.allSatisfy { $0.rating == files.first?.rating } ? (files.first?.rating ?? 0) : 0 },
                                    set: { value in apply("Set Rating") { $0.rating = value } }
                                ))
                                if !files.allSatisfy({ $0.rating == files.first?.rating }) {
                                    Text("MIXED").hudLabel(Theme.textDim, size: 8)
                                }
                            }
                            HStack(spacing: 8) {
                                Text("FAVORITE").hudLabel(Theme.textDim, size: 8).frame(width: 62, alignment: .leading)
                                let allFav = files.allSatisfy(\.isFavorite)
                                Button(allFav ? "★ REMOVE FROM ALL" : "☆ MARK ALL") {
                                    apply(allFav ? "Remove Favorite" : "Mark Favorite") { $0.isFavorite = !allFav }
                                }
                                .buttonStyle(HUDButtonStyle())
                            }
                        }
                    }

                    // Tags
                    HUDPanel(title: "TAGS", accent: Theme.cyan) {
                        VStack(alignment: .leading, spacing: 8) {
                            if !commonTags.isEmpty {
                                Text("SHARED BY ALL").hudLabel(Theme.textDim, size: 8)
                                FlowLayout(spacing: 6) {
                                    ForEach(commonTags.sorted(), id: \.self) { t in
                                        TagChip(tag: t) { apply("Remove Tag") { f in f.tags.removeAll { $0 == t } } }
                                    }
                                }
                            }
                            HUDTextField(placeholder: "ADD TAGS TO ALL (COMMA SEPARATED) + RETURN", text: $newTag, symbol: "tag") {
                                addTags(newTag)
                                newTag = ""
                            }
                            let suggestions = store.allTags.filter { !commonTags.contains($0) && (newTag.isEmpty || $0.hasPrefix(newTag.lowercased())) }.prefix(10)
                            if !suggestions.isEmpty {
                                FlowLayout(spacing: 5) {
                                    ForEach(Array(suggestions), id: \.self) { t in
                                        Button("+" + t) { addTags(t); newTag = "" }
                                            .buttonStyle(.plain)
                                            .font(Theme.mono(9))
                                            .foregroundStyle(Theme.textDim)
                                    }
                                }
                            }
                        }
                    }

                    // Provenance — only filled fields are applied
                    HUDPanel(title: "PROVENANCE") {
                        VStack(alignment: .leading, spacing: 8) {
                            LabeledField(label: "CREATOR", text: $creator, placeholder: placeholder(files.map(\.creator)))
                            LabeledField(label: "LICENSE", text: $license, placeholder: placeholder(files.map(\.license)))
                            LabeledField(label: "SOURCE", text: $source, placeholder: placeholder(files.map(\.sourceURL)))
                            HStack {
                                Text("Only filled-in fields are applied.").font(Theme.mono(9)).foregroundStyle(Theme.textDim)
                                Spacer()
                                Button("APPLY TO ALL") { applyProvenance() }
                                    .buttonStyle(HUDButtonStyle(filled: true))
                                    .disabled([creator, license, source].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                            }
                        }
                    }

                    HUDPanel(title: "RELOCATE") {
                        HStack {
                            Button("MOVE ALL TO…") { store.promptMoveFiles(ids, undoManager: undoManager) }
                                .buttonStyle(HUDButtonStyle(filled: true))
                            Button("REVEAL") { store.reveal(ids) }.buttonStyle(HUDButtonStyle())
                            Button("OPEN") { store.open(ids) }.buttonStyle(HUDButtonStyle())
                        }
                    }

                    Text("⌘Z UNDOES ANY BATCH CHANGE").hudLabel(Theme.textDim, size: 8)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 30)
            .padding(.bottom, 20)
        }
        .confirmationDialog(notesDraft.isEmpty ? "Clear notes on \(withNotes) file(s)?" : "Replace notes on \(files.count) file(s)?",
                            isPresented: $confirmReplaceNotes) {
            Button(notesDraft.isEmpty ? "Clear Notes" : "Replace Notes", role: .destructive) { replaceNotes() }
        } message: {
            Text("\(withNotes) file(s) already have notes. You can undo this with ⌘Z.")
        }
        .confirmationDialog("Clear print history for \(files.count) file(s)?", isPresented: $confirmClearHistory) {
            Button("Clear \(runs) Run(s)", role: .destructive) {
                apply("Clear Print History") { f in
                    f.printLogs.removeAll()
                    if f.status == .printed || f.status == .failed { f.status = .unprinted }
                }
            }
        } message: {
            Text("You can undo this with ⌘Z.")
        }
    }

    // MARK: Pieces

    @ViewBuilder
    private func header(_ files: [PrintFile]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            switch scope {
            case .selection:
                Text("BATCH OPERATION").hudLabel(Theme.textDim, size: 8)
                Text("\(files.count) OBJECTS SELECTED")
                    .font(Theme.mono(15, .bold))
                    .foregroundStyle(Theme.amber)
                    .glow(Theme.amber, radius: 6)
            case .folder(let path):
                Text("FOLDER OPERATION").hudLabel(Theme.textDim, size: 8)
                Text((path as NSString).lastPathComponent.uppercased())
                    .font(Theme.mono(15, .bold))
                    .foregroundStyle(Theme.amber)
                    .glow(Theme.amber, radius: 6)
                    .lineLimit(2)
                Text(path).font(Theme.mono(9)).foregroundStyle(Theme.cyan.opacity(0.8)).lineLimit(2).textSelection(.enabled)
                Toggle(isOn: $includeSubfolders) { Text("INCLUDE SUBFOLDERS").hudLabel(Theme.textDim, size: 9) }
                    .toggleStyle(.checkbox)
            }
            Text("\(files.count) OBJECT\(files.count == 1 ? "" : "S") · " + Fmt.bytes(files.reduce(Int64(0)) { $0 + $1.fileSize }))
                .hudLabel(Theme.cyan, size: 9)
        }
    }

    private func contactSheet(_ files: [PrintFile]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 4)], spacing: 4) {
                ForEach(files.prefix(24)) { f in
                    ThumbnailView(file: f, size: 54)
                        .background(Theme.void)
                        .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
                        .help(f.fileName)
                }
            }
            if files.count > 24 { Text("+ \(files.count - 24) MORE").hudLabel(Theme.textDim, size: 8) }
        }
    }

    private func commonCategoryLabel(_ files: [PrintFile]) -> String {
        let ids = Set(files.map(\.categoryID))
        if ids.count > 1 { return "MIXED" }
        return store.categoryName(ids.first ?? nil).uppercased()
    }

    private func placeholder(_ values: [String]) -> String {
        let distinct = Set(values)
        if distinct.count > 1 { return "MIXED — leave blank to keep" }
        return distinct.first.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
    }

    // MARK: Actions

    private func apply(_ name: String, _ change: (inout PrintFile) -> Void) {
        store.batch(ids, name, undoManager: undoManager, change)
    }

    private func addTags(_ input: String) {
        let tags = input.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { !$0.isEmpty }
        guard !tags.isEmpty else { return }
        apply("Add Tags") { f in
            for t in tags where !f.tags.contains(t) { f.tags.append(t) }
            f.tags.sort()
        }
    }

    private func quickLog() {
        var log = PrintLog()
        log.date = printDate
        log.printer = UserDefaults.standard.string(forKey: "lastPrinter") ?? store.knownPrinters.first ?? ""
        log.material = UserDefaults.standard.string(forKey: "lastMaterial") ?? ""
        store.addLog(log, to: ids, undoManager: undoManager)
    }

    private func replaceNotes() {
        store.replaceNotes(notesDraft, on: ids, undoManager: undoManager)
        notesDraft = ""
    }

    private func applyProvenance() {
        let c = creator.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = license.trimmingCharacters(in: .whitespacesAndNewlines)
        let u = source.trimmingCharacters(in: .whitespacesAndNewlines)
        apply("Set Provenance") { f in
            if !c.isEmpty { f.creator = c }
            if !l.isEmpty { f.license = l }
            if !u.isEmpty { f.sourceURL = u }
        }
        creator = ""; license = ""; source = ""
    }
}

// MARK: - Idle

struct IdlePanel: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        let printed = store.files.filter { $0.printCount > 0 }.count
        let runs = store.files.reduce(0) { $0 + $1.printCount }
        VStack(spacing: 26) {
            Spacer()
            ScanSweep(label: "AWAITING SUBJECT SELECTION")
            VStack(alignment: .leading, spacing: 10) {
                Readout(label: "OBJECTS INDEXED", value: Fmt.number(store.files.count), color: Theme.amber)
                Readout(label: "OBJECTS PRINTED", value: Fmt.number(printed), color: Theme.cyan)
                Readout(label: "TOTAL PRINT RUNS", value: Fmt.number(runs))
                Readout(label: "LIBRARY MASS", value: Fmt.bytes(store.files.reduce(Int64(0)) { $0 + $1.fileSize }))
            }
            .frame(width: 220)
            Spacer()
            Text("SELECT · ⌘-CLICK MULTI · CLICK A FOLDER TO EDIT ITS FILES · DRAG ONTO A FOLDER TO RELOCATE")
                .hudLabel(Theme.textDim, size: 8)
                .multilineTextAlignment(.center)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }
}
