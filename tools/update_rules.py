#!/usr/bin/env python3
"""Build Safari content-blocker JSON from local seeds and optional EasyList feeds.
Conservative subset, fail-closed conversion (unsupported syntax is never broadened).
"""
import argparse
import collections
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
FILTERS = ROOT / 'Filters'
SOURCES = {'ads': ('easylist', 'https://easylist.to/easylist/easylist.txt'),
           'privacy': ('easyprivacy', 'https://easylist.to/easylist/easyprivacy.txt')}
CAP = 145_000  # Leave room below the 150k Safari ceiling; never silently truncate.
MAX_BYTES = 35 * 1024 * 1024
DOMAIN_RE = re.compile(r'(?=.{1,253}$)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$', re.ASCII)
HOST_RE = re.compile(r'^\|\|([a-z0-9.-]+)(.*)$', re.I | re.ASCII)
RESOURCE = {'script':'script', 'image':'image', 'stylesheet':'style-sheet',
            'font':'font', 'media':'media', 'xmlhttprequest':'raw',
            'subdocument':'child-document','popup':'popup','ping':'ping'}
SIMPLE_CSS = re.compile(r'^(?:[a-zA-Z][a-zA-Z0-9-]*)?[.#][a-zA-Z_][a-zA-Z0-9_-]{2,100}$')
# Require an ad-specific token boundary. "downloadBox", "threadContainer",
# labels like "sponsored" and short names like "ads" must never qualify.
AD_SLOT = re.compile(
    r'(?:^|[-_])(?:ad[-_]?(?:slot|banner|container|wrapper|unit|placement|leaderboard)'
    r'|adsense|adsbygoogle|div-gpt-ad|taboola|outbrain)(?:$|[-_0-9])', re.I | re.ASCII)
# One compound selector, optionally with one tightly scoped :has(). Never
# accept arbitrary CSS, links, style matches, scriptlets or selector lists.
ATOM = (r'(?:[.#][A-Za-z_][\w-]{0,99}'
        r'|\[(?:data-[\w-]+|aria-label|title|alt|id|class)[*^$]?="[a-zA-Z0-9_ .-]{3,100}"\])')
COMPOUND = rf'(?:[a-zA-Z][\w-]*)?(?:{ATOM}){{1,4}}'
SCOPED_CSS = re.compile(rf'{COMPOUND}(?::has\((?:> )?{COMPOUND}\))?', re.ASCII)
AD_MARKER = re.compile(r'(?:^|[^a-zA-Z])ads?(?:[^a-zA-Z]|$|[A-Z])|[Aa]dvertis|[Ss]ponsor|[Pp]romoted|[Cc]riteo|[Tt]aboola|[Oo]utbrain|[Aa]d[Ss]lot')

class Unsupported(ValueError): pass

def domain(raw):
    d = raw.strip().lower().rstrip('.')
    try: d = d.encode('idna').decode('ascii')
    except UnicodeError as e: raise Unsupported('bad domain') from e
    if not DOMAIN_RE.fullmatch(d): raise Unsupported('bad domain')
    return d

def safari_domains(domains):
    # Safari's wildcard matches the exact domain and its subdomains.
    return sorted({'*' + d for d in domains})

def host_match(url_domain, rule_domain):
    return url_domain == rule_domain or url_domain.endswith('.' + rule_domain)

def rule(trigger, kind, selector=None):
    action = {'type': kind}
    if selector is not None: action['selector'] = selector
    return {'trigger': trigger, 'action': action}

def escape_literal(text):
    return ''.join('\\' + c if c in '.\\+?()[]{}|^$*' else c for c in text)

def url_patterns(pattern):
    """Return anchored, ASCII-only regex(es); no lookarounds/alternation.
    Restrict to host-anchored rules; path patterns with exact host boundaries only.
    """
    m = HOST_RE.fullmatch(pattern)
    if not m: raise Unsupported('non-host-anchored network rule')
    host, tail = m.groups(); host = domain(host)
    prefix = r'^https?://([a-z0-9-]+\.)*' + escape_literal(host)
    if tail in ('^', ''):
        # A canonical HTTP(S) URL has a slash after a bare host, or a port.
        # A missing ABP separator could also match a suffix; we intentionally narrow.
        return host, [prefix + r'[/:?]']
    # Anchor the separator to the host, then only search nested path
    # segments. Never let a query containing a tracker URL trigger this.
    if tail.startswith('^*/'):
        if host in ('s3.amazonaws.com', 'amazonaws.com', 'cloudfront.net') or '*' in tail[2:]:
            raise Unsupported('ambiguous path on shared infrastructure')
        prefix += r'/[^?#]*'
        tail = tail[2:]
    if not tail.startswith('/') or len(tail) > 350 or not tail.isascii():
        raise Unsupported('unsupported host suffix')
    if any(ord(c) < 32 or ord(c) == 127 for c in tail) or ' ' in tail:
        raise Unsupported('noncanonical URL')
    if tail.count('*') > 5 or '|' in tail[:-1] or '^' in tail[:-1]:
        raise Unsupported('complex wildcard/anchor')
    end_anchor = tail.endswith('|')
    separator = tail.endswith('^')
    if end_anchor or separator: tail = tail[:-1]
    # A lone slash/wildcard is too broad; use an explicit dedicated host rule instead.
    if not tail.strip('/*'): raise Unsupported('empty path')
    body = '.*'.join(escape_literal(p) for p in tail.split('*'))
    if end_anchor: return host, [prefix + body + '$']
    if separator:
        return host, [prefix + body + r'[^a-zA-Z0-9_.%\-]', prefix + body + '$']
    return host, [prefix + body]

def network(line):
    exception = line.startswith('@@')
    body = line[2:] if exception else line
    pattern, sep, option_string = body.partition('$')
    if exception and '^*/' in pattern:
        raise Unsupported('cannot narrow a wildcard exception')
    host, patterns = url_patterns(pattern)
    trigger = {}
    resource_types = []
    document = False
    for opt in option_string.split(',') if sep else []:
        if opt in RESOURCE:
            resource_types.append(RESOURCE[opt])
        elif opt in ('third-party','~first-party','first-party','~third-party'):
            load = 'third-party' if opt in ('third-party','~first-party') else 'first-party'
            if 'load-type' in trigger and trigger['load-type'] != [load]: raise Unsupported('contradictory load')
            trigger['load-type'] = [load]
        elif opt == 'match-case': trigger['url-filter-is-case-sensitive'] = True
        elif opt.startswith('domain='):
            raw = opt[7:].split('|'); negative = [v.startswith('~') for v in raw]
            if any(negative) and not all(negative): raise Unsupported('mixed domain modifiers')
            if 'if-domain' in trigger or 'unless-domain' in trigger: raise Unsupported('duplicate domain modifier')
            trigger['unless-domain' if all(negative) else 'if-domain'] = safari_domains([domain(v.lstrip('~')) for v in raw])
        elif opt == 'document' and exception: document = True
        else: raise Unsupported('unsupported modifier: ' + opt.split('=')[0])
    if document:
        if pattern != '||' + host + '^' or trigger or resource_types:
            raise Unsupported('complex document exception')
        return host, 'site', [rule({'url-filter':'.*', 'if-domain': safari_domains([host])}, 'ignore-previous-rules')]
    if '^*/' in pattern and not resource_types:
        # Never turn an imported nested path into a navigation block.
        resource_types = ['script', 'raw', 'image', 'media', 'ping', 'child-document', 'style-sheet']
    if resource_types: trigger['resource-type'] = sorted(set(resource_types))
    return host, 'exception' if exception else 'network', [rule(dict(trigger, **{'url-filter':p}), 'ignore-previous-rules' if exception else 'block') for p in patterns]

def cosmetic(line, trusted=False):
    scope, sel = line.split('##', 1)
    if not sel or len(sel) > 500 or any(x in sel for x in ('+js(', ':has-text(', ':xpath(', ':remove(', '\n', '\r', '{', '}')):
        raise Unsupported('advanced/invalid selector')
    if not trusted:
        if not scope:
            if not (SIMPLE_CSS.fullmatch(sel) and AD_SLOT.search(sel[1:])):
                raise Unsupported('not a generic ad slot')
        elif not SIMPLE_CSS.fullmatch(sel) and not (SCOPED_CSS.fullmatch(sel) and AD_MARKER.search(sel)):
            raise Unsupported('unsupported site selector')
    trigger = {'url-filter': '.*'}
    if scope:
        ds = scope.split(',')
        if any(d.startswith('~') for d in ds): raise Unsupported('negated cosmetic scope')
        trigger['if-domain'] = safari_domains([domain(d) for d in ds])
    return rule(trigger, 'css-display-none', sel)

def lines(text):
    for raw in text.splitlines():
        line = raw.strip().lstrip('\ufeff')
        if line and not line.startswith(('!', '[')): yield line

def related_to_unsafe(host, unsafe, parents):
    # Exact, parent or child host: a partially representable exception must not be
    # lost when we would otherwise import a host block from the same upstream list.
    parts = host.split('.')
    return any('.'.join(parts[i:]) in unsafe for i in range(len(parts)-1)) or host in parents

def protected_domains():
    return sorted(domain(d.strip()) for d in (FILTERS/'protected.txt').read_text().splitlines()
                  if d.strip() and not d.startswith('#'))

def exception_hosts(text):
    exceptions = set()
    for line in lines(text):
        if line.startswith('@@||'):
            m = HOST_RE.match(line[2:])
            if m:
                try: exceptions.add(domain(m[1]))
                except Unsupported: pass
    return exceptions

def domain_parents(hosts):
    return {'.'.join(d.split('.')[i:]) for d in hosts for i in range(1,len(d.split('.'))-1)}

def prepare_cosmetics(texts):
    exemptions = collections.defaultdict(set)
    for label,text in texts:
        for line in lines(text):
            if '#@#' not in line: continue
            scope, selector = line.split('#@#',1)
            try:
                if not scope or not selector: raise Unsupported('missing exception scope')
                exemptions[selector].update(domain(d) for d in scope.split(','))
            except Unsupported as e:
                if label == 'custom': raise ValueError(f'Invalid cosmetic exception: {line}') from e
                exemptions[selector].add('*')
    return exemptions

def generic_exclusions(text):
    """Honor host-wide generichide and positive domain lists, never exempt network traffic."""
    excluded = set()
    for line in lines(text):
        if line.startswith('@@$generichide,domain='):
            for host in line.split('=', 1)[1].split('|'):
                if DOMAIN_RE.fullmatch(host): excluded.add(host)
        elif line.startswith('@@||') and line.endswith('$generichide'):
            # Also err on the side of keeping content for path exceptions.
            host = re.split(r'[\^/]', line[4:].split('$', 1)[0], maxsplit=1)[0]
            if DOMAIN_RE.fullmatch(host): excluded.add(host)
    return excluded

def scoped_cosmetic(line, trusted, exemptions, generic=()):
    item = cosmetic(line, trusted)
    excluded = exemptions.get(item['action']['selector'], set())
    if 'if-domain' not in item['trigger'] and generic:
        excluded = excluded.union(generic)
    if not excluded: return item
    if '*' in excluded: raise Unsupported('unrepresentable cosmetic exception')
    trigger = item['trigger']
    if 'if-domain' not in trigger:
        trigger['unless-domain'] = safari_domains(excluded)
    else:
        # Safari cannot combine if-domain with unless-domain. Drop only affected branches.
        kept = [d for d in trigger['if-domain'] if not any(
            host_match(d[1:], x) or host_match(x, d[1:]) for x in excluded)]
        if not kept: raise Unsupported('fully exempt selector')
        trigger['if-domain'] = kept
    return item

def privacy_rules():
    # Fixed rules, never loaded from user-supplied lists. Match the actual
    # endpoint, not text in a query string or a similarly named article.
    origin = r'^https?://[^/?#]+/'
    paths = ('cdn-cgi/rum', '_vercel/insights/script.js', '_vercel/insights/view',
             '_vercel/insights/event', '_vercel/speed-insights/script.js',
             '_vercel/speed-insights/vitals', 'matomo.php', 'piwik.php', 'g/collect')
    rules = []
    for path in paths:
        for boundary in (r'\?', '$'):
            rules.append(rule({'url-filter': origin + escape_literal(path) + boundary,
                               'resource-type': ['script', 'image', 'raw']}, 'block'))
    rules.append(rule({'url-filter': '.*', 'resource-type': ['ping']}, 'block'))
    rules.append(rule({'url-filter': '.*', 'load-type': ['third-party']}, 'block-cookies'))
    return rules

ROTATING = re.compile(r'\|\|([a-z0-9.-]+)\^(?:\$third-party)?')
def compile_lists(seed, upstream='', custom='', allow=(), cap=CAP, *, privacy=False):
    stats = collections.Counter()
    buckets = {k: [] for k in ('network','exception','cosmetic','privacy','site')}
    # Network exceptions cannot restore cookies or pings. Explicit site
    # pauses follow these actions, so a user can still resolve breakage.
    if privacy: buckets['privacy'] = privacy_rules()
    unsafe = set()
    css_excluded = prepare_cosmetics([('seed',seed),('upstream',upstream),('custom',custom)])
    protected = set(protected_domains())
    generic = generic_exclusions(upstream) | protected if upstream else set()
    grouped = collections.defaultdict(dict)
    local_selectors = {line[2:] for text in (seed, custom) for line in lines(text) if line.startswith('##')}
    protected_parents = domain_parents(protected)
    exceptions = exception_hosts(upstream)
    excluded_parents = domain_parents(exceptions)
    rotating = set()
    fixed_hosts = {m[1] for text in (seed,custom) for line in lines(text) if (m := ROTATING.fullmatch(line))}
    fixed_hosts.update(exception_hosts(custom))
    # Pre-scan exceptions. For unsupported host-scoped exceptions, do not import
    # related upstream network blocks. Generic exceptions cannot be represented.
    for text in (upstream, custom):
        for line in lines(text):
            if line.startswith('@@'):
                try: network(line)
                except Unsupported:
                    m = HOST_RE.match(line[2:].split('$', 1)[0])
                    if m:
                        try: unsafe.add(domain(m.group(1)))
                        except Unsupported: pass
    parents = domain_parents(unsafe)
    for label, text, trusted in (('seed', seed, True), ('upstream', upstream, False), ('custom', custom, True)):
        for line in lines(text):
            try:
                if '#@#' in line: stats[label + '_skipped_cosmetic_exception'] += 1; continue
                if '##' in line:
                    item = scoped_cosmetic(line, trusted, css_excluded, generic)
                    selector = item['action']['selector']
                    if not trusted and line.startswith('##'):
                        if selector in local_selectors:
                            stats['upstream_seed_duplicate'] += 1
                            continue
                        scope = tuple(item['trigger'].get('unless-domain', []))
                        grouped[scope][selector] = None
                    else:
                        if not trusted and not SIMPLE_CSS.fullmatch(selector):
                            stats['scoped_ad_selectors'] += 1
                        buckets['cosmetic'].append(item)
                else:
                    host, kind, rules = network(line)
                    if kind == 'network' and label == 'upstream' and related_to_unsafe(host, unsafe, parents):
                        raise Unsupported('related unsupported exception')
                    if label == 'upstream' and kind == 'network':
                        if related_to_unsafe(host, protected, protected_parents):
                            raise Unsupported('protected service')
                        if ROTATING.fullmatch(line):
                            if host in fixed_hosts:
                                stats['upstream_seed_duplicate'] += 1
                                continue
                            if not related_to_unsafe(host, exceptions, excluded_parents):
                                rotating.add(host)
                                stats['upstream_accepted_lines'] += 1
                                continue
                            for r in rules: r['trigger']['load-type'] = ['third-party']
                    buckets[kind].extend(rules)
                stats[label+'_accepted_lines'] += 1
            except Unsupported as e:
                stats[label+'_skipped_lines'] += 1
                if line.startswith('@@'): stats[label+'_skipped_network_exceptions'] += 1
                if label == 'custom': raise ValueError(f'Unsupported custom rule {line!r}: {e}') from e
    # Batch only simple class/ID selectors with *identical* exclusions.
    # This avoids repeating hundreds of domain exclusions for each slot.
    for scope, entries in grouped.items():
        selectors = list(entries)
        stats['generic_ad_selectors'] += len(selectors)
        trigger = {'url-filter': '.*'}
        if scope: trigger['unless-domain'] = list(scope)
        for start in range(0, len(selectors), 32):
            buckets['cosmetic'].append(rule(trigger, 'css-display-none', ','.join(selectors[start:start+32])))
    for d in allow:
        buckets['site'].append(rule({'url-filter':'.*', 'if-domain':safari_domains([d])}, 'ignore-previous-rules'))
    if upstream:
        # The app refreshes only this prefix from data-only, third-party domain entries.
        stats['rotating'] = len(rotating)
        stats['fixed_hosts'] = sorted(fixed_hosts)
        stats['protected'] = sorted(protected)
        buckets['network'][:0] = [network('||'+d+'^$third-party')[2][0] for d in sorted(rotating)]
    unique, seen = [], set()
    for bucket in buckets.values():
        for r in bucket:
            key = json.dumps(r, sort_keys=True)
            if key not in seen: seen.add(key); unique.append(r)
    validate(unique, cap)
    stats['rules'] = len(unique)
    for r in unique: stats[r['action']['type']] += 1
    return unique, dict(stats)

def validate(rules, cap=CAP):
    if not isinstance(rules, list) or not rules or len(rules) > cap:
        raise ValueError(f'Invalid or excessive rule count: {len(rules)} (limit {cap})')
    for r in rules:
        t, a = r['trigger'], r['action']
        p = t['url-filter']
        if not p.isascii() or len(p) > 1024 or '(?' in p:
            raise ValueError('Unsupported regex')
        re.compile(p, re.ASCII)
        if 'if-domain' in t and 'unless-domain' in t: raise ValueError('Conflicting domains')
        if a['type'] not in ('block','block-cookies','css-display-none','ignore-previous-rules'): raise ValueError('Bad action')
        if a['type'] == 'css-display-none' and not a.get('selector'): raise ValueError('Missing selector')

def download(url):
    req = urllib.request.Request(url, headers={'User-Agent':'QuietBrowse filter updater/1.0'})
    with urllib.request.urlopen(req, timeout=45) as response:
        if not response.geturl().startswith('https://'): raise ValueError('Insecure filter redirect')
        raw = response.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES or len(raw) < 10_000: raise ValueError('Unexpected list size')
    text = raw.decode('utf-8-sig')
    if not text.lstrip().startswith('[Adblock Plus') or '<html' in text[:200].lower():
        raise ValueError('Not an Adblock Plus list')
    return raw, text

def write_atomic(path, content):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix='.'+path.name)
    try:
        with os.fdopen(fd, 'wb') as f: f.write(content)
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument('--offline', action='store_true', help='require both cached feeds (default)')
    mode.add_argument('--download', action='store_true', help='explicitly download both public feeds for the build')
    mode.add_argument('--seed-only', action='store_true', help='generate bundled site fixes, seeds and custom rules without feeds')
    parser.add_argument('--skip-webkit-validation', action='store_true', help='skip real WebKit compilation (not recommended on Mac)')
    args = parser.parse_args()
    allow = [domain(s.split('#',1)[0].strip()) for s in (FILTERS/'allowlist.txt').read_text().splitlines() if s.split('#',1)[0].strip()]
    metadata = {'generated_at':dt.datetime.now(dt.timezone.utc).isoformat(), 'categories':{}, 'mode':'seed'}
    outputs = {}; cache = {}
    for category, (name, url) in SOURCES.items():
        source_path = FILTERS/'cache'/(name+'.txt')
        raw = None; text = ''
        if args.seed_only: pass
        elif not args.download:
            if not source_path.is_file():
                raise ValueError('Missing cached feeds. Download both lists or explicitly use --seed-only.')
            raw = source_path.read_bytes(); text = raw.decode('utf-8-sig')
        else:
            raw, text = download(url); cache[source_path] = raw
        if raw is not None:
            if not text.lstrip().startswith('[Adblock Plus') or ('! title: '+name) not in text[:500].lower():
                raise ValueError('Unexpected filter source')
            metadata['mode'] = 'upstream'
        custom = (FILTERS/('custom-'+category+'.txt')).read_text()
        if category == 'ads':
            # Keep reviewed placements in the fixed part of the list. As for
            # custom rules, unsupported syntax must fail the build loudly.
            custom = (FILTERS/'top-sites.txt').read_text() + '\n' + custom
        rules, stats = compile_lists((FILTERS/(category+'.txt')).read_text(), text,
                                     custom, allow, privacy=category == 'privacy')
        if raw is not None:
            version = re.search(r'^! Version: ([0-9]{12})$',text,re.M)
            if not version or stats.get('rotating',0)<30000: raise ValueError('Incomplete feed')
            stats['version'] = int(version[1])
        stats['source'] = {'name':name, 'url':url, 'sha256': hashlib.sha256(raw).hexdigest(), 'license':'CC BY-SA 3.0', 'attribution':'The EasyList authors'} if raw is not None else {'name':'Bundled seed only'}
        metadata['categories'][category] = stats
        # The app splices validated domains at this byte boundary without
        # deserializing the immutable, signed bundle into 100k dictionaries.
        encoded = json.dumps(rules, separators=(',',':'), ensure_ascii=True).encode()
        stats['bytes'] = len(encoded)
        stats['rules_sha256'] = hashlib.sha256(encoded).hexdigest()
        if stats.get('rotating'):
            prefix = json.dumps(rules[:stats['rotating']], separators=(',',':'), ensure_ascii=True).encode()[:-1]
            if not encoded.startswith(prefix): raise ValueError('Invalid domain prefix')
            stats['rotating_end'] = len(prefix)
        outputs[ROOT/'Extensions'/category.capitalize()/'blockerList.json'] = encoded
    if metadata['mode']=='upstream' and not all('version' in c for c in metadata['categories'].values()):
        raise ValueError('Incomplete cache. Supply both lists or use --seed-only.')
    if sum(category['rules'] for category in metadata['categories'].values()) > CAP:
        raise ValueError('Combined Safari rule limit reached')
    ads, privacy = outputs.values()
    combined = ads[:-1] + b',' + privacy[1:]
    metadata['combined_sha256'] = hashlib.sha256(combined).hexdigest()
    if sys.platform == 'darwin' and not args.skip_webkit_validation:
        with tempfile.TemporaryDirectory() as d:
            candidate = Path(d)/'combined.json'
            candidate.write_bytes(combined)
            subprocess.run(['xcrun','swift',str(ROOT/'tools/validate.swift'),str(candidate)], check=True, timeout=300)
        metadata['webkit_validated'] = True
    else: metadata['webkit_validated'] = False
    for path, data in {**cache, **outputs, ROOT/'App/rules-metadata.json': json.dumps(metadata, indent=2).encode()}.items(): write_atomic(path, data)
    print(json.dumps(metadata, indent=2))

if __name__ == '__main__':
    try: main()
    except (ValueError, OSError, subprocess.SubprocessError) as e:
        print(f'Rule update failed: {e}. Existing rules were not replaced before validation.', file=sys.stderr)
        sys.exit(1)
