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
    static let orbit: CGFloat = 48
    /// How near glass shapes come before they blend: less than the 10 pt gaps, so the nodes stay
    /// close to the circle but apart from it.
    static let blend: CGFloat = 3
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
    /// A node naming itself (its label bubbling up).
    static let label = Animation.spring(response: 0.3, dampingFraction: 0.78)
    /// A panel bubbling up out of the box, and sinking back.
    static let panel = Animation.spring(response: 0.4, dampingFraction: 0.76)
    /// How long the pointer may be away before the box closes again.
    static let hoverGrace: Duration = .milliseconds(450), pressGrace: Duration = .milliseconds(1500)
}

/// A small glass node with an icon. Its name and its badge are drawn by the box, above the glass
/// group (DockLabel, DockBadge), so neither merges with nor sinks under the glass.
struct DockNode: View {
    let icon: String
    let label: String
    var morph: (id: String, space: Namespace.ID)?
    let action: () -> Void
    var hoverChanged: (Bool) -> Void = { _ in }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 12, weight: .medium))
                .frame(width: Dock.node, height: Dock.node)
                .foregroundStyle(Theme.Ink.statusInk)
                .sidekickGlass(radius: Dock.node / 2, prominent: true, tint: .black.opacity(0.55), morph: morph)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover(perform: hoverChanged)
        .accessibilityLabel(label)
    }
}

/// A node's name, bubbling up above it on hover: its own small capsule, not glass, so it never
/// blends into a neighbour.
struct DockLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).lineLimit(1).fixedSize()
            .foregroundStyle(Theme.Ink.statusInk)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Color(white: 0.08).opacity(0.92), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.75))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            .allowsHitTesting(false)
    }
}

/// Something new on a node: a count in Sentient's accent, ringed so it reads on any glass.
struct DockBadge: View {
    let count: Int
    var body: some View {
        Text(count > 9 ? "9+" : "\(count)").font(.system(size: 10, weight: .bold)).monospacedDigit()
            .foregroundStyle(.black)
            .padding(.horizontal, 4)
            .frame(minWidth: 17, minHeight: 17)
            .background(SidekickStyle.accent, in: Capsule())
            .overlay(Capsule().strokeBorder(.black.opacity(0.55), lineWidth: 1.5))
            .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
            .allowsHitTesting(false)
            .accessibilityLabel("\(count) new")
    }
}

/// The proactive cards, one at a time, with a stepper when there are several.
struct OverseerCardsPanel: View {
    let cards: ForYouModel
    let coordinator: CommandCoordinator
    @State var current: String?
    let close: () -> Void
    /// The card on show has been seen (its badge clears).
    var seen: (String) -> Void = { _ in }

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
        .onChange(of: shown.indices.contains(index) ? shown[index].id : nil, initial: true) { _, id in
            if let id { seen(id) }
        }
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
