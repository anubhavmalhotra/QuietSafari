import SwiftUI
import SafariServices
import AppKit

@main
struct QuietSafariApp: App {
    var body: some Scene {
        WindowGroup { Dashboard() }
            .windowResizability(.contentSize)
    }
}

struct RuleMetadata: Decodable {
    struct Category: Decodable {
        struct Source: Decodable { let name: String }
        let rules: Int
        let source: Source
    }
    let generated_at: String
    let mode: String
    let categories: [String: Category]
    let webkit_validated: Bool

    static func load() -> Self? {
        guard let url = Bundle.main.url(forResource: "rules-metadata", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }
}

struct Blocker: Identifiable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    var identifier: String { (Bundle.main.bundleIdentifier ?? "com.example.quietsafari") + "." + id }
    static let all = [
        Blocker(id: "ads", title: "Advertisements", detail: "Display ads, ad networks and page placements", icon: "shield.lefthalf.filled"),
        Blocker(id: "privacy", title: "Tracking protection", detail: "Analytics, tracking pixels and profiling", icon: "lock.shield")
    ]
}

@MainActor
final class DashboardModel: ObservableObject {
    @Published var status: [String: Bool] = [:]
    @Published var errors: [String: String] = [:]
    @Published var busy = false
    @Published var message: String?
    let metadata = RuleMetadata.load()

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        await readStates()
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

    func reload() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        message = nil
        await readStates()
        var results: [String] = []
        for blocker in Blocker.all where status[blocker.id] == true {
            do {
                try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: blocker.identifier)
                results.append("\(blocker.title): reloaded")
            } catch {
                results.append("\(blocker.title): \(error.localizedDescription)")
            }
        }
        if results.isEmpty { results.append("Enable the extensions in Safari Settings → Extensions first.") }
        message = results.joined(separator: "\n")
        await readStates()
    }
}

struct Dashboard: View {
    @StateObject private var model = DashboardModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .center, spacing: 15) {
                Image(systemName: "shield.checkered")
                    .font(.system(size: 42, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 4) {
                    Text("QuietSafari").font(.system(size: 30, weight: .bold))
                    Text("A cleaner web. Privately.").foregroundStyle(.secondary)
                }
                Spacer()
            }
            Divider()
            HStack {
                Text("Safari protection").font(.headline)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
            }
            ForEach(Blocker.all) { blocker in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: blocker.icon).font(.title2).frame(width: 28)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(blocker.title).font(.headline)
                        Text(blocker.detail).font(.subheadline).foregroundStyle(.secondary)
                        if let category = model.metadata?.categories[blocker.id] {
                            Text("\(category.rules.formatted()) rules · \(category.source.name)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        if let error = model.errors[blocker.id] {
                            Text(error).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let enabled = model.status[blocker.id] {
                        Label(enabled ? "Enabled" : "Off", systemImage: enabled ? "checkmark.circle.fill" : "circle")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(enabled ? Color.green : Color.secondary)
                    } else {
                        Text("Unknown").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Button("Open Safari") {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari") {
                        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, _ in }
                    }
                }
                .buttonStyle(.borderedProminent)
                Button("Reload active rules") { Task { await model.reload() } }.disabled(model.busy)
                Button("Refresh status") { Task { await model.refresh() } }.disabled(model.busy)
            }
            if let message = model.message {
                Text(message).font(.callout).textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 7) {
                Label("Enable in Safari → Settings → Extensions", systemImage: "gearshape")
                Label("Site broken? Use Safari’s Settings for This Website and turn off content blockers.", systemImage: "globe")
                Label("No browsing history, telemetry, accounts, or remote code.", systemImage: "hand.raised")
                if model.metadata?.mode == "seed" {
                    Text("Bundled seed rules are installed. For wider coverage, run the filter updater and rebuild (see README).")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            if let metadata = model.metadata {
                Divider()
                Text("Rule build: \(metadata.generated_at.prefix(10)) · \(metadata.webkit_validated ? "WebKit validated" : "WebKit validation pending")")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(24)
        .frame(width: 585)
        .task { await model.refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await model.refresh() } }
        }
    }
}
