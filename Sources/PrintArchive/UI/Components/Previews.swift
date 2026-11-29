import SwiftUI
import SceneKit
import AppKit

// MARK: - Thumbnail

struct ThumbnailView: View {
    let file: PrintFile
    var size: CGFloat? = nil
    @EnvironmentObject private var store: LibraryStore
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: file.isMissing ? "exclamationmark.triangle" : file.kind.symbol)
                    .font(.system(size: max(10, (size ?? 120) * 0.32), weight: .light))
                    .foregroundStyle(file.isMissing ? Theme.magenta.opacity(0.7) : Theme.amberDim)
            }
        }
        .frame(width: size, height: size)
        .frame(maxWidth: size == nil ? .infinity : nil, maxHeight: size == nil ? .infinity : nil)
        .task(id: store.thumbnails.key(for: file)) {
            image = store.thumbnails.cached(file)
            if image == nil { image = await store.thumbnails.thumbnail(for: file) }
        }
    }
}

// MARK: - SceneKit view

struct ModelSceneView: NSViewRepresentable {
    let model: LoadedModel
    let style: RenderStyle
    let autoRotate: Bool

    final class Coordinator {
        var key = ""
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = SCNView()
        view.backgroundColor = .clear
        view.allowsCameraControl = true
        view.antialiasingMode = .multisampling4X
        view.autoenablesDefaultLighting = false
        view.rendersContinuously = true
        configure(view, context: context)
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        configure(view, context: context)
    }

    private func configure(_ view: SCNView, context: Context) {
        let key = "\(ObjectIdentifier(model))-\(style.rawValue)-\(autoRotate)"
        guard context.coordinator.key != key else { return }
        context.coordinator.key = key
        let scene = SceneFactory.makeScene(model: model, style: style, autoRotate: autoRotate)
        view.scene = scene
        view.pointOfView = scene.rootNode.childNode(withName: "camera", recursively: true)
    }
}

// MARK: - Interactive model viewer

struct ModelViewer: View {
    let file: PrintFile
    let style: RenderStyle
    let autoRotate: Bool
    @EnvironmentObject private var store: LibraryStore
    @State private var model: LoadedModel?
    @State private var failure: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let model {
                ModelSceneView(model: model, style: style, autoRotate: autoRotate)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: "W %.1f  D %.1f  H %.1f  MM", model.size.x, model.size.z, model.size.y))
                    Text("TRI \(Fmt.number(model.triangles))")
                }
                .font(Theme.mono(9, .semibold))
                .foregroundStyle(Theme.cyan)
                .glow(Theme.cyan, radius: 3)
                .padding(8)
                .allowsHitTesting(false)
            } else if let failure {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 22)).foregroundStyle(Theme.magenta)
                    Text("RECONSTRUCTION FAILED").hudLabel(Theme.magenta, size: 10)
                    Text(failure).hudLabel(Theme.textDim, size: 9)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScanSweep(label: "RECONSTRUCTING MESH")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: file.path + "\(file.modified?.timeIntervalSince1970 ?? 0)") {
            model = nil
            failure = nil
            let url = file.url
            let kind = file.kind
            let id = file.id
            let result: Result<LoadedModel, Error> = await Task.detached(priority: .userInitiated) {
                Result { try ModelLoader.load(url: url, kind: kind) }
            }.value
            switch result {
            case .success(let loaded):
                model = loaded
                store.setMeshStats(id, loaded.stats)
            case .failure(let error):
                failure = error.localizedDescription.uppercased()
            }
        }
    }
}
