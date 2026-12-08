//
//  OverseerAction.swift
//  Sentient OS macOS
//
//  The vocabulary of the Overseer action registry: what an action is, how risky it is, what it
//  may touch, and how it names notes. Actions are plain data plus one `perform` closure, so the
//  registry can list them, describe them to the agent and run them without knowing any of them.
//  Doc: Overseer/Documentation - Overseer (Actions).md
//

import Foundation

/// How much an action can change, from the user's point of view.
nonisolated enum OverseerRisk: String, Sendable {
    case read           // looks, changes nothing
    case interface      // moves Sentient's own windows; nothing on disk
    case arrange        // opens apps and documents and moves their windows, or saves Sentient's
                        // record of them (Workspaces); quits, closes and deletes nothing
    case reversible     // changes the knowledge base, always recorded in the Chronicle first
    case irreversible   // reserved: no action of this kind exists yet
}

/// The app surface an action may drive. The live one is `OverseerStage`; tests pass a fake.
@MainActor
protocol OverseerInterface: AnyObject, Sendable {
    /// True while the Knowledge editor holds an edit; writes wait rather than race it.
    var editorBusy: Bool { get }
    /// Show these notes lit in the Starchart, opening `open` in the reader if given.
    func spotlight(urls: [URL], open: URL?)
    /// Open this note in the reader with its History sheet showing.
    func showHistory(url: URL)
    /// Open Knowledge's Review sheet: AI changes waiting for Keep or Revert.
    func showReview()
    /// An action changed the knowledge base: refresh what is on screen and schedule a mirror push.
    func vaultChanged()
    /// Run Now for one of the user's agents, passing on what they said. Nil name: no such agent.
    func runAgent(named name: String, asked: String?) -> OverseerAgentRun
}

extension OverseerInterface {
    func runAgent(named name: String, asked: String?) -> OverseerAgentRun {
        OverseerAgentRun(name: nil, report: nil, problem: "Agents can't be run from here.", agents: [])
    }
}

/// What asking an agent to run came to.
nonisolated struct OverseerAgentRun: Sendable, Equatable {
    /// The agent's exact name, or nil when none matched.
    let name: String?
    /// Its report note, vault-relative.
    let report: String?
    /// Why it won't run (not approved, paused, needs fixing), or nil when it's on its way.
    let problem: String?
    /// Every agent's name, for when none matched.
    let agents: [String]
}

nonisolated struct OverseerActionContext: Sendable {
    let root: URL
    let chronicle: Chronicle
    let ui: any OverseerInterface
}

nonisolated struct OverseerAction: Sendable {
    let name: String
    let risk: OverseerRisk
    let summary: String
    /// JSON Schema properties and required keys (the object wrapper is added by the registry).
    let properties: @Sendable () -> [String: Any]
    let required: [String]
    /// Arguments arrive as JSON; the result is JSON. Data keeps both sides Sendable.
    let perform: @Sendable (Data, OverseerActionContext) async throws -> Data
}

nonisolated enum OverseerActionError: LocalizedError, Equatable {
    case arguments(String)
    case notFound(String)
    case ambiguous(String, [String])
    case editorBusy
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .arguments(let detail): "Invalid arguments: \(detail). Use the declared schema."
        case .notFound(let reference): "No note matches \"\(reference)\". Use a vault-relative path or an exact note title."
        case .ambiguous(let reference, let paths):
            "\"\(reference)\" matches several notes: \(paths.joined(separator: ", ")). Pass one of these paths instead."
        case .editorBusy: "The user is editing a note in Knowledge. Nothing was changed. Ask them to save or discard first."
        case .failed(let detail): "The action failed: \(detail). Nothing should be assumed changed."
        }
    }
}

/// Typed access to one call's JSON arguments, rejecting anything the schema does not declare.
nonisolated struct OverseerArguments {
    private let values: [String: Any]

    init(_ data: Data, allowed: Set<String>) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data), let values = object as? [String: Any] else {
            throw OverseerActionError.arguments("expected an object")
        }
        let unknown = Set(values.keys).subtracting(allowed)
        guard unknown.isEmpty else { throw OverseerActionError.arguments("unknown \(unknown.sorted().joined(separator: ", "))") }
        self.values = values
    }

    func string(_ key: String, max: Int = 500) throws -> String {
        guard let value = try optionalString(key, max: max) else { throw OverseerActionError.arguments("\(key) is required") }
        return value
    }

    func optionalString(_ key: String, max: Int = 500) throws -> String? {
        guard let raw = values[key], !(raw is NSNull) else { return nil }
        guard let text = raw as? String else { throw OverseerActionError.arguments("\(key) must be a string") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= max else { throw OverseerActionError.arguments("\(key) must be 1–\(max) characters") }
        return trimmed
    }

    func strings(_ key: String, count: ClosedRange<Int>) throws -> [String] {
        guard let raw = values[key] as? [Any], count.contains(raw.count) else {
            throw OverseerActionError.arguments("\(key) must list \(count.lowerBound)–\(count.upperBound) notes")
        }
        return try raw.map { item in
            guard let text = (item as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty, text.count <= 500 else { throw OverseerActionError.arguments("\(key) entries must be short strings") }
            return text
        }
    }

    func optionalBool(_ key: String) throws -> Bool? {
        guard let raw = values[key], !(raw is NSNull) else { return nil }
        guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
            throw OverseerActionError.arguments("\(key) must be true or false")
        }
        return number.boolValue
    }

    func optionalNumber(_ key: String, range: ClosedRange<Double>) throws -> Double? {
        guard let raw = values[key], !(raw is NSNull) else { return nil }
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              range.contains(number.doubleValue) else {
            throw OverseerActionError.arguments("\(key) must be a number from \(range.lowerBound) to \(range.upperBound)")
        }
        return number.doubleValue
    }
}

/// How actions name notes: a vault-relative path ("Projects/Atlas.md") or a title (the file name
/// without `.md`, any case). Only visible `.md` files inside the vault ever resolve.
nonisolated enum OverseerNotes {
    struct Note: Sendable, Equatable {
        let url: URL
        let path: String
        var title: String { (path as NSString).lastPathComponent.replacingOccurrences(of: ".md", with: "", options: [.anchored, .backwards, .caseInsensitive]) }
    }

    static func resolve(_ reference: String, root: URL) throws -> Note {
        let reference = reference.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reference.isEmpty else { throw OverseerActionError.arguments("empty note reference") }
        let all = list(root: root)
        if reference.contains("/") || reference.lowercased().hasSuffix(".md") {
            var path = reference
            if !path.lowercased().hasSuffix(".md") { path += ".md" }
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            guard !path.hasPrefix("/"), !parts.contains(where: { $0.isEmpty || $0 == ".." || $0.hasPrefix(".") }) else {
                throw OverseerActionError.notFound(reference)
            }
            guard let match = all.first(where: { $0.path == path }) ?? all.first(where: { $0.path.lowercased() == path.lowercased() }) else {
                throw OverseerActionError.notFound(reference)
            }
            return match
        }
        let matches = all.filter { $0.title.lowercased() == reference.lowercased() }
        if matches.count > 1 { throw OverseerActionError.ambiguous(reference, matches.map(\.path)) }
        guard let match = matches.first else { throw OverseerActionError.notFound(reference) }
        return match
    }

    /// Every visible note in the vault, sorted by path. Symlinks are not followed out of the vault.
    static func list(root: URL) -> [Note] {
        let base = root.standardizedFileURL.resolvingSymlinksInPath()
        guard let walker = FileManager.default.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var notes: [Note] = []
        for case let url as URL in walker where url.pathExtension.lowercased() == "md" {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                  let path = Chronicle.relativePath(of: url, root: base) else { continue }
            notes.append(Note(url: root.appendingPathComponent(path), path: path))
        }
        return notes.sorted { $0.path < $1.path }
    }
}

nonisolated enum OverseerJSON {
    static func encode(_ value: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .withoutEscapingSlashes])
    }
    static func timestamp(_ date: Date) -> String {
        Date.ISO8601FormatStyle(timeZone: .current).format(date)
    }
}
