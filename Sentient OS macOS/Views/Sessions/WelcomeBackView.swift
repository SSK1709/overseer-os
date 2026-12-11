//
//  WelcomeBackView.swift
//  Sentient OS macOS
//
//  Home's "Welcome back" capsule (in the top bar, after Proactive) and its drop-down: how long you
//  were away, where you left off (notes you had open in Knowledge; apps and documents if you let
//  Sentient remember them), with Reopen, and what happened since (note changes by who, AI changes to
//  review, agent runs, agents waiting, new insights), each with a way to look. Shown after a return
//  of 30 minutes or more until you dismiss it. Data: SessionRecorder.briefing.
//  Doc: Overseer/Sessions/Documentation - Session Memory.md
//

import SwiftUI

struct WelcomeBackCapsule: View {
    @State private var open = false
    private var recorder: SessionRecorder { .shared }

    var body: some View {
        if let briefing = recorder.briefing {
            Button { open.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "sunrise")
                    Text("Welcome back")
                    if briefing.count > 0 {
                        Text("\(briefing.count)").font(.system(size: 9, weight: .semibold)).monospacedDigit()
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.white.opacity(0.08), in: Capsule())
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .sidekickGlass(radius: 15, prominent: true)
            }
            .buttonStyle(SidekickPressStyle())
            .help("Where you left off, and what happened while you were away")
            .accessibilityIdentifier("sidekick.welcomeBack")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                WelcomeBackPanel(briefing: briefing) { open = false }
            }
            .transition(.opacity)
        }
    }
}

struct WelcomeBackPanel: View {
    let briefing: SessionMemory.Briefing
    /// In the Starchart, Dismiss only closes the panel: the Welcome back circle stays (it goes once
    /// dismissed on Home, or when you're next away).
    var keepsOnDismiss = false
    let close: () -> Void
    @AppStorage(SessionRecorder.appsKey) private var remembersApps = false

    private var root: URL { VaultGenerator.vaultRoot }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome back").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.Ink.statusInk)
                Text("You were away \(SessionMemory.duration(briefing.away.away)), since \(since).")
                    .font(.system(size: 12)).foregroundStyle(Theme.Ink.label)
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 12)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    leftOff
                    if !briefing.whileAwayIsEmpty { whileAway }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 460)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            HStack {
                if !remembersApps {
                    Text("Apps and documents aren't remembered.").font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                        .help("Turn on Remember apps and documents in Settings → Sidekick")
                }
                Spacer()
                Button("Dismiss") {
                    if !keepsOnDismiss { SessionRecorder.shared.dismiss() }
                    close()
                }
                    .buttonStyle(.borderless).font(.system(size: 12))
                    .help(keepsOnDismiss ? "Close this; Welcome back stays until you dismiss it on Home" : "Hide this until you're next away")
            }
            .padding(.horizontal, 18).padding(.vertical, 10)
        }
        .frame(width: 380)
        .background(Theme.Ink.cardBG)
        .preferredColorScheme(.dark)
    }

    private var since: String {
        let from = briefing.away.from
        return Calendar.current.isDateInToday(from)
            ? from.formatted(date: .omitted, time: .shortened)
            : from.formatted(.dateTime.weekday(.wide).hour().minute())
    }

    // MARK: Where you left off

    @ViewBuilder private var leftOff: some View {
        section("Where you left off") {
            if briefing.leftOffIsEmpty {
                Text(remembersApps ? "Nothing recorded in the hours before you left." : "No notes were open in Knowledge before you left.")
                    .font(.system(size: 12)).foregroundStyle(Theme.Ink.body)
            }
            ForEach(briefing.notes, id: \.self) { path in
                row(icon: "doc.text", title: title(path), detail: folder(path)) {
                    button("Open") { show([path], open: path) }
                }
            }
            ForEach(briefing.apps, id: \.bundleID) { app in
                row(icon: nil, app: app.bundleID, title: app.name,
                    detail: ([SessionMemory.duration(app.seconds)] + app.documents.map(fileName) + app.titles.filter { t in !app.documents.contains { t.contains(fileName($0)) } }.prefix(2)).joined(separator: " · ")) {
                    button("Reopen") { reopen(app) }
                }
            }
            if briefing.notes.count + briefing.apps.count > 1 {
                Button { reopenAll() } label: { Label("Reopen all", systemImage: "arrow.uturn.backward") }
                    .buttonStyle(.borderless).font(.system(size: 12, weight: .medium))
                    .help("Open these notes in Knowledge and reopen these apps and documents")
            }
        }
    }

    // MARK: While you were away

    @ViewBuilder private var whileAway: some View {
        section("While you were away") {
            ForEach(briefing.changes, id: \.by) { group in
                row(icon: icon(group.by), title: group.label, detail: group.notes.prefix(3).map(title).joined(separator: " · ")
                    + (group.notes.count > 3 ? " and \(group.notes.count - 3) more" : "")) {
                    if group.notes.contains(where: exists) {
                        button("Show") { show(group.notes, open: group.notes.count == 1 ? group.notes[0] : nil) }
                    }
                }
            }
            if briefing.reviewsWaiting > 0 {
                row(icon: "checklist", title: briefing.reviewsWaiting == 1 ? "1 AI change waiting for your review" : "\(briefing.reviewsWaiting) AI changes waiting for your review", detail: nil) {
                    button("Review") { OverseerStage.shared.showReview(); close() }
                }
            }
            ForEach(briefing.agents, id: \.name) { run in
                let failed = run.outcome?.hasPrefix("failed") ?? false
                row(icon: failed ? "exclamationmark.triangle" : "sparkle", title: "\(run.name) \(failed ? "failed" : "ran") at \(run.at.formatted(date: .omitted, time: .shortened))",
                    detail: failed ? run.outcome : run.summary) {
                    button("Report") { let p = "\(AgentContract.folder)/\(AgentContract.reportsFolder)/\(run.name).md"; show([p], open: p) }
                }
            }
            if !briefing.agentsWaiting.isEmpty {
                row(icon: "hand.raised", title: briefing.agentsWaiting.count == 1 ? "1 agent is waiting for your approval" : "\(briefing.agentsWaiting.count) agents are waiting for your approval",
                    detail: briefing.agentsWaiting.joined(separator: " · ")) {
                    button("Show") { show(briefing.agentsWaiting.map { "\(AgentContract.folder)/\($0).md" }, open: nil) }
                }
            }
            if briefing.newInsights > 0 {
                row(icon: "sparkles", title: briefing.newInsights == 1 ? "1 new insight about your notes" : "\(briefing.newInsights) new insights about your notes",
                    detail: "In the Starchart's Insights") {
                    button("Open") { HomeWindowOpening.open(.knowledge); close() }
                }
            }
        }
    }

    // MARK: Parts

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MonoCaps(title, size: 8.5, tracking: 2, color: Theme.Ink.label)
            content()
        }
    }

    private func row<Trailing: View>(icon: String?, app: String? = nil, title: String, detail: String?, @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Group {
                if let app, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
                } else {
                    Image(systemName: icon ?? "app").font(.system(size: 12)).foregroundStyle(Theme.Ink.body)
                }
            }
            .frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.Ink.statusInk).lineLimit(2)
                if let detail, !detail.isEmpty {
                    Text(detail).font(.system(size: 11)).foregroundStyle(Theme.Ink.body).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.borderless).font(.system(size: 12))
    }

    private func icon(_ by: String) -> String {
        switch by {
        case "ai": "moon.stars"
        case "agent": "sparkle"
        case "insight": "wand.and.stars"
        case "editor": "square.and.pencil"
        case "restore": "clock.arrow.circlepath"
        default: "arrow.triangle.2.circlepath"
        }
    }

    private func title(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    private func folder(_ path: String) -> String? {
        let parts = path.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: " › ") : nil
    }
    private func fileName(_ path: String) -> String { (path as NSString).lastPathComponent }
    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: root.appendingPathComponent(path).path) }

    // MARK: Doing

    private func show(_ paths: [String], open: String?) {
        let urls = paths.map { root.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return }
        let target = open.map { root.appendingPathComponent($0) }.flatMap { urls.contains($0) ? $0 : nil }
        OverseerStage.shared.spotlight(urls: urls, open: target)
        close()
    }

    private func reopen(_ app: SessionMemory.AppTime) {
        let documents = app.documents.map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        if documents.isEmpty {
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        } else {
            NSWorkspace.shared.open(documents, withApplicationAt: appURL, configuration: configuration)
        }
    }

    private func reopenAll() {
        for app in briefing.apps.reversed() { reopen(app) }
        if !briefing.notes.isEmpty { show(briefing.notes, open: briefing.notes[0]) } else { close() }
    }
}
