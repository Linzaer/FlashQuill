"""Recreate the original, balanced 120-clip baseline from pinned local shards."""

import argparse
import hashlib
import io
import json
import random
import re
from collections import defaultdict
from pathlib import Path

import pyarrow.parquet as pq
import soundfile as sf


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("shards", type=Path)
    parser.add_argument("output", type=Path, help="New directory for sources.json and data/")
    args = parser.parse_args()
    here = Path(__file__).resolve().parents[1]
    sources = (here / "results/sources.json").read_bytes()
    hashes = json.loads((here.parent / "benchmarks/punct/hashes.json").read_text())
    args.output.mkdir(parents=True, exist_ok=False)
    (args.output / "sources.json").write_bytes(sources)
    out = args.output / "data"
    out.mkdir()
    manifest = []
    for group, source in json.loads(sources).items():
        file = args.shards / source["file"]
        with file.open("rb") as inp:
            if hashlib.file_digest(inp, "sha256").hexdigest() != source["sha256"]:
                raise ValueError("Invalid dataset version: " + str(file))
        items = defaultdict(list)
        for idx, batch in enumerate(pq.ParquetFile(file).iter_batches(batch_size=1)):
            row = batch.to_pylist()[0]
            text = row.get("raw_transcription", row["transcription"]).strip()
            if group == "mix" and (
                row["language"] != "mixed"
                or "[" in text
                or not re.search("[一-鿿]", text)
                or not re.search("[a-zA-Z]{2}", text)
            ):
                continue
            if group == "zh" and re.search("[a-zA-Z]", text):
                continue
            raw = row["audio"]["bytes"]
            with sf.SoundFile(io.BytesIO(raw)) as f:
                sec = len(f) / f.samplerate
                if f.samplerate != 16000 or f.channels != 1 or not 2 <= sec <= 15:
                    continue
            item = {
                "group": group,
                "row": idx,
                "source_id": row["id"],
                "source_path": row["audio"]["path"],
                "speaker": row.get("original_speaker_id"),
                "gender": row.get("gender"),
                "ref": text,
                "seconds": sec,
                "uid": f"{group}-{idx}",
                "sha256": hashlib.sha256(raw).hexdigest(),
            }
            items[row.get("original_speaker_id", row.get("gender"))].append((item, raw))
        rng = random.Random(20261215)
        seen = set()
        for key in sorted(items):
            rng.shuffle(items[key])
            count = 0
            for item, raw in items[key]:
                if item["ref"] in seen:
                    continue
                seen.add(item["ref"])
                manifest.append(item)
                (out / (item["uid"] + ".wav")).write_bytes(raw)
                count += 1
                if count == 20:
                    break
        if len(seen) != 40:
            raise ValueError("Incorrect group size: " + group)
    result = json.dumps(manifest, ensure_ascii=False, indent=1).encode()
    if hashlib.sha256(result).hexdigest() != hashes["manifest_sha256"]:
        raise ValueError("Manifest differs from the original benchmark")
    (out / "manifest.json").write_bytes(result)
    print("Verified", len(manifest), "original recordings")


if __name__ == "__main__":
    main()
