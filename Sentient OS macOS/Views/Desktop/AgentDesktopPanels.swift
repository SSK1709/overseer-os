//
//  AgentDesktopPanels.swift
//  Sentient OS macOS
//
//  The desktop cards of agents with `display: desktop`: one borderless panel per agent, on the
//  desktop itself (above the icons, behind every window, on every Space), showing the agent's latest
//  display (AgentDisplay). The next timed row is marked and counted down live; rows whose time has
//  passed dim. Drag a card to move it (remembered per agent); right-click for Open Report, Run Now
//  and Hide Until the Next Run. Only approved, unpaused agents show; a card goes when its agent is
//  paused, changed (until approved again), deleted or set back to display: none.
//  Refreshed by AgentScheduler whenever an agent's state changes. Doc: Overseer/Agents/Documentation - Agents.md
//

import AppKit
import SwiftUI

@MainActor
final class AgentDesktopPanels {
    static let shared = AgentDesktopPanels()

    private var panels: [String: NSPanel] = [:]
    private var shown: [String: AgentDisplay] = [:]
    private var moveObservers: [String: NSObjectProtocol] = [:]
    nonisolated private static let positionKey = "agents.desktop.position."
    nonisolated private static let hiddenKey = "agents.desktop.hiddenUntil."

    private init() {}

    /// Show what should be on the desktop now, and nothing else.
    func refresh() {
        guard ProcessInfo.processInfo.environment["SENTIENT_SELFTEST"] == nil else { return }
        let root = VaultGenerator.vaultRoot
        var wanted: [String: AgentDisplay] = [:]
        for contract in OverseerAgentRegistry.contracts(root: root) where contract.display == .desktop {
            guard OverseerAgentRegistry.shared.status(contract).isApproved,
                  let display = AgentDisplay.load(contract.name) else { continue }
            let hiddenUntil = UserDefaults.standard.double(forKey: Self.hiddenKey + contract.name)
            if hiddenUntil > 0, display.updated.timeIntervalSince1970 <= hiddenUntil { continue }
            wanted[contract.name] = display
        }
        for name in panels.keys where wanted[name] == nil { close(name) }
        for (index, (name, display)) in wanted.sorted(by: { $0.key < $1.key }).enumerated() {
            if let panel = panels[name] {
                if shown[name] != display { panel.contentView = host(display); panel.setContentSize(panel.contentView!.fittingSize) }
            } else {
                open(display, index: index)
            }
            shown[name] = display
        }
    }

    private func host(_ display: AgentDisplay) -> NSView {
        let view = NSHostingView(rootView: AgentDesktopCard(display: display, actions: .init(
            openReport: { Self.openReport(display.name) },
            runNow: { AgentScheduler.shared.runNow(display.name) },
            hide: { [weak self] in self?.hideUntilNextRun(display) })))
        view.frame.size = view.fittingSize
        return view
    }

    private func open(_ display: AgentDisplay, index: Int) {
        let content = host(display)
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: content.frame.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = content
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        // On the desktop: above its icons, below every window, on every Space, out of ⌘-Tab and Exposé.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setFrameOrigin(origin(for: display.name, size: content.frame.size, index: index))
        panel.orderFrontRegardless()
        panels[display.name] = panel
        moveObservers[display.name] = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [name = display.name] note in
            guard let window = note.object as? NSWindow else { return }
            let o = window.frame.origin
            UserDefaults.standard.set([o.x, o.y], forKey: Self.positionKey + name)
        }
        Log("Agents: a desktop card is showing")
    }

    private func close(_ name: String) {
        if let observer = moveObservers.removeValue(forKey: name) { NotificationCenter.default.removeObserver(observer) }
        panels.removeValue(forKey: name)?.close()
        shown[name] = nil
    }

    /// Where it was dragged to, if that's still on a screen; otherwise the top right of the main
    /// screen, cards stacked down.
    private func origin(for name: String, size: NSSize, index: Int) -> NSPoint {
        if let saved = UserDefaults.standard.array(forKey: Self.positionKey + name) as? [Double], saved.count == 2 {
            let point = NSPoint(x: saved[0], y: saved[1])
            if NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -20, dy: -20).contains(NSPoint(x: point.x + 40, y: point.y + 20)) }) {
                return point
            }
        }
        let frame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: frame.maxX - size.width - 28, y: frame.maxY - size.height - 28 - CGFloat(index) * (size.height + 16))
    }

    private func hideUntilNextRun(_ display: AgentDisplay) {
        UserDefaults.standard.set(display.updated.timeIntervalSince1970, forKey: Self.hiddenKey + display.name)
        refresh()
    }

    private static func openReport(_ name: String) {
        guard let contract = OverseerAgentRegistry.contracts(root: VaultGenerator.vaultRoot).first(where: { $0.name == name }) else { return }
        let url = VaultGenerator.vaultRoot.appendingPathComponent(contract.reportPath)
        NSApp.activate(ignoringOtherApps: true)
        OverseerStage.shared.spotlight(urls: [url], open: url)
    }
}

/// The card: title, the line under it, the rows (the next one lit, with a countdown; past ones dim),
/// and when it was made.
struct AgentDesktopCard: View {
    struct Actions {
        var openReport: () -> Void
        var runNow: () -> Void
        var hide: () -> Void
    }

    let display: AgentDisplay
    var actions: Actions

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let next = display.nextIndex(now: now)
            VStack(alignment: .leading, spacing: 0) {
                Text(display.title)
                    .font(.system(size: 15, weight: .semibold, design: .serif)).foregroundStyle(.white)
                if !display.subtitle.isEmpty {
                    Text(display.subtitle).font(.system(size: 11)).foregroundStyle(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                }
                VStack(spacing: 2) {
                    ForEach(Array(display.rows.enumerated()), id: \.offset) { index, row in
                        rowView(row, isNext: index == next, isPast: display.isPast(index, now: now), now: now)
                    }
                }
                .padding(.top, 12)
                Text(display.footer(now: now))
                    .font(.system(size: 9.5)).foregroundStyle(.white.opacity(0.42)).padding(.top, 10)
            }
            .padding(16)
            .frame(width: 250, alignment: .leading)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .environment(\.colorScheme, .dark)
        }
        .contextMenu {
            Button("Open Report", action: actions.openReport)
            Button("Run Now", action: actions.runNow)
            Divider()
            Button("Hide Until the Next Run", action: actions.hide)
        }
        .help("\(display.name) · drag to move · right-click for more")
    }

    private func rowView(_ row: AgentDisplay.Row, isNext: Bool, isPast: Bool, now: Date) -> some View {
        let accent = Color(red: 0.45, green: 0.86, blue: 0.95)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(row.label).font(.system(size: 12.5, weight: isNext ? .semibold : .regular))
            if isNext, let when = display.date(of: row) {
                Text(AgentDisplay.countdown(to: when, from: now))
                    .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(accent.opacity(0.9))
            }
            Spacer(minLength: 8)
            Text(row.value).font(.system(size: 12.5, weight: isNext ? .semibold : .regular).monospacedDigit())
        }
        .foregroundStyle(isNext ? accent : .white.opacity(isPast ? 0.38 : 0.86))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(isNext ? accent.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}
