module conv2_layer #(
    parameter int IH        = 13,
    parameter int IW        = 13,
    parameter int IC        = 8,
    parameter int K         = 3,
    parameter int OC        = 16,
    parameter int DATA_W    = 8,
    parameter int ACC_W     = 32,

    parameter string W_INIT = "layer2_weights.mem",
    parameter string B_INIT = "layer2_bias.mem"
) (
    input  logic                       clk,
    input  logic                       rst_n,
    input  logic                       start,
    output logic                       done,

    //read port to pool1 bram
    output logic [$clog2(IC*IH*IW)-1:0]                         in_addr,
    input  logic signed [DATA_W-1:0]                            in_data,

    //write port to conv2 fmap bram
    output logic                                                out_we,
    output logic [$clog2(OC*(IH-K+1)*(IW-K+1))-1:0]             out_addr,
    output logic signed [ACC_W-1:0]                             out_data
);

    localparam int OH      = IH - K + 1;          // 11
    localparam int OW      = IW - K + 1;          // 11
    localparam int N_TAPS  = IC * K * K;          // 72
    localparam int TAP_W   = $clog2(N_TAPS + 2);

    //instantiate roms for weights
    (* rom_style = "block" *) logic signed [DATA_W-1:0] weight_rom [0:OC*N_TAPS-1];
    (* rom_style = "block" *) logic signed [ACC_W-1:0]  bias_rom   [0:OC-1];
    initial begin
        $readmemh(W_INIT, weight_rom);
        $readmemh(B_INIT, bias_rom);
    end

    
    typedef enum logic [1:0] {S_IDLE, S_COMPUTE, S_WRITE, S_DONE} state_t;
    state_t state, state_n;

    //position counters
    logic [$clog2(OH)-1:0] oh_cnt;
    logic [$clog2(OW)-1:0] ow_cnt;
    logic [$clog2(OC)-1:0] wr_oc;

    //issue counter
    logic [TAP_W-1:0] tap_issue;            // tap whose addr we're driving now
    logic [TAP_W-1:0] tap_data;             // tap whose data is on rd_data now
    logic             tap_data_valid;

    logic [$clog2(IC)-1:0] issue_ic;
    logic [1:0]            issue_kh;
    logic [1:0]            issue_kw;

    //read address for the tap currently being issued
    assign in_addr = issue_ic * IH*IW
                   + (oh_cnt + issue_kh) * IW
                   + (ow_cnt + issue_kw);

    logic                       mac_clr;
    logic                       mac_en;
    logic signed [DATA_W-1:0]   mac_pix;
    logic signed [DATA_W-1:0]   mac_w   [0:OC-1];
    logic signed [ACC_W-1:0]    mac_acc [0:OC-1];

    //generate mac units
    genvar gi;
    generate
        for (gi = 0; gi < OC; gi++) begin : G_MACS
            mac_unit #(.A_W(DATA_W), .B_W(DATA_W), .ACC_W(ACC_W))
            u_mac (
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

    //pixel and weight selection use the *data* tap index (1 cycle delayed).
    assign mac_pix = in_data;
    generate
        for (gi = 0; gi < OC; gi++) begin : G_WTAP
            assign mac_w[gi] = weight_rom[gi*N_TAPS + tap_data];
        end
    endgenerate

    wire last_output_pos = (oh_cnt == OH-1) && (ow_cnt == OW-1);

    always_comb begin
        state_n = state;
        unique case (state)
            S_IDLE   : if (start)                                  state_n = S_COMPUTE;
            S_COMPUTE: if (tap_data_valid && tap_data == N_TAPS-1) state_n = S_WRITE;
            S_WRITE  : if (wr_oc == OC-1)
                            state_n = last_output_pos ? S_DONE : S_COMPUTE;
            S_DONE   :                                             state_n = S_DONE;
        endcase
    end

    //mac_clr fires the cycle BEFORE the first valid data lands so the MAC's
    //synchronous clear takes effect on the first accumulate edge.
    assign mac_clr = (state == S_COMPUTE) && (tap_issue == 0) && !tap_data_valid;
    assign mac_en  = (state == S_COMPUTE) && tap_data_valid;

    assign out_we   = (state == S_WRITE);
    assign out_addr = wr_oc * OH * OW + oh_cnt * OW + ow_cnt;
    assign out_data = mac_acc[wr_oc] + bias_rom[wr_oc];

    assign done = (state == S_DONE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state          <= S_IDLE;
            oh_cnt         <= '0;
            ow_cnt         <= '0;
            wr_oc          <= '0;
            tap_issue      <= '0;
            tap_data       <= '0;
            tap_data_valid <= 1'b0;
            issue_ic       <= '0;
            issue_kh       <= '0;
            issue_kw       <= '0;
        end
        else begin
            state <= state_n;

            unique case (state)
                S_IDLE: if (start) begin
                    oh_cnt         <= '0;
                    ow_cnt         <= '0;
                    tap_issue      <= '0;
                    tap_data       <= '0;
                    tap_data_valid <= 1'b0;
                    issue_ic       <= '0;
                    issue_kh       <= '0;
                    issue_kw       <= '0;
                end

                S_COMPUTE: begin
                    //tap_issue advances every cycle until N_TAPS, tap_data follows one cycle behind.
                    if (tap_issue < N_TAPS) begin
                        tap_issue <= tap_issue + 1'b1;

                        if (issue_kw == K-1) begin
                            issue_kw <= '0;
                            if (issue_kh == K-1) begin
                                issue_kh <= '0;
                                if (issue_ic != IC-1)
                                    issue_ic <= issue_ic + 1'b1;
                            end
                            else begin
                                issue_kh <= issue_kh + 1'b1;
                            end
                        end
                        else begin
                            issue_kw <= issue_kw + 1'b1;
                        end
                    end

                    //tap_data_valid goes high once we've issued at least one read
                    if (tap_issue == 0 && !tap_data_valid) begin
                        tap_data       <= 0;
                        tap_data_valid <= 1'b1;    
                    end
                    else if (tap_data_valid && tap_data < N_TAPS-1) begin
                        tap_data <= tap_data + 1'b1;
                    end
                end

                S_WRITE: begin
                    if (wr_oc == OC-1) begin
                        wr_oc          <= '0;
                        tap_issue      <= '0;
                        tap_data       <= '0;
                        tap_data_valid <= 1'b0;
                        issue_ic       <= '0;
                        issue_kh       <= '0;
                        issue_kw       <= '0;
                        if (!last_output_pos) begin
                            if (ow_cnt == OW-1) begin
                                ow_cnt <= '0;
                                oh_cnt <= oh_cnt + 1'b1;
                            end
                            else ow_cnt <= ow_cnt + 1'b1;
                        end
                    end
                    else begin
                        wr_oc <= wr_oc + 1'b1;
                    end
                end

                default: ;
            endcase
        end
    end

endmodule
