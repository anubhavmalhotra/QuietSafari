"""Guard the shipping targets. Build tooling is separate from the app."""
from pathlib import Path
import plistlib
import unittest

ROOT = Path(__file__).resolve().parents[1]


class OfflineTests(unittest.TestCase):
    def test_sandbox_and_manifest(self):
        for target in ('App/QuietBrowse.entitlements', 'Extensions/Shared/ContentBlocker.entitlements'):
            path = ROOT / target
            with self.subTest(target=target):
                permissions = plistlib.loads(path.read_bytes())
                self.assertIs(permissions['com.apple.security.app-sandbox'], True)
                self.assertFalse(any(key.startswith('com.apple.security.network.') for key in permissions))
                manifest = plistlib.loads(path.with_name('PrivacyInfo.xcprivacy').read_bytes())
                self.assertIs(manifest['NSPrivacyTracking'], False)
                self.assertEqual(manifest['NSPrivacyCollectedDataTypes'], [])
                self.assertFalse(manifest.get('NSPrivacyTrackingDomains'))

    def test_no_downloaders_or_activity_logs_in_runtime(self):
        for folder in ('App', 'Extensions'):
            for path in (ROOT / folder).rglob('*.swift'):
                with self.subTest(path=path.name):
                    self.assertNotRegex(path.read_text(),
                        r'\b(URLSession\w*|URLRequest|NWConnection|WKWebView|NSURLConnection|Logger|os_log|NSLog|print)\b')
