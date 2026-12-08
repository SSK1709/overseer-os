//
//  AgentRunBanner.swift
//  Sentient OS macOS
//
//  The card at the top of the Starchart while an agent run is waiting, running, or just finished:
//  its name; "Waiting to run · Starts when Sidekick's task finishes." with Cancel; "Running" with a
//  clock; "Finished" with the report's first line and Open report; or what went wrong. A finished
//  card stays 10 minutes or until closed; closing it dissolves it: it blurs, brightens and lifts away
//  while motes of its light drift up off it. The agent's body pulses in the sky meanwhile
//  (KnowledgeView's attention). With more than one agent's status showing, AgentRunStack leads with
//  the one that matters most and puts the rest in a drop-down under it ("3 agents").
//  Data: AgentScheduler.visibleCards. Doc: Overseer/Agents/Documentation - Agents.md
//

import AppKit
import SwiftUI

struct AgentRunBanner: View {
    let card: AgentRunCard
    var onOpenReport: (URL) -> Void
    var onShowAgent: (URL) -> Void
    private var scheduler: AgentScheduler { .shared }
    /// When the close button was pressed: the dissolve runs from then.
    @State private var dissolving: Date?
    static let dissolveDuration: TimeInterval = 0.95

    var body: some View {
        TimelineView(.animation(paused: dissolving == nil)) { context in
            let p = dissolving.map { min(1, context.date.timeIntervalSince($0) / Self.dissolveDuration) } ?? 0
            banner
                .blur(radius: 12 * p)
                .brightness(0.22 * sin(.pi * min(1, p * 1.4)))
                .scaleEffect(1 + 0.05 * p)
                .offset(y: -12 * p)
                .opacity(1 - pow(p, 1.4))
                .overlay {
                    if p > 0 { DissolveMotes(progress: p, tint: tint).padding(-44).allowsHitTesting(false) }
                }
        }
        .allowsHitTesting(dissolving == nil)
    }

    /// Close: dissolve, then take the card away.
    private func dissolve() {
        let name = card.name
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { scheduler.dismissCard(name); return }
        dissolving = Date()
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.dissolveDuration) { AgentScheduler.shared.dismissCard(name) }
    }

    private var banner: some View {
        HStack(alignment: .center, spacing: 12) {
            icon.frame(width: 26, height: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    MonoCaps(card.title, size: 8, tracking: 1.8, color: tint)
                    if card.phase == .running {
                        TimelineView(.periodic(from: card.since, by: 1)) { context in
                            MonoCaps(Self.clock(context.date.timeIntervalSince(card.since)), size: 8, tracking: 1.5, color: Theme.Ink.label)
                        }
                    }
                }
                Text(card.name).font(.system(size: 14, design: .serif)).foregroundStyle(Theme.Ink.statusInk)
                Text(card.detail).font(.system(size: 11.5)).foregroundStyle(Theme.Ink.body).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 360, alignment: .leading)
            HStack(spacing: 10) {
                switch card.phase {
                case .waiting:
                    Button("Cancel") { scheduler.cancelRun(card.name) }
                case .running:
                    EmptyView()
                case .done:
                    Button("Open report") { onOpenReport(card.report) }.foregroundStyle(Theme.dawnCyan)
                case .failed:
                    Button("Show agent") { onShowAgent(card.agentID) }.foregroundStyle(Theme.dawnCyan)
                }
                if !card.isLive {
                    Button { dissolve() } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.Ink.label)
                    }
                    .help("Close")
                }
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(Theme.Ink.cardBG.opacity(0.94), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(tint.opacity(0.45), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("starchart.agentRun")
    }

    @ViewBuilder private var icon: some View {
        switch card.phase {
        case .waiting: Image(systemName: "hourglass").font(.system(size: 15)).foregroundStyle(tint)
        case .running: ProgressView().controlSize(.small).tint(tint)
        case .done: Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(tint)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 16)).foregroundStyle(tint)
        }
    }

    private var tint: Color { Self.tint(card.phase) }

    static func tint(_ phase: AgentRunCard.Phase) -> Color {
        switch phase {
        case .waiting: Color(red: 1, green: 0.74, blue: 0.32)
        case .running: Theme.dawnCyan
        case .done: Theme.Ink.green
        case .failed: Color(red: 1, green: 0.42, blue: 0.4)
        }
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Motes of a closing banner's light, drifting up off it as it dissolves.
private struct DissolveMotes: View {
    let progress: Double
    let tint: Color
    static let count = 36

    var body: some View {
        Canvas { ctx, size in
            ctx.blendMode = .plusLighter
            func hash(_ x: Double) -> Double { let v = sin(x) * 43758.5453; return v - floor(v) }
            let inset: CGFloat = 44
            let w = size.width - 2 * inset, h = size.height - 2 * inset
            for k in 0..<Self.count {
                let key = Double(k) * 12.9898
                let h1 = hash(key), h2 = hash(key + 3.7), h3 = hash(key + 7.1), h4 = hash(key + 9.9)
                let q = min(1, max(0, (progress - 0.3 * h3) / 0.7))
                guard q > 0, q < 1 else { continue }
                let rise = CGFloat(18 + 40 * h4) * CGFloat(1 - pow(1 - q, 2))
                let drift = CGFloat(sin(q * .pi * (1 + h2)) * 10 * (h1 - 0.5))
                let point = CGPoint(x: inset + CGFloat(0.05 + 0.9 * h1) * w + drift,
                                    y: inset + CGFloat(0.15 + 0.7 * h2) * h - rise)
                let r = CGFloat(1.1 + 1.8 * h2) * CGFloat(1 - 0.4 * q)
                let a = sin(.pi * q) * (0.55 + 0.4 * h4)
                let glow = Path(ellipseIn: CGRect(x: point.x - r * 3, y: point.y - r * 3, width: r * 6, height: r * 6))
                ctx.fill(glow, with: .radialGradient(Gradient(colors: [.white.opacity(a), tint.opacity(a * 0.6), .clear]),
                                                     center: point, startRadius: 0, endRadius: r * 3))
            }
        }
    }
}

/// Every agent status showing: the one that matters most as the banner, and when there's more than
/// one, a drop-down under it in the middle ("3 agents", a dot per status) listing the others.
struct AgentRunStack: View {
    let cards: [AgentRunCard]
    var onOpenReport: (URL) -> Void
    var onShowAgent: (URL) -> Void
    @State private var open = false

    var body: some View {
        VStack(spacing: 8) {
            if let lead = cards.first {
                AgentRunBanner(card: lead, onOpenReport: onOpenReport, onShowAgent: onShowAgent)
                    .id(lead.name)
            }
            if cards.count > 1 {
                Button { withAnimation(.spring(duration: 0.32)) { open.toggle() } } label: {
                    HStack(spacing: 7) {
                        HStack(spacing: 3) {
                            ForEach(cards.prefix(6), id: \.name) { c in
                                Circle().fill(AgentRunBanner.tint(c.phase)).frame(width: 5, height: 5)
                            }
                        }
                        MonoCaps(AgentRunStatus.dropDownLabel(cards.count), size: 8, tracking: 1.6, color: Theme.Ink.label)
                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(Theme.Ink.label).rotationEffect(.degrees(open ? 180 : 0))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Theme.Ink.cardBG.opacity(0.92), in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(open ? "Hide the other agents" : "Show every agent's status")
                .accessibilityIdentifier("starchart.agentRuns")
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                if open {
                    VStack(spacing: 6) {
                        ForEach(cards.dropFirst(), id: \.name) { c in
                            AgentRunBanner(card: c, onOpenReport: onOpenReport, onShowAgent: onShowAgent)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .animation(.easeOut(duration: 0.25), value: cards.map(\.name))
        .onChange(of: cards.count) { _, count in if count < 2 { open = false } }
    }
}
