from functools import lru_cache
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

@lru_cache(maxsize=150000)
def compiled(pattern, flags):
    return re.compile(pattern,flags)

def actions(rules, url, page='https://example.org/', resource='script', third=True):
    """Approximate matcher for regression tests, not a replacement for WebKit."""
    host = urlsplit(page).hostname
    matched = []
    for r in rules:
        t = r['trigger']; a = r['action']['type']
        if not compiled(t['url-filter'], 0 if t.get('url-filter-is-case-sensitive') else re.I).search(url): continue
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

    def test_strict_privacy_and_site_override(self):
        url = 'https://cdn.example/photo.jpg'
        def kinds(rules, **kwargs):
            return {item['type'] for item in actions(rules, url, **kwargs)}
        self.assertIn('block-cookies', kinds(self.privacy, resource='image'))
        self.assertNotIn('block-cookies', kinds(self.privacy, third=False))
        self.assertNotIn('block-cookies', kinds(self.ads))
        self.assertIn('block', kinds(self.privacy, resource='ping', third=False))
        self.assertIn('block', kinds(self.privacy, resource='ping'))
        rules, _ = u.compile_lists('@@||cdn.example^', allow=['paused.example'], privacy=True)
        self.assertEqual(kinds(rules, resource='ping'), {'block', 'block-cookies'})
        self.assertEqual(kinds(rules, page='https://paused.example/', resource='ping'), set())

    def test_first_party_measurement_path_boundaries(self):
        base = 'https://publisher.example/'
        for path in ('cdn-cgi/rum?', '_vercel/insights/view', 'matomo.php?idsite=1', 'g/collect?v=2'):
            self.assertTrue(blocked(self.privacy, base + path, base, 'raw', False))
            self.assertFalse(blocked(self.privacy, base + path, base, 'document', False))
        for path in ('app.js?return=/matomo.php', 'matomo.phpx', 'g/collections', 'cdn-cgi/rumors'):
            self.assertFalse(blocked(self.privacy, base + path, base, 'raw', False))
    def test_legitimate_resources(self):
        for url in ('https://accounts.google.com/o/oauth2/auth','https://www.google.com/recaptcha/api.js','https://www.youtube.com/watch?v=123','https://rr1.googlevideo.com/videoplayback?foo=1','https://www.amazon.com/gp/cart/view.html','https://js.stripe.com/v3/','https://www.facebook.com/login','https://notdoubleclick.net/asset.js','https://doubleclick.net.example.org/a','https://cdn.example.org/doubleclick.net/path','https://www.google.com/search?q=books','https://www.reddit.com/api/v1/me'):
            for rules in (self.ads,self.privacy): self.assertFalse(blocked(rules,url),url)
    def test_first_party_endpoint_and_boundary(self):
        self.assertTrue(blocked(self.ads,'https://www.youtube.com/api/stats/ads?x=1',page='https://www.youtube.com/',third=False))
        self.assertFalse(blocked(self.ads,'https://www.facebook.com/travel',page='https://www.facebook.com/',third=False))
        self.assertFalse(blocked(self.ads,'https://doubleclick.net.example.org/ad'))
        self.assertFalse(blocked(self.ads,'https://doubleclick.net/ad',page='https://doubleclick.net/',third=False))

    def test_youtube_ad_requests_and_lookalikes(self):
        page = 'https://www.youtube.com/'
        for path in ('youtubei/v1/player/ad_break', 'youtubei/v1/player/ad_break?key=test',
                     'get_midroll_info?v=123', 'get_video_info?adunit=abc',
                     'get_video_info?v=123&adunit=xyz'):
            self.assertTrue(blocked(self.ads, page + path, page, 'raw', False), path)
        for path in ('youtubei/v1/player?key=test', 'youtubei/v1/player/ad_breakdown',
                     'get_video_info?v=123&noadunit=abc', 'watch?next=/youtubei/v1/player/ad_break',
                     'api/timedtext?lang=en', 'youtubei/v1/next', 'youtubei/v1/get_transcript'):
            for rules in (self.ads, self.privacy):
                self.assertFalse(blocked(rules, page + path, page, 'raw', False), path)
        for rules in (self.ads, self.privacy):
            self.assertFalse(blocked(rules, 'https://rr1.googlevideo.com/videoplayback?range=0-1023',
                                     page, 'media', True))
        self.assertFalse(blocked(self.ads, 'https://notyoutube.com/youtubei/v1/player/ad_break',
                                 page, 'raw', True))

    def test_youtube_telemetry(self):
        page = 'https://www.youtube.com/'
        for path in ('ptracking?video_id=xyz', 'api/stats/atr?ns=yt', 'api/stats/qoe?event=test',
                     'api/stats/delayplay', 'pcs/activeview?x=1', 'youtubei/v1/log_event?alt=json'):
            self.assertTrue(blocked(self.privacy, page + path, page, 'raw', False), path)
        self.assertFalse(blocked(self.privacy, page + 'youtubei/v1/log_eventual', page, 'raw', False))
        self.assertFalse(blocked(self.privacy, page + 'youtubei/v1/log_event', page, 'document', False))

    def test_site_tag_restrictions(self):
        for url, host in (('https://yads.c.yimg.jp/js/yads.js', 'news.yahoo.co.jp'),
                          ('https://gfp.veta.naver.com/adcall', 'www.naver.com')):
            self.assertTrue(blocked(self.ads, url, 'https://' + host + '/', 'script'))
            self.assertFalse(blocked(self.ads, url, 'https://unrelated.example/', 'script'))
        self.assertFalse(blocked(self.ads, 'https://t1.daumcdn.net/assets/player.js'))
        self.assertFalse(blocked(self.ads, 'https://yandex.ru/search/?text=ads/system/context.js'))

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
        self.assertTrue(blocked(self.ads, banner, other, resource='document'))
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
    def test_ad_interception_and_site_safety(self):
        for host,path,res in [('tlx.3lift.com','/header/auction','raw'),
                              ('invstatic101.creativecdn.com','/encrypted-signals/encrypted-tag-g.js','script'),
                              ('rp.liadm.com','/j','raw'), ('tags.srv.stackadapt.com','/events.js','script'),
                              ('bcp.crwdcntrl.net','/6/map','raw'),
                              ('connect.facebook.net','/fr_FR/fbevents.js','script')]:
            self.assertTrue(any(blocked(g, 'https://'+host+path, resource=res) for g in (self.ads,self.privacy)),host)
        for url in ('https://m.stripe.com/6','https://www.paypal.com/sdk/js','https://accounts.google.com/gsi/client',
                    'https://challenges.cloudflare.com/turnstile/v0/api.js','https://connect.facebook.net/en_US/sdk.js',
                    'https://www.youtube.com/youtubei/v1/player','https://www.yahoo.com/','https://login.microsoftonline.com/common/oauth2/v2.0/authorize'):
            for g in (self.ads,self.privacy):
                self.assertFalse(blocked(g,url),url)

    def test_yahoo_feed_and_retries(self):
        for g in (self.ads,self.privacy):
            for kind in ('script','document','child-document','raw','media','image'):
                self.assertFalse(blocked(g,'https://7.athwartwhoafat.com/player/www.yahoo.com/659/76/ad',
                                         'https://www.yahoo.com/',resource=kind))
        css={r['action'].get('selector') for r in self.ads if '*yahoo.com' in r['trigger'].get('if-domain',())}
        self.assertTrue({'#strm li.cls-stream-ad','#strm li.yahoo-nebula-dense-native-ad',
                         '#strm li:has(> div > [id^="taboola-stream-fp-"])'} <= css)
        self.assertNotIn('#strm', css)

    def test_yahoo_rewritten_ad_ids(self):
        feed = 'ul.cls-stream-list > li:not(.cls-card-story)'
        targeted = {feed + ':has(.tbl-trecs-container)',
                    feed + ':has([aria-label="Image for Taboola Advertising Unit"])'}
        def enabled(host):
            url = 'https://' + host + '/'
            return {a.get('selector') for a in actions(self.ads, url, url, 'document', False)}
        applicable = enabled('www.yahoo.com')
        self.assertTrue(targeted <= applicable)
        self.assertTrue(targeted.isdisjoint(enabled('notyahoo.com')))
        self.assertTrue({'ul.cls-stream-list','li.cls-card-story',feed,'.cls-content-grid'}.isdisjoint(applicable))
        for group in (self.ads,self.privacy):
            self.assertFalse(blocked(group, 'https://5.yahoo-homepage.html-load.com/player/www.yahoo.com/659/122/43/j/',
                                     'https://www.yahoo.com/', resource='document'))

    def test_click_navigation(self):
        for url in ['https://www.google.com/aclk?x=1','https://www.bing.com/aclick?x=1']:
            self.assertTrue(blocked(self.ads, url, resource='ping'))
            self.assertFalse(blocked(self.ads, url, resource='document', third=False))

    def test_cosmetic_exceptions_keep_scope(self):
        r,_=u.compile_lists('##.ad-card',custom='shop.example.org#@#.ad-card')
        self.assertFalse(actions(r,'https://shop.example.org/','https://shop.example.org/'))
        self.assertTrue(actions(r,'https://news.example.org/','https://news.example.org/'))
        r,_=u.compile_lists('foo.com,bar.com##.ad-card',custom='foo.com#@#.ad-card')
        self.assertEqual(r[0]['trigger']['if-domain'],['*bar.com'])
        with self.assertRaises(ValueError):u.compile_lists('##.ad-card',custom='bad#@#.ad-card')

    def test_safe_filter_prefix(self):
        rules,stats=u.compile_lists('||seed.example.org^$third-party',upstream='\n'.join(
            ('||ad.example.org^','||ad.example.org^$third-party','||m.stripe.com^','||safe.example.net^',
             '@@||safe.example.net^$unsupported','||bad.example.net^$popup')))
        self.assertEqual(stats['rotating'],1)
        self.assertTrue(blocked(rules,'https://ad.example.org/foo'))
        self.assertFalse(blocked(rules,'https://ad.example.org/foo',third=False))
        self.assertFalse(blocked(rules,'https://m.stripe.com/6'))
        self.assertFalse(blocked(rules,'https://safe.example.net/a'))
        self.assertFalse(blocked(rules,'https://bad.example.net/foo'))
        self.assertTrue(blocked(rules,'https://bad.example.net/foo',resource='popup'))

    def test_label_and_iframe_safety(self):
        selectors = {r['action'].get('selector') for r in self.ads}
        self.assertNotIn('.s-sponsored-label-info-icon',selectors)
        self.assertNotIn('iframe[src*="doubleclick.net"]',selectors)
        self.assertNotIn('iframe[src*="googlesyndication.com"]',selectors)

    def test_limit_and_custom_error(self):
        with self.assertRaises(ValueError): u.compile_lists('||one.example.net^\n||two.example.net^',cap=1)
        with self.assertRaises(ValueError): u.compile_lists('||one.example.net^',custom='||two.example.net^$redirect=noopjs')

    def test_generic_slots_honor_site_and_selector_exceptions(self):
        rules, stats = u.compile_lists('##ins.adsbygoogle', upstream='\n'.join([
            '##.ad-slot', '##.ad-unit', '##.ad-banner', '##.threadContainer', '##.downloadBox',
            '##.ads', '##.sponsored', '##.ad-slot,body', '##.ad-slot:has(article)',
            'shop.example#@#.ad-slot', '@@||docs.example^$generichide',
            '@@$generichide,domain=app.example|demo.example', 'docs.example##.local-ad']))
        self.assertEqual(stats['generic_ad_selectors'], 3)
        def visible_rules(host):
            url = 'https://' + host + '/'
            return {s for item in actions(rules, url, url, 'document', False)
                    for s in item['selector'].split(',')}
        self.assertEqual(visible_rules('news.example'), {'ins.adsbygoogle', '.ad-slot', '.ad-unit', '.ad-banner'})
        self.assertEqual(visible_rules('m.shop.example'), {'ins.adsbygoogle', '.ad-unit', '.ad-banner'})
        self.assertEqual(visible_rules('docs.example'), {'.local-ad'})
        for host in ('demo.example', 'www.app.example', 'js.stripe.com'):
            self.assertEqual(visible_rules(host), set())

    def test_scoped_sponsored_cards_and_rejected_syntax(self):
        card = '[data-component="product-tile"]:has([data-testid="sponsored-tag"])'
        rules, _ = u.compile_lists('', upstream='\n'.join([
            'shop.example,shop.test##'+card, 'shop.test#@#'+card, '##'+card,
            'shop.example##.card:has(.sponsored,body)', 'shop.example##+js(ads)',
            'shop.example##.card:has-text(Ad)', 'shop.example##.card { color:red }',
            'shop.example##[href*="ads"]', 'shop.example##[data-x="ordinary"]']))
        self.assertEqual(len(rules), 1)
        self.assertEqual(rules[0]['trigger']['if-domain'], ['*shop.example'])
        self.assertEqual(rules[0]['action']['selector'], card)

    def test_nested_paths_and_essential_services(self):
        rules, _ = u.compile_lists('||seed.example^', upstream='\n'.join([
            '||cdn.example^*/tracker.js^$script,third-party', '||bad.example^*/track',
            '@@||bad.example^*/track$third-party', '||s3.amazonaws.com^*/secure.js',
            '||awswaf.com^*/telemetry', '||afterpay.com^*/v1/event', '||blog.example^*/ads/']))
        target = 'https://a.cdn.example/a/b/tracker.js?v=2'
        self.assertTrue(blocked(rules, target))
        self.assertFalse(blocked(rules, target, third=False))
        self.assertFalse(blocked(rules, target, resource='image'))
        self.assertFalse(blocked(rules, 'https://blog.example/posts/ads/example', resource='document'))
        for url in ('https://cdn.example/search?q=/tracker.js', 'https://cdn.example/abc/tracker.jsx',
                    'https://cdn.example.invalid/a/tracker.js', 'https://bad.example/a/track',
                    'https://s3.amazonaws.com/bucket/secure.js', 'https://awswaf.com/a/telemetry',
                    'https://secure.afterpay.com/checkout/v1/event'):
            self.assertFalse(blocked(rules, url), url)

    def test_shipped_nested_paths(self):
        if json.loads((ROOT/'App/rules-metadata.json').read_text())['mode'] == 'seed':
            self.skipTest('No upstream paths in a seed-only build')
        for group, url, kind in [(self.privacy, 'https://cdn.attn.tv/shop/dtag.js', 'script'),
                                 (self.privacy, 'https://www.bing.com/result/GLinkPingPost.aspx', 'ping'),
                                 (self.ads, 'https://example.beehiiv.com/api/ad_network/slot', 'raw')]:
            self.assertTrue(blocked(group, url, resource=kind), url)
        for group in (self.ads, self.privacy):
            for url in ('https://www.bing.com/search?q=ads', 'https://www.reddit.com/comments/1',
                        'https://example.beehiiv.com/api/articles/1', 'https://www.yahoo.com/news/'):
                self.assertFalse(blocked(group, url, resource='document', third=False), url)
    def test_deduplication(self):
        rules,_ = u.compile_lists('||ads.example.net^\n||ads.example.net^')
        self.assertEqual(len(rules),1)

if __name__=='__main__': unittest.main()
