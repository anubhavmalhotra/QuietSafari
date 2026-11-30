import importlib.util
import json
from pathlib import Path
import re
import unittest
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('update_rules', ROOT/'tools/update_rules.py')
u = importlib.util.module_from_spec(spec); spec.loader.exec_module(u)

def domain_matches(host, patterns):
    return any((host == p[1:] or host.endswith('.' + p[1:])) if p.startswith('*') else host == p for p in patterns)

def actions(rules, url, page='https://example.org/', resource='script', third=True):
    """Approximate matcher for regression tests, not a replacement for WebKit."""
    host = urlsplit(page).hostname
    matched = []
    for r in rules:
        t = r['trigger']; a = r['action']['type']
        if not re.search(t['url-filter'], url, 0 if t.get('url-filter-is-case-sensitive') else re.I): continue
        if 'resource-type' in t and resource not in t['resource-type']: continue
        if 'if-domain' in t and not domain_matches(host,t['if-domain']): continue
        if 'unless-domain' in t and domain_matches(host,t['unless-domain']): continue
        if 'load-type' in t and ('third-party' if third else 'first-party') not in t['load-type']: continue
        if a == 'ignore-previous-rules': matched.clear()
        else: matched.append(r['action'])
    return matched

def blocked(rules, *args, **kwargs):
    return any(a['type']=='block' for a in actions(rules,*args,**kwargs))

class RuleTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ads = json.loads((ROOT/'Extensions/Ads/blockerList.json').read_text())
        cls.privacy = json.loads((ROOT/'Extensions/Privacy/blockerList.json').read_text())
    def test_shipped_counts_and_validation(self):
        m = json.loads((ROOT/'App/rules-metadata.json').read_text())
        for name,rules in [('ads',self.ads),('privacy',self.privacy)]:
            u.validate(rules); self.assertEqual(len(rules),m['categories'][name]['rules'])
    def test_major_ad_networks(self):
        for url in ('https://securepubads.g.doubleclick.net/tag/js/gpt.js', 'https://pagead2.googlesyndication.com/pagead/js/adsbygoogle.js', 'https://aax-us-east.amazon-adsystem.com/e/dtb/bid', 'https://ib.adnxs.com/ut/v3', 'https://trc.taboola.com/abc', 'https://widgets.outbrain.com/outbrain.js', 'https://ads.pubmatic.com/AdServer/js', 'https://ads.twitter.com.example.org/legitimate'):
            with self.subTest(url=url):
                self.assertEqual(blocked(self.ads,url), not url.endswith('/legitimate'))
    def test_trackers(self):
        for url in ('https://www.google-analytics.com/g/collect','https://connect.facebook.net/en_US/fbevents.js','https://static.hotjar.com/c/hotjar-1.js','https://api.mixpanel.com/track','https://www.facebook.com/tr?id=123'):
            self.assertTrue(blocked(self.privacy,url),url)
    def test_legitimate_resources(self):
        for url in ('https://accounts.google.com/o/oauth2/auth','https://www.google.com/recaptcha/api.js','https://www.youtube.com/watch?v=123','https://rr1.googlevideo.com/videoplayback?foo=1','https://www.amazon.com/gp/cart/view.html','https://js.stripe.com/v3/','https://www.facebook.com/login','https://notdoubleclick.net/asset.js','https://doubleclick.net.example.org/a','https://cdn.example.org/doubleclick.net/path','https://www.google.com/search?q=books','https://www.reddit.com/api/v1/me'):
            for rules in (self.ads,self.privacy): self.assertFalse(blocked(rules,url),url)
    def test_first_party_endpoint_and_boundary(self):
        self.assertTrue(blocked(self.ads,'https://www.youtube.com/api/stats/ads?x=1',page='https://www.youtube.com/',third=False))
        self.assertFalse(blocked(self.ads,'https://www.facebook.com/travel',page='https://www.facebook.com/',third=False))
        self.assertFalse(blocked(self.ads,'https://doubleclick.net.example.org/ad'))
        self.assertFalse(blocked(self.ads,'https://doubleclick.net/ad',page='https://doubleclick.net/',third=False))
    def test_allowlist(self):
        rules,_ = u.compile_lists('||ads.example.net^\n##.ad-widget',allow=['example.org'])
        self.assertFalse(actions(rules,'https://ads.example.net/a','https://www.example.org/'))
        self.assertTrue(blocked(rules,'https://ads.example.net/a','https://notexample.org/'))
    def test_exception_order(self):
        rules,_ = u.compile_lists('||ads.example.net^',custom='@@||ads.example.net/consent.js|')
        self.assertFalse(blocked(rules,'https://ads.example.net/consent.js'))
        self.assertTrue(blocked(rules,'https://ads.example.net/ad.js'))
    def test_site_specific_cosmetics(self):
        def selectors(page):
            return {a['selector'] for a in actions(self.ads,page,page,resource='document',third=False) if a['type']=='css-display-none'}
        self.assertIn('ytd-ad-slot-renderer',selectors('https://www.youtube.com/'))
        self.assertNotIn('ytd-ad-slot-renderer',selectors('https://notyoutube.com/'))
        self.assertIn('ins.adsbygoogle',selectors('https://example.org/'))
    def test_yahoo_homepage_ads(self):
        yahoo = 'https://www.yahoo.com/'
        other = 'https://example.org/'
        banner = 'https://1.athwartwhoafat.com/player/www.yahoo.com/659/ad'
        self.assertFalse(blocked(self.ads, banner, yahoo, resource='document'))
        self.assertFalse(blocked(self.ads, banner, other, resource='document'))
        def selectors(page):
            return {action['selector'] for action in actions(self.ads, page, page, resource='document', third=False)
                    if action['type'] == 'css-display-none'}
        wrapper = 'div.border-y.overflow-x-hidden:has(> div > [id^="top_center-frontpage_"])'
        sponsored_card = '#conbar-content > div:has(> a[rel~="sponsored"])'
        self.assertTrue({wrapper, sponsored_card} <= selectors(yahoo))
        self.assertTrue({wrapper, sponsored_card}.isdisjoint(selectors(other)))
    def test_yahoo_player_exception_is_scoped(self):
        seed = (ROOT/'Filters/ads.txt').read_text()
        rules, _ = u.compile_lists(seed, upstream='||athwartwhoafat.com^')
        player = 'https://0.athwartwhoafat.com/player/www.yahoo.com/659/15/a/creative'
        yahoo = 'https://www.yahoo.com/'
        self.assertFalse(blocked(rules, player, yahoo, resource='document'))
        self.assertTrue(blocked(rules, player, 'https://example.org/', resource='document'))
        self.assertTrue(blocked(rules, 'https://0.athwartwhoafat.com/other.js', yahoo))
    def test_modifiers_and_unsupported_rules(self):
        rules,stats=u.compile_lists('||seed.example.net^',upstream='\n'.join(['||ads.example.net^$script,third-party,domain=example.org','||bad.example.net^$redirect=noopjs','||mixed.example.net^$domain=example.org|~www.example.org','||unsafe.example.net^','@@||unsafe.example.net^$unsupported','example.org##.ad-widget','example.org#@#.ad-widget']))
        self.assertTrue(blocked(rules,'https://ads.example.net/a','https://www.example.org/'))
        self.assertFalse(blocked(rules,'https://ads.example.net/a','https://www.example.org/',resource='image'))
        for host in ('bad','mixed','unsafe'): self.assertFalse(blocked(rules,'https://'+host+'.example.net/a'))
        self.assertGreaterEqual(stats['upstream_skipped_lines'],4)
    def test_limit_and_custom_error(self):
        with self.assertRaises(ValueError): u.compile_lists('||one.example.net^\n||two.example.net^',cap=1)
        with self.assertRaises(ValueError): u.compile_lists('||one.example.net^',custom='||two.example.net^$redirect=noopjs')
    def test_deduplication(self):
        rules,_ = u.compile_lists('||ads.example.net^\n||ads.example.net^')
        self.assertEqual(len(rules),1)

if __name__=='__main__': unittest.main()
