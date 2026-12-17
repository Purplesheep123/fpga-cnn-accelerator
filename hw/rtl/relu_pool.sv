
module relu_pool #(
    parameter int IH      = 26,
    parameter int IW      = 26,
    parameter int OC      = 8,
    parameter int M_REQ   = 283,
    parameter int IN_AW   = 13,
    parameter int OUT_AW  = 11
) (
    input  logic                       clk,
    input  logic                       rst_n,
    input  logic                       start,
    output logic                       done,

    output logic [IN_AW-1:0]           rd_addr,
    input  logic signed [31:0]         rd_data,

    output logic                       wr_we,
    output logic [OUT_AW-1:0]          wr_addr,
    output logic signed [7:0]          wr_data
);

    localparam int OH = IH / 2;
    localparam int OW = IW / 2;
    localparam logic signed [31:0] NEG_INF = 32'sh8000_0000;

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_WRITE, S_DONE} state_t;
    state_t state;

    logic [$clog2(OC):0] oc_cnt;
    logic [$clog2(OH):0] ph_cnt;
    logic [$clog2(OW):0] pw_cnt;
    logic [2:0]          read_phase;       // 0..4
    logic signed [31:0]  cur_max;
    logic signed [31:0]  final_max;

    //address generation: cycle through the four 2x2 positions in phases 0..3.
    logic signed [11:0] h_off, w_off;
    always_comb begin
        unique case (read_phase[1:0])
            2'd0: begin h_off = 0; w_off = 0; end
            2'd1: begin h_off = 0; w_off = 1; end
            2'd2: begin h_off = 1; w_off = 0; end
            2'd3: begin h_off = 1; w_off = 1; end
        endcase
    end
    assign rd_addr = oc_cnt * IH * IW
                   + (2 * ph_cnt + h_off) * IW
                   + (2 * pw_cnt + w_off);

    //combinational running max -- includes the rd_data arriving this cycle
    //for phases 1-4. Phase 4 is the final value used for the write.
    logic signed [31:0] running_max;
    always_comb begin
        unique case (read_phase)
            3'd0   : running_max = NEG_INF;            
            3'd1   : running_max = rd_data;            
            default: running_max = (rd_data > cur_max) ? rd_data : cur_max;
        endcase
    end

    //ReLU + Q15 requant
    //multiplication
    logic        [31:0] relu_val;
    logic        [63:0] scaled;
    logic signed [7:0]  q_int8;
    assign relu_val = (final_max < 0) ? 32'd0 : final_max;
    assign scaled   = relu_val * M_REQ + 32'd16384;     

    always_comb begin
        logic [63:0] s;
        s = scaled >> 15;
        if (s > 64'd127) q_int8 = 8'sd127;
        else             q_int8 = s[7:0];
    end

    assign wr_we   = (state == S_WRITE);
    assign wr_addr = oc_cnt * OH * OW + ph_cnt * OW + pw_cnt;
    assign wr_data = q_int8;
    assign done    = (state == S_DONE);

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            oc_cnt     <= '0;
            ph_cnt     <= '0;
            pw_cnt     <= '0;
            read_phase <= '0;
            cur_max    <= NEG_INF;
            final_max  <= NEG_INF;
        end
        else begin
            unique case (state)
                S_IDLE: if (start) begin
                    oc_cnt     <= '0;
                    ph_cnt     <= '0;
                    pw_cnt     <= '0;
                    read_phase <= '0;
                    cur_max    <= NEG_INF;
                    final_max  <= NEG_INF;
                    state      <= S_RUN;
                end
                S_RUN: begin
                    //update the running max each phase that produces a sample
                    if (read_phase == 3'd1 ||
                        read_phase == 3'd2 ||
                        read_phase == 3'd3) begin
                        cur_max <= running_max;
                    end

                    if (read_phase == 3'd4) begin
                        final_max  <= running_max;
                        read_phase <= '0;
                        cur_max    <= NEG_INF;
                        state      <= S_WRITE;
                    end
                    else begin
                        read_phase <= read_phase + 1'b1;
                    end
                end
                S_WRITE: begin
                    if (pw_cnt == OW-1) begin
                        pw_cnt <= '0;
                        if (ph_cnt == OH-1) begin
                            ph_cnt <= '0;
                            if (oc_cnt == OC-1) state <= S_DONE;
                            else begin
                                oc_cnt <= oc_cnt + 1'b1;
                                state  <= S_RUN;
                            end
                        end
                        else begin
                            ph_cnt <= ph_cnt + 1'b1;
                            state  <= S_RUN;
                        end
                    end
                    else begin
                        pw_cnt <= pw_cnt + 1'b1;
                        state  <= S_RUN;
                    end
                end
                S_DONE: ;
            endcase
        end
    end

endmodule
