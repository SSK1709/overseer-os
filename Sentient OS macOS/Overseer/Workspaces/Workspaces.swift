//
//  Workspaces.swift
//  Sentient OS macOS
//
//  Workspaces: a named set of apps, their windows (where they were and what they showed), the
//  documents those windows had open, and notes from Knowledge, optionally tied to a project in the
//  Starchart. "Save what's open" records the Mac as it is; Restore opens the apps and documents
//  again, puts each window back where it was and lights the notes. Restoring is best-effort: a
//  window is placed only when Accessibility is allowed and the app lets its windows be moved, and
//  macOS gives no way to move a window to another Space or into full screen.
//  Pure Foundation and CoreGraphics; the live side is WorkspaceManager.
//  Doc: Overseer/Workspaces/Documentation - Workspaces.md
//

import Foundation
import CoreGraphics

nonisolated enum Workspaces {
    static let maxWorkspaces = 40, maxApps = 30, maxWindowsPerApp = 12, maxNotes = 20, maxName = 60
    /// Smaller than this is a palette, a toolbar or a popover, not a window worth restoring.
    static let minimumWindow = CGSize(width: 120, height: 80)

    // MARK: What a workspace holds

    /// A rectangle in global screen coordinates, origin at the top left of the main display
    /// (Accessibility's coordinates).
    struct Frame: Codable, Sendable, Equatable {
        var x: Double, y: Double, width: Double, height: Double
        init(_ r: CGRect) { x = r.origin.x; y = r.origin.y; width = r.width; height = r.height }
        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }

    struct Window: Codable, Sendable, Equatable {
        var title: String?
        /// A file path, when the app reports the window's document.
        var document: String?
        var frame: Frame
        var minimized: Bool = false
    }

    struct App: Codable, Sendable, Equatable {
        let bundleID: String
        var name: String
        var windows: [Window]
        var hidden: Bool = false
        /// The documents its windows had open, once each, in window order.
        var documents: [String] {
            var seen: [String] = []
            for d in windows.compactMap(\.document) where !seen.contains(d) { seen.append(d) }
            return seen
        }
    }

    struct Workspace: Codable, Sendable, Equatable, Identifiable {
        let id: UUID
        var name: String
        /// The project in the Starchart it belongs to (an `Overseer Projects/<name>.md` file's name).
        var project: String?
        var apps: [App]
        /// Vault-relative note paths, opened in Knowledge on restore.
        var notes: [String]
        /// The app that was in front, brought forward last.
        var front: String?
        let created: Date
        var updated: Date
        var restored: Date?

        var windowCount: Int { apps.reduce(0) { $0 + $1.windows.count } }

        /// "4 apps · 7 windows · 3 notes"
        var detail: String {
            var parts = [count(apps.count, "app")]
            if windowCount > 0 { parts.append(count(windowCount, "window")) }
            if !notes.isEmpty { parts.append(count(notes.count, "note")) }
            return parts.joined(separator: " · ")
        }
    }

    static func count(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

    // MARK: Capture

    /// The Mac as it is, read by WorkspaceManager.
    struct LiveWindow: Sendable, Equatable {
        var title: String?
        var document: String?
        var frame: CGRect
        var minimized: Bool = false
        /// A standard document window (not a sheet, panel, dialog or floating palette).
        var standard: Bool = true
    }

    struct LiveApp: Sendable, Equatable {
        let bundleID: String
        let name: String
        var hidden: Bool = false
        var windows: [LiveWindow]
    }

    /// A workspace of what's open: apps with at least one real window (Sentient, the lock screen
    /// and password managers never), their windows and documents, and the notes given.
    static func capture(name: String, project: String?, apps live: [LiveApp], front: String?, notes: [String],
                        now: Date, id: UUID = UUID(), created: Date? = nil, restored: Date? = nil) -> Workspace {
        var apps: [App] = []
        for app in live where !SessionMemory.ignored(app.bundleID) && !apps.contains(where: { $0.bundleID == app.bundleID }) {
            let windows = app.windows
                .filter { $0.standard && $0.frame.width >= minimumWindow.width && $0.frame.height >= minimumWindow.height }
                .prefix(maxWindowsPerApp)
                .map { Window(title: clean($0.title, 200), document: $0.document, frame: Frame($0.frame), minimized: $0.minimized) }
            guard !windows.isEmpty else { continue }
            apps.append(App(bundleID: app.bundleID, name: clean(app.name, 80) ?? app.bundleID, windows: Array(windows), hidden: app.hidden))
            if apps.count == maxApps { break }
        }
        var unique: [String] = []
        for n in notes where !unique.contains(n) && unique.count < maxNotes { unique.append(n) }
        return Workspace(id: id, name: name, project: project, apps: apps, notes: unique,
                         front: apps.contains { $0.bundleID == front } ? front : nil,
                         created: created ?? now, updated: now, restored: restored)
    }

    /// The same workspace, refilled with what's open now (its name, project and history kept).
    static func recapture(_ old: Workspace, apps: [LiveApp], front: String?, notes: [String], now: Date) -> Workspace {
        capture(name: old.name, project: old.project, apps: apps, front: front, notes: notes,
                now: now, id: old.id, created: old.created, restored: old.restored)
    }

    private static func clean(_ text: String?, _ limit: Int) -> String? {
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(limit))
    }

    // MARK: Names

    /// A tidy name, at most `maxName` characters; nil when nothing's left.
    static func tidy(_ name: String) -> String? {
        let one = name.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return one.isEmpty ? nil : String(one.prefix(maxName))
    }

    /// The workspace named `name`, any case.
    static func named(_ name: String, in list: [Workspace]) -> Workspace? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return list.first { $0.name.lowercased() == key }
    }

    /// `name`, or "name 2", "name 3"… if a workspace already has it.
    static func unique(_ name: String, in list: [Workspace]) -> String {
        guard named(name, in: list) != nil else { return name }
        var n = 2
        while named("\(name) \(n)", in: list) != nil { n += 1 }
        return "\(name) \(n)"
    }

    /// The workspaces tied to this project, most recently used first.
    static func forProject(_ project: String, in list: [Workspace]) -> [Workspace] {
        list.filter { $0.project?.lowercased() == project.lowercased() }
            .sorted { ($0.restored ?? $0.updated) > ($1.restored ?? $1.updated) }
    }

    // MARK: Restore

    /// Pairs each saved window with an open one: the same document first, then the same title, then
    /// a title that contains the other (an app that adds " — Edited"), then whatever is left, in order.
    /// Each open window is used once. Returns (saved index, live index) pairs.
    static func match(saved: [Window], live: [LiveWindow]) -> [(saved: Int, live: Int)] {
        var pairs: [(saved: Int, live: Int)] = []
        var freeSaved = Array(saved.indices)
        var freeLive = live.indices.filter { live[$0].standard }
        func pass(_ same: (Window, LiveWindow) -> Bool) {
            for s in freeSaved {
                guard let l = freeLive.first(where: { same(saved[s], live[$0]) }) else { continue }
                pairs.append((s, l))
                freeSaved.removeAll { $0 == s }
                freeLive.removeAll { $0 == l }
            }
        }
        pass { s, l in s.document != nil && s.document == l.document }
        pass { s, l in s.title != nil && s.title == l.title }
        pass { s, l in
            guard let a = s.title?.lowercased(), let b = l.title?.lowercased(), a.count >= 3, b.count >= 3 else { return false }
            return a.contains(b) || b.contains(a)
        }
        pass { _, _ in true }
        return pairs.sorted { $0.saved < $1.saved }
    }

    /// A saved frame on the screens there are now (their visible areas, in the same coordinates).
    /// Kept where it was when at least half of it is on a screen; otherwise moved onto the screen it
    /// overlaps most (or the first), shrunk to fit if it must.
    static func fit(_ frame: CGRect, screens: [CGRect]) -> CGRect {
        guard let first = screens.first, frame.width > 0, frame.height > 0 else { return frame }
        let area = frame.width * frame.height
        let overlaps = screens.map { s -> CGFloat in let i = s.intersection(frame); return i.isNull ? 0 : i.width * i.height }
        if overlaps.contains(where: { $0 >= area * 0.5 }) { return frame }
        let best = overlaps.max().flatMap { m in m > 0 ? overlaps.firstIndex(of: m) : nil }
        let screen = best.map { screens[$0] } ?? first
        let w = min(frame.width, screen.width), h = min(frame.height, screen.height)
        let x = min(max(frame.minX, screen.minX), screen.maxX - w)
        let y = min(max(frame.minY, screen.minY), screen.maxY - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Two frames close enough that moving the window again would change nothing you'd see.
    static func near(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 4) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The documents to open for this app: ones that still exist and no window shows already.
    static func documentsToOpen(_ app: App, open: [LiveWindow], exists: (String) -> Bool) -> [String] {
        let showing = Set(open.compactMap(\.document))
        return app.documents.filter { exists($0) && !showing.contains($0) }
    }

    /// "Hide other apps": running apps that aren't in the workspace (never Sentient or the Finder).
    static func toHide(_ workspace: Workspace, running: [String]) -> [String] {
        let keep = Set(workspace.apps.map(\.bundleID)).union(["com.overseeros.app", "com.apple.finder"])
        var out: [String] = []
        for id in running where !keep.contains(id) && !out.contains(id) { out.append(id) }
        return out
    }

    /// What a restore did, for the panel and for Sidekick.
    struct Report: Sendable, Equatable {
        var name: String
        var launched: [String] = []          // app names opened because they weren't running
        var windows = 0                      // windows the workspace has
        var placed = 0                       // windows put back where they were
        var unplaced: [String] = []          // apps with a window that couldn't be placed
        var missingApps: [String] = []       // apps no longer installed
        var missingDocuments = 0             // documents that no longer exist
        var notes = 0                        // notes opened in Knowledge
        var hidden = 0                       // other apps hidden
        var accessibility = true             // false: windows can't be placed at all

        var summary: String {
            var lines = ["Restored “\(name)”."]
            if windows > 0 {
                lines.append(accessibility
                    ? (placed == windows ? "All \(count(windows, "window")) are back where they were."
                                         : "\(placed) of \(count(windows, "window")) are back where they were.")
                    : "Windows weren't moved: allow Accessibility for Sentient in System Settings → Privacy & Security.")
            }
            if accessibility, !unplaced.isEmpty { lines.append("Couldn't place windows for \(list(unplaced)).") }
            if !launched.isEmpty { lines.append("Opened \(list(launched)).") }
            if !missingApps.isEmpty { lines.append("Not installed any more: \(list(missingApps)).") }
            if missingDocuments > 0 { lines.append("\(count(missingDocuments, "document")) no longer exist\(missingDocuments == 1 ? "s" : "").") }
            if notes > 0 { lines.append("\(count(notes, "note")) open in Knowledge.") }
            if hidden > 0 { lines.append("Hid \(count(hidden, "other app")).") }
            return lines.joined(separator: " ")
        }

        private func list(_ names: [String]) -> String {
            switch names.count {
            case 0: ""
            case 1: names[0]
            case 2: "\(names[0]) and \(names[1])"
            default: names.dropLast().joined(separator: ", ") + " and " + names.last!
            }
        }
    }

    // MARK: Storage

    static var folder: URL { URL.sentientSupport.appendingPathComponent("Workspaces", isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("workspaces.json") }

    static func load(file: URL = file) -> [Workspace] {
        guard let data = try? Data(contentsOf: file), let list = try? decoder.decode([Workspace].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [Workspace], file: URL = file) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? encoder.encode(Array(list.prefix(maxWorkspaces))) else { return }
        try? data.write(to: file, options: .atomic)
    }

    static func erase(folder: URL = folder) {
        try? FileManager.default.removeItem(at: folder)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e
    }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()

    // MARK: For Sidekick

    static func json(_ list: [Workspace], accessibility: Bool) -> [String: Any] {
        let stamp = Date.ISO8601FormatStyle(timeZone: .current)
        return [
            "accessibility_allowed": accessibility,
            "workspaces": list.map { w -> [String: Any] in
                var entry: [String: Any] = [
                    "name": w.name,
                    "apps": w.apps.map { app -> [String: Any] in
                        ["name": app.name, "windows": app.windows.count,
                         "documents": app.documents.map { ($0 as NSString).lastPathComponent }]
                    },
                    "notes": w.notes,
                    "saved": stamp.format(w.updated),
                ]
                if let p = w.project { entry["project"] = p }
                if let r = w.restored { entry["last_restored"] = stamp.format(r) }
                return entry
            },
        ]
    }
}
