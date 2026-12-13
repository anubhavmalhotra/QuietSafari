import SwiftUI
import Combine
import SafariServices
import AppKit

@main
struct QuietBrowseApp: App {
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
        Blocker(id: "ads", title: "Advertisements", icon: "shield.lefthalf.filled"),
        Blocker(id: "privacy", title: "Tracking protection", icon: "lock.shield")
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
    @Published var current: RuleSnapshot?
    @Published var lastCheck = UserDefaults.standard.object(forKey: "lastCheck") as? Date
    let metadata = RuleMetadata.load()
    let manager = FilterManager.live()
    var sites: SiteRules { current?.sites ?? SiteRules() }

    init() { current = manager?.store.active }

    func refresh() async {
        guard !busy else { return }
        busy = true
        await readStates()
        busy = false
        if let current, let manager, current.build != manager.store.build {
            await apply(.upgrade, sites: current.sites)
        } else if UserDefaults.standard.bool(forKey: "dailyDomainChecks"),
                  Date().timeIntervalSince(lastCheck ?? .distantPast) >= 86_400,
                  Date().timeIntervalSince(UserDefaults.standard.object(forKey: "attempt") as? Date ?? .distantPast) >= 3600 {
            await apply(.refresh)
        }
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

    private func reloadEnabled() async throws {
        await readStates()
        guard errors.isEmpty else { throw UpdateError("Could not check extension status. Try again in Safari Settings.") }
        var failed = false
        for b in Blocker.all where status[b.id] == true {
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
            message = status.values.contains(true) ? "Active filters reloaded. Refresh open tabs to apply." : "Enable a blocker in Safari Settings → Extensions."
        } catch { message = error.localizedDescription }
    }

    @discardableResult
    func apply(_ mode: FilterMode, sites: SiteRules? = nil) async -> Bool {
        guard !busy, let manager else { return false }
        busy = true
        defer { current = manager.store.active; busy = false }
        message = mode == .refresh ? "Checking EasyList and EasyPrivacy…" : "Preparing filters…"
        if mode == .refresh { UserDefaults.standard.set(Date(), forKey: "attempt") }
        do {
            let candidate = try await manager.prepare(sites: sites ?? self.sites, mode: mode)
            message = "Validating with WebKit and applying in Safari…"
            try await manager.activate(candidate) { try await self.reloadEnabled() }
            if mode == .refresh {
                lastCheck = Date()
                UserDefaults.standard.set(lastCheck, forKey: "lastCheck")
            }
            if mode == .reset || mode == .upgrade {
                if mode == .reset { UserDefaults.standard.set(false, forKey: "dailyDomainChecks") }
                UserDefaults.standard.removeObject(forKey: "lastCheck")
                lastCheck = nil
            }
            message = mode == .reset ? "Bundled filters restored. Site preferences kept. Daily checks off." : "Filters saved. Refresh open tabs to apply."
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }
}

struct Dashboard: View {
    @StateObject private var model = DashboardModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dailyDomainChecks") private var daily = false
    let clock = Timer.publish(every: 3600, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: "shield.checkered").font(.system(size: 38)).foregroundStyle(.teal)
                VStack(alignment: .leading) {
                    Text("QuietBrowse").font(.largeTitle.bold())
                    Text("Safari keeps filtering when you quit the app.").foregroundStyle(.secondary)
                }
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
            }
            ForEach(Blocker.all) { b in
                HStack(spacing: 12) {
                    Image(systemName: b.icon).font(.title2).frame(width: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.title).font(.headline)
                        if let base = model.metadata?.categories[b.id] {
                            let live = model.current?.lists[b.id]
                            Text("\((live?.count ?? base.rules).formatted()) rules · \(base.source.name == "easylist" ? "EasyList" : base.source.name == "easyprivacy" ? "EasyPrivacy" : base.source.name)")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        if let error = model.errors[b.id] { Text(error).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if let on = model.status[b.id] {
                        Label(on ? "Enabled" : "Off", systemImage: on ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(on ? Color.green : Color.secondary)
                    } else { Text("Unknown").foregroundStyle(.secondary) }
                }
                .padding(12).background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Button("Open Safari") {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
                        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, _ in }
                    }
                }.buttonStyle(.borderedProminent)
                Button("Reload") { Task { await model.reload() } }
                Button("Refresh status") { Task { await model.refresh() } }
                Spacer()
                Button("Site rules…") { model.editing = true }.disabled(model.manager == nil)
            }.disabled(model.busy)
            Text("Enable in Safari → Settings → Extensions. \(model.sites.paused.count) paused sites · \(model.sites.hidden.count) custom rules")
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            if model.manager != nil, model.metadata?.categories["ads"]?.rotating != nil {
                Toggle("Check for new blocking domains daily while the app is open", isOn: $daily)
                    .disabled(model.busy)
                Text("Optional checks contact easylist.to. Your history and site rules stay on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Update now") { Task { await model.apply(.refresh) } }
                    Button("Restore bundled filters…") { model.restore = true }
                    Spacer()
                    if let date = model.lastCheck { Text("Checked \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption) }
                }.disabled(model.busy)
            } else {
                Text("Bundled filtering is available. Updates require the full lists and a signed app with shared storage.").font(.callout)
            }
            if let message = model.message { Text(message).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Label("No browsing history or telemetry", systemImage: "hand.raised")
                Spacer()
                Button("Filter sources and licenses") { model.notices = true }.buttonStyle(.link)
            }.font(.caption).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 570)
        .task { await model.refresh() }
        .onChange(of: scenePhase) { phase in if phase == .active { Task { await model.refresh() } } }
        .onReceive(clock) { _ in if daily { Task { await model.refresh() } } }
        .onChange(of: daily) { value in if value { Task { await model.refresh() } } }
        .sheet(isPresented: $model.editing) { SiteEditor(model: model) }
        .sheet(isPresented: $model.notices) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Filter sources and licenses").font(.title2.bold())
                ScrollView {
                    let url = Bundle.main.url(forResource: "SOURCES", withExtension: "md")
                    Text(url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "EasyList authors · CC BY-SA 3.0")
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    Link("EasyList", destination: URL(string: "https://easylist.to/")!)
                    Link("CC BY-SA 3.0", destination: URL(string: "https://creativecommons.org/licenses/by-sa/3.0/")!)
                    Spacer()
                    Button("Done") { model.notices = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 550,height: 410)
        }
        .alert("Restore bundled filters?", isPresented: $model.restore) {
            Button("Restore") { Task { await model.apply(.reset) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your site rules stay in place. Daily domain checks will turn off.") }
    }
}

final class SiteDraft: ObservableObject {
    @Published var paused = ""
    @Published var hidden = ""
    @Published var error: String?
}

struct SiteEditor: View {
    @StateObject private var draft = SiteDraft()
    @ObservedObject var model: DashboardModel
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Site rules").font(.title2.bold())
            Text("Pause both blockers").font(.headline)
            Text("One domain per line, such as example.org. Includes its subdomains.")
            TextEditor(text: $draft.paused).font(.body.monospaced()).frame(height: 86)
            Text("Hide items on a site").font(.headline)
            Text("Enter a domain and a CSS class or ID, one rule per line.")
            Text("example.org##.ad-card     example.org###sponsor").font(.body.monospaced()).foregroundStyle(.secondary)
            TextEditor(text: $draft.hidden).font(.body.monospaced()).frame(height: 86)
            if let error = draft.error { Text(error).foregroundStyle(.red) }
            HStack {
                Text("Paused sites take priority.").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    do {
                        let sites = try SiteRules.parse(paused: draft.paused, hidden: draft.hidden)
                        draft.error = nil
                        Task {
                            if await model.apply(.settings, sites: sites) { dismiss() }
                            else { draft.error = model.message ?? "Could not save. Try again." }
                        }
                    } catch { draft.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(model.busy)
            }
        }.padding(24).frame(width: 520)
        .disabled(model.busy)
        .interactiveDismissDisabled(model.busy)
        .onAppear { draft.paused = model.sites.paused.joined(separator: "\n"); draft.hidden = model.sites.hidden.joined(separator: "\n") }
    }
}
