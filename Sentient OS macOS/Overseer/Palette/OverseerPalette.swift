//
//  OverseerPalette.swift
//  Sentient OS macOS
//
//  The command palette in the notch: while the user types in Sidekick's field, a few matching
//  notes, saved workspaces and Sentient commands appear under it. ↓/↑ pick one and ⏎ runs it; with nothing picked,
//  ⏎ still sends the text to Sidekick, so the palette never takes a request away. Matching is pure
//  and fast (titles already in memory); running goes through OverseerStage like Sidekick's actions.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation

nonisolated enum OverseerPalette {
    static let maxRows = 5
    /// Longer text is a request for Sidekick, not a search; the palette stays out of the way.
    static let maxQueryLength = 40

    struct Item: Identifiable, Equatable, Sendable {
        enum Action: Equatable, Sendable {
            case openNote(URL)
            case noteHistory(URL)
            case showInSky(URL)
            case starchart
            case review
            case workspace(UUID)
        }
        let title: String
        let subtitle: String
        let symbol: String
        let action: Action
        var id: String {
            switch action {
            case .openNote(let url): "open:" + url.path
            case .noteHistory(let url): "history:" + url.path
            case .showInSky(let url): "sky:" + url.path
            case .starchart: "starchart"
            case .review: "review"
            case .workspace(let id): "workspace:" + id.uuidString
            }
        }
    }

    /// A saved workspace, as the palette offers it (Overseer/Workspaces).
    struct Workspace: Equatable, Sendable {
        let id: UUID
        let name: String
        let detail: String
    }

    private struct Command {
        let words: [String]
        let item: Item
    }

    /// Up to `maxRows` items for `query`, best first. Empty when the text looks like a request.
    static func items(for query: String, notes: [OverseerNotes.Note], pendingReviews: Int, workspaces: [Workspace] = []) -> [Item] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= maxQueryLength, !trimmed.contains("\n") else { return [] }
        let lower = trimmed.lowercased()

        // "history atlas" / "open atlas" / "find atlas": a verb narrows what a note match does.
        let verbs: [(prefix: String, make: (OverseerNotes.Note) -> Item)] = [
            ("history ", { item(.noteHistory($0.url), $0, "Show History", "clock.arrow.circlepath") }),
            ("open ", { item(.openNote($0.url), $0, "Open in Knowledge", "doc.plaintext") }),
            ("find ", { item(.showInSky($0.url), $0, "Show in the Starchart", "sparkles") }),
            ("show ", { item(.showInSky($0.url), $0, "Show in the Starchart", "sparkles") }),
        ]
        // "restore research" / "workspace research": only workspaces; "workspaces" alone lists them.
        for prefix in ["restore ", "workspace "] where lower.hasPrefix(prefix) {
            let rest = String(lower.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return workspaces.compactMap { w in score(rest, in: w.name.lowercased()).map { ($0, w) } }
                .sorted { $0.0 > $1.0 }.prefix(maxRows).map { workspaceItem($0.1) }
        }
        if ["workspace", "workspaces"].contains(lower) { return workspaces.prefix(maxRows).map(workspaceItem) }

        for verb in verbs where lower.hasPrefix(verb.prefix) {
            let rest = String(lower.dropFirst(verb.prefix.count)).trimmingCharacters(in: .whitespaces)
            guard rest.count >= 2 else { return [] }
            return ranked(notes, rest).prefix(maxRows).map(verb.make)
        }

        var results: [(score: Int, item: Item)] = []
        let commands = [
            Command(words: ["starchart", "star chart", "galaxy", "solar systems", "constellation", "sky", "stars", "graph"],
                    item: Item(title: "The Starchart", subtitle: "Open your knowledge as a galaxy",
                               symbol: "sparkles", action: .starchart)),
            Command(words: ["review", "ai changes", "changes", "nightly", "what changed"],
                    item: Item(title: pendingReviews > 0 ? "Review \(pendingReviews) AI change\(pendingReviews == 1 ? "" : "s")" : "Review AI changes",
                               subtitle: pendingReviews > 0 ? "Keep or revert what the nightly update changed" : "Nothing waiting right now",
                               symbol: "checklist", action: .review)),
        ]
        for command in commands {
            if let score = command.words.compactMap({ score(lower, in: $0) }).max() {
                results.append((score + 5, command.item))       // a named command beats a loose note match
            }
        }
        for w in workspaces {
            if let score = score(lower, in: w.name.lowercased()) { results.append((score + 4, workspaceItem(w))) }
        }
        for note in ranked(notes, lower) {
            results.append((score(lower, in: note.title.lowercased()) ?? 0, item(.openNote(note.url), note, nil, "doc.plaintext")))
        }
        return results.sorted { $0.score > $1.score }.prefix(maxRows).map(\.item)
    }

    /// Notes whose title matches, best first (prefix, then word start, then anywhere; shorter first).
    static func ranked(_ notes: [OverseerNotes.Note], _ query: String) -> [OverseerNotes.Note] {
        notes.compactMap { note -> (Int, OverseerNotes.Note)? in
            score(query, in: note.title.lowercased()).map { ($0, note) }
        }
        .sorted { $0.0 != $1.0 ? $0.0 > $1.0 : ($0.1.title.count != $1.1.title.count ? $0.1.title.count < $1.1.title.count : $0.1.path < $1.1.path) }
        .map(\.1)
    }

    /// 30 exact, 20 prefix, 10 word prefix, 3 substring (queries of 3+ characters), else nil.
    static func score(_ query: String, in text: String) -> Int? {
        if text == query { return 30 }
        if text.hasPrefix(query) { return 20 }
        if text.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { return 10 }
        if query.count >= 3, text.contains(query) { return 3 }
        return nil
    }

    private static func workspaceItem(_ w: Workspace) -> Item {
        Item(title: "Restore “\(w.name)”", subtitle: "Workspace · " + w.detail, symbol: "square.stack.3d.up", action: .workspace(w.id))
    }

    private static func item(_ action: Item.Action, _ note: OverseerNotes.Note, _ verb: String?, _ symbol: String) -> Item {
        let folder = (note.path as NSString).deletingLastPathComponent
        let place = folder.isEmpty ? "Knowledge" : folder
        return Item(title: note.title, subtitle: verb.map { "\($0) · \(place)" } ?? place, symbol: symbol, action: action)
    }
}
