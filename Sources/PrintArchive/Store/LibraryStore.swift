import Foundation
import AppKit
import SwiftUI

/// Owns the library: records, categories, sources, scanning and every file operation.
/// All mutation happens on the main thread; heavy work runs in detached tasks.
final class LibraryStore: ObservableObject {
    @Published var files: [PrintFile] = [] {
        didSet { rebuildIndex(); scheduleSave() }
    }
    @Published var categories: [Category] = [] { didSet { scheduleSave() } }
    @Published var sources: [LibrarySource] = [] { didSet { scheduleSave() } }
    @Published var knownPrinters: [String] = [] { didSet { scheduleSave() } }
    @Published var knownMaterials: [String] = [] { didSet { scheduleSave() } }
    @Published var recentDestinations: [String] = [] { didSet { scheduleSave() } }
    @Published var folderTrees: [String: [FolderNode]] = [:]
    @Published var externalApps: [ExternalApp] = []

    @Published var isBusy = false
    @Published var activity = ""
    @Published var message: String?
    @Published var errorMessage: String?

    let thumbnails = ThumbnailService.shared
    let supportDir: URL
    private var storeURL: URL { supportDir.appendingPathComponent("library.json") }
    private var idIndex: [UUID: Int] = [:]
    private var newlyAdded = Set<UUID>()
    private var pendingRoots = Set<String>()
    private var saveWork: DispatchWorkItem?
    private var loading = false
    private let saveQueue = DispatchQueue(label: "printarchive.save", qos: .utility)

    init(autoScan: Bool = true) {
        let base: URL
        if let override = getenv("PRINTARCHIVE_SUPPORT_DIR").map({ String(cString: $0) }), !override.isEmpty {
            base = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("PrintArchive", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        supportDir = base
        load()
        externalApps = SlicerLauncher.installedApps()
        guard autoScan else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if UserDefaults.standard.object(forKey: "rescanOnLaunch") as? Bool ?? true {
                self.rescanAll()
            } else {
                self.rescan(roots: [], treesOnly: true)
            }
        }
    }

    // MARK: - Persistence

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private func load() {
        loading = true
        defer { loading = false }
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeURL.path) else {
            categories = Category.defaults
            return
        }
        do {
            let data = try Data(contentsOf: storeURL)
            let lib = try JSONDecoder().decode(LibraryData.self, from: data)
            apply(lib)
            // Keep one rolling copy of the last good library.
            try? data.write(to: supportDir.appendingPathComponent("library.previous.json"), options: .atomic)
        } catch {
            // Never overwrite a library we couldn't read: move it aside first.
            let stamp = Int(Date().timeIntervalSince1970)
            let aside = supportDir.appendingPathComponent("library.unreadable-\(stamp).json")
            try? fm.moveItem(at: storeURL, to: aside)
            errorMessage = "LIBRARY FILE UNREADABLE — SAVED ASIDE AS \(aside.lastPathComponent)"
            categories = Category.defaults
        }
    }

    func apply(_ lib: LibraryData) {
        files = lib.files
        categories = lib.categories
        sources = lib.sources
        knownPrinters = lib.knownPrinters
        knownMaterials = lib.knownMaterials
        recentDestinations = lib.recentDestinations
    }

    func snapshot() -> LibraryData {
        LibraryData(files: files, categories: categories, sources: sources,
                    knownPrinters: knownPrinters, knownMaterials: knownMaterials,
                    recentDestinations: recentDestinations)
    }

    private func scheduleSave() {
        guard !loading else { return }
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func saveNow() {
        let lib = snapshot()
        let url = storeURL
        saveQueue.async {
            guard let data = try? LibraryStore.encoder.encode(lib) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: - Lookup

    private func rebuildIndex() {
        var index: [UUID: Int] = [:]
        index.reserveCapacity(files.count)
        for (i, f) in files.enumerated() { index[f.id] = i }
        idIndex = index
    }

    func file(_ id: UUID) -> PrintFile? {
        guard let i = idIndex[id], i < files.count else { return nil }
        return files[i]
    }

    func update(_ file: PrintFile) {
        guard let i = idIndex[file.id], files[i] != file else { return }
        files[i] = file
    }

    func binding(_ id: UUID) -> Binding<PrintFile> {
        Binding(
            get: { [weak self] in self?.file(id) ?? PrintFile(path: "/") },
            set: { [weak self] in self?.update($0) }
        )
    }

    func mutate<C: Sequence>(_ ids: C, _ change: (inout PrintFile) -> Void) where C.Element == UUID {
        var copy = files
        var changed = false
        for id in ids {
            if let i = idIndex[id] {
                change(&copy[i])
                changed = true
            }
        }
        if changed { files = copy }
    }

    func categoryName(_ id: UUID?) -> String {
        guard let id, let c = categories.first(where: { $0.id == id }) else { return "—" }
        return c.name
    }

    struct TagCount: Hashable {
        let name: String
        let count: Int
    }

    var tagCounts: [TagCount] {
        var counts: [String: Int] = [:]
        for f in files { for t in f.tags { counts[t, default: 0] += 1 } }
        return counts.map { TagCount(name: $0.key, count: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var allTags: [String] { tagCounts.map(\.name) }

    var duplicateHashes: Set<String> {
        var counts: [String: Int] = [:]
        for f in files where !f.isMissing { if let h = f.contentHash { counts[h, default: 0] += 1 } }
        return Set(counts.filter { $0.value > 1 }.map(\.key))
    }

    func sourceRoot(for path: String) -> String? {
        sources.map(\.path).filter { path == $0 || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    func fileID(atPath path: String) -> UUID? {
        files.first(where: { $0.path == path })?.id
    }

    // MARK: - Sources

    func promptAddSource() {
        let urls = FilePanels.chooseFolder(title: "Add Locations to Index", prompt: "Index", multiple: true)
        urls.forEach { addSource($0) }
    }

    func addSource(_ url: URL) {
        let path = url.standardizedFileURL.path
        if sources.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) {
            message = "ALREADY INDEXED: \(url.lastPathComponent)"
            return
        }
        // A new parent folder absorbs any existing child sources.
        sources.removeAll { $0.path.hasPrefix(path + "/") }
        sources.append(LibrarySource(path: path))
        rescan(roots: [path])
    }

    func removeSource(_ source: LibrarySource) {
        let prefix = source.path + "/"
        files.removeAll { $0.path.hasPrefix(prefix) }
        sources.removeAll { $0.id == source.id }
        folderTrees[source.path] = nil
        message = "LOCATION REMOVED FROM INDEX (FILES UNTOUCHED)"
    }

    // MARK: - Scanning

    func rescanAll() {
        rescan(roots: sources.map(\.path))
    }

    /// Walks the given roots, merges results, fingerprints new files, re-links moved
    /// files and extracts slicer metadata. Safe to call while busy: roots are queued.
    func rescan(roots: [String], treesOnly: Bool = false) {
        let roots = treesOnly ? sources.map(\.path) : roots
        guard !roots.isEmpty else { return }
        if isBusy {
            pendingRoots.formUnion(roots)
            return
        }
        isBusy = true
        activity = treesOnly ? "MAPPING LOCATIONS" : "SCANNING \(roots.count) LOCATION\(roots.count == 1 ? "" : "S")"
        Task.detached(priority: .userInitiated) {
            let results = roots.map { Scanner.scan(root: $0) }
            await MainActor.run {
                for r in results {
                    if treesOnly { self.folderTrees[r.root] = r.tree } else { self.merge(r) }
                }
                self.activity = "FINGERPRINTING"
            }
            if !treesOnly {
                await self.fingerprintPending()
                await MainActor.run { self.activity = "READING SLICER DATA" }
                await self.extractMetadataPending()
            }
            await MainActor.run {
                self.isBusy = false
                self.activity = ""
                if !self.pendingRoots.isEmpty {
                    let next = Array(self.pendingRoots)
                    self.pendingRoots.removeAll()
                    self.rescan(roots: next)
                }
            }
        }
    }

    private func merge(_ result: ScanResult) {
        let prefix = result.root.hasSuffix("/") ? result.root : result.root + "/"
        var copy = files
        var byPath: [String: Int] = [:]
        for (i, f) in copy.enumerated() { byPath[f.path] = i }
        let found = Set(result.files.map(\.path))

        for i in copy.indices where copy[i].path.hasPrefix(prefix) {
            copy[i].isMissing = !found.contains(copy[i].path)
        }
        var added = 0
        for scanned in result.files {
            if let i = byPath[scanned.path] {
                if Self.datesDiffer(copy[i].modified, scanned.modified) || copy[i].fileSize != scanned.size {
                    copy[i].modified = scanned.modified
                    copy[i].fileSize = scanned.size
                    copy[i].contentHash = nil
                    copy[i].metadataScanned = false
                    copy[i].meshStats = nil
                }
                copy[i].isMissing = false
            } else {
                let record = PrintFile(path: scanned.path, fileSize: scanned.size, modified: scanned.modified)
                newlyAdded.insert(record.id)
                copy.append(record)
                added += 1
            }
        }
        files = copy
        folderTrees[result.root] = result.tree
        if added > 0 { message = "INTAKE: \(added) NEW OBJECT\(added == 1 ? "" : "S")" }
    }

    private static func datesDiffer(_ a: Date?, _ b: Date?) -> Bool {
        switch (a, b) {
        case (nil, nil): return false
        case let (x?, y?): return abs(x.timeIntervalSince(y)) > 1
        default: return true
        }
    }

    private func fingerprintPending() async {
        let jobs: [FileJob] = await MainActor.run {
            self.files.filter { $0.contentHash == nil && !$0.isMissing }
                .map { FileJob(id: $0.id, url: $0.url, kind: $0.kind) }
        }
        var results: [UUID: String] = [:]
        for job in jobs {
            if let h = FileHasher.fingerprint(job.url) { results[job.id] = h }
        }
        let finalResults = results
        await MainActor.run {
            if !finalResults.isEmpty {
                self.mutate(finalResults.keys) { f in f.contentHash = finalResults[f.id] }
            }
            self.relinkMoved()
        }
    }

    /// A missing record whose fingerprint matches a newly found file was moved or
    /// renamed outside the app: keep the old record (tags, notes, logs) at the new path.
    private func relinkMoved() {
        defer { newlyAdded.removeAll() }
        let missing = files.filter { $0.isMissing && $0.contentHash != nil }
        guard !missing.isEmpty, !newlyAdded.isEmpty else { return }
        var missingByHash: [String: [PrintFile]] = Dictionary(grouping: missing, by: { $0.contentHash ?? "" })
        var copy = files
        var removeIDs = Set<UUID>()
        var byID: [UUID: Int] = [:]
        for (i, f) in copy.enumerated() { byID[f.id] = i }
        for fresh in files where newlyAdded.contains(fresh.id) {
            guard let h = fresh.contentHash, var candidates = missingByHash[h], !candidates.isEmpty else { continue }
            let old = candidates.removeFirst()
            missingByHash[h] = candidates
            guard let oi = byID[old.id] else { continue }
            copy[oi].path = fresh.path
            copy[oi].isMissing = false
            copy[oi].fileSize = fresh.fileSize
            copy[oi].modified = fresh.modified
            removeIDs.insert(fresh.id)
        }
        guard !removeIDs.isEmpty else { return }
        copy.removeAll { removeIDs.contains($0.id) }
        files = copy
        message = "RE-LINKED \(removeIDs.count) MOVED OBJECT\(removeIDs.count == 1 ? "" : "S")"
    }

    private func extractMetadataPending() async {
        let jobs: [FileJob] = await MainActor.run {
            self.files.filter {
                !$0.metadataScanned && !$0.isMissing && [.threeMF, .gcode, .archive].contains($0.kind)
            }.map { FileJob(id: $0.id, url: $0.url, kind: $0.kind) }
        }
        guard !jobs.isEmpty else { return }
        var results: [UUID: ExtractedMetadata] = [:]
        for job in jobs { results[job.id] = MetadataExtractor.extract(url: job.url, kind: job.kind) }
        let finalResults = results
        await MainActor.run {
            self.mutate(finalResults.keys) { f in
                guard let m = finalResults[f.id] else { return }
                f.metadataScanned = true
                f.slicerInfo = m.slicer
                f.archiveEntries = m.archiveEntries
                if f.title.isEmpty, let t = m.title { f.title = t }
                if f.creator.isEmpty, let c = m.creator { f.creator = c }
                if f.license.isEmpty, let l = m.license { f.license = l }
            }
        }
    }

    func setMeshStats(_ id: UUID, _ stats: MeshStats) {
        guard let f = file(id), f.meshStats != stats else { return }
        mutate([id]) { $0.meshStats = stats }
    }

    // MARK: - File operations (undoable)

    /// Moves items on disk, keeps records pointed at the new paths, and registers
    /// the inverse with the window's undo manager so ⌘Z puts everything back.
    @discardableResult
    private func perform(_ pairs: [MovePair], actionName: String, undoManager: UndoManager?) -> Int {
        let fm = FileManager.default
        var done: [MovePair] = []
        for pair in pairs {
            do {
                try fm.createDirectory(at: pair.to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fm.moveItem(at: pair.from, to: pair.to)
                updatePaths(from: pair.from.path, to: pair.to.path)
                done.append(pair)
            } catch {
                errorMessage = "MOVE FAILED: \(pair.from.lastPathComponent) — \(error.localizedDescription)"
            }
        }
        if !done.isEmpty, let undoManager {
            let inverse = done.reversed().map { MovePair(from: $0.to, to: $0.from) }
            undoManager.registerUndo(withTarget: self) { store in
                store.perform(inverse, actionName: actionName, undoManager: undoManager)
                store.rescanAffected(inverse)
            }
            undoManager.setActionName(actionName)
        }
        return done.count
    }

    private func updatePaths(from old: String, to new: String) {
        let oldPrefix = old + "/"
        var copy = files
        var changed = false
        for i in copy.indices {
            let p = copy[i].path
            if p == old {
                copy[i].path = new
                changed = true
            } else if p.hasPrefix(oldPrefix) {
                copy[i].path = new + "/" + String(p.dropFirst(oldPrefix.count))
                changed = true
            }
        }
        if changed { files = copy }

        var srcs = sources
        var srcChanged = false
        for i in srcs.indices {
            let p = srcs[i].path
            if p == old {
                srcs[i].path = new
                srcChanged = true
            } else if p.hasPrefix(oldPrefix) {
                srcs[i].path = new + "/" + String(p.dropFirst(oldPrefix.count))
                srcChanged = true
            }
        }
        if srcChanged {
            for s in sources where s.path == old || s.path.hasPrefix(oldPrefix) { folderTrees[s.path] = nil }
            sources = srcs
        }
    }

    private func rescanAffected(_ pairs: [MovePair]) {
        var roots = Set<String>()
        for p in pairs {
            if let r = sourceRoot(for: p.from.path) { roots.insert(r) }
            if let r = sourceRoot(for: p.to.path) { roots.insert(r) }
        }
        rescan(roots: Array(roots))
    }

    func uniqueDestination(name: String, in folder: URL, reserved: inout Set<String>) -> URL {
        let fm = FileManager.default
        var candidate = folder.appendingPathComponent(name)
        if !fm.fileExists(atPath: candidate.path) && !reserved.contains(candidate.path) {
            reserved.insert(candidate.path)
            return candidate
        }
        let ext = FileKind.extensionOf(name)
        let base = ext.isEmpty ? name : String(name.dropLast(ext.count + 1))
        var n = 2
        repeat {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        } while fm.fileExists(atPath: candidate.path) || reserved.contains(candidate.path)
        reserved.insert(candidate.path)
        return candidate
    }

    /// Files sharing the base name in the same folder ("benchy.stl" → "benchy.3mf", "benchy.png").
    func companions(of url: URL) -> [URL] {
        let folder = url.deletingLastPathComponent()
        let ext = FileKind.extensionOf(url.lastPathComponent)
        let base = String(url.lastPathComponent.dropLast(ext.isEmpty ? 0 : ext.count + 1)).lowercased()
        guard let items = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        return items.filter { item in
            guard item.path != url.path else { return false }
            let iext = FileKind.extensionOf(item.lastPathComponent)
            let ibase = String(item.lastPathComponent.dropLast(iext.isEmpty ? 0 : iext.count + 1)).lowercased()
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: item.path, isDirectory: &isDir)
            return ibase == base && !isDir.boolValue
        }
    }

    func moveFiles(_ ids: [UUID], to folder: URL, undoManager: UndoManager?) {
        let includeCompanions = UserDefaults.standard.bool(forKey: "moveCompanions")
        var pairs: [MovePair] = []
        var seen = Set<String>()
        var reserved = Set<String>()
        for id in ids {
            guard let f = file(id), !f.isMissing else { continue }
            var urls = [f.url]
            if includeCompanions { urls += companions(of: f.url) }
            for u in urls where !seen.contains(u.path) {
                seen.insert(u.path)
                if u.deletingLastPathComponent().standardizedFileURL.path == folder.standardizedFileURL.path { continue }
                let dest = uniqueDestination(name: u.lastPathComponent, in: folder, reserved: &reserved)
                pairs.append(MovePair(from: u, to: dest))
            }
        }
        guard !pairs.isEmpty else {
            message = "NOTHING TO MOVE"
            return
        }
        let n = perform(pairs, actionName: "Move \(pairs.count) Item\(pairs.count == 1 ? "" : "s")", undoManager: undoManager)
        if n > 0 {
            noteDestination(folder.path)
            message = "RELOCATED \(n) ITEM\(n == 1 ? "" : "S") → \(folder.lastPathComponent.uppercased())"
            if sourceRoot(for: folder.path) == nil {
                message = (message ?? "") + "  (OUTSIDE INDEXED LOCATIONS)"
            }
        }
        rescanAffected(pairs)
    }

    func promptMoveFiles(_ ids: [UUID], undoManager: UndoManager?) {
        let start = ids.first.flatMap { file($0) }.map { URL(fileURLWithPath: $0.folderPath) }
        guard let dest = FilePanels.chooseFolder(title: "Move \(ids.count) Object(s) To…", prompt: "Move Here", startingAt: start).first else { return }
        moveFiles(ids, to: dest, undoManager: undoManager)
    }

    private func noteDestination(_ path: String) {
        var recents = recentDestinations.filter { $0 != path }
        recents.insert(path, at: 0)
        recentDestinations = Array(recents.prefix(8))
    }

    func rename(_ id: UUID, to newName: String, undoManager: UndoManager?) {
        guard let f = file(id) else { return }
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != f.fileName, !name.contains("/") else { return }
        let dest = f.url.deletingLastPathComponent().appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: dest.path) else {
            errorMessage = "A FILE NAMED \(name) ALREADY EXISTS"
            return
        }
        let pair = MovePair(from: f.url, to: dest)
        perform([pair], actionName: "Rename", undoManager: undoManager)
        rescanAffected([pair])
    }

    func moveFolder(_ folder: URL, into destination: URL, undoManager: UndoManager?) {
        let src = folder.standardizedFileURL.path
        let dst = destination.standardizedFileURL.path
        guard dst != src, !dst.hasPrefix(src + "/") else {
            errorMessage = "CANNOT MOVE A FOLDER INTO ITSELF"
            return
        }
        guard (src as NSString).deletingLastPathComponent != dst else { return }
        var reserved = Set<String>()
        let target = uniqueDestination(name: folder.lastPathComponent, in: destination, reserved: &reserved)
        let pair = MovePair(from: folder, to: target)
        if perform([pair], actionName: "Move Folder", undoManager: undoManager) > 0 {
            noteDestination(dst)
            message = "FOLDER RELOCATED → \(target.path)"
        }
        rescanAffected([pair])
    }

    func renameFolder(_ folder: URL, to newName: String, undoManager: UndoManager?) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.contains("/"), name != folder.lastPathComponent else { return }
        let dest = folder.deletingLastPathComponent().appendingPathComponent(name)
        guard !FileManager.default.fileExists(atPath: dest.path) else {
            errorMessage = "A FOLDER NAMED \(name) ALREADY EXISTS"
            return
        }
        let pair = MovePair(from: folder, to: dest)
        perform([pair], actionName: "Rename Folder", undoManager: undoManager)
        rescanAffected([pair])
    }

    func createFolder(named name: String, in parent: URL) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.contains("/") else { return }
        do {
            try FileManager.default.createDirectory(at: parent.appendingPathComponent(clean), withIntermediateDirectories: false)
            message = "FOLDER CREATED: \(clean.uppercased())"
            if let root = sourceRoot(for: parent.path) { rescan(roots: [root]) }
        } catch {
            errorMessage = "COULD NOT CREATE FOLDER — \(error.localizedDescription)"
        }
    }

    /// Drop handler for sidebar folders: indexed files move; files from elsewhere are copied in.
    func handleDrop(_ urls: [URL], onto folder: URL, undoManager: UndoManager?) {
        var ids: [UUID] = []
        var folders: [URL] = []
        var external: [URL] = []
        for u in urls {
            if let id = fileID(atPath: u.path) {
                ids.append(id)
            } else if sourceRoot(for: u.path) != nil {
                var isDir: ObjCBool = false
                FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir)
                if isDir.boolValue { folders.append(u) } else { external.append(u) }
            } else {
                external.append(u)
            }
        }
        if !ids.isEmpty { moveFiles(ids, to: folder, undoManager: undoManager) }
        for f in folders { moveFolder(f, into: folder, undoManager: undoManager) }
        if !external.isEmpty { importCopies(external, into: folder) }
    }

    func importCopies(_ urls: [URL], into folder: URL) {
        var reserved = Set<String>()
        var copied = 0
        for u in urls {
            let dest = uniqueDestination(name: u.lastPathComponent, in: folder, reserved: &reserved)
            do {
                try FileManager.default.copyItem(at: u, to: dest)
                copied += 1
            } catch {
                errorMessage = "COPY FAILED: \(u.lastPathComponent) — \(error.localizedDescription)"
            }
        }
        if copied > 0 { message = "COPIED \(copied) ITEM\(copied == 1 ? "" : "S") INTO \(folder.lastPathComponent.uppercased())" }
        if let root = sourceRoot(for: folder.path) { rescan(roots: [root]) }
    }

    func trash(_ ids: [UUID], undoManager: UndoManager?) {
        var trashed: [(record: PrintFile, trashURL: URL)] = []
        for id in ids {
            guard let f = file(id) else { continue }
            var resulting: NSURL?
            do {
                try FileManager.default.trashItem(at: f.url, resultingItemURL: &resulting)
                if let r = resulting as URL? { trashed.append((f, r)) }
            } catch {
                errorMessage = "TRASH FAILED: \(f.fileName) — \(error.localizedDescription)"
            }
        }
        guard !trashed.isEmpty else { return }
        let removed = Set(trashed.map { $0.record.id })
        let trashedItems = trashed
        files.removeAll { removed.contains($0.id) }
        message = "\(trashed.count) OBJECT\(trashed.count == 1 ? "" : "S") MOVED TO TRASH"
        undoManager?.registerUndo(withTarget: self) { store in
            var restored: [PrintFile] = []
            for item in trashedItems {
                do {
                    try FileManager.default.moveItem(at: item.trashURL, to: item.record.url)
                    restored.append(item.record)
                } catch {
                    store.errorMessage = "RESTORE FAILED: \(item.record.fileName)"
                }
            }
            store.files.append(contentsOf: restored)
        }
        undoManager?.setActionName("Move to Trash")
    }

    func removeFromLibrary(_ ids: [UUID]) {
        let set = Set(ids)
        files.removeAll { set.contains($0.id) }
    }

    func locate(_ id: UUID) {
        guard let f = file(id), let url = FilePanels.chooseFile(title: "Locate \(f.fileName)") else { return }
        mutate([id]) {
            $0.path = url.path
            $0.isMissing = false
            $0.contentHash = nil
            $0.metadataScanned = false
        }
        if sourceRoot(for: url.path) == nil {
            message = "RE-LINKED (NOTE: FILE IS OUTSIDE INDEXED LOCATIONS)"
        }
    }

    // MARK: - Opening

    var defaultApp: ExternalApp? {
        guard let path = UserDefaults.standard.string(forKey: "defaultAppPath"), !path.isEmpty else { return nil }
        return externalApps.first { $0.url.path == path }
    }

    func open(_ ids: [UUID], with app: ExternalApp? = nil) {
        let urls = ids.compactMap { file($0) }.filter { !$0.isMissing }.map(\.url)
        SlicerLauncher.open(urls, with: app ?? defaultApp)
    }

    func reveal(_ ids: [UUID]) {
        let urls = ids.compactMap { file($0) }.map(\.url)
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPaths(_ ids: [UUID]) {
        let text = ids.compactMap { file($0)?.path }.joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "PATH COPIED"
    }

    // MARK: - Batch editing (undoable)

    /// Files inside a folder, optionally including subfolders.
    func fileIDs(inFolder path: String, recursive: Bool) -> [UUID] {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        return files.filter { f in
            guard f.path.hasPrefix(prefix) else { return false }
            return recursive || !f.path.dropFirst(prefix.count).contains("/")
        }.map(\.id)
    }

    /// Applies `change` to every file and registers an undo that restores their metadata.
    func batch(_ ids: [UUID], _ actionName: String, undoManager: UndoManager?, _ change: (inout PrintFile) -> Void) {
        let before = ids.compactMap { file($0) }
        guard !before.isEmpty else { return }
        mutate(ids, change)
        registerRestore(before, actionName: actionName, undoManager: undoManager)
        message = "\(actionName.uppercased()) → \(before.count) OBJECT\(before.count == 1 ? "" : "S")"
    }

    private func registerRestore(_ records: [PrintFile], actionName: String, undoManager: UndoManager?) {
        guard let undoManager, !records.isEmpty else { return }
        undoManager.registerUndo(withTarget: self) { store in
            let current = records.compactMap { store.file($0.id) }
            let byID = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            store.mutate(records.map(\.id)) { f in
                if let old = byID[f.id] { f.restoreMetadata(from: old) }
            }
            store.registerRestore(current, actionName: actionName, undoManager: undoManager)
        }
        undoManager.setActionName(actionName)
    }

    func appendNotes(_ text: String, to ids: [UUID], undoManager: UndoManager?) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        batch(ids, "Append Notes", undoManager: undoManager) { f in
            f.notes = f.notes.isEmpty ? clean : f.notes + "\n" + clean
        }
    }

    func replaceNotes(_ text: String, on ids: [UUID], undoManager: UndoManager?) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        batch(ids, clean.isEmpty ? "Clear Notes" : "Replace Notes", undoManager: undoManager) { $0.notes = clean }
    }

    // MARK: - Classification

    func setCategory(_ ids: [UUID], _ category: UUID?) { mutate(ids) { $0.categoryID = category } }
    func setStatus(_ ids: [UUID], _ status: PrintStatus) { mutate(ids) { $0.status = status } }

    func toggleFavorite(_ ids: [UUID]) {
        let allFav = ids.compactMap { file($0) }.allSatisfy(\.isFavorite)
        mutate(ids) { $0.isFavorite = !allFav }
    }

    func addTag(_ tag: String, to ids: [UUID]) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty else { return }
        mutate(ids) { f in if !f.tags.contains(clean) { f.tags.append(clean); f.tags.sort() } }
    }

    func removeTag(_ tag: String, from ids: [UUID]) {
        mutate(ids) { $0.tags.removeAll { $0 == tag } }
    }

    func renameTag(_ old: String, to new: String) {
        let clean = new.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !clean.isEmpty, clean != old else { return }
        mutate(files.filter { $0.tags.contains(old) }.map(\.id)) { f in
            f.tags.removeAll { $0 == old }
            if !f.tags.contains(clean) { f.tags.append(clean); f.tags.sort() }
        }
    }

    func deleteTag(_ tag: String) {
        mutate(files.filter { $0.tags.contains(tag) }.map(\.id)) { $0.tags.removeAll { $0 == tag } }
    }

    @discardableResult
    func addCategory(_ name: String, symbol: String = "folder") -> Category? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let c = Category(name: clean, symbol: symbol)
        categories.append(c)
        return c
    }

    func renameCategory(_ id: UUID, to name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let i = categories.firstIndex(where: { $0.id == id }) else { return }
        categories[i].name = clean
    }

    func deleteCategory(_ id: UUID) {
        mutate(files.filter { $0.categoryID == id }.map(\.id)) { $0.categoryID = nil }
        categories.removeAll { $0.id == id }
    }

    // MARK: - Print logs

    func addLog(_ log: PrintLog, to ids: [UUID], undoManager: UndoManager? = nil) {
        let before = ids.compactMap { file($0) }
        defer { registerRestore(before, actionName: "Log Print Run", undoManager: undoManager) }
        mutate(ids) { f in
            var entry = log
            entry.id = UUID()
            f.printLogs.append(entry)
            f.printLogs.sort { $0.date > $1.date }
            switch log.result {
            case .success, .partial: f.status = .printed
            case .failed: f.status = f.printLogs.contains { $0.result == .success } ? .printed : .failed
            case .cancelled: break
            }
        }
        if !log.printer.isEmpty && !knownPrinters.contains(log.printer) { knownPrinters.append(log.printer) }
        if !log.material.isEmpty && !knownMaterials.contains(log.material) { knownMaterials.append(log.material) }
        message = ids.count == 1 ? "PRINT RUN LOGGED" : "PRINT RUN LOGGED FOR \(ids.count) OBJECTS"
    }

    func deleteLog(_ logID: UUID, from fileID: UUID) {
        mutate([fileID]) { $0.printLogs.removeAll { $0.id == logID } }
    }

    // MARK: - Finder tags

    func writeFinderTags(_ ids: [UUID]) {
        var count = 0
        for f in ids.compactMap({ file($0) }) where !f.isMissing {
            do {
                try (f.url as NSURL).setResourceValue(f.tags, forKey: .tagNamesKey)
                count += 1
            } catch {
                errorMessage = "FINDER TAG WRITE FAILED: \(f.fileName)"
            }
        }
        message = "FINDER TAGS WRITTEN TO \(count) FILE\(count == 1 ? "" : "S")"
    }

    func importFinderTags(_ ids: [UUID]) {
        mutate(ids) { f in
            guard let tags = try? f.url.resourceValues(forKeys: [.tagNamesKey]).tagNames else { return }
            for t in tags.map({ $0.lowercased() }) where !f.tags.contains(t) { f.tags.append(t) }
            f.tags.sort()
        }
        message = "FINDER TAGS IMPORTED"
    }
}
