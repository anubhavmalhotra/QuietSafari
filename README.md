# QuietBrowse for Safari

QuietBrowse is a free macOS content blocker from TryZeus LLC. Safari runs two native rule lists on your Mac, even after you quit the dashboard. Neither extension reads page contents or browsing history.

<p align="center">
  <img src="docs/dashboard.png" width="520" alt="QuietBrowse dashboard preview with both blockers enabled, daily checks off and local site controls">
</p>

## Get started

1. Open **Safari Settings** from QuietBrowse. In Safari → Settings → Extensions, enable **QuietBrowse Ads** and optionally **QuietBrowse Privacy**.
2. Refresh any pages that were open before activation. Return to QuietBrowse to check extension status.
3. Use **Edit rules** to adjust a site. The bundled lists work offline. Updates are optional.

| Control | What it does |
| --- | --- |
| Pause both | Bypass both QuietBrowse lists on the named site and its subdomains. |
| Pause Ads | Turn off the Ads list, including custom hide rules. Keep Privacy available. |
| Pause Privacy | Turn off the Privacy list. Keep Ads available. |
| Hide items | Hide a CSS class or ID with a rule like `example.org##.ad-card` or `example.org###sponsor`. |

Enter one domain or HTTP(S) address per line in a pause tab. QuietBrowse saves just the hostname. A pause for `example.org` includes `news.example.org`. Pausing only `news.example.org` leaves `example.org` alone. To resume, remove the line, click **Apply**, and refresh the page. Pauses take priority. The two extensions can cover some of the same requests.

## What the filters cover

- **Ads** targets advertising networks, publisher ad slots, sponsored search and feed placements, and selected popups. It keeps the Yahoo player request available to avoid retries while hiding the placement.
- **Privacy** targets analytics, tracking pixels, attribution services and session replay. On shared domains, specific paths can be blocked without blocking the whole site.
- **Limits** include in-stream video ads, first-party promotions and websites that change their markup. A hidden element can still download resources. QuietBrowse runs no scripts on websites. The dashboard shows installed rule counts and extension state. It cannot count ads on your pages.

The generated lists adapt a subset of EasyList and EasyPrivacy. The [build metadata](App/rules-metadata.json) records feed revisions, hashes, rule counts and skipped lines. See [filter attribution and licenses](Filters/SOURCES.md), [privacy](PRIVACY.md) and [support](SUPPORT.md).

## Updates and recovery

**Update now** checks both feeds at easylist.to. Daily checks are off by default and run only while QuietBrowse is open. Only simple third-party domains can change through these checks. Selectors, paths and site fixes ship with app releases.

Both feeds must pass validation. If nothing changed and saved files are intact, Safari does not need to reload. For a changed pair, the app compiles both lists with WebKit before switching snapshots. If Safari rejects a reload, the app attempts to reinstate and reload the previous pair.

**Reload filters** reapplies the selected lists. The **…** menu next to **Update now** offers **Restore bundled filters**. Restoring turns off daily checks and keeps readable site rules. If a saved list fails verification, both extensions fall back to bundled rules on their next load. The dashboard offers a repair action.

## Build and test

Use Xcode and Python 3.10+ on a Mac. The deployment target is macOS 13. A fresh checkout includes both generated lists. No feed download or signing identity is needed to run the offline tests.

```sh
./tools/test.sh
./tools/build.sh
```

The Codex **Test** and **Build** actions run these same commands. Build runs the suite, signs a Release build with an Apple Development identity, and verifies the app, both extensions and the local ZIP under `Build/`. It never installs or publishes the app. The default identifiers belong to TryZeus. For your own build, supply a team and a unique base ID. The app and extensions share a team-prefixed app group.

```sh
DEVELOPMENT_TEAM=YOURTEAMID ./tools/build.sh QUIET_BASE_ID=org.example.myblocker
```

The offline suite exercises the converter, compiles the unmodified lists, and checks local pages in WKWebView. The browser tests use an in-memory resource handler and substitute the URL scheme in network filters so no test request reaches an external host. They check visibility, script delivery, exceptions and per-list pauses. The Swift update suite reconstitutes domain inputs from the bundled lists and exercises validation, migration, rollback and damaged files in temporary storage.

## Maintain the lists

Edit local filters under `Filters/`. Regenerate both lists and check native parsing against the downloaded sources.

```sh
python3 tools/update_rules.py
./tools/test_updates.sh --cached
./tools/test.sh
```

- `python3 tools/update_rules.py --offline` requires both cached feeds. Use `--seed-only` explicitly for a smaller build without in-app domain refresh.
- `./tools/test_updates.sh --online` tests the Swift downloader against live feeds.
- `python3 tools/benchmark.py path/to/extension-tds.json` replays a [DuckDuckGo snapshot](https://github.com/duckduckgo/tracker-blocklists/tree/main/web/v6) as synthetic third-party scripts. It checks the 100 most prevalent default-block advertising domains. Root-domain matches cannot measure path rules, cosmetic coverage or page breakage.
- `python3 tools/generate_project.py` reproduces the checked-in Xcode project.

Before release, test real Safari activation, a cold start, repeat refreshes, scrolling, login, checkout and playback. On Yahoo check that stories remain visible and the player avoids repeated requests. Verify that a site pause restores the affected content.
