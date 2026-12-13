import Foundation

@main struct UpdateTests {
    static func mustReject(_ op: () throws -> Void) {
        do { try op(); fatalError("Invalid input accepted") } catch {}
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
        var sources = [String:Data]()
        var bundles = [String:URL]()
        for slug in ["ads","privacy"] {
            let cat = metadata.categories[slug]!
            let url = base.appendingPathComponent("Extensions/\(slug.capitalized)/blockerList.json")
            bundles[slug] = url
            if CommandLine.arguments.contains("--online") {
                sources[slug] = try await FeedDownload().get(slug)
            } else {
                sources[slug] = try Data(contentsOf: base.appendingPathComponent("Filters/cache/\(cat.source.name).txt"))
            }
            let source = sources[slug]!
            let feed = try DomainFeed.parse(source, category: cat, previous: cat.version!)
            if feed.version == cat.version {
                let rules = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [[String:Any]]
                let reference = Array(rules.prefix(cat.rotating!))
                let a = try JSONSerialization.data(withJSONObject: reference, options: .sortedKeys)
                let b = try JSONSerialization.data(withJSONObject: feed.rules, options: .sortedKeys)
                if a != b {
                    func patterns(_ list: [[String:Any]]) -> Set<String> {
                        Set(list.map { ($0["trigger"] as! [String:Any])["url-filter"] as! String })
                    }
                    print("Only Python", patterns(reference).subtracting(patterns(feed.rules)).prefix(8))
                    print("Only Swift", patterns(feed.rules).subtracting(patterns(reference)).prefix(8))
                    fflush(stdout)
                    throw UpdateError("Native and generator filters differ.")
                }
            }
            mustReject { _ = try DomainFeed.parse(Data("bad".utf8), category: cat, previous: 0) }
            mustReject { _ = try DomainFeed.parse(source, category: cat, previous: feed.version+1) }
            let bad = Data(("[Adblock Plus]\n! Title: " + cat.source.name + "\n! Version: 202612011010\n||example.org^").utf8)
            mustReject { _ = try DomainFeed.parse(bad, category: cat, previous: 0) }
            print("Verified \(slug) · \(feed.version) · \(feed.hosts.count) refreshable domains")
            fflush(stdout)
        }
        let manager = FilterManager(store: store, metadata: metadata, bundles: bundles)
        let first = try await manager.prepare(sites: site, mode: .refresh, sources: sources)
        precondition(store.active == nil)
        try await manager.activate(first) {}
        for slug in ["ads","privacy"] {
            let file = store.verifiedRules(for: slug)!
            let json = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [[String:Any]]
            precondition((json.last!["action"] as! [String:String])["type"] == "ignore-previous-rules")
            precondition(json.count == first.lists[slug]!.count)
        }
        let second = try await manager.prepare(sites: SiteRules(), mode: .settings)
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
        precondition(store.verifiedRules(for: "ads") == nil)
        let restored = try await manager.prepare(sites: site, mode: .reset)
        try await manager.activate(restored) {}
        precondition(store.active?.sites == site && store.verifiedRules(for: "ads") != nil)
        let next = RuleStore(root: root,build:"next")
        precondition(next.verifiedRules(for: "ads") == nil)
        let upgraded = FilterManager(store: next, metadata: metadata, bundles: bundles)
        let migrated = try await upgraded.prepare(sites: next.active!.sites, mode: .upgrade)
        try await upgraded.activate(migrated) {}
        precondition(next.active?.sites == site && next.verifiedRules(for: "ads") != nil)
        print("PASS · WebKit, refresh, preferences, rollback, corruption, restore and upgrade")
    }
}
