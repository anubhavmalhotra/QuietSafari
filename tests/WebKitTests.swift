import AppKit
import WebKit

// No public network requests. Use an in-memory page at the specified origin.
// Subresources use a private scheme so even a broken filter cannot send them
// to a real advertising service. Only the scheme in the regex is substituted.
final class FixtureResources: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let url = task.request.url!
        let script = Data("window.loaded.push(document.currentScript.id)".utf8)
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/javascript",
                                                      "Access-Control-Allow-Origin": "*"])!)
        task.didReceive(script)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

// A fixture may be shared by several publishers using the same widget.
// The top-sites manifest is test data only, never a browsing queue.
private struct Placement: Decodable {
    let domains: [String]
    let origin: String?
    let markup: String?
    let requiresFeed: Bool?
    let tag: String?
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
        func category(_ slug: String) throws -> Data {
            let path = "Extensions/\(slug)/blockerList.json"
            var data = try Data(contentsOf: URL(fileURLWithPath: path))
            let overlay = try JSONSerialization.data(withJSONObject: sites.overlay(ads: slug == "Ads"))
            data[data.count - 1] = 44
            data.append(overlay.dropFirst())
            return data
        }
        let dataToCompile = try FilterManager.combined(ads: category("Ads"), privacy: category("Privacy"), sites: sites)
        let source = String(decoding: dataToCompile, as: UTF8.self).replacingOccurrences(of: "^https?://", with: "^qbtest://")
        let rules = try await store.compileContentRuleList(forIdentifier: "combined", encodedContentRuleList: source)
        config.userContentController.add(rules!)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 700), configuration: config)
        func check(_ host: String, _ markup: String, hidden: [String], loaded: [String] = [],
                   paired: Bool = false) async throws {
            let nonce = UUID().uuidString
            web.loadHTMLString("""
                <!doctype html><meta charset="utf-8">
                <meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' qbtest:; style-src 'unsafe-inline'; connect-src qbtest:">
                <script>window.loaded=[]</script>
                <main id="content"><article id="story">Original article</article>
                \(markup)</main>
                <script>document.body.dataset.ready = '\(nonce)'</script>
                """, baseURL: URL(string: "http://\(host)/"))
            for _ in 0..<150 {
                try await Task.sleep(nanoseconds: 40_000_000)
                let ready = try await web.evaluateJavaScript("document.body?.dataset.ready === '\(nonce)' && document.readyState === 'complete' && !window.pending")
                guard ready as? Bool == true else { continue }
                let result = try await web.evaluateJavaScript("""
                    (() => {
                        const paired = \(paired);
                        const nodes = paired
                            ? ['paid', 'organic', 'story', 'content'].map(id => document.getElementById(id))
                            : Array.from(document.querySelectorAll('main [id]:not(script),main'));
                        function hidden(node) {
                            if (!node) throw new Error('Missing fixture element');
                            for (let p = node; p; p = p.parentElement)
                                if (getComputedStyle(p).display === 'none') return true;
                            return false;
                        }
                        return { hidden: nodes.filter(hidden).map(el => el.id), loaded };
                    })()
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
            <ytd-rich-item-renderer id="promo"><div><ytd-promoted-video-renderer>Ad</ytd-promoted-video-renderer></div></ytd-rich-item-renderer>
            <ytd-rich-item-renderer id="organic">Video</ytd-rich-item-renderer>
            """, hidden: ["paid", "promo"])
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

        let watch = """
            <div id="masthead"><button id="search">Search</button></div><div id="masthead-ad"></div>
            <ytd-search-pyv-renderer id="promoted"></ytd-search-pyv-renderer>
            <ytd-video-renderer id="result"></ytd-video-renderer>
            <div id="player-ads"></div><ytd-companion-slot-renderer id="companion"></ytd-companion-slot-renderer>
            <div id="movie_player">
              <video id="video" controls></video><div class="ytp-ad-image-overlay" id="image"></div>
              <div class="ytp-ad-overlay-slot" id="display"></div>
              <div class="ytp-ad-overlay-slot" id="controls"><button id="skip" class="ytp-ad-skip-button-modern">Skip</button></div>
              <button id="captions" class="ytp-subtitles-button"></button>
            </div>
            """
        try await check("www.youtube.com", watch, hidden: ["masthead-ad", "promoted", "player-ads", "companion", "image", "display"])
        try await check("notyoutube.com", watch, hidden: [])
        try await check("www.youtube-nocookie.com", watch, hidden: ["image", "display"])
        try await check("www.youtube.com", """
            <div id="shorts-inner-container">
              <div id="playing" class="ytd-shorts"><div class="ytd-reel-video-renderer">
                <video id="clip" controls></video><ytd-ad-slot-renderer></ytd-ad-slot-renderer>
                <button id="next">Next</button>
              </div></div>
              <div id="organic" class="ytd-shorts"><div class="ytd-reel-video-renderer"></div></div>
            </div>
            <script>
              window.addEventListener('load', () => document.getElementById('shorts-inner-container')
                .insertAdjacentHTML('beforeend', '<div id="paid" class="ytd-shorts"><div class="ytd-reel-video-renderer"><ytd-ad-slot-renderer></ytd-ad-slot-renderer></div></div>'))
            </script>
            """, hidden: ["paid"])
        try await check("m.youtube.com", """
            <lazy-list><ad-slot-renderer id="ad"></ad-slot-renderer></lazy-list>
            <ytm-rich-item-renderer id="paid"><ad-slot-renderer></ad-slot-renderer></ytm-rich-item-renderer>
            <ytm-rich-item-renderer id="organic"></ytm-rich-item-renderer>
            <ytm-companion-slot id="sponsor" data-content-type="ad"><ytm-companion-ad-renderer></ytm-companion-ad-renderer></ytm-companion-slot>
            <ytm-companion-slot id="playlist" data-content-type="playlist"></ytm-companion-slot>
            """, hidden: ["ad", "paid", "sponsor"])
        try await check("www.youtube.com", """
            <script id="break" src="qbtest://www.youtube.com/youtubei/v1/player/ad_break?key=test"></script>
            <script id="midroll" src="qbtest://www.youtube.com/get_midroll_info?video=test"></script>
            <script id="api" src="qbtest://youtubei.googleapis.com/youtubei/v1/player/ad_break"></script>
            <script id="embed" src="qbtest://www.youtube-nocookie.com/youtubei/v1/player/ad_break"></script>
            <script id="player" src="qbtest://www.youtube.com/youtubei/v1/player?key=test"></script>
            <script id="watch" src="qbtest://www.youtube.com/watch?v=test"></script>
            <script id="next" src="qbtest://www.youtube.com/youtubei/v1/next"></script>
            <script id="captions" src="qbtest://www.youtube.com/api/timedtext?lang=en"></script>
            <script id="video" src="qbtest://rr1.googlevideo.com/videoplayback?id=test"></script>
            """, hidden: [], loaded: ["player", "watch", "next", "captions", "video"])
        // Exercise the actual raw request type used by player APIs. Confirm
        // every path reaches the local handler when the lists are paused.
        let playerAPI = """
            <script>
              const endpoints = {
                adBreak: 'youtubei/v1/player/ad_break?key=fixture',
                event: 'youtubei/v1/log_event?alt=json',
                stats: 'api/stats/qoe?event=fixture',
                player: 'youtubei/v1/player?key=fixture',
                captions: 'api/timedtext?lang=en',
                next: 'youtubei/v1/next'
              }
              window.pending = Object.keys(endpoints).length
              for (const [id, path] of Object.entries(endpoints)) {
                const request = new XMLHttpRequest()
                request.open('GET', 'qbtest://www.youtube.com/' + path)
                request.onload = () => window.loaded.push(id)
                request.onloadend = () => window.pending--
                request.send()
              }
            </script>
            """
        let playback = ["player", "captions", "next"]
        try await check("www.youtube.com", playerAPI, hidden: [], loaded: playback)
        try await check("paused.example", playerAPI, hidden: [], loaded: playback + ["adBreak", "event", "stats"])
        try await check("allow-ads.example", playerAPI, hidden: [], loaded: playback + ["adBreak"])
        try await check("allow-trackers.example", playerAPI, hidden: [], loaded: playback + ["event", "stats"])

        let data = try Data(contentsOf: URL(fileURLWithPath: "tests/top-sites.json"))
        let fixtures = try JSONDecoder().decode([Placement].self, from: data)
        var tested = Set<String>(), pairs = 0, tags = 0
        for fixture in fixtures {
            for domain in fixture.domains {
                let host = fixture.origin ?? domain
                guard tested.insert(domain).inserted, host == domain || host.hasSuffix("." + domain) else {
                    throw UpdateError("Invalid or duplicate site fixture \(domain)")
                }
                let pair = fixture.markup != nil && (fixture.requiresFeed != true || fullLists)
                var page = """
                    <script id="auction" src="qbtest://securepubads.g.doubleclick.net/gampad/ads?iu=/test"></script>
                    <script id="gpt" src="qbtest://securepubads.g.doubleclick.net/tag/js/gpt.js"></script>
                    <script id="adsense" src="qbtest://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js"></script>
                    <script id="amazon" src="qbtest://c.amazon-adsystem.com/aax2/apstag.js"></script>
                    <script id="tracker" src="qbtest://www.google-analytics.com/g/collect"></script>
                    <script id="app" src="qbtest://\(host)/assets/app.js"></script>
                    """
                if let tag = fixture.tag {
                    page += "<script id='tag' src='qbtest://\(tag)'></script>"
                    tags += 1
                }
                if pair, let markup = fixture.markup {
                    page += markup
                    pairs += 1
                }
                // EasyList permits the GPT bootstrap on weather.com for compatibility.
                // The actual ad auction must still be blocked on every origin.
                let scripts = fullLists && domain == "weather.com" ? ["app", "gpt"] : ["app"]
                try await check(host, page, hidden: pair ? ["paid"] : [], loaded: scripts, paired: pair)
            }
        }
        guard tested.count == 100, pairs >= (fullLists ? 61 : 52), tags >= 17 else {
            throw UpdateError("Incomplete top site coverage")
        }
        print("PASS · \(tested.count) sites · 3 ad networks and 1 tracker per site · \(tags) extra requests · \(pairs) placement pairs")
    }
}
