import SwiftUI
import Combine

struct Dashboard: View {
    @StateObject private var model = DashboardModel()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("dailyDomainChecks") private var daily = false
    private let clock = Timer.publish(every: 3600, on: .main, in: .common).autoconnect()

    var body: some View {
        DashboardContent(model: model, daily: $daily)
            .task { await model.refresh() }
            .onChange(of: scenePhase) { phase in if phase == .active { Task { await model.refresh() } } }
            .onReceive(clock) { _ in if daily { Task { await model.refresh() } } }
            .onChange(of: daily) { value in if value { Task { await model.refresh() } } }
            .sheet(isPresented: $model.editing) { SiteEditor(model: model) }
            .sheet(isPresented: $model.notices) { LicenseView() }
            .alert("Restore bundled filters?", isPresented: $model.restore) {
                Button("Restore", role: .destructive) { Task { await model.apply(.reset) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(model.unreadable
                     ? "The saved settings are unreadable and will be replaced. Daily checks will turn off."
                     : "Your site rules stay in place. Daily domain checks will turn off.")
            }
    }
}

struct DashboardContent: View {
    @ObservedObject var model: DashboardModel
    @Binding var daily: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ProtectionHeader(model: model)
            VStack(spacing: 0) {
                ForEach(Blocker.all) { blocker in
                    blockerRow(blocker)
                    Divider().padding(.leading, 56)
                }
                HStack {
                    Button { model.openSettings() } label: {
                        Label("Safari Settings", systemImage: "safari")
                    }.buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Refresh status") { Task { await model.refresh() } }
                        .keyboardShortcut("r")
                    Button("Reload filters") { Task { await model.reload() } }
                        .disabled(model.enabled == 0 || model.needsRepair)
                }.padding(14)
            }.panel()
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    symbol("globe", .teal)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Site rules").font(.headline)
                        Text(siteSummary).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Edit rules…") { model.editing = true }
                        .disabled(model.manager == nil || model.needsRepair)
                }.padding(14)
                Divider().padding(.leading, 56)
                if model.needsRepair {
                    HStack {
                        Label("Saved filters need repair. Restore the bundled lists to continue.", systemImage: "exclamationmark.triangle")
                        Spacer()
                        Button("Restore…") { model.restore = true }
                    }.padding(14)
                } else if model.supportsUpdates {
                    updates
                } else {
                    Text("Using bundled filters. Updates require full lists and shared app storage.")
                        .font(.callout).foregroundStyle(.secondary).padding(14)
                }
            }.panel()
            if let message = model.message {
                HStack(spacing: 8) {
                    if model.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: model.failure ? "exclamationmark.triangle.fill" : "info.circle")
                            .foregroundStyle(model.failure ? .orange : .secondary)
                    }
                    Text(message).font(.callout).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if !model.busy {
                        Button { model.message = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).accessibilityLabel("Dismiss message")
                    }
                }.padding(.horizontal, 4)
            }
            HStack {
                Label("No browsing history or telemetry", systemImage: "hand.raised")
                Spacer()
                Button("Sources and licenses") { model.notices = true }.buttonStyle(.link)
            }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 4)
        }
        .padding(20).frame(width: 590)
        .disabled(model.busy)
    }

    private var siteSummary: String {
        let sites = model.sites
        if model.manager == nil { return "Shared storage unavailable" }
        if model.unreadable { return "Saved settings are unreadable" }
        if sites.pausedCount == 0 && sites.hidden.isEmpty { return "Pause a blocker or hide an item on a website." }
        let paused = sites.pausedCount == 1 ? "1 site with pauses" : "\(sites.pausedCount) sites with pauses"
        let hidden = sites.hidden.count == 1 ? "1 hide rule" : "\(sites.hidden.count) hide rules"
        return "\(paused) · \(hidden)"
    }

    private func symbol(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 16, weight: .medium))
            .foregroundStyle(color).frame(width: 32, height: 32)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            .accessibilityHidden(true)
    }

    private func blockerRow(_ blocker: Blocker) -> some View {
        let ads = blocker.id == "ads"
        let live = model.needsRepair ? nil : model.current?.lists[blocker.id]
        let base = model.metadata?.categories[blocker.id]
        return HStack(spacing: 12) {
            symbol(blocker.icon, ads ? .blue : .indigo)
            VStack(alignment: .leading, spacing: 3) {
                Text(blocker.title).font(.headline)
                if let base {
                    let name = base.source.name == "easylist" ? "EasyList" :
                        (base.source.name == "easyprivacy" ? "EasyPrivacy" : base.source.name)
                    Text("\((live?.count ?? base.rules).formatted()) rules · \(name)")
                        .font(.callout).foregroundStyle(.secondary)
                        .help("Domain list revision \(String(live?.version ?? base.version ?? 0))")
                }
                if let error = model.errors[blocker.id] {
                    Text(error).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer()
            if let enabled = model.status[blocker.id] {
                Label(enabled ? "Enabled" : "Off", systemImage: enabled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(enabled ? Color.green : Color.secondary).fontWeight(.medium)
            } else {
                Text(model.errors[blocker.id] == nil ? "Checking…" : "Unknown").foregroundStyle(.secondary)
            }
        }.padding(14).accessibilityElement(children: .combine)
    }

    private var updates: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                symbol("arrow.triangle.2.circlepath", .teal)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Domain updates").font(.headline)
                    if let date = model.lastCheck {
                        Text("Checked \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("Using bundled domains").font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Update now") { Task { await model.apply(.refresh) } }
                Menu {
                    Button("Restore bundled filters…") { model.restore = true }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("More filter options").help("Restore bundled filters")
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Check daily while the app is open")
                    Text("Updates contact easylist.to. Site rules stay on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Daily checks", isOn: $daily).labelsHidden().toggleStyle(.switch).controlSize(.small)
            }.padding(.leading, 44)
        }.padding(14)
    }
}

private extension View {
    func panel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        return background(Color(nsColor: .controlBackgroundColor), in: shape)
            .overlay(shape.stroke(.primary.opacity(0.08), lineWidth: 1))
    }
}

private struct ProtectionHeader: View {
    @ObservedObject var model: DashboardModel

    private var summary: (String, String) {
        if model.needsRepair { return ("Filters need attention", "Saved site rules may be unavailable until you restore filters.") }
        if !model.errors.isEmpty { return ("Check Safari settings", "Safari couldn’t confirm the status of both extensions.") }
        if model.status.count < 2 { return ("Checking protection…", "Reading extension settings from Safari.") }
        if model.enabled == 2 { return ("Both blockers are on", "Safari keeps filtering after you quit QuietBrowse.") }
        if model.enabled == 0 { return ("Set up protection", "Enable QuietBrowse in Safari Settings → Extensions.") }
        if model.status["ads"] == true { return ("Ad blocking is on", "Enable Privacy in Safari for extra tracker protection.") }
        return ("Privacy is on", "Enable Ads in Safari to block ads and hide sponsored items.")
    }

    var body: some View {
        let mint = Color(red: 0.41, green: 0.97, blue: 0.84)
        HStack(spacing: 18) {
            // The shield and Q follow the app icon at any display scale.
            Path { p in
                p.move(to: .init(x: 28, y: 3))
                p.addQuadCurve(to: .init(x: 52, y: 11), control: .init(x: 38, y: 9))
                p.addLine(to: .init(x: 52, y: 28))
                p.addQuadCurve(to: .init(x: 28, y: 59), control: .init(x: 52, y: 48))
                p.addQuadCurve(to: .init(x: 4, y: 28), control: .init(x: 4, y: 48))
                p.addLine(to: .init(x: 4, y: 11))
                p.addQuadCurve(to: .init(x: 28, y: 3), control: .init(x: 18, y: 9))
                p.closeSubpath()
                p.move(to: .init(x: 35, y: 40))
                p.addLine(to: .init(x: 51, y: 56))
            }.stroke(mint, style: .init(lineWidth: 5, lineCap: .square, lineJoin: .round))
                .frame(width: 56, height: 62).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(summary.0).font(.system(size: 23, weight: .semibold, design: .rounded))
                Text(summary.1).foregroundStyle(.white.opacity(0.86)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white).padding(22)
        .background {
            LinearGradient(colors: [Color(red: 0.04, green: 0.08, blue: 0.22),
                                    Color(red: 0.08, green: 0.17, blue: 0.33),
                                    Color(red: 0.07, green: 0.30, blue: 0.38)],
                           startPoint: .leading, endPoint: .trailing)
                .overlay {
                    Canvas { context, size in
                        for index in 0..<18 {
                            let radius = CGFloat(54 + index * 6)
                            let rect = CGRect(x: size.width + 30 - radius, y: -radius + 14,
                                              width: radius * 2, height: radius * 2)
                            context.stroke(Path(ellipseIn: rect), with: .color(mint.opacity(0.16)), lineWidth: 0.8)
                        }
                    }
                }
        }.clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
    }
}

struct SiteEditor: View {
    private enum Section: String, CaseIterable {
        case both = "Pause both", ads = "Pause Ads", privacy = "Pause Privacy", hide = "Hide items"

        var hint: String {
            switch self {
            case .both: return "Pause both extensions for these domains and their subdomains."
            case .ads: return "Pause ad blocking and item hiding. Privacy can keep filtering."
            case .privacy: return "Pause tracker blocking. Ads can keep filtering."
            case .hide: return "Hide a CSS class or ID on one site using the Ads extension."
            }
        }
    }

    @ObservedObject var model: DashboardModel
    @Environment(\.dismiss) private var dismiss
    @State private var section = Section.both
    @State private var fields: [Section: String] = [:]
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Site rules").font(.title2.bold())
            Picker("Rule type", selection: $section) {
                ForEach(Section.allCases, id: \.self) { option in
                    let count = fields[option, default: ""].split(whereSeparator: \.isNewline).count
                    Text(count == 0 ? option.rawValue : "\(option.rawValue) (\(count))").tag(option)
                }
            }.pickerStyle(.segmented).labelsHidden()
            VStack(alignment: .leading, spacing: 5) {
                Text(section.hint).font(.headline)
                Text(section == .hide
                     ? "One per line, like example.org##.ad-card or example.org###sponsor"
                     : "One domain or web address per line. Only the domain is saved.")
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: binding(for: section))
                .font(.body.monospaced()).autocorrectionDisabled().scrollContentBackground(.hidden)
                .padding(10).background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.15)))
                .frame(height: 175).accessibilityLabel(section.rawValue).id(section)
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if model.busy {
                    ProgressView().controlSize(.small)
                    Text(model.message ?? "Saving…").font(.callout)
                } else {
                    Text("Pauses take priority over hide rules.").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 560).disabled(model.busy)
        .interactiveDismissDisabled(model.busy)
        .onAppear {
            let sites = model.sites
            fields = [.both: sites.paused, .ads: sites.adsPaused, .privacy: sites.privacyPaused, .hide: sites.hidden]
                .mapValues { $0.joined(separator: "\n") }
        }
    }

    private func binding(for tab: Section) -> Binding<String> {
        Binding(get: { fields[tab] ?? "" }, set: { fields[tab] = $0; error = nil })
    }

    private func save() {
        do {
            let sites = try SiteRules.parse(paused: fields[.both] ?? "", hidden: fields[.hide] ?? "",
                                            adsPaused: fields[.ads] ?? "", privacyPaused: fields[.privacy] ?? "",
                                            allowURLs: true)
            error = nil
            if sites == model.sites { dismiss(); return }
            Task {
                if await model.apply(.settings, sites: sites) { dismiss() }
                else { error = model.message ?? "Could not save. Try again." }
            }
        } catch { self.error = error.localizedDescription }
    }
}

private struct LicenseView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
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
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width: 550, height: 410)
    }
}
