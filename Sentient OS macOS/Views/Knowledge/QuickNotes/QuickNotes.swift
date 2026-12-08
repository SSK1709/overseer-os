//
//  QuickNotes.swift
//  Sentient OS macOS
//
//  Quick Notes: jottings kept like the Notes app on an iPhone, apart from the solar systems. Each
//  is a Markdown file in the vault's `Quick Notes/` folder: its first line is its title, the next
//  its preview, newest edit first, pinned ones on top. A pinned note carries `pinned: true` in its
//  frontmatter. They stay out of the sky and the Derelict, but they're notes like any other
//  (search, the reader, Sidekick can read them), and knowledge updates keep the folder untouched
//  (OverseerAgentRegistry.preservedFolders). Deleting one moves it to the macOS Trash as a recorded change.
//  Pure (files and text); the drop-down is QuickNotesPanel, Sidekick's way in is
//  `overseer_add_note` (KnowledgeActions).
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import Foundation

nonisolated enum QuickNotes {
    static let folder = "Quick Notes"

    struct Note: Identifiable, Equatable, Sendable {
        let url: URL
        var text: String            // the body, frontmatter removed
        var pinned: Bool
        var modified: Date
        var id: URL { url }
        var title: String { QuickNotes.title(text) }
        var preview: String { QuickNotes.preview(text) }
    }

    static func directory(root: URL) -> URL { root.appendingPathComponent(folder, isDirectory: true) }

    /// Whether a path (absolute or vault-relative) is inside Quick Notes.
    static func contains(_ path: String, root: URL? = nil) -> Bool {
        if let root {
            let base = root.standardizedFileURL.path + "/" + folder + "/"
            return path.hasPrefix(base)
        }
        return path.hasPrefix(folder + "/")
    }

    // MARK: Reading

    /// Every quick note: pinned first, then the latest edit first.
    static func all(root: URL) -> [Note] {
        let fm = FileManager.default
        let dir = directory(root: root)
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        let notes = names.filter { $0.lowercased().hasSuffix(".md") && !$0.hasPrefix(".") }.compactMap { name -> Note? in
            let url = dir.appendingPathComponent(name)
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let modified = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? .distantPast
            let (pinned, body) = parse(raw)
            return Note(url: url, text: body, pinned: pinned, modified: modified)
        }
        return sorted(notes)
    }

    static func sorted(_ notes: [Note]) -> [Note] {
        notes.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            if $0.modified != $1.modified { return $0.modified > $1.modified }
            return $0.url.lastPathComponent < $1.url.lastPathComponent
        }
    }

    /// The file's frontmatter flag and its body.
    static func parse(_ raw: String) -> (pinned: Bool, body: String) {
        guard raw.hasPrefix("---\n") else { return (false, raw) }
        let rest = raw.dropFirst(4)
        guard let end = rest.range(of: "\n---\n") ?? (rest.hasSuffix("\n---") ? rest.range(of: "\n---", options: .backwards) : nil)
        else { return (false, raw) }
        let front = rest[rest.startIndex..<end.lowerBound]
        let pinned = front.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "pinned: true" }
        return (pinned, String(rest[end.upperBound...]))
    }

    static func file(_ text: String, pinned: Bool) -> String {
        pinned ? "---\npinned: true\n---\n" + text : text
    }

    // MARK: Title, preview, dates (as the Notes app shows them)

    private static func lines(_ text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .map { line in
                var l = Substring(line)
                while l.first == "#" { l = l.dropFirst() }
                return l.trimmingCharacters(in: .whitespaces)
            }
            .filter { !$0.isEmpty }
    }

    static func title(_ text: String) -> String {
        let t = lines(text).first ?? ""
        return t.isEmpty ? "New Note" : (t.count > 120 ? String(t.prefix(119)) + "…" : t)
    }

    static func preview(_ text: String) -> String {
        let l = lines(text)
        guard l.count > 1 else { return "No additional text" }
        let p = l[1]
        return p.count > 140 ? String(p.prefix(139)) + "…" : p
    }

    static func isBlank(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The list's date: the time today, "Yesterday", the weekday this week, else the date.
    static func dateLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone))
        }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) { return "Yesterday" }
        let startToday = calendar.startOfDay(for: now)
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: startToday), date >= weekAgo, date < now {
            var f = Date.FormatStyle().weekday(.wide)
            f.timeZone = calendar.timeZone
            return date.formatted(f)
        }
        var f = Date.FormatStyle().day(.defaultDigits).month(.defaultDigits).year(.twoDigits)
        f.timeZone = calendar.timeZone
        return date.formatted(f)
    }

    /// The list's sections, as in Notes: Pinned, Today, Yesterday, Previous 7 Days,
    /// Previous 30 Days, then each month ("November", or "November 2025" in another year).
    static func sections(_ notes: [Note], now: Date = Date(), calendar: Calendar = .current) -> [(title: String, notes: [Note])] {
        var out: [(title: String, notes: [Note])] = []
        func add(_ title: String, _ n: Note) {
            if out.last?.title == title { out[out.count - 1].notes.append(n) } else { out.append((title, [n])) }
        }
        let startToday = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: startToday) ?? startToday
        let week = calendar.date(byAdding: .day, value: -7, to: startToday) ?? startToday
        let month = calendar.date(byAdding: .day, value: -30, to: startToday) ?? startToday
        for n in sorted(notes) {
            if n.pinned { add("Pinned", n); continue }
            let d = n.modified
            if d >= startToday { add("Today", n) }
            else if d >= yesterday { add("Yesterday", n) }
            else if d >= week { add("Previous 7 Days", n) }
            else if d >= month { add("Previous 30 Days", n) }
            else {
                var f = Date.FormatStyle().month(.wide)
                if calendar.component(.year, from: d) != calendar.component(.year, from: now) { f = f.year() }
                f.timeZone = calendar.timeZone
                add(d.formatted(f), n)
            }
        }
        return out
    }

    /// The search: every word somewhere in the note, case and accents ignored.
    static func search(_ notes: [Note], _ query: String) -> [Note] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return notes }
        return notes.filter { n in
            words.allSatisfy { n.text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    // MARK: Writing

    /// A new file name from the moment it was made: "2026-12-07 22.15.03.md" ("… 2.md" if taken).
    static func newURL(root: URL, now: Date = Date(), calendar: Calendar = .current) -> URL {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: now)
        let stem = String(format: "%04d-%02d-%02d %02d.%02d.%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
        let dir = directory(root: root)
        var url = dir.appendingPathComponent(stem + ".md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(stem) \(n).md"); n += 1
        }
        return url
    }

    /// Write a new quick note and return it.
    @discardableResult
    static func create(_ text: String, root: URL, now: Date = Date(), pinned: Bool = false) throws -> Note {
        let url = newURL(root: root, now: now)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try file(text, pinned: pinned).write(to: url, atomically: true, encoding: .utf8)
        return Note(url: url, text: text, pinned: pinned, modified: now)
    }

    /// Save a note's text and pin (only when they changed).
    static func save(_ note: Note) throws {
        let next = file(note.text, pinned: note.pinned)
        if let current = try? String(contentsOf: note.url, encoding: .utf8), current == next { return }
        try FileManager.default.createDirectory(at: note.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try next.write(to: note.url, atomically: true, encoding: .utf8)
    }
}
