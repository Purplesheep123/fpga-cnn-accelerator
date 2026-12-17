
module sprite_display (
    input  logic        clock,
    input  logic [9:0]  DrawX,
    input  logic [9:0]  DrawY,
    input  logic [3:0]  pred,          
    input  logic [9:0]  draw_size,     

    output logic        sprite_active, 
    output logic [3:0]  red,
    output logic [3:0]  green,
    output logic [3:0]  blue
);


    logic [1:0] scale_sel;     
    logic [9:0] scaled_w;
    logic [9:0] origin_x, origin_y;
    
    //choose sprite size
    always_comb begin
        if      (draw_size <  10'd96 ) scale_sel = 2'd0;
        else if (draw_size <  10'd192) scale_sel = 2'd1;
        else                           scale_sel = 2'd2;
    end

    always_comb begin
        unique case (scale_sel)
            2'd0:    scaled_w = 10'd64;
            2'd1:    scaled_w = 10'd128;
            default: scaled_w = 10'd256;
        endcase
    end

    // center horizontally on the left side, center vertically
    assign origin_x = (10'd320 - scaled_w) >> 1;
    assign origin_y = (10'd480 - scaled_w) >> 1;

    logic [9:0] dx, dy;
    logic       in_box;
    logic [6:0] rom_x, rom_y;     
    logic [13:0] rom_addr;

    assign dx     = DrawX - origin_x;
    assign dy     = DrawY - origin_y;
    assign in_box = (DrawX >= origin_x) && (DrawX < origin_x + scaled_w) &&
                    (DrawY >= origin_y) && (DrawY < origin_y + scaled_w);


   //control display size
    always_comb begin
        unique case (scale_sel)
            2'd0:    begin rom_x = {dx[5:0], 1'b0}; rom_y = {dy[5:0], 1'b0}; end
            2'd1:    begin rom_x = dx[6:0];        rom_y = dy[6:0];        end
            default: begin rom_x = dx[7:1];        rom_y = dy[7:1];        end
        endcase
    end

    assign rom_addr = {rom_y, rom_x};   // rom_y * 128 + rom_x


    logic [3:0] q0, q1, q2, q3, q4, q5, q6, q7, q8, q9, q10;
    
    //bram instantation for each digit sprite
    blk_mem_gen_1 u_rom0 (.clka(clock), .addra(rom_addr), .douta(q0), .ena(1'b1));
    blk_mem_gen_2 u_rom1 (.clka(clock), .addra(rom_addr), .douta(q1), .ena(1'b1));
    blk_mem_gen_3 u_rom2 (.clka(clock), .addra(rom_addr), .douta(q2), .ena(1'b1));
    blk_mem_gen_4 u_rom3 (.clka(clock), .addra(rom_addr), .douta(q3), .ena(1'b1));
    blk_mem_gen_5 u_rom4 (.clka(clock), .addra(rom_addr), .douta(q4), .ena(1'b1));
    blk_mem_gen_6 u_rom5 (.clka(clock), .addra(rom_addr), .douta(q5), .ena(1'b1));
    blk_mem_gen_7 u_rom6 (.clka(clock), .addra(rom_addr), .douta(q6), .ena(1'b1));
    blk_mem_gen_8 u_rom7 (.clka(clock), .addra(rom_addr), .douta(q7), .ena(1'b1));
    blk_mem_gen_9 u_rom8 (.clka(clock), .addra(rom_addr), .douta(q8), .ena(1'b1));
    blk_mem_gen_10 u_rom9 (.clka(clock), .addra(rom_addr), .douta(q9), .ena(1'b1));
    blk_mem_gen_11 u_rom10 (.clka(clock), .addra(rom_addr), .douta(q10), .ena(1'b1));

 
    logic [3:0] pred_q;
    logic       in_box_q;
    always_ff @(posedge clock) begin
        pred_q   <= pred;
        in_box_q <= in_box;
    end

    logic [3:0]r[0:10];
     logic [3:0]g[0:10];
      logic [3:0]b[0:10];
      
      digit0_palette dp0 (
      .index(q0),
      .red (r[0]),
      .green(g[0]),
      .blue (b[0])
      );
      
        digit1_palette dp1 (
      .index(q1),
      .red (r[1]),
      .green(g[1]),
      .blue (b[1])
      );
      
       digit2_palette dp2 (
      .index(q2),
      .red (r[2]),
      .green(g[2]),
      .blue (b[2])
      );
       
             digit3_palette dp3 (
      .index(q3),
      .red (r[3]),
      .green(g[3]),
      .blue (b[3])
      );
      
        digit4_palette dp4 (
      .index(q4),
      .red (r[4]),
      .green(g[4]),
      .blue (b[4])
      );
      
       digit5_palette dp5 (
      .index(q5),
      .red (r[5]),
      .green(g[5]),
      .blue (b[5])
      );
      
            digit6_palette dp6 (
      .index(q6),
      .red (r[6]),
      .green(g[6]),
      .blue (b[6])
      );
      
       digit7_palette dp7 (
      .index(q7),
      .red (r[7]),
      .green(g[7]),
      .blue (b[7])
      );
       
             digit8_palette dp8 (
      .index(q8),
      .red (r[8]),
      .green(g[8]),
      .blue (b[8])
      );
      
        digit9_palette dp9 (
      .index(q9),
      .red (r[9]),
      .green(g[9]),
      .blue (b[9])
      );
     question_mark_palette dp10 (
     .index(q10),
     .red(r[10]),
     .green(g[10]),
     .blue (b[10]));

 
    assign red           = r[pred_q];
    assign green         = g[pred_q];
    assign blue          = b[pred_q];
    assign sprite_active = in_box_q;

endmodule
