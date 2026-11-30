import Foundation

// MARK: - File kinds

enum FileKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case stl, threeMF, obj, step, gcode, ply, amf, scad, fusion, archive, other

    var id: String { rawValue }

    /// Every extension the scanner indexes.
    static let supportedExtensions: Set<String> = [
        "stl", "3mf", "gcode.3mf", "obj", "step", "stp", "gcode", "bgcode",
        "ply", "amf", "scad", "f3d", "f3z", "zip"
    ]

    init(ext: String) {
        switch ext {
        case "stl": self = .stl
        case "3mf", "gcode.3mf": self = .threeMF
        case "obj": self = .obj
        case "step", "stp": self = .step
        case "gcode", "bgcode": self = .gcode
        case "ply": self = .ply
        case "amf": self = .amf
        case "scad": self = .scad
        case "f3d", "f3z": self = .fusion
        case "zip": self = .archive
        default: self = .other
        }
    }

    /// Lower-cased extension, treating Bambu's ".gcode.3mf" as one extension.
    static func extensionOf(_ path: String) -> String {
        let lower = path.lowercased()
        if lower.hasSuffix(".gcode.3mf") { return "gcode.3mf" }
        return (lower as NSString).pathExtension
    }

    var label: String {
        switch self {
        case .stl: return "STL"
        case .threeMF: return "3MF"
        case .obj: return "OBJ"
        case .step: return "STEP"
        case .gcode: return "GCODE"
        case .ply: return "PLY"
        case .amf: return "AMF"
        case .scad: return "SCAD"
        case .fusion: return "FUSION"
        case .archive: return "ZIP"
        case .other: return "FILE"
        }
    }

    var symbol: String {
        switch self {
        case .stl, .amf: return "cube"
        case .threeMF: return "shippingbox"
        case .obj: return "cube.transparent"
        case .step: return "gearshape.2"
        case .gcode: return "printer"
        case .ply: return "circle.hexagongrid"
        case .scad: return "chevron.left.forwardslash.chevron.right"
        case .fusion: return "wrench.and.screwdriver"
        case .archive: return "archivebox"
        case .other: return "doc"
        }
    }

    /// Kinds the built-in 3D viewer can reconstruct.
    var hasMesh: Bool { [.stl, .threeMF, .obj, .ply].contains(self) }
}

// MARK: - Print status / results

enum PrintStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case unprinted, queued, printed, failed
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    var symbol: String {
        switch self {
        case .unprinted: return "circle.dashed"
        case .queued: return "hourglass"
        case .printed: return "checkmark.seal"
        case .failed: return "xmark.octagon"
        }
    }
}

enum PrintResult: String, Codable, CaseIterable, Identifiable, Sendable {
    case success, partial, failed, cancelled
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
}

// MARK: - Print log

struct PrintLog: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var date = Date()
    var printer = ""
    var material = ""
    var color = ""
    var durationMinutes: Int?
    var filamentGrams: Double?
    var result: PrintResult = .success
    var notes = ""
}

// MARK: - Extracted metadata

struct SlicerInfo: Codable, Hashable, Sendable {
    var estimatedSeconds: Int?
    var filamentGrams: Double?
    var printerModel: String?
    var layerHeight: Double?
    var plateCount: Int?

    var isEmpty: Bool {
        estimatedSeconds == nil && filamentGrams == nil && printerModel == nil && layerHeight == nil && plateCount == nil
    }
}

struct MeshStats: Codable, Hashable, Sendable {
    var triangles: Int
    var width: Double   // X
    var depth: Double   // Y (file space)
    var height: Double  // Z (file space)
}

// MARK: - Category / source / folders

struct Category: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var name: String
    var symbol: String = "folder"

    static let defaults: [Category] = [
        Category(name: "Functional", symbol: "gearshape"),
        Category(name: "Tools & Jigs", symbol: "wrench.adjustable"),
        Category(name: "Enclosures", symbol: "shippingbox"),
        Category(name: "Camera & Photo", symbol: "camera"),
        Category(name: "Decor", symbol: "sparkles"),
        Category(name: "Toys & Fidgets", symbol: "puzzlepiece"),
        Category(name: "Calibration", symbol: "ruler")
    ]
}

struct LibrarySource: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var path: String
    var addedDate = Date()
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var name: String { (path as NSString).lastPathComponent }
}

struct FolderNode: Identifiable, Hashable, Sendable {
    var id: String { path }
    let path: String
    let name: String
    var children: [FolderNode]?
    var fileCount: Int
}

// MARK: - Print file record

struct PrintFile: Identifiable, Codable, Hashable, Sendable {
    var id = UUID()
    var path: String
    var fileSize: Int64 = 0
    var modified: Date?
    var dateAdded = Date()
    var contentHash: String?
    var categoryID: UUID?
    var tags: [String] = []
    var notes = ""
    var title = ""
    var creator = ""
    var license = ""
    var sourceURL = ""
    var rating = 0
    var isFavorite = false
    var status: PrintStatus = .unprinted
    var printLogs: [PrintLog] = []
    var isMissing = false
    var metadataScanned = false
    var slicerInfo: SlicerInfo?
    var meshStats: MeshStats?
    var archiveEntries: [String]?

    var url: URL { URL(fileURLWithPath: path) }
    var fileName: String { (path as NSString).lastPathComponent }
    var fileExtension: String { FileKind.extensionOf(path) }
    var baseName: String {
        let ext = fileExtension
        let name = fileName
        guard !ext.isEmpty, name.count > ext.count + 1 else { return name }
        return String(name.dropLast(ext.count + 1))
    }
    var folderPath: String { (path as NSString).deletingLastPathComponent }
    var kind: FileKind { FileKind(ext: fileExtension) }
    var lastPrinted: Date? { printLogs.map(\.date).max() }
    var lastPrintedSort: Date { lastPrinted ?? .distantPast }
    var printCount: Int { printLogs.count }
    var displayName: String { title.isEmpty ? fileName : title }
}

extension PrintFile {
    /// Copies the user-editable metadata (not path, size or scan state) from another record.
    /// Used by batch undo so restoring notes never moves a file's path backwards.
    mutating func restoreMetadata(from old: PrintFile) {
        categoryID = old.categoryID
        tags = old.tags
        notes = old.notes
        title = old.title
        creator = old.creator
        license = old.license
        sourceURL = old.sourceURL
        rating = old.rating
        isFavorite = old.isFavorite
        status = old.status
        printLogs = old.printLogs
    }
}

// Decoder lives in an extension so the memberwise initializer is kept.
// Every field uses decodeIfPresent so older library files keep loading as fields are added.
extension PrintFile {
    enum CodingKeys: String, CodingKey {
        case id, path, fileSize, modified, dateAdded, contentHash, categoryID, tags, notes, title
        case creator, license, sourceURL, rating, isFavorite, status, printLogs, isMissing
        case metadataScanned, slicerInfo, meshStats, archiveEntries
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        path = try c.decode(String.self, forKey: .path)
        fileSize = try c.decodeIfPresent(Int64.self, forKey: .fileSize) ?? 0
        modified = try c.decodeIfPresent(Date.self, forKey: .modified)
        dateAdded = try c.decodeIfPresent(Date.self, forKey: .dateAdded) ?? Date()
        contentHash = try c.decodeIfPresent(String.self, forKey: .contentHash)
        categoryID = try c.decodeIfPresent(UUID.self, forKey: .categoryID)
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        creator = try c.decodeIfPresent(String.self, forKey: .creator) ?? ""
        license = try c.decodeIfPresent(String.self, forKey: .license) ?? ""
        sourceURL = try c.decodeIfPresent(String.self, forKey: .sourceURL) ?? ""
        rating = try c.decodeIfPresent(Int.self, forKey: .rating) ?? 0
        isFavorite = try c.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        status = try c.decodeIfPresent(PrintStatus.self, forKey: .status) ?? .unprinted
        printLogs = try c.decodeIfPresent([PrintLog].self, forKey: .printLogs) ?? []
        isMissing = try c.decodeIfPresent(Bool.self, forKey: .isMissing) ?? false
        metadataScanned = try c.decodeIfPresent(Bool.self, forKey: .metadataScanned) ?? false
        slicerInfo = try c.decodeIfPresent(SlicerInfo.self, forKey: .slicerInfo)
        meshStats = try c.decodeIfPresent(MeshStats.self, forKey: .meshStats)
        archiveEntries = try c.decodeIfPresent([String].self, forKey: .archiveEntries)
    }
}

// MARK: - Library file on disk

struct LibraryData: Codable, Sendable {
    var schemaVersion = 1
    var files: [PrintFile] = []
    var categories: [Category] = []
    var sources: [LibrarySource] = []
    var knownPrinters: [String] = []
    var knownMaterials: [String] = []
    var recentDestinations: [String] = []
}

extension LibraryData {
    enum CodingKeys: String, CodingKey {
        case schemaVersion, files, categories, sources, knownPrinters, knownMaterials, recentDestinations
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        files = try c.decodeIfPresent([PrintFile].self, forKey: .files) ?? []
        categories = try c.decodeIfPresent([Category].self, forKey: .categories) ?? []
        sources = try c.decodeIfPresent([LibrarySource].self, forKey: .sources) ?? []
        knownPrinters = try c.decodeIfPresent([String].self, forKey: .knownPrinters) ?? []
        knownMaterials = try c.decodeIfPresent([String].self, forKey: .knownMaterials) ?? []
        recentDestinations = try c.decodeIfPresent([String].self, forKey: .recentDestinations) ?? []
    }
}

// MARK: - Background job payloads

struct FileJob: Sendable {
    let id: UUID
    let url: URL
    let kind: FileKind
}

struct ScannedFile: Sendable {
    let path: String
    let size: Int64
    let modified: Date?
}

struct ScanResult: Sendable {
    let root: String
    let files: [ScannedFile]
    let tree: [FolderNode]
}

struct MovePair: Sendable {
    let from: URL
    let to: URL
}
