import Foundation
import AppKit
import CryptoKit
import UniformTypeIdentifiers

// MARK: - Shell

enum Shell {
    /// Runs a tool and returns stdout, or nil on a non-zero exit.
    static func run(_ executable: String, _ arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }
}

// MARK: - Zip (3MF files are zip containers)

enum Zip {
    static func list(_ url: URL) -> [String] {
        guard let data = Shell.run("/usr/bin/unzip", ["-Z1", url.path]) else { return [] }
        return String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline)
            .map(String.init)
    }

    static func read(_ url: URL, entry: String) -> Data? {
        // unzip treats [ ] as a character class; swap them for single-char wildcards.
        let pattern = entry.replacingOccurrences(of: "[", with: "?").replacingOccurrences(of: "]", with: "?")
        guard let data = Shell.run("/usr/bin/unzip", ["-p", url.path, pattern]), !data.isEmpty else { return nil }
        return data
    }
}

// MARK: - Regex helper (NSRegularExpression; named RX to avoid clashing with Swift's Regex)

enum RX {
    /// All matches, each as its capture groups (group 1…n).
    static func matches(_ pattern: String, _ text: String) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (1..<max(m.numberOfRanges, 1)).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }

    static func first(_ pattern: String, _ text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1 else { return nil }
        let r = m.range(at: 1)
        guard r.location != NSNotFound else { return nil }
        let value = ns.substring(with: r).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}

// MARK: - Fingerprints

enum FileHasher {
    /// SHA-256 over size + first 256 KB + last 256 KB. Fast enough for big STLs, and
    /// strong enough to re-link moved files and spot duplicates.
    static func fingerprint(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        var hasher = SHA256()
        withUnsafeBytes(of: size.littleEndian) { hasher.update(bufferPointer: $0) }
        let chunk = 262_144
        try? handle.seek(toOffset: 0)
        if let head = try? handle.read(upToCount: chunk) { hasher.update(data: head) }
        if size > UInt64(chunk * 2) {
            try? handle.seek(toOffset: size - UInt64(chunk))
            if let tail = try? handle.read(upToCount: chunk) { hasher.update(data: tail) }
        } else if let rest = try? handle.readToEnd() {
            hasher.update(data: rest)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Formatting

enum Fmt {
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd"
        return f
    }()

    private static let dateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd  HH:mm"
        return f
    }()

    static func date(_ d: Date) -> String { dateFormatter.string(from: d) }
    static func dateTime(_ d: Date) -> String { dateTimeFormatter.string(from: d) }

    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: n, countStyle: .file).uppercased()
    }

    static func duration(seconds: Int) -> String {
        let h = seconds / 3600, m = (seconds % 3600) / 60
        if h >= 24 { return "\(h / 24)D \(h % 24)H \(m)M" }
        return h > 0 ? "\(h)H \(m)M" : "\(m)M"
    }

    static func grams(_ g: Double) -> String { String(format: "%.1f G", g) }

    static func mm(_ v: Double) -> String { String(format: "%.1f", v) }

    static func number(_ n: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal)
    }

    /// "~/Prints/Camera/Lens Caps" → "…/Camera/Lens Caps"
    static func shortPath(_ path: String, keep: Int = 2) -> String {
        let home = NSHomeDirectory()
        let p: String = path.hasPrefix(home) ? "~" + String(path.dropFirst(home.count)) : path
        let parts = p.split(separator: "/")
        guard parts.count > keep + 1 else { return p }
        return "…/" + parts.suffix(keep).joined(separator: "/")
    }

    /// Parses "1d 2h 3m 4s" style strings.
    static func parseDuration(_ s: String) -> Int? {
        var total = 0
        for g in RX.matches(#"(\d+)\s*([dhms])"#, s) where g.count == 2 {
            guard let n = Int(g[0]) else { continue }
            switch g[1].lowercased() {
            case "d": total += n * 86_400
            case "h": total += n * 3_600
            case "m": total += n * 60
            default: total += n
            }
        }
        return total > 0 ? total : nil
    }

    static func decodeEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
    }
}

// MARK: - AppKit helpers

extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

enum FilePanels {
    static func chooseFolder(title: String, prompt: String, startingAt: URL? = nil, multiple: Bool = false) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = multiple
        if let startingAt { panel.directoryURL = startingAt }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseFile(title: String, startingAt: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let startingAt { panel.directoryURL = startingAt }
        return panel.runModal() == .OK ? panel.url : nil
    }

    static func save(title: String, name: String) -> URL? {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = name
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}

// MARK: - Concurrency limiter for thumbnail renders

actor AsyncLimiter {
    private let limit: Int
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        if running < limit {
            running += 1
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            running = max(0, running - 1)
        } else {
            waiters.removeFirst().resume()
        }
    }
}

// MARK: - Drag & drop

enum DropHelper {
    /// Loads file URLs from drop providers and calls back on the main queue.
    @discardableResult
    static func loadURLs(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var urls: [URL] = []
            func add(_ url: URL) { lock.lock(); urls.append(url); lock.unlock() }
        }
        let group = DispatchGroup()
        let box = Box()
        for provider in fileProviders {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                }
                if let url { box.add(url) }
            }
        }
        group.notify(queue: .main) { completion(box.urls) }
        return true
    }
}
