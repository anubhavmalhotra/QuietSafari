import Foundation
import WebKit

struct RuleMetadata: Decodable, Sendable {
    struct Category: Decodable, Sendable {
        struct Source: Decodable, Sendable {
            let name: String
            let sha256: String?
        }
        let rules: Int
        let bytes: Int?
        let source: Source
        let version: Int?
        let rotating: Int?
        let rotating_end: Int?
        let rules_sha256: String
        let protected: [String]?
        let fixed_hosts: [String]?
    }
    let combined_sha256: String?
    let webkit_validated: Bool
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
    static func parse(paused: String, hidden: String, adsPaused: String = "",
                      privacyPaused: String = "", allowURLs: Bool = false) throws -> Self {
        func domains(_ input: String, _ label: String) throws -> [String] {
            var result = Set<String>()
            for (index, raw) in input.components(separatedBy: "\n").enumerated() {
                var host = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if host.isEmpty { continue }
                // Only the editor accepts pasted addresses. Revalidate the
                // normalized host, and never put a path or query into a snapshot.
                if allowURLs, host.hasPrefix("https://") || host.hasPrefix("http://"),
                   let url = URL(string: host), url.user == nil, url.password == nil, let name = url.host {
                    host = name
                }
                guard validHost(host) else {
                    throw UpdateError("\(label), line \(index + 1) needs a domain such as example.org.")
                }
                result.insert(host)
            }
            return result.sorted()
        }
        let both = try domains(paused, "Both blockers")
        let ads = try domains(adsPaused, "Ads")
        let privacy = try domains(privacyPaused, "Privacy")
        guard both.count + ads.count + privacy.count <= 250 else {
            throw UpdateError("Use up to 250 pauses across all three lists.")
        }
        var selectors = Set<String>()
        for (index, raw) in hidden.components(separatedBy: "\n").enumerated() {
            let item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if item.isEmpty { continue }
            let parts = item.components(separatedBy: "##")
            guard parts.count == 2, validHost(parts[0].lowercased()),
                  parts[1].range(of: #"^[.#][A-Za-z_][A-Za-z0-9_-]{0,99}$"#, options: .regularExpression) != nil
            else { throw UpdateError("Hide items, line \(index + 1) needs a class or ID, such as example.org##.ad-card.") }
            selectors.insert(parts[0].lowercased() + "##" + parts[1])
        }
        guard selectors.count <= 250 else { throw UpdateError("Use up to 250 hidden items.") }
        return Self(paused: both, hidden: selectors.sorted(), adsPaused: ads, privacyPaused: privacy)
    }

    func validated() throws -> Self {
        try Self.parse(paused: paused.joined(separator: "\n"), hidden: hidden.joined(separator: "\n"),
                       adsPaused: adsPaused.joined(separator: "\n"), privacyPaused: privacyPaused.joined(separator: "\n"))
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
        let paused = Set(self.paused + (ads ? adsPaused : privacyPaused)).sorted()
        if !paused.isEmpty {
            result.append(["trigger": ["url-filter": ".*", "if-domain": paused.map { "*" + $0 }] as [String: Any],
                           "action": ["type": "ignore-previous-rules"]])
        }
        return result
    }
}

struct DomainFeed: Sendable {
    let version: Int
    let hosts: [String]

    // Only exact ABP host rules can enter the rotating prefix. No code, remote
    // actions, selectors, arbitrary patterns or remotely supplied exceptions.
    static func parse(_ data: Data, category: RuleMetadata.Category, previous: Int) throws -> Self {
        guard let count = category.rotating, count > 0,
              data.count <= LocalLists.maxBytes, let body = String(data: data, encoding: .utf8),
              body.hasPrefix("[Adblock Plus") else {
            throw UpdateError("Unrecognized domain list.")
        }
        let lines = body.split(whereSeparator: \.isNewline)
        let header = lines.prefix(12)
        guard header.contains(where: { $0.lowercased() == "! title: " + category.source.name }),
              let stamp = header.first(where: { $0.hasPrefix("! Version: ") })?.dropFirst(11),
              stamp.utf8.count == 12, stamp.utf8.allSatisfy({ (48...57).contains($0) }),
              let version = Int(stamp), version >= previous else {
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
    // Match the generator byte for byte. Only validated ASCII DNS names
    // can enter the fixed JSON pattern. A dot needs escaping in JSON and regex.
    func prefix() throws -> Data {
        let start = #"{"trigger":{"load-type":["third-party"],"url-filter":"^https?://([a-z0-9-]+\\.)*"#.utf8
        let end = #"[/:?]"},"action":{"type":"block"}}"#.utf8
        var bytes = [UInt8]()
        bytes.reserveCapacity(hosts.count * 140)
        bytes.append(91) // [
        for (index, host) in hosts.enumerated() {
            guard SiteRules.validHost(host) else { throw UpdateError("Invalid domain in filter list.") }
            if index != 0 { bytes.append(44) }
            bytes.append(contentsOf: start)
            for byte in host.utf8 {
                if byte == 46 { bytes.append(92); bytes.append(92) }
                bytes.append(byte)
            }
            bytes.append(contentsOf: end)
        }
        return Data(bytes)
    }
}

// Read only two explicitly selected files. No URLs, file bookmarks or
// imported source text are stored. Only validated domain names survive.
enum LocalLists {
    static let maxBytes = 16_000_000

    static func read(_ files: [URL]) throws -> [String: Data] {
        let names = ["easylist.txt": "ads", "easyprivacy.txt": "privacy"]
        let selectionError = UpdateError("Select both easylist.txt and easyprivacy.txt together.")
        guard files.count == 2 else { throw selectionError }
        var inputs = [String: Data]()
        for file in files {
            guard file.isFileURL, let slug = names[file.lastPathComponent.lowercased()],
                  inputs[slug] == nil else { throw selectionError }
            let access = file.startAccessingSecurityScopedResource()
            defer { if access { file.stopAccessingSecurityScopedResource() } }
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let handle = try? FileHandle(forReadingFrom: file) else {
                throw UpdateError("Choose two readable, local text files.")
            }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: maxBytes + 1),
                  !data.isEmpty, data.count <= maxBytes else {
                throw UpdateError("Each filter file must be readable and no larger than 16 MB.")
            }
            inputs[slug] = data
        }
        return inputs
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
        let ext = folder.appendingPathComponent("QuietBrowseAds.appex")
        guard let rules = Bundle(url: ext)?.url(forResource: "blockerList", withExtension: "json") else { return nil }
        return Self(store: store, metadata: metadata, bundles: ["combined": rules])
    }

    // A Safari ignore-previous-rules action clears every earlier rule in
    // this extension. Put the Ads pause between categories, then explicitly
    // exclude Privacy-only pauses from the second category. Full pauses go last.
    static func combined(ads: Data, privacy: Data, sites: SiteRules) throws -> Data {
        guard ads.first == 91, ads.last == 93, privacy.first == 91, privacy.last == 93 else {
            throw UpdateError("Incomplete Safari filters.")
        }
        var result = Data(capacity: ads.count + privacy.count + 1024)
        result.append(ads.dropLast())
        result.append(44)
        if sites.privacyPaused.isEmpty {
            result.append(privacy.dropFirst())
            return result
        }
        // Use the already compiled privacy prefix first when no Ads pause
        // would clear it. This avoids expanding thousands of network rules.
        if sites.adsPaused.isEmpty {
            result.removeAll(keepingCapacity: true)
            result.append(privacy.dropLast())
            result.append(44)
            result.append(ads.dropFirst())
            return result
        }
        // Only mixed category pauses require editing native triggers.
        // Remove the privacy pause overlay before applying domain exclusions.
        guard var rules = try JSONSerialization.jsonObject(with: privacy) as? [[String: Any]],
              let last = rules.last?["action"] as? [String: String],
              last["type"] == "ignore-previous-rules" else {
            throw UpdateError("Missing privacy pause rule.")
        }
        rules.removeLast()
        let excluded = sites.privacyPaused.map { "*" + $0 }
        let bytes = excluded.reduce(0) { $0 + $1.utf8.count + 3 }
        guard rules.count * bytes < 32 * 1024 * 1024 else {
            throw UpdateError("Too many separate privacy pauses. Use Pause both for shared exclusions.")
        }
        var scoped = [[String: Any]]()
        for var rule in rules {
            guard var trigger = rule["trigger"] as? [String: Any] else { throw UpdateError("Invalid trigger.") }
            if let domains = trigger["if-domain"] as? [String] {
                let kept = domains.filter { pattern in
                    let domain = String(pattern.dropFirst())
                    return !sites.privacyPaused.contains { domain == $0 || domain.hasSuffix("." + $0) }
                }
                if kept.isEmpty { continue }
                // Never silently switch off protection on sibling domains.
                for pattern in kept where sites.privacyPaused.contains(where: { $0.hasSuffix("." + pattern.dropFirst()) }) {
                    throw UpdateError("This privacy pause overlaps a parent-domain rule. Use Pause both for the subdomain.")
                }
                trigger["if-domain"] = kept
            } else {
                trigger["unless-domain"] = (trigger["unless-domain"] as? [String] ?? []) + excluded
            }
            rule["trigger"] = trigger
            scoped.append(rule)
        }
        if !sites.paused.isEmpty {
            scoped += SiteRules(paused: sites.paused).overlay(ads: false)
        }
        result.append(try encode(scoped).dropFirst())
        return result
    }

    private func bundledData(_ slug: String) throws -> Data {
        if let file = bundles[slug] { return try Data(contentsOf: file, options: .mappedIfSafe) }
        guard let file = bundles["combined"], let length = metadata.categories["ads"]?.bytes else {
            throw UpdateError("Bundled rules are unavailable.")
        }
        let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
        let split = length - 1
        guard split > 1, split < bytes.count - 1, bytes[split] == 44 else {
            throw UpdateError("Invalid filter boundary.")
        }
        if slug == "ads" {
            var ads = Data(bytes.prefix(split))
            ads.append(93)
            return ads
        }
        var privacy = Data([91])
        privacy.append(bytes.suffix(from: length))
        return privacy
    }

    func importLists(sites: SiteRules, files: [URL]) async throws -> RuleSnapshot? {
        try await refresh(sites: sites, sources: LocalLists.read(files))
    }

    func refresh(sites: SiteRules, sources data: [String: Data]) async throws -> RuleSnapshot? {
        try Task.checkCancellation()
        let current = store.active
        var feeds = [String: DomainFeed]()
        for slug in ["ads", "privacy"] {
            guard let source = data[slug], let category = metadata.categories[slug] else {
                throw UpdateError("Missing filter source.")
            }
            let minimum = max(category.version ?? 0, current?.lists[slug]?.version ?? 0)
            feeds[slug] = try DomainFeed.parse(source, category: category, previous: minimum)
        }
        let candidate = try await prepare(sites: sites, mode: .refresh, feeds: feeds)
        let unchanged = ["ads", "privacy"].allSatisfy { slug in
            let next = candidate.lists[slug]
            let old = current?.lists[slug]
            let category = metadata.categories[slug]
            return next?.digest == (old?.digest ?? category?.rules_sha256) &&
                next?.version == (old?.version ?? category?.version)
        }
        if unchanged, current.map({ $0.build == store.build && store.intact($0) }) ?? true {
            try FileManager.default.removeItem(at: store.folder(candidate.id))
            return nil
        }
        return candidate
    }

    func prepare(sites: SiteRules, mode: FilterMode, feeds: [String: DomainFeed] = [:]) async throws -> RuleSnapshot {
        let id = UUID()
        let target = store.folder(id)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var complete = false
        defer { if !complete { try? FileManager.default.removeItem(at: target) } }
        let previous = store.active
        var lists = [String: RuleSnapshot.List]()
        let checked = try sites.validated()
        for slug in ["ads", "privacy"] {
            try Task.checkCancellation()
            guard let category = metadata.categories[slug] else {
                throw UpdateError("Bundled rules are unavailable.")
            }
            var data: Data
            var baseCount = category.rules
            var version = category.version ?? 0
            let baseDigest: String
            if mode == .settings, let previous, previous.build == store.build {
                // Reuse the exact validated base, including any imported domains.
                // The suffix belongs solely to the last site's preferences.
                let file = store.folder(previous.id).appendingPathComponent(slug + ".json")
                let oldData = try Data(contentsOf: file, options: .mappedIfSafe)
                guard let old = previous.lists[slug], let end = old.baseEnd, let count = old.baseCount,
                      end > 1, end < oldData.count, RuleStore.digest(oldData) == old.digest else {
                    throw UpdateError("Restore bundled filters to repair saved data.")
                }
                data = Data(capacity: end + 1024)
                data.append(oldData.prefix(end))
                data.append(93) // ]
                baseDigest = RuleStore.digest(data)
                guard baseDigest == old.baseDigest else { throw UpdateError("Invalid saved filter boundary.") }
                version = old.version
                baseCount = count
            } else {
                let bundled = try bundledData(slug)
                guard bundled.first == 91, bundled.last == 93, RuleStore.digest(bundled) == category.rules_sha256 else {
                    throw UpdateError("Bundled filter verification failed.")
                }
                if mode == .refresh {
                    guard let feed = feeds[slug], let n = category.rotating, n > 0, n <= baseCount,
                          let end = category.rotating_end, end > 1, end < bundled.count,
                          bundled[end] == 44 || bundled[end] == 93 else { throw UpdateError("Invalid domain list boundary.") }
                    data = try feed.prefix()
                    data.append(bundled.suffix(from: end))
                    baseCount += feed.hosts.count - n
                    version = feed.version
                    baseDigest = RuleStore.digest(data)
                } else {
                    data = Data(capacity: bundled.count + 1024)
                    data.append(bundled)
                    baseDigest = category.rules_sha256
                }
            }
            let baseEnd = data.count - 1
            let overlay = checked.overlay(ads: slug == "ads")
            let count = baseCount + overlay.count
            guard count <= 145_000 else { throw UpdateError("Safari filter limit reached.") }
            if !overlay.isEmpty {
                let suffix = try Self.encode(overlay)
                data[baseEnd] = 44 // Replace the closing ] with a comma.
                data.append(suffix.dropFirst())
            }
            try data.write(to: target.appendingPathComponent(slug + ".json"))
            lists[slug] = .init(count: count, version: version, digest: overlay.isEmpty ? baseDigest : RuleStore.digest(data),
                                baseDigest: baseDigest, baseEnd: baseEnd, baseCount: baseCount)
        }
        let total = lists.values.reduce(0) { $0 + $1.count }
        guard total <= 145_000 else { throw UpdateError("Combined Safari filter limit reached.") }
        let output = try Self.combined(
            ads: Data(contentsOf: target.appendingPathComponent("ads.json"), options: .mappedIfSafe),
            privacy: Data(contentsOf: target.appendingPathComponent("privacy.json"), options: .mappedIfSafe),
            sites: checked)
        try output.write(to: target.appendingPathComponent("combined.json"))
        lists["combined"] = .init(count: total, version: 0, digest: RuleStore.digest(output),
                                   baseDigest: nil, baseEnd: nil, baseCount: nil)
        complete = true
        return RuleSnapshot(id: id, build: store.build, sites: checked, lists: lists)
    }

    private static func encode(_ overlay: [[String: Any]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: overlay, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    func verified(_ candidate: RuleSnapshot) async -> Bool {
        store.intact(candidate)
    }

    func changedLists(for candidate: RuleSnapshot) -> Set<String> {
        let previous = store.active
        return Set(["ads", "privacy"].filter { slug in
            let digest = previous?.lists[slug]?.digest ?? metadata.categories[slug]?.rules_sha256
            return candidate.lists[slug]?.digest != digest
        })
    }

    @MainActor
    func validate(_ candidate: RuleSnapshot) async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: cache) }
        guard let compiler = WKContentRuleListStore(url: cache) else { throw UpdateError("WebKit validation unavailable.") }
        let old = store.active
        let known = ["ads","privacy"].allSatisfy { slug in
            guard let hash = candidate.lists[slug]?.baseDigest else { return false }
            return (metadata.webkit_validated && hash == metadata.categories[slug]?.rules_sha256)
                || (old?.build == store.build && hash == old?.lists[slug]?.baseDigest)
        }
        // A new feed, changed ordering or rewritten triggers need a full
        // preflight. For a trusted base, only validate the new local suffix.
        let json: String
        if known && candidate.sites.privacyPaused.isEmpty && old?.sites.privacyPaused.isEmpty != false {
            let overlay = candidate.sites.overlay(ads: true) + candidate.sites.overlay(ads: false)
            if overlay.isEmpty { return }
            json = String(decoding: try Self.encode(overlay), as: UTF8.self)
        } else {
            let file = store.folder(candidate.id).appendingPathComponent("combined.json")
            json = try String(contentsOf: file, encoding: .utf8)
        }
        guard try await compiler.compileContentRuleList(forIdentifier: "combined", encodedContentRuleList: json) != nil else {
            throw UpdateError("WebKit rejected the combined list.")
        }
    }

    @MainActor
    func activate(_ candidate: RuleSnapshot, reload: () async throws -> Void) async throws {
        let old = store.active
        let directory = store.folder(candidate.id)
        do {
            try await validate(candidate)
            guard await verified(candidate) else { throw UpdateError("Filter files changed during validation.") }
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
