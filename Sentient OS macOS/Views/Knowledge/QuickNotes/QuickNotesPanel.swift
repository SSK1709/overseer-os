//
//  QuickNotesPanel.swift
//  Sentient OS macOS
//
//  The Quick Notes drop-down on the Starchart (under its "The Starchart" capsule), laid out like the
//  Notes app on an iPhone: a large title, search, sections (Pinned, Today, Yesterday, Previous 7
//  Days, …) of grouped rows with title, date and preview, a note count and the compose button at the
//  bottom. A note opens in place with "‹ Quick Notes" to go back; it saves as you type, the first
//  line becomes its title, and a note left empty is discarded. Right-click a row to pin or delete.
//  Storage and the pure rules are QuickNotes.swift.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import SwiftUI

struct QuickNotesPanel: View {
    var onClose: () -> Void

    @State private var notes: [QuickNotes.Note] = []
    @State private var query = ""
    @State private var editing: QuickNotes.Note?          // the open note; url is a placeholder until first saved
    @State private var isNew = false
    @State private var draft = ""
    @FocusState private var editorFocused: Bool
    @FocusState private var searchFocused: Bool

    static let accent = Color(red: 1.0, green: 0.84, blue: 0.04)   // the Notes app's yellow
    private var root: URL { VaultGenerator.vaultRoot }

    var body: some View {
        VStack(spacing: 0) {
            if editing != nil { editor.transition(.move(edge: .trailing).combined(with: .opacity)) }
            else { list.transition(.move(edge: .leading).combined(with: .opacity)) }
        }
        .animation(.easeOut(duration: 0.2), value: editing?.url)
        .frame(width: 340, height: 520)
        .background(Theme.Ink.cardBG.opacity(0.97), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear(perform: reload)
        .onDisappear { closeEditor() }
        .onChange(of: OverseerStage.shared.vaultRevision) { _, _ in reload() }
        .onExitCommand { if editing != nil { closeEditor() } else { onClose() } }
    }

    // MARK: The list

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Quick Notes").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.Ink.statusInk)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Ink.label)
                        .frame(width: 24, height: 24).background(Color.white.opacity(0.06), in: Circle())
                }
                .buttonStyle(.plain).help("Close (Esc)")
            }
            .padding(.horizontal, 16).padding(.top, 16)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.Ink.label)
                TextField("Search", text: $query).textFieldStyle(.plain).font(.system(size: 13))
                    .foregroundStyle(Theme.Ink.statusInk).focused($searchFocused)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Ink.label) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 6)

            let shown = QuickNotes.search(notes, query)
            if shown.isEmpty {
                Spacer()
                Text(notes.isEmpty ? "No Notes" : "No Results")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.Ink.label)
                    .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(QuickNotes.sections(shown), id: \.title) { section in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 5) {
                                    if section.title == "Pinned" { Image(systemName: "pin.fill").font(.system(size: 11)) }
                                    Text(section.title).font(.system(size: 15, weight: .bold))
                                }
                                .foregroundStyle(Theme.Ink.statusInk)
                                .padding(.leading, 4)
                                VStack(spacing: 0) {
                                    ForEach(Array(section.notes.enumerated()), id: \.element.id) { k, note in
                                        if k > 0 { Rectangle().fill(Color.white.opacity(0.09)).frame(height: 0.5).padding(.leading, 14) }
                                        row(note)
                                    }
                                }
                                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                }
                .scrollIndicators(.never)
            }

            ZStack {
                Text(notes.count == 1 ? "1 Note" : "\(notes.count) Notes")
                    .font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                HStack {
                    Spacer()
                    Button(action: compose) {
                        Image(systemName: "square.and.pencil").font(.system(size: 17)).foregroundStyle(Self.accent)
                    }
                    .buttonStyle(.plain).help("New Quick Note (⌘N)")
                    .keyboardShortcut("n", modifiers: .command)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color.black.opacity(0.25))
        }
    }

    private func row(_ note: QuickNotes.Note) -> some View {
        Button { open(note) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(note.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.Ink.statusInk).lineLimit(1)
                HStack(spacing: 6) {
                    Text(QuickNotes.dateLabel(note.modified)).foregroundStyle(Theme.Ink.statusInk.opacity(0.75))
                    Text(note.preview).foregroundStyle(Theme.Ink.label).lineLimit(1)
                }
                .font(.system(size: 12))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button { togglePin(note) } label: {
                Label(note.pinned ? "Unpin Note" : "Pin Note", systemImage: note.pinned ? "pin.slash" : "pin")
            }
            Divider()
            Button(role: .destructive) { delete(note) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    // MARK: The note

    private var editor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { closeEditor() } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.backward").font(.system(size: 14, weight: .semibold))
                        Text("Quick Notes").font(.system(size: 14))
                    }
                    .foregroundStyle(Self.accent)
                }
                .buttonStyle(.plain)
                Spacer()
                if let note = editing {
                    Button { editing?.pinned.toggle(); persist() } label: {
                        Image(systemName: note.pinned ? "pin.fill" : "pin").font(.system(size: 14)).foregroundStyle(Self.accent)
                    }
                    .buttonStyle(.plain).help(note.pinned ? "Unpin" : "Pin")
                    Button { let n = note; closeEditor(save: false); delete(n) } label: {
                        Image(systemName: "trash").font(.system(size: 14)).foregroundStyle(Self.accent)
                    }
                    .buttonStyle(.plain).help("Delete")
                }
                if editorFocused {
                    Button("Done") { editorFocused = false; persist() }
                        .buttonStyle(.plain).font(.system(size: 14, weight: .semibold)).foregroundStyle(Self.accent)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            if let note = editing {
                Text(note.modified.formatted(date: .long, time: .shortened))
                    .font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                    .padding(.bottom, 4)
            }
            TextEditor(text: $draft)
                .font(.system(size: 14))
                .foregroundStyle(Theme.Ink.statusInk)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .focused($editorFocused)
                .padding(.horizontal, 10).padding(.bottom, 10)
                .tint(Self.accent)
        }
        // Saves as you type (a beat after the last keystroke).
        .task(id: draft) {
            do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
            persist()
        }
    }

    // MARK: Actions

    private func reload() {
        notes = QuickNotes.all(root: root)
    }

    private func compose() {
        closeEditor()
        draft = ""
        isNew = true
        editing = QuickNotes.Note(url: QuickNotes.newURL(root: root), text: "", pinned: false, modified: Date())
        Task { @MainActor in editorFocused = true }
    }

    private func open(_ note: QuickNotes.Note) {
        closeEditor()
        draft = note.text
        isNew = false
        editing = note
    }

    /// Write the open note if its text or pin changed; a new note is created on its first words.
    private func persist() {
        guard var note = editing else { return }
        let changed = note.text != draft || notes.first(where: { $0.url == note.url })?.pinned != note.pinned
        guard changed || isNew else { return }
        if isNew && QuickNotes.isBlank(draft) { return }
        note.text = draft
        note.modified = Date()
        do {
            if isNew {
                note = try QuickNotes.create(draft, root: root, pinned: note.pinned)
                isNew = false
                Log("Quick Notes: a note was created")
            } else {
                try QuickNotes.save(note)
            }
        } catch {
            Log("Quick Notes: couldn't save a note (\(ErrorLabel(error)))")
            return
        }
        editing = note
        VaultActivity.shared.markChanged()
        reload()
    }

    /// Back to the list: save, and discard the note if it was left empty (as Notes does).
    private func closeEditor(save: Bool = true) {
        guard let note = editing else { return }
        if save {
            if !isNew && QuickNotes.isBlank(draft) {
                try? FileManager.default.removeItem(at: note.url)       // nothing in it to keep
                VaultActivity.shared.markChanged()
            } else {
                persist()
            }
        }
        editing = nil
        isNew = false
        draft = ""
        editorFocused = false
        reload()
    }

    private func togglePin(_ note: QuickNotes.Note) {
        var n = note
        n.pinned.toggle()
        try? QuickNotes.save(n)
        VaultActivity.shared.markChanged()
        reload()
    }

    /// To the macOS Trash, as a recorded change (History has it).
    private func delete(_ note: QuickNotes.Note) {
        guard FileManager.default.fileExists(atPath: note.url.path) else { reload(); return }
        do {
            try Chronicle.shared.recordChange(root: root, reason: .editor) {
                try FileManager.default.trashItem(at: note.url, resultingItemURL: nil)
            }
            Log("Quick Notes: a note was deleted")
        } catch {
            Log("Quick Notes: couldn't delete a note (\(ErrorLabel(error)))")
        }
        VaultActivity.shared.markChanged()
        reload()
    }
}

/// The capsule under "The Starchart": same look, a chevron that turns as the list drops down.
struct QuickNotesCapsule: View {
    let open: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "note.text")
                Text("Quick Notes")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.Ink.cardBG.opacity(0.85), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.Ink.statusInk)
        .help(open ? "Hide Quick Notes" : "Quick Notes")
    }
}

/// The drop-down unfolds out of its capsule: it grows downward from the capsule's corner while a
/// mask reveals it top to bottom, and folds back up into it the same way.
private struct QuickNotesUnfold: ViewModifier {
    let progress: CGFloat          // 0 = folded into the capsule, 1 = open
    func body(content: Content) -> some View {
        content
            .scaleEffect(x: 0.86 + 0.14 * progress, y: 0.25 + 0.75 * progress, anchor: .topTrailing)
            .mask(alignment: .top) {
                GeometryReader { geo in
                    Rectangle().frame(height: geo.size.height * progress).frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .opacity(min(1, Double(progress) * 2.5))
    }
}

extension AnyTransition {
    static var quickNotesUnfold: AnyTransition {
        .modifier(active: QuickNotesUnfold(progress: 0), identity: QuickNotesUnfold(progress: 1))
    }
}
