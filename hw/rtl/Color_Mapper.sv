//-------------------------------------------------------------------------
//    Color_Mapper.sv (Simplified)
//    Description: Modified to remove Bresenham interpolation.
//    Paints a brush at the current cursor location when left_click is active.
//-------------------------------------------------------------------------

module  color_mapper (
    input  logic [9:0] BallX, BallY, DrawX, DrawY, Ball_size,
    input  logic       left_click,
    input  logic       right_click,
    input  logic       reset,
    input  logic       vga_clk,
    input  logic [3:0] pred,           
    input  logic [9:0] draw_size,      
    input  logic [9:0] confidence_val,
    input logic        show_sprite,
    output logic [3:0] Red, Green, Blue
);

    logic ball_on;
    logic trail_on;

    logic       sprite_active;
    logic [3:0] sprite_r, sprite_g, sprite_b;
    
    
    //instantiate sprite display
    sprite_display u_sprite (
        .clock        (vga_clk),
        .DrawX        (DrawX),
        .DrawY        (DrawY),
        .pred         (pred),
        .draw_size    (draw_size),
        .sprite_active(sprite_active),
        .red          (sprite_r),
        .green        (sprite_g),
        .blue         (sprite_b)
    );

    
 
    logic [6:0]  brush_x, brush_y;
    logic signed [11:0] paint_x, paint_y;
    int read_addr;
    

    assign read_addr = DrawX + (DrawY << 9) + (DrawY << 7);
    
    //assign painting coordinates
    assign paint_x = $signed({2'b0, BallX}) + $signed({5'b0, brush_x}) - $signed({2'b0, Ball_size});
    assign paint_y = $signed({2'b0, BallY}) + $signed({5'b0, brush_y}) - $signed({2'b0, Ball_size});

  
    logic        bram_we;
    logic [18:0] bram_waddr;
    logic        bram_wdata;
    
    //bram instantiation that holds data for each pixel
    //sees which pixels have been drawn on and which haven't
    blk_mem_gen_0 canvas_bram (
        .clka(vga_clk),
        .wea(bram_we),
        .addra(bram_waddr),
        .dina(bram_wdata),
        .clkb(vga_clk),
        .addrb(read_addr[18:0]),
        .doutb(trail_on)
    );
    
    typedef enum logic [1:0] {
        IDLE, 
        BRUSH_LOOP, 
        CLEAR_LOOP
    } state_t;
    
    state_t state;
    logic [18:0] clear_addr;

    //writing to canvas memory and clearing canvas memory
    always_comb begin
        bram_we = 1'b0;
        bram_waddr = 19'd0;
        bram_wdata = 1'b0;

        if (state == BRUSH_LOOP) begin
            if (paint_x >= 0 && paint_x < 640 && paint_y >= 0 && paint_y < 480) begin
                bram_we = 1'b1;
                bram_waddr = paint_x + (paint_y * 640);
                bram_wdata = 1'b1; // Paint black
            end
        end
        else if (state == CLEAR_LOOP) begin
            bram_we = 1'b1;
            bram_waddr = clear_addr;
            bram_wdata = 1'b0; // Erase to white
        end
    end
    
    
    //drawing fsm
    // idle -> user not drawing anything
    // brush_loop -> user is drawing
    //clear_loop -> user cleas canvas of drawing
    always_ff @(posedge vga_clk) begin
        if (reset) begin
            state <= IDLE;
            brush_x <= 7'b0;
            brush_y <= 7'b0;
            clear_addr <= 19'd0;
        end
        else begin
            case (state)
                IDLE: begin
                    if (right_click) begin
                        clear_addr <= 19'd0;
                        state <= CLEAR_LOOP;
                    end 
                    else if (left_click) begin
                        brush_x <= 7'b0;
                        brush_y <= 7'b0;
                        state <= BRUSH_LOOP;
                    end
                end

                BRUSH_LOOP: begin
                    
                    if (brush_x >= (Ball_size << 1)) begin
                        brush_x <= 7'b0;
                        if (brush_y >= (Ball_size << 1)) begin
                            state <= IDLE;
                        end else begin
                            brush_y <= brush_y + 1;
                        end
                    end else begin
                        brush_x <= brush_x + 1;
                    end
                end

                CLEAR_LOOP: begin
                    if (clear_addr >= 19'd307199) begin
                        state <= IDLE;
                    end else begin
                        clear_addr <= clear_addr + 1;
                    end
                end
                
                default: state <= IDLE;
            endcase
        end
    end
    
   
    int DistX, DistY, Size;
    assign DistX = DrawX - BallX;
    assign DistY = DrawY - BallY;
    assign Size  = Ball_size;

    always_comb begin
        if ((DistX*DistX + DistY*DistY) <= (Size * Size))
            ball_on = 1'b1;
        else 
            ball_on = 1'b0;
    end
    
    //confidence bar
    logic conf_bar_active;
    logic conf_bar_bg_active;
    assign conf_bar_bg_active = (DrawX >= 58) && (DrawX < 262) && 
                                (DrawY >= 418) && (DrawY < 442);
    assign conf_bar_active = (DrawX >= 60) && (DrawX < 60 + confidence_val) && 
                             (DrawY >= 420) && (DrawY < 440);
    
    //sets up canvas and sprite output display
    always_comb begin
        if (DrawX == 320) begin 
            Red = 4'h0; Green = 4'h0; Blue = 4'h0;
        end
        
        else if (DrawX < 320) begin 
            if (conf_bar_active) begin          
                Red = 4'h0; Green = 4'hE; Blue = 4'h0; 
            end
            else if (conf_bar_bg_active) begin  
                Red = 4'h4; Green = 4'h4; Blue = 4'h4; 
            end
            else if (sprite_active && show_sprite) begin      
                Red = sprite_r;
                Green = sprite_g; 
                Blue = sprite_b;
            end
            else begin                         
                Red = 4'hf;
                Green = 4'hf; 
                Blue = 4'hf;
            end
        end

        else begin
            if (trail_on) begin 
                Red = 4'h0; Green = 4'h0; Blue = 4'h0;
            end
            else if (ball_on) begin 
                Red = 4'hf; Green = 4'h7; Blue = 4'h0;
            end
            else begin
                Red = 4'hf; Green = 4'hf; Blue = 4'hf;
            end
        end
    end
    
endmodule