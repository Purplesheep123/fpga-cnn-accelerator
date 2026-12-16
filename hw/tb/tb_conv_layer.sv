// =============================================================================
// tb_conv_layer.sv  --- Mid-checkpoint Layer-1 simulation
//
//   Drives the conv_layer module with the test image in
//   hw/mem/input_image.mem and checks every output word bit-exactly against
//   hw/mem/layer1_output_ref.mem (produced by python/export_to_hw.py).
//
//   Pass criterion:  all 26*26*8 = 5408 INT32 outputs match the reference.
//
//   How to run (iverilog):
//     cd hw
//     iverilog -g2012 -o sim.vvp \
//         rtl/mac_unit.sv rtl/line_buffer.sv rtl/conv_layer.sv tb/tb_conv_layer.sv
//     vvp sim.vvp
//
//   How to run (Vivado xsim, from a Vivado shell):
//     xvlog -sv rtl/mac_unit.sv rtl/line_buffer.sv rtl/conv_layer.sv tb/tb_conv_layer.sv
//     xelab -debug typical tb_conv_layer -s sim_snap
//     xsim sim_snap -R
//
//   NB: both tools resolve $readmemh paths relative to the simulator's
//   current working directory. Either run from `hw/mem/` or pass
//   `-I<abs path>` / set a shell environment variable for your flow. The
//   simplest approach is to run from the repo's `hw/` directory with the
//   .mem files under `mem/` and the rtl + tb params pointing to
//   "mem/layer1_weights.mem" etc. — which is what this testbench does via
//   the `W_INIT`/`B_INIT` parameter overrides below.
// =============================================================================
`timescale 1ns/1ps

module tb_conv_layer;

    // -------------------------------------------------------------------------
    // Geometry (must match export_to_hw.py)
    // -------------------------------------------------------------------------
    localparam int IMG_H    = 28;
    localparam int IMG_W    = 28;
    localparam int K        = 3;
    localparam int OC       = 8;
    localparam int DATA_W   = 8;
    localparam int ACC_W    = 32;
    localparam int OH       = IMG_H - K + 1;
    localparam int OW       = IMG_W - K + 1;
    localparam int N_PIXELS = IMG_H * IMG_W;
    localparam int N_OUTS   = OC * OH * OW;

    // -------------------------------------------------------------------------
    // Clock / reset
    // -------------------------------------------------------------------------
    logic clk, rst_n;
    initial clk = 0;
    always #5 clk = ~clk;            // 100 MHz

    // -------------------------------------------------------------------------
    // Host-side pixel stream
    // -------------------------------------------------------------------------
    logic                       in_valid;
    logic signed [DATA_W-1:0]   in_pixel;
    logic                       in_ready;

    // -------------------------------------------------------------------------
    // DUT output port -> feature-map BRAM (modeled here as an array)
    // -------------------------------------------------------------------------
    logic                       out_we;
    logic [$clog2(N_OUTS)-1:0]  out_addr;
    logic signed [ACC_W-1:0]    out_data;
    logic                       done;

    logic signed [ACC_W-1:0]    fmap_bram [0:N_OUTS-1];

    // -------------------------------------------------------------------------
    // DUT
    // -------------------------------------------------------------------------
    conv_layer #(
        .IMG_H (IMG_H),
        .IMG_W (IMG_W),
        .K     (K),
        .OC    (OC),
        .DATA_W(DATA_W),
        .ACC_W (ACC_W),
        .W_INIT("mem/layer1_weights.mem"),
        .B_INIT("mem/layer1_bias.mem")
    ) dut (
        .clk     (clk),
        .rst_n   (rst_n),
        .in_valid(in_valid),
        .in_pixel(in_pixel),
        .in_ready(in_ready),
        .out_we  (out_we),
        .out_addr(out_addr),
        .out_data(out_data),
        .done    (done)
    );

    // -------------------------------------------------------------------------
    // Capture feature-map writes
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (out_we) fmap_bram[out_addr] <= out_data;
    end

    // -------------------------------------------------------------------------
    // Load the input image and reference output
    // -------------------------------------------------------------------------
    logic signed [DATA_W-1:0] image_rom [0:N_PIXELS-1];
    logic signed [ACC_W-1:0]  ref_rom   [0:N_OUTS-1];
    initial begin
        $readmemh("mem/input_image.mem",       image_rom);
        $readmemh("mem/layer1_output_ref.mem", ref_rom);
    end

    // -------------------------------------------------------------------------
    // Stimulus
    // -------------------------------------------------------------------------
    int pix_idx;
    int errors;
    int checked;

    initial begin
        rst_n    = 0;
        in_valid = 0;
        in_pixel = '0;
        pix_idx  = 0;
        errors   = 0;
        checked  = 0;

        // Clear the feature-map memory to a sentinel so we can detect missed
        // writes (any un-updated cell will still be 32'hdeadbeef and fail).
        for (int i = 0; i < N_OUTS; i++) fmap_bram[i] = 32'hdeadbeef;

        repeat (5) @(posedge clk);
        rst_n = 1;
        @(posedge clk);

        // Feed pixels. We present one pixel per cycle, gated by in_ready.
        while (pix_idx < N_PIXELS) begin
            @(negedge clk);
            if (dut.in_ready) begin
                in_valid = 1'b1;
                in_pixel = image_rom[pix_idx];
                pix_idx  = pix_idx + 1;
            end
            else begin
                in_valid = 1'b0;
            end
        end

        // No more pixels. Clear in_valid and wait for done.
        @(negedge clk);
        in_valid = 1'b0;

        // Timeout guard: ~50k cycles is plenty.
        begin : wait_done
            int cyc = 0;
            while (!done && cyc < 50000) begin
                @(posedge clk);
                cyc++;
            end
            if (!done) begin
                $display("[FAIL] done never asserted within %0d cycles.", cyc);
                errors++;
            end
            else begin
                $display("[info] done asserted at cycle %0d.", cyc);
            end
        end

        // Compare every output against the reference.
        for (int i = 0; i < N_OUTS; i++) begin
            checked++;
            if (fmap_bram[i] !== ref_rom[i]) begin
                if (errors < 16) begin
                    $display("[FAIL] addr=%0d  dut=%0d (0x%08h)  ref=%0d (0x%08h)",
                             i, fmap_bram[i], fmap_bram[i],
                             ref_rom[i],  ref_rom[i]);
                end
                errors++;
            end
        end

        if (errors == 0)
            $display("[PASS] tb_conv_layer: all %0d outputs match reference.", checked);
        else
            $display("[FAIL] tb_conv_layer: %0d of %0d outputs mismatched.",
                     errors, checked);

        $finish;
    end

    // Safety watchdog
    initial begin
        #5_000_000;   // 5 ms of sim time
        $display("[FAIL] tb_conv_layer: simulation watchdog expired.");
        $finish;
    end

endmodule
