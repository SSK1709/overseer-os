//
//  AIReviewView.swift
//  Sentient OS macOS
//
//  The review layer for AI changes: every note the nightly update created, rewrote or deleted that
//  the user has not yet looked at, with what changed and two choices. Keep accepts it; Revert puts
//  back the text from just before that update (or brings back a deleted note, or moves a new one
//  to the Trash), refused if the note changed since. Both are recorded in the Chronicle, so a
//  revert can itself be undone from the note's History.
//  Above them, fixes proposed from Knowledge insights (InsightFixes): nothing is written until
//  Apply, which records every change as one ("Fix from Insights" in History); Dismiss drops it.
//  Data: Chronicle/Chronicle.swift (pendingReviews, accept, revert), Overseer/Insights/InsightFixes.swift
//  Doc: Chronicle/Documentation - Chronicle (Knowledge History).md
//

import SwiftUI

struct AIReviewView: View {
    let root: URL
    /// Called after anything was kept (false) or reverted (true: files changed), so the window can
    /// refresh its notes and count.
    let onChange: (_ filesChanged: Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var items: [Chronicle.ReviewItem] = []
    @State private var proposals: [InsightFixes.Proposal] = []
    @State private var fixSections: [FixSection] = []
    private let violet = Color(red: 0.70, green: 0.58, blue: 1.0)
    @State private var loaded = false
    @State private var selected: String?
    @State private var lines: [LineDiff.Line] = []
    @State private var confirmingRevert = false
    @State private var working = false
    @State private var message: String?

    private var selectedItem: Chronicle.ReviewItem? { items.first { $0.id == selected } }
    private var selectedProposal: InsightFixes.Proposal? { proposals.first { Self.fixID($0) == selected } }
    private static func fixID(_ p: InsightFixes.Proposal) -> String { "fix\u{1F}" + p.id }

    struct FixSection: Identifiable {
        let path: String
        let kind: InsightFixes.Change.Kind
        let lines: [LineDiff.Line]
        var id: String { path }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Theme.stroke).frame(height: 1)
            if !loaded {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty && proposals.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    list.frame(width: 290)
                    Rectangle().fill(Theme.stroke).frame(width: 1)
                    detail
                }
            }
        }
        .frame(width: 980, height: 660)
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .task { await load() }
        .confirmationDialog(revertQuestion, isPresented: $confirmingRevert) {
            Button(revertButton, role: selectedItem?.kind == .created ? .destructive : nil) { Task { await revert() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(selectedItem?.kind == .created
                 ? "The note moves to the Trash. You can put it back from there."
                 : "The AI's version is kept in this note's History, so you can switch back at any time.")
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "checklist").foregroundStyle(Theme.knowledgeAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Review AI changes").font(.system(size: 19, weight: .semibold, design: .serif)).foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12)).foregroundStyle(Theme.secondary)
            }
            Spacer()
            if let message { Text(message).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2) }
            if items.count > 1 {
                Button("Keep All") { Task { await acceptAll() } }.disabled(working)
                    .help("Accept every change listed here")
            }
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !proposals.isEmpty { parts.append(proposals.count == 1 ? "1 proposed fix" : "\(proposals.count) proposed fixes") }
        if !items.isEmpty { parts.append(items.count == 1 ? "1 note changed by the nightly update" : "\(items.count) notes changed by the nightly update") }
        return parts.isEmpty ? "Nothing waiting" : parts.joined(separator: " · ")
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(proposals) { proposal in
                    Button { select(proposal) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(proposal.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                proposedBadge
                            }
                            Text(fixLine(proposal)).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(selected == Self.fixID(proposal) ? Theme.knowledgeAccent.opacity(0.14) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                }
                ForEach(items) { item in
                    Button { select(item) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(title(of: item)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                badge(item.kind)
                            }
                            Text(folder(of: item) + item.at.formatted(date: .abbreviated, time: .shortened))
                                .font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(selected == item.id ? Theme.knowledgeAccent.opacity(0.14) : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                }
            }
            .padding(10)
        }
        .background(Theme.panel)
    }

    @ViewBuilder
    private var detail: some View {
        if let proposal = selectedProposal {
            proposalDetail(proposal)
        } else if let item = selectedItem {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.path).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(summary(item)).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                    Spacer()
                    Button { confirmingRevert = true } label: {
                        Label(item.kind == .deleted ? "Bring Back" : "Revert", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(working)
                    .help(revertHelp(item))
                    Button { Task { await accept(item) } } label: { Label("Keep", systemImage: "checkmark") }
                        .disabled(working)
                        .keyboardShortcut(.defaultAction)
                        .help("Accept this change; it leaves the list")
                }
                .padding(.horizontal, 20).padding(.vertical, 14)
                Rectangle().fill(Theme.stroke).frame(height: 1)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                    }
                    .padding(.vertical, 10)
                    .textSelection(.enabled)
                }
            }
        } else {
            Color.clear
        }
    }

    private func proposalDetail(_ proposal: InsightFixes.Proposal) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(proposal.title).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(proposal.summary).font(.system(size: 12)).foregroundStyle(Theme.Ink.bright)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Why: " + proposal.why).font(.system(size: 12)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button { Task { await dismissFix(proposal) } } label: { Label("Dismiss", systemImage: "xmark") }
                    .disabled(working)
                    .help("Throw this fix away; your notes stay as they are")
                Button { Task { await apply(proposal) } } label: { Label("Apply", systemImage: "checkmark") }
                    .disabled(working)
                    .keyboardShortcut(.defaultAction)
                    .help("Write these changes. They're recorded, so the note's History can undo them.")
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Rectangle().fill(Theme.stroke).frame(height: 1)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(fixSections) { section in
                        Text(sectionTitle(section)).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 4)
                        ForEach(Array(section.lines.enumerated()), id: \.offset) { _, line in row(line) }
                    }
                }
                .padding(.bottom, 10)
                .textSelection(.enabled)
            }
        }
    }

    private var proposedBadge: some View {
        Text("Proposed fix").font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(violet.opacity(0.18)))
            .foregroundStyle(violet)
    }

    private func fixLine(_ p: InsightFixes.Proposal) -> String {
        let others = p.changes.filter { $0.kind == .relink }.count
        let more = others == 0 ? "" : " · links in \(others) other note\(others == 1 ? "" : "s")"
        return "From Insights · " + p.created.formatted(date: .abbreviated, time: .shortened) + more
    }

    private func sectionTitle(_ s: FixSection) -> String {
        let counts = LineDiff.counts(s.lines)
        return switch s.kind {
        case .rewrite: "\(s.path) · \(counts.added) added, \(counts.removed) removed"
        case .relink: "\(s.path) · its links point to the merged note"
        case .trash: "\(s.path) · moves to the Trash (the Derelict can bring it back)"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "checkmark.circle").font(.system(size: 28)).foregroundStyle(Theme.knowledgeAccent)
            Text("All caught up").font(.system(size: 16, weight: .semibold))
            Text("When the nightly update changes your notes, the changes wait here for you to keep or revert. Fixes you ask Insights to propose wait here too.")
                .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func badge(_ kind: Chronicle.ReviewItem.Kind) -> some View {
        let (text, color): (String, Color) = switch kind {
        case .created: ("New", Theme.Ink.green)
        case .edited: ("Updated", Theme.knowledgeAccent)
        case .deleted: ("Deleted", Theme.Ink.red)
        }
        return Text(text).font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }

    private func row(_ line: LineDiff.Line) -> some View {
        let (mark, text, ink, fill): (String, String, Color, Color) = switch line {
        case .same(let s): (" ", s, Theme.Ink.bright, .clear)
        case .added(let s): ("+", s, Theme.Ink.green, Theme.Ink.green.opacity(0.10))
        case .removed(let s): ("−", s, Theme.Ink.red, Theme.Ink.red.opacity(0.10))
        case .skipped(let n): ("", n == 1 ? "1 unchanged line" : "\(n) unchanged lines", Theme.faint, .clear)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(mark).frame(width: 12, alignment: .center).foregroundStyle(ink)
            Text(text.isEmpty ? " " : text)
                .foregroundStyle(ink)
                .italic({ if case .skipped = line { true } else { false } }())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12.5, design: .monospaced))
        .padding(.horizontal, 20).padding(.vertical, 1.5)
        .background(fill)
    }

    // MARK: Wording

    private func title(of item: Chronicle.ReviewItem) -> String {
        ((item.path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private func folder(of item: Chronicle.ReviewItem) -> String {
        let folder = (item.path as NSString).deletingLastPathComponent
        return folder.isEmpty ? "" : folder + " · "
    }

    private func summary(_ item: Chronicle.ReviewItem) -> String {
        let when = item.at.formatted(date: .complete, time: .shortened)
        let counts = LineDiff.counts(lines)
        let what = switch item.kind {
        case .created: "Created by the AI"
        case .deleted: "Deleted by the AI"
        case .edited: "\(counts.added) added, \(counts.removed) removed"
        }
        let earlier = item.earlierUpdates == 0 ? "" :
            " · \(item.earlierUpdates) earlier update\(item.earlierUpdates == 1 ? "" : "s") to this note also unreviewed (see History)"
        return "\(when) · \(what)\(earlier)"
    }

    private func revertHelp(_ item: Chronicle.ReviewItem) -> String {
        switch item.kind {
        case .created: "Move this new note to the Trash"
        case .deleted: "Bring this note back as it was before the update"
        case .edited: "Put back the text from just before this update"
        }
    }

    private var revertQuestion: String {
        switch selectedItem?.kind {
        case .created: "Move this new note to the Trash?"
        case .deleted: "Bring this note back?"
        default: "Revert this note to before the update?"
        }
    }

    private var revertButton: String {
        switch selectedItem?.kind {
        case .created: "Move to Trash"
        case .deleted: "Bring Back"
        default: "Revert"
        }
    }

    // MARK: Actions

    private func load() async {
        let root = root
        let (found, fixes) = await Task.detached(priority: .userInitiated) {
            (Chronicle.shared.pendingReviews(), InsightFixes.current(root: root))
        }.value
        items = found
        proposals = fixes
        loaded = true
        if let next = fixes.first(where: { Self.fixID($0) == selected }) { select(next) }
        else if let next = found.first(where: { $0.id == selected }) { select(next) }
        else if let first = fixes.first { select(first) }
        else if let first = found.first { select(first) }
        else { selected = nil }
    }

    private func select(_ proposal: InsightFixes.Proposal) {
        let id = Self.fixID(proposal)
        selected = id
        fixSections = []
        let root = root
        Task {
            let computed = await Task.detached(priority: .userInitiated) { () -> [FixSection] in
                proposal.changes.map { change in
                    let now = (try? String(contentsOf: root.appendingPathComponent(change.path), encoding: .utf8)) ?? ""
                    return FixSection(path: change.path, kind: change.kind, lines: LineDiff.lines(from: now, to: change.text ?? ""))
                }
            }.value
            if selected == id { fixSections = computed }
        }
    }

    private func apply(_ proposal: InsightFixes.Proposal) async {
        working = true
        let root = root
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<InsightFixes.Outcome, Error> in
            Result { try InsightFixes.apply(proposal, root: root, chronicle: .shared) }
        }.value
        working = false
        switch outcome {
        case .success(.applied):
            message = "Applied: \(proposal.title). Its History can undo it."
            advance(past: proposal)
            AgentScheduler.shared.insightsChanged()
            onChange(true)
        case .success(.changedSince):
            message = "A note changed since this fix was written, so nothing was applied. Propose it again from Insights."
            advance(past: proposal)
            AgentScheduler.shared.insightsChanged()
        case .failure(let error):
            message = "Couldn't apply: \(error.localizedDescription)"
        }
    }

    private func dismissFix(_ proposal: InsightFixes.Proposal) async {
        InsightFixes.remove(proposal.id)
        message = "Dismissed: \(proposal.title)"
        advance(past: proposal)
        AgentScheduler.shared.insightsChanged()
        onChange(false)
    }

    private func advance(past proposal: InsightFixes.Proposal) {
        guard let index = proposals.firstIndex(of: proposal) else { return }
        proposals.remove(at: index)
        if !proposals.isEmpty { select(proposals[min(index, proposals.count - 1)]) }
        else if let first = items.first { select(first) }
        else { selected = nil; fixSections = [] }
    }

    private func select(_ item: Chronicle.ReviewItem) {
        selected = item.id
        lines = []
        Task {
            let computed = await Task.detached(priority: .userInitiated) { () -> [LineDiff.Line] in
                let before = item.beforeHash.flatMap(Chronicle.shared.content(hash:)) ?? ""
                let after = item.afterHash.flatMap(Chronicle.shared.content(hash:)) ?? ""
                return LineDiff.lines(from: before, to: after)
            }.value
            if selected == item.id { lines = computed }
        }
    }

    private func accept(_ item: Chronicle.ReviewItem) async {
        working = true
        await Task.detached(priority: .userInitiated) { Chronicle.shared.accept(item) }.value
        working = false
        message = "Kept “\(title(of: item))”"
        advance(past: item)
        onChange(false)
    }

    private func acceptAll() async {
        working = true
        let all = items
        await Task.detached(priority: .userInitiated) { all.forEach { Chronicle.shared.accept($0) } }.value
        working = false
        message = "Kept \(all.count) changes"
        onChange(false)
        await load()
    }

    private func revert() async {
        guard let item = selectedItem else { return }
        working = true
        let root = root
        let outcome = await Task.detached(priority: .userInitiated) { () -> Result<Chronicle.RevertOutcome, Error> in
            Result { try Chronicle.shared.revert(item, root: root) }
        }.value
        working = false
        switch outcome {
        case .success(.reverted):
            message = item.kind == .created ? "Moved “\(title(of: item))” to the Trash" : "Reverted “\(title(of: item))”"
            advance(past: item)
            onChange(true)
        case .success(.changedSince):
            message = "“\(title(of: item))” changed after the update, so it wasn't reverted. Use its History instead."
        case .success(.unavailable):
            message = "The earlier text is no longer stored, so this can't be reverted."
        case .failure(let error):
            message = "Couldn't revert: \(error.localizedDescription)"
        }
    }

    /// Drop a decided item and move to the next one in the list.
    private func advance(past item: Chronicle.ReviewItem) {
        guard let index = items.firstIndex(of: item) else { return }
        items.remove(at: index)
        if !items.isEmpty { select(items[min(index, items.count - 1)]) }
        else if let first = proposals.first { select(first) }
        else { selected = nil; lines = [] }
    }
}
