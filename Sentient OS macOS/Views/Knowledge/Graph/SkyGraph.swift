//
//  SkyGraph.swift
//  Sentient OS macOS
//
//  Data for the Knowledge window's Starchart (the graph view): every vault note becomes a star,
//  every resolved [[wikilink]] a thread, and every entity a source supplies (an agent, a project;
//  SkyEntity.swift) joins them as a body of its own kind. One pass over the on-disk vault reads each body once,
//  extracting links (resolved through KnowledgeVault.titleIndex), a clean hover-card preview
//  line, and a "changed last night" flag. Top-level folders become solar systems (domains),
//  ordered biggest-first for palette assignment; the root README is the sun.
//
//  Key types: SkyNode · SkyEdge · SkyGraph (.build(from:) / .mock() for previews).
//  Motion: StarchartOrbits.swift · drawing: SkyRenderer.swift · view: NightSkyView.swift.
//  Doc: Views/Knowledge/Documentation - Knowledge Window (Starchart & Reader).md
//

import Foundation

/// One body: a vault note (or another kind of entity) plus everything the sky needs to draw it.
struct SkyNode: Identifiable {
    /// Its identity: the note's file URL, or an entity's `overseer-…:` id (SkyEntity.swift).
    let url: URL
    let title: String            // filename stem — the same name the sidebar shows
    let domain: Int              // index into SkyGraph.domains · -1 = the root README (the sun)
    var degree: Int              // resolved wikilink connections (deduped, undirected)
    let isRoot: Bool
    let recentlyChanged: Bool    // modified in the last 36h → the dawn shimmer
    let preview: String          // first readable body line (cleaned) — the hover card's one-liner
    let twinklePhase: Double     // stable per-note personality (hashed from the path, so a star
    let twinkleSpeed: Double     //  twinkles the same way every night)
    var wordCount: Int = 0       // words in the body (frontmatter excluded)
    /// 0…1 — how much this note holds: log-scaled words vs the vault's largest note, blended
    /// 65/35 with its connection count. Drives a nanite's size, glow and color saturation.
    var richness: Double = 0
    /// What it is. Notes are `.note`; anything else came from an entity source.
    var kind: SkyEntityKind = .note
    /// The file that defines a non-note body (an agent's contract), if it has one.
    var document: URL? = nil
    /// Waiting for the user (an agent awaiting approval): pulses like a note awaiting review.
    var needsAttention = false

    var id: URL { url }
    /// The file opening it shows in the reader (and whose history it has): the note itself, or the
    /// entity's defining document. Nil when there is nothing to open.
    var openURL: URL? { kind == .note ? url : document }
}

/// One thread: an undirected, deduplicated wikilink between two stars (node indices).
struct SkyEdge {
    let a: Int
    let b: Int
    let sameDomain: Bool
}

struct SkyGraph {
    let nodes: [SkyNode]
    let edges: [SkyEdge]
    let adjacency: [[Int]]       // node index → neighbor node indices
    let domains: [String]        // solar-system names, biggest first
    /// Each domain's palette slot. A fresh graph colours biggest-first; NightSkyModel.load carries
    /// the previous sky's slots over by name, so a system keeps its colour when notes come and go.
    var hues: [Int] = []
    func hue(_ d: Int) -> Int { hues.indices.contains(d) ? hues[d] : d }

    /// Slots for `domains`: a name the previous graph had keeps its slot, the rest take the lowest
    /// free ones, biggest first.
    static func hues(for domains: [String], previous: SkyGraph?) -> [Int] {
        guard let previous else { return Array(domains.indices) }
        var slot: [String: Int] = [:]
        for (d, name) in previous.domains.enumerated() { slot[name] = previous.hue(d) }
        var taken = Set(domains.compactMap { slot[$0] })
        var next = 0
        return domains.map { name in
            if let s = slot[name] { return s }
            while taken.contains(next) { next += 1 }
            taken.insert(next)
            return next
        }
    }
    let rootIndex: Int?          // the README's node index, if the vault has one
    let maxDegree: Int           // for star-brightness normalization (≥ 1)

    // MARK: Build from the real vault

    /// `entities` defaults to every registered source's (EntitySource.swift).
    static func build(from vault: KnowledgeVault, entities: [SkyEntity]? = nil) -> SkyGraph {
        let rootPath = vault.root.standardizedFileURL.path
        // Agents' report notes stay out of the sky: each agent is one body, and its hover card
        // already carries the last report (they open from the Reader).
        let reports = rootPath + "/" + AgentContract.folder + "/" + AgentContract.reportsFolder + "/"
        let quick = rootPath + "/" + QuickNotes.folder + "/"                // Quick Notes keep to their drop-down
        let notes = vault.allNotes.filter {
            let path = $0.url.standardizedFileURL.path
            return !path.hasPrefix(reports) && !path.hasPrefix(quick)
        }   // includes the README
        let extra = entities ?? SkyEntitySources.entities(in: vault)

        // Solar systems = top-level folders, biggest first (ties alphabetical, so palette
        // assignment is stable run to run).
        var noteDomainNames: [String?] = []
        var domainCounts: [String: Int] = [:]
        for n in notes {
            let d = (n.url == vault.readme) ? nil : topFolder(of: n.url, rootPath: rootPath)
            noteDomainNames.append(d)
            if let d { domainCounts[d, default: 0] += 1 }
        }
        for e in extra { if let d = e.system { domainCounts[d, default: 0] += 1 } }
        let domains = domainCounts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map(\.key)
        let domainIndex = Dictionary(uniqueKeysWithValues: domains.enumerated().map { ($1, $0) })
        let urlIndex = Dictionary(uniqueKeysWithValues: notes.enumerated().map { ($1.url, $0) })

        // One pass over the bodies: wikilink edges + the hover preview + recency.
        var pairs = Set<EdgePair>()
        var previews = [String](repeating: "", count: notes.count)
        var recent = [Bool](repeating: false, count: notes.count)
        var words = [Int](repeating: 0, count: notes.count)
        let recencyFloor = Date().addingTimeInterval(-36 * 3600)
        // "Changed recently" comes from the Chronicle where it has records: real content changes,
        // so a rewrite that touches every file's date but not its text doesn't count. Before
        // recording began, the file date is the only evidence, so it still fills that gap.
        let recordedSince = Chronicle.shared.earliestSnapshot() ?? .distantFuture
        let recordedChanges = Set(Chronicle.shared.events(since: recencyFloor)
            .filter { $0.kind == .created || $0.kind == .edited }.map(\.path))
        for (i, n) in notes.enumerated() {
            let body = KnowledgeVault.read(n.url).markdown
            previews[i] = previewLine(from: body)
            words[i] = wordCount(of: body)
            for target in WikiLinks.targets(in: body) {
                guard let dest = vault.resolve(target), let j = urlIndex[dest], j != i else { continue }
                pairs.insert(EdgePair(a: min(i, j), b: max(i, j)))
            }
            if let path = Chronicle.relativePath(of: n.url, root: vault.root), recordedChanges.contains(path) {
                recent[i] = true
            } else if let mtime = try? n.url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate {
                recent[i] = mtime > recencyFloor && mtime < recordedSince
            }
        }
        // Bulk-change guard: a first build (or a stage-then-swap that touched every mtime) would
        // make the WHOLE sky shimmer amber — which says nothing. Shimmer only when "recent" is
        // actually selective.
        if recent.filter({ $0 }).count > max(4, notes.count * 35 / 100) {
            recent = [Bool](repeating: false, count: notes.count)
        }

        let nodes: [SkyNode] = notes.enumerated().map { i, n in
            let isRoot = n.url == vault.readme
            let h = stableHash(n.url.path)
            return SkyNode(url: n.url,
                           title: isRoot ? "Overview" : n.name,
                           domain: noteDomainNames[i].flatMap { domainIndex[$0] } ?? -1,
                           degree: 0,
                           isRoot: isRoot,
                           recentlyChanged: recent[i],
                           preview: previews[i],
                           twinklePhase: Double(h % 6283) / 1000.0,
                           twinkleSpeed: 1.1 + Double((h >> 16) % 1000) / 1000.0 * 2.1,
                           wordCount: words[i])
        }
        return merge(extra, into: nodes, pairs: pairs, domains: domains, domainIndex: domainIndex)
    }

    /// Entities after the notes: each joins its named solar system (or drifts near the hole), and
    /// its links thread to notes or other entities by identity; links to nothing are dropped.
    private static func merge(_ entities: [SkyEntity], into notes: [SkyNode], pairs: Set<EdgePair>,
                              domains: [String], domainIndex: [String: Int]) -> SkyGraph {
        var nodes = notes
        var pairs = pairs
        var index: [URL: Int] = [:]
        for (i, n) in nodes.enumerated() { index[n.url.standardizedFileURL] = i }
        for e in entities where index[e.id] == nil {
            let h = stableHash(e.id.absoluteString)
            let node = SkyNode(url: e.id, title: e.title,
                               domain: e.system.flatMap { domainIndex[$0] } ?? -1,
                               degree: 0, isRoot: false, recentlyChanged: e.recentlyChanged,
                               preview: e.preview,
                               twinklePhase: Double(h % 6283) / 1000.0,
                               twinkleSpeed: 1.1 + Double((h >> 16) % 1000) / 1000.0 * 2.1,
                               wordCount: max(0, e.weight), kind: e.kind, document: e.document,
                               needsAttention: e.needsAttention)
            // The file that defines an entity (an agent's contract) is shown as the entity, not as a
            // second body: it takes the note's place, keeping its threads; links to the file land on it.
            if let doc = e.document?.standardizedFileURL, let k = index[doc], nodes[k].kind == .note, !nodes[k].isRoot {
                nodes[k] = node
                index[e.id] = k
            } else {
                index[e.id] = nodes.count
                nodes.append(node)
            }
        }
        for e in entities {
            guard let i = index[e.id] else { continue }
            for target in e.links {
                let key = target.isFileURL ? target.standardizedFileURL : target
                guard let j = index[key], j != i else { continue }
                pairs.insert(EdgePair(a: min(i, j), b: max(i, j)))
            }
        }
        return finish(nodes: nodes, pairs: pairs, domains: domains)
    }

    /// The first path component under the vault root, if the note lives inside a folder.
    private static func topFolder(of url: URL, rootPath: String) -> String? {
        let p = url.standardizedFileURL.path
        guard p.hasPrefix(rootPath) else { return nil }
        let rel = p.dropFirst(rootPath.count).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let comps = rel.components(separatedBy: "/")
        return comps.count >= 2 ? comps.first : nil
    }

    /// First readable line of a body, cleaned into plain prose for the hover card.
    private static func previewLine(from body: String) -> String {
        for raw in body.components(separatedBy: "\n") {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") || line.hasPrefix("---") || line.hasPrefix("|") || line.hasPrefix(">") { continue }
            if line.hasPrefix("- ") { line = String(line.dropFirst(2)) }
            line = line.replacing(#/\[\[([^\]|]+)\|([^\]]+)\]\]/#) { String($0.output.2) }   // alias wins
            line = line.replacing(#/\[\[([^\]]+)\]\]/#) { String($0.output.1) }
            line = line.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            if line.count > 150 { line = String(line.prefix(150)) + "…" }
            return line
        }
        return ""
    }

    /// Words a reader would count: whitespace-separated runs holding at least one letter or digit
    /// (so bullets, table rules and lone markdown symbols don't inflate a note).
    static func wordCount(of body: String) -> Int {
        var count = 0
        var inWord = false, hasAlnum = false
        for ch in body.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(ch) {
                if inWord && hasAlnum { count += 1 }
                inWord = false; hasAlnum = false
            } else {
                inWord = true
                if CharacterSet.alphanumerics.contains(ch) { hasAlnum = true }
            }
        }
        if inWord && hasAlnum { count += 1 }
        return count
    }

    /// FNV-1a — stable across launches (String.hashValue is not), so twinkle personality sticks.
    private static func stableHash(_ s: String) -> UInt64 {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return h
    }

    // MARK: Shared assembly (degrees, adjacency, sameDomain)

    fileprivate struct EdgePair: Hashable { let a: Int; let b: Int }

    private static func finish(nodes: [SkyNode], pairs: Set<EdgePair>, domains: [String]) -> SkyGraph {
        var nodes = nodes
        var adjacency = [[Int]](repeating: [], count: nodes.count)
        let edges = pairs.sorted { ($0.a, $0.b) < ($1.a, $1.b) }.map { p in
            nodes[p.a].degree += 1
            nodes[p.b].degree += 1
            adjacency[p.a].append(p.b)
            adjacency[p.b].append(p.a)
            return SkyEdge(a: p.a, b: p.b,
                           sameDomain: nodes[p.a].domain == nodes[p.b].domain && nodes[p.a].domain >= 0)
        }
        // Richness. The README (the singularity) is left out of both maxima so a long overview
        // doesn't shrink every other note.
        let stars = nodes.filter { !$0.isRoot }
        let maxWords = Double(max(stars.map(\.wordCount).max() ?? 1, 1))
        let maxDeg = Double(max(stars.map(\.degree).max() ?? 1, 1))
        var raw = [Double](repeating: 0, count: nodes.count)
        for i in nodes.indices {
            let w = log1p(Double(nodes[i].wordCount)) / log1p(maxWords)
            let d = log1p(Double(nodes[i].degree)) / log1p(maxDeg)
            raw[i] = 0.65 * w + 0.35 * d
        }
        // Stretch to the vault's own range: log scores bunch up (most notes land 0.6–0.8), so the
        // least-rich note becomes 0 and the richest 1. A near-uniform vault keeps raw scores.
        let starRaw = nodes.indices.filter { !nodes[$0].isRoot }.map { raw[$0] }
        let lo = starRaw.min() ?? 0, hi = starRaw.max() ?? 1
        for i in nodes.indices {
            let v = hi - lo > 0.05 ? (raw[i] - lo) / (hi - lo) : raw[i]
            nodes[i].richness = min(1, max(0, v))
        }
        return SkyGraph(nodes: nodes,
                        edges: edges,
                        adjacency: adjacency,
                        domains: domains,
                        rootIndex: nodes.firstIndex(where: \.isRoot),
                        maxDegree: max(nodes.map(\.degree).max() ?? 1, 1))
    }

    // MARK: Onboarding example (memory only; these URLs are identities, never files)

    static func onboardingExample() -> SkyGraph {
        let groups: [(String, [(String, String)])] = [
            ("Projects", [
                ("Northstar pilot", "Northstar wants to expand from 20 to 80 seats. SSO is the last blocker before the wider rollout."),
                ("Website launch", "The new site leads with the customer outcome, then shows the product in action."),
                ("Product roadmap", "Onboarding and the Northstar rollout are the team's priorities this week."),
                ("Customer feedback", "Pilot users value faster follow-ups and less time preparing for meetings."),
                ("Onboarding funnel", "Help new users reach a useful first result before asking them to connect more sources."),
                ("Analytics trial", "Pulse wasn't a fit for the pilot. Review its renewal before the trial ends."),
                ("Release checklist", "Finish the security review, confirm the rollout owner, and prepare the customer announcement."),
                ("Rollout plan", "Security review Thursday, followed by the wider Northstar team on Friday.")]),
            ("People", [
                ("Alex Chen", "Alex owns the Northstar pilot and coordinates the security review. He wants a clear rollout plan."),
                ("Maya Patel", "Maya is collecting pilot feedback and turning recurring requests into product decisions."),
                ("Jordan Lee", "Jordan handles the implementation questions and will join Thursday's security review."),
                ("Design partners", "Keep the pilot group small enough to hear detailed feedback and follow up personally."),
                ("Product team", "The team is focused on activation, reliable first results, and the next rollout."),
                ("Customer champions", "Give each champion a concise summary they can share with their wider team."),
                ("Advisors", "Bring concrete customer feedback and the current open decisions to the next check-in."),
                ("Design team", "The next review should cover the first-run experience and the updated website.")]),
            ("Commitments", [
                ("Friday rollout", "Send Alex the SSO checklist before Thursday's review. The wider team is scheduled to start Friday."),
                ("SSO checklist", "Confirm the identity provider, rollout owner, and security-review requirements."),
                ("Thursday review", "Alex and Jordan need the implementation checklist before the security call."),
                ("Pilot follow-up", "Send Alex the rollout plan and ask who should join from the wider team."),
                ("Renewal decision", "Review Pulse's trial before it changes to a paid subscription."),
                ("Launch notes", "Prepare a short announcement explaining what changed and who it helps."),
                ("Review pricing", "Compare pilot feedback with the proposed pricing before making a decision."),
                ("Send the demo", "Share the updated product demo once the onboarding changes are ready.")]),
            ("Research", [
                ("SSO requirements", "Northstar's security questions are the remaining dependency for the wider rollout."),
                ("Pricing research", "Compare what teams value, their expected usage, and the alternatives they considered."),
                ("Competitive landscape", "Focus the comparison on workflow fit and the customer's existing process."),
                ("Trial notes", "Pulse added more setup than the pilot needed. Keep the cancellation decision visible."),
                ("Interview themes", "Customers want a useful first result, clear controls, and fewer repeated explanations."),
                ("Activation metrics", "Track whether someone reaches a useful result and returns to use it again."),
                ("Launch channels", "Start with the communities and customer groups already interested in the product."),
                ("Support patterns", "Turn recurring setup questions into clearer defaults and better in-product guidance.")]),
            ("Meetings", [
                ("Northstar call", "Bring the pilot feedback, SSO questions, and Friday rollout plan to the next customer call."),
                ("Weekly team review", "Review the week's customer outcomes and decide which blockers need an owner."),
                ("Customer interviews", "Ask what changed in the customer's workflow and where they still lose time."),
                ("Design review", "Walk through the first-run experience and check that the next useful action is clear.")]),
            ("Writing", [
                ("Launch announcement", "Lead with the customer outcome, show what changed, and give readers one clear next step."),
                ("Customer updates", "Keep updates short, specific, and tied to the commitments made on the last call."),
                ("Product story", "Explain the product through a useful result someone can recognize in their own day."),
                ("Support replies", "Answer the question directly, then give the smallest next step that helps.")]),
            ("Workflows", [
                ("Call preparation", "Bring together recent feedback, open commitments, and the decisions needed on the call."),
                ("Feedback review", "Group recurring requests and separate blockers from useful future improvements."),
                ("Security handoff", "Give Alex and Jordan the checklist and identify what still needs confirmation."),
                ("Release coordination", "Keep the release checklist and customer rollout plan in sync.")]),
            ("Decisions", [
                ("Pilot expansion", "Northstar wants the wider team to join once the SSO review is complete."),
                ("SSO approach", "Choose the implementation path after confirming Northstar's identity provider."),
                ("Pulse subscription", "Decide whether to continue the trial before the paid renewal."),
                ("Pricing direction", "Use customer feedback and expected team usage to choose the next pricing experiment.")])
        ]
        var nodes: [SkyNode] = []
        var pairs = Set<EdgePair>()
        var indices: [String: Int] = [:]
        func add(_ title: String, _ preview: String, domain: Int, root: Bool = false) -> Int {
            let index = nodes.count
            let url = URL(string: "sentient-example://knowledge/\(index)")!
            let hash = stableHash(title)
            nodes.append(SkyNode(url: url, title: title, domain: domain, degree: 0, isRoot: root,
                recentlyChanged: ["Northstar pilot", "Friday rollout"].contains(title), preview: preview,
                twinklePhase: Double(hash % 6283) / 1000, twinkleSpeed: 1.1 + Double((hash >> 16) % 1000) / 1000 * 2.1,
                wordCount: wordCount(of: preview) * (1 + Int(hash % 40))))
            indices[title] = index
            return index
        }
        func link(_ a: Int, _ b: Int) { if a != b { pairs.insert(EdgePair(a: min(a, b), b: max(a, b))) } }
        let root = add("Overview", "A connected view of your projects, people, commitments, and research.", domain: -1, root: true)
        for (domain, group) in groups.enumerated() {
            let hub = add(group.0, "Explore the notes and connections in \(group.0.lowercased()).", domain: domain)
            link(root, hub)
            var previous: Int?
            for note in group.1 {
                let node = add(note.0, note.1, domain: domain)
                link(hub, node)
                if let previous { link(previous, node) }
                previous = node
            }
        }
        for (a, b) in [("Northstar pilot", "Alex Chen"), ("Northstar pilot", "Friday rollout"),
                       ("Northstar pilot", "SSO requirements"), ("Alex Chen", "Thursday review"),
                       ("Rollout plan", "Pilot follow-up"), ("Analytics trial", "Trial notes"),
                       ("Trial notes", "Renewal decision"), ("Customer feedback", "Interview themes"),
                       ("Product roadmap", "Product team"), ("Website launch", "Launch notes"),
                       ("Maya Patel", "Customer feedback"), ("Jordan Lee", "SSO checklist"),
                       ("Northstar call", "Northstar pilot"), ("Call preparation", "Northstar call"),
                       ("Pilot expansion", "Northstar pilot"), ("Security handoff", "SSO checklist"),
                       ("Launch announcement", "Website launch"), ("Customer updates", "Pilot follow-up"),
                       ("Pulse subscription", "Renewal decision"), ("Pricing direction", "Pricing research")] {
            link(indices[a]!, indices[b]!)
        }
        return finish(nodes: nodes, pairs: pairs, domains: groups.map(\.0))
    }

    // MARK: Mock (previews only — seeded, deterministic)

    static func mock() -> SkyGraph {
        var rng = SplitMix64(seed: 7)
        let spec: [(name: String, size: Int)] = [
            ("Sentient OS", 20), ("Career & Network", 17), ("AI Research", 15), ("Health", 13),
            ("University", 12), ("Life Admin", 10), ("Relationships", 9), ("Identity", 7),
        ]
        let bank = ["Launch Timeline", "Investor Outreach", "Pitch Notes", "Quantization Runs",
                    "Housing Search", "Visa Admin", "Gym Protocol", "Reading List", "Meeting Prep",
                    "Weekly Review", "Flight Options", "Course Plan", "Demo Script", "Press Kit",
                    "Sleep Log", "Budget", "Networking Events", "Research Ideas", "Beta Waitlist",
                    "Product Thesis", "Roadmap", "Old Friends", "Side Quests", "Archive"]

        var nodes: [SkyNode] = []
        var pairs = Set<EdgePair>()
        func addNode(_ title: String, domain: Int, isRoot: Bool = false, recent: Bool = false) -> Int {
            let h = stableHash("\(domain)/\(title)/\(nodes.count)")
            nodes.append(SkyNode(url: URL(fileURLWithPath: "/mock/\(domain)/\(nodes.count) \(title).md"),
                                 title: title, domain: domain, degree: 0, isRoot: isRoot,
                                 recentlyChanged: recent,
                                 preview: "A short line of what this note remembers about your life.",
                                 twinklePhase: Double(h % 6283) / 1000.0,
                                 twinkleSpeed: 1.1 + Double((h >> 16) % 1000) / 1000.0 * 2.1,
                                 wordCount: 20 + Int((h >> 32) % 2000)))
            return nodes.count - 1
        }

        let root = addNode("Overview", domain: -1, isRoot: true)
        var titleCursor = 0
        var hubs: [Int] = []
        var recentBudget = 4
        for (d, s) in spec.enumerated() {
            let hub = addNode("\(s.name) Map", domain: d)
            hubs.append(hub)
            pairs.insert(EdgePair(a: root, b: hub))
            var members: [Int] = []
            for _ in 0..<s.size {
                let title = bank[titleCursor % bank.count] + (titleCursor >= bank.count ? " \(titleCursor / bank.count + 1)" : "")
                titleCursor += 1
                let recent = recentBudget > 0 && UInt64.random(in: 0..<10, using: &rng) == 0
                if recent { recentBudget -= 1 }
                members.append(addNode(title, domain: d, recent: recent))
            }
            for m in members {
                if UInt64.random(in: 0..<4, using: &rng) != 0 {                       // hub → ~75%
                    pairs.insert(EdgePair(a: min(hub, m), b: max(hub, m)))
                }
                if UInt64.random(in: 0..<3, using: &rng) == 0, let other = members.randomElement(using: &rng), other != m {
                    pairs.insert(EdgePair(a: min(m, other), b: max(m, other)))        // intra sprinkle
                }
            }
        }
        for _ in 0..<20 {                                                             // cross-domain bridges
            let a = Int.random(in: 1..<nodes.count, using: &rng)
            let b = Int.random(in: 1..<nodes.count, using: &rng)
            if a != b, nodes[a].domain != nodes[b].domain {
                pairs.insert(EdgePair(a: min(a, b), b: max(a, b)))
            }
        }
        return finish(nodes: nodes, pairs: pairs, domains: spec.map(\.name))
    }
}
