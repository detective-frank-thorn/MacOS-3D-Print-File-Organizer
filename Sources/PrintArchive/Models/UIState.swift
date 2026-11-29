import Foundation
import SwiftUI

enum SidebarItem: Hashable {
    case all, favorites, recent, missing, duplicates
    case status(PrintStatus)
    case category(UUID)
    case tag(String)
    case folder(String)
}

enum ViewMode: String {
    case list, grid
}

struct LogRequest: Identifiable {
    let id = UUID()
    let fileIDs: [UUID]
}

/// A one-line text prompt (rename, new folder, new category…).
struct TextPrompt: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let initial: String
    let confirm: String
    let action: (String) -> Void
}

final class UIState: ObservableObject {
    @Published var sidebar: SidebarItem? = .all
    @Published var selection: Set<UUID> = []
    @Published var search = ""
    @Published var viewMode: ViewMode = .list
    @Published var kindFilter: FileKind?
    @Published var sortOrder: [KeyPathComparator<PrintFile>] = [KeyPathComparator(\PrintFile.fileName)]
    @Published var logRequest: LogRequest?
    @Published var textPrompt: TextPrompt?
    /// Anchor for shift-click range selection in the grid.
    var lastClicked: UUID?
}
