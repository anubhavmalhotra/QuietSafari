# QuietBrowse for Safari

QuietBrowse is a free macOS content blocker from TryZeus LLC. Safari runs two native rule lists on your Mac, even after you quit the dashboard. Neither extension reads page contents or browsing history. The dashboard and both extensions have no network permissions, activity logs or telemetry.

<p align="center">
  <img src="docs/dashboard.png" width="520" alt="QuietBrowse dashboard preview with both blockers enabled and local filter imports">
</p>

## Get started

1. Open **Safari Settings** from QuietBrowse. In Safari → Settings → Extensions, enable **QuietBrowse Privacy** and **QuietBrowse Ads**. Privacy must be on for tracker and cookie protection.
2. Refresh any pages that were open before activation. Return to QuietBrowse to check extension status.
3. Use **Edit rules** to adjust a site. The bundled lists work offline. You can quit the dashboard.

| Control | What it does |
| --- | --- |
| Pause both | Bypass both QuietBrowse lists on the named site and its subdomains. |
| Pause Ads | Turn off the Ads list, including custom hide rules. Keep Privacy available. |
| Pause Privacy | Turn off the Privacy list. Keep Ads available. |
| Hide items | Hide a CSS class or ID with a rule like `example.org##.ad-card` or `example.org###sponsor`. |

Enter one domain or HTTP(S) address per line in a pause tab. QuietBrowse saves just the hostname. A pause for `example.org` includes `news.example.org`. Pausing only `news.example.org` leaves `example.org` alone. To resume, remove the line, click **Apply**, and refresh the page. Pauses take priority. The two extensions can cover some of the same requests.

## What the filters cover

- **Ads** targets advertising networks, publisher ad slots, sponsored search and feed placements, and selected popups. It keeps the Yahoo player request available to avoid retries while hiding the placement.
- **Privacy** targets analytics, tracking pixels, attribution services and session replay. It blocks pings, strips cookies from third-party requests and targets selected first-party measurement paths. This can affect embedded sign-in or checkout widgets. Use **Pause Privacy** on affected sites if needed.
- **Limits** include in-stream video ads, first-party promotions and websites that change their markup. A hidden element can still download resources. QuietBrowse runs no scripts on websites. The dashboard shows installed rule counts and extension state. It cannot count ads on your pages or prevent every form of tracking. Signed-in accounts, server-side activity and fingerprinting can still identify you.

The generated lists adapt a subset of EasyList and EasyPrivacy. The [build metadata](App/rules-metadata.json) records feed revisions, hashes, rule counts and skipped lines. See [filter attribution and licenses](Filters/SOURCES.md), [privacy](PRIVACY.md) and [support](SUPPORT.md).

### YouTube and other popular sites

Build 14 adds [site-specific rules](Filters/top-sites.txt) for YouTube, search engines, shopping results, social feeds and publishers. YouTube rules target ad-break requests, promoted cards, display overlays and marked Shorts slots while keeping playback and skip controls available. Ads delivered inside a video stream can still play.

The [top 100 report](docs/top-sites.md) covers network checks on 100 simulated origins, paired ad and regular-content examples on 61 of them, public page samples and live playback checks. The app never loads test pages.

## Offline updates and recovery

Build 13 removes automatic checks and in-app downloads. For optional domain updates, select **Import…** and choose local copies of `easylist.txt` and `easyprivacy.txt` together. Use trusted sources. The app validates the file format, titles, revisions, size and domains. It cannot authenticate who supplied the text. Only simple third-party domain rules can change through imports. Selectors, paths, cookie rules and site fixes ship with app releases.

The app checks both lists before switching snapshots. New rule bases are compiled in WebKit. A site edit reuses the verified base, compiles the local changes and reloads only affected extensions. If Safari rejects a change, the app attempts to reinstate and reload the previous pair.

**Reload filters** reapplies the selected lists. Use **…** beside **Import…** to restore the bundled lists and keep readable site rules. When saved rules fail verification, both extensions fall back to their bundled lists on their next load.

## Build and test

Use Xcode and Python 3.10+ on a Mac. The deployment target is macOS 13. A fresh checkout includes both generated lists. No feed download or signing identity is needed to run the offline tests.

```sh
./tools/test.sh
./tools/build.sh
```

The Codex **Test** and **Build** actions run these same commands. Build runs the suite, signs a Release build with an Apple Development identity, and verifies the app, both extensions and the local ZIP under `Build/`. Build checks signed network permissions for every architecture and verifies privacy manifests. It never installs or publishes the app. The default identifiers belong to TryZeus. For your own build, supply a team and a unique base ID. The app and extensions share a team-prefixed app group.

```sh
DEVELOPMENT_TEAM=YOURTEAMID ./tools/build.sh QUIET_BASE_ID=org.example.myblocker
```

The offline suite exercises the converter, compiles the unmodified lists, and checks local pages in WKWebView. The browser tests use an in-memory resource handler and substitute the URL scheme in network filters so no test request reaches an external host. They check visibility, script delivery, exceptions and per-list pauses. The Swift update suite reconstitutes domain inputs from the bundled lists and exercises validation, migration, rollback and damaged files in temporary storage.

## Measure performance locally

```sh
./tools/benchmark_app.sh --webkit
./tools/benchmark_app.sh --pages
```

The first command measures five site edits after a warm-up, integrity checks and a separate WebKit preflight. It reports peak process memory using macOS time. Safari’s own extension reload is outside this timing. The second command alternates both lists on and off in a temporary WKWebView. It measures article and YouTube feeds with 1,000 synthetic cards and 10 layout passes over 15 samples per case. It checks an ad element to confirm each switch. No browser history, external requests or live page data are involved.

## Maintain the lists

Edit local filters under `Filters/`. Place both source files in `Filters/cache/` and run the offline commands below. Only the separate developer command `python3 tools/update_rules.py --download` fetches public sources from easylist.to. The provider sees that connection. The tool is excluded from the app.

```sh
python3 tools/update_rules.py --offline
./tools/test_updates.sh --cached
./tools/test.sh
```

- `python3 tools/update_rules.py --offline` requires both cached feeds. Use `--seed-only` explicitly for a smaller build without domain imports.
- `python3 tools/benchmark.py path/to/extension-tds.json` replays a [DuckDuckGo snapshot](https://github.com/duckduckgo/tracker-blocklists/tree/main/web/v6) as synthetic third-party scripts. It checks the 100 most prevalent default-block advertising domains. Root-domain matches cannot measure path rules, cosmetic coverage or page breakage.
- `python3 tools/generate_project.py` reproduces the checked-in Xcode project.

Before release, test real Safari activation, a cold start, repeat refreshes, scrolling, login, checkout and playback. On Yahoo check that stories remain visible and the player avoids repeated requests. Verify that a site pause restores the affected content.
