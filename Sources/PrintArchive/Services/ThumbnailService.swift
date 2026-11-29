import Foundation
import AppKit
import QuickLookThumbnailing

/// Memory + disk thumbnail cache. Renders meshes with SceneKit, pulls embedded
/// previews out of 3MF / G-code / zip files, and falls back to Quick Look.
final class ThumbnailService {
    /// One cache for the whole app, reachable from views AppKit hosts directly
    /// (table cells, menus) where SwiftUI environment objects may be absent.
    static let shared = ThumbnailService()

    private let memory = NSCache<NSString, NSImage>()
    private let limiter = AsyncLimiter(limit: 3)
    let cacheDir: URL

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        cacheDir = caches.appendingPathComponent("PrintArchive/Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        memory.countLimit = 600
    }

    func key(for file: PrintFile) -> String {
        "\(file.id.uuidString)-\(Int(file.modified?.timeIntervalSince1970 ?? 0))"
    }

    func cached(_ file: PrintFile) -> NSImage? {
        memory.object(forKey: key(for: file) as NSString)
    }

    @MainActor
    func thumbnail(for file: PrintFile) async -> NSImage? {
        let k = key(for: file)
        if let image = memory.object(forKey: k as NSString) { return image }
        let diskURL = cacheDir.appendingPathComponent(k + ".png")
        if let image = NSImage(contentsOf: diskURL) {
            memory.setObject(image, forKey: k as NSString)
            return image
        }
        guard !file.isMissing else { return nil }

        await limiter.acquire()
        let url = file.url
        let kind = file.kind
        var data = await Task.detached(priority: .utility) {
            ThumbnailService.generate(url: url, kind: kind, size: 512)
        }.value
        await limiter.release()

        if data == nil { data = await quickLook(url) }
        guard let data, let image = NSImage(data: data) else { return nil }
        memory.setObject(image, forKey: k as NSString)
        let png = image.pngData() ?? data
        try? png.write(to: diskURL, options: .atomic)
        return image
    }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: cacheDir)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    func diskUsage() -> Int64 {
        guard let items = try? FileManager.default.contentsOfDirectory(at: cacheDir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return items.reduce(Int64(0)) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: Generation (background)

    static func generate(url: URL, kind: FileKind, size: CGFloat) -> Data? {
        switch kind {
        case .threeMF:
            if let d = MetadataExtractor.threeMFThumbnail(url) { return d }
            return renderMesh(url: url, kind: kind, size: size)
        case .gcode:
            return GCodeParser.thumbnail(url: url)
        case .stl, .obj, .ply:
            return renderMesh(url: url, kind: kind, size: size)
        case .archive:
            if let d = MetadataExtractor.archiveImage(url) { return d }
            if let found = MetadataExtractor.archiveMesh(url) {
                let (tmp, innerKind) = found
                defer { try? FileManager.default.removeItem(at: tmp) }
                return renderMesh(url: tmp, kind: innerKind, size: size)
            }
            return nil
        default:
            return nil
        }
    }

    private static func renderMesh(url: URL, kind: FileKind, size: CGFloat) -> Data? {
        guard let model = try? ModelLoader.load(url: url, kind: kind) else { return nil }
        return SceneFactory.renderThumbnail(model, size: size)
    }

    private func quickLook(_ url: URL) async -> Data? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: 512, height: 512),
            scale: 2,
            representationTypes: .thumbnail
        )
        do {
            let rep = try await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            return rep.nsImage.pngData()
        } catch {
            return nil
        }
    }
}

// MARK: - External apps (slicers, CAD)

struct ExternalApp: Identifiable, Hashable {
    var id: String { url.path }
    let name: String
    let url: URL
}

enum SlicerLauncher {
    private static let keywords = [
        "bambu studio", "orcaslicer", "orca slicer", "prusaslicer", "superslicer", "cura",
        "creality print", "elegoo", "flashprint", "ideamaker", "simplify3d", "chitubox",
        "lychee", "anycubic", "luban", "fusion", "blender", "meshmixer", "freecad",
        "openscad", "shapr3d", "plasticity", "preform", "snapmaker"
    ]

    static func installedApps() -> [ExternalApp] {
        let dirs = ["/Applications", NSHomeDirectory() + "/Applications"]
        var found: [ExternalApp] = []
        for dir in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let name = String(item.dropLast(4))
                let lower = name.lowercased()
                if keywords.contains(where: { lower.contains($0) }) {
                    found.append(ExternalApp(name: name, url: URL(fileURLWithPath: dir).appendingPathComponent(item)))
                }
            }
        }
        return found.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func open(_ urls: [URL], with app: ExternalApp?) {
        guard !urls.isEmpty else { return }
        if let app {
            NSWorkspace.shared.open(urls, withApplicationAt: app.url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
        } else {
            urls.forEach { NSWorkspace.shared.open($0) }
        }
    }
}
