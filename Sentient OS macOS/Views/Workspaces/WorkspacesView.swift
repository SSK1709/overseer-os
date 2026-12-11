//
//  WorkspacesView.swift
//  Sentient OS macOS
//
//  Home's "Workspaces" capsule (in the top bar, after Welcome back) and its drop-down: your saved
//  workspaces with Restore, and for each Update to what's open now, Link to a project, Rename and
//  Delete; "Save what's open" names a new one; "Hide other apps when restoring" is remembered.
//  The latest restore's outcome shows under its row. Data: WorkspaceManager.
//  Doc: Overseer/Workspaces/Documentation - Workspaces.md
//

import SwiftUI
import ApplicationServices

struct WorkspacesCapsule: View {
    @State private var open = false
    private var manager: WorkspaceManager { .shared }

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 7) {
                Image(systemName: manager.busy != nil ? "arrow.triangle.2.circlepath" : "square.stack.3d.up")
                Text("Workspaces")
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .sidekickGlass(radius: 15, prominent: false)
        }
        .buttonStyle(SidekickPressStyle())
        .help("Save the apps, windows and notes you have open, and bring them back later")
        .accessibilityIdentifier("sidekick.workspaces")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            WorkspacesPanel { open = false }
        }
    }
}

struct WorkspacesPanel: View {
    let close: () -> Void
    @AppStorage(WorkspaceManager.hideOthersKey) private var hideOthers = false
    @State private var newName = ""
    @State private var projects: [String] = []
    private var manager: WorkspaceManager { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Workspaces").font(.system(size: 22, weight: .bold)).foregroundStyle(Theme.Ink.statusInk)
                Text("Apps, windows, documents and notes that go together.")
                    .font(.system(size: 12)).foregroundStyle(Theme.Ink.label)
            }
            .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 12)
            divider
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if manager.workspaces.isEmpty {
                        Text("None yet. Arrange your apps and windows for something you do often, open the notes that go with it in Knowledge, then save it below.")
                            .font(.system(size: 12)).foregroundStyle(Theme.Ink.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(manager.workspaces) { workspace in row(workspace) }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 420)
            divider
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    TextField("Name, like Thesis or Research", text: $newName)
                        .textFieldStyle(.roundedBorder).font(.system(size: 12))
                        .onSubmit(saveNew)
                    Button(manager.saving ? "Saving…" : "Save what's open", action: saveNew)
                        .disabled(Workspaces.tidy(newName) == nil || manager.saving)
                        .font(.system(size: 12))
                        .help("Every app with a window, where the windows are and what they show, and the notes you opened in Knowledge in the last 3 hours")
                }
                HStack(spacing: 10) {
                    Toggle("Hide other apps when restoring", isOn: $hideOthers)
                        .toggleStyle(.checkbox).font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                    Spacer()
                    // Like the cards panel's: closes the panel, nothing else.
                    Button("Dismiss", action: close)
                        .buttonStyle(.borderless).font(.system(size: 12))
                        .help("Close Workspaces")
                }
                if !AXIsProcessTrusted() {
                    Text("Allow Accessibility for Sentient (System Settings → Privacy & Security) so windows can be saved and put back.")
                        .font(.system(size: 11)).foregroundStyle(Theme.Ink.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(width: 400)
        .background(Theme.Ink.cardBG)
        .preferredColorScheme(.dark)
        .task { projects = WorkspaceManager.projects() }
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }

    @ViewBuilder private func row(_ w: Workspaces.Workspace) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: -4) {
                    ForEach(w.apps.prefix(4), id: \.bundleID) { app in icon(app.bundleID).frame(width: 18, height: 18) }
                    if w.apps.isEmpty { Image(systemName: "doc.text").font(.system(size: 12)).foregroundStyle(Theme.Ink.body) }
                }
                .frame(minWidth: 18, alignment: .leading)
                VStack(alignment: .leading, spacing: 2) {
                    Text(w.name).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.Ink.statusInk).lineLimit(1)
                    Text(([w.detail] + [w.project.map { "Project: \($0)" }].compactMap { $0 }).joined(separator: " · "))
                        .font(.system(size: 11)).foregroundStyle(Theme.Ink.body).lineLimit(1)
                }
                Spacer(minLength: 8)
                if manager.busy == w.id {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Restore") { Task { await manager.restore(w.id) } }
                        .buttonStyle(.borderless).font(.system(size: 12))
                        .disabled(manager.busy != nil)
                        .help(w.apps.map(\.name).joined(separator: ", "))
                }
                Menu {
                    Button("Update to What's Open Now") { Task { await manager.saveCurrent(name: w.name, replacing: w.id) } }
                    Menu("Project") {
                        Button(w.project == nil ? "✓ None" : "None") { manager.setProject(w.id, nil) }
                        if !projects.isEmpty { Divider() }
                        ForEach(projects, id: \.self) { p in
                            Button(w.project == p ? "✓ \(p)" : p) { manager.setProject(w.id, p) }
                        }
                    }
                    Button("Rename…") { rename(w) }
                    Divider()
                    Button("Delete…", role: .destructive) { delete(w) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.system(size: 13)).foregroundStyle(Theme.Ink.label)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Update, link to a project, rename or delete")
            }
            if let last = manager.lastReport, last.id == w.id {
                Text(last.report.summary).font(.system(size: 11)).foregroundStyle(Theme.Ink.label)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder private func icon(_ bundleID: String) -> some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "app").font(.system(size: 12)).foregroundStyle(Theme.Ink.body)
        }
    }

    private func saveNew() {
        guard let name = Workspaces.tidy(newName), !manager.saving else { return }
        newName = ""
        Task { await manager.saveCurrent(name: name) }
    }

    private func rename(_ w: Workspaces.Workspace) {
        let alert = NSAlert()
        alert.messageText = "Rename “\(w.name)”"
        let field = NSTextField(string: w.name)
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        manager.rename(w.id, to: field.stringValue)
    }

    private func delete(_ w: Workspaces.Workspace) {
        let alert = NSAlert()
        alert.messageText = "Delete the workspace “\(w.name)”?"
        alert.informativeText = "Only Sentient's record of it goes. Your apps, documents and notes aren't touched."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        manager.delete(w.id)
    }
}
