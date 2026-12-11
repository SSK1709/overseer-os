//
//  KnowledgeInsightsPanel.swift
//  Sentient OS macOS
//
//  The Insights drop-down under the Starchart's Quick Notes capsule: what Sentient noticed reading
//  the whole knowledge base (KnowledgeInsights). Missing links (Link writes `Related: [[…]]` as a
//  recorded change, with Undo), possible duplicates and facts that may be out of date (open the
//  notes, or Propose a merge / fix: InsightFixes writes one, and it waits in Review until applied),
//  emerging topics (light their notes in the sky). Every suggestion can be dismissed for good.
//  Refresh reads the knowledge base again behind the agents' lock.
//  Doc: Overseer/Insights/Documentation - Knowledge Insights.md
//

import SwiftUI

struct KnowledgeInsightsPanel: View {
    let onOpen: (URL) -> Void
    let onShow: ([URL]) -> Void
    let onClose: () -> Void

    @State private var insights: KnowledgeInsights.Insights?
    @State private var lastLink: KnowledgeEdits.Link?
    @State private var message: String?
    /// Insights with a fix waiting in Review.
    @State private var proposed: Set<String> = []
    private var root: URL { VaultGenerator.vaultRoot }
    private let amber = Color(red: 1, green: 0.74, blue: 0.32)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(Theme.stroke).frame(height: 1)
            if let insights, insights.count > 0 {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if !insights.links.isEmpty { section("Missing links", insights.links.count) { ForEach(insights.links, id: \.key, content: linkRow) } }
                        if !insights.stale.isEmpty { section("May be out of date", insights.stale.count) { ForEach(insights.stale, id: \.key, content: staleRow) } }
                        if !insights.duplicates.isEmpty { section("Possible duplicates", insights.duplicates.count) { ForEach(insights.duplicates, id: \.key, content: duplicateRow) } }
                        if !insights.topics.isEmpty { section("Emerging topics", insights.topics.count) { ForEach(insights.topics, id: \.key, content: topicRow) } }
                    }
                    .padding(16)
                }
            } else {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            footer
        }
        .frame(width: 360, height: 540)
        .background(Theme.Ink.cardBG.opacity(0.97), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.stroke, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: AgentScheduler.shared.revision) { await reload() }
        .onChange(of: OverseerStage.shared.vaultRevision) { _, _ in Task { await reload() } }
        .onExitCommand(perform: onClose)
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Insights").font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.Ink.statusInk)
                Text("What Sentient noticed reading all your notes.").font(.system(size: 11.5)).foregroundStyle(Theme.Ink.label)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.Ink.label)
                    .frame(width: 24, height: 24).background(Color.white.opacity(0.06), in: Circle())
            }
            .buttonStyle(.plain).help("Close (Esc)")
        }
        .padding(.horizontal, 16).padding(.top, 16).padding(.bottom, 12)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let message {
                HStack(spacing: 8) {
                    Text(message).font(.system(size: 11.5)).foregroundStyle(Theme.Ink.statusInk).lineLimit(2)
                    Spacer()
                    if lastLink != nil { Button("Undo", action: undoLink).buttonStyle(.borderless).font(.system(size: 11.5, weight: .medium)) }
                }
            }
            HStack {
                if AgentScheduler.shared.readingInsights {
                    ProgressView().controlSize(.mini)
                    Text("Reading your notes…").font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                } else if let insights {
                    Text("Read \(insights.notesRead) notes · \(insights.written.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                } else {
                    Text("Not read yet").font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                }
                Spacer()
                Button { AgentScheduler.shared.refreshInsights() } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .buttonStyle(.borderless).font(.system(size: 11.5))
                    .disabled(AgentScheduler.shared.readingInsights)
                    .help("Read your notes again now (waits for any agent or Sidekick task to finish)")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.white.opacity(0.03))
        .overlay(alignment: .top) { Rectangle().fill(Theme.stroke).frame(height: 1) }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles").font(.system(size: 22)).foregroundStyle(Theme.Ink.label)
            Text(insights == nil ? "Your notes haven't been read for insights yet." : "Nothing to point out right now.")
                .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.Ink.statusInk)
            Text(insights == nil ? "Sentient reads them when it's free, or now with Refresh."
                 : "New suggestions appear after your notes change.")
                .font(.system(size: 11.5)).foregroundStyle(Theme.Ink.label).multilineTextAlignment(.center)
        }
        .padding(24)
    }

    private func section<Rows: View>(_ title: String, _ count: Int, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MonoCaps("\(title) · \(count)", size: 8.5, tracking: 2, color: Theme.Ink.label)
            rows()
        }
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6, content: content)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func noteButton(_ path: String) -> some View {
        Button { onOpen(root.appendingPathComponent(path)) } label: {
            Text(title(path)).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.Ink.statusInk)
                .lineLimit(1).underline(false)
        }
        .buttonStyle(.plain).help("Open \(path)")
    }

    private func why(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5)).foregroundStyle(Theme.Ink.body).fixedSize(horizontal: false, vertical: true)
    }

    private func actions(dismiss key: String, @ViewBuilder _ more: () -> some View) -> some View {
        HStack(spacing: 12) {
            more()
            Spacer()
            Button("Dismiss") { dismiss(key) }.foregroundStyle(Theme.Ink.label)
                .help("Don't suggest this again")
        }
        .buttonStyle(.borderless).font(.system(size: 11.5))
    }

    private func linkRow(_ l: KnowledgeInsights.LinkIdea) -> some View {
        card {
            HStack(spacing: 6) {
                noteButton(l.from)
                Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(Theme.Ink.label)
                noteButton(l.to)
            }
            why(l.why)
            actions(dismiss: l.key) {
                Button { link(l) } label: { Label("Link", systemImage: "link") }
                    .help("Add “Related: [[\(title(l.to))]]” to \(title(l.from)) (recorded in its History)")
            }
        }
    }

    private func staleRow(_ s: KnowledgeInsights.Stale) -> some View {
        card {
            noteButton(s.note)
            Text("“\(s.fact)”").font(.system(size: 11.5).italic()).foregroundStyle(amber.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
            why(s.why)
            actions(dismiss: s.key) {
                Button { onOpen(root.appendingPathComponent(s.note)) } label: { Label("Open", systemImage: "doc.plaintext") }
                fixButton(InsightFixes.request(s), label: "Propose fix",
                          help: "Have the AI rewrite this note with the fact corrected or marked as past. Nothing changes until you apply it in Review.")
            }
            fixStatus(s.key)
        }
    }

    private func duplicateRow(_ d: KnowledgeInsights.Duplicate) -> some View {
        card {
            HStack(spacing: 6) {
                noteButton(d.a)
                Image(systemName: "equal").font(.system(size: 9)).foregroundStyle(Theme.Ink.label)
                noteButton(d.b)
            }
            why(d.why)
            actions(dismiss: d.key) {
                Button { onShow([d.a, d.b].map(root.appendingPathComponent)) } label: { Label("Show both", systemImage: "scope") }
                fixButton(InsightFixes.request(d), label: "Propose merge",
                          help: "Have the AI write one note from both; links to the other are repointed and it moves to the Trash. Nothing changes until you apply it in Review.")
            }
            fixStatus(d.key)
        }
    }

    /// Propose a fix; once one is waiting, open Review instead.
    @ViewBuilder
    private func fixButton(_ request: InsightFixes.Request, label: String, help: String) -> some View {
        if proposed.contains(request.key) {
            Button { onClose(); OverseerStage.shared.showReview() } label: { Label("Review fix", systemImage: "checklist") }
                .help("The proposed fix is waiting in Review")
        } else if AgentScheduler.shared.fixing.contains(request.key) {
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text("Writing…").foregroundStyle(Theme.Ink.label)
            }
            .help("Waits for any agent or Sidekick task to finish, then writes the fix")
        } else {
            Button { AgentScheduler.shared.proposeFix(request) } label: { Label(label, systemImage: "wand.and.stars") }
                .help(help)
        }
    }

    @ViewBuilder
    private func fixStatus(_ key: String) -> some View {
        if let failed = AgentScheduler.shared.fixFailed[key] {
            Text(failed).font(.system(size: 11)).foregroundStyle(amber.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func topicRow(_ t: KnowledgeInsights.Topic) -> some View {
        card {
            Text(t.name).font(.system(size: 13, weight: .semibold, design: .serif)).foregroundStyle(Theme.Ink.statusInk)
            why(t.summary)
            Text(t.notes.map(title).joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(Theme.Ink.label).lineLimit(2)
            actions(dismiss: t.key) {
                Button { onShow(t.notes.map(root.appendingPathComponent)) } label: { Label("Show in the sky", systemImage: "scope") }
            }
        }
    }

    // MARK: Doing

    private func title(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }

    private func reload() async {
        let root = self.root
        let (found, fixes) = await Task.detached(priority: .utility) {
            (KnowledgeInsights.current(root: root), InsightFixes.current(root: root))
        }.value
        insights = found
        proposed = Set(fixes.map(\.id))
    }

    private func dismiss(_ key: String) {
        KnowledgeInsights.dismiss(key)
        AgentScheduler.shared.insightsChanged()
    }

    private func link(_ l: KnowledgeInsights.LinkIdea) {
        let from = OverseerNotes.Note(url: root.appendingPathComponent(l.from), path: l.from)
        let to = OverseerNotes.Note(url: root.appendingPathComponent(l.to), path: l.to)
        do {
            let made = try KnowledgeEdits.link(from: from, to: to, root: root, chronicle: .shared, reason: .editor)
            lastLink = made.linked ? made : nil
            message = made.linked ? "Linked \(title(l.from)) to \(title(l.to))." : "\(title(l.from)) already links there."
            VaultActivity.shared.markChanged()
            OverseerStage.shared.vaultChanged()
            AgentScheduler.shared.insightsChanged()
        } catch {
            lastLink = nil
            message = "Couldn't link: \(error.localizedDescription)"
        }
    }

    private func undoLink() {
        guard let link = lastLink else { return }
        let undone = (try? KnowledgeEdits.undo(link, root: root, chronicle: .shared, reason: .editor)) ?? false
        lastLink = nil
        message = undone ? "Link removed." : "\(title(link.from.path)) changed since, so the link was left in place."
        if undone {
            VaultActivity.shared.markChanged()
            OverseerStage.shared.vaultChanged()
            AgentScheduler.shared.insightsChanged()
        }
    }
}

/// The capsule that opens the drop-down, with how many suggestions are waiting.
struct KnowledgeInsightsCapsule: View {
    let open: Bool
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                Text("Insights")
                if count > 0 {
                    Text("\(count)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.white.opacity(0.14), in: Capsule())
                }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .font(.system(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.Ink.cardBG.opacity(0.85), in: Capsule())
        }
        .buttonStyle(BubbleButtonStyle())
        .foregroundStyle(Theme.Ink.statusInk)
        .help(open ? "Hide Insights" : "Insights: what Sentient noticed in your notes")
    }
}
