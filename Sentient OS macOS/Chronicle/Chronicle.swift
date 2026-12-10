//
//  Chronicle.swift
//  Sentient OS macOS
//
//  The knowledge base's history. A snapshot records every Markdown note's content hash; content is
//  stored once per distinct version in a content-addressed object folder (SHA-256), so unchanged
//  notes cost nothing. Each new snapshot also writes change events (created / edited / deleted,
//  link added / removed) against the previous one: the raw material for "what changed", per-note
//  history and, later, the time machine.
//
//  Snapshots are deduplicated: recording an unchanged vault returns the latest snapshot. Recording
//  never throws to its caller and never blocks a vault swap from succeeding.
//
//  Layout (under `directory`):  Chronicle.sqlite  ·  objects/ab/cdef… (one file per version)
//  App wiring (shared instance, editor debounce, reset): ChronicleRecorder.swift
//  Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import Foundation
import CryptoKit
import os

nonisolated final class Chronicle: @unchecked Sendable {

    /// Who caused a snapshot.
    enum Reason: String, Sendable {
        case ai          // the knowledge base build or nightly update swapped in new content
        case editor      // the Knowledge editor saved, created or deleted something
        case outside     // found changed when Sentient looked (another editor, Finder, a sync tool)
        case restore     // the user restored an earlier version from History
        case agent       // Sidekick changed a note through an Overseer action
        case insight     // the user applied a fix proposed from Knowledge insights (InsightFixes)
    }

    struct Version: Sendable, Identifiable, Hashable {
        let snapshot: Int64
        let at: Date
        let reason: Reason
        let hash: String
        let size: Int
        var id: Int64 { snapshot }
    }

    struct Event: Sendable, Hashable {
        enum Kind: String, Sendable { case created, edited, deleted, linkAdded, linkRemoved }
        let at: Date
        let kind: Kind
        let path: String
        let detail: String?
        /// Who caused the snapshot that recorded this change (nil if that snapshot was pruned).
        var reason: Reason? = nil
    }

    let directory: URL
    private let lock = NSLock()
    private var database: ChronicleDatabase?
    private static let logger = Logger(subsystem: "com.overseeros.app", category: "Chronicle")
    private static let schemaVersion = 1

    /// How a revert removes a note the AI created: the Trash in the app; tests pass a plain delete
    /// so nothing reaches the user's real Trash.
    private let discard: @Sendable (URL) throws -> Void

    init(directory: URL, discard: @escaping @Sendable (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }) {
        self.directory = directory
        self.discard = discard
    }

    private var databaseURL: URL { directory.appendingPathComponent("Chronicle.sqlite") }
    private var objectsURL: URL { directory.appendingPathComponent("objects", isDirectory: true) }

    // MARK: Recording

    /// Record the current state of `root` if it differs from the latest snapshot. Returns the
    /// snapshot that now describes the vault (new or existing), or nil when there is nothing to
    /// record (no vault, no notes) or recording failed (logged, never thrown).
    @discardableResult
    func snapshot(root: URL, reason: Reason, now: Date = Date()) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        return lockedSnapshot(root: root, reason: reason, now: now)
    }

    @discardableResult
    private func lockedSnapshot(root: URL, reason: Reason, now: Date) -> Int64? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { return nil }
        do {
            let files = try scan(root)
            guard !files.isEmpty else { return nil }
            let rootHash = Self.digest(files.map { "\($0.path)\u{0}\($0.hash)" }.joined(separator: "\n"))
            let db = try open()

            var latest: (id: Int64, root: String)?
            try db.query("SELECT id, root FROM snapshots ORDER BY id DESC LIMIT 1") { latest = ($0.int(0), $0.text(1)) }
            if let latest, latest.root == rootHash { return latest.id }

            for file in files { try storeObject(file.data, hash: file.hash) }

            var previous: [String: String] = [:]
            if let latest {
                try db.query("SELECT path, hash FROM entries WHERE snapshot = ?", [.int(latest.id)]) {
                    previous[$0.text(0)] = $0.text(1)
                }
            }
            let current = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0.hash) })
            let bodies = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0.data) })

            return try db.transaction { () -> Int64 in
                try db.query("INSERT INTO snapshots (at, reason, root, files) VALUES (?, ?, ?, ?)",
                             [.real(now.timeIntervalSince1970), .text(reason.rawValue), .text(rootHash), .int(Int64(files.count))])
                let id = db.lastInsertID
                for file in files {
                    try db.query("INSERT INTO entries (snapshot, path, hash, size) VALUES (?, ?, ?, ?)",
                                 [.int(id), .text(file.path), .text(file.hash), .int(Int64(file.data.count))])
                }
                // The very first snapshot is a baseline: it has nothing to compare against.
                guard latest != nil else { return id }
                for event in changes(from: previous, to: current, bodies: bodies) {
                    try db.query("INSERT INTO events (at, kind, path, detail, snapshot) VALUES (?, ?, ?, ?, ?)",
                                 [.real(now.timeIntervalSince1970), .text(event.kind.rawValue), .text(event.path),
                                  event.detail.map { .text($0) } ?? .null, .int(id)])
                }
                return id
            }
        } catch {
            Self.logger.error("snapshot (\(reason.rawValue, privacy: .public)) failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// Write `content` as the note at `path`, keeping the replaced text recoverable: the current
    /// vault is recorded first, then the restored state.
    func restore(path: String, content: String, root: URL, reason: Reason = .restore, now: Date = Date()) throws {
        try recordChange(root: root, reason: reason, now: now) {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Run a change to the vault between two snapshots: whatever was there before is recorded as
    /// `outside`, the result as `reason`. Holding the lock keeps other recorders from interleaving.
    func recordChange<T>(root: URL, reason: Reason, now: Date = Date(), _ change: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        lockedSnapshot(root: root, reason: .outside, now: now)
        let value = try change()
        lockedSnapshot(root: root, reason: reason, now: now)
        return value
    }

    // MARK: Reading

    /// Every distinct version of the note at `path` (vault-relative), newest first. A version is
    /// listed at the snapshot where that content first appeared.
    func versions(of path: String) -> [Version] {
        lock.lock(); defer { lock.unlock() }
        guard let db = try? openIfPresent() else { return [] }
        var all: [Version] = []
        try? db.query("""
            SELECT s.id, s.at, s.reason, e.hash, e.size FROM entries e JOIN snapshots s ON s.id = e.snapshot
            WHERE e.path = ? ORDER BY s.id ASC
            """, [.text(path)]) { row in
            all.append(Version(snapshot: row.int(0), at: Date(timeIntervalSince1970: row.real(1)),
                               reason: Reason(rawValue: row.text(2)) ?? .outside, hash: row.text(3), size: Int(row.int(4))))
        }
        var distinct: [Version] = []
        for version in all where distinct.last?.hash != version.hash { distinct.append(version) }
        return distinct.reversed()
    }

    /// The stored text of one version.
    func content(hash: String) -> String? {
        guard hash.count == 64, hash.allSatisfy(\.isHexDigit) else { return nil }
        guard let data = try? Data(contentsOf: objectURL(hash)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Change events at or after `since`, oldest first.
    func events(since: Date) -> [Event] {
        lock.lock(); defer { lock.unlock() }
        guard let db = try? openIfPresent() else { return [] }
        var result: [Event] = []
        try? db.query("""
            SELECT e.at, e.kind, e.path, e.detail, s.reason FROM events e LEFT JOIN snapshots s ON s.id = e.snapshot
            WHERE e.at >= ? ORDER BY e.id ASC
            """, [.real(since.timeIntervalSince1970)]) { row in
            guard let kind = Event.Kind(rawValue: row.text(1)) else { return }
            result.append(Event(at: Date(timeIntervalSince1970: row.real(0)), kind: kind, path: row.text(2),
                                detail: row.isNull(3) ? nil : row.text(3),
                                reason: row.isNull(4) ? nil : Reason(rawValue: row.text(4))))
        }
        return result
    }

    /// When recording began: the oldest snapshot still kept, or nil with no history at all.
    func earliestSnapshot() -> Date? {
        lock.lock(); defer { lock.unlock() }
        guard let db = try? openIfPresent() else { return nil }
        var earliest: Date?
        try? db.query("SELECT MIN(at) FROM snapshots") { row in
            if !row.isNull(0) { earliest = Date(timeIntervalSince1970: row.real(0)) }
        }
        return earliest
    }

    /// Vault-relative path for a note URL inside `root`, in the form snapshots use.
    static func relativePath(of url: URL, root: URL) -> String? {
        let base = root.standardizedFileURL.path
        let full = url.standardizedFileURL.path
        guard full.hasPrefix(base + "/") else { return nil }
        return String(full.dropFirst(base.count + 1))
    }

    // MARK: Review (AI changes awaiting the user's decision)

    /// One note the AI changed and the user has not yet accepted or reverted. It describes the
    /// newest unreviewed AI change to that note; `earlierUpdates` more are folded into it.
    struct ReviewItem: Sendable, Identifiable, Hashable {
        enum Kind: String, Sendable { case created, edited, deleted }
        let path: String
        let kind: Kind
        let snapshot: Int64          // the AI snapshot that made this change
        let at: Date
        let beforeHash: String?      // the note just before that update (nil: it did not exist)
        let afterHash: String?       // what the update left (nil: it deleted the note)
        let earlierUpdates: Int
        var id: String { path }
    }

    enum Decision: String, Sendable { case accepted, reverted }

    enum RevertOutcome: Sendable, Equatable { case reverted, changedSince, unavailable }

    /// How far back unreviewed AI changes are offered. Older ones count as accepted.
    static let reviewWindow: TimeInterval = 14 * 86_400

    /// Unreviewed AI changes (nightly updates), newest first.
    func pendingReviews(now: Date = Date()) -> [ReviewItem] {
        lock.lock(); defer { lock.unlock() }
        guard let db = try? openIfPresent() else { return [] }
        return (try? lockedPendingReviews(db, now: now)) ?? []
    }

    private func lockedPendingReviews(_ db: ChronicleDatabase, now: Date) throws -> [ReviewItem] {
        var latest: [String: (snapshot: Int64, at: Double)] = [:]
        var counts: [String: Int] = [:]
        try db.query("""
            SELECT DISTINCT e.path, e.snapshot, s.at FROM events e JOIN snapshots s ON s.id = e.snapshot
            WHERE s.reason = 'ai' AND e.kind IN ('created', 'edited', 'deleted') AND s.at >= ?
              AND NOT EXISTS (SELECT 1 FROM reviews r WHERE r.path = e.path AND r.through >= e.snapshot)
            ORDER BY e.snapshot ASC
            """, [.real(now.timeIntervalSince1970 - Self.reviewWindow)]) { row in
            let path = row.text(0)
            latest[path] = (row.int(1), row.real(2))
            counts[path, default: 0] += 1
        }
        var items: [ReviewItem] = []
        for (path, change) in latest {
            func hash(in snapshot: String) throws -> String? {
                var found: String?
                try db.query("SELECT hash FROM entries WHERE path = ? AND snapshot = (\(snapshot))",
                             [.text(path), .int(change.snapshot)]) { found = $0.text(0) }
                return found
            }
            var previous: Int64?
            try db.query("SELECT MAX(id) FROM snapshots WHERE id < ?", [.int(change.snapshot)]) {
                if !$0.isNull(0) { previous = $0.int(0) }
            }
            guard previous != nil else { continue }               // its "before" was pruned
            let before = try hash(in: "SELECT MAX(id) FROM snapshots WHERE id < ?")
            let after = try hash(in: "?")
            guard before != after else { continue }
            let kind: ReviewItem.Kind = before == nil ? .created : (after == nil ? .deleted : .edited)
            items.append(ReviewItem(path: path, kind: kind, snapshot: change.snapshot,
                                    at: Date(timeIntervalSince1970: change.at), beforeHash: before, afterHash: after,
                                    earlierUpdates: (counts[path] ?? 1) - 1))
        }
        return items.sorted { $0.at != $1.at ? $0.at > $1.at : $0.path < $1.path }
    }

    /// Keep the AI's change: it leaves the review queue (with every earlier update to that note).
    func accept(_ item: ReviewItem, now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard let db = try? open() else { return }
        do { try record(db, item, .accepted, now: now) }
        catch { Self.logger.error("accept failed: \(String(describing: error), privacy: .public)") }
    }

    /// Undo the AI's newest change to the note: put back the text it replaced, bring back a note it
    /// deleted, or move a note it created to the Trash. Refused if the note changed since the
    /// update, so nothing the user wrote afterwards is lost. Recorded like a History restore.
    func revert(_ item: ReviewItem, root: URL, now: Date = Date()) throws -> RevertOutcome {
        lock.lock(); defer { lock.unlock() }
        let url = root.appendingPathComponent(item.path)
        let current = (try? Data(contentsOf: url)).map(Self.digest)
        guard current == item.afterHash else { return .changedSince }
        var before: String?
        if let hash = item.beforeHash {
            guard let data = try? Data(contentsOf: objectURL(hash)), Self.digest(data) == hash else { return .unavailable }
            before = String(decoding: data, as: UTF8.self)
        }
        lockedSnapshot(root: root, reason: .outside, now: now)
        if let before {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try before.write(to: url, atomically: true, encoding: .utf8)
        } else {
            try discard(url)
        }
        lockedSnapshot(root: root, reason: .restore, now: now)
        if let db = try? open() { try? record(db, item, .reverted, now: now) }
        return .reverted
    }

    private func record(_ db: ChronicleDatabase, _ item: ReviewItem, _ decision: Decision, now: Date) throws {
        try db.query("INSERT OR REPLACE INTO reviews (path, through, decision, at) VALUES (?, ?, ?, ?)",
                     [.text(item.path), .int(item.snapshot), .text(decision.rawValue), .real(now.timeIntervalSince1970)])
    }

    // MARK: Retention

    /// Keep every snapshot from the last 30 days, the last one of each day for a year, and change
    /// events for two years; then delete content no kept snapshot refers to. The newest snapshot is
    /// always kept, however old, because it describes the vault as it is. Runs at most daily.
    /// `force` skips the once-a-day gate (tests).
    func pruneIfDue(now: Date = Date(), force: Bool = false) {
        lock.lock(); defer { lock.unlock() }
        do {
            guard let db = try openIfPresent() else { return }
            var last: Double = 0
            try db.query("SELECT value FROM meta WHERE key = 'lastPrune'") { last = Double($0.text(0)) ?? 0 }
            guard force || now.timeIntervalSince1970 - last > 20 * 3600 else { return }
            let t = now.timeIntervalSince1970
            let day = 86_400.0
            try db.transaction {
                let newest = "(SELECT MAX(id) FROM snapshots)"
                try db.query("DELETE FROM snapshots WHERE at < ? AND id <> \(newest)", [.real(t - 365 * day)])
                try db.query("""
                    DELETE FROM snapshots WHERE at < ? AND id <> \(newest) AND id NOT IN (
                        SELECT MAX(id) FROM snapshots WHERE at < ? GROUP BY CAST(at / 86400 AS INTEGER))
                    """, [.real(t - 30 * day), .real(t - 30 * day)])
                try db.query("DELETE FROM events WHERE at < ?", [.real(t - 730 * day)])
                try db.query("DELETE FROM reviews WHERE at < ?", [.real(t - 730 * day)])
                try db.query("INSERT OR REPLACE INTO meta (key, value) VALUES ('lastPrune', ?)", [.text(String(t))])
            }
            var referenced = Set<String>()
            try db.query("SELECT DISTINCT hash FROM entries") { referenced.insert($0.text(0)) }
            let fm = FileManager.default
            for folder in (try? fm.contentsOfDirectory(atPath: objectsURL.path)) ?? [] {
                let folderURL = objectsURL.appendingPathComponent(folder)
                for name in (try? fm.contentsOfDirectory(atPath: folderURL.path)) ?? [] where !referenced.contains(folder + name) {
                    try? fm.removeItem(at: folderURL.appendingPathComponent(name))
                }
            }
        } catch {
            Self.logger.error("prune failed: \(String(describing: error), privacy: .public)")
        }
    }

    /// Close the database (uninstall removes the folder afterwards).
    func close() {
        lock.lock(); defer { lock.unlock() }
        database?.close(); database = nil
    }

    /// Erase all history (Factory Reset).
    func wipe() {
        lock.lock(); defer { lock.unlock() }
        database?.close(); database = nil
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Internals

    private struct File { let path: String; let hash: String; let data: Data }

    /// Every visible `.md` file under `root`, sorted by path.
    private func scan(_ root: URL) throws -> [File] {
        let fm = FileManager.default
        let paths = try fm.subpathsOfDirectory(atPath: root.path)
            .filter { $0.hasSuffix(".md") && !$0.split(separator: "/").contains { $0.hasPrefix(".") } }
            .sorted()
        return paths.compactMap { path in
            guard let data = fm.contents(atPath: root.appendingPathComponent(path).path) else { return nil }
            return File(path: path, hash: Self.digest(data), data: data)
        }
    }

    private func changes(from old: [String: String], to new: [String: String], bodies: [String: Data]) -> [Event] {
        var events: [Event] = []
        let stamp = Date()
        for path in Set(old.keys).union(new.keys).sorted() {
            let before = old[path], after = new[path]
            guard before != after else { continue }
            let kind: Event.Kind = before == nil ? .created : (after == nil ? .deleted : .edited)
            events.append(Event(at: stamp, kind: kind, path: path, detail: nil))
            let oldLinks = before.flatMap(content(hash:)).map(WikiLinks.targetSet(in:)) ?? []
            let newLinks = bodies[path].map { WikiLinks.targetSet(in: String(decoding: $0, as: UTF8.self)) } ?? []
            for target in newLinks.subtracting(oldLinks).sorted() {
                events.append(Event(at: stamp, kind: .linkAdded, path: path, detail: target))
            }
            for target in oldLinks.subtracting(newLinks).sorted() {
                events.append(Event(at: stamp, kind: .linkRemoved, path: path, detail: target))
            }
        }
        return events
    }

    private func objectURL(_ hash: String) -> URL {
        objectsURL.appendingPathComponent(String(hash.prefix(2)), isDirectory: true)
            .appendingPathComponent(String(hash.dropFirst(2)))
    }

    private func storeObject(_ data: Data, hash: String) throws {
        let url = objectURL(hash)
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path) else { return }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        try data.write(to: url, options: .atomic)
    }

    private func open() throws -> ChronicleDatabase {
        if let database { return database }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let db = try ChronicleDatabase(url: databaseURL)
        try db.execute("""
            CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS snapshots (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL,
                reason TEXT NOT NULL, root TEXT NOT NULL, files INTEGER NOT NULL);
            CREATE TABLE IF NOT EXISTS entries (snapshot INTEGER NOT NULL REFERENCES snapshots(id) ON DELETE CASCADE,
                path TEXT NOT NULL, hash TEXT NOT NULL, size INTEGER NOT NULL, PRIMARY KEY (snapshot, path)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS entries_path ON entries (path, snapshot);
            CREATE TABLE IF NOT EXISTS events (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL,
                kind TEXT NOT NULL, path TEXT NOT NULL, detail TEXT, snapshot INTEGER);
            CREATE INDEX IF NOT EXISTS events_at ON events (at);
            CREATE TABLE IF NOT EXISTS reviews (path TEXT NOT NULL, through INTEGER NOT NULL,
                decision TEXT NOT NULL, at REAL NOT NULL, PRIMARY KEY (path, through)) WITHOUT ROWID;
            PRAGMA user_version = \(Self.schemaVersion);
            """)
        database = db
        return db
    }

    /// Open only if history already exists; reads never create the folder.
    private func openIfPresent() throws -> ChronicleDatabase? {
        if let database { return database }
        guard FileManager.default.fileExists(atPath: databaseURL.path) else { return nil }
        return try open()
    }

    private static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func digest(_ string: String) -> String { digest(Data(string.utf8)) }
}
