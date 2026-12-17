module cnn_top (
    input  logic clk,
    input  logic rst_n,
    input  logic start,
    output logic done,
    output logic [3:0] pred,
    output logic signed [31:0] confidence,

  
    output logic [9:0]  in_addr,           
    input  logic signed [7:0]  in_data,


    output logic        c1_we,
    output logic [12:0] c1_waddr,            
    output logic signed [31:0] c1_wdata,
    output logic [12:0] c1_raddr,
    input  logic signed [31:0] c1_rdata,

  
    output logic        p1_we,
    output logic [10:0] p1_waddr,            
    output logic signed [7:0]  p1_wdata,
    output logic [10:0] p1_raddr,
    input  logic signed [7:0]  p1_rdata,

    
    output logic        c2_we,
    output logic [10:0] c2_waddr,           
    output logic signed [31:0] c2_wdata,
    output logic [10:0] c2_raddr,
    input  logic signed [31:0] c2_rdata,


    output logic        p2_we,
    output logic [8:0]  p2_waddr,         
    output logic signed [7:0]  p2_wdata,
    output logic [8:0]  p2_raddr,
    input  logic signed [7:0]  p2_rdata,

   
    output logic        lg_we,
    output logic [3:0]  lg_waddr,
    output logic signed [31:0] lg_wdata,
    output logic [3:0]  lg_raddr,
    input  logic signed [31:0] lg_rdata
);

   
    typedef enum logic [3:0] {
        S_IDLE, S_CONV1, S_POOL1, S_CONV2, S_POOL2, S_FC, S_ARGMAX, S_DONE
    } state_t;
    state_t state;

    logic str_start, str_done;
    logic c1_start,  c1_done;
    logic p1_start,  p1_done;
    logic c2_start,  c2_done;
    logic p2_start,  p2_done;
    logic fc_start,  fc_done;
    logic ax_start,  ax_done;

    always_comb begin
        str_start = 1'b0;
        c1_start  = 1'b0;
        p1_start  = 1'b0;
        c2_start  = 1'b0;
        p2_start  = 1'b0;
        fc_start  = 1'b0;
        ax_start  = 1'b0;
        unique case (state)
            S_CONV1 : begin str_start = 1'b1; c1_start = 1'b1; end
            S_POOL1 : p1_start = 1'b1;
            S_CONV2 : c2_start = 1'b1;
            S_POOL2 : p2_start = 1'b1;
            S_FC    : fc_start = 1'b1;
            S_ARGMAX: ax_start = 1'b1;
            default : ;
        endcase
    end

    //fsm that controls the flow of fsm
    //conv1 layer -> maxpool -> conv2 -> maxpool -> fc -> argmax -> output prediction
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) state <= S_IDLE;
        else begin
            unique case (state)
                S_IDLE  : if (start)    state <= S_CONV1;
                S_CONV1 : if (c1_done)  state <= S_POOL1;
                S_POOL1 : if (p1_done)  state <= S_CONV2;
                S_CONV2 : if (c2_done)  state <= S_POOL2;
                S_POOL2 : if (p2_done)  state <= S_FC;
                S_FC    : if (fc_done)  state <= S_ARGMAX;
                S_ARGMAX: if (ax_done)  state <= S_DONE;
                S_DONE  : if (!start)   state <= S_DONE;
                default : state <= S_IDLE;
            endcase
        end
    end

    assign done = (state == S_DONE);

   
    logic        c1_in_valid, c1_in_ready;
    logic signed [7:0] c1_in_pixel;
    
    
    //instantiations for each layer of cnn
    
    bram_streamer #(.N_PIX(28*28), .DATA_W(8))
    u_streamer (
        .clk      (clk),
        .rst_n    (rst_n),
        .start    (str_start),
        .done     (str_done),
        .in_addr  (in_addr),
        .bram_data(in_data),
        .in_valid (c1_in_valid),
        .in_pixel (c1_in_pixel),
        .in_ready (c1_in_ready)
    );

    conv_layer #(
        .IMG_H(28), .IMG_W(28), .K(3), .OC(8),
        .DATA_W(8), .ACC_W(32),
        .W_INIT("layer1_weights.mem"),
        .B_INIT("layer1_bias.mem")
    ) u_conv1 (
        .clk      (clk),
        .rst_n    (rst_n),
        .in_valid (c1_in_valid),
        .in_pixel (c1_in_pixel),
        .in_ready (c1_in_ready),
        .out_we   (c1_we),
        .out_addr (c1_waddr),
        .out_data (c1_wdata),
        .done     (c1_done)
    );

   
    pool u_pool1 (
        .clk    (clk),
        .rst_n  (rst_n),
        .start  (p1_start),
        .done   (p1_done),
        .rd_addr(c1_raddr),
        .rd_data(c1_rdata),
        .wr_we  (p1_we),
        .wr_addr(p1_waddr),
        .wr_data(p1_wdata)
    );

 
    conv2_layer #(
        .IH(13), .IW(13), .IC(8), .K(3), .OC(16),
        .DATA_W(8), .ACC_W(32),
        .W_INIT("layer2_weights.mem"),
        .B_INIT("layer2_bias.mem")
    ) u_conv2 (
        .clk     (clk),
        .rst_n   (rst_n),
        .start   (c2_start),
        .done    (c2_done),
        .in_addr (p1_raddr),
        .in_data (p1_rdata),
        .out_we  (c2_we),
        .out_addr(c2_waddr),
        .out_data(c2_wdata)
    );

   
    relu_pool #(
        .IH(11), .IW(11), .OC(16), .M_REQ(48),
        .IN_AW(11), .OUT_AW(9)
    ) u_pool2 (
        .clk    (clk),
        .rst_n  (rst_n),
        .start  (p2_start),
        .done   (p2_done),
        .rd_addr(c2_raddr),
        .rd_data(c2_rdata),
        .wr_we  (p2_we),
        .wr_addr(p2_waddr),
        .wr_data(p2_wdata)
    );

   
    fc_layer #(
        .FC_IN(400), .FC_OUT(10),
        .DATA_W(8), .ACC_W(32),
        .W_INIT("fc_weights.mem"),
        .B_INIT("fc_bias.mem")
    ) u_fc (
        .clk     (clk),
        .rst_n   (rst_n),
        .start   (fc_start),
        .done    (fc_done),
        .in_addr (p2_raddr),
        .in_data (p2_rdata),
        .out_we  (lg_we),
        .out_addr(lg_waddr),
        .out_data(lg_wdata)
    );

  
    argmax #(.N(10), .DATA_W(32)) u_argmax (
        .clk    (clk),
        .rst_n  (rst_n),
        .start  (ax_start),
        .done   (ax_done),
        .in_addr(lg_raddr),
        .in_data(lg_rdata),
        .pred   (pred),
        .confidence(confidence)
    );

endmodule
