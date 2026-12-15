"""
Tiny LeNet-style MNIST CNN used for the ECE 385 final project.

Shared architecture definition used by train.py and export_to_hw.py.
The model is intentionally small so the quantized weights fit comfortably in
the Spartan-7 BRAM budget.

Layer summary (28x28 grayscale input):
    Conv1 : 1  -> 8  ch, 3x3 valid          -> 26x26x8
    ReLU + MaxPool 2x2                       -> 13x13x8
    Conv2 : 8  -> 16 ch, 3x3 valid          -> 11x11x16
    ReLU + MaxPool 2x2 (floor)              -> 5x5x16 = 400
    FC    : 400 -> 10
"""

from __future__ import annotations

try:
    import torch
    import torch.nn as nn
    import torch.nn.functional as F
    _HAS_TORCH = True
except ImportError:
    _HAS_TORCH = False


# --- Architecture constants used by both torch and numpy paths -----------------
IN_H, IN_W     = 28, 28
CONV1_OUT_CH   = 8
CONV1_K        = 3
CONV1_OUT_H    = IN_H - CONV1_K + 1   # 26
CONV1_OUT_W    = IN_W - CONV1_K + 1   # 26

POOL1_OUT_H    = CONV1_OUT_H // 2     # 13
POOL1_OUT_W    = CONV1_OUT_W // 2     # 13

CONV2_OUT_CH   = 16
CONV2_K        = 3
CONV2_OUT_H    = POOL1_OUT_H - CONV2_K + 1  # 11
CONV2_OUT_W    = POOL1_OUT_W - CONV2_K + 1  # 11

POOL2_OUT_H    = CONV2_OUT_H // 2     # 5
POOL2_OUT_W    = CONV2_OUT_W // 2     # 5

FC_IN          = CONV2_OUT_CH * POOL2_OUT_H * POOL2_OUT_W  # 400
FC_OUT         = 10


if _HAS_TORCH:
    class TinyLeNet(nn.Module):
        def __init__(self):
            super().__init__()
            self.conv1 = nn.Conv2d(1, CONV1_OUT_CH, CONV1_K)
            self.conv2 = nn.Conv2d(CONV1_OUT_CH, CONV2_OUT_CH, CONV2_K)
            self.fc    = nn.Linear(FC_IN, FC_OUT)

        def forward(self, x):
            x = F.relu(self.conv1(x))
            x = F.max_pool2d(x, 2)
            x = F.relu(self.conv2(x))
            x = F.max_pool2d(x, 2)
            x = x.flatten(1)
            return self.fc(x)
else:
    TinyLeNet = None  # type: ignore


def summary():
    """Print a compact architecture summary. Safe to run without torch."""
    params = (
        CONV1_OUT_CH * 1 * CONV1_K * CONV1_K + CONV1_OUT_CH +
        CONV2_OUT_CH * CONV1_OUT_CH * CONV2_K * CONV2_K + CONV2_OUT_CH +
        FC_IN * FC_OUT + FC_OUT
    )
    print(f"Input       : {IN_H}x{IN_W}x1")
    print(f"Conv1 out   : {CONV1_OUT_H}x{CONV1_OUT_W}x{CONV1_OUT_CH}")
    print(f"Pool1 out   : {POOL1_OUT_H}x{POOL1_OUT_W}x{CONV1_OUT_CH}")
    print(f"Conv2 out   : {CONV2_OUT_H}x{CONV2_OUT_W}x{CONV2_OUT_CH}")
    print(f"Pool2 out   : {POOL2_OUT_H}x{POOL2_OUT_W}x{CONV2_OUT_CH}")
    print(f"FC in/out   : {FC_IN} -> {FC_OUT}")
    print(f"Total params: {params}")


if __name__ == "__main__":
    summary()
