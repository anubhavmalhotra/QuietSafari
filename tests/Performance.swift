import Foundation

// Release-mode benchmark. All inputs are local and all writes are temporary.
// Measure rule preparation separately from WebKit and the Safari UI process.
@main struct Performance {
    static func main() async throws {
        let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = RuleStore(root: root, build: "benchmark")
        let metadata = try JSONDecoder().decode(RuleMetadata.self, from: Data(contentsOf: base.appendingPathComponent("App/rules-metadata.json")))
        var bundles = [String: URL]()
        for slug in ["ads", "privacy"] {
            bundles[slug] = base.appendingPathComponent("Extensions/\(slug.capitalized)/blockerList.json")
        }
        let manager = FilterManager(store: store, metadata: metadata, bundles: bundles)
        let clock = ContinuousClock()
        func ms(_ start: ContinuousClock.Instant) -> Double {
            let interval = start.duration(to: clock.now).components
            return Double(interval.seconds) * 1000 + Double(interval.attoseconds) / 1e15
        }

        var preparation = [Double]()
        var verification = [Double]()
        for i in 0...5 {
            let sites = SiteRules(paused: ["site\(i).example"], hidden: ["news.example##.ad-card"])
            let start = clock.now
            let snapshot = try await manager.prepare(sites: sites, mode: .settings)
            let prepared = ms(start)
            let checkStart = clock.now
            guard await manager.verified(snapshot) else { throw UpdateError("Invalid snapshot.") }
            let verified = ms(checkStart)
            let previous = store.active
            try store.select(snapshot)
            if let previous { try FileManager.default.removeItem(at: store.folder(previous.id)) }
            if i > 0 {
                preparation.append(prepared)
                verification.append(verified)
            }
            print(String(format: "%@    prepare %.2f ms    verify %.2f ms", i == 0 ? "cold" : "edit", prepared, verified))
        }
        print(String(format: "Median (5 edits)    prepare %.2f ms    verify %.2f ms", preparation.sorted()[2], verification.sorted()[2]))
        if CommandLine.arguments.contains("--webkit"), let snapshot = store.active {
            let start = clock.now
            try await manager.validate(snapshot)
            print(String(format: "Separate WebKit validation %.2f ms", ms(start)))
        }
    }
}
