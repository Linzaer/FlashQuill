"""macOS, one engine per process. Measure input PCM through returned UTF-8 text."""

import ctypes
import json
import os
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import soundfile as sf

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1] / "benchmarks/memory"))
from measure import evaluate, read, sha


def check(cond, msg):
    if not cond:
        raise RuntimeError(msg)


def prepare(data, working):
    refs = read(data / "manifest.json")
    ids = set()
    for r in refs:
        uid = r["uid"]
        check(uid not in ids and uid and Path(uid).name == uid and "\n" not in uid, "Bad or duplicate ID")
        ids.add(uid)
        f = data / (uid + ".wav")
        check(sha(f) == r["sha256"], "Invalid WAV checksum for " + uid)
        x, rate = sf.read(f, dtype="float32")
        check(rate == 16000 and x.ndim == 1 and 400 <= len(x) <= 15 * rate, "Unsupported audio for " + uid)
        x.tofile(working / (uid + ".f32"))
    return refs


def sample_cpu(pid):
    lib = ctypes.CDLL(None)
    rate = (ctypes.c_uint32 * 2)()
    buf = (ctypes.c_uint64 * 37)()
    check(lib.mach_timebase_info(ctypes.byref(rate)) == 0, "timebase")
    check(lib.proc_pid_rusage(pid, 4, ctypes.byref(buf)) == 0, "rusage")
    return (buf[2] + buf[3]) * rate[0] / rate[1] * 1e-9


def measure(name, args, k, working, refs, order):
    env = os.environ.copy()
    for key in ("MEM_THRESHOLD", "BENCH_WORDS", "BENCH_UNSPLIT_30"):
        env.pop(key, None)
    if name in ("xasr", "xasr_onnx", "sensevoice_onnx"):
        if "SHERPA_ONNX_LIB_DIR" in env:
            env["DYLD_LIBRARY_PATH"] = env["SHERPA_ONNX_LIB_DIR"]
    if name == "sensevoice_onnx":
        env.update(MODEL_TYPE="sense_voice", BENCH_SENSE_ITN="1")
        cmd = [args.bench, "sense", "cpu", args.resources / "model.int8.onnx", args.resources / "tokens.txt"]
    elif name == "xasr_onnx":
        env.update(MODEL_TYPE="transducer")
        cmd = [args.bench, "offline", "cpu", *args.models, args.resources / "tokens.txt"]
    elif name == "xasr":
        env.update(MODEL_TYPE="transducer", MEM_THRESHOLD="262144")
        cfg = args.resources / "compact.conf"
        cmd = [args.bench, "offline", "cpu:" + str(cfg)] + [
            args.resources / x for x in ("encoder.ort", "decoder.ort", "joiner.ort", "tokens.txt")
        ]
    else:
        cmd = [args.cli, "--model", args.model, "--bench"]
        if name == "resident":
            cmd.append("--resident")
    start = time.perf_counter()
    p = subprocess.Popen(
        cmd, cwd=working, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
    )

    def event(phase):
        line = p.stdout.readline()
        check(line, f"{name} stopped before {phase}")
        obj = json.loads(line)
        check(obj["phase"] == phase, "Unexpected protocol phase")
        return obj

    def one(uid):
        p.stdin.write(uid + "\n")
        p.stdin.flush()
        row = event("decode")
        check(row["uid"] == uid and row["segments"] == 1, "Expected unsplit " + uid)
        return row

    try:
        before, ready = event("before"), event("ready")
        if name in ("xasr", "xasr_onnx"):
            check(ready.get("xasr_itn"), "Rebuild the benchmark with the xasr-itn feature")
        startup = (time.perf_counter() - start) * 1000
        warm = [next(r["uid"] for r in refs if r["group"] == g) for g in ("zh", "en", "mix")]
        first = one(warm[0])
        first_wall = (time.perf_counter() - start) * 1000
        for uid in warm[1:]:
            one(uid)
        t = sample_cpu(p.pid)
        rows = [one(uid) for uid in order]
        cpu = sample_cpu(p.pid) - t
        p.stdin.close()
        released = event("released")
        _, status, usage = os.wait4(p.pid, 0)
        p.returncode = os.waitstatus_to_exitcode(status)
        check(p.returncode == 0, name + " failed")
    finally:
        if p.poll() is None:
            p.terminate()
            p.wait()
        p.stdout.close()
    texts = {x["uid"]: x["text"] for x in rows}
    check(first["text"] == texts[warm[0]], "First and warm outputs disagree")
    scores = evaluate(refs, texts)
    timings = np.array([x["ms"] for x in rows])
    metrics = {
        "load_ms": ready["ms"],
        "start_to_ready_ms": startup,
        "first_decode_ms": first["ms"],
        "start_to_first_text_ms": first_wall,
        "p50_ms": float(np.median(timings)),
        "p95_ms": float(np.percentile(timings, 95)),
        "p99_ms": float(np.percentile(timings, 99)),
        "max_ms": float(np.max(timings)),
        "elapsed_s": float(timings.sum() / 1000),
        "cpu_s": cpu,
        "peak_phys_mb": released["max_footprint"] / 1e6,
        "peak_rss_mb": usage.ru_maxrss / 1e6,
        "last_phys_mb": rows[-1]["footprint"] / 1e6,
        "last_rss_mb": rows[-1]["rss"] / 1e6,
        "lifecycle_cpu_s": usage.ru_utime + usage.ru_stime,
    }
    report = {
        "name": name,
        "trial": k,
        "before": before,
        "ready": ready,
        "first": first,
        "metrics": metrics,
        "scores": scores,
        "rows": rows,
        "released": released,
    }
    (args.output / f"{name}-{k}.json").write_text(json.dumps(report, ensure_ascii=False))
    print(
        name,
        k,
        " ".join(
            f"{x}={metrics[x]:.2f}" for x in ("p50_ms", "p95_ms", "peak_phys_mb", "peak_rss_mb", "cpu_s")
        ),
        flush=True,
    )
    return report
