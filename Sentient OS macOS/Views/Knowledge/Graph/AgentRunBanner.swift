//
//  AgentRunBanner.swift
//  Sentient OS macOS
//
//  The card at the top of the Starchart while an agent run is waiting, running, or just finished:
//  its name; "Waiting to run · Starts when Sidekick's task finishes." with Cancel; "Running" with a
//  clock; "Finished" with the report's first line and Open report; or what went wrong. A finished
//  card stays 10 minutes or until closed. The agent's body pulses in the sky meanwhile
//  (KnowledgeView's attention). Data: AgentScheduler.card. Doc: Overseer/Agents/Documentation - Agents.md
//

import SwiftUI

struct AgentRunBanner: View {
    let card: AgentRunCard
    var onOpenReport: (URL) -> Void
    var onShowAgent: (URL) -> Void
    private var scheduler: AgentScheduler { .shared }

    var body: some View {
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
                    Button { scheduler.dismissCard() } label: {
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

    private var tint: Color {
        switch card.phase {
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
