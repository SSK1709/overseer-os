//
//  OverseerDock.swift
//  Sentient OS macOS
//
//  The pieces around the Starchart's box when it rests as a circle: three small nodes (Workspaces,
//  Welcome back, Sentient's proactive cards) set on an arc around it. Hovering a node only names it
//  (it grows into a capsule with its label); pressing one opens the box with that node's panel
//  bubbling up above it. Open, the box takes Welcome back and the cards in as its widget row and
//  Workspaces settles just outside its bottom-left corner. Positions and timings live in `Dock`;
//  OverseerChatBox owns the state.
//  Doc: Overseer/Ask/Documentation - Ask the Overseer.md
//

import SwiftUI

/// A panel that bubbles out of the box.
enum OverseerPanel: Hashable {
    case welcome
    /// A proactive card (nil: the first one).
    case cards(String?)
    case workspaces
}

enum Dock {
    /// The box at rest: a circle this wide.
    static let circle: CGFloat = 46
    /// A node's diameter, and how far its centre sits from the circle's.
    static let node: CGFloat = 30
    static let orbit: CGFloat = 46
    /// Setting: open the box on a click instead of on hover.
    static let pressKey = "overseer.pressToExpand"

    /// The nodes on the arc above the circle (degrees, counter-clockwise from the right).
    static let workspacesAngle = 158.0, welcomeAngle = 90.0, cardsAngle = 22.0
    static func around(_ degrees: Double) -> CGSize {
        let r = degrees * .pi / 180
        return CGSize(width: orbit * cos(r), height: -orbit * sin(r))
    }
    /// Workspaces beside the open bar: just outside its bottom-left corner.
    static let workspacesBeside = CGSize(width: -24, height: -20)

    /// Opening: a quick spring that overshoots a touch, like a bubble filling out.
    static let open = Animation.spring(response: 0.44, dampingFraction: 0.72)
    /// Closing: firmer, no bounce, so it settles back into the circle cleanly.
    static let close = Animation.spring(response: 0.36, dampingFraction: 0.9)
    /// The bar's contents fade in once it has mostly opened, and out first when it closes.
    static let contentIn = Animation.easeOut(duration: 0.2).delay(0.1), contentOut = Animation.easeIn(duration: 0.1)
    /// A node naming itself.
    static let label = Animation.spring(response: 0.3, dampingFraction: 0.78)
    /// A panel bubbling up out of the box, and sinking back.
    static let panel = Animation.spring(response: 0.4, dampingFraction: 0.76)
    /// How long the pointer may be away before the box closes again.
    static let hoverGrace: Duration = .milliseconds(450), pressGrace: Duration = .milliseconds(1500)
}

/// A small glass node: an icon, which grows into a capsule with its name on hover.
struct DockNode: View {
    let icon: String
    let label: String
    var badge = 0
    /// Grows toward the left (a node left of the circle), so it doesn't cover the circle.
    var growsLeft = false
    var morph: (id: String, space: Namespace.ID)?
    let action: () -> Void
    var hoverChanged: (Bool) -> Void = { _ in }
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if growsLeft && hovering { name }
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
                    .frame(width: Dock.node - 2, height: Dock.node - 2)
                if !growsLeft && hovering { name }
            }
            .padding(.leading, hovering && growsLeft ? 11 : 1)
            .padding(.trailing, hovering && !growsLeft ? 11 : 1)
            .frame(height: Dock.node)
            .foregroundStyle(Theme.Ink.statusInk)
            .sidekickGlass(radius: Dock.node / 2, prominent: true, tint: .black.opacity(0.55), morph: morph)
            .overlay(alignment: growsLeft ? .topLeading : .topTrailing) {
                if badge > 0 {
                    Text("\(badge)").font(.system(size: 8.5, weight: .bold)).monospacedDigit()
                        .foregroundStyle(.black)
                        .frame(minWidth: 13, minHeight: 13)
                        .background(SidekickStyle.accent, in: Capsule())
                        .offset(x: growsLeft ? -3 : 3, y: -3)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(reduced ? .easeOut(duration: 0.12) : Dock.label) { hovering = inside }
            hoverChanged(inside)
        }
        .help(label)
        .accessibilityLabel(label)
    }

    private var name: some View {
        Text(label).font(.system(size: 11.5, weight: .medium)).lineLimit(1).fixedSize()
            .transition(.opacity.combined(with: .scale(scale: 0.7, anchor: growsLeft ? .trailing : .leading)))
    }
}

/// The proactive cards, one at a time, with a stepper when there are several.
struct OverseerCardsPanel: View {
    let cards: ForYouModel
    let coordinator: CommandCoordinator
    @State var current: String?
    let close: () -> Void

    var body: some View {
        let shown = OverseerWidgets.shown(cards)
        let index = shown.firstIndex { $0.id == current } ?? 0
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("For you").font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.Ink.label).textCase(.uppercase)
                Spacer()
                if shown.count > 1 {
                    step("chevron.left", to: index - 1, of: shown, label: "Previous card")
                    Text("\(index + 1) of \(shown.count)").font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(Theme.Ink.label)
                    step("chevron.right", to: index + 1, of: shown, label: "Next card")
                }
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plain).foregroundStyle(Theme.Ink.label)
                    .frame(width: 20, height: 20).contentShape(Circle())
                    .accessibilityLabel("Close")
            }
            .padding(.horizontal, 14).padding(.top, 10)
            if shown.indices.contains(index) {
                CardPanel(entry: shown[index], cards: cards, coordinator: coordinator, close: close)
                    .id(shown[index].id)
                    .transition(.opacity)
            }
        }
        .background(Theme.Ink.cardBG)
        .onChange(of: shown.isEmpty) { _, empty in if empty { close() } }
    }

    private func step(_ icon: String, to i: Int, of shown: [ForYouModel.Entry], label: String) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { current = shown[(i + shown.count) % shown.count].id }
        } label: {
            Image(systemName: icon).font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20).contentShape(Circle())
        }
        .buttonStyle(.plain).foregroundStyle(Theme.Ink.body)
        .accessibilityLabel(label)
    }
}
