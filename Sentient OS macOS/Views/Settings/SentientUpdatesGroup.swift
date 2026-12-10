//
//  SentientUpdatesGroup.swift
//  Sentient OS macOS
//
//  Settings → System → Sentient OS updates (Overseer): where bringing in new Sentient OS releases
//  stands, the automatic switch, Check now / Install now / Try again / Open in Claude Code, and
//  rolling back to the build installed before this one.
//  Data: SentientUpdater. Doc: Overseer/Updates/Documentation - Sentient Updates.md
//

import SwiftUI

struct SentientUpdatesGroup: View {
    private var updater: SentientUpdater { .shared }
    @State private var confirmRollback = false

    var body: some View {
        @Bindable var updater = updater
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: title, subtitle: SentientUpdates.headline(updater.status)) {
                HStack(spacing: 8) {
                    if updater.isWorking { ProgressView().controlSize(.small) }
                    switch updater.status?.state {
                    case .ready?, .postponed?:
                        SettingsPillButton(title: "Install now") { updater.installNow() }.disabled(updater.isWorking)
                    case .problem?:
                        SettingsPillButton(title: "Open in Claude Code") { updater.openInClaudeCode() }
                        SettingsPillButton(title: "Try again") { updater.tryAgain() }.disabled(updater.isWorking)
                    default:
                        SettingsPillButton(title: "Check now") { updater.checkNow() }.disabled(updater.isWorking)
                    }
                }
                .disabled(!updater.isAvailable)
            }
            if let checked = updater.status?.checked {
                Text("Last checked \(Date(timeIntervalSince1970: checked).formatted(date: .abbreviated, time: .shortened))")
                    .font(.system(size: 12)).foregroundStyle(SettingsStyle.secondary)
                    .padding(.horizontal, 20).padding(.bottom, 12)
            }
            if updater.status?.report != nil || updater.status?.log != nil {
                HStack(spacing: 14) {
                    if updater.status?.state == .problem, updater.status?.report != nil {
                        Button("Show the report") { updater.showReport() }
                    }
                    if updater.status?.log != nil { Button("Show the log") { updater.showLog() } }
                }
                .buttonStyle(.link).font(.system(size: 12))
                .padding(.horizontal, 20).padding(.bottom, 14)
            }
            if let previous = updater.previous {
                SettingsHairline(opacity: 0.10)
                SettingsRow(title: "Previous build", subtitle: SentientUpdates.describe(previous)) {
                    SettingsPillButton(title: "Roll back") { confirmRollback = true }
                        .disabled(updater.isWorking || !updater.isAvailable)
                }
                .alert("Roll back to the previous build?", isPresented: $confirmRollback) {
                    Button("Roll Back") { updater.rollBack() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Overseer quits and reopens as \(SentientUpdates.describe(previous)). The build you have now becomes the previous one, so you can switch back. Your notes and settings aren't touched. Your next build or update replaces it.")
                }
            }
            SettingsHairline(opacity: 0.10)
            SettingToggleLine(title: "Update automatically",
                              sub: "Once a day, merge a new Sentient OS into Overseer, build it and run the tests. It installs when you've left the Mac for 10 minutes, and any problem opens Claude Code to fix it.",
                              isOn: $updater.auto)
            if !updater.isAvailable {
                SettingsProse("Overseer's source isn't at \(updater.repo.path), so updates can't run.")
                    .padding(.horizontal, 20).padding(.bottom, 16)
            }
        }
    }

    private var title: String {
        switch updater.status?.state {
        case .ready?: "Update ready"
        case .problem?: "Update needs a fix"
        case .checking?, .merging?, .building?, .testing?, .installing?: updater.isWorking ? "Updating…" : "Sentient OS"
        default: "Sentient OS"
        }
    }
}
