import Foundation
import WebKit

struct RuleMetadata: Decodable, Sendable {
    struct Category: Decodable, Sendable {
        struct Source: Decodable, Sendable { let name: String }
        let rules: Int
        let source: Source
        let version: Int?
        let rotating: Int?
        let protected: [String]?
        let fixed_hosts: [String]?
    }
    let generated_at: String
    let categories: [String: Category]

    static func load() -> Self? {
        guard let url = Bundle.main.url(forResource: "rules-metadata", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

struct UpdateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

extension SiteRules {
    static func validHost(_ host: String) -> Bool {
        guard host.utf8.count <= 253, host.contains(".") else { return false }
        return host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy { part in
            (1...63).contains(part.utf8.count) && part.first != "-" && part.last != "-" &&
            part.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
        }
    }
    static func parse(paused: String, hidden: String) throws -> Self {
        func lines(_ input: String) -> [String] {
            input.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let hosts = Set(lines(paused).map { $0.lowercased() })
        let selectors = Set(lines(hidden).map { item -> String in
            guard let split = item.range(of: "##") else { return item }
            return item[..<split.lowerBound].lowercased() + String(item[split.lowerBound...])
        })
        guard hosts.count <= 250, selectors.count <= 250,
              hosts.allSatisfy(validHost) else {
            throw UpdateError("Enter up to 250 domains, one per line, without https:// or paths.")
        }
        for item in selectors {
            let parts = item.components(separatedBy: "##")
            guard parts.count == 2, validHost(parts[0]),
                  parts[1].range(of: #"^[.#][A-Za-z_][A-Za-z0-9_-]{0,99}$"#, options: .regularExpression) != nil
            else { throw UpdateError("Use one rule per line, such as example.org##.ad-card or example.org###sponsor.") }
        }
        return Self(paused: hosts.sorted(), hidden: selectors.sorted())
    }

    func overlay(ads: Bool) -> [[String: Any]] {
        var result = [[String: Any]]()
        if ads {
            for item in hidden {
                let parts = item.components(separatedBy: "##")
                guard parts.count == 2 else { continue }
                result.append(["trigger": ["url-filter": ".*", "if-domain": ["*" + parts[0]]] as [String: Any],
                               "action": ["type": "css-display-none", "selector": parts[1]]])
            }
        }
        if !paused.isEmpty {
            result.append(["trigger": ["url-filter": ".*", "if-domain": paused.map { "*" + $0 }] as [String: Any],
                           "action": ["type": "ignore-previous-rules"]])
        }
        return result
    }
}

struct DomainFeed: Codable, Sendable {
    let version: Int
    let hosts: [String]

    // Only exact ABP host rules can enter the rotating prefix. No code, remote
    // actions, selectors, arbitrary patterns or remotely supplied exceptions.
    static func parse(_ data: Data, category: RuleMetadata.Category, previous: Int) throws -> Self {
        guard let count = category.rotating, count > 0,
              let body = String(data: data, encoding: .utf8),
              body.hasPrefix("[Adblock Plus"), data.count <= 16_000_000 else {
            throw UpdateError("Unrecognized domain list.")
        }
        let lines = body.split(whereSeparator: \.isNewline)
        let header = lines.prefix(12)
        guard header.contains(where: { $0.lowercased() == "! title: " + category.source.name }),
              let stamp = header.first(where: { $0.hasPrefix("! Version: ") })?.dropFirst(11),
              stamp.count == 12, let version = Int(stamp), version >= previous else {
            throw UpdateError("The list is older than the installed version or has the wrong title.")
        }
        let fixed = Set(category.fixed_hosts ?? [])
        var excluded = Set(category.protected ?? [])
        var hosts = Set<String>()
        for line in lines {
            if line.hasPrefix("@@||") {
                let value = String(line.dropFirst(4).lowercased().prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ".") })
                if SiteRules.validHost(value) { excluded.insert(value) }
            } else if line.hasPrefix("||") {
                let tail = line.dropFirst(2)
                let suffix = tail.hasSuffix("^$third-party") ? "^$third-party" : "^"
                guard tail.hasSuffix(suffix) else { continue }
                let name = String(tail.dropLast(suffix.count))
                if SiteRules.validHost(name), !fixed.contains(name) { hosts.insert(name) }
            }
        }
        func suffixes(_ name: String) -> [String] {
            let parts = name.split(separator: ".")
            return (0..<max(0,parts.count - 1)).map { parts[$0...].joined(separator: ".") }
        }
        let parents = Set(excluded.flatMap(suffixes))
        let result = hosts.filter { !parents.contains($0) && !suffixes($0).contains(where: excluded.contains) }.sorted()
        guard result.count >= count * 8 / 10, result.count <= count * 13 / 10 else {
            throw UpdateError("Unusual change in list size. Keeping the last working filters.")
        }
        return DomainFeed(version: version, hosts: result)
    }
    var rules: [[String: Any]] {
        hosts.map { host in
            let literal = host.replacingOccurrences(of: ".", with: "\\.")
            let pattern = #"^https?://([a-z0-9-]+\.)*"# + literal + "[/:?]"
            return ["trigger": ["url-filter": pattern, "load-type": ["third-party"]] as [String: Any],
                    "action": ["type": "block"]]
        }
    }
}

final class FeedDownload: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
    func get(_ slug: String) async throws -> Data {
        let name = slug == "ads" ? "easylist" : "easyprivacy"
        let url = URL(string: "https://easylist.to/easylist/\(name).txt")!
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 75
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              http.url == url, http.expectedContentLength <= 16_000_000 else {
            throw UpdateError("The filter source is unavailable.")
        }
        var data = Data()
        data.reserveCapacity(3_000_000)
        for try await byte in bytes {
            guard data.count < 16_000_000 else { throw UpdateError("List too large.") }
            data.append(byte)
        }
        return data
    }
}

enum FilterMode { case settings, refresh, reset, upgrade }

struct FilterManager: Sendable {
    let store: RuleStore
    let metadata: RuleMetadata
    let bundles: [String: URL]

    static func live() -> Self? {
        guard let store = RuleStore.shared(), let metadata = RuleMetadata.load(),
              let folder = Bundle.main.builtInPlugInsURL else { return nil }
        var urls = [String: URL]()
        for slug in ["ads","privacy"] {
            let ext = folder.appendingPathComponent("QuietBrowse\(slug.capitalized).appex")
            guard let rules = Bundle(url: ext)?.url(forResource: "blockerList", withExtension: "json") else { return nil }
            urls[slug] = rules
        }
        return Self(store: store, metadata: metadata, bundles: urls)
    }

    func prepare(sites: SiteRules, mode: FilterMode, sources: [String: Data] = [:]) async throws -> RuleSnapshot {
        let id = UUID()
        let target = store.folder(id)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: target) } }
        let previous = store.active
        var lists = [String: RuleSnapshot.List]()
        let checked = try SiteRules.parse(paused: sites.paused.joined(separator: "\n"), hidden: sites.hidden.joined(separator: "\n"))
        for slug in ["ads","privacy"] {
            try Task.checkCancellation()
            guard let base = bundles[slug], let category = metadata.categories[slug],
                  var rules = try JSONSerialization.jsonObject(with: Data(contentsOf: base)) as? [[String: Any]],
                  rules.count == category.rules else { throw UpdateError("Bundled rules are unavailable.") }
            let old = previous?.build == store.build ? previous?.lists[slug] : nil
            let minimum = category.version ?? 0
            var version = minimum
            var hostsData = Data()
            let hostsName = slug + ".hosts"
            if mode == .refresh {
                let source: Data
                if let value = sources[slug] { source = value }
                else { source = try await FeedDownload().get(slug) }
                let feed = try DomainFeed.parse(source, category: category, previous: max(minimum, old?.version ?? 0))
                hostsData = try JSONEncoder().encode(feed)
            } else if mode == .settings, let previous, let old {
                hostsData = try Data(contentsOf: store.folder(previous.id).appendingPathComponent(hostsName))
                guard RuleStore.digest(hostsData) == old.hostsDigest else { throw UpdateError("Use Restore bundled filters to repair saved data.") }
            }
            if !hostsData.isEmpty {
                let feed = try JSONDecoder().decode(DomainFeed.self, from: hostsData)
                guard let n = category.rotating, n > 0, n <= rules.count else { throw UpdateError("Invalid list boundary.") }
                rules.replaceSubrange(0..<n, with: feed.rules)
                version = feed.version
            }
            rules += checked.overlay(ads: slug == "ads")
            guard rules.count <= 145_000 else { throw UpdateError("Safari filter limit reached.") }
            let data = try JSONSerialization.data(withJSONObject: rules, options: [.withoutEscapingSlashes])
            try data.write(to: target.appendingPathComponent(slug + ".json"), options: .atomic)
            try hostsData.write(to: target.appendingPathComponent(hostsName), options: .atomic)
            lists[slug] = .init(count: rules.count, version: version, digest: RuleStore.digest(data), hostsDigest: RuleStore.digest(hostsData))
        }
        complete = true
        return RuleSnapshot(id: id, build: store.build, sites: checked, lists: lists)
    }

    @MainActor
    func validate(_ candidate: RuleSnapshot) async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cache) }
        guard let compiler = WKContentRuleListStore(url: cache) else { throw UpdateError("WebKit validation unavailable.") }
        for slug in ["ads","privacy"] {
            let file = store.folder(candidate.id).appendingPathComponent(slug + ".json")
            let json = try String(contentsOf: file, encoding: .utf8)
            try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                compiler.compileContentRuleList(forIdentifier: slug, encodedContentRuleList: json) { result, error in
                    if let error { c.resume(throwing: error) }
                    else if result == nil { c.resume(throwing: UpdateError("WebKit rejected a list.")) }
                    else { c.resume() }
                }
            }
        }
    }

    @MainActor
    func activate(_ candidate: RuleSnapshot, reload: () async throws -> Void) async throws {
        let old = store.active
        let directory = store.folder(candidate.id)
        do {
            try await validate(candidate)
            try Task.checkCancellation()
            try store.select(candidate)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
        do { try await reload() }
        catch {
            try store.select(old)
            defer { try? FileManager.default.removeItem(at: directory) }
            do { try await reload() }
            catch { throw UpdateError("Previous settings restored on disk. Click Reload to retry Safari.") }
            throw UpdateError("Safari did not accept the update. Previous filters restored.")
        }
        // Keep the previous generation available for outstanding readers.
        for url in (try? FileManager.default.contentsOfDirectory(at: store.root, includingPropertiesForKeys: nil)) ?? [] {
            if let id = UUID(uuidString: url.lastPathComponent), id != old?.id, id != candidate.id {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
}
