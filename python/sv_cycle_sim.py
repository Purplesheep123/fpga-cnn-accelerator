"""
Cycle-accurate Python model of the Layer-1 hardware pipeline (mac_unit +
line_buffer + conv_layer FSM). Used to sanity-check the SystemVerilog logic
against the numpy reference before running the real simulator (xsim /
iverilog) on a developer machine.

This is NOT a substitute for the SV testbench — it's a safety net that lets
us iterate on RTL structure while the real sim toolchain is being set up.

Usage:
    python sv_cycle_sim.py

Loads:  ../hw/mem/input_image.mem, layer1_weights.mem, layer1_bias.mem
Checks: ../hw/mem/layer1_output_ref.mem
"""

from __future__ import annotations

from pathlib import Path
import numpy as np


ROOT    = Path(__file__).resolve().parent.parent
MEM_DIR = ROOT / "hw" / "mem"

IMG_H, IMG_W = 28, 28
K            = 3
OC           = 8
OH           = IMG_H - K + 1
OW           = IMG_W - K + 1
N_TAPS       = K * K


# -----------------------------------------------------------------------------
# Helpers to read .mem files (hex per line)
# -----------------------------------------------------------------------------
def read_int8_mem(path: Path, n: int) -> np.ndarray:
    vals = []
    with path.open() as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            v = int(line, 16)
            if v >= 0x80:
                v -= 0x100
            vals.append(v)
    assert len(vals) == n, f"{path}: got {len(vals)} lines, expected {n}"
    return np.array(vals, dtype=np.int32)


def read_int32_mem(path: Path, n: int) -> np.ndarray:
    vals = []
    with path.open() as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            v = int(line, 16)
            if v >= 0x80000000:
                v -= 0x100000000
            vals.append(v)
    assert len(vals) == n, f"{path}: got {len(vals)} lines, expected {n}"
    return np.array(vals, dtype=np.int64)


# -----------------------------------------------------------------------------
# Line buffer model
# -----------------------------------------------------------------------------
class LineBuffer:
    def __init__(self, img_h=IMG_H, img_w=IMG_W, k=K):
        self.img_h = img_h
        self.img_w = img_w
        self.k     = k
        self.reset()

    def reset(self):
        # K-1 stored rows + current row
        self.buf_row = [[0]*self.img_w for _ in range(self.k - 1)]
        self.cur_row = [0]*self.img_w
        self.col_cnt = 0
        self.row_cnt = 0

    def step(self, in_pixel: int, in_valid: bool):
        """Return (out_valid, window[3][3]) for *this* cycle, and update state."""
        # --- combinational outputs -----------------------------------------
        out_valid = bool(in_valid
                         and self.row_cnt >= (self.k - 1)
                         and self.col_cnt >= (self.k - 1))

        window = [[0]*self.k for _ in range(self.k)]
        # Top K-1 rows from buf_row
        for i in range(self.k - 1):
            for j in range(self.k):
                window[i][j] = self.buf_row[i][self.col_cnt - (self.k-1) + j]
        # Bottom row from cur_row (except last column = in_pixel)
        for j in range(self.k - 1):
            window[self.k-1][j] = self.cur_row[self.col_cnt - (self.k-1) + j]
        window[self.k-1][self.k-1] = in_pixel

        # --- sequential state update (non-blocking semantics) --------------
        if in_valid:
            # Snapshot cur_row before we overwrite cur_row[col_cnt] so end-of-row
            # buffer promotion uses the "previous" value.
            cur_row_prev = list(self.cur_row)
            self.cur_row[self.col_cnt] = in_pixel

            if self.col_cnt == self.img_w - 1:
                # Row complete: shift buf_row up and push current row in.
                for i in range(self.k - 2):
                    self.buf_row[i] = list(self.buf_row[i+1])
                # New top-of-buf row: everything up to col IMG_W-2 from cur_row_prev,
                # last column = in_pixel.
                new_row = list(cur_row_prev)
                new_row[self.img_w - 1] = in_pixel
                self.buf_row[self.k - 2] = new_row
                self.col_cnt = 0
                self.row_cnt += 1
            else:
                self.col_cnt += 1

        return out_valid, window


# -----------------------------------------------------------------------------
# Conv-layer FSM model
# -----------------------------------------------------------------------------
S_FEED, S_COMPUTE, S_WRITE, S_DONE = range(4)


class ConvLayerModel:
    """Cycle-accurate model matching the SV conv_layer module.

    Receives pixels one per cycle (gated by in_ready) and produces writes to
    out_fmap of the same shape (OC, OH, OW) int32.
    """

    def __init__(self, weights_int8: np.ndarray, bias_int32: np.ndarray):
        assert weights_int8.shape == (OC, 1, K, K)
        assert bias_int32.shape   == (OC,)
        self.weights = weights_int8.astype(np.int32)
        self.bias    = bias_int32.astype(np.int64)
        self.lb      = LineBuffer()
        self.reset()

    def reset(self):
        self.state   = S_FEED
        self.tap     = 0
        self.wr_oc   = 0
        self.oh      = 0
        self.ow      = 0
        self.mac_acc = [0]*OC
        self.win     = [[0]*K for _ in range(K)]
        self.out_fmap = np.zeros((OC, OH, OW), dtype=np.int64)
        self.done    = False
        self.cycles  = 0
        self.outputs_written = 0

    @property
    def in_ready(self) -> bool:
        return self.state == S_FEED

    def _next_state(self, lb_out_valid: bool) -> int:
        last_out = (self.oh == OH-1) and (self.ow == OW-1)
        if self.state == S_FEED:
            return S_COMPUTE if lb_out_valid else S_FEED
        if self.state == S_COMPUTE:
            return S_WRITE if self.tap == N_TAPS-1 else S_COMPUTE
        if self.state == S_WRITE:
            if self.wr_oc == OC-1:
                return S_DONE if last_out else S_FEED
            return S_WRITE
        return S_DONE

    def step(self, in_valid: bool, in_pixel: int) -> None:
        """One rising-clock-edge step. Applies all non-blocking updates."""
        self.cycles += 1

        # --- Line buffer step (combinational out + sequential state update)
        lb_in_valid = in_valid and self.in_ready
        lb_out_valid, window = self.lb.step(in_pixel if lb_in_valid else 0,
                                            lb_in_valid)

        # --- Decide next state based on *current* state/regs
        next_state = self._next_state(lb_out_valid)

        # --- MAC control
        window_arriving = (self.state == S_FEED) and lb_out_valid
        mac_clr = window_arriving
        mac_en  = (self.state == S_COMPUTE)

        # Tap selection (derived from current tap_idx)
        kh = self.tap // K
        kw = self.tap %  K
        pix = self.win[kh][kw]
        for oc in range(OC):
            w = int(self.weights[oc, 0, kh, kw])
            if mac_clr:
                self.mac_acc[oc] = 0
            elif mac_en:
                self.mac_acc[oc] = self.mac_acc[oc] + w * pix

        # --- WRITE: during S_WRITE we write one oc per cycle
        if self.state == S_WRITE:
            val = self.mac_acc[self.wr_oc] + int(self.bias[self.wr_oc])
            self.out_fmap[self.wr_oc, self.oh, self.ow] = val
            self.outputs_written += 1

        # --- Advance registers for next cycle
        if window_arriving:
            # Snapshot the window at the rising edge
            self.win = [[window[i][j] for j in range(K)] for i in range(K)]

        if self.state == S_COMPUTE:
            self.tap = 0 if self.tap == N_TAPS-1 else self.tap + 1
        else:
            self.tap = 0

        if self.state == S_WRITE:
            prev_wr = self.wr_oc
            self.wr_oc = 0 if self.wr_oc == OC-1 else self.wr_oc + 1
            if prev_wr == OC-1:
                # We just completed a window write; advance output position
                if not ((self.oh == OH-1) and (self.ow == OW-1)):
                    if self.ow == OW-1:
                        self.ow = 0
                        self.oh += 1
                    else:
                        self.ow += 1
        else:
            self.wr_oc = 0

        # Transition state
        self.state = next_state
        self.done  = (self.state == S_DONE)


# -----------------------------------------------------------------------------
# Main: drive the model with the test image and compare
# -----------------------------------------------------------------------------
def main() -> None:
    # Load weights / bias (same layout as .mem files)
    w_flat = read_int8_mem(MEM_DIR / "layer1_weights.mem", OC * 1 * K * K)
    w      = w_flat.reshape(OC, 1, K, K).astype(np.int8)
    b      = read_int32_mem(MEM_DIR / "layer1_bias.mem", OC).astype(np.int32)

    img    = read_int8_mem(MEM_DIR / "input_image.mem", IMG_H * IMG_W)
    ref    = read_int32_mem(MEM_DIR / "layer1_output_ref.mem", OC*OH*OW)

    model = ConvLayerModel(w, b)

    # Drive pixels one per cycle, gated by in_ready. Keep stepping the model
    # until `done` asserts.
    pixel_idx = 0
    max_cycles = 200_000
    while not model.done and model.cycles < max_cycles:
        if pixel_idx < IMG_H * IMG_W and model.in_ready:
            model.step(in_valid=True, in_pixel=int(img[pixel_idx]))
            pixel_idx += 1
        else:
            model.step(in_valid=False, in_pixel=0)

    if not model.done:
        print(f"[FAIL] model never reached done in {max_cycles} cycles "
              f"(outputs_written={model.outputs_written})")
        return

    # Compare against reference
    ref_oc_major = ref.reshape(OC, OH, OW)
    diff = (model.out_fmap != ref_oc_major)
    n_errs = int(diff.sum())
    total  = OC*OH*OW

    if n_errs == 0:
        print(f"[PASS] Python cycle-accurate model matches reference.")
        print(f"       cycles      : {model.cycles}")
        print(f"       outputs     : {total} (all correct)")
    else:
        print(f"[FAIL] {n_errs}/{total} outputs disagree with reference.")
        # Show the first 5 mismatches
        idxs = np.argwhere(diff)[:5]
        for oc, oh, ow in idxs:
            print(f"   oc={oc} oh={oh} ow={ow}  "
                  f"dut={int(model.out_fmap[oc,oh,ow])}  "
                  f"ref={int(ref_oc_major[oc,oh,ow])}")


if __name__ == "__main__":
    main()
