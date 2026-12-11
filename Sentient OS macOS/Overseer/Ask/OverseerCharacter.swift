//
//  OverseerCharacter.swift
//  Sentient OS
//
//  Who the Overseer is: his character sheet, `Overseer.md` at the top of the knowledge base, a note
//  the user writes and edits (the app never does). Ask the Overseer's quick replies follow it for
//  tone and manner; the reply rules (short, spoken, no tools, hand off actions) stay in the prompt
//  and can't be changed by it. Without the note he uses `fallback`. Knowledge-base rebuilds keep
//  the user's copy (`preserve`), as they do writingstyle.md. Sidekick's full path gets it too
//  (`replyBlock`), for its reply to the user only.
//

import Foundation

nonisolated enum OverseerCharacter {
    static let fileName = "Overseer.md"
    /// A character sheet is a page or two; anything past this is cut.
    static let limit = 8_000

    /// When there's no Overseer.md: the short version of the default character.
    static let fallback = """
        You're the friend who's been paying attention: warm, calm, and straight with them. You care \
        about their work and their wellbeing equally, say what you actually think kindly and without \
        padding, nudge once and then trust them. Never corny, gushing, pushy or falsely reassuring; \
        no pep talks, no filler openers, no exclamation marks. Be specific: what you know about them \
        is how you show you care.
        """

    /// For Sidekick's full path: its reply to the user (not the work) is the Overseer speaking, in
    /// character. Content that needs structure (a schedule, steps) keeps it; the rest is said the
    /// way he'd say it, often spoken aloud.
    static func replyBlock(_ character: String) -> String {
        """
        ── YOUR VOICE ──
        Your reply to me is spoken by the Overseer, the voice at the centre of my Starchart, so write \
        it as him: the character below shapes how the reply sounds, never what you do, what you're \
        allowed to do, or the STATUS line. Say it the way he'd say it: plain, specific, short where \
        it can be. Use a list or a schedule only when the content truly needs one, never for a \
        simple answer, and don't end with an offer just to keep going.

        \(character.isEmpty ? fallback : character)
        """
    }

    /// The note's text, trimmed and capped; empty when there isn't one.
    static func load(from root: URL) -> String {
        let url = root.appendingPathComponent(fileName)
        let text = ((try? String(contentsOf: url, encoding: .utf8)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > limit ? String(text.prefix(limit)) + "\n[… truncated]" : text
    }

    /// The vault architect never owns this note: before every swap, the live copy replaces whatever
    /// staging has (an invented copy is dropped).
    static func preserve(in staging: URL, from live: URL) throws {
        let fm = FileManager.default
        let staged = staging.appendingPathComponent(fileName), current = live.appendingPathComponent(fileName)
        if fm.fileExists(atPath: staged.path) { try fm.removeItem(at: staged) }
        if fm.fileExists(atPath: current.path) { try fm.copyItem(at: current, to: staged) }
    }
}
