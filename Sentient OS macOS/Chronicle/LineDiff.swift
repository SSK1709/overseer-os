//
//  LineDiff.swift
//  Sentient OS macOS
//
//  Line-level diff for the note History view: unchanged, added and removed lines in reading
//  order, with long unchanged stretches folded so the changes stay in view.
//  Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import Foundation

nonisolated enum LineDiff {
    enum Line: Equatable, Sendable {
        case same(String)
        case added(String)
        case removed(String)
        /// A folded run of unchanged lines.
        case skipped(Int)
    }

    /// Diff `old` → `new`, keeping `context` unchanged lines around each change.
    static func lines(from old: String, to new: String, context: Int = 3) -> [Line] {
        let a = split(old), b = split(new)
        let difference = b.difference(from: a)
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in difference {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var merged: [Line] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removed.contains(i) { merged.append(.removed(a[i])); i += 1 }
            else if j < b.count, inserted.contains(j) { merged.append(.added(b[j])); j += 1 }
            else if i < a.count, j < b.count { merged.append(.same(a[i])); i += 1; j += 1 }
            else if i < a.count { merged.append(.removed(a[i])); i += 1 }
            else { merged.append(.added(b[j])); j += 1 }
        }
        return fold(merged, context: context)
    }

    /// Counts for a one-line summary ("+12 −3").
    static func counts(_ lines: [Line]) -> (added: Int, removed: Int) {
        lines.reduce(into: (0, 0)) { total, line in
            if case .added = line { total.0 += 1 }
            if case .removed = line { total.1 += 1 }
        }
    }

    private static func split(_ text: String) -> [String] {
        text.isEmpty ? [] : text.components(separatedBy: "\n")
    }

    private static func fold(_ lines: [Line], context: Int) -> [Line] {
        let changed = lines.indices.filter { if case .same = lines[$0] { false } else { true } }
        guard !changed.isEmpty else { return lines.isEmpty ? [] : [.skipped(lines.count)] }
        var keep = Set<Int>()
        for index in changed {
            for k in max(0, index - context)...min(lines.count - 1, index + context) { keep.insert(k) }
        }
        var result: [Line] = []
        var run = 0
        for (index, line) in lines.enumerated() {
            if keep.contains(index) {
                if run > 0 { result.append(.skipped(run)); run = 0 }
                result.append(line)
            } else {
                run += 1
            }
        }
        if run > 0 { result.append(.skipped(run)) }
        return result
    }
}
