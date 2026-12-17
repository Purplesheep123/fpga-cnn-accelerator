//-------------------------------------------------------------------------
//    Ball.sv                                                            --
//    Viral Mehta                                                        --
//    Spring 2005                                                        --
//                                                                       --
//    Modified by Stephen Kempf     03-01-2006                           --
//                                  03-12-2007                           --
//    Translated by Joe Meng        07-07-2013                           --
//    Modified by Zuofu Cheng       08-19-2023                           --
//    Modified by Satvik Yellanki   12-17-2023                           --
//    Fall 2024 Distribution                                             --
//                                                                       --
//    For use with ECE 385 USB + HDMI Lab                                --
//    UIUC ECE Department                                                --
//-------------------------------------------------------------------------

module  ball 
( 
    input  logic        Reset, 
    input  logic        frame_clk,
    
    input  logic [9:0]  CursorX,
    input  logic [31:0] CursorY_ext,
    output  logic        left_click, right_click,

    output logic [9:0]  BallX, 
    output logic [9:0]  BallY, 
    output logic [9:0]  BallS
    
    
);
    //x and y boundaries
    //default ball starting postion
    parameter [9:0] Ball_X_Center=480;  
    parameter [9:0] Ball_Y_Center=240;  
    parameter [9:0] Ball_X_Min=319;       
    parameter [9:0] Ball_X_Max=639;     
    parameter [9:0] Ball_Y_Min=0;       
    parameter [9:0] Ball_Y_Max=479;     
    
    //default ball size
    assign BallS = 4;  
    
    assign left_click = CursorY_ext[31];
    assign right_click = CursorY_ext[30];
    logic [9:0] CursorY;
    assign CursorY = CursorY_ext[9:0];
   
   //update position of ball according to output of mouse
    always_ff @(posedge frame_clk)
    begin: Move_Ball
        if (Reset)
        begin 
            BallY <= Ball_Y_Center;
            BallX <= Ball_X_Center;
        end
        else 
        begin 
            
            // clamping to make sure ball doesn't go off the screen (clamped for x and y axis)
            if (CursorX < Ball_X_Min)
                BallX <= Ball_X_Min;
            else if (CursorX > Ball_X_Max)
                BallX <= Ball_X_Max;
            else
                BallX <= CursorX;
                
            if (CursorY < Ball_Y_Min)
                BallY <= Ball_Y_Min;
            else if (CursorY > Ball_Y_Max)
                BallY <= Ball_Y_Max;
            else
                BallY <= CursorY;
        end  
    end
      
endmodule