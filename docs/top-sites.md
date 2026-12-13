# Top 100 site checks

QuietBrowse 1.0 builds 14 and 15, tested 13 December 2026. Build 15 combines both sets of rules into one extension. The offline checks and performance benchmark were rerun with the combined list. The live and saved-page comparisons below used build 14.

The [test manifest](../tests/top-sites.json) groups domains from [Similarweb's November 2026 worldwide ranking](https://www.similarweb.com/blog/research/market-research/most-visited-websites/) by the placements they share. The test runner uses an in-memory page for each domain. The app does not visit these sites, ship the test manifest, or collect browsing results.

## Repeatable offline checks

Run `./tools/test.sh` on macOS with the bundled lists. WebKit compiles the shipping lists first. A second pass substitutes a private URL scheme for the network probes. A local handler supplies the test resources. Each check requires ordinary content and the site's simulated application script to remain available.

| Check | Build 15 result |
| --- | --- |
| Google ad auction, AdSense and Amazon ad scripts | All three blocked on all 100 test origins |
| Google Analytics request | Blocked on all 100 |
| Additional ad requests for specific publishers or regions | 17 of 17 blocked |
| Ad element hidden while neighboring content remains visible | 61 of 61 paired examples |
| Domains with network checks only | 39 |

The suite separately checks the Google Publisher Tag loader. EasyList allows this loader on Weather.com. The ad auction is still blocked. The paired examples include mockups of shared widgets such as Yandex ad slots. A passing fixture verifies behavior for that markup. Actual page layouts, ad inventory, account state and regions can vary.

## YouTube

The [site filters](../Filters/top-sites.txt) cover ad-specific player requests, mastheads, promoted search results, watch-page companions, display overlays, mobile cards, Music and marked Shorts slots. The [privacy rules](../Filters/privacy.txt) also target selected player event and measurement endpoints. QuietBrowse never injects JavaScript into websites.

The browser tests insert a Shorts placement after load. They require the active clip, next button, playback controls and skip button to stay available. Local API requests exercise the ad-break path, analytics, normal player, captions and next-video paths with both lists enabled, with each list paused and with both paused.

In a separate build 14 signed-out WebKit session with the unmodified shipping lists, a public YouTube search and a [watch page](https://www.youtube.com/watch?v=jNQXAC9IVRw) each had one matching container hidden. Three ordinary search results were visible and muted playback advanced to 8.2 seconds with controls present. An empty ad container can also match. No in-stream ad was observed in that interval. The test does not establish pre-roll or mid-roll removal. QuietBrowse leaves shared video streams and player responses intact.

## Additional live spot checks

With the build 14 lists enabled, fresh signed-out WebKit sessions loaded these public pages. Counts reflect a single observation after 6.5 seconds. Normal page styles also affect visibility.

| Site | Matching ad elements hidden | Visible comparison elements |
| --- | ---: | ---: |
| Walmart search | 12/12 | 60/60 product cards |
| Reddit | 5/5 | 28/28 posts |
| Target | 4/4 | 20/20 headings |
| BBC | 11/11 | 135/135 headings |
| Weather.com | 14/14 | 8/8 headings |
| CNN | 11/11 | 177/247 links |
| Yahoo | 11/11 | 15/30 articles |

On a follow-up load, none of the hidden CNN links or Yahoo articles had a hidden element or ancestor matching an applicable QuietBrowse hide rule. The page layouts also hide elements. Brave Search and a repeat YouTube search returned no comparison elements during the timed check, so those two observations were inconclusive. Live results are snapshots and do not cover sign-in, checkout, full playback or every ranked site.

## Public markup comparison

For this release check, selected signed-out page samples were reduced to inert markup without scripts, resource URLs or site styles. On the same markup, two temporary WebKit sessions applied the original build 13 and 14 rule lists. The table counts ad elements hidden by their own or an ancestor's display style. Comparison elements include ordinary product tiles, search results, articles, headlines and navigation links. They stayed visible in both runs.

| Sample | Build 13 hidden | Build 14 hidden | Comparison elements |
| --- | ---: | ---: | ---: |
| Brave Search | 0/1 | 1/1 | 25 |
| Walmart | 0/6 | 6/6 | 7 |
| Target | 0/4 | 4/4 | 60 |
| Weather.com | 0/14 | 14/14 | 5 |
| BBC | 11/11 | 11/11 | 135 |
| CNN | 11/11 | 11/11 | 246 |
| Cricbuzz | 1/5 | 5/5 | 6 |
| DCInside | 0/2 | 2/2 | 6 |
| ESPN | 1/1 | 1/1 | 20 |
| Globo | 0/4 | 4/4 | 22 |
| Naver | 0/1 | 1/1 | 1 |
| Yahoo | 2/4 | 4/4 | 15 |
| **Total** | **26/64** | **64/64** | **548** |

These are selected wrappers and marked placements, some nested or empty. They cannot establish the number of ad impressions prevented. The raw pages are excluded from the repository. Small examples in the manifest preserve representative structures for regression testing.

## Local performance

Run `./tools/benchmark_app.sh --pages` to compare 1,000 ordinary cards inserted over 10 layout passes. The benchmark alternates filtering on and off and verifies the setting with a separate ad element. For build 15, the median of 15 runs on the article feed was 8 ms with filters off and 7 ms with filters on. Differences of 1 ms can reflect timing noise. The simulated YouTube feed took 9 ms with filters off and 10 ms with filters on. These measurements exclude networking, playback, browser startup and initial rule compilation.
