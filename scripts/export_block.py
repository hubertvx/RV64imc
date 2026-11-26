#!/usr/bin/env python3
"""
complete DeiT-Tiny Transformer block (block 0) in integer arithmetic.

  LayerNorm -> QKV (FC) -> Q x K^T -> softmax -> attn x V -> proj (FC) -> residual add
  -> LayerNorm -> FC1 -> GELU -> FC2 -> residual add

script does
  1. finds the block's tensors in the LiteRT graph
  2. calibrates the three activation scales that quantize_w8a8.py does not have
  3. runs an integer-only numpy reference of the block (the specification of src/kernels/block_ops.c)
  4. reports the error of the integer block against the float model on evaluation images
  5. writes build/gen_block/block.bin and block.h for src/bench/bench_block.c.

"""

import argparse
import glob
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from quantize_w8a8 import Model, PERCENTILE, preprocess, requantize

TOKENS, DIM, HIDDEN, HEADS, HEAD_DIM = 197, 192, 768, 3, 64
PAD = 208  # 197 tokens padded to a multiple of 16 for the packed kernels
SQRTC_Q16 = int(round(math.sqrt(DIM) * (1 << 16)))
BLOCK = "blocks_0_"


# find the block in the graph
def block_tensors(model):
    """Return {role: tensor index} by walking the graph from the block's four weight layers."""
    ops = model.it._get_ops_details()
    producer = {o["outputs"][0]: o for o in ops}
    T = model.tensors

    def inputs(t, kind):
        o = producer[t]
        assert (
            o["op_name"] == kind
        ), f"expected {kind} to produce {T[t]['name']}, found {o['op_name']}"
        return [i for i in o["inputs"] if i >= 0]

    def layer(name):
        return next(l for l in model.layers if l["name"] == BLOCK + name)

    def layer_norm(out):
        scaled, beta = inputs(out, "ADD")
        norm, gamma = inputs(scaled, "MUL")
        centered, _ = inputs(norm, "MUL")
        x, _ = inputs(centered, "SUB")
        return x, gamma, beta

    t = {}
    t["ln1"] = layer("attn_qkv")["in"]
    t["x"], t["gamma1"], t["beta1"] = layer_norm(t["ln1"])
    t["qkv"] = layer("attn_qkv")["out"]
    t["proj"] = layer("attn_proj")["out"]
    t["ln2"] = layer("mlp_fc1")["in"]
    t["add1"], t["gamma2"], t["beta2"] = layer_norm(t["ln2"])
    t["fc1"] = layer("mlp_fc1")["out"]
    t["gelu"] = layer("mlp_fc2")["in"]
    t["fc2"] = layer("mlp_fc2")["out"]
    t["out"] = next(
        o["outputs"][0]
        for o in ops
        if o["op_name"] == "ADD" and set(o["inputs"][:2]) == {t["add1"], t["fc2"]}
    )
    return t


def calibrate(model, t, images):
    amax = {k: 0.0 for k in ("x", "add1", "out")}
    for p in images:
        model.run(preprocess(p))
        for k in amax:
            amax[k] = max(
                amax[k], float(np.percentile(np.abs(model.get(t[k])), PERCENTILE))
            )
    return {k: v / 127 for k, v in amax.items()}


def build_params(model, npz, t, extra):
    def layer(name):
        d = {k: npz[f"{BLOCK}{name}__{k}"] for k in ("w_q", "b_q", "mult", "shift")}
        d["s_in"], d["s_out"] = float(npz[f"{BLOCK}{name}__s_in"]), float(
            npz[f"{BLOCK}{name}__s_out"]
        )
        return d

    p = {n: layer(n) for n in ("attn_qkv", "attn_proj", "mlp_fc1", "mlp_fc2")}
    qkv, proj, fc1, fc2 = p["attn_qkv"], p["attn_proj"], p["mlp_fc1"], p["mlp_fc2"]

    for name, gamma, beta, s_y in (
        ("ln1", "gamma1", "beta1", qkv["s_in"]),
        ("ln2", "gamma2", "beta2", fc1["s_in"]),
    ):
        g = model.get(t[gamma]).reshape(-1).astype(np.float64)
        b = model.get(t[beta]).reshape(-1).astype(np.float64)
        p[name] = dict(
            gamma=np.round(g / s_y * (1 << 16)).astype(np.int32),
            beta=np.round(b / s_y * (1 << 30)).astype(np.int64),
        )

    # softmax: score = acc * s_q * s_k / sqrt(64); table index = (max - acc) * score_step * 32
    step = qkv["s_out"] ** 2 * 0.125 * 32
    shift = 15 - math.floor(math.log2(step))
    p["softmax"] = dict(
        mult=int(round(step * (1 << shift))),
        shift=shift,
        lut=np.array(
            [round(127 * math.exp(-i / 32)) for i in range(256)], dtype=np.int8
        ),
    )
    # attention output: acc * (s_v / s_out) / sum(p)
    p["attn_ratio_q20"] = int(round(qkv["s_out"] / proj["s_in"] * (1 << 20)))

    for name, s_a, s_b, s_o in (
        ("add1", extra["x"], proj["s_out"], extra["add1"]),
        ("add2", extra["add1"], fc2["s_out"], extra["out"]),
    ):
        p[name] = (int(round(s_a / s_o * (1 << 20))), int(round(s_b / s_o * (1 << 20))))

    v = np.arange(-128, 128) * fc1["s_out"]
    g = 0.5 * v * (1 + np.array([math.erf(a / math.sqrt(2)) for a in v]))
    p["gelu_lut"] = np.clip(np.round(g / fc2["s_in"]), -128, 127).astype(np.int8)
    return p


def sat8(v):
    return np.clip(v, -128, 127).astype(np.int8)


def layernorm(x, ln):
    out = np.empty_like(x)
    gamma, beta = ln["gamma"].astype(np.int64), ln["beta"]
    for i, row in enumerate(x.astype(np.int64)):
        d = DIM * row - row.sum()
        ss = int((d * d).sum())
        inv = (SQRTC_Q16 << 24) // math.isqrt(ss << 16) if ss else 0
        z = (d * inv) >> 18
        out[i] = sat8((gamma * z + beta + (1 << 29)) >> 30)
    return out


def fc(x, layer):
    acc = x.astype(np.int64) @ layer["w_q"].T.astype(np.int64) + layer["b_q"]
    return requantize(
        acc, layer["mult"].astype(np.int64), layer["shift"].astype(np.int64)
    )


def attention(qkv, sm, ratio):
    out = np.empty((TOKENS, DIM), dtype=np.int8)
    for h in range(HEADS):
        q, k, v = (
            qkv[:, part * DIM + h * HEAD_DIM : part * DIM + (h + 1) * HEAD_DIM].astype(
                np.int64
            )
            for part in range(3)
        )
        scores = q @ k.T
        diff = scores.max(axis=1, keepdims=True) - scores
        index = np.minimum(
            (diff * sm["mult"] + (1 << (sm["shift"] - 1))) >> sm["shift"], 255
        )
        probs = sm["lut"][index].astype(np.int64)  # 0..127, the row maximum is 127
        acc = probs @ v
        row_mult = (ratio << 16) // probs.sum(axis=1, keepdims=True)
        out[:, h * HEAD_DIM : (h + 1) * HEAD_DIM] = sat8(
            (acc * row_mult + (1 << 35)) >> 36
        )
    return out


def residual_add(a, b, k):
    return sat8(
        (a.astype(np.int64) * k[0] + b.astype(np.int64) * k[1] + (1 << 19)) >> 20
    )


def run_block(x, p):
    s = {}
    s["ln1"] = layernorm(x, p["ln1"])
    s["qkv"] = fc(s["ln1"], p["attn_qkv"])
    s["attn"] = attention(s["qkv"], p["softmax"], p["attn_ratio_q20"])
    s["proj"] = fc(s["attn"], p["attn_proj"])
    s["add1"] = residual_add(x, s["proj"], p["add1"])
    s["ln2"] = layernorm(s["add1"], p["ln2"])
    s["fc1"] = fc(s["ln2"], p["mlp_fc1"])
    s["gelu"] = p["gelu_lut"][s["fc1"].astype(np.int16) + 128]
    s["fc2"] = fc(s["gelu"], p["mlp_fc2"])
    s["out"] = residual_add(s["add1"], s["fc2"], p["add2"])
    return s


# ------------------------------------------------------------------ export
class Blob:
    def __init__(self):
        self.data, self.defs = bytearray(), []

    def add(self, name, array, dtype):
        self.data += b"\0" * (-len(self.data) % 8)
        self.defs.append(f"#define OFF_{name} {len(self.data)}u")
        self.data += np.ascontiguousarray(array, dtype=dtype).tobytes()


def export(out_dir, x, p, s):
    blob = Blob()
    blob.add("X", x, "i1")
    for name in ("attn_qkv", "attn_proj", "mlp_fc1", "mlp_fc2"):
        u = name.upper()
        blob.add(f"{u}_W", p[name]["w_q"], "i1")
        blob.add(f"{u}_B", p[name]["b_q"], "<i4")
        blob.add(f"{u}_MULT", p[name]["mult"], "<i4")
        blob.add(f"{u}_SHIFT", p[name]["shift"], "<i4")
    for name in ("ln1", "ln2"):
        blob.add(f"{name.upper()}_GAMMA", p[name]["gamma"], "<i4")
        blob.add(f"{name.upper()}_BETA", p[name]["beta"], "<i8")
    blob.add("EXP_LUT", p["softmax"]["lut"], "i1")
    blob.add("GELU_LUT", p["gelu_lut"], "i1")
    for name, value in s.items():
        blob.add(f"EXP_{name.upper()}", value, "i1")

    os.makedirs(out_dir, exist_ok=True)
    open(os.path.join(out_dir, "block.bin"), "wb").write(blob.data)
    with open(os.path.join(out_dir, "block.h"), "w") as f:
        f.write(
            "/* generated by scripts/export_block.py - do not edit */\n#ifndef BLOCK_H\n#define BLOCK_H\n"
        )
        f.write(
            f"#define TOKENS {TOKENS}\n#define DIM {DIM}\n#define HIDDEN {HIDDEN}\n#define HEADS {HEADS}\n"
            f"#define HEAD_DIM {HEAD_DIM}\n#define PAD_TOKENS {PAD}\n#define SQRTC_Q16 {SQRTC_Q16}\n"
        )
        f.write(
            f"#define SOFTMAX_MULT {p['softmax']['mult']}\n#define SOFTMAX_SHIFT {p['softmax']['shift']}\n"
        )
        f.write(f"#define ATTN_RATIO_Q20 {p['attn_ratio_q20']}\n")
        for name in ("add1", "add2"):
            f.write(
                f"#define {name.upper()}_KA {p[name][0]}\n#define {name.upper()}_KB {p[name][1]}\n"
            )
        f.write("\n".join(blob.defs) + "\n#endif\n")
    return len(blob.data)


def main():
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.join(here, "..")
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default=os.path.join(root, "models", "model.tflite"))
    ap.add_argument("--npz", default=os.path.join(root, "models", "deit_tiny_int8.npz"))
    ap.add_argument("--calib", default=os.path.join(root, "data", "coco", "calib"))
    ap.add_argument("--eval", default=os.path.join(root, "data", "coco", "eval"))
    ap.add_argument("--n-eval", type=int, default=32)
    ap.add_argument("--out", default=os.path.join(root, "build", "gen_block"))
    args = ap.parse_args()

    model, npz = Model(args.model), np.load(args.npz)
    t = block_tensors(model)
    calib = sorted(glob.glob(os.path.join(args.calib, "*.jpg")))
    evalset = sorted(glob.glob(os.path.join(args.eval, "*.jpg")))[: args.n_eval]
    extra = calibrate(model, t, calib)
    p = build_params(model, npz, t, extra)
    scale = {
        "ln1": p["attn_qkv"]["s_in"],
        "qkv": p["attn_qkv"]["s_out"],
        "attn": p["attn_proj"]["s_in"],
        "proj": p["attn_proj"]["s_out"],
        "add1": extra["add1"],
        "ln2": p["mlp_fc1"]["s_in"],
        "fc1": p["mlp_fc1"]["s_out"],
        "gelu": p["mlp_fc2"]["s_in"],
        "fc2": p["mlp_fc2"]["s_out"],
        "out": extra["out"],
    }
    float_id = dict(
        t,
        attn=next(
            o["inputs"][0]
            for o in model.it._get_ops_details()
            if o["outputs"][0] == t["proj"]
        ),
    )

    # Error against the float model. Each image runs the whole integer block from the int8 input.
    err = {k: [] for k in scale}
    cos = []
    first = None
    for path in evalset:
        model.run(preprocess(path))
        x = np.clip(
            np.round(model.get(t["x"]).reshape(TOKENS, DIM) / extra["x"]), -128, 127
        ).astype(np.int8)
        s = run_block(x, p)
        if first is None:
            first = (x, s, os.path.basename(path))
        for k in scale:
            ref = model.get(float_id[k]).reshape(TOKENS, -1).astype(np.float64)
            got = s[k].astype(np.float64) * scale[k]
            err[k].append(np.linalg.norm(got - ref) / np.linalg.norm(ref))
            if k == "out":
                cos.append(
                    float(
                        (got * ref).sum() / (np.linalg.norm(got) * np.linalg.norm(ref))
                    )
                )

    print(
        f"block 0, integer against float, {len(evalset)} evaluation images (relative L2 error)"
    )
    for k in scale:
        print(f"  {k:<5} mean {np.mean(err[k]):.4f}   worst {max(err[k]):.4f}")
    print(
        f"  block output cosine similarity: mean {np.mean(cos):.5f}   worst {min(cos):.5f}"
    )
    os.makedirs(os.path.join(root, "results"), exist_ok=True)
    with open(os.path.join(root, "results", "block_accuracy.csv"), "w") as f:
        f.write("stage,mean_rel_l2,worst_rel_l2,images\n")
        for k in scale:
            f.write(f"{k},{np.mean(err[k]):.4f},{max(err[k]):.4f},{len(evalset)}\n")
        f.write(f"out_cosine,{np.mean(cos):.5f},{min(cos):.5f},{len(evalset)}\n")

    size = export(args.out, first[0], p, first[1])
    print(
        f"wrote {os.path.normpath(args.out)}/block.bin ({size:,} bytes, test image {first[2]}) and block.h"
    )


if __name__ == "__main__":
    main()
