"""Score paired four-round runs. Match the original unit normalization."""
from collections import Counter
import json
from pathlib import Path
import re
import sys
import unicodedata

import numpy as np
from rapidfuzz.distance import Levenshtein as Lev

PUNCT = {',', '.', '?', '!', ':', ';', '、'}
TOKEN = re.compile(r"[一-鿿]|[a-zà-öø-ÿ]+|[0-9]+|[,.:;?!、]")


def parse(text, group):
    s = unicodedata.normalize('NFKC', text).casefold().replace('’', "'").replace('。', '.')
    s = re.sub(r"(?<=[a-z])'(?=[a-z])", '', s)
    words, marks = [], {}
    for token in TOKEN.findall(s):
        if token in PUNCT:
            marks[len(words)] = token
        else:
            words.extend(list(token) if group == 'zh' else [token])
    return words, marks


def punctuation(ref, hyp, group):
    a, left = parse(ref, group)
    b, right = parse(hyp, group)
    # Anchor each internal mark to the aligned unit immediately before it.
    mapping = {}
    for tag, i, j, k, l in Lev.opcodes(a, b):
        if tag in ('equal', 'replace'):
            mapping.update(zip(range(i+1, j+1), range(k+1, l+1)))
    left.pop(len(a), None)
    right.pop(len(b), None)
    hits = sum(right.get(mapping.get(i)) == p for i, p in left.items())
    return [hits, len(right), len(left)]


def main():
    data, root = map(Path, sys.argv[1:])
    refs = {x['uid']: x for x in json.loads((data/'manifest.json').read_text())}
    report = {}
    errors = {}
    for model in ['plain', 'punct']:
        trials = [json.loads((root/f'{model}-{i}.json').read_text()) for i in range(1, 5)]
        decoded = [{x['uid']: x['text'] for x in t['rows']} for t in trials]
        hyp = decoded[0]
        assert all(d.keys() == refs.keys() and d == hyp for d in decoded)
        times = [x['ms'] for t in trials for x in t['rows']]
        row = report[model] = dict(load_ms=float(np.median([t['load_ms'] for t in trials])),
                                   peak_bytes=max(t['rss_bytes'] for t in trials),
                                   p50_ms=float(np.median(times)),
                                   p95_ms=float(np.percentile(times, 95)),
                                   rtf=sum(times)/4000/sum(x['seconds'] for x in refs.values()))
        for group in ['zh', 'en', 'mix']:
            ids = [i for i, r in refs.items() if r['group'] == group]
            pairs = [(refs[i]['ref'], hyp[i]) for i in ids]
            token_pairs = [(parse(r, group)[0], parse(h, group)[0]) for r, h in pairs]
            distances = [Lev.distance(a, b) for a, b in token_pairs]
            lengths = [len(a) for a, b in token_pairs]
            errors[model, group] = np.array(distances)
            v = row[group] = dict(errors=sum(distances), units=sum(lengths),
                                  rate=100*sum(distances)/sum(lengths),
                                  endings=dict(Counter(h.rstrip()[-1:] for _, h in pairs
                                                       if re.search(r'[。？！，,.?!]$', h.rstrip()))),
                                  spaced=sum(bool(re.search(r'[，。？！、：；] +', h)) for _, h in pairs))
            if group != 'mix':
                hit, pred, gold = map(sum, zip(*(punctuation(r, h, group) for r, h in pairs)))
                v['interior'] = dict(hit=hit, pred=pred, gold=gold, f1=2*hit/(pred+gold))
            if model == 'punct':
                delta = errors[model, group] - errors['plain', group]
                idx = np.random.default_rng(42).integers(len(ids), size=(10000, len(ids)))
                diff = 100*delta[idx].sum(axis=1)/np.array(lengths)[idx].sum(axis=1)
                v['delta_ci_pp'] = np.percentile(diff, [2.5, 97.5]).tolist()
                v['better_same_worse'] = [int(np.sum(np.sign(delta) == k)) for k in (-1, 0, 1)]
    (root/'summary.json').write_text(json.dumps(report, ensure_ascii=False, indent=2))
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == '__main__':
    main()
