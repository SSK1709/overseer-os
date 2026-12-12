//
//  OverseerWidgets.swift
//  Sentient OS macOS
//
//  Small widgets inside the Starchart's box, just above the text field: Welcome back (after a
//  return of 30 minutes or more) and Sentient OS's proactive cards. They read the same data as
//  Home (SessionRecorder.briefing, and Home's own ForYouModel), so the two always agree: dismissing
//  a card in one dismisses it in both. Each opens its panel, which bubbles up out of the box
//  (OverseerDockPanels): Welcome back opens Home's own Welcome back panel; a card shows its draft
//  before anything is sent, with the card's action, "Edit in classic view" and "Dismiss" (closes the panel; the card stays). Several scroll side by side; when they don't all fit, a
//  small arrow at either edge (shown only when there's more that way) scrolls by a page. They fold
//  away while you type.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

struct OverseerWidgets: View {
    let coordinator: CommandCoordinator
    let cards: ForYouModel
    /// Open a panel (it bubbles out of the box).
    let open: (OverseerPanel) -> Void
    private var recorder: SessionRecorder { .shared }
    @State private var position = ScrollPosition(edge: .leading)
    /// What's out of view on each side, from the scroll geometry.
    @State private var more = Overflow()

    struct Overflow: Equatable {
        var offset: CGFloat = 0, content: CGFloat = 0, visible: CGFloat = 0
        var left: Bool { offset > 1 }
        var right: Bool { offset + visible < content - 1 }
    }

    /// The cards a widget shows: real, dealt and not flying off (demo decks and the gift stay on Home).
    static func shown(_ cards: ForYouModel) -> [ForYouModel.Entry] {
        cards.entries.filter { $0.action != nil && $0.dealt && $0.flight == nil && $0.phase != .sealed }
    }

    static func hasAny(_ cards: ForYouModel) -> Bool {
        SessionRecorder.shared.briefing != nil || !shown(cards).isEmpty
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let briefing = recorder.briefing { WelcomeWidget(briefing: briefing) { open(.welcome) } }
                ForEach(Self.shown(cards)) { entry in
                    CardWidget(entry: entry, cards: cards) { open(.cards(entry.id)) }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
            .animation(.spring(response: 0.4, dampingFraction: 0.82), value: Self.shown(cards).map(\.id))
        }
        .scrollPosition($position)
        .onScrollGeometryChange(for: Overflow.self) { g in
            Overflow(offset: g.contentOffset.x, content: g.contentSize.width, visible: g.containerSize.width)
        } action: { _, now in more = now }
        .overlay(alignment: .leading) { if more.left { arrow(-1) } }
        .overlay(alignment: .trailing) { if more.right { arrow(1) } }
        .animation(.easeOut(duration: 0.15), value: more.left)
        .animation(.easeOut(duration: 0.15), value: more.right)
    }

    /// Scroll a page (most of the visible width) that way; the widgets under it fade into the edge.
    private func arrow(_ direction: CGFloat) -> some View {
        Button {
            let page = max(80, more.visible * 0.8)
            let target = min(max(0, more.offset + direction * page), max(0, more.content - more.visible))
            withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { position.scrollTo(x: target) }
        } label: {
            Image(systemName: direction < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Theme.Ink.body)
                .frame(width: 20, height: 20)
                .background(.black.opacity(0.55), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6).padding(.top, 8)
        .frame(width: 44, alignment: direction < 0 ? .leading : .trailing)
        .frame(maxHeight: .infinity)
        .background(LinearGradient(colors: [.black.opacity(0.5), .clear],
                                   startPoint: direction < 0 ? .leading : .trailing,
                                   endPoint: direction < 0 ? .trailing : .leading))
        .help(direction < 0 ? "Earlier widgets" : "More widgets")
        .accessibilityLabel(direction < 0 ? "Scroll widgets left" : "Scroll widgets right")
        .transition(.opacity)
    }
}

/// A widget's chip: one line, quiet glass, an accent.
private struct WidgetChip<Label: View>: View {
    var accent: Color
    @ViewBuilder var label: Label
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(accent).frame(width: 6, height: 6)
            label
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(Theme.Ink.body)
        .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 6)
        .background(.white.opacity(0.06), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.09), lineWidth: 0.75))
        .contentShape(Capsule())
    }
}

/// "Welcome back · away 2 h · 3 things changed", opening Home's Welcome back panel.
private struct WelcomeWidget: View {
    let briefing: SessionMemory.Briefing
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            WidgetChip(accent: Theme.Ink.amber) {
                Image(systemName: "sunrise").font(.system(size: 10))
                Text(Self.summary(briefing)).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .help("Where you left off, and what happened while you were away")
        .accessibilityLabel("Welcome back. " + Self.summary(briefing))
    }

    static func summary(_ b: SessionMemory.Briefing) -> String {
        var parts = ["Welcome back", "away \(SessionMemory.duration(b.away.away))"]
        if b.count > 0 { parts.append("\(b.count) \(b.count == 1 ? "thing" : "things") changed") }
        return parts.joined(separator: " · ")
    }
}

/// One proactive card: its title; open it to read the draft and act.
private struct CardWidget: View {
    let entry: ForYouModel.Entry
    let cards: ForYouModel
    let open: () -> Void

    private var working: Bool { if case .working = entry.phase { return true } else { return false } }

    var body: some View {
        HStack(spacing: 2) {
            Button(action: open) {
                WidgetChip(accent: entry.b.accent) {
                    Text(entry.b.title).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                    if working { ProgressView().controlSize(.mini) }
                    if entry.phase == .done { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                }
            }
            .buttonStyle(.plain)
            .help(entry.b.body)
            .accessibilityLabel(entry.b.kicker + ". " + entry.b.title)
            if entry.phase == .offer {
                Button { cards.dismiss(entry.id, toward: CGSize(width: 0, height: -1)) } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Theme.Ink.label)
                        .frame(width: 18, height: 18).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Not now (dismisses it on Home too)")
                .accessibilityLabel("Dismiss " + entry.b.title)
            }
        }
    }
}

/// The card, read before acting: what it found, the draft it would send, and the choices.
struct CardPanel: View {
    /// Headings, bold or bullets: a brief to render, not a message to show as typed.
    static func isMarkdown(_ s: String) -> Bool {
        s.contains("\n#") || s.hasPrefix("#") || s.contains("**") || s.contains("\n- ")
    }

    let entry: ForYouModel.Entry
    let cards: ForYouModel
    let coordinator: CommandCoordinator
    let close: () -> Void

    var body: some View {
        let b = entry.b
        VStack(alignment: .leading, spacing: 10) {
            Text(b.kicker).font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(b.accent).textCase(.uppercase)
            Text(b.title).font(.system(size: 18, design: .serif)).foregroundStyle(Theme.Ink.statusInk)
            Text(b.body).font(.system(size: 12.5)).foregroundStyle(Theme.Ink.body)
                .fixedSize(horizontal: false, vertical: true)
            if let draft = entry.action?.preparedContent ?? b.draft, !draft.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if let label = b.draftLabel {
                        Text(label).font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.Ink.label)
                    }
                    ScrollView {
                        Group {
                            // A research brief is Markdown (rendered as in the reader); a message
                            // draft is sent as written; a plan is the machine's step list.
                            if !b.isPlan && Self.isMarkdown(draft) { MarkdownView(markdown: draft) }
                            else {
                                Text(draft).font(.system(size: 12, design: b.isPlan ? .monospaced : .default))
                                    .foregroundStyle(Theme.Ink.body).textSelection(.enabled)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 220)
                }
                .padding(10)
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack(spacing: 10) {
                if let offer = b.offer, entry.phase == .offer {
                    Button(offer) { cards.run(entry.id); close() }
                        .buttonStyle(.borderedProminent)
                        .disabled(coordinator.run.isRunning)
                        .help(coordinator.run.isRunning ? "Sidekick is busy with another task" : "Sidekick does this now, in the conversation")
                } else if case .working = entry.phase {
                    Text("Working on it…").font(.system(size: 12)).foregroundStyle(Theme.Ink.label)
                }
                Spacer()
                Button("Edit in classic view") { MainNavigation.shared.show(.home); close() }
                    .buttonStyle(.borderless).font(.system(size: 12))
                // Closes the panel only: the card (and its circle) stays. The × on its chip in the
                // box removes it, on Home too.
                Button("Dismiss") { close() }
                    .buttonStyle(.borderless).font(.system(size: 12))
                    .help("Close this; the card stays")
            }
            .padding(.top, 2)
        }
        .padding(16)
        .frame(width: 380)
        .background(Theme.Ink.cardBG)
        .preferredColorScheme(.dark)
    }
}

/// The Overseer's greeting when you come back: said once per return, under it, with no model call.
enum OverseerGreeting {
    @MainActor private static var greeted: Date?

    static func text(_ b: SessionMemory.Briefing) -> String {
        var s = "Welcome back. You were away \(spokenDuration(b.away.away))"
        // Nothing changed is worth saying too: otherwise the greeting just stops at how long.
        s += b.count > 0 ? ", and \(b.count) \(b.count == 1 ? "thing" : "things") changed while you were gone."
            : ", and nothing changed while you were gone."
        if let note = b.notes.first {
            s += " You were last in \(((note as NSString).lastPathComponent as NSString).deletingPathExtension)."
        }
        return s
    }

    /// "3 hours", not "3 h": it's said aloud, and typed as said.
    static func spokenDuration(_ t: TimeInterval) -> String {
        func n(_ v: Int, _ unit: String) -> String { "\(v) \(unit)\(v == 1 ? "" : "s")" }
        let minutes = Int(t / 60)
        if minutes < 60 { return n(max(minutes, 1), "minute") }
        let hours = Int((t / 3600).rounded())
        if hours < 48 { return n(hours, "hour") }
        return n(Int((t / 86400).rounded()), "day")
    }

    @MainActor static func greetIfNew(_ b: SessionMemory.Briefing?) {
        // Never over a reply being spoken: it's said next time the window comes forward.
        guard let b, greeted != b.away.from, !OverseerVoice.shared.busy else { return }
        greeted = b.away.from
        OverseerVoice.shared.say(text(b), greeting: true)
    }
}
