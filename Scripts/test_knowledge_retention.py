#!/usr/bin/env python3
"""Regression checks for the retained Knowledge Starchart using the complete production model.

Loads a disposable real vault through production tree/graph/orbit/renderer code. Only logging,
the Chronicle (empty), sound, the live presence, test-root selection and the random seed are inert.
No application/window/provider launch or production preferences/files are accessed.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "Sentient OS macOS"

SUPPORT = r'''
import Foundation

enum VaultGenerator {
    static var vaultRoot: URL { URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("vault") }
}
enum WritingStyle { static let fileName = ".fixture-writing-style.md" }
extension URL { nonisolated static var sentientSupport: URL { URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("support") } }
func Log(_ text: String) { }
final class Chronicle: @unchecked Sendable {
    static let shared = Chronicle()
    enum Reason { case ai, editor, restore }
    struct Event { enum Kind { case created, edited, deleted }; let at: Date; let kind: Kind; let path: String; var reason: Reason? = nil }
    struct Version { let hash: String; let size: Int }
    func earliestSnapshot() -> Date? { nil }
    func events(since: Date) -> [Event] { [] }
    func versions(of path: String) -> [Version] { [] }
    func content(hash: String) -> String? { nil }
    func restore(path: String, content: String, root: URL, reason: Reason) throws {}
    static func relativePath(of url: URL, root: URL) -> String? { nil }
}
nonisolated(unsafe) var testPresence: OverseerPresence = .idle
extension OverseerPresence { static func current() -> OverseerPresence { testPresence } }
@MainActor final class StarchartSound {
    static let shared = StarchartSound()
    enum Cue { case zoomEnter, enter, exit, zoomIn, zoomOut, nextNode, select, mark, deselect, hover, obelisk }
    func play(_ c: Cue) {}; func startLoop() {}; func stopLoop() {}; func wake() {}; func sleepSoon() {}
}
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 { state = state &* 6364136223846793005 &+ 1442695040888963407; return state }
}
'''

FIXTURE = r'''
import Foundation
@main @MainActor enum KnowledgeRetentionTests {
    static var checks = 0
    static let viewport = CGSize(width: 1000, height: 720)
    static func check(_ value: @autoclosure () -> Bool, _ label: String) {
        guard value() else { fatalError("FAIL: " + label) }
        checks += 1
    }
    static func seed() throws -> KnowledgeVault {
        let root = VaultGenerator.vaultRoot
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Projects"), withIntermediateDirectories: true)
        try "# Overview\n\nA fixture with [[Alpha]] and [[Beta]].".write(to: root.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "# Alpha\n\nA project connected to [[Beta]].".write(to: root.appendingPathComponent("Projects/Alpha.md"), atomically: true, encoding: .utf8)
        try "# Beta\n\nA second project.".write(to: root.appendingPathComponent("Projects/Beta.md"), atomically: true, encoding: .utf8)
        return KnowledgeVault.load()!
    }
    static func main() async throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        OutsideAgentSource.homeOverride = directory.appendingPathComponent("home")   // never the Mac's real agents
        let vault = try seed()
        let model = NightSkyModel()
        await model.load(vault: vault)
        check(model.graph?.nodes.filter { $0.kind == .note }.count == 3 && model.graph?.edges.count == 3
              && model.graph?.nodes.filter { $0.kind == .wreck }.count == 1, "real fixture vault builds its notes and wikilinks, and the Derelict's wreck")
        // Entity model: other kinds join the sky by identity, with notes unchanged.
        let alpha = vault.allNotes.first { $0.name == "Alpha" }!.url
        let beta = vault.allNotes.first { $0.name == "Beta" }!.url
        let agentID = SkyEntityKind.agent.identity("Morning  Brief!")!
        let projectID = SkyEntityKind.project.identity("Launch")!
        check(agentID.absoluteString == "overseer-agent:morning-brief" && SkyEntityKind(identity: agentID) == .agent
              && SkyEntityKind(identity: projectID) == .project && SkyEntityKind(identity: alpha) == .note
              && SkyEntityKind.note.identity("x") == nil && SkyEntityKind.agent.identity("!!") == nil,
              "kinds are read from identity schemes; slugs are clean")
        check(model.graph!.nodes.allSatisfy { ($0.kind == .note && $0.openURL == $0.url) || ($0.kind == .wreck && $0.openURL == nil) },
              "a vault with no Agents folder is notes (each opening itself) and the wreck")
        let agentDoc = vault.root.appendingPathComponent("Agents/Morning Brief.md")
        let mixed = SkyGraph.build(from: vault, entities: [
            SkyEntity(id: agentID, title: "Morning Brief", preview: "Writes the day's brief.", system: "Projects",
                      links: [alpha, URL(string: "overseer-project:nowhere")!], document: agentDoc),
            SkyEntity(id: projectID, title: "Launch", preview: "Ship it.", system: "Launch", links: [agentID]),
            SkyEntity(id: agentID, title: "Duplicate", preview: "")])
        let ai = mixed.nodes.firstIndex { $0.url == agentID }!
        let pi = mixed.nodes.firstIndex { $0.url == projectID }!
        check(mixed.nodes.count == 5 && mixed.nodes[ai].kind == .agent && mixed.nodes[pi].kind == .project
              && mixed.nodes[ai].title == "Morning Brief", "entities join the notes once each, with their kind")
        check(mixed.domains.contains("Launch") && mixed.nodes[ai].domain == mixed.domains.firstIndex(of: "Projects")
              && mixed.nodes[pi].domain == mixed.domains.firstIndex(of: "Launch"),
              "an entity joins its named solar system, or founds one")
        check(mixed.edges.count == 5 && mixed.adjacency[ai].contains(mixed.nodes.firstIndex { $0.url == alpha }!)
              && mixed.adjacency[pi] == [ai], "entity links thread to notes and entities; dangling links are dropped")
        check(mixed.nodes[ai].openURL == agentDoc && mixed.nodes[pi].openURL == nil,
              "an entity opens its defining document, or nothing")
        let reportURL = vault.root.appendingPathComponent("Agents/Reports/Morning Brief.md")
        try FileManager.default.createDirectory(at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# Morning Brief\n\nToday: [[Alpha]].".write(to: reportURL, atomically: true, encoding: .utf8)
        let withReport = KnowledgeVault.load()!
        check(withReport.allNotes.contains { $0.url.standardizedFileURL == reportURL.standardizedFileURL }, "the report is a note in the vault")
        let reportSky = SkyGraph.build(from: withReport, entities: [
            SkyEntity(id: agentID, title: "Morning Brief", preview: "", system: "Agents", links: [reportURL.standardizedFileURL], document: agentDoc)])
        check(!reportSky.nodes.contains { $0.url.standardizedFileURL == reportURL.standardizedFileURL } && reportSky.nodes.count == 4
              && reportSky.adjacency[reportSky.nodes.firstIndex { $0.url == agentID }!].isEmpty,
              "an agent's report notes stay out of the sky: one body per agent")
        try FileManager.default.removeItem(at: vault.root.appendingPathComponent("Agents"))
        let replaced = SkyGraph.build(from: vault, entities: [
            SkyEntity(id: agentID, title: "Beta Agent", preview: "", system: "Projects", document: beta)])
        let ri = replaced.nodes.firstIndex { $0.url == agentID }!
        check(replaced.nodes.count == 3 && !replaced.nodes.contains { $0.url == beta } && replaced.nodes[ri].kind == .agent
              && replaced.nodes[ri].openURL == beta && replaced.adjacency[ri].contains(replaced.nodes.firstIndex { $0.url == alpha }!),
              "a note that defines an entity is shown as the entity, keeping its threads")
        struct FakeAgents: SkyEntitySource {
            let kind = SkyEntityKind.agent
            let id: URL
            func entities(in vault: KnowledgeVault) -> [SkyEntity] {
                [SkyEntity(id: id, title: "Kept", preview: ""),
                 SkyEntity(id: id, title: "Repeat", preview: ""),
                 SkyEntity(id: SkyEntityKind.agent.identity("untitled")!, title: "  ", preview: ""),
                 SkyEntity(id: SkyEntityKind.project.identity("stray")!, title: "Wrong kind", preview: "")]
            }
        }
        check(SkyEntitySources.entities(in: vault, sources: [FakeAgents(id: agentID)]).map(\.title) == ["Kept"],
              "sources keep only titled entities of their own kind, once")
        let entitySky = NightSkyModel.preview(graph: mixed, minimumZoom: 0.1)
        let projectsSystem = entitySky.system(of: ai)!
        check(!entitySky.isNote(ai) && !entitySky.isNote(pi) && entitySky.isNote(mixed.nodes.firstIndex { $0.url == alpha }!)
              && entitySky.openURL(ai) == agentDoc && entitySky.openURL(pi) == nil,
              "only notes can be linked; entities open their own file")
        check(mixed.nodes[entitySky.orbits!.systems[projectsSystem].star].kind == .note,
              "a solar system's star is a note while it has one; entities orbit it")
        let obeliskID = SkyEntityKind.obelisk.identity("agents")!
        let agentSky = SkyGraph.build(from: vault, entities: [
            SkyEntity(id: SkyEntityKind.agent.identity("Big")!, title: "Big", preview: "", system: "Agents", weight: 9000),
            SkyEntity(id: obeliskID, title: "The Obelisk", preview: "Your agents.", system: "Agents", weight: 10),
            SkyEntity(id: SkyEntityKind.agent.identity("Small")!, title: "Small", preview: "", system: "Agents")])
        let agentOrbits = NightSkyModel.preview(graph: agentSky, minimumZoom: 0.1)
        let agentSystem = agentOrbits.orbits!.systems.first { agentSky.nodes[$0.star].kind == .obelisk }
        check(SkyEntityKind(identity: obeliskID) == .obelisk && agentSystem != nil
              && agentSystem!.planets.map { agentSky.nodes[$0].kind } == [.agent, .agent],
              "the obelisk is the agents' centre, however rich an agent is; every agent orbits it")
        let orbitsNow = agentOrbits.orbits!
        let agentIndex = orbitsNow.systems.firstIndex { agentSky.nodes[$0.star].kind == .obelisk }!
        let otherIndex = orbitsNow.systems.indices.first { $0 != agentIndex && !orbitsNow.systems[$0].fixed }
        let obeliskAt = orbitsNow.systemCenter(agentIndex), otherAt = otherIndex.map(orbitsNow.systemCenter)
        orbitsNow.step(elapsed: 90, galaxyRate: 1, planetRate: 1)
        let detached = orbitsNow.systems[agentIndex]
        check(detached.fixed && orbitsNow.systems.filter(\.fixed).count == 1 && orbitsNow.systemCenter(agentIndex) == obeliskAt
              && otherIndex != nil && orbitsNow.systemCenter(otherIndex!) != otherAt
              && detached.band - detached.extent > orbitsNow.systems.filter { !$0.fixed }.map { $0.band + $0.extent }.max()!
              && orbitsNow.reachRadius > orbitsNow.outerRadius,
              "the obelisk's system is out of orbit: it holds its place beyond the disk while the others turn")
        let wreckID = SkyEntityKind.wreck.identity("derelict")!, lostID = SkyEntityKind.lost.identity("Projects/Old Draft.md")!
        check(SkyEntityKind(identity: wreckID) == .wreck && SkyEntityKind(identity: lostID) == .lost && lostID.absoluteString == "overseer-lost:projects-old-draft-md"
              && SkyEntityKind.wreck.isLandmark && !SkyEntityKind.lost.isLandmark, "the Derelict's kinds")
        let derelictSky = SkyGraph.build(from: vault, entities: [
            SkyEntity(id: obeliskID, title: "The Obelisk", preview: "", system: "Agents", weight: 10),
            SkyEntity(id: SkyEntityKind.agent.identity("Small")!, title: "Small", preview: "", system: "Agents"),
            SkyEntity(id: lostID, title: "Old Draft", preview: "Deleted.", system: "The Derelict", weight: 9000),
            SkyEntity(id: wreckID, title: "The Derelict", preview: "", system: "The Derelict", weight: 10)])
        let derelictOrbits = NightSkyModel.preview(graph: derelictSky, minimumZoom: 0.1).orbits!
        let wreckSystem = derelictOrbits.systems.firstIndex { derelictSky.nodes[$0.star].kind == .wreck }
        let obeliskSystem = derelictOrbits.systems.firstIndex { derelictSky.nodes[$0.star].kind == .obelisk }
        check(wreckSystem != nil && obeliskSystem != nil
              && derelictOrbits.systems[wreckSystem!].fixed && derelictOrbits.systems[wreckSystem!].angle == StarchartOrbits.derelictAngle
              && derelictOrbits.systems[wreckSystem!].planets.map { derelictSky.nodes[$0].kind } == [.lost]
              && derelictOrbits.systems[obeliskSystem!].angle == StarchartOrbits.detachedAngle,
              "the wreck is the Derelict's centre, however big a lost note; the Derelict is parked opposite the obelisk, out of orbit")
        let wreckAt = derelictOrbits.systemCenter(wreckSystem!)
        derelictOrbits.step(elapsed: 90, galaxyRate: 1, planetRate: 1)
        check(derelictOrbits.systemCenter(wreckSystem!) == wreckAt, "the Derelict holds still while the galaxy turns")
        check(!NightSkyModel.preview(graph: derelictSky, minimumZoom: 0.1).isNote(derelictSky.nodes.firstIndex { $0.url == lostID }!),
              "a lost note isn't a note: it can't be linked or opened")
        entitySky.beginLinkDrag(ai, at: .zero)
        check(entitySky.linkDrag == nil, "a link drag cannot start from an agent")

        model.orbits?.settle()
        model.tick(now: 100, size: viewport)
        let selected = model.graph!.nodes.firstIndex { !$0.isRoot }!
        let selectedURL = model.graph!.nodes[selected].url
        model.highlight(selectedURL)
        model.updateHover(model.toScreen(model.orbits!.pos[selected], size: viewport), size: viewport)
        model.tick(now: 200, size: viewport)
        check(model.hoverInfo != nil && model.highlightIndex != nil, "fixture establishes hover and reader highlight")
        check(!model.pulses.isEmpty, "fixture establishes an active connection pulse")
        model.camera.pan = CGPoint(x: 63, y: -42); model.camera.zoom = 1.7
        let camera = model.camera
        let moved = directory.appendingPathComponent("moved-vault")
        try FileManager.default.moveItem(at: vault.root, to: moved)
        check(KnowledgeVault.load() == nil, "production vault reader reports moved folder as absent")
        await model.load(vault: KnowledgeVault.load())
        check(model.graph == nil && model.orbits == nil && model.glow.isEmpty, "authoritative absent vault clears graph and simulation")
        check(model.hoverInfo == nil && model.hoverIndex == nil && model.focusIndex == nil && model.focusNeighbors.isEmpty && model.focusBlend == 0,
              "missing vault releases all hover and focus state")
        check(model.highlightIndex == nil && model.pulses.isEmpty, "missing vault clears highlight and transient pulses")
        check(model.nodeURL(selected) == nil && model.hitTest(.zero, size: viewport) == nil,
              "deleted notes cannot remain clickable")
        check(model.hoverCardRect(in: viewport) == nil, "deleted vault cannot leave a stale hover card")
        check(model.camera.pan == camera.pan && model.camera.zoom == camera.zoom,
              "clearing unavailable data does not discard retained camera preferences")

        // Pending reader highlights must not leak into a replacement sky.
        model.highlight(selectedURL)
        await model.load(vault: nil)
        try FileManager.default.moveItem(at: moved, to: vault.root)
        await model.load(vault: KnowledgeVault.load())
        check(model.highlightIndex == nil, "pending highlight from absent vault is discarded")
        await model.load(vault: nil)
        await model.load(vault: KnowledgeVault.load())
        model.orbits?.settle()
        model.updateHover(model.toScreen(model.orbits!.pos[selected], size: viewport), size: viewport)
        check(model.hoverInfo != nil, "restored sky accepts hover")

        // Fresh timing after nil must match a new model, not perform a hidden-time catch-up.
        await model.load(vault: nil)
        await model.load(vault: KnowledgeVault.load())
        let fresh = NightSkyModel()
        await fresh.load(vault: KnowledgeVault.load())
        model.tick(now: 500, size: viewport); fresh.tick(now: 500, size: viewport)
        check(model.orbits?.pos == fresh.orbits?.pos, "nil reset clears old frame clock")
        model.orbits?.settle(); model.tick(now: 501, size: viewport)
        check(model.pulses.isEmpty, "restored sky does not reuse expired pulse deadline")

        let retainedNodes = model.graph!.nodes.map(\.url)
        let cancelled = Task { await model.load(vault: nil) }
        cancelled.cancel(); await cancelled.value
        check(model.graph?.nodes.map(\.url) == retainedNodes, "cancelled nil load cannot erase current valid sky")
        let preview = NightSkyModel.preview(hovering: 1)
        let previewNodes = preview.graph!.nodes.map(\.url)
        await preview.load(vault: nil)
        check(preview.graph?.nodes.map(\.url) == previewNodes && preview.orbits != nil,
              "explicit preview factory preserves its mock galaxy without a vault")
        await preview.load(vault: KnowledgeVault.load())
        await preview.load(vault: nil)
        check(preview.graph == nil && preview.orbits == nil, "preview exemption ends after real vault data commits")

        let exampleGraph = SkyGraph.onboardingExample()
        check(exampleGraph.nodes.count >= 30 && exampleGraph.domains.count >= 4 && exampleGraph.edges.count > exampleGraph.nodes.count,
              "onboarding uses a connected multi-system sample rather than three placeholder points")
        check(exampleGraph.nodes.allSatisfy { $0.url.scheme == "sentient-example" && !$0.url.isFileURL },
              "sample note identities cannot name real vault files")
        let example = NightSkyModel.preview(graph: exampleGraph, minimumZoom: 0.1)
        example.animates = false
        let sampleIndex = exampleGraph.nodes.firstIndex { $0.title == "Northstar pilot" }!
        for size in [CGSize(width: 318, height: 188), CGSize(width: 518, height: 275), CGSize(width: 720, height: 320)] {
            example.fitToContent(in: size)
            example.tick(now: 0, size: size)
            let bounds = CGRect(origin: .zero, size: size)
            check(example.orbits!.pos.allSatisfy { bounds.contains(example.toScreen($0, size: size)) },
                  "every sample star fits its embedded viewport")
            let star = example.toScreen(example.orbits!.pos[sampleIndex], size: size)
            check(example.hitTest(star, size: size) == sampleIndex && example.nodeURL(sampleIndex) == exampleGraph.nodes[sampleIndex].url,
                  "production hit testing opens the same sample note represented by its star")
            example.updateHover(star, size: size)
            example.tick(now: 1, size: size)
            check(example.hoverInfo?.title == "Northstar pilot" && example.focusBlend == 1 && example.glow[sampleIndex] == 1,
                  "static Starchart retains immediate hover and connection highlighting")
            check(example.hoverCardRect(in: size).map(bounds.contains) == true,
                  "production hover card stays within the compact graph")
            let beforeZoom = example.toWorld(star, size: size)
            example.zoom(by: 1.15, at: star, size: size)
            check((example.toWorld(star, size: size) - beforeZoom).length < 0.001,
                  "embedded zoom keeps the star under the cursor")
            let beforePan = example.camera.pan
            example.panBy(dx: 8, dy: 6)
            check(example.camera.pan != beforePan, "static Starchart still pans")
            let positions = example.orbits!.pos
            example.tick(now: 10_000, size: size)
            check(example.orbits!.pos == positions && example.pulses.isEmpty,
                  "paused Starchart does not animate or catch up hidden time")
        }
        await example.load(vault: nil)
        check(example.graph?.nodes.map { $0.url } == exampleGraph.nodes.map { $0.url },
              "embedded real renderer retains only its in-memory sample when no vault is supplied")
        // Solar systems: zoom into the sample note's system, then back out to the same camera.
        let systemSize = CGSize(width: 720, height: 320)
        example.fitToContent(in: systemSize)
        example.tick(now: 1, size: systemSize)
        let galaxy = example.camera
        let system = example.system(of: sampleIndex)!
        check(example.members(of: system).contains(sampleIndex) && example.systemName(system) == "Projects",
              "every folder note belongs to its folder's solar system")
        let star = example.orbits!.systems[system].star
        check(example.members(of: system).allSatisfy { exampleGraph.nodes[$0].richness <= exampleGraph.nodes[star].richness },
              "a solar system's star is its richest note")
        example.enterSystem(system)
        example.tick(now: 2, size: systemSize)
        check(example.focusedSystem == system && example.camera.zoom > galaxy.zoom * 1.5 && example.systemBlend == 1,
              "clicking a solar system zooms into it")
        let center = example.toScreen(example.orbits!.systemCenter(system), size: systemSize)
        check(abs(center.x - systemSize.width / 2) < 0.5 && abs(center.y - systemSize.height / 2) < 0.5,
              "the open system is centred and followed")
        let outsider = exampleGraph.nodes.indices.first { example.system(of: $0) != nil && example.system(of: $0) != system }!
        check(example.hitTest(example.toScreen(example.orbits!.pos[outsider], size: systemSize), size: systemSize) != outsider,
              "inside a solar system, other systems' bodies do not answer clicks")
        example.leaveSystem()
        example.tick(now: 3, size: systemSize)
        check(example.focusedSystem == nil && example.camera.zoom == galaxy.zoom && example.camera.pan == galaxy.pan,
              "zooming out restores the galaxy camera")
        let settledPositions = example.orbits!.pos
        example.tick(now: 5_000, size: systemSize)
        check(example.orbits!.pos == settledPositions && example.pulses.isEmpty,
              "static Starchart holds still without ambient animation")

        // Presence: Sidekick's states drive light along the threads and moments at the hole.
        let live = NightSkyModel.preview()
        var clock = 1_000.0
        func run(_ presence: OverseerPresence, seconds: Double) {
            testPresence = presence
            for _ in 0..<Int(seconds * 60) { live.tick(now: clock, size: viewport); clock += 1.0 / 60 }
        }
        run(.idle, seconds: 0.2)
        run(.acting, seconds: 2)
        let liveRoot = live.graph!.rootIndex!
        check(live.pulses.filter { $0.kind == .neural }.count > 20, "working fills the threads with relaying light")
        run(.acting, seconds: 4)
        check(live.pulses.contains { $0.kind == .neural && $0.hops > 0 }, "neural shots pass on from body to body")
        var touchedHole = false
        for _ in 0..<240 { run(.acting, seconds: 1.0 / 60); if live.pulses.contains(where: { $0.from == liveRoot || $0.to == liveRoot }) { touchedHole = true } }
        check(touchedHole, "the black hole takes part in the relay")
        run(.updating, seconds: 3)
        let inflow = live.pulses.filter { $0.kind == .inflow }
        check(!inflow.isEmpty && live.pulses.allSatisfy { $0.kind != .neural || $0.start <= clock },
              "updating sends light toward the hole, and the relay stops starting")
        var reachedHole = false
        for _ in 0..<300 { run(.updating, seconds: 1.0 / 60); if live.pulses.contains(where: { $0.kind == .inflow && $0.to == liveRoot }) { reachedHole = true } }
        check(reachedHole, "inflow light arrives at the black hole")
        run(.waiting, seconds: 1.45)
        check(live.holeBeat > 0.2 && live.waveUniform.x > 0, "waiting makes the hole beat with a ring")
        run(.done, seconds: 0.5)
        check(live.waveUniform.x > 1 && live.waveColor.y > live.waveColor.x, "done sends green rings out from the centre")
        run(.idle, seconds: 3)
        run(.failed, seconds: 0.5)
        check(live.waveUniform.x > 1 && live.waveColor.x > live.waveColor.y, "failing sends red rings out")
        run(.idle, seconds: 3)
        check(live.waveUniform.x < 0 && live.holeBeat < 0.01, "the moments end at rest")
        testPresence = .idle

        // Start an older real graph refresh, then publish an authoritative absent snapshot.
        // The detached reader may finish before or after the second load; both orderings
        // must leave the newer nil snapshot authoritative, without fake provider callbacks.
        for number in 0..<30 {
            try String(repeating: "A fixture body linked to [[Alpha]].\n", count: 200)
                .write(to: vault.root.appendingPathComponent("Extra-\(number).md"), atomically: true, encoding: .utf8)
        }
        let olderVault = KnowledgeVault.load()!
        var olderStarted = false
        let obsolete = Task { olderStarted = true; await model.load(vault: olderVault) }
        while !olderStarted { await Task.yield() }
        try FileManager.default.moveItem(at: vault.root, to: moved)
        await model.load(vault: KnowledgeVault.load())
        check(model.graph == nil, "newer missing-vault snapshot clears during refresh")
        await obsolete.value
        check(model.graph == nil && model.orbits == nil && model.nodeURL(0) == nil,
              "older refresh cannot supersede newer missing-vault snapshot")
        // Deleting a note inside an open solar system keeps that system open and centred.
        do {
            let root = vault.root
            for (folder, names) in [("People", ["Mira", "Omar", "Lena"]), ("Ideas", ["Kite", "Loom"]), ("Travel", ["Rome", "Oslo", "Nara", "Lima"])] {
                try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
                for n in names { try "# \(n)\n\nAbout \(n).".write(to: root.appendingPathComponent("\(folder)/\(n).md"), atomically: true, encoding: .utf8) }
            }
            let sky = NightSkyModel()
            let size = CGSize(width: 1000, height: 700)
            await sky.load(vault: KnowledgeVault.load()!)
            var now = 10_000.0
            for _ in 0..<400 { sky.tick(now: now, size: size); now += 1.0 / 60 }
            let people = sky.orbits!.systems.indices.first { sky.systemName($0) == "People" }!
            sky.enterSystem(people)
            for _ in 0..<120 { sky.tick(now: now, size: size); now += 1.0 / 60 }
            for n in ["Ravi", "Sana", "Theo"] {
                try "# \(n)\n\nAbout \(n), who knows [[Mira]].".write(to: root.appendingPathComponent("People/\(n).md"), atomically: true, encoding: .utf8)
            }
            await sky.load(vault: KnowledgeVault.load()!)
            for _ in 0..<30 { sky.tick(now: now, size: size); now += 1.0 / 60 }
            func bodies() -> [URL: CGPoint] {
                Dictionary(uniqueKeysWithValues: sky.graph!.nodes.indices.filter { sky.focusedSystem.map(sky.members(of:))?.contains($0) == true }
                    .map { (sky.graph!.nodes[$0].url, sky.orbits!.pos[$0]) })
            }
            let star = sky.orbits!.systems[sky.focusedSystem!].star
            let starURL = sky.graph!.nodes[star].url
            let held = bodies()
            let victim = held.keys.first { $0 != starURL && $0.lastPathComponent != "Omar.md" }!
            try FileManager.default.removeItem(at: victim)
            await sky.load(vault: KnowledgeVault.load()!)
            let kept = bodies()
            check(kept.count == held.count - 1 && kept.allSatisfy { url, p in held[url].map { hypot($0.x - p.x, $0.y - p.y) < 0.01 } ?? false }
                  && sky.graph!.nodes[sky.orbits!.systems[sky.focusedSystem!].star].url == starURL,
                  "deleting a planet leaves every other body of its solar system exactly where it was")
            // Knowledge insights in the sky: ghost threads, out-of-date marks, the system's summary.
            let folks = sky.graph!.nodes.indices.filter { sky.graph!.nodes[$0].kind == .note && sky.graph!.nodes[$0].url.path.contains("/People/") }
            let pa = "People/" + sky.graph!.nodes[folks[0]].url.lastPathComponent, pb = "People/" + sky.graph!.nodes[folks[1]].url.lastPathComponent
            sky.setInsights(.init(fingerprint: "x", written: Date(), notesRead: 5,
                                  links: [.init(from: pa, to: pb, why: "Friends."), .init(from: pa, to: "People/Nobody.md", why: "Gone.")],
                                  stale: [.init(note: pb, fact: "Lives in Rome", why: "Moved.")],
                                  systems: [.init(system: "People", summary: "Your folks.")]), root: root)
            check(sky.ghostLinks.count == 1 && sky.ghostLinks[0] == (folks[0], folks[1]) && sky.staleFacts == [folks[1]: "Lives in Rome"]
                  && sky.systemSummary(sky.focusedSystem!) == "Your folks.", "insights become ghost threads, out-of-date marks and a summary")
            await sky.load(vault: KnowledgeVault.load()!)
            check(sky.ghostLinks.count == 1 && sky.staleFacts.count == 1, "insights are matched to the bodies again on every load")
            sky.setInsights(nil, root: root)
            check(sky.ghostLinks.isEmpty && sky.staleFacts.isEmpty && sky.systemSummary(sky.focusedSystem!) == nil, "no insights, no marks")
            try FileManager.default.removeItem(at: root.appendingPathComponent("People/Omar.md"))
            await sky.load(vault: KnowledgeVault.load()!)
            var drift: CGFloat = 0
            for _ in 0..<120 {
                sky.tick(now: now, size: size); now += 1.0 / 60
                if let f = sky.focusedSystem {
                    let c = sky.toScreen(sky.orbits!.systemCenter(f), size: size)
                    drift = max(drift, hypot(c.x - size.width / 2, c.y - size.height / 2))
                }
            }
            check(sky.focusedSystem.flatMap(sky.systemName) == "People" && drift < 1,
                  "deleting a note keeps its open solar system open and centred (drift \(drift))")
            // In the galaxy, a deletion that changes which folder is biggest moves no system.
            sky.leaveSystem()
            for _ in 0..<90 { sky.tick(now: now, size: size); now += 1.0 / 60 }
            func centers() -> [String: CGPoint] {
                Dictionary(uniqueKeysWithValues: sky.orbits!.systems.indices.map { (sky.systemName($0)!, sky.orbits!.systemCenter($0)) })
            }
            let placed = centers()
            func hues() -> [String: Int] { Dictionary(uniqueKeysWithValues: sky.graph!.domains.indices.map { (sky.graph!.domains[$0], sky.graph!.hue($0)) }) }
            let huesBefore = hues()
            for n in ["Rome", "Oslo", "Nara"] { try FileManager.default.removeItem(at: root.appendingPathComponent("Travel/\(n).md")) }
            await sky.load(vault: KnowledgeVault.load()!)
            let after = centers()
            check(placed.allSatisfy { name, c in after[name].map { hypot($0.x - c.x, $0.y - c.y) < 0.5 } ?? false },
                  "deleting notes never reshuffles the galaxy's solar systems")
            check(hues() == huesBefore && Set(huesBefore.values).count == huesBefore.count,
                  "a solar system keeps its colour when deletions change which folder is biggest")
            for folder in ["People", "Ideas", "Travel"] { try FileManager.default.removeItem(at: root.appendingPathComponent(folder)) }
        }
        // Quick Notes: kept like the Notes app, out of the sky.
        do {
            let root = vault.root
            var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
            let now = Date(timeIntervalSince1970: 1_796_000_000)          // a fixed moment
            let first = try QuickNotes.create("## Groceries\n\nEggs, oat milk\nBread", root: root, now: now.addingTimeInterval(-3600))
            let second = try QuickNotes.create("Call the dentist", root: root, now: now)
            check(first.url.deletingLastPathComponent().lastPathComponent == QuickNotes.folder && first.url != second.url
                  && FileManager.default.fileExists(atPath: second.url.path), "quick notes are files in Quick Notes/, never over one another")
            check(QuickNotes.title(first.text) == "Groceries" && QuickNotes.preview(first.text) == "Eggs, oat milk"
                  && QuickNotes.title("  \n") == "New Note" && QuickNotes.preview("Only a title") == "No additional text",
                  "the first line is the title (heading marks dropped), the next the preview, as in Notes")
            var pinned = first; pinned.pinned = true
            try QuickNotes.save(pinned)
            let raw = try String(contentsOf: first.url, encoding: .utf8)
            let parsed = QuickNotes.parse(raw)
            check(raw.hasPrefix("---\npinned: true\n---\n") && parsed.pinned && parsed.body == first.text
                  && QuickNotes.parse("plain").pinned == false, "a pin is frontmatter, and the body reads back unchanged")
            let all = QuickNotes.all(root: root)
            check(all.count == 2 && all[0].pinned && all[0].title == "Groceries", "pinned notes come first")
            let a = QuickNotes.Note(url: URL(fileURLWithPath: "/a.md"), text: "A", pinned: false, modified: now.addingTimeInterval(-60))
            let b = QuickNotes.Note(url: URL(fileURLWithPath: "/b.md"), text: "B", pinned: false, modified: now.addingTimeInterval(-86400 * 3))
            let c = QuickNotes.Note(url: URL(fileURLWithPath: "/c.md"), text: "C", pinned: true, modified: now.addingTimeInterval(-86400 * 100))
            let d = QuickNotes.Note(url: URL(fileURLWithPath: "/d.md"), text: "D", pinned: false, modified: now.addingTimeInterval(-86400 * 20))
            let sections = QuickNotes.sections([b, d, a, c], now: now, calendar: cal).map(\.title)
            check(sections == ["Pinned", "Today", "Previous 7 Days", "Previous 30 Days"], "sections fall as in Notes: Pinned, Today, Previous 7 Days, 30 Days")
            check(QuickNotes.dateLabel(now.addingTimeInterval(-86400), now: now, calendar: cal) == "Yesterday"
                  && !QuickNotes.dateLabel(now.addingTimeInterval(-60), now: now, calendar: cal).contains("/"),
                  "dates read the time today, Yesterday, then dates")
            check(QuickNotes.search(all, "OAT eggs").count == 1 && QuickNotes.search(all, "").count == 2
                  && QuickNotes.search(all, "nothing").isEmpty, "search finds every word, case ignored")
            let withQuick = KnowledgeVault.load()!
            let sky = SkyGraph.build(from: withQuick, entities: [])
            check(withQuick.allNotes.contains { $0.url.standardizedFileURL == first.url.standardizedFileURL }
                  && !sky.nodes.contains { $0.url.path.contains("/" + QuickNotes.folder + "/") },
                  "quick notes are vault notes, but stay out of the sky")
            check(OverseerAgentRegistry.preservedFolders.contains(QuickNotes.folder) && QuickNotes.contains("Quick Notes/x.md")
                  && !QuickNotes.contains("Projects/x.md"), "knowledge updates keep Quick Notes; the Derelict knows the folder")
            try FileManager.default.removeItem(at: QuickNotes.directory(root: root))
        }
        // A new agent coalesces out of light: hidden while it gathers, formed by the flash's end;
        // the obelisk's glow rises with it, peaks at the flash and fades by the end.
        let flash = NightSkyModel.birthFlash, end = NightSkyModel.birthDuration
        check(NightSkyModel.birthEnvelope(-0.1) == 0 && NightSkyModel.birthEnvelope(0) == 0 && NightSkyModel.birthEnvelope(flash) == 1
              && NightSkyModel.birthEnvelope(end) == 0 && NightSkyModel.birthEnvelope(end + 1) == 0
              && NightSkyModel.birthEnvelope(flash * 0.25) < NightSkyModel.birthEnvelope(flash * 0.75), "the obelisk glows with a forming agent")
        let quiet = NightSkyModel.preview()
        check(quiet.birthReveal(URL(string: "overseer-agent:x")!, t: 0) == 1 && quiet.birthGlow(0) == 0 && quiet.births.isEmpty,
              "nothing forming: every agent fully shown, the obelisk at rest")
        check(flash < end && NightSkyModel.birthLimit >= 1, "the flash comes before the end")
        print("PASS: \(checks) Knowledge retention checks")
    }
}
'''


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="sentient-knowledge-retention-") as temporary:
        directory = Path(temporary)
        support = directory / "Support.swift"
        fixture = directory / "KnowledgeRetentionTests.swift"
        support.write_text(SUPPORT)
        fixture.write_text(FIXTURE)
        binary = directory / "checks"
        subprocess.run([
            "xcrun", "swiftc", "-swift-version", "5", "-default-isolation", "MainActor",
            "-enable-upcoming-feature", "NonisolatedNonsendingByDefault", "-parse-as-library",
            str(APP / "Views/Knowledge/VaultTree.swift"), str(APP / "Views/Knowledge/Graph/SkyGraph.swift"), str(APP / "Views/Knowledge/Graph/SkyEntity.swift"), str(APP / "Views/Knowledge/Graph/EntitySource.swift"),
            str(APP / "Views/Knowledge/Graph/StarchartOrbits.swift"), str(APP / "Views/Knowledge/Graph/NightSkyModel.swift"), str(APP / "Overseer/Ask/OverseerSpeech.swift"), str(APP / "Views/Knowledge/Graph/Derelict.swift"), str(APP / "Views/Knowledge/QuickNotes/QuickNotes.swift"), str(APP / "Overseer/Insights/KnowledgeInsights.swift"), str(APP / "Overseer/Ask/OverseerCharacter.swift"),
            str(APP / "Views/Knowledge/Graph/SkyRenderer.swift"), str(APP / "Chronicle/WikiLinks.swift"),
            str(APP / "Overseer/OverseerPresence.swift"),
            str(APP / "Overseer/Agents/AgentSkySource.swift"), str(APP / "Overseer/Agents/OverseerAgentRegistry.swift"),
            str(APP / "Overseer/Agents/AgentContract.swift"), str(APP / "Overseer/Agents/AgentDisplay.swift"), str(APP / "Overseer/Agents/AgentBrowser.swift"), str(APP / "Overseer/Agents/OutsideAgentSource.swift"),
            str(APP / "Overseer/Agents/AgentObelisk.swift"),
            str(APP / "Overseer/Projects/ProjectSkySource.swift"),
            str(support), str(fixture), "-o", str(binary),
        ], check=True, timeout=60)
        subprocess.run([str(binary), str(directory)], check=True, timeout=30)


def check_gpu_drawn_chrome() -> None:
    # The door's moving rim sits in the toolbar, where SwiftUI paints on the CPU on the main thread.
    # Repainting its conic gradient and blur 30 times a second took about a ninth of the main thread
    # while the Starchart animated and dropped zoom frames: it must stay a GPU drawing group.
    view = (APP / "Views/Knowledge/Graph/NightSkyView.swift").read_text()
    rim = view.split("private struct SkyDoorRim", 1)[1].split("\n}\n", 1)[0]
    assert "AngularGradient" in rim and ".drawingGroup()" in rim, "FAIL: the door's rim must be drawn by the GPU (.drawingGroup())"
    print("ok: the toolbar door's moving rim is drawn by the GPU")


def check_agent_birth_wiring() -> None:
    model = (APP / "Views/Knowledge/Graph/NightSkyModel.swift").read_text()
    sky = (APP / "Views/Knowledge/Graph/SkyRenderer.swift").read_text()
    assert "spawnBirths(old: oldGraph, new: g)" in model and "guard animates, let old else { return }" in model, \
        "FAIL: new agents coalesce on reloads, never on the first load or with motion off"
    assert "drawBirths(ctx" in sky and "model.birthGlow(t)" in sky and "birthReveal(n.url, t: t)" in sky, \
        "FAIL: the birth is drawn, the obelisk glows with it, and the body waits for its light"
    print("ok: new agents coalesce out of light, the obelisk glowing with them")


if __name__ == "__main__":
    check_gpu_drawn_chrome()
    check_agent_birth_wiring()
    main()
