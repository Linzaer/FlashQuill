"""Compare the packaged engine with two stock sherpa-onnx INT8 models."""
import argparse
import json
import os
import platform
import random
import statistics
import subprocess
import tempfile
from pathlib import Path
from types import SimpleNamespace

from compare import check, measure, prepare, read, sha

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("bench", "data", "xasr", "sense", "out"):
        parser.add_argument("--" + key, type=Path, required=True)
    parser.add_argument("--app", type=Path, default=ROOT / "dist/FlashQuill.app")
    a = parser.parse_args()
    for key in ("BENCH_WIDE", "XASR_FORCE_NEON", "BENCH_SENSE_ITN"):
        os.environ.pop(key, None)
    app = a.app.resolve() / "Contents"
    x, sv = a.xasr.resolve(), a.sense.resolve()
    manifest = a.data / "manifest.json"
    hashes = read(ROOT / "benchmarks/punct/hashes.json")
    check(sha(manifest) == hashes["manifest_sha256"], "Expected the pinned 120-clip sample")
    for name, meta in hashes["punct"].items():
        check(sha(x / name) == meta["sha256"], "Unexpected X-ASR file: " + name)
    check(sha(app / "Resources/tokens.txt") == sha(x / "tokens.txt"), "X-ASR vocabulary mismatch")
    models = [x / next(f for f in hashes["punct"] if f.startswith(part))
              for part in ("encoder", "decoder", "joiner")]
    for name, expected in {
        "model.int8.onnx": "c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51",
        "tokens.txt": "f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc",
    }.items():
        check(sha(sv / name) == expected, "Unexpected SenseVoice file: " + name)
    engines = {
        "native": SimpleNamespace(cli=app / "MacOS/xasr", model=app / "Resources/model.xai"),
        "xasr_onnx": SimpleNamespace(bench=a.bench.resolve(), resources=x, models=models),
        "sensevoice_onnx": SimpleNamespace(bench=a.bench.resolve(), resources=sv),
    }
    files = [manifest, a.bench, engines["native"].cli, engines["native"].model,
             *models, x / "tokens.txt", sv / "model.int8.onnx", sv / "tokens.txt"]
    report = {
        "cpu": subprocess.check_output(["sysctl", "-n", "machdep.cpu.brand_string"], text=True).strip(),
        "macOS": platform.mac_ver()[0],
        "models": [x.name, sv.name],
        "sha256": {str(i) + "-" + f.name: sha(f) for i, f in enumerate(files)},
        "rounds": [],
        "resource_rounds": [],
    }
    texts = {}
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        refs = prepare(a.data, work)
        ids = [r["uid"] for r in refs]
        check(len(set(ids)) == len(refs) == 120, "Duplicate or missing clips")
        report["seconds"] = [r["seconds"] for r in refs]
        for k in range(3):
            order = ids.copy()
            random.Random(102 + k).shuffle(order)
            names = list(engines)
            trial = {}
            resources = {}
            for name in names[k:] + names[:k]:
                args = engines[name]
                args.output = work
                result = measure(name, args, k, work, refs, order)
                resources[name] = {key: result["metrics"][key]
                                   for key in ("cpu_s", "peak_phys_mb", "peak_rss_mb")}
                text = {r["uid"]: r["text"] for r in result["rows"]}
                check(texts.setdefault(name, text) == text, "Unstable output: " + name)
                times = {r["uid"]: r["ms"] for r in result["rows"]}
                trial[name] = [round(times[uid], 6) for uid in ids]
            report["rounds"].append(trial)
            report["resource_rounds"].append(resources)
    report["matching_xasr_outputs"] = sum(texts["native"][uid] == texts["xasr_onnx"][uid] for uid in ids)
    p50 = {name: statistics.median(statistics.median(r[name]) for r in report["rounds"]) for name in engines}
    report["median_ms"] = p50
    for key in ("peak_phys_mb", "peak_rss_mb"):
        report[key] = {name: max(r[name][key] for r in report["resource_rounds"]) for name in engines}
    report["cpu_ms_per_clip"] = {
        name: statistics.median(r[name]["cpu_s"] for r in report["resource_rounds"]) * 1000 / len(ids)
        for name in engines
    }
    report["latency_reduction_percent"] = {
        name: 100 * (1 - p50["native"] / p50[name]) for name in engines if name != "native"
    }
    a.out.write_text(json.dumps(report, indent=2) + "\n")
    print(p50, report["latency_reduction_percent"], report["matching_xasr_outputs"])


if __name__ == "__main__":
    main()
