//
//  RelatedNotesView.swift
//  Sentient OS macOS
//
//  Under a note in the reader: what knowledge intelligence knows about it. Facts in it that may be
//  out of date, links the insights suggest (with Link, a recorded change), and related notes found
//  locally (RelatedNotes: shared links and words), each with why. Hidden when there's nothing to say.
//  Doc: Overseer/Insights/Documentation - Knowledge Insights.md
//

import SwiftUI

struct RelatedNotesView: View {
    let url: URL
    let root: URL
    let onOpen: (URL) -> Void

    private struct Loaded: Equatable {
        var stale: [KnowledgeInsights.Stale] = []
        var suggested: [KnowledgeInsights.LinkIdea] = []
        var related: [RelatedNotes.Match] = []
        var isEmpty: Bool { stale.isEmpty && suggested.isEmpty && related.isEmpty }
    }

    @State private var loaded = Loaded()
    @State private var message: String?
    private let amber = Color(red: 1, green: 0.74, blue: 0.32)

    var body: some View {
        // A VStack, not a Group: a Group with nothing in it never runs its .task, so it'd never load.
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0)
            if !loaded.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    Rectangle().fill(Theme.stroke).frame(height: 1).padding(.bottom, 6)
                    if !loaded.stale.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            MonoCaps("May be out of date", size: 8.5, tracking: 2, color: amber)
                            ForEach(loaded.stale, id: \.key) { s in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("“\(s.fact)”").font(.system(size: 13).italic()).foregroundStyle(.white.opacity(0.85))
                                    Text(s.why).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                                }
                            }
                        }
                    }
                    if !loaded.suggested.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            MonoCaps("Suggested links", size: 8.5, tracking: 2, color: Theme.Ink.label)
                            ForEach(loaded.suggested, id: \.key) { l in
                                let other = l.from == path ? l.to : l.from
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    noteLink(other)
                                    Text(l.why).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2)
                                    Spacer(minLength: 8)
                                    Button { link(l) } label: { Label("Link", systemImage: "link") }
                                        .buttonStyle(.borderless).font(.system(size: 12))
                                }
                            }
                        }
                    }
                    if !loaded.related.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            MonoCaps("Related notes", size: 8.5, tracking: 2, color: Theme.Ink.label)
                            ForEach(loaded.related, id: \.path) { m in
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    noteLink(m.path)
                                    Text(m.why).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                    if let message { Text(message).font(.system(size: 12)).foregroundStyle(Theme.Ink.statusInk) }
                }
                .padding(.top, 34)
            }
        }
        .task(id: "\(url.path)|\(OverseerStage.shared.vaultRevision)|\(AgentScheduler.shared.revision)") { await load() }
    }

    private var path: String { Self.relative(url, root: root) ?? url.lastPathComponent }

    static func relative(_ url: URL, root: URL) -> String? {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let full = url.standardizedFileURL.resolvingSymlinksInPath().path
        return full.hasPrefix(base) ? String(full.dropFirst(base.count)) : nil
    }

    private func noteLink(_ path: String) -> some View {
        Button { onOpen(root.appendingPathComponent(path)) } label: {
            Text(((path as NSString).lastPathComponent as NSString).deletingPathExtension)
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.knowledgeAccent)
        }
        .buttonStyle(.plain)
        .help(path)
    }

    private func load() async {
        let (url, root) = (self.url, self.root)
        let result = await Task.detached(priority: .utility) { () -> Loaded in
            guard let path = Self.relative(url, root: root) else { return Loaded() }
            let notes = KnowledgeInsights.corpus(root: root)
            guard notes.contains(where: { $0.path == path }) else { return Loaded() }
            let insights = KnowledgeInsights.current(root: root)
            var out = Loaded()
            out.stale = insights?.staleFacts(path) ?? []
            out.suggested = insights?.links.filter { $0.from == path || $0.to == path } ?? []
            let suggestedPaths = Set(out.suggested.flatMap { [$0.from, $0.to] })
            out.related = RelatedNotes.related(to: path, in: notes, limit: 6).filter { !suggestedPaths.contains($0.path) }.prefix(5).map { $0 }
            return out
        }.value
        guard !Task.isCancelled else { return }
        if result != loaded { message = nil }
        loaded = result
    }

    private func link(_ l: KnowledgeInsights.LinkIdea) {
        let from = OverseerNotes.Note(url: root.appendingPathComponent(l.from), path: l.from)
        let to = OverseerNotes.Note(url: root.appendingPathComponent(l.to), path: l.to)
        do {
            let made = try KnowledgeEdits.link(from: from, to: to, root: root, chronicle: .shared, reason: .editor)
            message = made.linked ? "Linked. You can undo it from \(from.title)'s History." : "\(from.title) already links there."
            VaultActivity.shared.markChanged()
            OverseerStage.shared.vaultChanged()
            AgentScheduler.shared.insightsChanged()
        } catch {
            message = "Couldn't link: \(error.localizedDescription)"
        }
    }
}
