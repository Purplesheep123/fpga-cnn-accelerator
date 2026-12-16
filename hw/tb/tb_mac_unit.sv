// =============================================================================
// tb_mac_unit.sv
//   Directed + randomized testbench for mac_unit.
//
//   Checks:
//     1. Reset zeroes the accumulator.
//     2. Synchronous clear zeroes the accumulator.
//     3. One-cycle multiply: acc == a*b after one enabled cycle.
//     4. Multi-cycle accumulate: acc == sum of a_i*b_i over N cycles.
//     5. Random 1024-cycle accumulate matches a 64-bit software sum.
// =============================================================================
`timescale 1ns/1ps

module tb_mac_unit;

    localparam int A_W   = 8;
    localparam int B_W   = 8;
    localparam int ACC_W = 32;

    logic                     clk, rst_n, clr, en;
    logic signed [A_W-1:0]    a;
    logic signed [B_W-1:0]    b;
    logic signed [ACC_W-1:0]  acc;

    // 100 MHz clock
    initial clk = 0;
    always #5 clk = ~clk;

    mac_unit #(
        .A_W(A_W), .B_W(B_W), .ACC_W(ACC_W)
    ) dut (
        .clk  (clk),
        .rst_n(rst_n),
        .clr  (clr),
        .en   (en),
        .a    (a),
        .b    (b),
        .acc  (acc)
    );

    int errors = 0;
    longint expected;

    task automatic step(input logic tclr, input logic ten,
                        input int ta,   input int tb);
        @(negedge clk);
        clr <= tclr;
        en  <= ten;
        a   <= ta[A_W-1:0];
        b   <= tb[B_W-1:0];
    endtask

    task automatic expect_acc(input longint exp, input string where);
        if (acc !== exp[ACC_W-1:0]) begin
            $display("[FAIL] %s: acc=%0d expected=%0d", where, acc, exp);
            errors++;
        end
    endtask

    initial begin
        // --- reset ---
        rst_n = 0;
        clr = 0; en = 0; a = 0; b = 0;
        repeat (2) @(posedge clk);
        rst_n = 1;
        @(posedge clk);
        expect_acc(0, "after reset");

        // --- one-cycle multiply ---
        step(.tclr(0), .ten(1), .ta(7), .tb(-3));
        @(posedge clk); #1;
        expect_acc(7 * -3, "single mul (7 * -3)");

        // --- clear ---
        step(.tclr(1), .ten(0), .ta(0), .tb(0));
        @(posedge clk); #1;
        expect_acc(0, "after clear");

        // --- 9-tap convolution kernel accumulate ---
        expected = 0;
        for (int i = 0; i < 9; i++) begin
            int ai = i - 4;            // -4..+4
            int bi = (i * 13) % 17 - 8; // some spread
            expected += ai * bi;
            step(.tclr(0), .ten(1), .ta(ai), .tb(bi));
            @(posedge clk); #1;
            expect_acc(expected, $sformatf("9-tap step %0d", i));
        end

        // --- clear and random 1024-cycle accumulate ---
        step(.tclr(1), .ten(0), .ta(0), .tb(0));
        @(posedge clk); #1;
        expected = 0;
        for (int i = 0; i < 1024; i++) begin
            automatic int ai = $signed({$random} % (1 << A_W)) >>> 0;
            automatic int bi = $signed({$random} % (1 << B_W)) >>> 0;
            // Normalize into [-128,127] / [-128,127]
            ai = (ai % 256) - 128;
            bi = (bi % 256) - 128;
            expected += ai * bi;
            step(.tclr(0), .ten(1), .ta(ai), .tb(bi));
            @(posedge clk); #1;
            // Expected will fit in ACC_W (1024 * 128*128 = 16.7M, << 2^31)
            expect_acc(expected, $sformatf("random step %0d", i));
        end

        if (errors == 0)
            $display("[PASS] tb_mac_unit: all checks passed.");
        else
            $display("[FAIL] tb_mac_unit: %0d error(s).", errors);

        $finish;
    end

endmodule
