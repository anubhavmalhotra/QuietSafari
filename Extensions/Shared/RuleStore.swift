import Foundation
import CryptoKit

// The container holds rules and user-entered preferences only. One pointer selects
// a complete immutable generation for both extensions. Never log a site's name.
struct SiteRules: Codable, Equatable, Sendable {
    var paused = [String]()
    var hidden = [String]()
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

    func verifiedRules(for slug: String) -> URL? {
        guard let current = active, current.build == build,
              let expected = current.lists[slug] else { return nil }
        let file = folder(current.id).appendingPathComponent(slug + ".json")
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe),
              Self.digest(data) == expected.digest else { return nil }
        return file
    }
}
