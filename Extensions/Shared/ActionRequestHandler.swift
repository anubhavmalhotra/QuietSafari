import AppKit
import OSLog

/// Safari receives a bundled, declarative JSON ruleset. No URLs or browsing
/// events are requested, logged, or sent anywhere by this extension.
final class ActionRequestHandler: NSObject, NSExtensionRequestHandling {
    private let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "QuietBrowse",
        category: "ContentBlocker"
    )

    func beginRequest(with context: NSExtensionContext) {
        guard let url = Bundle.main.url(forResource: "blockerList", withExtension: "json"),
              let provider = NSItemProvider(contentsOf: url) else {
            logger.error("Could not attach bundled content-blocking rules")
            context.cancelRequest(withError: CocoaError(.fileNoSuchFile))
            return
        }
        let item = NSExtensionItem()
        item.attachments = [provider]
        let identifier = Bundle.main.bundleIdentifier ?? "unknown"
        logger.notice("\(identifier, privacy: .public) supplying bundled rules to Safari")
        context.completeRequest(returningItems: [item], completionHandler: nil)
    }
}
