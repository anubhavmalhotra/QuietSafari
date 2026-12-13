import AppKit

/// Safari receives a validated, declarative JSON ruleset. No URLs or browsing
/// events are requested, logged, or sent anywhere by this extension.
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let slug = Bundle.main.bundleIdentifier?.components(separatedBy: ".").last ?? ""
        guard let url = RuleStore.shared()?.verifiedRules(for: slug) ??
                Bundle.main.url(forResource: "blockerList", withExtension: "json"),
              let provider = NSItemProvider(contentsOf: url) else {
            context.cancelRequest(withError: CocoaError(.fileNoSuchFile))
            return
        }
        let item = NSExtensionItem()
        item.attachments = [provider]
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}
