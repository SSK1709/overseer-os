//
//  WorkspaceManager.swift
//  Sentient OS macOS
//
//  The live side of Workspaces. Saving reads every app with a window through Accessibility (each
//  window's title, document, frame and whether it's minimized, with a 0.25 s timeout so a stuck
//  app can't hang Sentient) plus the notes you opened in Knowledge in the last 3 hours. Restoring
//  opens what isn't running (with its documents, in the background), unhides what is, opens the
//  notes in Knowledge, then for up to 8 seconds pairs saved windows with open ones and puts each
//  back (apps restore their own frames as they launch, so it keeps checking until they settle),
//  optionally hides every other app, and brings the app that was in front forward last.
//  Quits, closes and deletes nothing. Stored in Application Support/SentientOS/Workspaces.
//  Doc: Overseer/Workspaces/Documentation - Workspaces.md
//

import AppKit
import ApplicationServices
import Observation

@MainActor
@Observable
final class WorkspaceManager {
    static let shared = WorkspaceManager()

    /// "Hide other apps when restoring", remembered.
    nonisolated static let hideOthersKey = "workspaces.hideOthers"
    /// How long a restore keeps placing windows while apps launch.
    nonisolated static let settleTime: TimeInterval = 8
    /// The notes a new workspace takes: ones opened in Knowledge this recently.
    nonisolated static let notesWindow: TimeInterval = 3 * 3600

    private(set) var workspaces: [Workspaces.Workspace] = []
    /// The workspace being saved or restored right now.
    private(set) var busy: UUID?
    private(set) var saving = false
    /// The latest restore's outcome, shown under its row until the next one.
    private(set) var lastReport: (id: UUID, report: Workspaces.Report)?

    private init() { workspaces = Workspaces.load() }

    // MARK: Saving

    /// Save what's open now as a new workspace (or, with `replacing`, refill that one).
    @discardableResult
    func saveCurrent(name: String, project: String? = nil, replacing: UUID? = nil) async -> Workspaces.Workspace? {
        guard !saving, let tidy = Workspaces.tidy(name) else { return nil }
        saving = true
        defer { saving = false }
        let (apps, front) = await Self.liveApps()
        let notes = SessionRecorder.shared.recentNotes(within: Self.notesWindow)
        let now = Date()
        let saved: Workspaces.Workspace
        if let replacing, let i = workspaces.firstIndex(where: { $0.id == replacing }) {
            saved = Workspaces.recapture(workspaces[i], apps: apps, front: front, notes: notes, now: now)
            workspaces[i] = saved
        } else {
            saved = Workspaces.capture(name: Workspaces.unique(tidy, in: workspaces), project: project,
                                       apps: apps, front: front, notes: notes, now: now)
            workspaces.insert(saved, at: 0)
        }
        persist()
        Log("Workspace saved: \(Workspaces.count(saved.apps.count, "app")), \(Workspaces.count(saved.windowCount, "window"))")
        return saved
    }

    func rename(_ id: UUID, to name: String) {
        guard let tidy = Workspaces.tidy(name), let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        let others = workspaces.filter { $0.id != id }
        workspaces[i].name = Workspaces.unique(tidy, in: others)
        persist()
    }

    func setProject(_ id: UUID, _ project: String?) {
        guard let i = workspaces.firstIndex(where: { $0.id == id }) else { return }
        workspaces[i].project = project
        persist()
    }

    func delete(_ id: UUID) {
        workspaces.removeAll { $0.id == id }
        if lastReport?.id == id { lastReport = nil }
        persist()
    }

    private func persist() {
        let list = workspaces
        Task.detached(priority: .utility) { Workspaces.save(list) }
    }

    /// Project names in the Starchart (`Overseer Projects/*.md`), for linking.
    static func projects() -> [String] {
        let dir = VaultGenerator.vaultRoot.appendingPathComponent(ProjectSkySource.folder, isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return files.filter { $0.lowercased().hasSuffix(".md") && !$0.hasPrefix(".") }
            .map { ($0 as NSString).deletingPathExtension }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: Restoring

    @discardableResult
    func restore(_ id: UUID, hideOthers: Bool? = nil) async -> Workspaces.Report? {
        guard busy == nil, let workspace = workspaces.first(where: { $0.id == id }) else { return nil }
        busy = id
        defer { busy = nil }
        let hide = hideOthers ?? UserDefaults.standard.bool(forKey: Self.hideOthersKey)
        var report = Workspaces.Report(name: workspace.name)
        report.windows = workspace.windowCount
        report.accessibility = AXIsProcessTrusted()

        // 1. Apps and documents.
        var launchedAny = false
        var present: [Workspaces.App] = []
        for app in workspace.apps {
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else {
                report.missingApps.append(app.name); continue
            }
            present.append(app)
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first
            var open: [Workspaces.LiveWindow] = []
            if let running { open = await Self.windows(pid: running.processIdentifier) }
            let docs = Workspaces.documentsToOpen(app, open: open) { FileManager.default.fileExists(atPath: $0) }
            report.missingDocuments += app.documents.filter { !FileManager.default.fileExists(atPath: $0) }.count
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            if let running {
                running.unhide()
                if !docs.isEmpty {
                    _ = try? await NSWorkspace.shared.open(docs.map { URL(fileURLWithPath: $0) }, withApplicationAt: url, configuration: configuration)
                }
            } else {
                report.launched.append(app.name)
                launchedAny = true
                if docs.isEmpty {
                    _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                } else {
                    _ = try? await NSWorkspace.shared.open(docs.map { URL(fileURLWithPath: $0) }, withApplicationAt: url, configuration: configuration)
                }
            }
        }

        // 2. Notes, in Knowledge.
        let root = VaultGenerator.vaultRoot
        let notes = workspace.notes.map { root.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if !notes.isEmpty {
            OverseerStage.shared.spotlight(urls: notes, open: notes.first)
            report.notes = notes.count
        }

        // 3. Windows, back where they were, until the apps settle.
        if report.accessibility {
            let placed = await Self.place(present, settle: launchedAny ? Self.settleTime : 2)
            report.placed = placed.placed
            report.unplaced = present.filter { placed.short.contains($0.bundleID) }.map(\.name)
        }

        // 4. Hidden apps stay hidden; others go if asked; the front app comes forward last.
        for app in present where app.hidden {
            NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first?.hide()
        }
        if hide {
            let running = NSWorkspace.shared.runningApplications
                .filter { $0.activationPolicy == .regular && !$0.isHidden }.compactMap(\.bundleIdentifier)
            for bundleID in Workspaces.toHide(workspace, running: running) {
                if NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.hide() == true { report.hidden += 1 }
            }
        }
        if let front = workspace.front ?? present.first(where: { !$0.hidden })?.bundleID {
            NSRunningApplication.runningApplications(withBundleIdentifier: front).first?.activate()
        }

        if let i = workspaces.firstIndex(where: { $0.id == id }) { workspaces[i].restored = Date() }
        persist()
        lastReport = (id, report)
        Log("Workspace restored: \(report.placed) of \(report.windows) windows placed, \(report.launched.count) apps opened")
        return report
    }

    /// Puts saved windows back, checking every 0.4 s until `settle` runs out or every window has
    /// stayed put for two checks in a row. Returns how many were placed and the apps left short.
    private static func place(_ apps: [Workspaces.App], settle: TimeInterval) async -> (placed: Int, short: Set<String>) {
        let screens = visibleScreens()
        let deadline = Date().addingTimeInterval(settle)
        var placed: [String: Set<Int>] = [:]
        var steady: [String: Int] = [:]
        while true {
            for app in apps where (steady[app.bundleID] ?? 0) < 2 {
                guard let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).first,
                      running.isFinishedLaunching else { continue }
                let pid = running.processIdentifier
                let targets = app.windows.map { Workspaces.fit($0.frame.rect, screens: screens) }
                let moved = await Task.detached(priority: .userInitiated) { () -> (matched: Set<Int>, changed: Bool) in
                    let elements = Self.windowElements(pid: pid)
                    let live = elements.map(\.window)
                    var matched = Set<Int>(), changed = false
                    for pair in Workspaces.match(saved: app.windows, live: live) {
                        let element = elements[pair.live].element
                        let saved = app.windows[pair.saved]
                        matched.insert(pair.saved)
                        if live[pair.live].minimized != saved.minimized {
                            _ = AXUIElementSetAttributeValue(element, kAXMinimizedAttribute as CFString, saved.minimized ? kCFBooleanTrue : kCFBooleanFalse)
                            changed = true
                        }
                        if !saved.minimized, !Workspaces.near(live[pair.live].frame, targets[pair.saved]) {
                            Self.setFrame(element, targets[pair.saved])
                            changed = true
                        }
                    }
                    return (matched, changed)
                }.value
                placed[app.bundleID] = moved.matched
                steady[app.bundleID] = moved.changed || moved.matched.count < app.windows.count ? 0 : (steady[app.bundleID] ?? 0) + 1
            }
            let done = apps.allSatisfy { (steady[$0.bundleID] ?? 0) >= 2 }
            if done || Date() >= deadline { break }
            try? await Task.sleep(for: .milliseconds(400))
        }
        let short = Set(apps.filter { (placed[$0.bundleID]?.count ?? 0) < $0.windows.count }.map(\.bundleID))
        return (placed.values.reduce(0) { $0 + $1.count }, short)
    }

    // MARK: Reading the Mac

    /// Every app with a window (regular apps only), and the app in front.
    static func liveApps() async -> ([Workspaces.LiveApp], String?) {
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid() }
            .compactMap { app -> (pid: pid_t, id: String, name: String, hidden: Bool)? in
                guard let id = app.bundleIdentifier, !SessionMemory.ignored(id) else { return nil }
                return (app.processIdentifier, id, app.localizedName ?? id, app.isHidden)
            }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard AXIsProcessTrusted() else { return ([], front) }
        let apps = await Task.detached(priority: .userInitiated) {
            running.map { Workspaces.LiveApp(bundleID: $0.id, name: $0.name, hidden: $0.hidden, windows: windowElements(pid: $0.pid).map(\.window)) }
        }.value
        return (apps, front)
    }

    nonisolated static func windows(pid: pid_t) async -> [Workspaces.LiveWindow] {
        await Task.detached(priority: .userInitiated) { windowElements(pid: pid).map(\.window) }.value
    }

    nonisolated private struct Element: @unchecked Sendable {
        let element: AXUIElement
        let window: Workspaces.LiveWindow
    }

    /// The app's windows through Accessibility, with a 0.25 s timeout per call.
    nonisolated private static func windowElements(pid: pid_t) -> [Element] {
        guard AXIsProcessTrusted() else { return [] }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let list = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return [] }
        return list.prefix(64).compactMap { w -> Element? in
            AXUIElementSetMessagingTimeout(w, 0.25)
            guard attribute(w, kAXRoleAttribute) as? String == kAXWindowRole,
                  let position = point(attribute(w, kAXPositionAttribute)),
                  let size = size(attribute(w, kAXSizeAttribute)) else { return nil }
            let subrole = attribute(w, kAXSubroleAttribute) as? String
            let document = (attribute(w, kAXDocumentAttribute) as? String).flatMap { URL(string: $0) }.flatMap { $0.isFileURL ? $0.path : nil }
            let title = (attribute(w, kAXTitleAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 }
            return Element(element: w, window: .init(title: title, document: document, frame: CGRect(origin: position, size: size),
                                                     minimized: attribute(w, kAXMinimizedAttribute) as? Bool ?? false,
                                                     standard: subrole == nil || subrole == kAXStandardWindowSubrole))
        }
    }

    /// Size, then position, then size again: a window moving to a bigger screen can only grow
    /// once it's there.
    nonisolated private static func setFrame(_ window: AXUIElement, _ frame: CGRect) {
        var size = frame.size, origin = frame.origin
        guard let s = AXValueCreate(.cgSize, &size), let p = AXValueCreate(.cgPoint, &origin) else { return }
        _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
        _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, p)
        _ = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, s)
    }

    nonisolated private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }
    nonisolated private static func point(_ value: CFTypeRef?) -> CGPoint? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &p) ? p : nil
    }
    nonisolated private static func size(_ value: CFTypeRef?) -> CGSize? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &s) ? s : nil
    }

    /// Each screen's visible area (no menu bar or Dock) in Accessibility's coordinates: origin at
    /// the main display's top left, y growing down.
    static func visibleScreens() -> [CGRect] {
        guard let main = NSScreen.screens.first else { return [] }
        let height = main.frame.height
        return NSScreen.screens.map { s in
            let v = s.visibleFrame
            return CGRect(x: v.minX, y: height - v.maxY, width: v.width, height: v.height)
        }
    }

    // MARK: Sidekick, reset

    nonisolated static func sidekickJSON() async -> [String: Any] {
        let list = await MainActor.run { shared.workspaces }
        return Workspaces.json(list, accessibility: AXIsProcessTrusted())
    }

    /// Factory reset.
    static func eraseForReset() {
        Workspaces.erase()
        Task { @MainActor in
            shared.workspaces = []
            shared.lastReport = nil
        }
    }
}
