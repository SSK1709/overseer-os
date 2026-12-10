//
//  NoteHistoryView.swift
//  Sentient OS macOS
//
//  One note's history, opened from the reader's History button: every recorded version (newest
//  first, labelled with who changed it), what changed in the selected version, and Restore. A
//  restore records the current text first, so it can always be undone from this same list.
//  Data: Chronicle/Chronicle.swift · Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import SwiftUI

struct NoteHistoryView: View {
    let url: URL
    let root: URL
    let title: String
    /// Called after a restore wrote the note, so the reader can re-render it.
    let onRestore: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var versions: [Chronicle.Version] = []
    @State private var loaded = false
    @State private var selected: Int64?
    @State private var lines: [LineDiff.Line] = []
    @State private var isFirstVersion = false
    @State private var confirmingRestore = false
    @State private var restoring = false
    @State private var failure: String?

    private var path: String? { Chronicle.relativePath(of: url, root: root) }
    private var current: Chronicle.Version? { versions.first }
    private var selectedVersion: Chronicle.Version? { versions.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.stroke).frame(height: 1)
            if !loaded {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if versions.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    versionList.frame(width: 270)
                    Rectangle().fill(Theme.stroke).frame(width: 1)
                    detail
                }
            }
        }
        .frame(width: 940, height: 640)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .task { await load(select: nil) }
        .confirmationDialog("Restore this version?", isPresented: $confirmingRestore) {
            Button("Restore") { Task { await restore() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current text is kept in History, so you can switch back at any time.")
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.knowledgeAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 19, weight: .semibold, design: .serif)).foregroundStyle(.white)
                Text(versions.count == 1 ? "1 recorded version" : "\(versions.count) recorded versions")
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var versionList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(Array(versions.enumerated()), id: \.element.id) { index, version in
                    Button { select(version) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(label(for: version, index: index)).font(.system(size: 13, weight: .medium))
                                if index == 0 {
                                    Text("Current").font(.system(size: 11, weight: .semibold))
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(Capsule().fill(Theme.knowledgeAccent.opacity(0.18)))
                                        .foregroundStyle(Theme.knowledgeAccent)
                                }
                            }
                            Text(version.at.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(selected == version.id ? Theme.knowledgeAccent.opacity(0.14) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                }
            }
            .padding(10)
        }
        .background(Theme.panel)
    }

    @ViewBuilder
    private var detail: some View {
        if let version = selectedVersion {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(isFirstVersion ? "Earliest recorded version" : "Changes in this version")
                            .font(.system(size: 15, weight: .semibold))
                        Text(summary).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    if let failure { Text(failure).font(.system(size: 12)).foregroundStyle(Theme.Ink.red) }
                    Button { confirmingRestore = true } label: {
                        Label("Restore this version", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(version.id == current?.id || restoring)
                    .help(version.id == current?.id ? "This is the note's current text" : "Replace the note with this version")
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
                Rectangle().fill(Theme.stroke).frame(height: 1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                    }
                    .padding(.vertical, 10)
                    .textSelection(.enabled)
                }
            }
        } else {
            Color.clear
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text("No history yet").font(.system(size: 16, weight: .semibold))
            Text("Versions are recorded from now on, whenever you or the AI change this note.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ line: LineDiff.Line) -> some View {
        let (mark, text, ink, fill): (String, String, Color, Color) = switch line {
        case .same(let s): (" ", s, Theme.Ink.bright, .clear)
        case .added(let s): ("+", s, Theme.Ink.green, Theme.Ink.green.opacity(0.10))
        case .removed(let s): ("−", s, Theme.Ink.red, Theme.Ink.red.opacity(0.10))
        case .skipped(let n): ("", n == 1 ? "1 unchanged line" : "\(n) unchanged lines", Theme.faint, .clear)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(mark).frame(width: 12, alignment: .center).foregroundStyle(ink)
            Text(text.isEmpty ? " " : text)
                .foregroundStyle(ink)
                .italic({ if case .skipped = line { true } else { false } }())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12.5, design: .monospaced))
        .padding(.horizontal, 20).padding(.vertical, 1.5)
        .background(fill)
    }

    private var summary: String {
        guard let version = selectedVersion else { return "" }
        let when = version.at.formatted(date: .complete, time: .shortened)
        if isFirstVersion { return "\(when) · History for this note starts here" }
        let counts = LineDiff.counts(lines)
        return "\(when) · \(counts.added) added, \(counts.removed) removed"
    }

    private func label(for version: Chronicle.Version, index: Int) -> String {
        switch version.reason {
        case .ai: "Updated by AI"
        case .editor: "Your edit"
        case .restore: "Restored"
        case .agent: "Changed by Sidekick"
        case .insight: "Fix from Insights"
        case .outside: index == versions.count - 1 ? "First recorded" : "Changed outside Sentient"
        }
    }

    // MARK: Actions

    /// Record the note's current text, then list its versions.
    private func load(select target: Int64?) async {
        guard let path else { loaded = true; return }
        let root = root
        let found = await Task.detached(priority: .userInitiated) {
            Chronicle.shared.snapshot(root: root, reason: .outside)
            return Chronicle.shared.versions(of: path)
        }.value
        versions = found
        loaded = true
        if let version = found.first(where: { $0.id == target }) ?? found.first { select(version) }
    }

    private func select(_ version: Chronicle.Version) {
        selected = version.id
        let older = versions.firstIndex(of: version).flatMap { $0 + 1 < versions.count ? versions[$0 + 1] : nil }
        isFirstVersion = older == nil
        Task {
            let computed = await Task.detached(priority: .userInitiated) { () -> [LineDiff.Line] in
                let new = Chronicle.shared.content(hash: version.hash) ?? ""
                guard let older else { return new.components(separatedBy: "\n").map(LineDiff.Line.same) }
                return LineDiff.lines(from: Chronicle.shared.content(hash: older.hash) ?? "", to: new)
            }.value
            if selected == version.id { lines = computed }
        }
    }

    private func restore() async {
        guard let version = selectedVersion, let path else { return }
        guard let text = Chronicle.shared.content(hash: version.hash) else {
            failure = "This version's text is no longer stored."
            return
        }
        restoring = true
        failure = nil
        let root = root
        let error = await Task.detached(priority: .userInitiated) { () -> String? in
            do { try Chronicle.shared.restore(path: path, content: text, root: root); return nil }
            catch { return error.localizedDescription }
        }.value
        restoring = false
        if let error {
            failure = "Couldn't restore: \(error)"
            return
        }
        onRestore()
        await load(select: nil)
    }
}
