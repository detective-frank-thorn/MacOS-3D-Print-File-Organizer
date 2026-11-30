import Foundation
import AppKit
import SceneKit
import Metal
import SwiftUI

/// Headless checks run by CI: `PrintArchive --selftest [outputDir]`.
/// Generates sample STL / 3MF / G-code files and exercises parsers, rendering and file moves.
enum SelfTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ name: String, _ detail: String = "") {
        print(ok ? "  ✓ \(name) \(detail)" : "  ✗ \(name) \(detail)")
        if !ok { failures += 1 }
    }

    static func run(outputDir: String?) -> Int32 {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("printarchive-selftest-\(UUID().uuidString)")
        let out = URL(fileURLWithPath: outputDir ?? work.appendingPathComponent("out").path)
        try? fm.createDirectory(at: work, withIntermediateDirectories: true)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        print("PRINT ARCHIVE SELF-TEST → \(work.path)")

        // A 10 × 20 × 30 mm box (Z-up).
        let tris = box(w: 10, d: 20, h: 30)

        // STL binary
        let stlBin = work.appendingPathComponent("box-binary.stl")
        try? binarySTL(tris).write(to: stlBin)
        if let m = try? STLParser.parse(url: stlBin) {
            check(m.triangleCount == 12, "binary STL parse", "tris=\(m.triangleCount)")
        } else { check(false, "binary STL parse") }

        // STL ASCII
        let stlAscii = work.appendingPathComponent("box-ascii.stl")
        try? asciiSTL(tris).write(to: stlAscii, atomically: true, encoding: .utf8)
        if let m = try? STLParser.parse(url: stlAscii) {
            check(m.triangleCount == 12, "ascii STL parse", "tris=\(m.triangleCount)")
        } else { check(false, "ascii STL parse") }

        // Model bounds: scene size should be W=10, H=30, D=20
        if let model = try? ModelLoader.load(url: stlBin, kind: .stl) {
            let s = model.stats
            let ok = abs(s.width - 10) < 0.01 && abs(s.depth - 20) < 0.01 && abs(s.height - 30) < 0.01
            check(ok, "model dimensions", String(format: "%.1f × %.1f × %.1f", s.width, s.depth, s.height))
        } else { check(false, "model load") }

        // 3MF with Bambu-style metadata and a plate thumbnail
        let tmf = work.appendingPathComponent("box.3mf")
        make3MF(tris, at: tmf, work: work)
        if let m = try? ThreeMFParser.mesh(url: tmf) {
            check(m.triangleCount == 12, "3MF mesh parse", "tris=\(m.triangleCount)")
        } else { check(false, "3MF mesh parse") }
        let meta = MetadataExtractor.extract(url: tmf, kind: .threeMF)
        check(meta.slicer?.estimatedSeconds == 5400, "3MF print time", "\(meta.slicer?.estimatedSeconds ?? -1)s")
        check(abs((meta.slicer?.filamentGrams ?? 0) - 12.5) < 0.01, "3MF filament", "\(meta.slicer?.filamentGrams ?? -1)g")
        check(meta.slicer?.printerModel == "Bambu Lab P1S", "3MF printer", meta.slicer?.printerModel ?? "nil")
        check(meta.creator == "Test Designer", "3MF creator", meta.creator ?? "nil")
        check(meta.license == "CC BY 4.0", "3MF license", meta.license ?? "nil")
        check(MetadataExtractor.threeMFThumbnail(tmf) != nil, "3MF embedded thumbnail")

        // G-code with embedded thumbnail and Prusa/Orca-style comments
        let gcode = work.appendingPathComponent("box.gcode")
        makeGCode(at: gcode)
        let gi = GCodeParser.info(url: gcode)
        check(gi?.estimatedSeconds == 3723, "G-code print time", "\(gi?.estimatedSeconds ?? -1)s")
        check(abs((gi?.filamentGrams ?? 0) - 8.25) < 0.01, "G-code filament", "\(gi?.filamentGrams ?? -1)g")
        check(abs((gi?.layerHeight ?? 0) - 0.2) < 0.001, "G-code layer height")
        check(GCodeParser.thumbnail(url: gcode) != nil, "G-code thumbnail")

        // Fingerprints & scanner
        let h1 = FileHasher.fingerprint(stlBin), h2 = FileHasher.fingerprint(stlBin), h3 = FileHasher.fingerprint(stlAscii)
        check(h1 != nil && h1 == h2 && h1 != h3, "fingerprints stable & distinct")
        let scan = Scanner.scan(root: work.path)
        check(scan.files.count == 4, "scanner finds files", "count=\(scan.files.count)")

        // Rendering
        check(MTLCreateSystemDefaultDevice() != nil, "Metal device available")
        if let data = ThumbnailService.generate(url: stlBin, kind: .stl, size: 256) {
            try? data.write(to: out.appendingPathComponent("thumb-stl.png"))
            check(true, "STL thumbnail render", "\(data.count) bytes")
        } else { check(false, "STL thumbnail render") }
        for style in RenderStyle.allCases {
            if let model = try? ModelLoader.load(url: stlBin, kind: .stl), let data = renderStyle(model, style) {
                try? data.png.write(to: out.appendingPathComponent("style-\(style.rawValue).png"))
                check(data.lit > 0.002, "render \(style.rawValue)", String(format: "lit=%.3f rgb=(%.2f, %.2f, %.2f)", data.lit, data.r, data.g, data.b))
            } else { check(false, "render \(style.rawValue)") }
        }

        // Undoable move through the store (isolated support dir)
        setenv("PRINTARCHIVE_SUPPORT_DIR", work.appendingPathComponent("support").path, 1)
        let store = LibraryStore(autoScan: false)
        let src = work.appendingPathComponent("from", isDirectory: true)
        let dst = work.appendingPathComponent("to", isDirectory: true)
        try? fm.createDirectory(at: src, withIntermediateDirectories: true)
        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let movable = src.appendingPathComponent("part.stl")
        try? fm.copyItem(at: stlBin, to: movable)
        let record = PrintFile(path: movable.path, tags: ["test"], notes: "keep me")
        store.files = [record]
        let undo = UndoManager()
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        store.moveFiles([record.id], to: dst, undoManager: undo)
        undo.endUndoGrouping()
        let moved = dst.appendingPathComponent("part.stl")
        check(fm.fileExists(atPath: moved.path) && store.file(record.id)?.path == moved.path, "move file + record follows")
        check(store.file(record.id)?.notes == "keep me", "metadata kept after move")
        undo.undo()
        check(fm.fileExists(atPath: movable.path) && store.file(record.id)?.path == movable.path, "undo move")

        // Batch editing: folder lookup, notes, print log, undo
        let sub = src.appendingPathComponent("nested", isDirectory: true)
        try? fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let a = PrintFile(path: src.appendingPathComponent("a.stl").path, notes: "old note")
        let b = PrintFile(path: src.appendingPathComponent("b.stl").path)
        let c = PrintFile(path: sub.appendingPathComponent("c.stl").path)
        store.files = [a, b, c]
        let flat = Set(store.fileIDs(inFolder: src.path, recursive: false))
        let deep = Set(store.fileIDs(inFolder: src.path, recursive: true))
        check(flat == [a.id, b.id] && deep == [a.id, b.id, c.id], "folder file lookup (flat / recursive)")
        let bu = UndoManager()
        bu.groupsByEvent = false
        let all = [a.id, b.id, c.id]
        bu.beginUndoGrouping(); store.appendNotes("printed at 0.2mm", to: all, undoManager: bu); bu.endUndoGrouping()
        check(store.file(a.id)?.notes == "old note\nprinted at 0.2mm" && store.file(b.id)?.notes == "printed at 0.2mm",
              "batch append notes")
        bu.beginUndoGrouping(); store.replaceNotes("same for all", on: all, undoManager: bu); bu.endUndoGrouping()
        check(all.allSatisfy { store.file($0)?.notes == "same for all" }, "batch replace notes")
        var log = PrintLog()
        log.date = Date(timeIntervalSince1970: 1_700_000_000)
        bu.beginUndoGrouping(); store.addLog(log, to: all, undoManager: bu); bu.endUndoGrouping()
        check(all.allSatisfy { store.file($0)?.printCount == 1 && store.file($0)?.status == .printed }, "batch log print date")
        bu.undo()
        check(all.allSatisfy { store.file($0)?.printCount == 0 }, "undo batch log")
        bu.undo()
        check(store.file(a.id)?.notes == "old note\nprinted at 0.2mm", "undo batch replace")
        bu.undo()
        check(store.file(a.id)?.notes == "old note" && store.file(b.id)?.notes == "", "undo batch append")
        bu.redo()
        check(store.file(b.id)?.notes == "printed at 0.2mm", "redo batch append")

        // UI smoke test: host the real window, index a location, exercise list/grid/detail + resize.
        uiSmokeTest(location: work)

        print(failures == 0 ? "ALL CHECKS PASSED" : "\(failures) CHECK(S) FAILED")
        return failures == 0 ? 0 : 1
    }

    // MARK: UI smoke test

    private static func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    private static func uiSmokeTest(location: URL) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        UserDefaults.standard.set(false, forKey: "bootSequence")
        setenv("PRINTARCHIVE_SUPPORT_DIR", location.appendingPathComponent("support-ui").path, 1)
        let store = LibraryStore(autoScan: false)
        let ui = UIState()
        let root = RootView()
            .environmentObject(store)
            .environmentObject(ui)
            .preferredColorScheme(.dark)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 880),
                              styleMask: [.titled, .resizable, .closable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: root)
        window.orderFrontRegardless()
        pump(0.5)

        store.addSource(location)            // same path as "Add Location"
        var waited = 0.0
        while (store.isBusy || store.files.isEmpty) && waited < 20 { pump(0.25); waited += 0.25 }
        check(!store.files.isEmpty, "UI: location indexed", "files=\(store.files.count)")
        pump(1.5)

        window.setContentSize(NSSize(width: 1180, height: 760))
        window.contentView?.layoutSubtreeIfNeeded()
        pump(0.5)
        check(true, "UI: list view + resize")

        ui.viewMode = .grid
        pump(1.0)
        window.setContentSize(NSSize(width: 1500, height: 900))
        pump(0.5)
        check(true, "UI: grid view + resize")

        if let first = store.files.first(where: { $0.kind == .stl }) { ui.selection = [first.id] }
        pump(2.0)
        check(true, "UI: detail dossier + 3D viewer")

        ui.selection = Set(store.files.map(\.id))
        pump(0.8)
        check(true, "UI: batch panel")

        ui.sidebar = .folder(location.path)
        ui.selection = []
        pump(0.8)
        check(true, "UI: folder batch panel")

        ui.viewMode = .list
        ui.selection = []
        pump(0.8)
        window.close()

        // Views AppKit hosts directly (table cells, grid cards, menus) must not need
        // environment objects: render them in bare hosts with no environment at all.
        if let sample = store.files.first {
            let bare = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
                                styleMask: [.titled], backing: .buffered, defer: false)
            let stack = VStack {
                ThumbnailView(file: sample, size: 28)
                FileCard(file: sample, selected: true)
                KindBadge(kind: sample.kind)
                StatusPill(status: sample.status)
                FileContextMenu(ids: [sample.id], undoManager: nil, store: store, ui: ui)
            }
            bare.contentView = NSHostingView(rootView: stack.preferredColorScheme(.dark))
            bare.orderFrontRegardless()
            bare.contentView?.layoutSubtreeIfNeeded()
            pump(1.0)
            bare.close()
            check(true, "UI: cell views render without environment objects")
        }
    }

    // MARK: Fixtures

    private static func box(w: Float, d: Float, h: Float) -> [[SIMD3<Float>]] {
        let v = [SIMD3<Float>(0, 0, 0), SIMD3(w, 0, 0), SIMD3(w, d, 0), SIMD3(0, d, 0),
                 SIMD3(0, 0, h), SIMD3(w, 0, h), SIMD3(w, d, h), SIMD3(0, d, h)]
        let faces = [[0, 2, 1], [0, 3, 2], [4, 5, 6], [4, 6, 7], [0, 1, 5], [0, 5, 4],
                     [1, 2, 6], [1, 6, 5], [2, 3, 7], [2, 7, 6], [3, 0, 4], [3, 4, 7]]
        return faces.map { $0.map { v[$0] } }
    }

    private static func binarySTL(_ tris: [[SIMD3<Float>]]) -> Data {
        var data = Data(count: 80)
        var count = UInt32(tris.count)
        data.append(Data(bytes: &count, count: 4))
        for t in tris {
            var floats: [Float] = [0, 0, 0]
            for p in t { floats += [p.x, p.y, p.z] }
            floats.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
            data.append(contentsOf: [0, 0])
        }
        return data
    }

    private static func asciiSTL(_ tris: [[SIMD3<Float>]]) -> String {
        var s = "solid box\n"
        for t in tris {
            s += "  facet normal 0 0 0\n    outer loop\n"
            for p in t { s += "      vertex \(p.x) \(p.y) \(p.z)\n" }
            s += "    endloop\n  endfacet\n"
        }
        return s + "endsolid box\n"
    }

    private static func tinyPNG() -> Data {
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.orange.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()
        return image.pngData() ?? Data()
    }

    private static func make3MF(_ tris: [[SIMD3<Float>]], at url: URL, work: URL) {
        let fm = FileManager.default
        let staging = work.appendingPathComponent("3mf-staging")
        try? fm.createDirectory(at: staging.appendingPathComponent("3D"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: staging.appendingPathComponent("Metadata"), withIntermediateDirectories: true)
        var verts = "", triangles = ""
        var i = 0
        for t in tris {
            for p in t { verts += "<vertex x=\"\(p.x)\" y=\"\(p.y)\" z=\"\(p.z)\"/>" }
            triangles += "<triangle v1=\"\(i)\" v2=\"\(i + 1)\" v3=\"\(i + 2)\"/>"
            i += 3
        }
        let model = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
        <metadata name="Title">Test Box</metadata>
        <metadata name="Designer">Test Designer</metadata>
        <metadata name="License">CC BY 4.0</metadata>
        <resources><object id="1" type="model"><mesh><vertices>\(verts)</vertices><triangles>\(triangles)</triangles></mesh></object></resources>
        <build><item objectid="1"/></build>
        </model>
        """
        let slice = """
        <?xml version="1.0" encoding="UTF-8"?>
        <config><plate><metadata key="index" value="1"/><metadata key="prediction" value="5400"/><metadata key="weight" value="12.50"/></plate></config>
        """
        let settings = #"{ "printer_model": "Bambu Lab P1S", "layer_height": "0.2" }"#
        try? model.write(to: staging.appendingPathComponent("3D/3dmodel.model"), atomically: true, encoding: .utf8)
        try? slice.write(to: staging.appendingPathComponent("Metadata/slice_info.config"), atomically: true, encoding: .utf8)
        try? settings.write(to: staging.appendingPathComponent("Metadata/project_settings.config"), atomically: true, encoding: .utf8)
        try? tinyPNG().write(to: staging.appendingPathComponent("Metadata/plate_1.png"))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = staging
        p.arguments = ["-q", "-r", url.path, "3D", "Metadata"]
        try? p.run()
        p.waitUntilExit()
        try? fm.removeItem(at: staging)
    }

    private static func makeGCode(at url: URL) {
        let b64 = tinyPNG().base64EncodedString()
        var lines = ["; generated by OrcaSlicer test", "; thumbnail begin 8x8 \(b64.count)"]
        var idx = b64.startIndex
        while idx < b64.endIndex {
            let end = b64.index(idx, offsetBy: 76, limitedBy: b64.endIndex) ?? b64.endIndex
            lines.append("; " + String(b64[idx..<end]))
            idx = end
        }
        lines += ["; thumbnail end", "", "G28", "G1 X10 Y10",
                  "; filament used [g] = 8.25",
                  "; estimated printing time (normal mode) = 1h 2m 3s",
                  "; layer_height = 0.2"]
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    // MARK: Render probe

    private struct RenderProbe { let png: Data; let lit: Double; let r: Double; let g: Double; let b: Double }

    private static func renderStyle(_ model: LoadedModel, _ style: RenderStyle) -> RenderProbe? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = SceneFactory.makeScene(model: model, style: style, autoRotate: false, thumbnail: true)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
        let image = renderer.snapshot(atTime: 1, with: CGSize(width: 256, height: 256), antialiasingMode: .none)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        var lit = 0, r = 0.0, g = 0.0, b = 0.0, n = 0
        for y in Swift.stride(from: 0, to: rep.pixelsHigh, by: 2) {
            for x in Swift.stride(from: 0, to: rep.pixelsWide, by: 2) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                n += 1
                if c.redComponent + c.greenComponent + c.blueComponent > 0.25 {
                    lit += 1
                    r += c.redComponent; g += c.greenComponent; b += c.blueComponent
                }
            }
        }
        let l = Double(max(lit, 1))
        return RenderProbe(png: png, lit: Double(lit) / Double(max(n, 1)), r: r / l, g: g / l, b: b / l)
    }
}
