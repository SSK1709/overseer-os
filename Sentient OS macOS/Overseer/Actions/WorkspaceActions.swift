//
//  WorkspaceActions.swift
//  Sentient OS macOS
//
//  Overseer actions for Workspaces: list them, restore one, save what's open as one.
//  Doc: Overseer/Workspaces/Documentation - Workspaces.md
//

import Foundation

nonisolated enum WorkspaceActions {
    static let all: [OverseerAction] = [list, restore, save]

    static let list = OverseerAction(
        name: "overseer_workspaces", risk: .read,
        summary: "The user's saved workspaces: for each, its name, the project it belongs to (if any), its apps with their window counts and documents, its notes, when it was saved and last restored; and whether Sentient may place windows (Accessibility). Changes nothing.",
        properties: { [:] },
        required: [],
        perform: { data, _ in
            _ = try OverseerArguments(data, allowed: [])
            return try OverseerJSON.encode(await WorkspaceManager.sidekickJSON())
        })

    static let restore = OverseerAction(
        name: "overseer_restore_workspace", risk: .arrange,
        summary: "Restore a saved workspace by name: open its apps and documents that aren't open, put its windows back where they were (best-effort; needs Accessibility), open its notes in Knowledge and bring its front app forward. hide_others: also hide every other app (only if the user asked). Quits and closes nothing. Returns what was restored and what couldn't be.",
        properties: { [
            "name": ["type": "string", "description": "The workspace's name, as overseer_workspaces lists it."],
            "hide_others": ["type": "boolean", "description": "Hide apps that aren't in the workspace. Default false."],
        ] },
        required: ["name"],
        perform: { data, _ in
            let args = try OverseerArguments(data, allowed: ["name", "hide_others"])
            let name = try args.string("name", max: 200)
            let hide = try args.optionalBool("hide_others") ?? false
            let (id, names) = await MainActor.run {
                (Workspaces.named(name, in: WorkspaceManager.shared.workspaces)?.id, WorkspaceManager.shared.workspaces.map(\.name))
            }
            guard let id else {
                throw OverseerActionError.failed(names.isEmpty ? "the user has no saved workspaces" : "no workspace is named \"\(name)\"; saved: \(names.joined(separator: ", "))")
            }
            guard let report = await WorkspaceManager.shared.restore(id, hideOthers: hide) else {
                throw OverseerActionError.failed("a workspace is already being restored")
            }
            return try OverseerJSON.encode([
                "restored": report.name, "summary": report.summary,
                "windows": report.windows, "windows_placed": report.placed,
                "apps_opened": report.launched, "apps_not_placed": report.unplaced,
                "apps_not_installed": report.missingApps, "notes_opened": report.notes,
                "apps_hidden": report.hidden, "accessibility_allowed": report.accessibility,
            ])
        })

    static let save = OverseerAction(
        name: "overseer_save_workspace", risk: .arrange,
        summary: "Save what's open on the Mac now as a workspace: every app with a window, where its windows are, their documents, and the notes the user opened in Knowledge in the last 3 hours. project: tie it to a project in the Starchart. A workspace with this name is only replaced when replace is true. Changes no files of the user's.",
        properties: { [
            "name": ["type": "string", "description": "A short name, like \"Thesis\" or \"Research\"."],
            "project": ["type": "string", "description": "Optional: the name of a project in the Starchart (Overseer Projects)."],
            "replace": ["type": "boolean", "description": "Replace the workspace already saved under this name. Default false."],
        ] },
        required: ["name"],
        perform: { data, _ in
            let args = try OverseerArguments(data, allowed: ["name", "project", "replace"])
            let name = try args.string("name", max: Workspaces.maxName)
            let project = try args.optionalString("project", max: 200)
            let replace = try args.optionalBool("replace") ?? false
            let (existing, projects) = await MainActor.run {
                (Workspaces.named(name, in: WorkspaceManager.shared.workspaces), WorkspaceManager.projects())
            }
            if let project, !projects.contains(where: { $0.lowercased() == project.lowercased() }) {
                throw OverseerActionError.failed("no project is named \"\(project)\"" + (projects.isEmpty ? "" : "; projects: \(projects.joined(separator: ", "))"))
            }
            if existing != nil, !replace {
                throw OverseerActionError.failed("a workspace named \"\(name)\" exists; ask the user, then pass replace true to replace it")
            }
            let linked = project.flatMap { p in projects.first { $0.lowercased() == p.lowercased() } }
            let saved: Workspaces.Workspace?
            if let existing {
                if let linked { await WorkspaceManager.shared.setProject(existing.id, linked) }
                saved = await WorkspaceManager.shared.saveCurrent(name: name, replacing: existing.id)
            } else {
                saved = await WorkspaceManager.shared.saveCurrent(name: name, project: linked)
            }
            guard let workspace = saved else { throw OverseerActionError.failed("a workspace is already being saved") }
            var result = Workspaces.json([workspace], accessibility: true)["workspaces"] as? [[String: Any]] ?? []
            if result.isEmpty { result = [[:]] }
            result[0]["replaced"] = existing != nil
            if workspace.apps.isEmpty { result[0]["note"] = "No app windows were recorded; Accessibility may not be allowed." }
            return try OverseerJSON.encode(result[0])
        })
}
