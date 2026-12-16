module mac_unit #(
    parameter int A_W   = 8,                  
    parameter int B_W   = 8,                  
    parameter int ACC_W = 32                  
) (
    input  logic                    clk,
    input  logic                    rst_n,    
    input  logic                    clr,      
    input  logic                    en,       
    input  logic signed [A_W-1:0]   a,
    input  logic signed [B_W-1:0]   b,
    output logic signed [ACC_W-1:0] acc
);

    //product is A_W + B_W bits wide
    logic signed [A_W+B_W-1:0] prod;
    assign prod = a * b;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)      acc <= '0;
        else if (clr)    acc <= '0;
        else if (en)     acc <= acc + ACC_W'(prod);  // sign extension
    end

endmodule
