import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState
    @AppStorage("scanlines") private var scanlines = true
    @AppStorage("bootSequence") private var bootSequence = true
    @State private var booted = false

    var body: some View {
        VStack(spacing: 0) {
            NavigationSplitView {
                SidebarView()
                    .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 360)
            } content: {
                LibraryView()
                    .navigationSplitViewColumnWidth(min: 480, ideal: 680)
            } detail: {
                DetailView()
                    .navigationSplitViewColumnWidth(min: 340, ideal: 400, max: 560)
            }
            StatusBar()
        }
        .background(Theme.void)
        .tint(Theme.amber)
        .overlay(alignment: .top) { ToastView().padding(.top, 34) }
        .overlay {
            if scanlines { ScanlineOverlay().ignoresSafeArea() }
        }
        .overlay {
            if bootSequence && !booted {
                BootSequence { withAnimation(.easeOut(duration: 0.4)) { booted = true } }
                    .transition(.opacity)
            }
        }
        .sheet(item: $ui.logRequest) { request in
            LogPrintSheet(request: request)
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $ui.textPrompt) { prompt in
            TextPromptSheet(prompt: prompt)
                .preferredColorScheme(.dark)
        }
        .onChange(of: ui.sidebar) { _, _ in
            ui.selection.removeAll()
        }
    }
}

// MARK: - Status bar

struct StatusBar: View {
    @EnvironmentObject private var store: LibraryStore
    @EnvironmentObject private var ui: UIState

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Circle()
                    .fill(store.isBusy ? Theme.amber : Theme.cyan)
                    .frame(width: 6, height: 6)
                    .glow(store.isBusy ? Theme.amber : Theme.cyan, radius: 4)
                Text(store.isBusy ? "WORKING" : "ONLINE").hudLabel(store.isBusy ? Theme.amber : Theme.cyan, size: 9)
            }
            if store.isBusy {
                ProgressView().controlSize(.mini)
                Text(store.activity).hudLabel(Theme.amber, size: 9)
            }
            Text("OBJ \(Fmt.number(store.files.count))").hudLabel(Theme.textDim, size: 9)
            Text("LOC \(store.sources.count)").hudLabel(Theme.textDim, size: 9)
            Text("CAT \(store.categories.count)").hudLabel(Theme.textDim, size: 9)
            if !ui.selection.isEmpty {
                Text("SEL \(ui.selection.count)").hudLabel(Theme.amber, size: 9)
            }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(StatusBar.clock.string(from: context.date)).hudLabel(Theme.amberDim, size: 9)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 22)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
    }

    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd · HH:mm:ss"
        return f
    }()
}

// MARK: - Toasts

struct ToastView: View {
    @EnvironmentObject private var store: LibraryStore

    var body: some View {
        VStack(spacing: 6) {
            if let error = store.errorMessage {
                toast(error, color: Theme.magenta, symbol: "exclamationmark.triangle.fill")
                    .task(id: error) {
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        if store.errorMessage == error { store.errorMessage = nil }
                    }
                    .onTapGesture { store.errorMessage = nil }
            }
            if let message = store.message {
                toast(message, color: Theme.cyan, symbol: "checkmark.diamond")
                    .task(id: message) {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        if store.message == message { store.message = nil }
                    }
                    .onTapGesture { store.message = nil }
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.message)
        .animation(.easeOut(duration: 0.2), value: store.errorMessage)
    }

    private func toast(_ text: String, color: Color, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(Theme.mono(10, .semibold)).tracking(1).foregroundStyle(color).lineLimit(2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.void.opacity(0.94))
        .overlay(Rectangle().stroke(color.opacity(0.7), lineWidth: 1))
        .overlay(CornerBrackets(length: 6).stroke(color, lineWidth: 1.5))
        .glow(color, radius: 8)
        .transition(.move(edge: .top).combined(with: .opacity))
        .frame(maxWidth: 560)
    }
}

// MARK: - Boot sequence

struct BootSequence: View {
    let done: () -> Void
    @State private var shown = 0

    private let lines = [
        "PRINT ARCHIVE · MODEL INDEX SYSTEM MK-1",
        "MOUNTING LIBRARY ............ OK",
        "MESH RECONSTRUCTOR .......... OK",
        "THUMBNAIL CACHE ............. OK",
        "SLICER TELEMETRY ............ OK",
        "ALL SYSTEMS NOMINAL"
    ]

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.prefix(shown).enumerated()), id: \.offset) { i, line in
                    Text(line)
                        .font(Theme.mono(i == 0 ? 14 : 11, i == 0 ? .bold : .regular))
                        .foregroundStyle(i == 0 || i == lines.count - 1 ? Theme.amber : Theme.cyan)
                        .glow(i == 0 ? Theme.amber : Theme.cyan, radius: 5)
                }
                if shown < lines.count {
                    Rectangle().fill(Theme.amber).frame(width: 9, height: 14).glow(Theme.amber, radius: 4)
                }
            }
            .frame(width: 420, alignment: .leading)
        }
        .contentShape(Rectangle())
        .onTapGesture { done() }
        .task {
            for i in 1...lines.count {
                try? await Task.sleep(nanoseconds: 160_000_000)
                shown = i
            }
            try? await Task.sleep(nanoseconds: 450_000_000)
            done()
        }
    }
}
