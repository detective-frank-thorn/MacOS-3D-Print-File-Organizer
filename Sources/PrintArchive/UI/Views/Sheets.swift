import SwiftUI
import AppKit

// MARK: - Log a print run

struct LogPrintSheet: View {
    let request: LogRequest
    @EnvironmentObject private var store: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var log = PrintLog()
    @State private var hours = ""
    @State private var minutes = ""
    @State private var grams = ""

    var body: some View {
        let files = request.fileIDs.compactMap { store.file($0) }
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("LOG PRINT RUN").font(Theme.mono(14, .bold)).tracking(2).foregroundStyle(Theme.amber).glow(Theme.amber, radius: 6)
                Text(files.count == 1 ? files[0].fileName : "\(files.count) OBJECTS").hudLabel(Theme.cyan, size: 9)
            }

            row("DATE") {
                DatePicker("", selection: $log.date).labelsHidden()
            }
            row("PRINTER") {
                HStack(spacing: 4) {
                    HUDTextField(placeholder: "e.g. Bambu Lab P1S", text: $log.printer)
                    suggestionMenu(store.knownPrinters) { log.printer = $0 }
                }
            }
            row("MATERIAL") {
                HStack(spacing: 4) {
                    HUDTextField(placeholder: "PLA, PETG, ASA…", text: $log.material)
                    suggestionMenu(store.knownMaterials) { log.material = $0 }
                }
            }
            row("COLOR") { HUDTextField(placeholder: "Matte black", text: $log.color) }
            row("DURATION") {
                HStack(spacing: 4) {
                    HUDTextField(placeholder: "H", text: $hours).frame(width: 56)
                    Text("H").hudLabel()
                    HUDTextField(placeholder: "M", text: $minutes).frame(width: 56)
                    Text("M").hudLabel()
                    Spacer()
                }
            }
            row("FILAMENT") {
                HStack(spacing: 4) {
                    HUDTextField(placeholder: "grams", text: $grams).frame(width: 90)
                    Text("G").hudLabel()
                    Spacer()
                }
            }
            row("RESULT") {
                Picker("", selection: $log.result) {
                    ForEach(PrintResult.allCases) { r in Text(r.label).tag(r) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("NOTES").hudLabel(Theme.textDim, size: 8)
                TextEditor(text: $log.notes)
                    .font(Theme.mono(11))
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .frame(height: 70)
                    .background(Theme.void)
                    .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
            }
            HStack {
                Spacer()
                Button("CANCEL") { dismiss() }
                    .buttonStyle(HUDButtonStyle(color: Theme.textDim))
                    .keyboardShortcut(.cancelAction)
                Button("COMMIT TO RECORD") { save() }
                    .buttonStyle(HUDButtonStyle(filled: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Theme.panel)
        .onAppear { prefill(files) }
    }

    private func row<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(label).hudLabel(Theme.textDim, size: 8).frame(width: 70, alignment: .leading)
            content()
        }
    }

    @ViewBuilder
    private func suggestionMenu(_ items: [String], pick: @escaping (String) -> Void) -> some View {
        if !items.isEmpty {
            Menu {
                ForEach(items, id: \.self) { item in Button(item) { pick(item) } }
            } label: {
                Image(systemName: "chevron.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func prefill(_ files: [PrintFile]) {
        log.printer = UserDefaults.standard.string(forKey: "lastPrinter") ?? store.knownPrinters.first ?? ""
        log.material = UserDefaults.standard.string(forKey: "lastMaterial") ?? ""
        if files.count == 1, let info = files[0].slicerInfo {
            if let secs = info.estimatedSeconds {
                hours = String(secs / 3600)
                minutes = String((secs % 3600) / 60)
            }
            if let g = info.filamentGrams { grams = String(format: "%.1f", g) }
        }
    }

    private func save() {
        let h = Int(hours.trimmingCharacters(in: .whitespaces)) ?? 0
        let m = Int(minutes.trimmingCharacters(in: .whitespaces)) ?? 0
        log.durationMinutes = (h * 60 + m) > 0 ? h * 60 + m : nil
        log.filamentGrams = Double(grams.replacingOccurrences(of: ",", with: "."))
        log.printer = log.printer.trimmingCharacters(in: .whitespacesAndNewlines)
        log.material = log.material.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(log.printer, forKey: "lastPrinter")
        UserDefaults.standard.set(log.material, forKey: "lastMaterial")
        store.addLog(log, to: request.fileIDs, undoManager: NSApp.mainWindow?.undoManager)
        dismiss()
    }
}

// MARK: - Generic one-line prompt

struct TextPromptSheet: View {
    let prompt: TextPrompt
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.title.uppercased()).font(Theme.mono(13, .bold)).tracking(2).foregroundStyle(Theme.amber).glow(Theme.amber, radius: 5)
            if !prompt.message.isEmpty {
                Text(prompt.message).font(Theme.mono(10)).foregroundStyle(Theme.textDim).lineLimit(2).truncationMode(.middle)
            }
            HUDTextField(placeholder: "", text: $text) { confirm() }
            HStack {
                Spacer()
                Button("CANCEL") { dismiss() }
                    .buttonStyle(HUDButtonStyle(color: Theme.textDim))
                    .keyboardShortcut(.cancelAction)
                Button(prompt.confirm.uppercased()) { confirm() }
                    .buttonStyle(HUDButtonStyle(filled: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Theme.panel)
        .onAppear { text = prompt.initial }
    }

    private func confirm() {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        prompt.action(value)
        dismiss()
    }
}
