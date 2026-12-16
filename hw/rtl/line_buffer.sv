module line_buffer #(
    parameter int DATA_W = 8,
    parameter int IMG_W  = 28,
    parameter int IMG_H  = 28,
    parameter int K      = 3
) (
    input  logic                       clk,
    input  logic                       rst_n,
    input  logic signed [DATA_W-1:0]   in_pixel,
    input  logic                       in_valid,

    output logic                       out_valid,
    output logic signed [DATA_W-1:0]   window [0:K-1][0:K-1]
);

    logic signed [DATA_W-1:0] buf_row [0:K-2][0:IMG_W-1];
    logic signed [DATA_W-1:0] cur_row [0:IMG_W-1];

    //position counters
    logic [$clog2(IMG_W):0] col_cnt; 
    logic [$clog2(IMG_H):0] row_cnt; 

    //wrtie logic
    integer i, j;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            col_cnt <= '0;
            row_cnt <= '0;
            for (i = 0; i < K-1; i++)
                for (j = 0; j < IMG_W; j++)
                    buf_row[i][j] <= '0;
            for (j = 0; j < IMG_W; j++)
                cur_row[j] <= '0;
        end
        else if (in_valid) begin
            //place pixel into current row at col_cnt
            cur_row[col_cnt] <= in_pixel;

            if (col_cnt == IMG_W-1) begin
                //rotate the row buffer up at the end of each row
                for (i = 0; i < K-2; i++)
                    for (j = 0; j < IMG_W; j++)
                        buf_row[i][j] <= buf_row[i+1][j];
                // Push cur_row data into newest row slot
                for (j = 0; j < IMG_W-1; j++)
                    buf_row[K-2][j] <= cur_row[j];
                buf_row[K-2][IMG_W-1] <= in_pixel;

                col_cnt <= '0;
                row_cnt <= row_cnt + 1'b1;
            end
            else begin
                col_cnt <= col_cnt + 1'b1;
            end
        end
    end

    //generate window output
    genvar gi, gj;
    generate
        for (gi = 0; gi < K-1; gi++) begin : G_WIN_ROW
            for (gj = 0; gj < K; gj++) begin : G_WIN_COL
                assign window[gi][gj] = buf_row[gi][col_cnt - (K-1) + gj];
            end
        end
        for (gj = 0; gj < K; gj++) begin : G_WIN_BOTROW
            assign window[K-1][gj] =
                   (gj == K-1) ? in_pixel
                               : cur_row[col_cnt - (K-1) + gj];
        end
    endgenerate

    //signal if output is valid or not
    assign out_valid = in_valid
                    && (row_cnt >= (K-1))
                    && (col_cnt >= (K-1));

endmodule
