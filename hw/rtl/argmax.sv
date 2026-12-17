module argmax #(
    parameter int N        = 10,
    parameter int IDX_W    = $clog2(N),
    parameter int DATA_W   = 32
) (
    input  logic                       clk,
    input  logic                       rst_n,
    input  logic                       start,
    output logic                       done,

    output logic [$clog2(N)-1:0]       in_addr,
    input  logic signed [DATA_W-1:0]   in_data,

    output logic [IDX_W-1:0]           pred,
    output logic signed [DATA_W-1:0]   confidence
);

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t state;

    logic [$clog2(N):0]      issue_cnt;
    logic [$clog2(N):0]      data_cnt;
    logic                    data_valid;
    logic signed [DATA_W-1:0] best_val;
    logic [IDX_W-1:0]        best_idx;

    assign in_addr = issue_cnt[$clog2(N)-1:0];
    assign done    = (state == S_DONE);
    assign pred    = best_idx;
    assign confidence = best_val;
    
    //argmax fsm
    //S_IDLE -> reset state, reinitializes best_val
    //S_RUN -> compares in_data to bust_val to determine an overall highest value (armgax)
    //S_DONE -> fsm finishes
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state      <= S_IDLE;
            issue_cnt  <= '0;
            data_cnt   <= '0;
            data_valid <= 1'b0;
            best_val   <= 32'sh8000_0000;
            best_idx   <= '0;
        end
        else begin
            unique case (state)
                S_IDLE: if (start) begin
                    issue_cnt  <= '0;
                    data_cnt   <= '0;
                    data_valid <= 1'b0;
                    best_val   <= 32'sh8000_0000;
                    best_idx   <= '0;
                    state      <= S_RUN;
                end
                S_RUN: begin
                    if (issue_cnt < N) issue_cnt <= issue_cnt + 1'b1;

                    if (issue_cnt == 0 && !data_valid) begin
                        data_cnt   <= 0;
                        data_valid <= 1'b1;
                    end
                    else if (data_valid) begin
                        if (in_data > best_val) begin
                            best_val <= in_data;
                            best_idx <= data_cnt[IDX_W-1:0];
                        end
                        if (data_cnt == N-1) state <= S_DONE;
                        else                  data_cnt <= data_cnt + 1'b1;
                    end
                end
                S_DONE: ;
            endcase
        end
    end

endmodule
