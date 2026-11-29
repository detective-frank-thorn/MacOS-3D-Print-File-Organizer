import Foundation
import AppKit

enum Exporter {
    static func exportCSV(store: LibraryStore, ids: [UUID]? = nil) {
        guard let url = FilePanels.save(title: "Export Library as CSV", name: "print-archive-\(Fmt.date(Date())).csv") else { return }
        let rows = ids.map { $0.compactMap { store.file($0) } } ?? store.files
        var lines = [[
            "name", "title", "path", "type", "size_bytes", "category", "tags", "status", "favorite", "rating",
            "print_count", "last_printed", "est_minutes", "filament_g", "creator", "license", "source_url", "notes"
        ].joined(separator: ",")]
        for f in rows {
            let fields: [String] = [
                f.fileName, f.title, f.path, f.fileExtension, String(f.fileSize),
                store.categoryName(f.categoryID).replacingOccurrences(of: "—", with: ""),
                f.tags.joined(separator: "; "), f.status.rawValue, f.isFavorite ? "yes" : "no", String(f.rating),
                String(f.printCount), f.lastPrinted.map(Fmt.date) ?? "",
                f.slicerInfo?.estimatedSeconds.map { String($0 / 60) } ?? "",
                f.slicerInfo?.filamentGrams.map { String(format: "%.1f", $0) } ?? "",
                f.creator, f.license, f.sourceURL, f.notes
            ]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            store.message = "EXPORTED \(rows.count) RECORDS → \(url.lastPathComponent)"
        } catch {
            store.errorMessage = "CSV EXPORT FAILED — \(error.localizedDescription)"
        }
    }

    static func exportPrintHistory(store: LibraryStore) {
        guard let url = FilePanels.save(title: "Export Print History", name: "print-history-\(Fmt.date(Date())).csv") else { return }
        var lines = ["date,file,printer,material,color,minutes,filament_g,result,notes"]
        let entries = store.files.flatMap { f in f.printLogs.map { (f, $0) } }.sorted { $0.1.date > $1.1.date }
        for (f, log) in entries {
            let fields: [String] = [
                Fmt.dateTime(log.date), f.fileName, log.printer, log.material, log.color,
                log.durationMinutes.map { String($0) } ?? "",
                log.filamentGrams.map { String(format: "%.1f", $0) } ?? "",
                log.result.rawValue, log.notes
            ]
            lines.append(fields.map(csvEscape).joined(separator: ","))
        }
        do {
            try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            store.message = "EXPORTED \(entries.count) PRINT RUNS"
        } catch {
            store.errorMessage = "EXPORT FAILED — \(error.localizedDescription)"
        }
    }

    static func backup(store: LibraryStore) {
        guard let url = FilePanels.save(title: "Back Up Library", name: "print-archive-backup-\(Fmt.date(Date())).json") else { return }
        do {
            let data = try LibraryStore.encoder.encode(store.snapshot())
            try data.write(to: url, options: .atomic)
            store.message = "LIBRARY BACKED UP → \(url.lastPathComponent)"
        } catch {
            store.errorMessage = "BACKUP FAILED — \(error.localizedDescription)"
        }
    }

    static func restore(store: LibraryStore) {
        guard let url = FilePanels.chooseFile(title: "Restore Library From Backup") else { return }
        let alert = NSAlert()
        alert.messageText = "Replace the current library?"
        alert.informativeText = "Tags, notes, categories and print logs will be replaced with the contents of \(url.lastPathComponent). Files on disk are not touched."
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let lib = try JSONDecoder().decode(LibraryData.self, from: Data(contentsOf: url))
            store.apply(lib)
            store.message = "LIBRARY RESTORED — \(lib.files.count) RECORDS"
            store.rescanAll()
        } catch {
            store.errorMessage = "RESTORE FAILED — \(error.localizedDescription)"
        }
    }

    private static func csvEscape(_ s: String) -> String {
        guard s.contains(",") || s.contains("\"") || s.contains("\n") else { return s }
        return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}

// MARK: - Filtering / search

enum FilterEngine {
    /// Search syntax: free words match name, title, tags, notes, creator and category.
    /// Tokens narrow further: tag:bracket type:stl cat:tools status:printed creator:name is:fav is:missing
    static func apply(store: LibraryStore, ui: UIState) -> [PrintFile] {
        let dupes = ui.sidebar == .duplicates ? store.duplicateHashes : []
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let categoryNames = Dictionary(uniqueKeysWithValues: store.categories.map { ($0.id, $0.name.lowercased()) })
        let tokens = ui.search.lowercased().split(separator: " ").map(String.init)

        let filtered = store.files.filter { f in
            switch ui.sidebar ?? .all {
            case .all: break
            case .favorites: guard f.isFavorite else { return false }
            case .recent: guard f.dateAdded >= weekAgo else { return false }
            case .missing: guard f.isMissing else { return false }
            case .duplicates: guard let h = f.contentHash, dupes.contains(h) else { return false }
            case .status(let s): guard f.status == s else { return false }
            case .category(let id): guard f.categoryID == id else { return false }
            case .tag(let t): guard f.tags.contains(t) else { return false }
            case .folder(let p): guard f.path.hasPrefix(p + "/") else { return false }
            }
            if let k = ui.kindFilter, f.kind != k { return false }
            let cat = f.categoryID.flatMap { categoryNames[$0] } ?? ""
            for token in tokens where !matches(token: token, file: f, category: cat) { return false }
            return true
        }

        if ui.sidebar == .duplicates {
            return filtered.sorted {
                ($0.contentHash ?? "", $0.path) < ($1.contentHash ?? "", $1.path)
            }
        }
        return filtered.sorted(using: ui.sortOrder)
    }

    private static func matches(token: String, file f: PrintFile, category: String) -> Bool {
        if let colon = token.firstIndex(of: ":"), colon != token.startIndex {
            let key = String(token[..<colon])
            let value = String(token[token.index(after: colon)...])
            guard !value.isEmpty else { return true }
            switch key {
            case "tag": return f.tags.contains { $0.contains(value) }
            case "type", "ext": return f.fileExtension.contains(value) || f.kind.label.lowercased() == value
            case "cat", "category": return category.contains(value)
            case "status": return f.status.rawValue.hasPrefix(value)
            case "creator", "by": return f.creator.lowercased().contains(value)
            case "in", "folder": return f.folderPath.lowercased().contains(value)
            case "is":
                switch value {
                case "fav", "favorite", "favourite": return f.isFavorite
                case "missing": return f.isMissing
                case "printed": return f.printCount > 0
                case "unprinted": return f.printCount == 0
                default: return true
                }
            default: break
            }
        }
        return f.fileName.lowercased().contains(token)
            || f.title.lowercased().contains(token)
            || f.tags.contains { $0.contains(token) }
            || f.notes.lowercased().contains(token)
            || f.creator.lowercased().contains(token)
            || category.contains(token)
    }
}
