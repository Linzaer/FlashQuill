"""Offline X-ASR punct-int8. Reorder original weights, preserving every coefficient."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import tempfile

import numpy as np
import onnx
from onnx.numpy_helper import to_array


def pack(source, out):
    expected = json.loads((Path(__file__).resolve().parents[2] / "benchmarks/punct/hashes.json").read_text())["punct"]
    paths = {}
    for name, meta in expected.items():
        path = source / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != meta["sha256"]:
            raise ValueError(f"Unsupported X-ASR weights or vocabulary: {name}")
        paths[name.split("-")[0]] = path

    def load(key):
        graph = onnx.load(paths[key]).graph
        return graph, {t.name: to_array(t) for t in graph.initializer}

    graph, w = load("encoder")
    nodes = {n.name: n for n in graph.node}
    out.write(bytes(64))

    def put(a):
        a = np.asarray(a)
        if a.dtype not in (np.float32, np.int8, np.int32, np.uint32):
            raise TypeError(str(a.dtype))
        out.write(a.tobytes())

    def mat(path, bias):
        n = nodes[path + "/MatMul_quant"]
        key = n.input[1].removesuffix("_quantized")
        weight = w[n.input[1]]
        k, d = weight.shape
        if weight.dtype != np.int8 or k % 16 or w[key + "_zero_point"] != 0:
            raise ValueError(path)
        # K runs in groups of four bytes. Each SME tile sees 32 output channels.
        pad = -d % 32
        b = np.pad(weight, ((0, 0), (0, pad)))
        put(w[key + "_scale"])
        put(b.sum(axis=0, dtype=np.int32))
        put(np.pad(w[bias] if bias else np.zeros(d, np.float32), (0, pad)))
        out.write(bytes(-out.tell() % 128))
        put(b.reshape(k // 4, 4, -1, 32).transpose(2, 0, 3, 1))

    def norm(name):
        put(w[name + ".log_scale"])
        put(w[name + ".bias"])

    for name in ["conv.0", "conv.4", "conv.7", "convnext.depthwise_conv",
                 "convnext.pointwise_conv1", "convnext.pointwise_conv2"]:
        key = "encoder_embed." + name
        put(w[key + ".weight"].transpose(1, 2, 3, 0))
        put(w[key + ".bias"])
    mat("/encoder_embed/out", "encoder_embed.out.bias")
    norm("encoder_embed.out_norm")
    # Every stack has the same positional table. Use just the centre for <=15 s.
    table = to_array(graph.node[0].attribute[0].t)
    assert all(np.array_equal(table, to_array(graph.node[i].attribute[0].t)) for i in range(6))
    put(table[1999 - 750:2000 + 750])

    def down(name):
        put(w[nodes[name + "/Mul_2"].input[1]])

    for stage, count in enumerate((2, 2, 4, 5, 4, 2)):
        base = f"/encoder/{stage}/"
        key = f"encoder.encoders.{stage}."
        if stage:
            down(base + "downsample")
        for layer in range(count):
            wp = key + ("encoder." if stage else "") + f"layers.{layer}."
            nprefix = base + (f"encoder/{layer}/" if stage else f"layers.{layer}/")

            def linear(name):
                bias = None if name.endswith("linear_pos") else wp + name + ".bias"
                mat(nprefix + name.replace(".", "/"), bias)

            def pair(name):
                linear(name + ".in_proj")
                linear(name + ".out_proj")

            def conv(i):
                name = f"conv_module{i}"
                linear(name + ".in_proj")
                for kind in ("causal_conv", "chunkwise_conv"):
                    k = wp + name + ".depthwise_conv." + kind
                    put(w[k + ".weight"][:, 0, :].T)
                    put(w[k + ".bias"])
                # First/last frame-dependent scales of the chunkwise branch.
                node = nodes[nprefix + name + "/depthwise_conv/If"]
                branch = next(a.g for a in node.attribute if a.name == "else_branch")
                for o in branch.output:
                    cat = next(n for n in branch.node if o.name in n.output)
                    put(next(w[x] for x in cat.input if x in w).T)
                linear(name + ".out_proj")

            linear("self_attn_weights.in_proj")
            linear("self_attn_weights.linear_pos")
            pair("feed_forward1")
            pair("nonlin_attention")
            pair("self_attn1")
            conv(1)
            pair("feed_forward2")
            put(w[wp + "bypass_mid.bypass_scale"])
            pair("self_attn2")
            conv(2)
            pair("feed_forward3")
            norm(wp + "norm")
            put(w[wp + "bypass.bypass_scale"])
        if stage:
            put(w[key + "out_combiner.bypass_scale"])
    down("/encoder/downsample_output")
    mat("/encoder_proj", "encoder_proj.bias")
    _, decoder = load("decoder")
    for k in ("decoder.embedding.weight", "decoder.conv.weight", "decoder_proj.weight", "decoder_proj.bias"):
        put(decoder[k])
    _, joiner = load("joiner")
    a = joiner["output_linear.weight_quantized"]
    assert a.shape == (512, 5000) and joiner["output_linear.weight_zero_point"] == 0
    put(joiner["output_linear.weight_scale"])
    pad = -a.shape[1] % 64
    a = np.pad(a, ((0, 0), (0, pad)))
    put(np.pad(joiner["output_linear.bias"], (0, pad)))
    put(a.sum(axis=0, dtype=np.int32))
    out.write(bytes(-out.tell() % 128))
    put(a.reshape(128, 4, -1, 64).transpose(2, 0, 3, 1))

    tokens = []
    for i, line in enumerate(paths["tokens.txt"].read_text().splitlines()):
        word, idx = line.rsplit(" ", 1)
        assert int(idx) == i
        tokens.append(word.replace("▁", " ").encode())
    assert len(tokens) == 5000
    put(np.cumsum([0] + list(map(len, tokens)), dtype=np.uint32))
    out.write(b"".join(tokens))
    size = out.tell()
    out.seek(0)
    out.write(struct.pack("<8sQ", b"XASR0004", size))
    print(f"X-ASR offline, {size:,} bytes")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("source", type=Path)
    p.add_argument("output", type=Path)
    args = p.parse_args()
    with tempfile.NamedTemporaryFile(dir=args.output.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            pack(args.source, f)
            f.close()
            tmp.replace(args.output)
        finally:
            tmp.unlink(missing_ok=True)
