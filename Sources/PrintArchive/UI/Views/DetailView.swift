import SwiftUI
import AppKit

struct DetailView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState

    var body: some View {
        let ids = ui.selection.filter { store.file($0) != nil }
        Group {
            if ids.count == 1, let id = ids.first {
                FileDossier(id: id).id(id)
            } else if ids.count > 1 {
                BatchPanel(ids: Array(ids))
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

// MARK: - Batch panel

struct BatchPanel: View {
    let ids: [UUID]
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.undoManager) private var undoManager
    @State private var newTag = ""

    var body: some View {
        let files = ids.compactMap { store.file($0) }
        let commonTags = files.dropFirst().reduce(Set(files.first?.tags ?? [])) { $0.intersection($1.tags) }
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BATCH OPERATION").hudLabel(Theme.textDim, size: 8)
                    Text("\(files.count) OBJECTS SELECTED")
                        .font(Theme.mono(15, .bold))
                        .foregroundStyle(Theme.amber)
                        .glow(Theme.amber, radius: 6)
                    Text(Fmt.bytes(files.reduce(Int64(0)) { $0 + $1.fileSize }) + " TOTAL")
                        .hudLabel(Theme.cyan, size: 9)
                }

                // contact sheet
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54), spacing: 4)], spacing: 4) {
                    ForEach(files.prefix(24)) { f in
                        ThumbnailView(file: f, size: 54)
                            .background(Theme.void)
                            .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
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

                HUDPanel(title: "CLASSIFY") {
                    VStack(alignment: .leading, spacing: 8) {
                        Menu("SET CATEGORY") {
                            Button("None") { store.setCategory(ids, nil) }
                            ForEach(store.categories) { c in Button(c.name) { store.setCategory(ids, c.id) } }
                        }
                        .fixedSize()
                        Menu("SET STATUS") {
                            ForEach(PrintStatus.allCases) { s in Button(s.label) { store.setStatus(ids, s) } }
                        }
                        .fixedSize()
                        Button(files.allSatisfy(\.isFavorite) ? "REMOVE FAVORITE" : "MARK FAVORITE") { store.toggleFavorite(ids) }
                            .buttonStyle(HUDButtonStyle())
                    }
                }

                HUDPanel(title: "TAGS", accent: Theme.cyan) {
                    VStack(alignment: .leading, spacing: 8) {
                        if !commonTags.isEmpty {
                            Text("SHARED BY ALL").hudLabel(Theme.textDim, size: 8)
                            FlowLayout(spacing: 6) {
                                ForEach(commonTags.sorted(), id: \.self) { t in
                                    TagChip(tag: t) { store.removeTag(t, from: ids) }
                                }
                            }
                        }
                        HUDTextField(placeholder: "ADD TAG TO ALL + RETURN", text: $newTag, symbol: "tag") {
                            for t in newTag.split(separator: ",") { store.addTag(String(t), to: ids) }
                            newTag = ""
                        }
                    }
                }

                HUDPanel(title: "PRINT LOG") {
                    Button("+ LOG RUN FOR ALL \(files.count)") { ui.logRequest = LogRequest(fileIDs: ids) }
                        .buttonStyle(HUDButtonStyle(color: Theme.cyan))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 30)
            .padding(.bottom, 20)
        }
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
            Text("SELECT · ⌘-CLICK MULTI · DRAG ONTO A FOLDER TO RELOCATE")
                .hudLabel(Theme.textDim, size: 8)
                .multilineTextAlignment(.center)
                .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }
}
