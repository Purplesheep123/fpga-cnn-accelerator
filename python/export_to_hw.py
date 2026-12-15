"""
Quantize the TinyLeNet model to 8-bit fixed-point and emit every file the
hardware flow needs.

Outputs (written under ../hw/mem and ../sw):
    hw/mem/layer1_weights.mem        72 lines   (INT8 hex, 2 chars/line)
    hw/mem/layer1_bias.mem            8 lines   (INT32 hex, 8 chars/line)
    hw/mem/layer2_weights.mem       1152 lines  (INT8 hex)
    hw/mem/layer2_bias.mem            16 lines  (INT32 hex)
    hw/mem/fc_weights.mem           4000 lines  (INT8 hex)
    hw/mem/fc_bias.mem                10 lines  (INT32 hex)
    hw/mem/input_image.mem           784 lines  (INT8 hex, 2 chars/line)
    hw/mem/layer1_output_ref.mem    5408 lines  (INT32 hex, 8 chars/line)
    sw/cnn_weights.h                 C header (INT8 weights + INT32 biases)
    python/quant_params.json         Per-layer scales (for Week 3 requant)

Usage:
    python export_to_hw.py                    # uses weights/tinylenet.pth
                                              # if present, else deterministic
                                              # seeded init
    python export_to_hw.py --seed 42          # force deterministic init path
    python export_to_hw.py --test-idx 7       # which MNIST test image to dump
                                              # as the canonical test vector

The layer-1 reference output is the raw INT32 accumulator (weight*input sums
plus bias). ReLU + requantization are deferred to Week 3 to keep the
mid-checkpoint testbench bit-exactly comparable.
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

import numpy as np

# ---- Optional torch path ----------------------------------------------------
try:
    import torch
    _HAS_TORCH = True
except ImportError:
    _HAS_TORCH = False

from model import (
    IN_H, IN_W,
    CONV1_OUT_CH, CONV1_K, CONV1_OUT_H, CONV1_OUT_W,
    CONV2_OUT_CH, CONV2_K, CONV2_OUT_H, CONV2_OUT_W,
    POOL1_OUT_H, POOL1_OUT_W, POOL2_OUT_H, POOL2_OUT_W,
    FC_IN, FC_OUT,
)


ROOT     = Path(__file__).resolve().parent.parent
HW_MEM   = ROOT / "hw" / "mem"
SW_DIR   = ROOT / "sw"
PY_DIR   = ROOT / "python"

INT8_MIN, INT8_MAX = -128, 127
# Mask to turn a signed Python int into its two's-complement hex representation
U8_MASK  = 0xFF
U32_MASK = 0xFFFFFFFF


# ----------------------------------------------------------------------------
# Weight loading — two paths (real pretrained weights, or deterministic init)
# ----------------------------------------------------------------------------

def _seeded_init_weights(seed: int) -> dict[str, np.ndarray]:
    """Deterministic He-initialised weights; used when no .pth is available.

    The mid-checkpoint testbench only needs *some* real weights to verify the
    SV convolution engine matches the numpy reference bit-exactly. The actual
    class accuracy doesn't matter for a simulation correctness check.
    """
    rng = np.random.default_rng(seed)

    def he(shape):
        fan_in = int(np.prod(shape[1:]))
        return rng.standard_normal(shape).astype(np.float32) * np.sqrt(2.0 / fan_in)

    return {
        "conv1.weight": he((CONV1_OUT_CH, 1, CONV1_K, CONV1_K)),
        "conv1.bias"  : np.zeros(CONV1_OUT_CH, dtype=np.float32),
        "conv2.weight": he((CONV2_OUT_CH, CONV1_OUT_CH, CONV2_K, CONV2_K)),
        "conv2.bias"  : np.zeros(CONV2_OUT_CH, dtype=np.float32),
        "fc.weight"   : he((FC_OUT, FC_IN)),
        "fc.bias"     : np.zeros(FC_OUT, dtype=np.float32),
    }


def _load_pretrained_if_available(pth_path: Path) -> dict[str, np.ndarray] | None:
    if not pth_path.exists():
        return None
    if not _HAS_TORCH:
        print(f"NOTE: {pth_path} exists but torch is not installed; "
              f"falling back to deterministic init.")
        return None
    sd = torch.load(pth_path, map_location="cpu")
    return {k: v.detach().cpu().numpy().astype(np.float32) for k, v in sd.items()}


# ----------------------------------------------------------------------------
# Quantization
# ----------------------------------------------------------------------------

def symmetric_scale(x: np.ndarray) -> float:
    """Per-tensor symmetric scale: one float mapping |x|_max to 127."""
    m = float(np.max(np.abs(x)))
    # Guard against an all-zero tensor (seeded-init biases).
    return (m / 127.0) if m > 0 else 1.0


def quantize_int8(x: np.ndarray, scale: float) -> np.ndarray:
    q = np.round(x / scale).astype(np.int32)
    return np.clip(q, INT8_MIN, INT8_MAX).astype(np.int8)


def quantize_image_int8(image_uint8: np.ndarray) -> tuple[np.ndarray, float]:
    """MNIST images arrive as uint8 in [0,255]. Shift to signed [-128,127]."""
    assert image_uint8.dtype == np.uint8
    image_i8 = (image_uint8.astype(np.int32) - 128).astype(np.int8)
    # Scale is "1 code = 1/255 of the [0,1] normalised image"
    scale = 1.0 / 255.0
    return image_i8, scale


# ----------------------------------------------------------------------------
# Reference convolution (numpy, int32 accumulator, bit-exact to HW spec)
# ----------------------------------------------------------------------------

def conv2d_int(
    x_int8: np.ndarray,          # (H, W, IC)  -- channel-last for clarity
    w_int8: np.ndarray,          # (OC, IC, K, K)
    b_int32: np.ndarray,         # (OC,)
) -> np.ndarray:
    """Integer conv. Returns (OH, OW, OC) int32."""
    H, W, IC    = x_int8.shape
    OC, _, K, _ = w_int8.shape
    OH, OW      = H - K + 1, W - K + 1
    out = np.zeros((OH, OW, OC), dtype=np.int32)
    x32 = x_int8.astype(np.int32)
    w32 = w_int8.astype(np.int32)
    for oc in range(OC):
        acc = np.zeros((OH, OW), dtype=np.int32)
        for ic in range(IC):
            for kh in range(K):
                for kw in range(K):
                    acc += w32[oc, ic, kh, kw] * x32[kh:kh + OH, kw:kw + OW, ic]
        out[:, :, oc] = acc + b_int32[oc]
    return out


# ----------------------------------------------------------------------------
# .mem / .h file writers
# ----------------------------------------------------------------------------

def write_mem_int8(path: Path, arr: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    flat = arr.ravel().astype(np.int32)
    with path.open("w") as f:
        for v in flat:
            f.write(f"{int(v) & U8_MASK:02x}\n")


def write_mem_int32(path: Path, arr: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    flat = arr.ravel().astype(np.int64)
    with path.open("w") as f:
        for v in flat:
            f.write(f"{int(v) & U32_MASK:08x}\n")


def write_c_header(path: Path, data: dict, meta: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w") as f:
        f.write("// Auto-generated by python/export_to_hw.py. DO NOT EDIT.\n")
        f.write("// INT8 weights and INT32 biases for the TinyLeNet MNIST CNN.\n")
        f.write("#ifndef CNN_WEIGHTS_H\n#define CNN_WEIGHTS_H\n\n")
        f.write("#include <stdint.h>\n\n")
        for k, (arr, ctype) in data.items():
            flat = arr.ravel()
            f.write(f"// {k}: shape={list(arr.shape)}  count={flat.size}\n")
            f.write(f"static const {ctype} {k}[{flat.size}] = {{\n    ")
            for i, v in enumerate(flat):
                f.write(f"{int(v)}")
                if i != flat.size - 1:
                    f.write(", ")
                if (i + 1) % 12 == 0:
                    f.write("\n    ")
            f.write("\n};\n\n")
        f.write("// Per-layer quantization metadata (float scales):\n")
        for k, v in meta.items():
            f.write(f"//   {k} = {v:.9g}\n")
        f.write("\n#endif // CNN_WEIGHTS_H\n")


# ----------------------------------------------------------------------------
# Canonical test image (MNIST-like if torch available, else synthetic digit)
# ----------------------------------------------------------------------------

def get_test_image(test_idx: int) -> tuple[np.ndarray, int]:
    """Return (uint8 28x28 image, label)."""
    if _HAS_TORCH:
        try:
            from torchvision import datasets, transforms
            ds = datasets.MNIST("./mnist_data", train=False, download=True,
                                transform=transforms.PILToTensor())
            img, label = ds[test_idx]
            return img.numpy().squeeze().astype(np.uint8), int(label)
        except Exception as e:
            print(f"NOTE: MNIST dataset unavailable ({e}); "
                  f"using synthetic digit as test image.")

    # Synthetic fallback: a thick diagonal stroke (digit-1-like shape).
    img = np.zeros((IN_H, IN_W), dtype=np.uint8)
    for r in range(4, 24):
        for dc in range(-2, 3):
            c = 10 + (r - 4) // 3 + dc
            if 0 <= c < IN_W:
                img[r, c] = 220 if dc == 0 else 160
    return img, -1


# ----------------------------------------------------------------------------
# Main
# ----------------------------------------------------------------------------

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights",  default=str(PY_DIR / "weights" / "tinylenet.pth"))
    ap.add_argument("--seed",     type=int, default=0,
                    help="Seed for deterministic init fallback.")
    ap.add_argument("--test-idx", type=int, default=0)
    args = ap.parse_args()

    # --- Weights ----------------------------------------------------------
    sd = _load_pretrained_if_available(Path(args.weights))
    if sd is None:
        print(f"Using deterministic seeded init (seed={args.seed}).")
        sd = _seeded_init_weights(args.seed)
    else:
        print(f"Loaded pretrained weights from {args.weights}.")

    w1, b1 = sd["conv1.weight"], sd["conv1.bias"]
    w2, b2 = sd["conv2.weight"], sd["conv2.bias"]
    wf, bf = sd["fc.weight"],    sd["fc.bias"]

    # --- Test image (uint8 -> int8) --------------------------------------
    img_u8, label = get_test_image(args.test_idx)
    img_i8, s_x   = quantize_image_int8(img_u8)

    # --- Quantize each layer ---------------------------------------------
    s_w1 = symmetric_scale(w1)
    s_w2 = symmetric_scale(w2)
    s_wf = symmetric_scale(wf)

    w1_q = quantize_int8(w1, s_w1)
    w2_q = quantize_int8(w2, s_w2)
    wf_q = quantize_int8(wf, s_wf)

    # Bias is quantized at scale s_w * s_x so it can be added to int32 acc.
    b1_q = np.round(b1 / (s_w1 * s_x)).astype(np.int32)
    b2_q = np.round(b2 / (s_w2 * s_x)).astype(np.int32)  # s_x reused; valid
                                                         # post requant target
    bf_q = np.round(bf / (s_wf * s_x)).astype(np.int32)

    # --- Reference layer 1 output (raw int32 acc, no ReLU, no requant) ----
    x_hwc = img_i8[:, :, None]                # (28,28,1)
    y1_i32 = conv2d_int(x_hwc, w1_q, b1_q)    # (26,26,8)

    # --- Write .mem files -------------------------------------------------
    # Image: row-major (row*W + col)
    write_mem_int8 (HW_MEM / "input_image.mem",        img_i8)
    # Weights: OC-major, then IC, KH, KW (channel-last rearrangement not
    # needed because IC=1 for layer 1 — it's just OC x K x K)
    write_mem_int8 (HW_MEM / "layer1_weights.mem",     w1_q)
    write_mem_int32(HW_MEM / "layer1_bias.mem",        b1_q)
    # Reference output: OC-major (oc * OH*OW + oh*OW + ow)
    y1_oc_major = y1_i32.transpose(2, 0, 1).copy()      # (OC,OH,OW)
    write_mem_int32(HW_MEM / "layer1_output_ref.mem",   y1_oc_major)

    # Also dump layer 2 / FC weights for later phases
    write_mem_int8 (HW_MEM / "layer2_weights.mem",     w2_q)
    write_mem_int32(HW_MEM / "layer2_bias.mem",        b2_q)
    write_mem_int8 (HW_MEM / "fc_weights.mem",         wf_q)
    write_mem_int32(HW_MEM / "fc_bias.mem",            bf_q)

    # --- C header (for MicroBlaze-side reference / debug) -----------------
    write_c_header(
        SW_DIR / "cnn_weights.h",
        data={
            "conv1_weights": (w1_q, "int8_t"),
            "conv1_bias"   : (b1_q, "int32_t"),
            "conv2_weights": (w2_q, "int8_t"),
            "conv2_bias"   : (b2_q, "int32_t"),
            "fc_weights"   : (wf_q, "int8_t"),
            "fc_bias"      : (bf_q, "int32_t"),
        },
        meta={
            "scale_input":  s_x,
            "scale_conv1_w": s_w1,
            "scale_conv2_w": s_w2,
            "scale_fc_w":   s_wf,
        },
    )

    # --- Quantization metadata (for Week 3 requantization math) -----------
    (PY_DIR / "quant_params.json").write_text(json.dumps({
        "scale_input":   s_x,
        "scale_conv1_w": s_w1,
        "scale_conv2_w": s_w2,
        "scale_fc_w":    s_wf,
        "test_idx":      args.test_idx,
        "test_label":    label,
    }, indent=2))

    # --- Summary ---------------------------------------------------------
    print("\nSummary:")
    print(f"  test image     : idx={args.test_idx}  label={label}")
    print(f"  conv1 weights  : min={w1_q.min()}  max={w1_q.max()}  scale={s_w1:.6g}")
    print(f"  conv1 bias     : min={b1_q.min()}  max={b1_q.max()}")
    print(f"  layer1 out(i32): min={y1_i32.min()}  max={y1_i32.max()}")
    print(f"  files written  :")
    for p in [HW_MEM / "input_image.mem",
              HW_MEM / "layer1_weights.mem",
              HW_MEM / "layer1_bias.mem",
              HW_MEM / "layer1_output_ref.mem",
              HW_MEM / "layer2_weights.mem",
              HW_MEM / "layer2_bias.mem",
              HW_MEM / "fc_weights.mem",
              HW_MEM / "fc_bias.mem",
              SW_DIR / "cnn_weights.h",
              PY_DIR / "quant_params.json"]:
        size = p.stat().st_size if p.exists() else -1
        print(f"    {p.relative_to(ROOT)}  ({size} bytes)")


if __name__ == "__main__":
    main()
