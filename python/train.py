"""
Train the TinyLeNet MNIST classifier.

This script is the one developers run on a machine that has PyTorch +
torchvision installed. It produces `weights/tinylenet.pth`, a state dict
consumed by `export_to_hw.py` to generate the hardware-side .mem files.

If the machine has no internet access for torchvision's MNIST download, set
MNIST_DATA_DIR to a local path that already contains the MNIST raw files.

Usage:
    python train.py                    # 1 epoch, fast
    python train.py --epochs 5         # more epochs, higher accuracy
"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

try:
    import torch
    import torch.nn as nn
    import torch.nn.functional as F
    from torch.utils.data import DataLoader
    from torchvision import datasets, transforms
except ImportError:
    print(
        "ERROR: torch/torchvision not installed.\n"
        "Install with: pip install torch torchvision\n"
        "If you're running in an environment that can't install torch, use\n"
        "  python export_to_hw.py --no-pretrained\n"
        "which generates deterministic seed-initialized weights instead.",
        file=sys.stderr,
    )
    sys.exit(1)

from model import TinyLeNet


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--epochs",     type=int, default=3)
    ap.add_argument("--batch-size", type=int, default=128)
    ap.add_argument("--lr",         type=float, default=1e-3)
    ap.add_argument(
        "--data-dir",
        default=os.environ.get("MNIST_DATA_DIR", "./mnist_data"),
        help="Where MNIST is cached (downloaded if missing).",
    )
    ap.add_argument(
        "--out",
        default=str(Path(__file__).parent / "weights" / "tinylenet.pth"),
    )
    args = ap.parse_args()

    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"Training on: {device}")

    tfm = transforms.Compose([transforms.ToTensor()])
    train_ds = datasets.MNIST(args.data_dir, train=True,  download=True, transform=tfm)
    test_ds  = datasets.MNIST(args.data_dir, train=False, download=True, transform=tfm)

    train_loader = DataLoader(train_ds, batch_size=args.batch_size, shuffle=True)
    test_loader  = DataLoader(test_ds,  batch_size=1024,            shuffle=False)

    model = TinyLeNet().to(device)
    opt   = torch.optim.Adam(model.parameters(), lr=args.lr)

    for epoch in range(1, args.epochs + 1):
        model.train()
        total_loss = 0.0
        for x, y in train_loader:
            x, y = x.to(device), y.to(device)
            opt.zero_grad()
            loss = F.cross_entropy(model(x), y)
            loss.backward()
            opt.step()
            total_loss += loss.item() * x.size(0)
        total_loss /= len(train_ds)

        model.eval()
        correct = 0
        with torch.no_grad():
            for x, y in test_loader:
                x, y = x.to(device), y.to(device)
                pred = model(x).argmax(dim=1)
                correct += (pred == y).sum().item()
        acc = correct / len(test_ds)
        print(f"epoch {epoch:>2}  loss={total_loss:.4f}  test_acc={acc:.4f}")

    out_path = Path(args.out)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    torch.save(model.state_dict(), out_path)
    print(f"Saved weights -> {out_path}")


if __name__ == "__main__":
    main()
