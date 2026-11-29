import Foundation
import AppKit
import SceneKit
import SceneKit.ModelIO
import ModelIO
import Metal
import simd

enum RenderStyle: String, CaseIterable, Identifiable {
    case hologram, solid, wireframe
    var id: String { rawValue }
    var label: String {
        switch self {
        case .hologram: return "HOLO"
        case .solid: return "SOLID"
        case .wireframe: return "WIRE"
        }
    }
}

/// A model ready for SceneKit. `size` is in scene space (x = width, y = height, z = depth).
final class LoadedModel {
    let node: SCNNode
    let triangles: Int
    let size: SIMD3<Float>

    init(node: SCNNode, triangles: Int, size: SIMD3<Float>) {
        self.node = node
        self.triangles = triangles
        self.size = size
    }

    var stats: MeshStats {
        MeshStats(triangles: triangles, width: Double(size.x), depth: Double(size.z), height: Double(size.y))
    }
}

enum ModelLoader {
    static func load(url: URL, kind: FileKind) throws -> LoadedModel {
        switch kind {
        case .stl: return build(mesh: try STLParser.parse(url: url), zUp: true)
        case .threeMF: return build(mesh: try ThreeMFParser.mesh(url: url), zUp: true)
        case .obj, .ply: return try loadViaModelIO(url: url)
        default: throw LoaderError.unsupported
        }
    }

    static func build(mesh: Mesh, zUp: Bool) -> LoadedModel {
        let geometryNode = SCNNode(geometry: geometry(mesh))
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for p in mesh.positions {
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        if zUp {
            // Print files are Z-up; SceneKit is Y-up. Rotating -90° about X maps (x, y, z) → (x, z, -y).
            geometryNode.eulerAngles.x = -CGFloat.pi / 2
            let sceneLo = SIMD3<Float>(lo.x, lo.z, -hi.y)
            let sceneHi = SIMD3<Float>(hi.x, hi.z, -lo.y)
            lo = sceneLo
            hi = sceneHi
        }
        return normalized(inner: geometryNode, lo: lo, hi: hi, triangles: mesh.triangleCount)
    }

    static func loadViaModelIO(url: URL) throws -> LoadedModel {
        let asset = MDLAsset(url: url)
        let scene = SCNScene(mdlAsset: asset)
        let inner = SCNNode()
        for child in scene.rootNode.childNodes {
            child.removeFromParentNode()
            inner.addChildNode(child)
        }
        var triangles = 0
        inner.enumerateHierarchy { node, _ in
            node.geometry?.elements.forEach { triangles += $0.primitiveCount }
        }
        guard triangles > 0 else { throw LoaderError.empty }
        let box = asset.boundingBox
        return normalized(inner: inner, lo: box.minBounds, hi: box.maxBounds, triangles: triangles)
    }

    /// Wraps `inner` so the model sits centred on the floor at the origin.
    /// `lo`/`hi` are the model's bounds in scene (Y-up) space.
    private static func normalized(inner: SCNNode, lo: SIMD3<Float>, hi: SIMD3<Float>, triangles: Int) -> LoadedModel {
        let wrapper = SCNNode()
        wrapper.addChildNode(inner)
        let cx = (lo.x + hi.x) / 2
        let cz = (lo.z + hi.z) / 2
        inner.position = SCNVector3(CGFloat(-cx), CGFloat(-lo.y), CGFloat(-cz))
        let size = simd_max(hi - lo, SIMD3<Float>(repeating: 0))
        return LoadedModel(node: wrapper, triangles: triangles, size: size)
    }

    static func geometry(_ mesh: Mesh) -> SCNGeometry {
        let n = mesh.positions.count
        var normals = [SIMD3<Float>](repeating: .zero, count: n)
        var i = 0
        while i + 2 < n {
            let a = mesh.positions[i], b = mesh.positions[i + 1], c = mesh.positions[i + 2]
            var normal = simd_cross(b - a, c - a)
            let len = simd_length(normal)
            if len > 0 { normal /= len }
            normals[i] = normal
            normals[i + 1] = normal
            normals[i + 2] = normal
            i += 3
        }
        let stride = MemoryLayout<SIMD3<Float>>.stride
        let vertexData = mesh.positions.withUnsafeBufferPointer { Data(buffer: $0) }
        let normalData = normals.withUnsafeBufferPointer { Data(buffer: $0) }
        let vertexSource = SCNGeometrySource(data: vertexData, semantic: .vertex, vectorCount: n,
                                             usesFloatComponents: true, componentsPerVector: 3,
                                             bytesPerComponent: 4, dataOffset: 0, dataStride: stride)
        let normalSource = SCNGeometrySource(data: normalData, semantic: .normal, vectorCount: n,
                                             usesFloatComponents: true, componentsPerVector: 3,
                                             bytesPerComponent: 4, dataOffset: 0, dataStride: stride)
        let indices = [UInt32](0..<UInt32(n))
        let indexData = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let element = SCNGeometryElement(data: indexData, primitiveType: .triangles,
                                         primitiveCount: n / 3, bytesPerIndex: 4)
        return SCNGeometry(sources: [vertexSource, normalSource], elements: [element])
    }
}

enum SceneFactory {
    static let amber = NSColor(hex: 0xFF9F2E)
    static let cyan = NSColor(hex: 0x3FE6EE)
    static let magenta = NSColor(hex: 0xFF3B7A)

    static func makeScene(model: LoadedModel, style: RenderStyle, autoRotate: Bool, thumbnail: Bool = false) -> SCNScene {
        let scene = SCNScene()
        scene.background.contents = thumbnail ? NSColor(hex: 0x0A0F14) : NSColor.clear

        let extent = max(model.size.x, model.size.y, model.size.z, 0.001)
        let pivot = SCNNode()
        pivot.name = "pivot"
        model.node.removeFromParentNode()
        pivot.addChildNode(model.node)
        scene.rootNode.addChildNode(pivot)
        apply(style: style, to: model.node, extent: extent)

        if !thumbnail { scene.rootNode.addChildNode(grid(size: CGFloat(extent) * 1.8)) }

        // Camera
        let camera = SCNCamera()
        camera.fieldOfView = 35
        camera.zNear = Double(extent) * 0.01
        camera.zFar = Double(extent) * 30
        camera.wantsHDR = true
        camera.bloomIntensity = style == .solid ? 0.35 : 1.1
        camera.bloomThreshold = 0.55
        camera.bloomBlurRadius = 10
        let cameraNode = SCNNode()
        cameraNode.name = "camera"
        cameraNode.camera = camera
        let d = CGFloat(extent) * 2.3
        let h = CGFloat(model.size.y)
        cameraNode.position = SCNVector3(d * 0.7, h * 0.55 + d * 0.45, d * 0.85)
        cameraNode.look(at: SCNVector3(0, h * 0.42, 0))
        scene.rootNode.addChildNode(cameraNode)

        // Lights: low cool ambient, warm key, cyan rim — the neon-noir triad
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = NSColor(hex: 0x1B2A33)
        scene.rootNode.addChildNode(ambient)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.color = NSColor(hex: 0xFFC27A)
        key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-CGFloat.pi / 3.2, CGFloat.pi / 5, 0)
        scene.rootNode.addChildNode(key)

        let rim = SCNNode()
        rim.light = SCNLight()
        rim.light?.type = .omni
        rim.light?.color = cyan
        rim.light?.intensity = 700
        rim.position = SCNVector3(-d * 0.8, h + d * 0.3, -d * 0.9)
        scene.rootNode.addChildNode(rim)

        if autoRotate && !thumbnail {
            pivot.runAction(.repeatForever(.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 24)))
        }
        return scene
    }

    static func apply(style: RenderStyle, to node: SCNNode, extent: Float) {
        let mat = material(style: style, extent: extent)
        node.enumerateHierarchy { n, _ in
            if let g = n.geometry { g.materials = [mat] }
        }
    }

    private static let hologramShader = """
    #pragma arguments
    float bandScale;
    #pragma transparent
    #pragma body
    float3 n = normalize(_surface.normal);
    float3 v = normalize(_surface.view);
    float rim = pow(1.0 - abs(dot(n, v)), 2.4);
    float band = 0.6 + 0.4 * step(0.5, fract(_surface.position.y * bandScale - scn_frame.time * 0.8));
    float3 c = float3(0.25, 0.90, 0.93);
    _output.color = float4(c * (0.10 + rim * 1.5) * band, 1.0);
    """

    static func material(style: RenderStyle, extent: Float) -> SCNMaterial {
        let m = SCNMaterial()
        m.isDoubleSided = true
        switch style {
        case .hologram:
            m.lightingModel = .constant
            m.diffuse.contents = cyan
            m.blendMode = .add
            m.writesToDepthBuffer = false
            m.shaderModifiers = [.fragment: hologramShader]
            m.setValue(NSNumber(value: 60.0 / Double(max(extent, 1))), forKey: "bandScale")
        case .solid:
            m.lightingModel = .blinn
            m.diffuse.contents = NSColor(hex: 0xD9852B)
            m.specular.contents = NSColor(white: 0.55, alpha: 1)
            m.shininess = 0.35
        case .wireframe:
            m.lightingModel = .constant
            m.diffuse.contents = cyan.withAlphaComponent(0.85)
            m.fillMode = .lines
        }
        return m
    }

    static func grid(size: CGFloat, divisions: Int = 12) -> SCNNode {
        var vertices: [SCNVector3] = []
        let half = size / 2
        let step = size / CGFloat(divisions)
        for i in 0...divisions {
            let p = -half + CGFloat(i) * step
            vertices.append(SCNVector3(p, 0, -half))
            vertices.append(SCNVector3(p, 0, half))
            vertices.append(SCNVector3(-half, 0, p))
            vertices.append(SCNVector3(half, 0, p))
        }
        let source = SCNGeometrySource(vertices: vertices)
        let indices: [Int32] = (0..<Int32(vertices.count)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .line)
        let geometry = SCNGeometry(sources: [source], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = amber.withAlphaComponent(0.28)
        geometry.materials = [m]
        let node = SCNNode(geometry: geometry)
        node.name = "grid"
        return node
    }

    /// Offscreen render used for library thumbnails.
    static func renderThumbnail(_ model: LoadedModel, size: CGFloat) -> Data? {
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let scene = makeScene(model: model, style: .solid, autoRotate: false, thumbnail: true)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene
        renderer.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
        let image = renderer.snapshot(atTime: 0, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X)
        return image.pngData()
    }
}
