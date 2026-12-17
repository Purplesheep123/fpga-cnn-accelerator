module pool (
    input  logic clk,
    input  logic rst_n,

    input  logic start,
    output logic done,

    //read from Conv1 feature-map BRAM: 26 * 26 * 8 = 5408 entries.
    output logic [12:0] rd_addr,
    input  logic signed [31:0] rd_data,

    //write to Pool1 output BRAM: 13 * 13 * 8 = 1352 entries.
    //conv2 expects INT8 input, so the pooled/ReLU'd INT32 is requantized.
    output logic wr_we,
    output logic [10:0] wr_addr,
    output logic signed [7:0] wr_data
);

    typedef enum logic [2:0] {
        S_IDLE,
        S_READ_A,
        S_READ_B,
        S_READ_C,
        S_READ_D,
        S_FINAL,
        S_WRITE,
        S_DONE
    } state_t;

    state_t state;

    logic [2:0] oc;       // 0..7 output channels
    logic [3:0] ph;       // 0..12 pooled row
    logic [3:0] pw;       // 0..12 pooled col

    logic [4:0] in_row;   // 0, 2, 4, ... 24
    logic [4:0] in_col;   // 0, 2, 4, ... 24

    logic signed [31:0] cur_max;
    logic signed [31:0] final_max;
    logic signed [31:0] relu_out;
    logic signed [63:0] scaled;
    logic signed [63:0] shifted;
    logic signed [7:0] q_out;

    relu u_relu (
        .data_in (final_max),
        .data_out(relu_out)
    );

    assign in_row = ph << 1;
    assign in_col = pw << 1;
    assign done = (state == S_DONE);

    //requantization for pooling
    assign scaled  = (64'sd36 * relu_out) + (64'sd1 <<< 14);
    assign shifted = scaled >>> 15;

    always_comb begin
        if (shifted > 64'sd127)
            q_out = 8'sd127;
        else if (shifted < 64'sd0)
            q_out = 8'sd0;
        else
            q_out = shifted[7:0];
    end

    always_comb begin
        rd_addr = 13'd0;
        wr_we   = 1'b0;
        wr_addr = 11'd0;
        wr_data = 8'sd0;

        unique case (state)
            S_READ_A: begin
                rd_addr = oc * 26 * 26
                        + in_row * 26
                        + in_col;
            end

            S_READ_B: begin
                rd_addr = oc * 26 * 26
                        + in_row * 26
                        + (in_col + 1);
            end

            S_READ_C: begin
                rd_addr = oc * 26 * 26
                        + (in_row + 1) * 26
                        + in_col;
            end

            S_READ_D: begin
                rd_addr = oc * 26 * 26
                        + (in_row + 1) * 26
                        + (in_col + 1);
            end

            S_WRITE: begin
                wr_we = 1'b1;
                wr_addr = oc * 13 * 13
                        + ph * 13
                        + pw;
                wr_data = q_out;
            end

            default: begin
            end
        endcase
    end

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state     <= S_IDLE;
            oc        <= 3'd0;
            ph        <= 4'd0;
            pw        <= 4'd0;
            cur_max   <= 32'sh8000_0000;
            final_max <= 32'sd0;
        end
        else begin
            unique case (state)
                S_IDLE: begin
                    if (start) begin
                        oc        <= 3'd0;
                        ph        <= 4'd0;
                        pw        <= 4'd0;
                        cur_max   <= 32'sh8000_0000;
                        final_max <= 32'sd0;
                        state     <= S_READ_A;
                    end
                end

                S_READ_A: begin
                    //issue address A, bram returns A next cycle
                    state <= S_READ_B;
                end

                S_READ_B: begin
                    //rd_data is A, address B is issued this cycle
                    cur_max <= rd_data;
                    state   <= S_READ_C;
                end

                S_READ_C: begin
                    //rd_data is B, address C is issued this cycle
                    if (rd_data > cur_max)
                        cur_max <= rd_data;
                    state <= S_READ_D;
                end

                S_READ_D: begin
                    //rd_data is C, address D is issued this cycle
                    if (rd_data > cur_max)
                        cur_max <= rd_data;
                    state <= S_FINAL;
                end

                S_FINAL: begin
                    //rd_data is D, finish the 2x2 max
                    if (rd_data > cur_max)
                        final_max <= rd_data;
                    else
                        final_max <= cur_max;
                    state <= S_WRITE;
                end

                S_WRITE: begin
                    cur_max <= 32'sh8000_0000;

                    if (pw == 4'd12) begin
                        pw <= 4'd0;

                        if (ph == 4'd12) begin
                            ph <= 4'd0;

                            if (oc == 3'd7) begin
                                state <= S_DONE;
                            end
                            else begin
                                oc    <= oc + 1'b1;
                                state <= S_READ_A;
                            end
                        end
                        else begin
                            ph    <= ph + 1'b1;
                            state <= S_READ_A;
                        end
                    end
                    else begin
                        pw    <= pw + 1'b1;
                        state <= S_READ_A;
                    end
                end

                S_DONE: begin
                    if (!start)
                        state <= S_IDLE;
                end

                default: begin
                    state <= S_IDLE;
                end
            endcase
        end
    end

endmodule
