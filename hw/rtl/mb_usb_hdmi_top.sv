//-------------------------------------------------------------------------
//    mb_usb_hdmi_top.sv                                                 --
//    Zuofu Cheng                                                        --
//    2-29-24                                                            --
//    10-14-25                                                           --
//                                                                       --
//    Fall 2025 Distribution                                             --
//                                                                       --
//    For use with ECE 385 USB + HDMI                                    --
//    University of Illinois ECE Department                              --
//-------------------------------------------------------------------------

module mb_usb_hdmi_top(
    input logic Clk,
    input logic reset_rtl_0,
    
    //USB signals
    input logic [0:0] gpio_usb_int_tri_i,
    output logic gpio_usb_rst_tri_o,
    input logic usb_spi_miso,
    output logic usb_spi_mosi,
    output logic usb_spi_sclk,
    output logic usb_spi_ss,
    
    //UART
    input logic uart_rtl_0_rxd,
    output logic uart_rtl_0_txd,
    
    //HDMI
    output logic hdmi_tmds_clk_n,
    output logic hdmi_tmds_clk_p,
    output logic [2:0]hdmi_tmds_data_n,
    output logic [2:0]hdmi_tmds_data_p,
        
    //HEX displays
    output logic [7:0] hex_segA,
    output logic [3:0] hex_gridA,
    output logic [7:0] hex_segB,
    output logic [3:0] hex_gridB
    

);
    //intermediate signals for ocnnecting modules
    logic [31:0] keycode0_gpio, keycode1_gpio;
    logic clk_25MHz, clk_125MHz, clk, clk_100MHz;
    logic locked;
    logic [9:0] drawX, drawY, ballxsig, ballysig, ballsizesig;

    logic hsync, vsync, vde;
    logic [3:0] red, green, blue;
    logic reset_ah;
    
    assign reset_ah = reset_rtl_0;
    
    logic left_click;
    logic right_click;
    
    logic [8:0] cnn_gpio_out;
    logic [1:0] cnn_gpio_in;
    
    logic [7:0] cnn_in_pixel;
    logic       cnn_in_valid_gpio; 
    
    assign cnn_in_pixel = cnn_gpio_out[7:0];
    assign cnn_in_valid_gpio = cnn_gpio_out[8];
    
    //1 cycle edge detector
    logic cnn_in_valid_prev;
    logic cnn_in_valid_pulse;
    
    always_ff @(posedge Clk) begin
        cnn_in_valid_prev <= cnn_in_valid_gpio;
    end
    
    assign cnn_in_valid_pulse = cnn_in_valid_gpio & ~cnn_in_valid_prev;
    logic show_sprite_on;
    logic unknown_sprite_on;
    logic [3:0] display_pass;
    assign show_sprite_on = keycode0_gpio[31];
    assign unknown_sprite_on = keycode0_gpio[30];
    
    assign display_pass = unknown_sprite_on ? 4'd10:cnn_pred;

    logic       cnn_in_ready;
    logic       cnn_done;
    assign cnn_gpio_in[0] = cnn_in_ready;
    assign cnn_gpio_in[1] = cnn_done;


    logic        cnn_result_we;
    logic [12:0] cnn_result_addr;
    logic [31:0] cnn_result_data;
    
    //Keycode HEX drivers
    hex_driver HexA (
        .clk(Clk),
        .reset(reset_ah),
        .in({keycode0_gpio[31:28], keycode0_gpio[27:24], keycode0_gpio[23:20], keycode0_gpio[19:16]}),
        .hex_seg(hex_segA),
        .hex_grid(hex_gridA)
    );
    
    hex_driver HexB (
        .clk(Clk),
        .reset(reset_ah),
        .in({keycode0_gpio[15:12], keycode0_gpio[11:8], keycode0_gpio[7:4], keycode0_gpio[3:0]}),
        .hex_seg(hex_segB),
        .hex_grid(hex_gridB)
    );
    
    //block instantiation
    mb_usb mb_usb_i (
        .clk_100MHz(Clk),
        .gpio_usb_int_tri_i(gpio_usb_int_tri_i),
        .gpio_usb_keycode_0_tri_o(keycode0_gpio),
        .gpio_usb_keycode_1_tri_o(keycode1_gpio),
        .gpio_usb_rst_tri_o(gpio_usb_rst_tri_o),
        .reset_rtl_0(~reset_ah), //Block designs expect active low reset, all other modules are active high
        .uart_rtl_0_rxd(uart_rtl_0_rxd),
        .uart_rtl_0_txd(uart_rtl_0_txd),
        .usb_spi_miso(usb_spi_miso),
        .usb_spi_mosi(usb_spi_mosi),
        .usb_spi_sclk(usb_spi_sclk),
        .usb_spi_ss(usb_spi_ss),
        
        
        //cnn gpio
        .gpio_cnn_out_tri_o(cnn_gpio_out), // Output FROM MicroBlaze
        .gpio_cnn_in_tri_i(cnn_gpio_in),   // Input TO MicroBlaze
        
        //cnn bram
        .cnn_bram_clk (Clk),
        .cnn_bram_rst (reset_ah),
        .cnn_bram_en  (1'b1),                      // Always enabled
        .cnn_bram_we  ({4{cnn_result_we}}),           // Turn 1-bit WE into 4-bit Byte Enable
        .cnn_bram_addr({17'b0, cnn_result_addr, 2'b00}), // Shift left by 2 for Byte Addressing
        .cnn_bram_din (cnn_result_data),              // Write result data from CNN
        .cnn_bram_dout()
    );
        
    //clock wizard configured with a 1x and 5x clock for HDMI
    clk_wiz_0 clk_wiz (
        .clk_out1(clk_25MHz),
        .clk_out2(clk_125MHz),
        .reset(reset_ah),
        .locked(locked),
        .clk_in1(Clk)
    );
    
    //VGA Sync signal generator
    vga_controller vga (
        .pixel_clk(clk_25MHz),
        .reset(reset_ah),
        .hs(hsync),
        .vs(vsync),
        .active_nblank(vde),
        .drawX(drawX),
        .drawY(drawY)
    );    

    //Real Digital VGA to HDMI converter
    hdmi_tx_0 vga_to_hdmi (
        //Clocking and Reset
        .pix_clk(clk_25MHz),
        .pix_clkx5(clk_125MHz),
        .pix_clk_locked(locked),
        .rst(reset_ah),
        //Color and Sync Signals
        .red(red),
        .green(green),
        .blue(blue),
        .hsync(hsync),
        .vsync(vsync),
        .vde(vde),
        
        //aux Data (unused)
        .aux0_din(4'b0),
        .aux1_din(4'b0),
        .aux2_din(4'b0),
        .ade(1'b0),
        
        //Differential outputs
        .TMDS_CLK_P(hdmi_tmds_clk_p),          
        .TMDS_CLK_N(hdmi_tmds_clk_n),          
        .TMDS_DATA_P(hdmi_tmds_data_p),         
        .TMDS_DATA_N(hdmi_tmds_data_n)          
    );

    
    //Ball Module
    ball ball_instance(
        .Reset(reset_ah),
        .frame_clk(clk_25MHz),              
        
        .CursorX(keycode0_gpio[9:0]),    
        .CursorY_ext(keycode1_gpio),
        
        .BallX(ballxsig),
        .BallY(ballysig),
        .BallS(ballsizesig),
        .left_click(left_click),
        .right_click(right_click)
    );
    
   
    logic [9:0] draw_size_gpio;
    logic [9:0] conf_val_gpio;
    
    assign draw_size_gpio = keycode1_gpio[29:20];
    assign conf_val_gpio  = keycode1_gpio[19:10];

    //Color Mapper Module
    color_mapper color_instance(
        .BallX(ballxsig),
        .BallY(ballysig),
        .DrawX(drawX),
        .DrawY(drawY),
        .Ball_size(ballsizesig),

        .left_click(left_click),
        .right_click(right_click),
        .reset(reset_ah),
        .vga_clk(clk_25MHz),

        .pred(display_pass),
        .draw_size(draw_size_gpio),
         .show_sprite(show_sprite_on),
        .confidence_val(conf_val_gpio),

        .Red(red),
        .Green(green),
        .Blue(blue)
    );
    
   
    typedef enum logic [2:0] {
        CNN_LOAD,
        CNN_START,
        CNN_RUN,
        CNN_WRITE_PRED,
//        CNN_WRITE_CONF,
        CNN_WRITE_LOGITS,
        CNN_DONE
    } cnn_state_t;

    cnn_state_t cnn_state;
    logic [3:0] logit_idx;

    logic [9:0] input_wr_addr;
    logic       cnn_start;
    logic       cnn_core_done;
    logic [3:0] cnn_pred;
    logic signed [31:0] cnn_confidence;
    logic       cnn_core_rst_n;

    assign cnn_in_ready = (cnn_state == CNN_LOAD) || (cnn_state == CNN_DONE);
    assign cnn_done = (cnn_state == CNN_DONE);
    assign cnn_start = (cnn_state == CNN_START);
    assign cnn_core_rst_n = ~reset_ah && (cnn_state != CNN_LOAD);

    logic [9:0] in_addr;
    logic signed [7:0] in_data;

    logic        c1_we;
    logic [12:0] c1_waddr;
    logic signed [31:0] c1_wdata;
    logic [12:0] c1_raddr;
    logic signed [31:0] c1_rdata;

    logic        p1_we;
    logic [10:0] p1_waddr;
    logic signed [7:0] p1_wdata;
    logic [10:0] p1_raddr;
    logic signed [7:0] p1_rdata;

    logic        c2_we;
    logic [10:0] c2_waddr;
    logic signed [31:0] c2_wdata;
    logic [10:0] c2_raddr;
    logic signed [31:0] c2_rdata;

    logic        p2_we;
    logic [8:0] p2_waddr;
    logic signed [7:0] p2_wdata;
    logic [8:0] p2_raddr;
    logic signed [7:0] p2_rdata;

    logic        lg_we;
    logic [3:0] lg_waddr;
    logic signed [31:0] lg_wdata;
    logic [3:0] lg_raddr;
    logic signed [31:0] lg_rdata;

     //block memory for each layer in cnn
    (* ram_style = "block" *) logic signed [7:0]  input_mem [0:783];
    (* ram_style = "block" *) logic signed [31:0] c1_mem    [0:5407];
    (* ram_style = "block" *) logic signed [7:0]  p1_mem    [0:1351];
    (* ram_style = "block" *) logic signed [31:0] c2_mem    [0:1935];
    (* ram_style = "block" *) logic signed [7:0]  p2_mem    [0:399];
    (* ram_style = "distributed" *) logic signed [31:0] lg_mem [0:9];
    
    //controlls layer to layer pipeline
    always_ff @(posedge Clk) begin
        if (cnn_in_valid_pulse && cnn_in_ready)
            input_mem[input_wr_addr] <= cnn_in_pixel;

        in_data <= input_mem[in_addr];

        if (c1_we)
            c1_mem[c1_waddr] <= c1_wdata;
        c1_rdata <= c1_mem[c1_raddr];

        if (p1_we)
            p1_mem[p1_waddr] <= p1_wdata;
        p1_rdata <= p1_mem[p1_raddr];

        if (c2_we)
            c2_mem[c2_waddr] <= c2_wdata;
        c2_rdata <= c2_mem[c2_raddr];

        if (p2_we)
            p2_mem[p2_waddr] <= p2_wdata;
        p2_rdata <= p2_mem[p2_raddr];

        if (lg_we)
            lg_mem[lg_waddr] <= lg_wdata;
        lg_rdata <= lg_mem[lg_raddr];
    end
    
    //fsm to control cnn
    //CNN_LOAD -> takes in images
    //CNN_START & CNN_RUN -> waits in this state while hardware does convolution and pooling
    //CNN_WRITE_PRED -> outputs the final prediction
    //CNN_WRITE_LOGITS -> outputs each logit for each run
    //CNN_DONE -> idle state once a run was completed
    always_ff @(posedge Clk) begin
        if (reset_ah) begin
            cnn_state       <= CNN_LOAD;
            input_wr_addr   <= 10'd0;
            cnn_result_we   <= 1'b0;
            cnn_result_addr <= 13'd0;
            cnn_result_data <= 32'd0;
            logit_idx       <= 4'd0; 
        end
        else begin
            cnn_result_we <= 1'b0;
            unique case (cnn_state)
                CNN_LOAD: begin
                    logit_idx <= 4'd0; 
                    if (cnn_in_valid_pulse) begin
                        if (input_wr_addr == 10'd783) begin
                            input_wr_addr <= 10'd0;
                            cnn_state <= CNN_START;
                        end
                        else begin
                            input_wr_addr <= input_wr_addr + 1'b1;
                        end
                    end
                end

                CNN_START: begin
                    cnn_state <= CNN_RUN;
                end

                CNN_RUN: begin
                    if (cnn_core_done)
                        cnn_state <= CNN_WRITE_PRED;
                end

                CNN_WRITE_PRED: begin
                    cnn_result_we   <= 1'b1;
                    cnn_result_addr <= 13'd0;
                    cnn_result_data <= {28'd0, cnn_pred};
                    cnn_state <= CNN_WRITE_LOGITS;
                end

                CNN_WRITE_LOGITS: begin
                    cnn_result_we   <= 1'b1;
                    cnn_result_addr <= 13'd2 + logit_idx; 
                    cnn_result_data <= lg_mem[logit_idx]; 
                    
                    if (logit_idx == 4'd9) begin
                        cnn_state <= CNN_DONE;
                    end else begin
                        logit_idx <= logit_idx + 1'b1;
                    end
                end

                CNN_DONE: begin
                    if (cnn_in_valid_pulse) begin
                        input_wr_addr <= 10'd1;
                        cnn_state <= CNN_LOAD;
                    end
                end

                default: begin
                    cnn_state <= CNN_LOAD;
                    input_wr_addr <= 10'd0;
                end
            endcase
        end
    end
    
    //cnn accelerator instatiation
    cnn_top cnn_inst (
        .clk       (Clk),
        .rst_n     (cnn_core_rst_n),
        .start     (cnn_start),
        .done      (cnn_core_done),
        .pred      (cnn_pred),
        .confidence(cnn_confidence),

        .in_addr(in_addr),
        .in_data(in_data),

        .c1_we   (c1_we),
        .c1_waddr(c1_waddr),
        .c1_wdata(c1_wdata),
        .c1_raddr(c1_raddr),
        .c1_rdata(c1_rdata),

        .p1_we   (p1_we),
        .p1_waddr(p1_waddr),
        .p1_wdata(p1_wdata),
        .p1_raddr(p1_raddr),
        .p1_rdata(p1_rdata),

        .c2_we   (c2_we),
        .c2_waddr(c2_waddr),
        .c2_wdata(c2_wdata),
        .c2_raddr(c2_raddr),
        .c2_rdata(c2_rdata),

        .p2_we   (p2_we),
        .p2_waddr(p2_waddr),
        .p2_wdata(p2_wdata),
        .p2_raddr(p2_raddr),
        .p2_rdata(p2_rdata),

        .lg_we   (lg_we),
        .lg_waddr(lg_waddr),
        .lg_wdata(lg_wdata),
        .lg_raddr(lg_raddr),
        .lg_rdata(lg_rdata)
    );
endmodule
