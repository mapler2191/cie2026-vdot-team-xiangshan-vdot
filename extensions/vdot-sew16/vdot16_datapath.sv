`timescale 1ns/1ps

// Standalone SEW=16 experiment. Product and result registers use the same
// enable convention as Vdot8Datapath. The caller controls their validity.
module vdot16_datapath (
    input  wire               clk,
    input  wire               enable1,
    input  wire               enable2,
    input  wire [127:0]       vs1,
    input  wire [127:0]       vs2,
    output logic signed [63:0] result
);
    logic signed [31:0] products [0:7];
    wire  signed [32:0] pair_sums [0:3];
    wire  signed [33:0] half_sums [0:1];
    wire  signed [34:0] total;

    for (genvar lane = 0; lane < 8; lane++) begin : multiply
        wire signed [15:0] a = vs1[16*lane +: 16];
        wire signed [15:0] b = vs2[16*lane +: 16];
        always_ff @(posedge clk)
            if (enable1) products[lane] <= a * b;
    end

    // Each wider signed destination sets the precision of its addition.
    for (genvar pair = 0; pair < 4; pair++) begin : add_pair
        assign pair_sums[pair] = products[2*pair] + products[2*pair+1];
    end
    for (genvar half = 0; half < 2; half++) begin : add_half
        assign half_sums[half] = pair_sums[2*half] + pair_sums[2*half+1];
    end
    assign total = half_sums[0] + half_sums[1];

    always_ff @(posedge clk)
        if (enable2) result <= {{29{total[34]}}, total};
endmodule
