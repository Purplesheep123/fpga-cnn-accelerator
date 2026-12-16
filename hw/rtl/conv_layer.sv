module conv_layer #(
    parameter int IMG_H     = 28,
    parameter int IMG_W     = 28,
    parameter int K         = 3,
    parameter int OC        = 8,
    parameter int DATA_W    = 8,
    parameter int ACC_W     = 32,

    parameter string W_INIT = "layer1_weights.mem",
    parameter string B_INIT = "layer1_bias.mem"
) (
    input  logic                      clk,
    input  logic                      rst_n,

    input  logic                      in_valid,
    input  logic signed [DATA_W-1:0]  in_pixel,
    output logic                      in_ready,

    output logic                      out_we,
    output logic [$clog2(OC*(IMG_H-K+1)*(IMG_W-K+1))-1:0] out_addr,
    output logic signed [ACC_W-1:0]   out_data,

    output logic                      done
);

    localparam int OH         = IMG_H - K + 1;
    localparam int OW         = IMG_W - K + 1;
    localparam int N_TAPS     = K * K;
    localparam int OUT_WORDS  = OC * OH * OW;
    localparam int TAP_IDX_W  = $clog2(N_TAPS + 1);
    localparam int OC_IDX_W   = $clog2(OC);

    //roms to hold the weights
    (* rom_style = "block" *) logic signed [DATA_W-1:0] weight_rom [0:OC*N_TAPS-1];
    (* rom_style = "block" *) logic signed [ACC_W-1:0]  bias_rom   [0:OC-1];

    initial begin
        $readmemh(W_INIT, weight_rom);
        $readmemh(B_INIT, bias_rom);
    end

    logic                       lb_out_valid;
    logic signed [DATA_W-1:0]   lb_window [0:K-1][0:K-1];
    logic                       lb_in_valid;

    
    line_buffer #(
        .DATA_W(DATA_W), .IMG_W(IMG_W), .IMG_H(IMG_H), .K(K)
    ) u_linebuf (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_pixel (in_pixel),
        .in_valid (lb_in_valid),
        .out_valid(lb_out_valid),
        .window   (lb_window)
    );

    typedef enum logic [1:0] {S_FEED, S_COMPUTE, S_WRITE, S_DONE} state_t;
    state_t state, state_n;

    logic [TAP_IDX_W-1:0] tap_idx;
    logic [OC_IDX_W-1:0]  wr_oc;

    //3x3 window
    logic signed [DATA_W-1:0] win_shadow [0:K-1][0:K-1];

    //oututput position
    logic [$clog2(OH)-1:0] oh_cnt;
    logic [$clog2(OW)-1:0] ow_cnt;
    wire  last_output_now = (oh_cnt == OH-1) && (ow_cnt == OW-1);

    logic                       mac_clr;
    logic                       mac_en;
    logic signed [DATA_W-1:0]   mac_pix;
    logic signed [DATA_W-1:0]   mac_w   [0:OC-1];
    logic signed [ACC_W-1:0]    mac_acc [0:OC-1];
    
    //generate each mac unit
    genvar gi;
    generate
        for (gi = 0; gi < OC; gi++) begin : G_MACS
            mac_unit #(
                .A_W(DATA_W), .B_W(DATA_W), .ACC_W(ACC_W)
            ) u_mac (
                .clk  (clk),
                .rst_n(rst_n),
                .clr  (mac_clr),
                .en   (mac_en),
                .a    (mac_pix),
                .b    (mac_w[gi]),
                .acc  (mac_acc[gi])
            );
        end
    endgenerate

    //tap index decomposition
    logic [1:0] kh_sel, kw_sel;
    always_comb begin
        unique case (tap_idx[3:0])
            4'd0: begin kh_sel = 2'd0; kw_sel = 2'd0; end
            4'd1: begin kh_sel = 2'd0; kw_sel = 2'd1; end
            4'd2: begin kh_sel = 2'd0; kw_sel = 2'd2; end
            4'd3: begin kh_sel = 2'd1; kw_sel = 2'd0; end
            4'd4: begin kh_sel = 2'd1; kw_sel = 2'd1; end
            4'd5: begin kh_sel = 2'd1; kw_sel = 2'd2; end
            4'd6: begin kh_sel = 2'd2; kw_sel = 2'd0; end
            4'd7: begin kh_sel = 2'd2; kw_sel = 2'd1; end
            4'd8: begin kh_sel = 2'd2; kw_sel = 2'd2; end
            default: begin kh_sel = 2'd0; kw_sel = 2'd0; end
        endcase
    end

    assign mac_pix = win_shadow[kh_sel][kw_sel];
    generate
        for (gi = 0; gi < OC; gi++) begin : G_WTAP
            assign mac_w[gi] = weight_rom[gi*N_TAPS + kh_sel*K + kw_sel];
        end
    endgenerate

    
    wire window_arriving = (state == S_FEED) && lb_out_valid;

    always_comb begin
        state_n = state;
        unique case (state)
            S_FEED   : if (lb_out_valid)            state_n = S_COMPUTE;
            S_COMPUTE: if (tap_idx == N_TAPS-1)     state_n = S_WRITE;
            S_WRITE  : if (wr_oc == OC-1)
                           state_n = last_output_now ? S_DONE : S_FEED;
            
            S_DONE   : if (in_valid)                state_n = S_FEED; 
            default  :                              state_n = S_FEED;
        endcase
    end

    //indicate hardware is ready for another image
    assign in_ready    = (state == S_FEED) || (state == S_DONE);
    assign lb_in_valid = in_valid && in_ready;

    assign mac_clr = window_arriving;
    assign mac_en  = (state == S_COMPUTE);

    assign out_we   = (state == S_WRITE);
    assign out_addr = wr_oc * (OH*OW) + oh_cnt * OW + ow_cnt;
    assign out_data = mac_acc[wr_oc] + bias_rom[wr_oc];

    assign done     = (state == S_DONE);

    //sequential convolution logic
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state   <= S_FEED;
            tap_idx <= '0;
            wr_oc   <= '0;
            oh_cnt  <= '0;
            ow_cnt  <= '0;
            for (int i = 0; i < K; i++)
                for (int j = 0; j < K; j++)
                    win_shadow[i][j] <= '0;
        end
        else begin
            state <= state_n;

            if (window_arriving) begin
                for (int i = 0; i < K; i++)
                    for (int j = 0; j < K; j++)
                        win_shadow[i][j] <= lb_window[i][j];
            end

            //reset the output position counters when a new image begins
            if (state == S_DONE && in_valid) begin
                oh_cnt <= '0;
                ow_cnt <= '0;
            end

            //tap counter
            if (state == S_COMPUTE) begin
                tap_idx <= (tap_idx == N_TAPS-1) ? '0 : (tap_idx + 1'b1);
            end
            else begin
                tap_idx <= '0;
            end

            //write phase oc counter
            if (state == S_WRITE) begin
                wr_oc <= (wr_oc == OC-1) ? '0 : (wr_oc + 1'b1);
            end
            else begin
                wr_oc <= '0;
            end

            //advance output position at the end of each WRITE phase
            if (state == S_WRITE && wr_oc == OC-1 && !last_output_now) begin
                if (ow_cnt == OW-1) begin
                    ow_cnt <= '0;
                    oh_cnt <= oh_cnt + 1'b1;
                end
                else begin
                    ow_cnt <= ow_cnt + 1'b1;
                end
            end
        end
    end

endmodule
