//
//  AgentScheduler.swift
//  Sentient OS macOS
//
//  Runs the knowledge base's agents: checks every minute which approved agents are due, and runs
//  them one at a time, only while nothing else is using the model or the knowledge base (Sidekick
//  idle, no knowledge update in progress, the editor not holding an edit). "Run Now" queues an
//  agent behind the same lock. A scheduled run missed by more than six hours (the Mac was off) is
//  skipped, not run late. Also the commands the Starchart offers on an agent: approve, run, pause,
//  resume, and New Agent.
//  Also reads the knowledge base for insights (KnowledgeInsights) when the notes changed and the
//  last reading is old enough, behind the same lock.
//  The live calls are here: `callModel`, a read-only hermetic structured run over the vault, and
//  `runClaudeCode`, the user's own Claude Code for agents with engine: claude-code.
//  Started from AppState.startAfterHome. Doc: Overseer/Agents/Documentation - Agents.md
//

import AppKit
import Foundation
import Observation

@MainActor @Observable final class AgentScheduler {
    static let shared = AgentScheduler()

    /// The agent running now, if any.
    private(set) var running: String?
    /// Bumped whenever an agent's state changes, so the Starchart rebuilds its agents.
    private(set) var revision = 0

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Run Now requests waiting for the lock, kept on disk so a restart doesn't lose them.
    /// What the user told Sidekick when it asked for a run (overseer_run_agent), until that run starts.
    @ObservationIgnored private var askedFor: [String: String] = [:]
    @ObservationIgnored private var queue: [String] = [] { didSet { AgentRunStatus.saveQueue(queue, to: Self.queueFile) } }
    /// What the Starchart shows of each agent's latest run: waiting (and why), running, finished.
    /// One per agent. Observed.
    private(set) var cards: [AgentRunCard] = []
    /// The ones to show now, the one that matters most first (running, then waiting in queue
    /// order, then the newest finished).
    func visibleCards(now: Date = Date()) -> [AgentRunCard] {
        AgentRunStatus.ordered(cards, queue: queue, running: running, now: now)
    }
    /// The card that leads (the banner); the rest are in the drop-down.
    var card: AgentRunCard? { visibleCards().first }
    private func card(_ name: String) -> AgentRunCard? { cards.first { $0.name == name } }
    private func setCard(_ new: AgentRunCard) {
        if let k = cards.firstIndex(where: { $0.name == new.name }) { cards[k] = new } else { cards.append(new) }
    }
    private func updateCard(_ name: String, _ change: (inout AgentRunCard) -> Void) {
        guard let k = cards.firstIndex(where: { $0.name == name }) else { return }
        change(&cards[k])
    }
    /// While something waits, it's checked every few seconds rather than every minute.
    @ObservationIgnored private var waitTimer: Timer?
    nonisolated static var queueFile: URL {
        URL.sentientSupport.appendingPathComponent("Agents", isDirectory: true).appendingPathComponent("queue.json")
    }
    @ObservationIgnored private let registry = OverseerAgentRegistry.shared
    /// The obelisk's last attempt (fingerprint, when), so a failing model isn't asked every minute.
    @ObservationIgnored private var obeliskAttempt: (String, Date)?
    @ObservationIgnored private var obeliskForced = false
    /// Knowledge insights' last attempt, and a Refresh waiting for the lock.
    @ObservationIgnored private var insightsAttempt: (String, Date)?
    @ObservationIgnored private var insightsForced = false
    /// Fixes the user asked Insights to propose, waiting for the lock (InsightFixes).
    @ObservationIgnored private var fixQueue: [InsightFixes.Request] = []
    /// Insights whose fix is waiting or being written, and why the last try failed, by insight key.
    private(set) var fixing: Set<String> = []
    private(set) var fixFailed: [String: String] = [:]

    private var root: URL { VaultGenerator.vaultRoot }

    func start() {
        guard timer == nil else { return }
        // browser agents: their pages open in the default browser, in the background.
        AgentRunner.openInBrowser = { url in Task { @MainActor in AgentScheduler.openPage(url) } }
        let saved = AgentRunStatus.loadQueue(Self.queueFile)
        if !saved.isEmpty {
            queue = saved
            for name in saved {
                guard let c = contracts().first(where: { $0.name == name }) else { continue }
                setCard(AgentRunCard(name: c.name, agentID: c.id, report: root.appendingPathComponent(c.reportPath),
                                     phase: .waiting("Sentient's startup"), since: Date(), asked: true))
            }
            Log("Agents: \(saved.count) Run Now request(s) kept through a restart")
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in AgentScheduler.shared.tick() }
        }
        Task { try? await Task.sleep(for: .seconds(30)); tick() }
    }

    /// Something else is using the model or the knowledge base.
    var busy: Bool {
        if OverseerPresence.coordinator?.run.isRunning == true { return true }
        if VaultActivity.shared.editorBusy { return true }
        switch ProcessingCoordinator.shared.state {
        case .loadingModel, .processing, .preparing, .stopping: return true
        default: return false
        }
    }

    func contracts() -> [AgentContract] { OverseerAgentRegistry.contracts(root: root) }

    /// What's in the way of a run right now, first thing first.
    var blockers: [AgentRunStatus.Blocker] {
        var list: [AgentRunStatus.Blocker] = []
        if let running {
            if running == AgentObelisk.title { list.append(.job("the obelisk's inscription")) }
            else if running == KnowledgeInsights.title { list.append(.job("reading your notes for insights")) }
            else { list.append(.agent(running)) }
        }
        if OverseerPresence.coordinator?.run.isRunning == true { list.append(.sidekick) }
        if VaultActivity.shared.editorBusy { list.append(.editor) }
        switch ProcessingCoordinator.shared.state {
        case .loadingModel, .processing, .preparing, .stopping: list.append(.knowledgeUpdate)
        default: break
        }
        return list
    }

    func tick(now: Date = Date()) {
        defer { updateWaiting(); AgentDesktopPanels.shared.refresh() }
        guard running == nil, !busy else { return }
        let all = contracts()
        while let name = queue.first {
            queue.removeFirst()
            guard let c = all.first(where: { $0.name == name }) else {
                updateCard(name) { $0.phase = .failed("Its file is gone from Agents/."); $0.since = now }
                continue
            }
            let standing = registry.status(c, now: now)
            if standing.isApproved { launch(c, asked: true); return }
            updateCard(name) {
                $0.phase = .failed("It can't run: \(standing.label.lowercased()). Right-click it in the Starchart.")
                $0.since = now
            }
        }
        if writeFixIfQueued() { return }
        for c in all {
            switch registry.due(c, now: now) {
            case .run: launch(c, asked: false); return
            case .skip:
                registry.update(c.name) { $0.skippedUntil = now }
                Log("Agents: skipped a missed run (more than 6 hours late)")
                changed()
            case .wait: break
            }
        }
        writeObeliskIfStale(now: now)
        readInsightsIfDue(now: now)
    }

    // MARK: The obelisk's inscription

    private var home: URL { OutsideAgentSource.homeOverride ?? FileManager.default.homeDirectoryForCurrentUser }

    /// When the agents in the obelisk's system changed since its inscription was written (or the
    /// user asked for a new one), write it now: one model run, behind the same lock as agent runs.
    private func writeObeliskIfStale(now: Date) {
        guard running == nil else { return }
        let members = AgentObelisk.members(root: root, home: home)
        guard !members.isEmpty else { return }
        let fingerprint = AgentObelisk.fingerprint(members)
        if !obeliskForced {
            if AgentObelisk.cached()?.fingerprint == fingerprint { return }
            if let (last, at) = obeliskAttempt, last == fingerprint, now.timeIntervalSince(at) < 3600 { return }
        }
        obeliskForced = false
        obeliskAttempt = (fingerprint, now)
        running = AgentObelisk.title
        Log("Agents: writing the obelisk's inscription (\(members.count) agents)")
        task = Task { [weak self] in
            let request = AgentRunner.Request(prompt: AgentObelisk.prompt(members), schema: AgentObelisk.schema,
                                              web: false, root: AgentScheduler.obeliskScratch, timeout: 300)
            var ok = false
            if let raw = try? await AgentScheduler.callModel(request, hermetic: true), let summary = AgentObelisk.parse(raw) {
                AgentObelisk.store(.init(fingerprint: fingerprint, summary: summary, written: Date()))
                ok = true
            }
            Log("Agents: obelisk inscription \(ok ? "written" : "failed; listing the agents for now")")
            guard let self else { return }
            self.running = nil
            self.task = nil
            self.changed()
            self.tick()
        }
    }

    /// An empty folder for the obelisk's run, so its read-only tools find nothing to read.
    nonisolated static var obeliskScratch: URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sentient-agent-obelisk", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Right-click → Rewrite Inscription.
    func rewriteObelisk() {
        obeliskForced = true
        tick()
    }

    // MARK: Knowledge insights

    /// Read the whole knowledge base for insights (KnowledgeInsights) when the notes changed and the
    /// last reading is old enough, or on Refresh: one model run, behind the same lock as agent runs.
    private func readInsightsIfDue(now: Date) {
        guard running == nil else { return }
        let cached = KnowledgeInsights.cached()
        if !insightsForced, let cached, now.timeIntervalSince(cached.written) < KnowledgeInsights.minInterval { return }
        let notes = KnowledgeInsights.corpus(root: root)
        let fingerprint = KnowledgeInsights.fingerprint(notes)
        if insightsForced {
            insightsForced = false
            guard notes.count >= 2 else { return }
        } else {
            guard KnowledgeInsights.due(fingerprint: fingerprint, notes: notes.count, cached: cached, now: now) else { return }
            if let (last, at) = insightsAttempt, last == fingerprint, now.timeIntervalSince(at) < 3600 { return }
        }
        insightsAttempt = (fingerprint, now)
        running = KnowledgeInsights.title
        Log("Agents: reading the knowledge base for insights (\(notes.count) notes)")
        changed()
        task = Task { [weak self] in
            let request = AgentRunner.Request(prompt: KnowledgeInsights.prompt(notes, now: Date()), schema: KnowledgeInsights.schema,
                                              web: false, root: AgentScheduler.obeliskScratch, timeout: 600)
            var found: Int?
            if let raw = try? await AgentScheduler.callModel(request, hermetic: true, feature: "knowledge-insights"),
               let insights = KnowledgeInsights.parse(raw, notes: notes, fingerprint: fingerprint, now: Date()) {
                KnowledgeInsights.store(insights)
                found = insights.count
            }
            Log("Agents: knowledge insights \(found.map { "read, \($0) suggestion(s)" } ?? "failed")")
            guard let self else { return }
            self.running = nil
            self.task = nil
            self.changed()
            self.tick()
        }
    }

    // MARK: Fixes proposed from insights

    /// Ask for a fix to an insight (a stale fact, two duplicate notes): written as soon as the lock
    /// is free, ahead of scheduled agents, and kept as a proposal for the Review sheet.
    func proposeFix(_ request: InsightFixes.Request) {
        guard !fixing.contains(request.key) else { return }
        fixing.insert(request.key)
        fixFailed[request.key] = nil
        fixQueue.append(request)
        changed()
        tick()
    }

    private func writeFixIfQueued() -> Bool {
        guard running == nil, !fixQueue.isEmpty else { return false }
        let request = fixQueue.removeFirst()
        let root = self.root
        let texts = request.notes.compactMap { try? String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }
        guard texts.count == request.notes.count, texts.allSatisfy({ $0.count <= InsightFixes.maxNoteChars }) else {
            fail(request.key, texts.count == request.notes.count ? "That note is too long to fix this way." : "The note is gone.")
            return false
        }
        running = InsightFixes.title
        Log("Agents: writing a fix proposed from insights (\(request.kind.rawValue))")
        changed()
        task = Task { [weak self] in
            let others = request.kind == .merge
                ? await Task.detached(priority: .utility) { InsightFixes.otherNotes(root: root, except: request.notes) }.value : []
            let model = AgentRunner.Request(prompt: InsightFixes.prompt(request, texts: texts, now: Date()),
                                            schema: InsightFixes.schema, web: false, root: root, timeout: 600)
            var proposal: InsightFixes.Proposal?
            if let raw = try? await AgentScheduler.callModel(model, feature: "insight-fix") {
                proposal = InsightFixes.parse(raw, request: request, texts: texts, others: others, now: Date())
            }
            if let proposal { InsightFixes.save(proposal) }
            Log("Agents: insight fix \(proposal == nil ? "failed" : "proposed, \(proposal!.changes.count) note(s)")")
            guard let self else { return }
            self.running = nil
            self.task = nil
            if proposal == nil { self.fail(request.key, "Couldn't write a fix. Try again, or open the note.") }
            else { self.fixing.remove(request.key); self.changed() }
            self.tick()
        }
        return true
    }

    private func fail(_ key: String, _ why: String) {
        fixing.remove(key)
        fixFailed[key] = why
        changed()
    }

    /// The Insights drop-down's Refresh: read the knowledge base again as soon as the lock is free.
    func refreshInsights() {
        insightsForced = true
        tick()
    }

    /// A suggestion was acted on or dismissed: everything showing insights reloads.
    func insightsChanged() { changed() }

    var readingInsights: Bool { running == KnowledgeInsights.title }

    private func launch(_ contract: AgentContract, asked: Bool) {
        running = contract.name
        setCard(AgentRunCard(name: contract.name, agentID: contract.id, report: root.appendingPathComponent(contract.reportPath),
                             phase: .running, since: Date(), asked: asked))
        Log("Agents: running an agent")
        let context = OverseerStage.liveContext()
        let said = askedFor.removeValue(forKey: contract.name)
        task = Task { [weak self] in
            let outcome = await AgentRunner.run(contract, context: context, registry: OverseerAgentRegistry.shared,
                                                asked: said, model: { try await AgentScheduler.callModel($0) })
            Log("Agents: run \(outcome.ok ? "done" : "failed"), \(outcome.applied.count) edit(s) made, \(outcome.refused.count) refused")
            guard let self else { return }
            self.running = nil
            self.task = nil
            let summary = OverseerAgentRegistry.shared.state(contract.name).lastSummary ?? ""
            self.updateCard(contract.name) {
                $0.phase = outcome.ok ? .done(summary)
                    : .failed(outcome.summary.isEmpty ? "The run failed. Try Run Now again." : outcome.summary)
                $0.since = Date()
            }
            if let card = self.card(contract.name), let (title, body) = AgentRunStatus.notice(card) {
                Task { await Notify.overseer(title: title, body: body, open: card.report) }
            }
            self.changed()
            self.tick()
        }
        changed()
    }

    /// Keeps every waiting card's reason current (the first waits for what's in the way, each after
    /// it for the one ahead of it), and checks every 3 s while something waits.
    private func updateWaiting() {
        let waiting = queue.filter { $0 != running }
        let all = waiting.isEmpty ? [] : contracts()
        for (k, name) in waiting.enumerated() {
            guard let c = all.first(where: { $0.name == name }) else { continue }
            let why = k == 0 ? (AgentRunStatus.reason(blockers) ?? "the next check") : "“\(waiting[k - 1])”"
            let phase = AgentRunCard.Phase.waiting(why)
            let old = card(name)
            if old?.phase != phase {
                setCard(AgentRunCard(name: c.name, agentID: c.id, report: root.appendingPathComponent(c.reportPath),
                                     phase: phase, since: old?.isLive == true ? old!.since : Date(), asked: true))
            }
        }
        if queue.isEmpty { waitTimer?.invalidate(); waitTimer = nil }
        else if waitTimer == nil {
            waitTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
                Task { @MainActor in AgentScheduler.shared.tick() }
            }
        }
    }

    /// Close a finished card (it stays closed until that agent's next run).
    func dismissCard(_ name: String) { cards.removeAll { $0.name == name && !$0.isLive } }

    /// Take back a Run Now that hasn't started.
    func cancelRun(_ name: String) {
        queue.removeAll { $0 == name }
        cards.removeAll { $0.name == name && $0.phase != .running }
        changed()
    }

    func isQueued(_ name: String) -> Bool { queue.contains(name) && running != name }

    private func changed() {
        revision += 1
        AgentDesktopPanels.shared.refresh()   // display: desktop cards follow approval, pause and runs
    }

    // MARK: Commands (the Starchart)

    /// Run Now. asked: what the user told Sidekick that called for it, passed to the run.
    func runNow(_ name: String, asked: String? = nil) {
        guard running != name else { return }
        if let asked, !asked.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { askedFor[name] = asked }
        if !queue.contains(name) { queue.append(name) }
        Log("Agents: Run Now asked")
        tick()
    }

    func approve(_ name: String) {
        guard let c = contracts().first(where: { $0.name == name }) else { return }
        registry.approve(c)
        changed()
    }

    func deny(_ name: String) {
        guard let c = contracts().first(where: { $0.name == name }) else { return }
        registry.deny(c)
        queue.removeAll { $0 == name }
        changed()
    }

    /// Delete the agent's contract as a recorded change (the Chronicle keeps it, so it can be reborn
    /// from the Derelict) and forget its approval and runs. Its reports stay in Agents/Reports.
    @discardableResult
    func deleteAgent(_ name: String) -> Bool {
        guard running != name, let c = contracts().first(where: { $0.name == name }) else { return false }
        do {
            try Chronicle.shared.recordChange(root: root, reason: .editor) { try FileManager.default.removeItem(at: c.url) }
        } catch {
            Log("Agents: couldn't delete an agent (\(error.localizedDescription))")
            return false
        }
        registry.forget(name)
        queue.removeAll { $0 == name }
        Log("Agents: deleted an agent")
        changed()
        OverseerStage.shared.vaultChanged()
        return true
    }

    func setPaused(_ name: String, _ paused: Bool) {
        registry.setPaused(name, paused)
        if paused { queue.removeAll { $0 == name } }
        changed()
    }

    /// Create `Agents/<name>.md` from the template (a recorded change) and return it; nil if the
    /// name is unusable. An existing agent of that name is returned untouched.
    func newAgent(named raw: String) -> URL? {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, !name.hasPrefix("."), SkyEntityKind.agent.identity(name) != nil else { return nil }
        let url = root.appendingPathComponent(AgentContract.folder, isDirectory: true).appendingPathComponent(name + ".md")
        guard !FileManager.default.fileExists(atPath: url.path) else { return url }
        return writeContract(AgentContract.template(name: name), to: url) ? url : nil
    }

    /// A new contract file, as a recorded change; the sky picks it up waiting for approval.
    private func writeContract(_ text: String, to url: URL) -> Bool {
        do {
            try Chronicle.shared.recordChange(root: root, reason: .editor) {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
        } catch {
            Log("Agents: couldn't create a new agent (\(error.localizedDescription))")
            return false
        }
        changed()
        OverseerStage.shared.vaultChanged()
        return true
    }

    // MARK: Command the Obelisk

    /// The obelisk is shaping an agent from the user's words.
    private(set) var commanding = false

    enum CommandOutcome: Equatable {
        case created(name: String, file: URL)
        case failed(String)
    }

    /// Turn the user's description into an agent contract (one hermetic model run) and write it.
    /// The agent waits for approval like any other.
    func commandObelisk(_ request: String) async -> CommandOutcome {
        let asked = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return .failed("Tell the obelisk what the agent should do.") }
        guard !commanding else { return .failed("The obelisk is already shaping an agent.") }
        commanding = true
        defer { commanding = false }
        let existing = contracts().map(\.name)
        Log("Agents: the obelisk was commanded")
        let request = AgentRunner.Request(prompt: ObeliskCommand.prompt(asked, existing: existing, now: Date()),
                                          schema: ObeliskCommand.schema, web: false, root: AgentScheduler.obeliskScratch, timeout: 300)
        guard let raw = try? await AgentScheduler.callModel(request, hermetic: true, feature: "agent-command"),
              let draft = ObeliskCommand.parse(raw, existing: existing) else {
            Log("Agents: the obelisk's command failed")
            return .failed("The obelisk couldn't shape that into an agent. Try saying what it should do and when.")
        }
        let url = root.appendingPathComponent(AgentContract.folder, isDirectory: true).appendingPathComponent(draft.name + ".md")
        guard !FileManager.default.fileExists(atPath: url.path) else { return .failed("An agent named “\(draft.name)” already exists.") }
        guard writeContract(ObeliskCommand.contract(draft), to: url) else { return .failed("Couldn't write the agent's file.") }
        Log("Agents: the obelisk created an agent")
        return .created(name: draft.name, file: url)
    }

    // MARK: The model

    /// Read-only and hermetic: the vault is the working directory, no MCP servers or user config,
    /// web search only when the contract allows it.
    static func callModel(_ request: AgentRunner.Request, hermetic: Bool = false, feature: String? = nil) async throws -> String {
        if request.engine == .claudeCode { return try await runClaudeCode(request) }
        var inv = CodexCLI.Invocation(prompt: request.prompt)
        inv.feature = feature ?? (hermetic ? "agent-obelisk" : "agent")
        inv.toolsDisabled = hermetic           // the obelisk writes from the descriptions alone
        inv.sandbox = .readOnly
        inv.cwd = request.root.path
        inv.webSearch = request.web
        inv.includeUserConfig = false
        inv.outputSchema = request.schema
        inv.timeout = request.timeout
        return try await FrontierRun.run(inv).jsonResult
    }

    // MARK: Claude Code agents

    /// Your own Claude Code, headless, in the agent's folder: your login, settings, MCP servers and
    /// skills, with only the tools its access allows. Its session is kept like any other.
    /// Opens an agent's page without pulling the browser in front of what you're doing.
    /// Goes to the copy of the default browser that's already running, if one is: a browser run
    /// from somewhere other than where macOS expects it (its installer disk image, say) would
    /// otherwise get a second copy started that can't open its profile, and nothing would show.
    static func openPage(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        let handler = NSWorkspace.shared.urlForApplication(toOpen: url)
        let running = handler.flatMap { Bundle(url: $0)?.bundleIdentifier }
            .map { NSRunningApplication.runningApplications(withBundleIdentifier: $0) } ?? []
        let app = AgentBrowser.browserCopy(installed: handler,
                                            running: running.compactMap { r in r.bundleURL.map { ($0, r.launchDate ?? .distantFuture) } })
        let done: @Sendable (NSRunningApplication?, (any Error)?) -> Void = { _, error in
            if let error { Log("Agents: couldn't open a page \(ErrorLabel(error))") }
        }
        if let app { NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config, completionHandler: done) }
        else { NSWorkspace.shared.open(url, configuration: config, completionHandler: done) }
        Log("Agents: opened a page in the browser\(app != nil && app != handler ? " (its running copy)" : "")")
    }

    static func runClaudeCode(_ request: AgentRunner.Request) async throws -> String {
        guard let binary = ClaudeCLI.locateBinary() else { throw AgentRunError.claudeCode("isn't installed on this Mac") }
        let out = try await CodexCLI.executeAsync(binary: binary, args: AgentRunner.claudeCodeArguments(request), stdinText: request.prompt,
                                                  cwd: request.root.path, timeout: request.timeout,
                                                  extraEnv: ClaudeCLI.baseEnv, includeCustomProviderKey: false)
        return try AgentRunner.claudeCodeReport(stdout: out.stdout, status: out.status, stderr: out.stderr)
    }

    /// Factory reset: forget approvals and runs (the vault, and so the contracts, goes separately).
    static func eraseForReset() {
        OverseerAgentRegistry.shared.wipe()
        try? FileManager.default.removeItem(at: KnowledgeInsights.folder)
    }
}
