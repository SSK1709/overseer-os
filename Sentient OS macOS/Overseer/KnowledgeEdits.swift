//
//  KnowledgeEdits.swift
//  Sentient OS macOS
//
//  Small, recorded edits to notes, shared by Sidekick's Overseer actions (reason `agent`) and the
//  Constellation View's direct manipulation (reason `editor`). Each edit runs inside
//  Chronicle.recordChange and returns enough to undo itself.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation

nonisolated enum KnowledgeEdits {
    struct Link: Sendable, Equatable {
        let from: OverseerNotes.Note
        let to: OverseerNotes.Note
        let target: String          // what goes inside [[…]]
        let linked: Bool            // false: it already linked there; nothing written
        let previous: String        // the note's text before
        let written: String         // the note's text after (== previous when nothing was written)
    }

    /// Append `Related: [[Target]]` to `from` unless it already links to `to`. The link uses the
    /// target's title, or its path when another note shares that title.
    static func link(from: OverseerNotes.Note, to: OverseerNotes.Note, root: URL, chronicle: Chronicle,
                     reason: Chronicle.Reason) throws -> Link {
        guard from != to else { throw OverseerActionError.arguments("a note cannot link to itself") }
        let pathTarget = String(to.path.dropLast(3))
        let titleIsUnique = OverseerNotes.list(root: root).filter { $0.title.lowercased() == to.title.lowercased() }.count == 1
        let target = titleIsUnique ? to.title : pathTarget
        do {
            return try chronicle.recordChange(root: root, reason: reason) {
                let text = try String(contentsOf: from.url, encoding: .utf8)
                let existing = WikiLinks.targetSet(in: text)
                if existing.contains(pathTarget.lowercased()) || (titleIsUnique && existing.contains(to.title.lowercased())) {
                    return Link(from: from, to: to, target: target, linked: false, previous: text, written: text)
                }
                let separator = text.isEmpty || text.hasSuffix("\n\n") ? "" : (text.hasSuffix("\n") ? "\n" : "\n\n")
                let written = text + separator + "Related: [[\(target)]]\n"
                try written.write(to: from.url, atomically: true, encoding: .utf8)
                return Link(from: from, to: to, target: target, linked: true, previous: text, written: written)
            }
        } catch let error as OverseerActionError { throw error }
        catch { throw OverseerActionError.failed(error.localizedDescription) }
    }

    /// Put the note back as it was before `link`, only if nobody has changed it since.
    /// Returns false (and writes nothing) when the note moved on.
    static func undo(_ link: Link, root: URL, chronicle: Chronicle, reason: Chronicle.Reason) throws -> Bool {
        guard link.linked else { return false }
        guard (try? String(contentsOf: link.from.url, encoding: .utf8)) == link.written else { return false }
        do { try chronicle.restore(path: link.from.path, content: link.previous, root: root, reason: reason) }
        catch { throw OverseerActionError.failed(error.localizedDescription) }
        return true
    }

    /// A note for a URL inside the vault, or nil.
    static func note(for url: URL, root: URL) -> OverseerNotes.Note? {
        guard let path = Chronicle.relativePath(of: url, root: root), path.lowercased().hasSuffix(".md"),
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return OverseerNotes.Note(url: url, path: path)
    }
}
