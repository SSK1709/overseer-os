//
//  SessionActions.swift
//  Sentient OS macOS
//
//  Overseer actions about your time at the Mac (SessionMemory): where you left off and what
//  happened while you were away.
//  Doc: Overseer/Sessions/Documentation - Session Memory.md
//

import Foundation

nonisolated enum SessionActions {
    static let all: [OverseerAction] = [sinceYouLeft]

    static let sinceYouLeft = OverseerAction(
        name: "overseer_since_you_left", risk: .read,
        summary: "Where the user left off and what happened while they were away, from Sentient's local session memory: when they last came back after 30+ minutes away and for how long, the notes they had open in Knowledge before leaving, the apps, windows and documents they used (only if they turned on Remember apps and documents in Settings), and since then: notes changed and by whom, AI changes awaiting review, agent runs, agents waiting for approval and new insights. Use it for \"where was I\", \"what did I miss\", \"what was I working on before lunch\". Changes nothing.",
        properties: { [:] },
        required: [],
        perform: { data, _ in
            _ = try OverseerArguments(data, allowed: [])
            return try OverseerJSON.encode(await SessionRecorder.sidekickJSON())
        })
}
