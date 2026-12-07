//
//  WikiLinks.swift
//  Sentient OS macOS
//
//  The one [[wikilink]] extractor, shared by the constellation (SkyGraph) and the Chronicle's
//  link events, so both agree on what counts as a link: `[[X|alias]]` and `[[X#heading]]` both
//  target X. Targets are returned as written; resolving them to notes is the caller's job.
//  Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import Foundation

nonisolated enum WikiLinks {
    /// Every link target in `body`, in order of appearance (duplicates kept).
    static func targets(in body: String) -> [String] {
        body.matches(of: #/\[\[([^\]]+)\]\]/#).compactMap { match in
            var target = Substring(match.output.1)
            if let bar = target.firstIndex(of: "|") { target = target[..<bar] }
            if let hash = target.firstIndex(of: "#") { target = target[..<hash] }
            let trimmed = target.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// Distinct, case-folded targets: what a link event compares between two versions of a note.
    static func targetSet(in body: String) -> Set<String> {
        Set(targets(in: body).map { $0.lowercased() })
    }
}
