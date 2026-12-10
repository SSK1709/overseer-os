//
//  SentientUpdater.swift
//  Sentient OS macOS
//
//  The live side of Sentient Updates. Once a day (Settings → System, on by default) it runs
//  Scripts/overseer_update.sh from the fork's checkout, which merges a new Sentient OS into a copy
//  of `custom`, builds it and runs the tests. A ready update installs itself once the Mac has been
//  left alone for 10 minutes and Sentient is idle, because installing quits and relaunches the
//  app. The script runs detached so it outlives that relaunch, and it hands any problem to
//  Claude Code itself. This class reads its status, posts a notification for each new outcome and
//  offers Check now, Install now, Try again and Open in Claude Code.
//  Doc: Overseer/Updates/Documentation - Sentient Updates.md
//

import AppKit
import CoreGraphics
import Observation

@MainActor
@Observable
final class SentientUpdater {
    static let shared = SentientUpdater()

    /// Automatic updates, on unless turned off.
    nonisolated static let autoKey = "updates.sentientAuto"
    /// The fork's checkout, if it isn't ~/sentient-os.
    nonisolated static let repoKey = "updates.repo"
    nonisolated private static let noticeKey = "updates.lastNotice"

    private(set) var status: SentientUpdates.Status?
    /// The build a rollback would put back, if one was kept.
    private(set) var previous: SentientUpdates.Build?
    /// Whether Sentient is in the middle of something an install would interrupt; set by AppState.
    var isBusy: () -> Bool = { false }

    var auto: Bool {
        get { access(keyPath: \.auto); return UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true }
        set { withMutation(keyPath: \.auto) { UserDefaults.standard.set(newValue, forKey: Self.autoKey) } }
    }

    nonisolated static var updatesFolder: URL { URL.sentientSupport.appendingPathComponent("Updates", isDirectory: true) }
    var repo: URL {
        URL(fileURLWithPath: UserDefaults.standard.string(forKey: Self.repoKey)
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("sentient-os").path)
    }
    var script: URL { repo.appendingPathComponent("Scripts/overseer_update.sh") }
    /// The checkout and its script are on this Mac.
    var isAvailable: Bool { FileManager.default.isExecutableFile(atPath: script.path) }
    var isWorking: Bool { SentientUpdates.isWorking(status) }

    private var started = false
    private var lastRead: Date?
    private var poll: Timer?
    private var schedule: Timer?

    private init() {}

    func start() {
        guard !started, ProcessInfo.processInfo.environment["SENTIENT_SELFTEST"] == nil else { return }
        started = true
        try? FileManager.default.createDirectory(at: Self.updatesFolder, withIntermediateDirectories: true)
        let session = Self.updatesFolder.appendingPathComponent("claude-session")
        if !FileManager.default.fileExists(atPath: session.path) {
            try? (SentientUpdates.defaultClaudeSession + "\n").write(to: session, atomically: true, encoding: .utf8)
        }
        read()
        poll = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in Task { @MainActor in SentientUpdater.shared.read() } }
        schedule = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { _ in Task { @MainActor in SentientUpdater.shared.tick() } }
        // Not straight away: launching is busy enough, and a relaunch after installing lands here.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { SentientUpdater.shared.tick() }
    }

    /// The automatic part: check when due, install when the Mac is left alone.
    func tick() {
        guard isAvailable else { return }
        read()
        if SentientUpdates.shouldInstall(status, auto: auto, idle: Self.idleSeconds(), busy: isBusy()) {
            launch("install")
        } else if SentientUpdates.isDue(status, auto: auto) {
            launch("run")
        }
    }

    func checkNow() { launch("run") }
    func tryAgain() { launch("run", "--force") }
    func installNow() { launch("install") }
    func openInClaudeCode() { launch("handoff") }
    /// Puts back the build installed before this one; the app quits and relaunches.
    func rollBack() { launch("rollback") }
    func showLog() {
        if let log = status?.log { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: log)]) }
    }
    func showReport() {
        if let report = status?.report { NSWorkspace.shared.open(URL(fileURLWithPath: report)) }
    }

    /// Runs the script detached (nohup, in the background of a shell that exits at once), so an
    /// install that quits this app isn't cut off with it.
    private func launch(_ arguments: String...) {
        guard isAvailable, !isWorking || arguments.first == "handoff" else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", "nohup \"$0\" \"$@\" >/dev/null 2>&1 &", script.path] + arguments
        process.currentDirectoryURL = repo
        do { try process.run(); Log("sentient updates: \(arguments.joined(separator: " "))") }
        catch { Log("sentient updates: couldn't start the script \(ErrorLabel(error))") }
    }

    func read() {
        readPrevious()
        let url = SentientUpdates.url(in: Self.updatesFolder)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard modified != lastRead || status == nil else { return }
        lastRead = modified
        guard let data = try? Data(contentsOf: url), let next = SentientUpdates.decode(data) else { return }
        if next != status { status = next }
        announce(next)
    }

    private var lastPreviousRead: Date?
    private func readPrevious() {
        let url = SentientUpdates.previousURL(in: Self.updatesFolder)
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard modified != lastPreviousRead else { return }
        lastPreviousRead = modified
        let kept = FileManager.default.fileExists(atPath: SentientUpdates.previousAppURL(in: Self.updatesFolder).path)
        let next = kept ? (try? Data(contentsOf: url)).flatMap(SentientUpdates.decodeBuild) : nil
        if next != previous { previous = next }
    }

    private func announce(_ status: SentientUpdates.Status) {
        let key = SentientUpdates.noticeKey(status)
        guard UserDefaults.standard.string(forKey: Self.noticeKey) != key,
              let (title, body) = SentientUpdates.notice(status) else { return }
        UserDefaults.standard.set(key, forKey: Self.noticeKey)
        Task { await Notify.overseer(title: title, body: body) }
    }

    /// Seconds since the last keyboard or mouse event anywhere.
    private static func idleSeconds() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }
}
