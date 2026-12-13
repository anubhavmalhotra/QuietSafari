import AppKit
import WebKit

// No public network requests. Use an in-memory page at the specified origin.
// Subresources use a private scheme so even a broken filter cannot send them
// to a real advertising service. Only the scheme in the regex is substituted.
final class FixtureResources: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        let script = Data("window.loaded.push(document.currentScript.id)".utf8)
        task.didReceive(URLResponse(url: url, mimeType: "application/javascript",
                                    expectedContentLength: script.count, textEncodingName: "utf-8"))
        task.didReceive(script)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

@main @MainActor
struct BrowserTests {
    static func main() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WKContentRuleListStore(url: root)!
        let metadata = try JSONDecoder().decode(RuleMetadata.self, from: Data(contentsOf: URL(fileURLWithPath: "App/rules-metadata.json")))
        let fullLists = metadata.categories.values.allSatisfy { ($0.rotating ?? 0) > 0 }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(FixtureResources(), forURLScheme: "qbtest")
        let sites = try SiteRules.parse(paused: "paused.example", hidden: "publisher.example##.local-ad",
                                        adsPaused: "allow-ads.example", privacyPaused: "allow-trackers.example")
        for slug in ["Ads", "Privacy"] {
            let path = "Extensions/\(slug)/blockerList.json"
            let data = try Data(contentsOf: URL(fileURLWithPath: path))
            var entries = try JSONSerialization.jsonObject(with: data) as! [[String: Any]]
            entries += sites.overlay(ads: slug == "Ads")
            let json = String(decoding: try JSONSerialization.data(withJSONObject: entries, options: .withoutEscapingSlashes), as: UTF8.self)
            let source = json.replacingOccurrences(of: "^https?://", with: "^qbtest://")
            let rules = try await store.compileContentRuleList(forIdentifier: slug, encodedContentRuleList: source)
            config.userContentController.add(rules!)
        }
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        func check(_ host: String, _ markup: String, hidden: [String], loaded: [String] = []) async throws {
            let nonce = UUID().uuidString
            web.loadHTMLString("""
                <!doctype html><meta charset="utf-8"><script>window.loaded=[]</script>
                <main id="content"><article id="story">Original article</article>
                \(markup)</main>
                <script>document.body.dataset.ready = '\(nonce)'</script>
                """, baseURL: URL(string: "http://\(host)/"))
            for _ in 0..<150 {
                try await Task.sleep(nanoseconds: 40_000_000)
                let ready = try await web.evaluateJavaScript("document.body?.dataset.ready === '\(nonce)' && document.readyState === 'complete'")
                guard ready as? Bool == true else { continue }
                let result = try await web.evaluateJavaScript("""
                    ({ hidden: Array.from(document.querySelectorAll('main [id]:not(script),main'))
                        .filter(el => getComputedStyle(el).display === 'none').map(el => el.id), loaded })
                    """) as! [String: [String]]
                guard result["hidden"]?.sorted() == hidden.sorted(), result["loaded"]?.sorted() == loaded.sorted() else {
                    throw UpdateError("\(host) expected hidden \(hidden), loaded \(loaded). Got \(result)")
                }
                print("PASS · \(host) · hidden \(hidden), loaded \(loaded)")
                return
            }
            throw UpdateError("Timed out waiting for \(host)")
        }

        let slots = """
            <aside id="slot" class="ad-slot">Ad</aside>
            <div id="normal" class="threadContainer">Discussion</div>
            <ins id="google" class="adsbygoogle">Ad</ins>
            """
        let hiddenSlots = fullLists ? ["slot", "google"] : ["google"]
        try await check("publisher.example", slots, hidden: hiddenSlots)
        try await check("github.com", slots, hidden: fullLists ? [] : ["google"])
        try await check("publisher.example", "<div id='custom' class='local-ad'>Ad</div>", hidden: ["custom"])
        try await check("www.amazon.ca", """
            <div class="s-result-item" id="paid"><span data-ad-feedback-label-id="123">Ad</span></div>
            <div class="s-result-item" id="organic">Normal result</div>
            """, hidden: ["paid"])
        try await check("www.youtube.com", """
            <ytd-rich-item-renderer id="paid"><ytd-in-feed-ad-layout-renderer>Ad</ytd-in-feed-ad-layout-renderer></ytd-rich-item-renderer>
            <ytd-rich-item-renderer id="organic">Video</ytd-rich-item-renderer>
            """, hidden: ["paid"])
        try await check("www.reddit.com", """
            <shreddit-post id="paid" is-promoted="true">Ad</shreddit-post>
            <shreddit-post id="organic" is-promoted="false">Post</shreddit-post>
            """, hidden: ["paid"])
        let products = """
            <div id="paid" data-component="product-tile"><span data-testid="sponsored-tag">Ad</span></div>
            <div id="organic" data-component="product-tile">Product</div>
            """
        try await check("stockx.com", products, hidden: fullLists ? ["paid"] : [])
        try await check("notstockx.com", products, hidden: [])
        try await check("www.yahoo.com", """
            <ul id="feed" class="cls-stream-list">
              <li id="news" class="cls-card-story">News</li>
            </ul>
            <script>document.querySelector('#feed').insertAdjacentHTML('beforeend',
              '<li id="paid"><div class="tbl-trecs-container">Ad</div></li>')</script>
            """, hidden: ["paid"])
        let requests = """
            <script id="ad" src="qbtest://securepubads.g.doubleclick.net/tag/js/gpt.js"></script>
            <script id="analytics" src="qbtest://www.google-analytics.com/g/collect"></script>
            <script id="nested" src="qbtest://cdn.attn.tv/shop/dtag.js"></script>
            <script id="checkout" src="qbtest://js.stripe.com/v3/"></script>
            <script id="login" src="qbtest://accounts.google.com/gsi/client"></script>
            <script id="player" src="qbtest://7.athwartwhoafat.com/player/www.yahoo.com/659/ad"></script>
            """
        let essential = ["checkout", "login"] + (fullLists ? [] : ["nested"])
        try await check("publisher.example", requests, hidden: [], loaded: essential)
        try await check("www.yahoo.com", requests, hidden: [], loaded: essential + ["player"])
        try await check("www.paused.example", slots + requests, hidden: [],
                        loaded: ["ad", "analytics", "nested", "checkout", "login", "player"])
        try await check("allow-ads.example", slots + requests, hidden: [],
                        loaded: essential + ["ad", "player"])
        try await check("allow-trackers.example", slots + requests, hidden: hiddenSlots,
                        loaded: ["analytics", "nested", "checkout", "login"])
        let analytics = """
            <script id="insights" src="qbtest://metrics.example/_vercel/insights/script.js"></script>
            <script id="matomo" src="qbtest://metrics.example/matomo.php?idsite=1"></script>
            <script id="ordinary" src="qbtest://metrics.example/app.js?next=/matomo.php"></script>
            """
        try await check("publisher.example", analytics, hidden: [], loaded: ["ordinary"])
        try await check("allow-trackers.example", analytics, hidden: [], loaded: ["insights", "matomo", "ordinary"])
    }
}
