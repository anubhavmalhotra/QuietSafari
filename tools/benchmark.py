#!/usr/bin/env python3
"""Replay a DuckDuckGo extension-tds.json snapshot offline. Counts host matches only."""
from pathlib import Path
import argparse
import hashlib
import json
import sys
root = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'tests'))
from test_rules import blocked

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('snapshot',type=Path)
    parser.add_argument('--rules',type=Path,default=root/'Extensions')
    args=parser.parse_args()
    data=args.snapshot.read_bytes()
    trackers=json.loads(data)['trackers']
    domains=[v['domain'] for v in sorted(trackers.values(),key=lambda v:(-v['prevalence'],v['domain']))
             if v['default']=='block' and 'Advertising' in v.get('categories',[])][:100]
    if len(domains)!=100: raise ValueError("Expected 100 advertising hosts")
    ads,privacy=[json.loads((args.rules/s/'blockerList.json').read_text()) for s in ('Ads','Privacy')]
    def hits(group):
        return {d for d in domains if blocked(group,'https://'+d+'/',page='https://publisher.example/')}
    a,p=hits(ads),hits(privacy)
    print('Snapshot',hashlib.sha256(data).hexdigest())
    print('Third-party script matches, 100 domains. Ads',len(a),'Privacy',len(p),'Together',len(a|p))
    print('Unmatched roots (shared services may need path rules)',sorted(set(domains)-(a|p)))

if __name__=='__main__': main()
