import AppKit
import WebKit

// Offline, synthetic DOM work only. No real websites or persistent store.
// Alternate which case goes first, discard warm-up and verify CSS actually
// switched on each navigation. The one control ad is outside the timed loop.
@main @MainActor
struct PageBenchmark {
    enum Failure: Error { case wrongFilterState, timedOut }

    static func main() async throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WKContentRuleListStore(url: root)!
        let ads = try String(contentsOfFile: "Extensions/Ads/blockerList.json", encoding: .utf8)
        let privacy = try String(contentsOfFile: "Extensions/Privacy/blockerList.json", encoding: .utf8)
        let json = String(ads.dropLast()) + "," + String(privacy.dropFirst())
        let list = try await store.compileContentRuleList(forIdentifier: "combined", encodedContentRuleList: json)!
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 800), configuration: config)

        func sample(_ enabled: Bool, youtube: Bool) async throws -> Double {
            let controller = config.userContentController
            controller.removeAllContentRuleLists()
            if enabled { controller.add(list) }
            let marker = UUID().uuidString
            let control = youtube
                ? "<ytd-rich-item-renderer id='control'><ytd-ad-slot-renderer>Test</ytd-ad-slot-renderer></ytd-rich-item-renderer>"
                : "<ins id='control' class='adsbygoogle'>Test</ins>"
            let row = youtube
                ? "<ytd-rich-item-renderer><ytd-thumbnail>Cover</ytd-thumbnail><h3>Video</h3><a>Channel</a></ytd-rich-item-renderer>"
                : "<article class=card><header>Title</header><p>Article</p><aside>More</aside></article>"
            let page = """
            <!doctype html><meta charset="utf-8">
            <style>ytd-rich-item-renderer { display:block }</style>
            \(control)<main></main>
            <script>
              const feed = document.querySelector('main')
              const row = '\(row)'
              const batch = row.repeat(100)
              const filtered = getComputedStyle(document.querySelector('#control')).display === 'none'
              const start = performance.now()
              for (let i = 0; i < 10; ++i) {
                  feed.insertAdjacentHTML('beforeend', batch)
                  if (!feed.offsetHeight) throw Error('Invisible feed')
              }
              window.measurement = { id: '\(marker)', filtered, ms: performance.now() - start }
            </script>
            """
            web.loadHTMLString(page, baseURL: URL(string: youtube ? "https://www.youtube.com/" : "https://publisher.example/"))
            for _ in 0..<200 {
                try await Task.sleep(nanoseconds: 20_000_000)
                let result = try await web.evaluateJavaScript("window.measurement || {}")
                guard let sample = result as? [String: Any], sample["id"] as? String == marker else { continue }
                guard sample["filtered"] as? Bool == enabled, let ms = sample["ms"] as? Double else {
                    throw Failure.wrongFilterState
                }
                return ms
            }
            throw Failure.timedOut
        }
        for youtube in [false, true] {
            var results = [false: [Double](), true: [Double]()]
            for i in 0...15 {
                for enabled in [i.isMultiple(of: 2), !i.isMultiple(of: 2)] {
                    let ms = try await sample(enabled, youtube: youtube)
                    if i > 0 { results[enabled]!.append(ms) }
                }
            }
            print(youtube ? "Simulated YouTube feed" : "Article feed")
            for enabled in [false, true] {
                let median = results[enabled]!.sorted()[7]
                print(String(format: "Median of 15 local pages · 1,000 cards, 10 layouts · filters %@ · %.2f ms",
                             enabled ? "on" : "off", median))
            }
        }
    }
}
