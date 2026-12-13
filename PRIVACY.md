# QuietBrowse privacy policy

## Build 13 and later

QuietBrowse does not track users. The app and both Safari extensions run in the macOS App Sandbox without client or server network permissions. They do not send page contents, browsing history, searches, device identifiers, site rules, error reports or usage statistics to TryZeus LLC or filter providers. They contain no advertising or analytics SDK. Each target includes a privacy manifest declaring no tracking or collected data.

Safari applies declarative lists locally. Neither extension receives the pages you visit or a stream of requests. The dashboard reads whether the two extensions are enabled. It cannot show your browsing history or count ads you encountered.

### What stays on the Mac

The app keeps your manually entered site settings, rule files, list revisions and integrity checksums in local app-group storage. If you paste a web address into a pause list, the saved entry contains only the hostname. The previous filter files may remain locally until the next successful change so Safari can finish reading them.

The app only imports filter text from two files you select. It reads them with temporary read-only access and retains the resulting rules, not the original text or file locations. It never fetches lists. If you obtain files in a browser or use a cloud storage provider, that separate service handles its own requests.

### Website tracking

Enable **QuietBrowse Privacy** in Safari to block known tracking requests, block resources classified as pings and strip cookies from third-party requests. Pausing Privacy disables these rules on the specified site. Safari and websites make their own network requests. Websites may still recognize accounts, IP addresses, first-party identifiers or browser characteristics. QuietBrowse cannot guarantee anonymity or prevent every form of website tracking.

### Previous releases and support

Builds 10 through 12 could contact easylist.to during manual or opted-in daily checks. Build 13 removes the downloader and clears its old scheduling preferences and timestamps on launch.

If you email support, TryZeus LLC uses the information you send to respond. GitHub issues are public. Please omit private details. Contact privacy@tryzeus.app with privacy questions.
