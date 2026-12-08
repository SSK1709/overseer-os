//
//  Derelict.swift
//  Sentient OS macOS
//
//  The Derelict: an area of the Starchart, held apart from the galaxy like the obelisk's system,
//  where notes that are gone drift round a dead ivory-and-gold vessel overrun by a blight. A lost note is any note the
//  Chronicle saw deleted and that isn't back in the vault: deleted by you (the editor, Finder,
//  another app) or dropped by the nightly knowledge update. Its last text is still in the
//  Chronicle, so it can be reborn: written back to its old path as a recorded change (History shows
//  it, and it can be undone), after which it rejoins its own solar system.
//  The wreck is always there, so the Derelict exists even when nothing has been lost.
//  Identities: `overseer-wreck:derelict` (the ship), `overseer-lost:<slug of the path>`.
//  Drawn by SkyRenderer.drawWreck / drawLost; rebirth from a click or right-click (NightSkyView).
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import Foundation

nonisolated enum Derelict {
    static let system = "The Derelict"
    static let title = "The Derelict"
    static var id: URL { SkyEntityKind.wreck.identity("derelict")! }
    /// Most lost notes the sky shows (newest first): an old graveyard shouldn't swamp the sky.
    static let limit = 60

    struct Lost: Sendable, Equatable {
        let path: String             // vault-relative, where it lived
        let title: String
        let deleted: Date
        let byUpdate: Bool           // the knowledge update dropped it (else you, or another app)
        let hash: String             // its last version's content
        let size: Int
        var id: URL { Derelict.identity(path) }
    }

    static func identity(_ path: String) -> URL {
        SkyEntityKind.lost.identity(path) ?? URL(string: "\(SkyEntityKind.lostScheme):note")!
    }

    /// Every note deleted and not back, newest deletion first, with a recoverable last version.
    static func lost(root: URL, chronicle: Chronicle = .shared, limit: Int = limit) -> [Lost] {
        var latest: [String: Chronicle.Event] = [:]
        for e in chronicle.events(since: .distantPast) where e.kind == .deleted && e.path.lowercased().hasSuffix(".md") {
            latest[e.path] = e                                            // events come oldest first
        }
        let reports = AgentContract.folder + "/" + AgentContract.reportsFolder + "/"
        let fm = FileManager.default
        var out: [Lost] = []
        for (path, e) in latest.sorted(by: { $0.value.at > $1.value.at }) {
            guard out.count < limit, !path.hasPrefix(reports), !QuickNotes.contains(path),
                  !fm.fileExists(atPath: root.appendingPathComponent(path).path),
                  let version = chronicle.versions(of: path).first, chronicle.content(hash: version.hash) != nil else { continue }
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            out.append(Lost(path: path, title: name, deleted: e.at, byUpdate: e.reason == .ai, hash: version.hash, size: version.size))
        }
        return out
    }

    static func find(_ id: URL, root: URL, chronicle: Chronicle = .shared) -> Lost? {
        lost(root: root, chronicle: chronicle, limit: .max).first { $0.id == id }
    }

    enum RebirthError: Error, CustomStringConvertible {
        case occupied, unreadable
        var description: String {
            switch self {
            case .occupied: "A note already lives at that path."
            case .unreadable: "Its last version couldn't be read."
            }
        }
    }

    /// Write its last version back where it lived, as a recorded change.
    static func rebirth(_ lost: Lost, root: URL, chronicle: Chronicle = .shared) throws {
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent(lost.path).path) else { throw RebirthError.occupied }
        guard let text = chronicle.content(hash: lost.hash) else { throw RebirthError.unreadable }
        try chronicle.restore(path: lost.path, content: text, root: root, reason: .restore)
    }

    /// The hover card's line: when and how it was lost, then its first words.
    static func preview(_ lost: Lost, chronicle: Chronicle = .shared) -> String {
        let when = lost.deleted.formatted(date: .abbreviated, time: .omitted)
        let how = lost.byUpdate ? "Dropped by the knowledge update \(when)" : "Deleted \(when)"
        let body = chronicle.content(hash: lost.hash).map(firstLine) ?? ""
        return body.isEmpty ? how + "." : how + " · " + body
    }

    static func firstLine(_ text: String) -> String {
        var lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeSubrange(0...end) }
        let line = lines.first { !$0.isEmpty && !$0.hasPrefix("#") } ?? ""
        return line.count > 140 ? String(line.prefix(139)) + "…" : line
    }
}

/// The wreck and the notes drifting round it.
struct DerelictSource: SkyEntitySource {
    var kind: SkyEntityKind { .lost }

    func entities(in vault: KnowledgeVault) -> [SkyEntity] {
        Self.lostEntities(root: vault.root)
    }

    nonisolated static func lostEntities(root: URL, chronicle: Chronicle = .shared) -> [SkyEntity] {
        Derelict.lost(root: root, chronicle: chronicle).map { lost in
            SkyEntity(id: lost.id, title: lost.title, preview: Derelict.preview(lost, chronicle: chronicle),
                      system: Derelict.system, weight: max(60, min(1500, lost.size / 6)))
        }
    }
}

struct WreckSource: SkyEntitySource {
    var kind: SkyEntityKind { .wreck }

    func entities(in vault: KnowledgeVault) -> [SkyEntity] {
        Self.entities(lostCount: Derelict.lost(root: vault.root).count)
    }

    nonisolated static func entities(lostCount n: Int) -> [SkyEntity] {
        let line = n == 0 ? "Nothing has been lost. Deleted notes drift here, and can be reborn."
            : "\(n) lost note\(n == 1 ? "" : "s") drift\(n == 1 ? "s" : "") here. Click one to rebirth it."
        return [SkyEntity(id: Derelict.id, title: Derelict.title, preview: line, system: Derelict.system, weight: 4000)]
    }
}
