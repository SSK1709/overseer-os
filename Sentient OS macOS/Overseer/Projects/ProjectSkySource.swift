//
//  ProjectSkySource.swift
//  Sentient OS macOS
//
//  Projects in the Starchart: one body per `Overseer Projects/<Name>.md` in the knowledge base (the
//  file name is the project's name). A folder of its own, not `Projects/`, so it never claims notes
//  the nightly update files under a folder of that name. A short frontmatter places it, the body describes it, and every
//  [[wikilink]] in the body threads the project to that note.
//
//      ---
//      system: Career and Projects      the solar system it joins (default: Projects)
//      status: planned                  shown on the hover card (free text, optional)
//      ---
//      # Qahwa
//      A cafe discovery iOS app. See [[Shayaan Khan CV and Professional Profile]].
//
//  The file itself is shown as the project rather than as a note (SkyGraph.merge), and opening the
//  project opens it. The folder is kept through knowledge base updates like Agents/
//  (OverseerAgentRegistry.preserve, called from VaultGenerator.swapStagingIntoVault).
//  Registered in SkyEntitySources.all. Doc: Overseer/Agents/Documentation - Agents.md (Projects)
//

import Foundation

struct ProjectSkySource: SkyEntitySource {
    nonisolated static let folder = "Overseer Projects"
    nonisolated static let defaultSystem = "Projects"

    var kind: SkyEntityKind { .project }

    func entities(in vault: KnowledgeVault) -> [SkyEntity] {
        Self.entities(root: vault.root, titleIndex: vault.titleIndex)
    }

    /// `titleIndex`: lowercased note title → note URL, for resolving the body's wikilinks.
    nonisolated static func entities(root: URL, titleIndex: [String: URL], now: Date = Date()) -> [SkyEntity] {
        let dir = root.appendingPathComponent(folder, isDirectory: true)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return names.filter { $0.lowercased().hasSuffix(".md") && !$0.hasPrefix(".") }.sorted().compactMap { file -> SkyEntity? in
            let url = dir.appendingPathComponent(file)
            let name = url.deletingPathExtension().lastPathComponent
            guard let id = SkyEntityKind.project.identity(name),
                  let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let (fields, body) = frontmatter(text)
            let links: [URL] = WikiLinks.targets(in: body).compactMap { target in
                let stem = (target as NSString).lastPathComponent.lowercased()
                return (titleIndex[target.lowercased()] ?? titleIndex[stem])?.standardizedFileURL
            }
            var unique: [URL] = []
            for l in links where l != url.standardizedFileURL && !unique.contains(l) { unique.append(l) }
            let line = firstLine(body)
            let status = fields["status"].flatMap { $0.isEmpty ? nil : $0 }
            let preview = [status.map { $0.prefix(1).uppercased() + $0.dropFirst() }, line.isEmpty ? nil : line]
                .compactMap { $0 }.joined(separator: " · ")
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            return SkyEntity(id: id, title: name, preview: preview,
                             system: fields["system"].flatMap { $0.isEmpty ? nil : $0 } ?? defaultSystem,
                             links: unique, document: url,
                             weight: max(300, body.count / 4),
                             recentlyChanged: modified.map { now.timeIntervalSince($0) < 86_400 } ?? false)
        }
    }

    /// `key: value` lines between leading `---` lines (keys lowercased), and the rest.
    nonisolated static func frontmatter(_ text: String) -> ([String: String], String) {
        let lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return ([:], text) }
        var fields: [String: String] = [:]
        for line in lines[1..<end] {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, let q = value.first, q == "\"" || q == "'", value.last == q { value = String(value.dropFirst().dropLast()) }
            fields[key] = value
        }
        return (fields, lines[(end + 1)...].joined(separator: "\n"))
    }

    /// The body's first line of prose, plain, for the hover card.
    nonisolated static func firstLine(_ body: String) -> String {
        for raw in body.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("---") { continue }
            if line.hasPrefix("- ") || line.hasPrefix("> ") { line = String(line.dropFirst(2)) }
            line = line.replacing(#/\[\[([^\]|]+\|)?([^\]]+)\]\]/#) { String($0.output.2) }
                .replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            return line.count > 150 ? String(line.prefix(149)) + "…" : line
        }
        return ""
    }
}
