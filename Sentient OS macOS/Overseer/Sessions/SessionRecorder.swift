//
//  SessionRecorder.swift
//  Sentient OS macOS
//
//  The live side of SessionMemory. Once a minute (and on wake, unlock and app switches) it asks
//  whether you're at the Mac: input in the last 5 minutes, screen unlocked, displays awake. A dark
//  wake for the overnight run is never you. When you come back after 30 minutes or more it builds
//  the "Welcome back" briefing that Home's capsule shows. It records the notes you open in
//  Knowledge, and, only with "Remember apps and documents" on, the app in front, its window title and
//  document (through Accessibility, when granted). Writes are batched: at most every 2 minutes, and
//  at once on sleep, lock, quit and every return.
//  Doc: Overseer/Sessions/Documentation - Session Memory.md
//

import AppKit
import ApplicationServices
import Observation

@MainActor
@Observable
final class SessionRecorder {
    static let shared = SessionRecorder()

    /// Settings → Sidekick → "Remember apps and documents". Off unless you turn it on.
    nonisolated static let appsKey = "sessionMemory.rememberApps"
    nonisolated static var remembersApps: Bool { UserDefaults.standard.bool(forKey: appsKey) }

    /// The briefing for the latest return, until dismissed; nil when there's nothing to say.
    private(set) var briefing: SessionMemory.Briefing?

    @ObservationIgnored private var log = SessionMemory.Log()
    @ObservationIgnored private var started = false
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var lastSave = Date.distantPast
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    @ObservationIgnored private var building: Task<Void, Never>?

    private init() {}

    func start() {
        guard !started else { return }
        started = true
        log = SessionMemory.load()
        SessionMemory.prune(&log, now: Date())
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification, NSWorkspace.didActivateApplicationNotification] {
            observe(workspace, name) { $0.heartbeat() }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observe(workspace, name) { $0.flush() }
        }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.heartbeat() }
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.flush() }
        observe(NotificationCenter.default, NSApplication.willTerminateNotification) { $0.flush() }
        observe(NotificationCenter.default, NSApplication.didBecomeActiveNotification) { $0.heartbeat(); $0.rebuild() }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { SessionRecorder.shared.heartbeat() }
        }
        heartbeat()
        rebuild()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ act: @escaping @MainActor (SessionRecorder) -> Void) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { act(SessionRecorder.shared) }
        }
        observers.append((center, token))
    }

    // MARK: Recording

    /// Seconds since your last keyboard, mouse or trackpad input, or nil if you're not at the Mac
    /// (screen locked or displays asleep).
    private static func idleIfPresent() -> TimeInterval? {
        if let session = CGSessionCopyCurrentDictionary() as? [String: Any],
           (session["CGSSessionScreenIsLocked"] as? Bool) == true { return nil }
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 { return nil }
        let any = CGEventType(rawValue: ~0)!
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
        return idle <= SessionMemory.continuity ? idle : nil
    }

    func heartbeat() {
        guard started, let idle = Self.idleIfPresent() else { return }
        let now = Date()
        let back = SessionMemory.present(at: now.addingTimeInterval(-idle), in: &log)
        if Self.remembersApps { SessionMemory.appInFront(Self.frontApp(), at: now, in: &log) }
        dirty = true
        if let back {
            Log("Welcome back after \(SessionMemory.duration(back.away)) away")
            SessionMemory.prune(&log, now: now)
            flush()
            rebuild()
        } else if now.timeIntervalSince(lastSave) > 120 {
            flush()
        }
    }

    func noteOpened(_ url: URL) {
        guard started, let path = Self.relative(url, root: VaultGenerator.vaultRoot) else { return }
        SessionMemory.noteOpened(path, at: Date(), in: &log)
        dirty = true
    }

    func flush() {
        guard started, dirty else { return }
        dirty = false
        lastSave = Date()
        let snapshot = log
        Task.detached(priority: .utility) { SessionMemory.save(snapshot) }
    }

    /// The app in front, with its focused window's title and document when Accessibility allows.
    private static func frontApp() -> (bundleID: String, name: String, title: String?, document: String?)? {
        guard let app = NSWorkspace.shared.frontmostApplication, let id = app.bundleIdentifier,
              !SessionMemory.ignored(id) else { return nil }
        let name = app.localizedName ?? id
        guard AXIsProcessTrusted() else { return (id, name, nil, nil) }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 0.25)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return (id, name, nil, nil) }
        let w = window as! AXUIElement
        func string(_ attribute: String) -> String? {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(w, attribute as CFString, &value) == .success else { return nil }
            return value as? String
        }
        let title = string(kAXTitleAttribute).map { String($0.prefix(200)) }.flatMap { $0.isEmpty ? nil : $0 }
        let document = string(kAXDocumentAttribute).flatMap { URL(string: $0) }.flatMap { $0.isFileURL ? $0.path : nil }
        return (id, name, title, document)
    }

    /// Notes opened in Knowledge within `window`, newest first, once each (for a new workspace).
    func recentNotes(within window: TimeInterval, now: Date = Date()) -> [String] {
        let since = now.addingTimeInterval(-window)
        let current = started ? log : SessionMemory.load()
        var out: [String] = []
        for visit in current.notes.reversed() where visit.at >= since && !out.contains(visit.path) { out.append(visit.path) }
        return out
    }

    static func relative(_ url: URL, root: URL) -> String? {
        let base = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let full = url.standardizedFileURL.resolvingSymlinksInPath().path
        return full.hasPrefix(base) ? String(full.dropFirst(base.count)) : nil
    }

    // MARK: The briefing

    /// Rebuild the briefing for the latest return (things change while it's showing: a review is
    /// done, an agent runs). Reads the Chronicle and agents off the main thread.
    func rebuild() {
        guard started, let away = log.lastReturn, !log.dismissed else { briefing = nil; return }
        let snapshot = log
        building?.cancel()
        building = Task { [weak self] in
            let built = await Task.detached(priority: .utility) { () -> SessionMemory.Briefing in
                SessionMemory.briefing(away, log: snapshot, inputs: Self.inputs(since: away.from), now: Date())
            }.value
            guard let self, !Task.isCancelled, self.log.lastReturn == away, !self.log.dismissed else { return }
            self.briefing = built.isEmpty ? nil : built
        }
    }

    nonisolated private static func inputs(since: Date) -> SessionMemory.Inputs {
        let root = VaultGenerator.vaultRoot
        var inputs = SessionMemory.Inputs()
        let chronicle = Chronicle.shared
        inputs.changes = chronicle.events(since: since).map {
            SessionMemory.Change(at: $0.at, path: $0.path, kind: $0.kind.rawValue, by: $0.reason?.rawValue)
        }
        inputs.reviewsWaiting = chronicle.pendingReviews().count + InsightFixes.current(root: root).count
        for contract in OverseerAgentRegistry.contracts(root: root) {
            let state = OverseerAgentRegistry.shared.state(contract.name)
            if let at = state.lastRun {
                inputs.agents.append(.init(name: contract.name, at: at, outcome: state.lastOutcome, summary: state.lastSummary))
            }
            if OverseerAgentRegistry.shared.status(contract) == .needsApproval { inputs.agentsWaiting.append(contract.name) }
        }
        if let insights = KnowledgeInsights.current(root: root) {
            inputs.insightsWritten = insights.written
            inputs.insightsCount = insights.count
        }
        inputs.noteExists = { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
        return inputs
    }

    func dismiss() {
        log.dismissed = true
        briefing = nil
        dirty = true
        flush()
    }

    /// Settings → "Forget": everything recorded so far.
    func forget() {
        log = SessionMemory.Log()
        briefing = nil
        dirty = false
        SessionMemory.erase()
        heartbeat()
    }

    /// What Sidekick's `overseer_since_you_left` returns: the record as it is in memory now.
    nonisolated static func sidekickJSON() async -> [String: Any] {
        let log = await MainActor.run { shared.started ? shared.log : SessionMemory.load() }
        let now = Date()
        let briefing = log.lastReturn.map { SessionMemory.briefing($0, log: log, inputs: inputs(since: $0.from), now: now) }
        return SessionMemory.json(briefing, log: log, remembersApps: remembersApps, now: now)
    }

    /// Factory reset.
    static func eraseForReset() {
        SessionMemory.erase()
        Task { @MainActor in
            shared.log = SessionMemory.Log()
            shared.briefing = nil
            shared.dirty = false
        }
    }
}
