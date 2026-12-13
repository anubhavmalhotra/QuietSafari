# QuietBrowse Ad Blocker for Safari

QuietBrowse is a free macOS ad blocker and optional tracker blocker from TryZeus LLC. Safari evaluates two native content-blocking lists on your Mac. Neither extension reads web pages or browsing history, and filtering continues after the dashboard quits.

## Using QuietBrowse

1. Enable **QuietBrowse Ads** and optionally **QuietBrowse Privacy** in Safari → Settings → Extensions. Refresh pages that were open before activation.
2. Use **Site rules** to pause both blockers for a domain and its subdomains, or hide a class or ID on a particular site. Use one entry per line. For example, enter `example.org##.ad-card` or `example.org###sponsor`. Paused sites take priority. If a page breaks, Safari's website settings can also turn off content blocking for that site.
3. Use **Update now** to refresh supported third-party domain filters from EasyList and EasyPrivacy. Daily checks are optional and run while the dashboard is open. **Reload** reapplies the existing files. **Restore bundled filters** keeps site preferences and disables daily checks.

## What is covered

The Ads list targets ad networks, publisher ad slots, sponsored results, feed units and selected popups. Privacy adds analytics, tracking pixels, attribution and session replay services. The Yahoo rules hide individual feed placements and allow the specific player path that caused retries. A hidden ad can still download resources. The app does not run scripts on websites. It cannot guarantee complete removal of in-stream ads, first-party sponsored content, or all YouTube and streaming ads.

The distribution includes generated Safari rules derived from EasyList and EasyPrivacy. See [attribution and licenses](Filters/SOURCES.md), [privacy](PRIVACY.md) and [support](SUPPORT.md). The converter covers a subset of filter syntax. Unsupported lines and exceptions are counted in [the build metadata](App/rules-metadata.json). Rule counts are not ad-removal percentages.

## Building in Codex or Terminal

Open this Git root as a local Codex project on a Mac. **Build** runs the tests, compiles both rule lists using WebKit, creates an Xcode Release build and checks the signed app and its ZIP. **Test** runs the rules suite and WebKit checks. The build script produces a local development archive under `Build/`. It never installs software, publishes code or uploads an App Store build.

Requirements include Xcode, macOS 13 or newer, Python 3.10+ and an Apple Development signing identity. The product defaults belong to TryZeus. For your own signed build supply your development team and a unique base identifier. The macOS app and its two extensions use the same team-prefixed app group.

```sh
./tools/build.sh
DEVELOPMENT_TEAM=YOURTEAMID ./tools/build.sh QUIET_BASE_ID=org.example.myblocker
```

To rebuild the source lists, run the commands below in order. The update downloads both feeds, validates and compiles both candidates before writing the generated outputs. The offline option reuses the cached pair. Seed-only mode builds a smaller set without in-app domain refresh.

```sh
python3 tools/update_rules.py
python3 -m unittest discover -s tests -v
./tools/test_updates.sh
./tools/build.sh
```

The Swift suite compares the refreshable domain section with the generator, tests local settings, uses WebKit to validate snapshots, simulates a partial Safari reload failure and checks recovery from damaged files. Use `./tools/test_updates.sh --online` for live feeds. The offline benchmark accepts a DuckDuckGo extension-tds.json snapshot with `python3 tools/benchmark.py path/to/extension-tds.json`. It checks synthetic third-party requests to the top 100 default-block advertising domains by prevalence. A domain can legitimately host both ads and essential services.

## Maintenance

- Build-time changes to cosmetic rules, paths, exception logic and protected services ship with app releases. Edit the local filters in Filters/ and regenerate. The project generator is tools/generate_project.py.
- In-app refresh accepts only simple network domains for a third-party-only section. It checks source, revision, size and domain syntax. Both lists must compile before the app switches the shared snapshot. It attempts to reinstate and reload the previous pair on failure.
- Check scrolling, login, checkout and playback in Safari before release. On Yahoo check feed ads, preserved stories and absence of repeated navigations or failed player requests. Test at least one cold start, a second refresh and recovery with the blocker turned off for the site.
