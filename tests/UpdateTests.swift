import Foundation

@main struct UpdateTests {
    static func mustReject(_ op: () throws -> Void) {
        do { try op(); fatalError("Invalid input accepted") } catch {}
    }
    // Reconstruct only the rotating prefix as ABP input. A clean clone
    // can test the real, full-size app pipeline without fetching anything.
    static func fixture(_ category: RuleMetadata.Category, _ url: URL) throws -> Data {
        let rules = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [[String: Any]]
        let prefix = #"^https?://([a-z0-9-]+\.)*"#
        var text = "[Adblock Plus 2.0]\n! Title: \(category.source.name)\n! Version: \(category.version!)\n"
        for rule in rules.prefix(category.rotating!) {
            let trigger = rule["trigger"] as! [String: Any]
            let pattern = trigger["url-filter"] as! String
            precondition(pattern.hasPrefix(prefix) && pattern.hasSuffix("[/:?]"))
            let host = pattern.dropFirst(prefix.count).dropLast(5).replacingOccurrences(of: "\\.", with: ".")
            text += "||\(host)^$third-party\n"
        }
        text += "||stripe.com^\n||ads.stripe.com^\n||not-valid..example^\n||unsafe.example^\n@@||api.unsafe.example^$unsupported\n"
        return Data(text.utf8)
    }

    @MainActor static func main() async throws {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RuleStore(root: root, build: "test")
        let metadata = try JSONDecoder().decode(RuleMetadata.self, from: Data(contentsOf: base.appendingPathComponent("App/rules-metadata.json")))
        let site = try SiteRules.parse(paused: "Example.org\nexample.org", hidden: "news.example##.ad-card\nnews.example###ad")
        precondition(site.paused == ["example.org"] && site.hidden.count == 2)
        let mixed = try SiteRules.parse(paused: "", hidden: "News.Example##.AdCard")
        precondition(mixed.hidden == ["news.example##.AdCard"])
        for paused in ["*","bad..example", "https://site.example", "foo.", "abc", "user@domain.com"] {
            mustReject { _ = try SiteRules.parse(paused: paused, hidden: "") }
        }
        for hidden in ["news.example##body", "##.ads", "news.example##.bad{", "news.example##.abc,html"] {
            mustReject { _ = try SiteRules.parse(paused: "", hidden: hidden) }
        }
        let legacy = try JSONDecoder().decode(SiteRules.self, from: Data(#"{"paused":["example.org"],"hidden":[]}"#.utf8))
        precondition(legacy == SiteRules(paused: ["example.org"]))
        let scoped = try SiteRules.parse(paused: "both.example", hidden: "ads.example##.Custom",
                                         adsPaused: "https://ads.example/read?private=1\nADS.example",
                                         privacyPaused: "privacy.example", allowURLs: true)
        precondition(scoped.adsPaused == ["ads.example"] && scoped.pausedCount == 3)
        for ads in [true, false] {
            let overlay = scoped.overlay(ads: ads)
            let trigger = overlay.last!["trigger"] as! [String: Any]
            let domains = trigger["if-domain"] as! [String]
            precondition(domains == (ads ? ["*ads.example", "*both.example"] : ["*both.example", "*privacy.example"]))
            precondition(overlay.count == (ads ? 2 : 1))
        }
        mustReject { _ = try SiteRules.parse(paused: "", hidden: "", adsPaused: "https://user@host.example/", allowURLs: true) }
        mustReject { _ = try SiteRules.parse(paused: "", hidden: "", privacyPaused: "*.example.org") }
        var sources = [String:Data]()
        var bundles = [String:URL]()
        let fullLists = metadata.categories.values.allSatisfy { ($0.rotating ?? 0) > 0 }
        if !fullLists && CommandLine.arguments.contains("--cached") {
            throw UpdateError("Domain refresh requires a build with both upstream lists.")
        }
        for slug in ["ads","privacy"] {
            let cat = metadata.categories[slug]!
            let url = base.appendingPathComponent("Extensions/\(slug.capitalized)/blockerList.json")
            bundles[slug] = url
            if !fullLists { continue }
            if CommandLine.arguments.contains("--cached") {
                sources[slug] = try Data(contentsOf: base.appendingPathComponent("Filters/cache/\(cat.source.name).txt"))
            } else {
                sources[slug] = try fixture(cat, url)
            }
            let source = sources[slug]!
            let feed = try DomainFeed.parse(source, category: cat, previous: cat.version!)
            if feed.version == cat.version {
                let reference = try Data(contentsOf: url).prefix(cat.rotating_end!)
                let encoded = try feed.prefix()
                guard reference == encoded else { throw UpdateError("Native and generated rule bytes differ.") }
            }
            mustReject { _ = try DomainFeed.parse(Data("bad".utf8), category: cat, previous: 0) }
            mustReject { _ = try DomainFeed.parse(source, category: cat, previous: feed.version+1) }
            let bad = Data(("[Adblock Plus]\n! Title: " + cat.source.name + "\n! Version: 202612011010\n||example.org^").utf8)
            mustReject { _ = try DomainFeed.parse(bad, category: cat, previous: 0) }
            print("Verified \(slug) · \(feed.version) · \(feed.hosts.count) refreshable domains")
            fflush(stdout)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let shipped = try FilterManager.combined(ads: Data(contentsOf: bundles["ads"]!),
                                                  privacy: Data(contentsOf: bundles["privacy"]!), sites: SiteRules())
        precondition(RuleStore.digest(shipped) == metadata.combined_sha256)
        let bundledFile = root.appendingPathComponent("blockerList.json")
        try shipped.write(to: bundledFile)
        bundles = ["combined": bundledFile]
        let manager = FilterManager(store: store, metadata: metadata, bundles: bundles)
        let clean = try await manager.prepare(sites: SiteRules(), mode: .upgrade)
        precondition(clean.lists["combined"]?.digest == metadata.combined_sha256)
        try FileManager.default.removeItem(at: store.folder(clean.id))
        let files = ["easyprivacy.txt", "easylist.txt"].map { root.appendingPathComponent($0) }
        mustReject { _ = try LocalLists.read([files[0]]) }
        mustReject { _ = try LocalLists.read([URL(string: "https://example.org/easylist.txt")!, files[0]]) }
        if fullLists {
            if !CommandLine.arguments.contains("--cached") || metadata.categories.allSatisfy({ RuleStore.digest(sources[$0.key]!) == $0.value.source.sha256 }) {
                let noChange = try await manager.refresh(sites: SiteRules(), sources: sources)
                precondition(noChange == nil)
            }
            for (index, slug) in ["privacy", "ads"].enumerated() {
                sources[slug]!.append(Data("\n||new-\(slug).example^\n".utf8))
                try sources[slug]!.write(to: files[index])
            }
            mustReject { _ = try LocalLists.read([files[0], files[0]]) }
        }
        func updated() async throws -> RuleSnapshot {
            if fullLists {
                guard let candidate = try await manager.importLists(sites: scoped, files: files) else {
                    throw UpdateError("Expected changed or repaired filters.")
                }
                return candidate
            }
            return try await manager.prepare(sites: scoped, mode: .settings)
        }
        let first = try await updated()
        precondition(store.active == nil)
        try await manager.activate(first) {}
        var oneEdit = scoped
        oneEdit.privacyPaused.append("one-more.example")
        let edited = try await manager.prepare(sites: oneEdit, mode: .settings)
        precondition(manager.changedLists(for: edited) == ["privacy"])
        try FileManager.default.removeItem(at: store.folder(edited.id))
        for slug in ["ads","privacy"] {
            let file = store.verifiedRules(for: slug)!
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String:Any]]
            precondition((json.last!["action"] as! [String:String])["type"] == "ignore-previous-rules")
            precondition(json.count == first.lists[slug]!.count)
        }
        if fullLists {
            let unchanged = try await manager.refresh(sites: scoped, sources: sources)
            precondition(unchanged == nil && store.active?.id == first.id)
            do {
                _ = try await manager.refresh(sites: scoped, sources: ["ads": sources["ads"]!, "privacy": Data()])
                fatalError("A missing feed should abort the update")
            } catch { precondition(store.active?.id == first.id) }
        }
        let second = try await manager.prepare(sites: SiteRules(), mode: .settings)
        for slug in ["ads", "privacy"] {
            let file = store.folder(second.id).appendingPathComponent(slug + ".json")
            let data = try Data(contentsOf: file)
            precondition(second.lists[slug]?.baseDigest == first.lists[slug]?.baseDigest)
            precondition(RuleStore.digest(data) == first.lists[slug]?.baseDigest)
            if fullLists {
                precondition(data.range(of: Data("new-\(slug)".utf8)) != nil)
            }
        }
        var attempts = 0
        do {
            try await manager.activate(second) {
                attempts += 1
                if attempts == 1 { throw UpdateError("Simulated partial reload failure") }
                precondition(store.active?.id == first.id)
            }
            fatalError("Failed activation did not throw")
        } catch { precondition(attempts == 2 && store.active?.id == first.id) }
        precondition(!FileManager.default.fileExists(atPath: store.folder(second.id).path))
        let ads = store.verifiedRules(for: "ads")!
        try Data("bad".utf8).write(to: ads, options: .atomic)
        precondition(store.verifiedRules(for: "ads") == nil && store.verifiedRules(for: "privacy") == nil)
        let repair = try await updated()
        try await manager.activate(repair) {}
        precondition(store.active?.sites == scoped && store.verifiedRules(for: "privacy") != nil)
        let restored = try await manager.prepare(sites: scoped, mode: .reset)
        try await manager.activate(restored) {}
        precondition(store.active?.sites == scoped && store.verifiedRules(for: "ads") != nil)
        let next = RuleStore(root: root,build:"next")
        precondition(next.verifiedRules(for: "ads") == nil)
        // A build 14 pointer has only the two category records.
        let old = store.active!
        try store.select(RuleSnapshot(id: old.id, build: old.build, sites: old.sites,
                                      lists: old.lists.filter { $0.key != "combined" }))
        let upgraded = FilterManager(store: next, metadata: metadata, bundles: bundles)
        let migrated = try await upgraded.prepare(sites: next.active!.sites, mode: .upgrade)
        try await upgraded.activate(migrated) {}
        precondition(next.active?.sites == scoped && next.verifiedRules(for: "ads") != nil)
        let installed = next.verifiedRules(for: "combined")!
        try Data("broken".utf8).write(to: installed, options: .atomic)
        precondition(next.verifiedRules(for: "combined") == nil)
        print("PASS · WebKit, refresh, preferences, rollback, corruption, restore and upgrade")
    }
}
