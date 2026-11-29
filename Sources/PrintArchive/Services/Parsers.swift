import Foundation
import AppKit
import simd

enum LoaderError: LocalizedError {
    case unsupported, empty, unreadable

    var errorDescription: String? {
        switch self {
        case .unsupported: return "FORMAT NOT SUPPORTED BY VIEWER"
        case .empty: return "NO GEOMETRY FOUND"
        case .unreadable: return "FILE COULD NOT BE READ"
        }
    }
}

/// Triangle soup: every three positions form one triangle.
struct Mesh {
    var positions: [SIMD3<Float>]
    var triangleCount: Int { positions.count / 3 }
}

// MARK: - STL

enum STLParser {
    static func parse(url: URL) throws -> Mesh {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw LoaderError.unreadable }
        let mesh = isBinary(data) ? parseBinary(data) : try parseASCII(data)
        guard mesh.triangleCount > 0 else { throw LoaderError.empty }
        return mesh
    }

    static func isBinary(_ data: Data) -> Bool {
        guard data.count >= 84 else { return false }
        let count = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 80, as: UInt32.self) }
        if 84 + Int(count) * 50 == data.count { return true }
        let head = String(decoding: data.prefix(5), as: UTF8.self).lowercased()
        return head != "solid"
    }

    static func parseBinary(_ data: Data) -> Mesh {
        let declared = data.withUnsafeBytes { Int($0.loadUnaligned(fromByteOffset: 80, as: UInt32.self)) }
        let count = min(declared, (data.count - 84) / 50)
        var positions = [SIMD3<Float>]()
        positions.reserveCapacity(count * 3)
        data.withUnsafeBytes { raw in
            for t in 0..<count {
                let base = 84 + t * 50 + 12 // skip the facet normal; we recompute
                for v in 0..<3 {
                    let o = base + v * 12
                    positions.append(SIMD3<Float>(
                        raw.loadUnaligned(fromByteOffset: o, as: Float.self),
                        raw.loadUnaligned(fromByteOffset: o + 4, as: Float.self),
                        raw.loadUnaligned(fromByteOffset: o + 8, as: Float.self)
                    ))
                }
            }
        }
        return Mesh(positions: positions)
    }

    static func parseASCII(_ data: Data) throws -> Mesh {
        let text = String(decoding: data, as: UTF8.self)
        var positions = [SIMD3<Float>]()
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
            guard trimmed.hasPrefix("vertex") else { continue }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 4, let x = Float(parts[1]), let y = Float(parts[2]), let z = Float(parts[3]) {
                positions.append(SIMD3<Float>(x, y, z))
            }
        }
        positions.removeLast(positions.count % 3)
        guard !positions.isEmpty else { throw LoaderError.empty }
        return Mesh(positions: positions)
    }
}

// MARK: - 3MF mesh

enum ThreeMFParser {
    static func mesh(url: URL) throws -> Mesh {
        let entries = Zip.list(url).filter { $0.lowercased().hasSuffix(".model") }
        var positions = [SIMD3<Float>]()
        for entry in entries {
            guard let data = Zip.read(url, entry: entry) else { continue }
            positions += ModelXMLParser().parse(data)
        }
        guard !positions.isEmpty else { throw LoaderError.empty }
        return Mesh(positions: positions)
    }
}

/// Streams <vertex>/<triangle> elements out of a 3MF .model document.
/// Component/build transforms are not applied (preview only).
final class ModelXMLParser: NSObject, XMLParserDelegate {
    private var vertices: [SIMD3<Float>] = []
    private var output: [SIMD3<Float>] = []

    func parse(_ data: Data) -> [SIMD3<Float>] {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
        return output
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = elementName.split(separator: ":").last.map(String.init) ?? elementName
        switch name {
        case "mesh":
            vertices.removeAll(keepingCapacity: true)
        case "vertex":
            if let x = attributeDict["x"].flatMap({ Float($0) }),
               let y = attributeDict["y"].flatMap({ Float($0) }),
               let z = attributeDict["z"].flatMap({ Float($0) }) {
                vertices.append(SIMD3<Float>(x, y, z))
            }
        case "triangle":
            if let a = attributeDict["v1"].flatMap({ Int($0) }),
               let b = attributeDict["v2"].flatMap({ Int($0) }),
               let c = attributeDict["v3"].flatMap({ Int($0) }),
               a < vertices.count, b < vertices.count, c < vertices.count {
                output.append(vertices[a])
                output.append(vertices[b])
                output.append(vertices[c])
            }
        default:
            break
        }
    }
}

// MARK: - G-code

enum GCodeParser {
    private static func headAndTail(_ url: URL, head: Int = 1_500_000, tail: Int = 400_000) -> (String, String)? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let headData = (try? handle.read(upToCount: head)) ?? Data()
        let size = (try? handle.seekToEnd()) ?? 0
        var tailData = Data()
        if size > UInt64(head) {
            let start = max(UInt64(head), size - UInt64(min(UInt64(tail), size)))
            try? handle.seek(toOffset: start)
            tailData = (try? handle.readToEnd()) ?? Data()
        }
        return (String(decoding: headData, as: UTF8.self), String(decoding: tailData, as: UTF8.self))
    }

    /// Largest embedded PNG/JPG thumbnail (PrusaSlicer, OrcaSlicer, Bambu Studio, Cura w/ plugin).
    static func thumbnail(url: URL) -> Data? {
        guard url.pathExtension.lowercased() == "gcode", let parts = headAndTail(url) else { return nil }
        let head = parts.0
        var best: (pixels: Int, data: Data)?
        var collecting = false
        var skip = false
        var pixels = 0
        var buffer = ""
        for raw in head.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix(";") else {
                if collecting { collecting = false }
                continue
            }
            let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
            let lower = body.lowercased()
            if lower.hasPrefix("thumbnail") && lower.contains(" begin") {
                collecting = true
                skip = lower.hasPrefix("thumbnail_qoi")
                buffer = ""
                let dims = RX.matches(#"(\d+)x(\d+)"#, body).first ?? []
                pixels = dims.count == 2 ? (Int(dims[0]) ?? 0) * (Int(dims[1]) ?? 0) : 0
            } else if lower.hasPrefix("thumbnail") && lower.contains(" end") {
                collecting = false
                if !skip, let data = Data(base64Encoded: buffer, options: .ignoreUnknownCharacters),
                   NSImage(data: data) != nil, pixels >= (best?.pixels ?? -1) {
                    best = (pixels, data)
                }
            } else if collecting {
                buffer += body
            }
        }
        return best?.data
    }

    static func info(url: URL) -> SlicerInfo? {
        guard url.pathExtension.lowercased() == "gcode", let parts = headAndTail(url) else { return nil }
        let text = parts.0 + "\n" + parts.1
        var info = SlicerInfo()

        let timePatterns = [
            #"total estimated time:\s*([0-9dhms ]+)"#,
            #"estimated printing time \(normal mode\)\s*=\s*([0-9dhms ]+)"#,
            #"estimated printing time\s*=\s*([0-9dhms ]+)"#
        ]
        for p in timePatterns {
            if let t = RX.first(p, text), let secs = Fmt.parseDuration(t) {
                info.estimatedSeconds = secs
                break
            }
        }
        if info.estimatedSeconds == nil, let t = RX.first(#";TIME:(\d+)"#, text), let secs = Int(t) {
            info.estimatedSeconds = secs
        }

        let gramPatterns = [
            #"total filament weight \[g\]\s*[:=]\s*([\d.]+)"#,
            #"total filament used \[g\]\s*=\s*([\d.]+)"#,
            #"filament used \[g\]\s*=\s*([\d.]+)"#
        ]
        for p in gramPatterns {
            if let g = RX.first(p, text), let v = Double(g) {
                info.filamentGrams = v
                break
            }
        }

        info.printerModel = RX.first(#"printer_model\s*=\s*([^\n;]+)"#, text)
            ?? RX.first(#"printer_settings_id\s*=\s*([^\n;]+)"#, text)
            ?? RX.first(#";MACHINE_NAME:([^\n]+)"#, text)
        if let lh = RX.first(#"\blayer_height\s*=\s*([\d.]+)"#, text) ?? RX.first(#";Layer height:\s*([\d.]+)"#, text) {
            info.layerHeight = Double(lh)
        }
        return info.isEmpty ? nil : info
    }
}

// MARK: - Metadata extraction (runs during scans)

struct ExtractedMetadata: Sendable {
    var slicer: SlicerInfo?
    var title: String?
    var creator: String?
    var license: String?
    var archiveEntries: [String]?
}

enum MetadataExtractor {
    static func extract(url: URL, kind: FileKind) -> ExtractedMetadata {
        switch kind {
        case .threeMF: return threeMF(url)
        case .gcode: return ExtractedMetadata(slicer: GCodeParser.info(url: url))
        case .archive:
            let entries = Zip.list(url).filter {
                !$0.hasPrefix("__MACOSX") && !$0.hasSuffix("/") &&
                (FileKind.supportedExtensions.contains(FileKind.extensionOf($0)) ||
                 ["png", "jpg", "jpeg", "pdf", "txt", "md"].contains(FileKind.extensionOf($0)))
            }
            return ExtractedMetadata(archiveEntries: entries)
        default:
            return ExtractedMetadata()
        }
    }

    private static func threeMF(_ url: URL) -> ExtractedMetadata {
        let entries = Zip.list(url)
        func entry(_ match: (String) -> Bool) -> String? { entries.first { match($0.lowercased()) } }
        var info = SlicerInfo()
        var meta = ExtractedMetadata()

        // Bambu Studio / OrcaSlicer sliced projects
        if let e = entry({ $0 == "metadata/slice_info.config" }), let d = Zip.read(url, entry: e) {
            let s = String(decoding: d, as: UTF8.self)
            let predictions = RX.matches(#"key="prediction"\s+value="(\d+)""#, s).compactMap { Int($0.first ?? "") }
            if !predictions.isEmpty { info.estimatedSeconds = predictions.reduce(0, +) }
            let weights = RX.matches(#"key="weight"\s+value="([\d.]+)""#, s).compactMap { Double($0.first ?? "") }
            if !weights.isEmpty { info.filamentGrams = weights.reduce(0, +) }
            let plates = s.components(separatedBy: "<plate>").count - 1
            if plates > 0 { info.plateCount = plates }
        }
        if let e = entry({ $0 == "metadata/project_settings.config" }), let d = Zip.read(url, entry: e) {
            let s = String(decoding: d.prefix(3_000_000), as: UTF8.self)
            info.printerModel = RX.first(#""printer_model"\s*:\s*"([^"]+)""#, s)
            if let lh = RX.first(#""layer_height"\s*:\s*"?([\d.]+)"#, s) { info.layerHeight = Double(lh) }
        }
        // PrusaSlicer projects
        if let e = entry({ $0.hasSuffix("slic3r_pe.config") || $0.hasSuffix("prusaslicer.config") }),
           let d = Zip.read(url, entry: e) {
            let s = String(decoding: d, as: UTF8.self)
            if info.printerModel == nil { info.printerModel = RX.first(#"; printer_model\s*=\s*([^\n]+)"#, s) }
            if info.layerHeight == nil, let lh = RX.first(#"; layer_height\s*=\s*([\d.]+)"#, s) { info.layerHeight = Double(lh) }
        }
        if info.plateCount == nil {
            let plates = entries.filter { RX.first(#"^metadata/plate_(\d+)\.png$"#, $0.lowercased()) != nil }.count
            if plates > 1 { info.plateCount = plates }
        }

        // Model-level metadata (MakerWorld / Printables exports put designer & license here)
        if let e = entry({ $0 == "3d/3dmodel.model" }), let d = Zip.read(url, entry: e) {
            let s = String(decoding: d.prefix(300_000), as: UTF8.self)
            meta.title = RX.first(#"<metadata name="Title"[^>]*>([^<]+)<"#, s).map(Fmt.decodeEntities)
            meta.creator = RX.first(#"<metadata name="(?:Designer|Author|Creator|Copyright)"[^>]*>([^<]+)<"#, s).map(Fmt.decodeEntities)
            meta.license = RX.first(#"<metadata name="(?:License|LicenseTerms)"[^>]*>([^<]+)<"#, s).map(Fmt.decodeEntities)
        }
        meta.slicer = info.isEmpty ? nil : info
        return meta
    }

    /// Best preview image inside a 3MF (plate render or embedded thumbnail).
    static func threeMFThumbnail(_ url: URL) -> Data? {
        let entries = Zip.list(url)
        let lower = Dictionary(entries.map { ($0.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let preferred = [
            "metadata/plate_1.png", "metadata/thumbnail.png", "thumbnails/thumbnail.png",
            "metadata/plate_1_small.png", "metadata/top_1.png"
        ]
        for p in preferred {
            if let real = lower[p], let d = Zip.read(url, entry: real) { return d }
        }
        if let any = entries.first(where: {
            let l = $0.lowercased()
            return (l.hasSuffix(".png") || l.hasSuffix(".jpg")) && (l.hasPrefix("metadata/") || l.hasPrefix("thumbnails/"))
        }) {
            return Zip.read(url, entry: any)
        }
        return nil
    }

    /// First image bundled in a downloaded .zip (most model sites include renders).
    static func archiveImage(_ url: URL) -> Data? {
        let entries = Zip.list(url).filter { !$0.hasPrefix("__MACOSX") }
        guard let img = entries.first(where: {
            let l = $0.lowercased()
            return l.hasSuffix(".png") || l.hasSuffix(".jpg") || l.hasSuffix(".jpeg")
        }) else { return nil }
        return Zip.read(url, entry: img)
    }

    /// First mesh in a zip, extracted to a temp file for rendering.
    static func archiveMesh(_ url: URL) -> (URL, FileKind)? {
        let entries = Zip.list(url).filter { !$0.hasPrefix("__MACOSX") }
        guard let entry = entries.first(where: { ["stl", "3mf", "obj"].contains(FileKind.extensionOf($0)) }),
              let data = Zip.read(url, entry: entry), data.count < 150_000_000 else { return nil }
        let ext = FileKind.extensionOf(entry)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + ext)
        do { try data.write(to: tmp) } catch { return nil }
        return (tmp, FileKind(ext: ext))
    }
}

// MARK: - Folder scanner

enum Scanner {
    static func scan(root: String) -> ScanResult {
        let rootURL = URL(fileURLWithPath: root, isDirectory: true)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .fileSizeKey, .contentModificationDateKey]
        var files: [ScannedFile] = []
        var dirs: [String] = []
        guard let enumerator = FileManager.default.enumerator(
            at: rootURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else {
            return ScanResult(root: root, files: [], tree: [])
        }
        let keySet = Set(keys)
        while let url = enumerator.nextObject() as? URL {
            let values = try? url.resourceValues(forKeys: keySet)
            if values?.isDirectory == true {
                if values?.isPackage != true { dirs.append(url.path) }
                continue
            }
            let ext = FileKind.extensionOf(url.path)
            guard FileKind.supportedExtensions.contains(ext) else { continue }
            files.append(ScannedFile(
                path: url.path,
                size: Int64(values?.fileSize ?? 0),
                modified: values?.contentModificationDate
            ))
        }
        return ScanResult(root: root, files: files, tree: buildTree(root: root, dirs: dirs, files: files))
    }

    static func buildTree(root: String, dirs: [String], files: [ScannedFile]) -> [FolderNode] {
        var counts: [String: Int] = [:]
        for f in files { counts[(f.path as NSString).deletingLastPathComponent, default: 0] += 1 }
        var childrenOf: [String: [String]] = [:]
        for d in dirs { childrenOf[(d as NSString).deletingLastPathComponent, default: []].append(d) }

        func node(_ path: String) -> FolderNode {
            let kids = (childrenOf[path] ?? [])
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { node($0) }
            let total = (counts[path] ?? 0) + kids.reduce(0) { $0 + $1.fileCount }
            return FolderNode(path: path, name: (path as NSString).lastPathComponent,
                              children: kids.isEmpty ? nil : kids, fileCount: total)
        }
        return [node(root)]
    }
}
