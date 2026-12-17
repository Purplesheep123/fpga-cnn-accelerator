module relu (
    input  logic signed [31:0] data_in,
    output logic signed [31:0] data_out
);
//perform ReLU
//d_out = max(0, d_in)
    always_comb begin
        if (data_in < 0)
            data_out = 32'sd0;
        else
            data_out = data_in;
    end

endmodule
