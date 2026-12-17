module bram_streamer #(
    parameter int N_PIX  = 28*28,
    parameter int DATA_W = 8
) (
    input  logic                          clk,
    input  logic                          rst_n,
    input  logic                          start,
    output logic                          done,

    // bram read port (1-cycle latency)
    output logic [$clog2(N_PIX)-1:0]      in_addr,
    input  logic signed [DATA_W-1:0]      bram_data,

    // pixel stream to conv_layer
    output logic                          in_valid,
    output logic signed [DATA_W-1:0]      in_pixel,
    input  logic                          in_ready
);

    typedef enum logic [1:0] {S_IDLE, S_ISSUE, S_DRAIN, S_DONE} state_t;
    state_t state;

    logic [$clog2(N_PIX):0] issue_cnt;     
    logic [$clog2(N_PIX):0] valid_cnt;     
    logic                    pending;       
    logic signed [DATA_W-1:0] pix_buf;
    logic                    pix_buf_full;

    assign in_addr  = issue_cnt[$clog2(N_PIX)-1:0];
    assign in_valid = pix_buf_full;
    assign in_pixel = pix_buf;
    assign done     = (state == S_DONE);
    
    //fsm to manage bram buffer
    //accoutns for bram reading latency
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state        <= S_IDLE;
            issue_cnt    <= '0;
            valid_cnt    <= '0;
            pending      <= 1'b0;
            pix_buf      <= '0;
            pix_buf_full <= 1'b0;
        end
        else begin
            if (pending) begin
                pix_buf      <= bram_data;
                pix_buf_full <= 1'b1;
                pending      <= 1'b0;
            end
            if (pix_buf_full && in_ready) begin
                pix_buf_full <= 1'b0;
                valid_cnt    <= valid_cnt + 1'b1;
            end

            unique case (state)
                S_IDLE: if (start) begin
                    issue_cnt <= '0;
                    valid_cnt <= '0;
                    state     <= S_ISSUE;
                end
                S_ISSUE: begin
                    if (!pix_buf_full && !pending && issue_cnt < N_PIX) begin
                        pending   <= 1'b1;
                        issue_cnt <= issue_cnt + 1'b1;
                    end
                    if (issue_cnt == N_PIX && !pending && !pix_buf_full)
                        state <= S_DRAIN;
                end
                S_DRAIN: begin
                    if (valid_cnt == N_PIX) state <= S_DONE;
                end
                S_DONE: if (!start) state <= S_DONE;
            endcase
        end
    end

endmodule
