//
//  RelatedNotes.swift
//  Sentient OS macOS
//
//  Related notes, computed on the Mac with no model: notes that don't link to this one yet but
//  share its links (both link to the same notes, or are linked from the same notes) or its words
//  (TF-IDF over titles and bodies). Shown under a note in the reader, each with why it's related.
//  Doc: Overseer/Insights/Documentation - Knowledge Insights.md
//

import Foundation

nonisolated enum RelatedNotes {
    struct Match: Sendable, Equatable {
        let path: String
        let score: Double
        let why: String
    }

    static let minimumScore = 0.12

    /// Up to `limit` notes related to `path` that it doesn't already link with, strongest first.
    static func related(to path: String, in notes: [KnowledgeInsights.Note], limit: Int = 5) -> [Match] {
        guard let me = notes.firstIndex(where: { $0.path == path }) else { return [] }
        let links = linkSets(notes)
        let vectors = tfidf(notes)
        let mine = links.out[me].union(links.in[me])
        var matches: [Match] = []
        for j in notes.indices where j != me && !mine.contains(j) {
            let theirs = links.out[j].union(links.in[j])
            let shared = mine.intersection(theirs).sorted()
            let cosine = cos(vectors[me], vectors[j])
            let score = 0.35 * Double(min(shared.count, 3)) + cosine
            guard score >= minimumScore else { continue }
            let why: String
            if let first = shared.first {
                let name = notes[first].title
                why = shared.count == 1 ? "Both connect to \(name)" : "Both connect to \(name) and \(shared.count - 1) more"
            } else {
                let words = sharedWords(vectors[me], vectors[j], 3)
                why = words.isEmpty ? "Similar subject" : "Both mention " + words.joined(separator: ", ")
            }
            matches.append(Match(path: notes[j].path, score: score, why: why))
        }
        return Array(matches.sorted { $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path }.prefix(limit))
    }

    // MARK: Links

    /// Each note's outgoing and incoming links, as indices into `notes`.
    static func linkSets(_ notes: [KnowledgeInsights.Note]) -> (out: [Set<Int>], in: [Set<Int>]) {
        var byName: [String: Int] = [:]
        for (i, n) in notes.enumerated() {
            byName[n.title.lowercased()] = byName[n.title.lowercased()] ?? i
            byName[String(n.path.dropLast(3)).lowercased()] = i
        }
        var out = [Set<Int>](repeating: [], count: notes.count)
        var inc = [Set<Int>](repeating: [], count: notes.count)
        for (i, n) in notes.enumerated() {
            for t in WikiLinks.targetSet(in: n.text) {
                guard let j = byName[t], j != i else { continue }
                out[i].insert(j); inc[j].insert(i)
            }
        }
        return (out, inc)
    }

    // MARK: Words

    typealias Vector = [String: Double]

    static func tokens(_ text: String) -> [String] {
        let stripped = text.replacingOccurrences(of: #"\[\[[^\]]*\]\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
        return stripped.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            .filter { $0.count >= 4 && !stopwords.contains($0) && !$0.allSatisfy(\.isNumber) }
    }

    static func tfidf(_ notes: [KnowledgeInsights.Note]) -> [Vector] {
        let docs = notes.map { n -> [String: Int] in
            var tf: [String: Int] = [:]
            for t in tokens(n.title) { tf[t, default: 0] += 3 }           // a title word counts more
            for t in tokens(n.text) { tf[t, default: 0] += 1 }
            return tf
        }
        var df: [String: Int] = [:]
        for d in docs { for t in d.keys { df[t, default: 0] += 1 } }
        let n = Double(max(notes.count, 1))
        return docs.map { d in
            var v: Vector = [:]
            for (t, c) in d where (df[t] ?? 0) < notes.count || notes.count <= 2 {
                v[t] = (1 + log(Double(c))) * log(1 + n / Double(df[t] ?? 1))
            }
            let norm = sqrt(v.values.reduce(0) { $0 + $1 * $1 })
            if norm > 0 { for k in v.keys { v[k]! /= norm } }
            return v
        }
    }

    static func cos(_ a: Vector, _ b: Vector) -> Double {
        let (small, big) = a.count < b.count ? (a, b) : (b, a)
        return small.reduce(0) { $0 + $1.value * (big[$1.key] ?? 0) }
    }

    static func sharedWords(_ a: Vector, _ b: Vector, _ k: Int) -> [String] {
        var both: [(word: String, weight: Double)] = []
        for (t, w) in a { if let x = b[t] { both.append((t, w * x)) } }
        both.sort { $0.weight != $1.weight ? $0.weight > $1.weight : $0.word < $1.word }
        return both.prefix(k).map(\.word)
    }

    static let stopwords = Set("""
    about after again also because been before being between both could does doing down during each even every
    from have having here into itself just like made make many more most much must only other over same should some such
    than that their them then there these they this those through under until upon very were what when where which while
    will with within would your yours note notes related user users theirs
    """.split(whereSeparator: \.isWhitespace).map(String.init))
}
