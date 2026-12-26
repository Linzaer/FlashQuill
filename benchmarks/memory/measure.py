"""macOS arm64 memory harness. Never mix harness or conversion RSS with recognizer RSS."""
import hashlib
import json
import os
from pathlib import Path
import random
import subprocess
import sys

import numpy as np
import soundfile as sf

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / 'punct'))
from score import Lev, parse, punctuation


def read(path):
    return json.loads(path.read_text())


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def evaluate(refs, output):
    scores = {}
    for g in ['zh', 'en', 'mix']:
        pairs = [(r['ref'], output[r['uid']]) for r in refs if r['group']==g]
        units = [(parse(a,g)[0],parse(b,g)[0]) for a,b in pairs]
        errors = sum(Lev.distance(a,b) for a,b in units)
        scores[g] = dict(errors=errors, n=sum(len(a) for a,b in units))
        if g != 'mix':
            tp,pred,total = map(sum,zip(*(punctuation(a,b,g) for a,b in pairs)))
            scores[g]['punct_f1'] = 2*tp/(pred+total)
    return scores


def main():
    binary, data, model, ort, out = (Path(v).resolve() for v in sys.argv[1:6])
    out.mkdir()
    refs = read(data/'manifest.json')
    hashes = read(HERE.parent/'punct/hashes.json')
    assert sha(data/'manifest.json') == hashes['manifest_sha256']
    keys = []
    for row in refs:
        k = row['uid']
        assert k.isascii() and k.replace('-', '').isalnum()
        file = data/(k+'.wav')
        assert sha(file) == row['sha256']
        x, sr = sf.read(file, dtype='float32')
        assert sr == 16000 and x.ndim == 1 and len(x)==round(row['seconds']*sr)
        x.astype('<f4').tofile(out/(k+'.f32'))
        keys.append(k)
    assert len(set(keys)) == len(keys) == 120
    for name, meta in hashes['punct'].items():
        assert sha(model/name) == meta['sha256']
    original = [next(model.glob(k+'*.onnx')) for k in ('encoder','decoder','joiner')]
    optimized = [ort/(k+'.ort') for k in ('encoder','decoder','joiner')]
    words = '/'.join(v for v in read(HERE.parent/'hotwords/dictionary.json').values() if v)
    (out/'build.json').write_text(json.dumps({v.name:sha(v) for v in
        [binary,*original,*optimized,HERE/'compact.conf']},indent=2))
    raw = b''.join((out/(k+'.f32')).read_bytes() for k in keys[:12])
    for n in [10, 30]:
        (out/f'span{n}.f32').write_bytes(raw[:64000*n])
    for i in range(60):
        buf = (out/(keys[i]+'.f32')).read_bytes()
        (out/f'chunk{i}.f32').write_bytes((buf*6)[:640000])
    summary = {}
    transcripts = {}

    def run(name, ids, compact, hot=False, explicit=False, whole=True, comparison=None):
        env = os.environ.copy()
        for k in ('MODEL_TYPE','BENCH_WORDS','MEM_THRESHOLD','BENCH_UNSPLIT_30'):
            env.pop(k,None)
        provider = 'cpu'
        paths = original
        if explicit or compact:
            env['MODEL_TYPE']='transducer'
        if compact:
            provider += ':'+str(HERE/'compact.conf')
            env['MEM_THRESHOLD']='262144'
            paths = optimized
        if name == 'compact-30s':
            env['BENCH_UNSPLIT_30']='1'
        if hot:
            env['BENCH_WORDS']=words
        order = (keys[::40] if whole else [])+ids
        file=out/(name+'.jsonl')
        with file.open('x') as log:
            p = subprocess.Popen([binary,'offline',provider,*paths,model/'tokens.txt'],
                stdin=subprocess.PIPE, stdout=log, text=True, env=env, cwd=out)
            p.stdin.write('\n'.join(order)+'\n')
            p.stdin.close()
            _,status,usage=os.wait4(p.pid,0)
            p.returncode=os.waitstatus_to_exitcode(status)
            if p.returncode:
                raise RuntimeError((name,p.returncode))
        rows=list(map(json.loads,file.read_text().splitlines()))
        assert [r['uid'] for r in rows[2:-1]]==order and rows[-1]['phase']=='released'
        assert usage.ru_maxrss>=max(r['rss'] for r in rows)
        measured=rows[5:-1] if whole else rows[2:-1]
        times=[r['ms'] for r in measured]
        r=summary[name]=dict(count=len(ids),peak_rss=usage.ru_maxrss,
            peak_phys=rows[-1]['max_footprint'],load_ms=rows[1]['ms'],
            ready_rss=rows[1]['rss'],ready_phys=rows[1]['footprint'],
            final_rss=rows[-2]['rss'],final_phys=rows[-2]['footprint'],
            released_rss=rows[-1]['rss'],released_phys=rows[-1]['footprint'],
            p50=float(np.median(times)),p95=float(np.percentile(times,95)))
        if whole:
            texts=transcripts[name]={x['uid']:x['text'] for x in measured}
            assert set(texts)==set(keys)
            r.update(evaluate(refs,texts))
            if comparison:
                r['text_changes']=sum(texts[k]!=transcripts[comparison][k] for k in keys)
        print(name, 'peak RSS / phys MB',round(r['peak_rss']/1e6,2),round(r['peak_phys']/1e6,2),
              'p50',round(r['p50'],1), 'changes',r.get('text_changes'),flush=True)
        (out/'summary.json').write_text(json.dumps(summary,indent=2))

    order=keys.copy()
    random.Random(102).shuffle(order)
    run('baseline',order,False)
    run('compact',order,True,comparison='baseline')
    run('compact-hot',order,True,True)
    run('baseline-hot',order,False,True,comparison='compact-hot')
    run('compact-reverse',order[::-1],True,comparison='compact')
    run('compact-10s',['span10'],True,whole=False)
    run('compact-30s',['span30'],True,whole=False)
    run('compact-chunks',[f'chunk{i}' for i in range(60)],True,hot=True,whole=False)


if __name__=='__main__':
    main()
