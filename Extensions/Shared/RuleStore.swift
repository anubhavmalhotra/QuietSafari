import Foundation
import CryptoKit

// The container holds rules and user-entered preferences only. One pointer selects
// a complete immutable generation for both extensions. Never log a site's name.
struct SiteRules: Codable, Equatable, Sendable {
    var paused = [String]()
    var hidden = [String]()
    var adsPaused = [String]()
    var privacyPaused = [String]()

    var pausedCount: Int { Set(paused + adsPaused + privacyPaused).count }
}

extension SiteRules {
    // Builds through 11 only stored "paused" and "hidden".
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        paused = try fields.decode([String].self, forKey: .paused)
        hidden = try fields.decode([String].self, forKey: .hidden)
        adsPaused = try fields.decodeIfPresent([String].self, forKey: .adsPaused) ?? []
        privacyPaused = try fields.decodeIfPresent([String].self, forKey: .privacyPaused) ?? []
    }
}

struct RuleSnapshot: Codable, Sendable {
    struct List: Codable, Sendable {
        let count: Int
        let version: Int
        let digest: String
        let hostsDigest: String
    }
    let id: UUID
    let build: String
    let sites: SiteRules
    let lists: [String: List]
}

struct RuleStore: Sendable {
    let root: URL
    let build: String
    static func shared() -> RuleStore? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "QuietRulesGroup") as? String,
              let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else { return nil }
        return RuleStore(root: base.appendingPathComponent("Filters-v1"), build: build)
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString) }
    var pointer: URL { root.appendingPathComponent("active.json") }
    var active: RuleSnapshot? {
        guard let data = try? Data(contentsOf: pointer) else { return nil }
        return try? JSONDecoder().decode(RuleSnapshot.self, from: data)
    }
    func select(_ snapshot: RuleSnapshot?) throws {
        if let snapshot {
            try JSONEncoder().encode(snapshot).write(to: pointer, options: .atomic)
        } else if FileManager.default.fileExists(atPath: pointer.path) {
            try FileManager.default.removeItem(at: pointer)
        }
    }

    // Check the same generation for both lists, including when one file
    // was damaged. Never serve a mixed pair of custom and bundled filters.
    func intact(_ snapshot: RuleSnapshot, includingFeeds: Bool = false) -> Bool {
        func matches(_ name: String, _ digest: String) -> Bool {
            let file = folder(snapshot.id).appendingPathComponent(name)
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return false }
            return Self.digest(data) == digest
        }
        return ["ads", "privacy"].allSatisfy { slug in
            guard let list = snapshot.lists[slug] else { return false }
            return matches(slug + ".json", list.digest) &&
                (!includingFeeds || matches(slug + ".hosts", list.hostsDigest))
        }
    }

    func verifiedRules(for slug: String) -> URL? {
        guard ["ads", "privacy"].contains(slug), let current = active,
              current.build == build, intact(current) else { return nil }
        return folder(current.id).appendingPathComponent(slug + ".json")
    }
}
