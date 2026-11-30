# QuietBrowse Ad Blocker

QuietBrowse is an open-source ad blocker for Safari on Mac, marketed by TryZeus LLC. It blocks common ad networks and sponsored placements, with optional tracker blocking. Filtering runs locally through Safari's native content blockers. The app shows extension status and can reload the bundled rules.

## Installation

The planned Mac App Store release is a single app with both Safari extensions bundled. After installation, enable **QuietBrowse Ads** and optionally **QuietBrowse Privacy** in Safari → Settings → Extensions, then reload open pages. Safari keeps filtering when the app is closed. The app has no separate installer, login item, or background helper.

## Build from source on Mac

Requirements: macOS 13 or newer, a compatible Safari version, Xcode (16 or newer recommended), and Python 3.10+ for the optional updater. This distribution contains source and a pre-generated Xcode project, not a signed app.

1. Clone this repository or extract the source ZIP, then open Terminal in the project folder.
2. **Recommended for broad coverage:** `python3 tools/update_rules.py`. This downloads EasyList and EasyPrivacy, converts the supported subset, and uses the Mac's WebKit compiler to check both lists before writing them. If the download or compilation fails, the bundled rules remain usable. To validate just the starter lists, run `python3 tools/update_rules.py --seed-only` instead.
3. Run `python3 -m unittest discover -s tests -v`.
4. Open `QuietBrowse.xcodeproj` in Xcode. Choose the `QuietBrowse` scheme and `My Mac` destination.
5. In Signing & Capabilities, choose your development team for **all three targets**. If necessary, change the app's example bundle ID and ensure both extension IDs are the new app ID followed by `.ads` and `.privacy`. Build and run (Cmd-R). A locally signed development build may be sufficient; distribution requires the appropriate Apple signing and notarization or App Store setup.
6. Open Safari → Settings → Extensions and enable **QuietBrowse Ads** and, optionally, **QuietBrowse Privacy**. Reload the pages you're testing. If the extensions do not appear, check that the app launches and its two `.appex` bundles are embedded in `Contents/PlugIns`, then check signing and Safari's extension settings.

## Coverage

The independently curated seed contains Google/DoubleClick, Amazon Ads, Microsoft/Yahoo, Meta Pixel, X/Twitter, LinkedIn, TikTok, Reddit, Criteo, Taboola, Outbrain, major exchanges, native recommendation widgets, video advertising networks, common pop-under providers, and some site-specific ad placeholders. Optional privacy rules cover Google Analytics, Meta Pixel, Hotjar, Mixpanel, Segment, Amplitude, session replay and other tracking services. These are targets, not a measured detection rate. Downloaded upstream rules substantially extend the candidate coverage, but the converter intentionally supports only a subset of ABP syntax; actual resulting counts are in `App/rules-metadata.json`.

Native declarative filtering blocks known requests and hides matching elements. It cannot reliably remove first-party video ads inserted in the stream, server-rendered sponsored posts, or ads sharing normal content endpoints. **YouTube, Twitch, Instagram, Facebook, X and streaming-service ad removal is not guaranteed.** YouTube and Reddit have selected endpoint/element rules; Amazon and Google have selected sponsored-result hiding rules. No bypass of anti-adblock systems, popup-blocker replacement, or in-app system-wide filtering is implemented. Safari websites only; this project is macOS-only.

## Updating and customizing

- `python3 tools/update_rules.py` fetches both lists over HTTPS, records SHA-256 and source/license metadata, and compiles a conservative subset. On macOS it runs `tools/validate.swift` using WebKit. No runtime list fetching or browsing telemetry occurs.
- `python3 tools/update_rules.py --offline` reuses locally cached upstream lists if present, otherwise falls back to seeds; `--seed-only` always uses seeds and custom rules. `--skip-webkit-validation` is for development only.
- Rebuild and relaunch the app after an update (the rules are bundled), then choose Reload active rules. There is no in-app automatic update feature.
- Add custom rules in `Filters/custom-ads.txt` or `Filters/custom-privacy.txt`; add domains to `Filters/allowlist.txt` to disable both rule sets on those sites. Rebuild after editing. For an immediate per-site exception use Safari's Settings for This Website → Enable content blockers (turn off). Safari may apply that choice to other content blockers, too.
- The converter supports host-anchored network patterns, simple paths/wildcards, selected resource/domain modifiers, basic exceptions and a narrow set of site-specific CSS selectors. Unsupported upstream filters are skipped and counted; unsupported custom filters cause the update to fail rather than broaden silently. Unsupported generic exceptions and advanced adblock syntax mean that the converted upstream list is not fully equivalent to EasyList. Website breakage can still occur; disable the optional privacy extension or allowlist the site if needed. The rule cap is 145,000 per extension. No silent truncation.

## Testing

- `python3 -m unittest discover -s tests -v` checks host boundaries, major networks, benign endpoints, exception order, domain scoping, cosmetic rules, duplicates, unsupported syntax, and rule counts. The Yahoo homepage test checks the domain scope of the banner and sponsored-card rules.
- On a Mac: `xcrun swift tools/validate.swift Extensions/Ads/blockerList.json Extensions/Privacy/blockerList.json` compiles the actual rule lists with WebKit.
- Local cosmetic smoke test: from the project folder, run `python3 -m http.server 8765 --bind 127.0.0.1`, then open `http://127.0.0.1:8765/tests/fixture.html` in Safari. With Ads enabled, the two mock ad boxes should disappear, and the normal content should remain. Disable content blockers for the site and reload; the boxes should return. This fixture never contacts real ad networks.
- For network smoke tests, compare actual resource loads in Safari Web Inspector on ordinary websites before/after enabling the blocker. Test sign-in, payments, streaming, and normal navigation as regression checks.

The bundled rules passed all 12 Python tests and compiled in WebKit. A development-signed build reloaded both extensions in Safari 27.2. Live checks confirmed that Safari blocked a DoubleClick ad iframe and a Google Tag Manager script, and that the large Yahoo homepage banner disappeared after adding site-specific rules. The bundled JSON contains the starter rules. Both macOS extension targets link AppKit, which Safari needs to start the extensions and request their rules.

## Design and sources

- `App/`: SwiftUI app and rules metadata.
- `Extensions/`: Ads and Privacy extension resources; shared request handler.
- `Filters/`: Seed rules, optional upstream sources, customization and allowlist.
- `tools/`: Rules compiler, WebKit validator, and reproducible Xcode project generator.
- `tests/`: Portable regression checks and local fixture.

Apple native Content Blocker API: https://developer.apple.com/documentation/safariservices/creating-a-content-blocker ; WebKit rules reference: https://webkit.org/blog/3476/content-blockers-first-look/ . EasyList and EasyPrivacy attribution and license terms are described in `Filters/SOURCES.md`. The app and independent seed rules are MIT licensed; upstream-derived data retains its upstream license. `tools/generate_project.py` recreates the project with example bundle IDs (regeneration overwrites project settings).
