import SwiftUI
import Combine
import SafariServices
import AppKit

@main
struct QuietBrowseApp: App {
    init() {
        // Retire the old updater's schedule and timestamps, including on upgrade.
        for key in ["dailyDomainChecks", "lastCheck", "attempt"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    var body: some Scene {
        Window("QuietBrowse", id: "dashboard") { Dashboard() }
            .windowResizability(.contentSize)
    }
}

struct Blocker: Identifiable {
    let id: String
    let title: String
    let icon: String
    var identifier: String { (Bundle.main.bundleIdentifier ?? "dev.tryzeus.quietsafari") + "." + id }
    static let all = [
        Blocker(id: "ads", title: "QuietBrowse Ads", icon: "rectangle.slash"),
        Blocker(id: "privacy", title: "QuietBrowse Privacy", icon: "eye.slash")
    ]
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published var status: [String: Bool] = [:]
    @Published var errors: [String: String] = [:]
    @Published var editing = false
    @Published var notices = false
    @Published var restore = false
    @Published var busy = false
    @Published var message: String?
    @Published var needsRepair = false
    @Published var failure = false
    @Published var current: RuleSnapshot?
    let metadata: RuleMetadata?
    let manager: FilterManager?
    var sites: SiteRules { current?.sites ?? SiteRules() }

    var unreadable: Bool { needsRepair && current == nil }
    var enabled: Int { status.values.filter { $0 }.count }
    var supportsImports: Bool {
        manager != nil && Blocker.all.allSatisfy { (metadata?.categories[$0.id]?.rotating ?? 0) > 0 }
    }

    init(manager: FilterManager? = .live()) {
        self.manager = manager
        metadata = manager?.metadata ?? RuleMetadata.load()
        current = manager?.store.active
    }

    func openSettings() {
        let target = Blocker.all.reversed().first { status[$0.id] != true } ?? Blocker.all[0]
        SFSafariApplication.showPreferencesForExtension(withIdentifier: target.identifier) { error in
            guard error != nil else { return }
            Task { @MainActor in
                self.message = "In Safari, choose Settings → Extensions and enable QuietBrowse."
                self.failure = false
                if let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
                    NSWorkspace.shared.openApplication(at: safari, configuration: .init()) { _, _ in }
                }
            }
        }
    }

    func refresh() async {
        guard !busy else { return }
        busy = true
        await readStates()
        guard let manager else { busy = false; return }
        current = manager.store.active
        if let current {
            if current.build != manager.store.build {
                needsRepair = true
                busy = false
                await apply(.upgrade, sites: current.sites)
                return
            }
            needsRepair = !(await manager.verified(current))
        } else {
            needsRepair = FileManager.default.fileExists(atPath: manager.store.pointer.path)
        }
        busy = false
    }

    private func readStates() async {
        for blocker in Blocker.all {
            do {
                let result = try await SFContentBlockerManager.stateOfContentBlocker(withIdentifier: blocker.identifier)
                status[blocker.id] = result.isEnabled
                errors.removeValue(forKey: blocker.id)
            } catch {
                status.removeValue(forKey: blocker.id)
                errors[blocker.id] = error.localizedDescription
            }
        }
    }

    private func reloadEnabled(only changed: Set<String>? = nil) async throws {
        await readStates()
        guard errors.isEmpty else { throw UpdateError("Could not check extension status. Try again in Safari Settings.") }
        var failed = false
        for b in Blocker.all where status[b.id] == true && (changed?.contains(b.id) ?? true) {
            do { try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: b.identifier) }
            catch { failed = true }
        }
        if failed { throw UpdateError("Safari could not reload one or more extensions.") }
    }

    func reload() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await reloadEnabled()
            failure = false
            message = status.values.contains(true) ? "Active filters reloaded. Refresh open tabs to apply." : "Enable a blocker in Safari Settings → Extensions."
        } catch { failure = true; message = error.localizedDescription }
    }

    @discardableResult
    func apply(_ mode: FilterMode, sites: SiteRules? = nil, files: [URL] = []) async -> Bool {
        guard !busy, let manager else { return false }
        busy = true
        defer { current = manager.store.active; busy = false }
        failure = false
        message = mode == .refresh ? "Checking local filter files…" : "Preparing filters…"
        do {
            let candidate: RuleSnapshot?
            if mode == .refresh {
                candidate = try await manager.importLists(sites: sites ?? self.sites, files: files)
            } else {
                candidate = try await manager.prepare(sites: sites ?? self.sites, mode: mode)
            }
            if let candidate {
                message = "Validating filters with WebKit…"
                let changed = mode == .settings ? manager.changedLists(for: candidate) : nil
                try await manager.activate(candidate) {
                    self.message = "Reloading Safari extensions…"
                    try await self.reloadEnabled(only: changed)
                }
                needsRepair = false
            }
            if mode == .reset {
                message = "Bundled filters restored."
            } else if candidate == nil {
                message = "These domain lists are already installed."
            } else {
                message = enabled > 0 ? "Filters saved. Refresh open tabs to apply." : "Filters saved. Enable a blocker in Safari to use them."
            }
            return true
        } catch {
            failure = true
            message = error.localizedDescription
            return false
        }
    }
}
