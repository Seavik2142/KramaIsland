import Foundation
import SwiftUI

/// A small, deliberately local scratchpad for notes written from the island.
///
/// Notes are stored as JSON under Application Support and are never synchronised, uploaded, or
/// sent to another process. Keeping the data model here (rather than in the view) also means a
/// note is safely retained when the Shade is collapsed halfway through editing.
struct QuickNote: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    var body: String
    var createdAt: Date
    var modifiedAt: Date

    var displayTitle: String {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !clean.isEmpty { return clean }
        let firstLine = body.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return firstLine.isEmpty ? "Untitled note" : firstLine
    }
}

final class QuickNotesStore: ObservableObject {
    @Published private(set) var notes: [QuickNote] = []
    @Published var selectedID: UUID?

    private let fileURL: URL
    private let ioQueue = DispatchQueue(label: "KramaIsland.quickNotesIO", qos: .utility)
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init(fileManager: FileManager = .default) {
        let directory = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("KramaIsland", isDirectory: true)
        fileURL = directory.appendingPathComponent("quick-notes.json", isDirectory: false)

        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try Data(contentsOf: fileURL)
            notes = try decoder.decode([QuickNote].self, from: data)
                .sorted { $0.modifiedAt > $1.modifiedAt }
            selectedID = notes.first?.id
        } catch CocoaError.fileNoSuchFile {
            // A clean first launch is not an error.
        } catch {
            NSLog("KramaIsland: could not load quick notes: %@", error.localizedDescription)
        }
    }

    var selected: QuickNote? {
        guard let selectedID else { return nil }
        return notes.first { $0.id == selectedID }
    }

    @discardableResult
    func create(initialText: String = "") -> QuickNote {
        let now = Date()
        let note = QuickNote(id: UUID(), title: "", body: initialText, createdAt: now, modifiedAt: now)
        notes.insert(note, at: 0)
        selectedID = note.id
        persist()
        Feedback.tap()
        return note
    }

    func select(_ note: QuickNote) {
        selectedID = note.id
        Feedback.tap()
    }

    func update(id: UUID, title: String? = nil, body: String? = nil) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        if let title { notes[index].title = title }
        if let body { notes[index].body = body }
        notes[index].modifiedAt = Date()
        notes.sort { $0.modifiedAt > $1.modifiedAt }
        persist()
    }

    func deleteSelected() {
        guard let selectedID, let index = notes.firstIndex(where: { $0.id == selectedID }) else { return }
        notes.remove(at: index)
        self.selectedID = notes.first?.id
        persist()
        Feedback.tap()
    }

    func clear() {
        notes.removeAll()
        selectedID = nil
        let destination = fileURL
        // Queue removal after any already-scheduled atomic writes so "Clear local data" cannot
        // accidentally be undone by an older editor update finishing a moment later.
        ioQueue.async { try? FileManager.default.removeItem(at: destination) }
    }

    private func persist() {
        let snapshot = notes
        let destination = fileURL
        let encoder = self.encoder
        ioQueue.async {
            do {
                let data = try encoder.encode(snapshot)
                try data.write(to: destination, options: .atomic)
            } catch {
                NSLog("KramaIsland: could not save quick notes: %@", error.localizedDescription)
            }
        }
    }
}

struct QuickNotesWorkspace: View {
    @ObservedObject var store: QuickNotesStore
    let isHorizontal: Bool
    @FocusState private var editorFocused: Bool
    @State private var isPreviewingMarkdown = false

    private var selected: QuickNote? { store.selected }

    var body: some View {
        Group {
            if isHorizontal {
                HStack(alignment: .top, spacing: UI.columnGap) {
                    noteList.frame(width: 142)
                    editor.frame(maxWidth: .infinity, minHeight: 184, alignment: .topLeading)
                }
            } else {
                VStack(spacing: UI.stack) {
                    editor.frame(maxWidth: .infinity, minHeight: 184, alignment: .topLeading)
                    noteList
                }
            }
        }
        .onAppear { editorFocused = selected != nil }
        .onChange(of: store.selectedID) { _ in
            isPreviewingMarkdown = false
            editorFocused = true
        }
    }

    private var noteList: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Eyebrow(symbol: "note.text", "Quick Notes", count: store.notes.isEmpty ? nil : store.notes.count)
                Spacer(minLength: 0)
                IconButton(symbol: "plus", size: 22, help: "New note (⌃⌥N)") {
                    store.create()
                }
            }
            if store.notes.isEmpty {
                Button {
                    store.create()
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 16, weight: .medium))
                        Text("New note")
                            .font(UI.body(10))
                    }
                    .foregroundStyle(UI.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: 132)
                    .background(UI.tileFill, in: RoundedRectangle(cornerRadius: UI.cardRadius, style: .continuous))
                }
                .buttonStyle(MonoPressableButtonStyle())
            } else {
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(store.notes) { note in
                            Button { store.select(note) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(note.displayTitle)
                                        .font(.system(size: 10, weight: .semibold))
                                        .lineLimit(1)
                                    Text(note.modifiedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(UI.tertiaryText)
                                        .lineLimit(1)
                                }
                                .foregroundStyle(UI.primaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 6)
                                .background(store.selectedID == note.id ? Color.white.opacity(0.14) : UI.tileFill,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(MonoPressableButtonStyle())
                        }
                    }
                }
                .frame(maxHeight: isHorizontal ? 168 : 96)
            }
        }
        .islandCard(padding: UI.cardPadding)
    }

    @ViewBuilder
    private var editor: some View {
        if let note = selected {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    TextField("Title", text: Binding(
                        get: { store.selected?.title ?? "" },
                        set: { store.update(id: note.id, title: $0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(UI.primaryText)
                    Button {
                        withAnimation(Motion.quick) { isPreviewingMarkdown.toggle() }
                        editorFocused = false
                    } label: {
                        Label(isPreviewingMarkdown ? "Edit" : "Preview",
                              systemImage: isPreviewingMarkdown ? "square.and.pencil" : "text.alignleft")
                            .font(.system(size: 9, weight: .medium))
                            .labelStyle(.titleAndIcon)
                            .foregroundStyle(UI.secondaryText)
                            .padding(.horizontal, 7)
                            .frame(height: 22)
                            .background(UI.controlFill, in: Capsule())
                    }
                    .buttonStyle(MonoPressableButtonStyle())
                    .help(isPreviewingMarkdown ? "Edit Markdown source" : "Preview formatted Markdown")
                    .accessibilityLabel(isPreviewingMarkdown ? "Edit note" : "Preview Markdown")
                    IconButton(symbol: "trash", size: 22, help: "Delete this note") {
                        store.deleteSelected()
                    }
                }
                Group {
                    if isPreviewingMarkdown {
                        ScrollView {
                            Text(markdownPreview(note.body))
                                .font(.system(size: 11))
                                .foregroundStyle(UI.primaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(5)
                        }
                        .accessibilityLabel("Formatted Markdown preview")
                    } else {
                        TextEditor(text: Binding(
                            get: { store.selected?.body ?? "" },
                            set: { store.update(id: note.id, body: $0) }
                        ))
                        .font(.system(size: 11))
                        .foregroundStyle(UI.primaryText)
                        .scrollContentBackground(.hidden)
                        .focused($editorFocused)
                        .padding(5)
                    }
                }
                .frame(minHeight: 118)
                .background(UI.tileFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                HStack {
                    Text("Saved locally on this Mac")
                        .font(UI.metaFont)
                        .foregroundStyle(UI.tertiaryText)
                    Spacer()
                    Text("\(note.body.count) characters")
                        .font(UI.metaFont)
                        .foregroundStyle(UI.tertiaryText)
                        .monospacedDigit()
                }
            }
            .islandCard(padding: UI.cardPadding)
        } else {
            VStack(spacing: 7) {
                Image(systemName: "note.text")
                    .font(.system(size: 18, weight: .medium))
                Text("Write without leaving your app")
                    .font(UI.title(11))
                Text("Press ⌃⌥N or create a note here. Notes stay on this Mac.")
                    .font(UI.body(9.5))
                    .foregroundStyle(UI.secondaryText)
                    .multilineTextAlignment(.center)
                PillButton(title: "New Note", symbol: "plus", prominent: true, small: true) {
                    store.create()
                }
            }
            .frame(maxWidth: .infinity, minHeight: 184)
            .islandCard(padding: UI.cardPadding)
        }
    }

    private func markdownPreview(_ source: String) -> AttributedString {
        (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .full)))
            ?? AttributedString(source)
    }
}
