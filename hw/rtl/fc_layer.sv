module fc_layer #(
    parameter int FC_IN     = 400,
    parameter int FC_OUT    = 10,
    parameter int DATA_W    = 8,
    parameter int ACC_W     = 32,

    parameter string W_INIT = "fc_weights.mem",
    parameter string B_INIT = "fc_bias.mem"
) (
    input  logic                        clk,
    input  logic                        rst_n,
    input  logic                        start,
    output logic                        done,

    //read port to pool2 bram
    output logic [$clog2(FC_IN)-1:0]    in_addr,
    input  logic signed [DATA_W-1:0]    in_data,

    //write port to logits bram
    output logic                        out_we,
    output logic [$clog2(FC_OUT)-1:0]   out_addr,
    output logic signed [ACC_W-1:0]     out_data
);

    (* rom_style = "block" *) logic signed [DATA_W-1:0] weight_rom [0:FC_OUT*FC_IN-1];
    (* rom_style = "block" *) logic signed [ACC_W-1:0]  bias_rom   [0:FC_OUT-1];
    initial begin
        $readmemh(W_INIT, weight_rom);
        $readmemh(B_INIT, bias_rom);
    end

    typedef enum logic [1:0] {S_IDLE, S_COMPUTE, S_WRITE, S_DONE} state_t;
    state_t state;

    logic [$clog2(FC_IN)+1:0]   issue_cnt;     //address being issued
    logic [$clog2(FC_IN)+1:0]   data_cnt;      //data tap index (issue - 1)
    logic                        data_valid;
    logic [$clog2(FC_OUT):0]    wr_oc;

    assign in_addr = issue_cnt[$clog2(FC_IN)-1:0];

    //10 parallel MACs
    logic                       mac_clr;
    logic                       mac_en;
    logic signed [DATA_W-1:0]   mac_w [0:FC_OUT-1];
    logic signed [ACC_W-1:0]    mac_acc [0:FC_OUT-1];

    genvar gi;
    generate
        for (gi = 0; gi < FC_OUT; gi++) begin : G_MACS
            mac_unit #(.A_W(DATA_W), .B_W(DATA_W), .ACC_W(ACC_W))
            u_mac (
                .clk  (clk),
                .rst_n(rst_n),
                .clr  (mac_clr),
                .en   (mac_en),
                .a    (in_data),
                .b    (mac_w[gi]),
                .acc  (mac_acc[gi])
            );
        end
        for (gi = 0; gi < FC_OUT; gi++) begin : G_WTAP
            assign mac_w[gi] = weight_rom[gi*FC_IN + data_cnt[$clog2(FC_IN)-1:0]];
        end
    endgenerate

    assign mac_clr = (state == S_COMPUTE) && (issue_cnt == 0) && !data_valid;
    assign mac_en  = (state == S_COMPUTE) && data_valid;

    assign out_we   = (state == S_WRITE);
    assign out_addr = wr_oc[$clog2(FC_OUT)-1:0];
    assign out_data = mac_acc[wr_oc] + bias_rom[wr_oc];

    assign done = (state == S_DONE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            issue_cnt  <= '0;
            data_cnt   <= '0;
            data_valid <= 1'b0;
            wr_oc      <= '0;
        end
        else begin
            unique case (state)
                S_IDLE: if (start) begin
                    issue_cnt  <= '0;
                    data_cnt   <= '0;
                    data_valid <= 1'b0;
                    wr_oc      <= '0;
                    state      <= S_COMPUTE;
                end
                S_COMPUTE: begin
                    if (issue_cnt < FC_IN) issue_cnt <= issue_cnt + 1'b1;

                    if (issue_cnt == 0 && !data_valid) begin
                        data_cnt   <= 0;
                        data_valid <= 1'b1;
                    end
                    else if (data_valid && data_cnt < FC_IN-1) begin
                        data_cnt <= data_cnt + 1'b1;
                    end
                    else if (data_valid && data_cnt == FC_IN-1) begin
                        //last accumulate edge happens this cycles
                        state    <= S_WRITE;
                        wr_oc    <= '0;
                    end
                end
                S_WRITE: begin
                    if (wr_oc == FC_OUT-1) state <= S_DONE;
                    else                   wr_oc <= wr_oc + 1'b1;
                end
                S_DONE: ;
            endcase
        end
    end

endmodule
