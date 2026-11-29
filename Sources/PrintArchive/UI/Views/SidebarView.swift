import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct SidebarView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @Environment(\.undoManager) private var undoManager

    var body: some View {
        VStack(spacing: 0) {
            BrandHeader()
            List(selection: $ui.sidebar) {
                indexSection
                categorySection
                tagSection
                locationSection
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
        }
        .background(Theme.panel)
    }

    // MARK: Index

    private var indexSection: some View {
        Section {
            SidebarRow(title: "ALL OBJECTS", symbol: "cube.transparent", count: store.files.count)
                .tag(SidebarItem.all)
            SidebarRow(title: "FAVORITES", symbol: "star", count: store.files.filter(\.isFavorite).count)
                .tag(SidebarItem.favorites)
            SidebarRow(title: "RECENT INTAKE", symbol: "clock.arrow.circlepath",
                       count: store.files.filter { $0.dateAdded > Date().addingTimeInterval(-7 * 86_400) }.count)
                .tag(SidebarItem.recent)
            ForEach(PrintStatus.allCases) { status in
                SidebarRow(title: status.label, symbol: status.symbol,
                           count: store.files.filter { $0.status == status }.count,
                           tint: Theme.color(for: status))
                    .tag(SidebarItem.status(status))
            }
            let dupes = store.duplicateHashes
            SidebarRow(title: "DUPLICATES", symbol: "square.on.square",
                       count: store.files.filter { f in f.contentHash.map { dupes.contains($0) } ?? false }.count)
                .tag(SidebarItem.duplicates)
            let missing = store.files.filter(\.isMissing).count
            SidebarRow(title: "MISSING", symbol: "exclamationmark.triangle", count: missing,
                       tint: missing > 0 ? Theme.magenta : Theme.textDim)
                .tag(SidebarItem.missing)
        } header: {
            SectionHeader(title: "INDEX")
        }
    }

    // MARK: Categories

    private var categorySection: some View {
        Section {
            ForEach(store.categories) { category in
                SidebarRow(title: category.name.uppercased(), symbol: category.symbol,
                           count: store.files.filter { $0.categoryID == category.id }.count)
                    .tag(SidebarItem.category(category.id))
                    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                        DropHelper.loadURLs(providers) { urls in
                            let ids = urls.compactMap { store.fileID(atPath: $0.path) }
                            store.setCategory(ids, category.id)
                        }
                    }
                    .contextMenu {
                        Button("Rename Category…") {
                            ui.textPrompt = TextPrompt(title: "Rename Category", message: "", initial: category.name, confirm: "Rename") {
                                store.renameCategory(category.id, to: $0)
                            }
                        }
                        Button("Delete Category", role: .destructive) { store.deleteCategory(category.id) }
                    }
            }
        } header: {
            HStack {
                SectionHeader(title: "CATEGORIES")
                Spacer()
                Button {
                    ui.textPrompt = TextPrompt(title: "New Category", message: "Files can belong to one category.", initial: "", confirm: "Create") {
                        _ = store.addCategory($0)
                    }
                } label: { Image(systemName: "plus").foregroundStyle(Theme.amber) }
                    .buttonStyle(.plain)
                    .help("New category")
            }
        }
    }

    // MARK: Tags

    private var tagSection: some View {
        Section {
            ForEach(store.tagCounts, id: \.name) { tag in
                SidebarRow(title: "#" + tag.name, symbol: "tag", count: tag.count, tint: Theme.cyan)
                    .tag(SidebarItem.tag(tag.name))
                    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                        DropHelper.loadURLs(providers) { urls in
                            store.addTag(tag.name, to: urls.compactMap { store.fileID(atPath: $0.path) })
                        }
                    }
                    .contextMenu {
                        Button("Rename Tag…") {
                            ui.textPrompt = TextPrompt(title: "Rename Tag", message: "Renames the tag on every file.", initial: tag.name, confirm: "Rename") {
                                store.renameTag(tag.name, to: $0)
                            }
                        }
                        Button("Delete Tag", role: .destructive) { store.deleteTag(tag.name) }
                    }
            }
        } header: {
            SectionHeader(title: "TAGS")
        }
    }

    // MARK: Locations

    private var locationSection: some View {
        Section {
            ForEach(store.sources) { source in
                OutlineGroup(store.folderTrees[source.path] ?? [], children: \.children) { node in
                    FolderRow(node: node, isRoot: node.path == source.path)
                        .tag(SidebarItem.folder(node.path))
                        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                            DropHelper.loadURLs(providers) { urls in
                                store.handleDrop(urls, onto: URL(fileURLWithPath: node.path, isDirectory: true), undoManager: undoManager)
                            }
                        }
                        .contextMenu { folderMenu(node: node, source: source) }
                }
            }
            if store.sources.isEmpty {
                Button("+ ADD A LOCATION") { store.promptAddSource() }
                    .buttonStyle(HUDButtonStyle())
                    .padding(.vertical, 4)
            }
        } header: {
            HStack {
                SectionHeader(title: "LOCATIONS")
                Spacer()
                Button { store.promptAddSource() } label: { Image(systemName: "plus").foregroundStyle(Theme.amber) }
                    .buttonStyle(.plain)
                    .help("Index another folder, drive or NAS share")
            }
        }
    }

    @ViewBuilder
    private func folderMenu(node: FolderNode, source: LibrarySource) -> some View {
        let url = URL(fileURLWithPath: node.path, isDirectory: true)
        let isRoot = node.path == source.path
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        Button("New Folder…") {
            ui.textPrompt = TextPrompt(title: "New Folder", message: "Inside \(node.name)", initial: "", confirm: "Create") {
                store.createFolder(named: $0, in: url)
            }
        }
        if !isRoot {
            Button("Rename Folder…") {
                ui.textPrompt = TextPrompt(title: "Rename Folder", message: "", initial: node.name, confirm: "Rename") {
                    store.renameFolder(url, to: $0, undoManager: undoManager)
                }
            }
            Button("Move Folder To…") {
                if let dest = FilePanels.chooseFolder(title: "Move \(node.name) To…", prompt: "Move Here",
                                                      startingAt: url.deletingLastPathComponent()).first {
                    store.moveFolder(url, into: dest, undoManager: undoManager)
                }
            }
            if !store.recentDestinations.isEmpty {
                Menu("Move Folder To") {
                    ForEach(store.recentDestinations, id: \.self) { dest in
                        Button(Fmt.shortPath(dest, keep: 3)) {
                            store.moveFolder(url, into: URL(fileURLWithPath: dest, isDirectory: true), undoManager: undoManager)
                        }
                    }
                }
            }
        }
        Divider()
        Button("Rescan") { store.rescan(roots: [source.path]) }
        if isRoot {
            Button("Remove Location From Index", role: .destructive) { store.removeSource(source) }
        }
    }
}

// MARK: - Rows

struct BrandHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(Theme.amber)
                    .glow(Theme.amber, radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("PRINT ARCHIVE")
                        .font(Theme.mono(15, .bold))
                        .tracking(3)
                        .foregroundStyle(Theme.amber)
                        .glow(Theme.amber, radius: 7)
                    Text("MODEL INDEX SYSTEM · MK-1")
                        .hudLabel(Theme.textDim, size: 8)
                }
            }
            // decorative code strip
            HStack(spacing: 2) {
                ForEach(0..<34, id: \.self) { i in
                    Rectangle()
                        .fill(i % 7 == 0 ? Theme.cyan : Theme.amberDim)
                        .frame(width: i % 3 == 0 ? 3 : 1, height: 4)
                }
            }
            .opacity(0.7)
        }
        .padding(.horizontal, 14)
        .padding(.top, 34)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Text("// " + title).hudLabel(Theme.amberDim, size: 9)
    }
}

struct SidebarRow: View {
    let title: String
    let symbol: String
    let count: Int
    var tint: Color = Theme.amber

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .frame(width: 16)
            Text(title)
                .font(Theme.mono(11, .medium))
                .tracking(0.6)
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            Spacer()
            Text(Fmt.number(count))
                .font(Theme.mono(10))
                .foregroundStyle(Theme.textDim)
        }
    }
}

struct FolderRow: View {
    let node: FolderNode
    let isRoot: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: isRoot ? "externaldrive" : "folder")
                .font(.system(size: 11))
                .foregroundStyle(isRoot ? Theme.amber : Theme.cyanDim)
                .frame(width: 16)
            Text(isRoot ? node.name.uppercased() : node.name)
                .font(Theme.mono(11, isRoot ? .semibold : .regular))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .help(node.path)
            Spacer()
            Text(Fmt.number(node.fileCount))
                .font(Theme.mono(10))
                .foregroundStyle(Theme.textDim)
        }
    }
}
