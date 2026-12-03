#!/usr/bin/env python3
"""Rows that the live final-* run got right but a replay (default dir /tmp/due_ab2) now gets wrong, and the reverse."""
import json,glob,sys
d0=sys.argv[1] if len(sys.argv)>1 else '/tmp/due_ab2'
for d in sorted(glob.glob(d0+'/*_ab-*')):
    n=d.split('_ab-')[1]; src=sorted(glob.glob(f'eval/runs/*_final-{n}'))[-1]
    old={json.loads(l)['input']:json.loads(l) for l in open(src+'/results.jsonl')}
    for l in open(d+'/results.jsonl'):
        r=json.loads(l); o=old.get(r['input'])
        if not o: continue
        if o['finalCorrect'] and not r['finalCorrect']: print('BROKE',n,'|',r['input'][:70],'| exp',r['expected'],'| got',r['predicted'][:60])
        if (not o['finalCorrect']) and r['finalCorrect']: print('FIXED',n,'|',r['input'][:70])
