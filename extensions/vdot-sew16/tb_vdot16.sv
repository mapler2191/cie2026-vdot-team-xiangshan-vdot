`timescale 1ns/1ps

module tb_vdot16;
    typedef logic [127:0] vector_t;
    typedef logic signed [63:0] sum_t;

    logic clk = 0, enable1 = 0, enable2 = 0;
    vector_t vs1 = 0, vs2 = 0;
    wire signed [63:0] result;
    vdot16_datapath dut (.*);

    // Reference model: a serial sum of signed 64-bit products, independent
    // of the DUT's add tree, intermediate widths and internal registers.
    function automatic sum_t dot_ref(input vector_t a, input vector_t b);
        sum_t x, y, acc;
        acc = 0;
        for (int i = 0; i < 8; i++) begin
            x = $signed(a[16*i +: 16]);
            y = $signed(b[16*i +: 16]);
            acc = acc + x*y;
        end
        return acc;
    endfunction

    sum_t stage_ref, output_ref;
    bit stage_known = 0, output_known = 0;
    int cycles = 0, comparisons = 0;

    task automatic check_output;
        if (output_known) begin
            if (result !== output_ref)
                $fatal(1, "cycle=%0d enable1=%b enable2=%b expected=%0d got=%0d",
                       cycles, enable1, enable2, output_ref, result);
            comparisons++;
        end
    endtask

    task automatic tick(input bit en1, input bit en2, input vector_t a, input vector_t b);
        enable1 = en1;
        enable2 = en2;
        vs1 = a;
        vs2 = b;
        #4;
        check_output();                 // Input changes must not bypass a register.
        if (en2) begin
            output_ref = stage_ref;     // Second stage sees the previous first stage.
            output_known = stage_known;
        end
        if (en1) begin
            stage_ref = dot_ref(a, b);
            stage_known = 1;
        end
        cycles++;
        clk = 1;
        #1;
        check_output();                 // Sample after nonblocking updates.
        #4;
        clk = 0;
        #1;
    endtask

    int directed_cases = 0;
    task automatic check_case(input string label, input vector_t a, input vector_t b,
                              input sum_t expected);
        tick(1, 0, a, b);
        tick(0, 1, ~a, ~b);
        if (result !== expected)
            $fatal(1, "%s expected=%0d got=%0d", label, expected, result);
        $display("CASE %s expected=%0d actual=%0d PASS", label, expected, result);
        directed_cases++;
    endtask

    localparam logic [31:0] SEED = 32'h5e160008;
    localparam int STREAM_VECTORS = 1024, ENABLE_CYCLES = 512;
    logic [31:0] state = SEED;
    function automatic logic [31:0] next_word();
        state = state ^ (state << 13);
        state = state ^ (state >> 17);
        state = state ^ (state << 5);
        return state;
    endfunction

    // One reproducible word supplies the two different halfwords for a lane.
    task automatic random_inputs(output vector_t a, output vector_t b);
        logic [31:0] word_value;
        for (int i = 0; i < 8; i++) begin
            word_value = next_word();
            a[16*i +: 16] = word_value[15:0];
            b[16*i +: 16] = word_value[31:16];
        end
    endtask

    vector_t a, b;
    logic [31:0] control;
    bit [3:0] seen_enables = 0;
    int lane_cases = 0;
    initial begin
        check_case("zero", '0, {8{16'h8000}}, 0);
        a = 128'h0008_0007_0006_0005_0004_0003_0002_0001;
        check_case("positive", a, a, 204);
        b = 128'hfff8_fff9_fffa_fffb_fffc_fffd_fffe_ffff;
        check_case("negative", a, b, -204);
        check_case("all_max_times_max", {8{16'h7fff}}, {8{16'h7fff}}, 64'sd8589410312);
        check_case("all_min_times_min", {8{16'h8000}}, {8{16'h8000}}, 64'sd8589934592);
        check_case("all_min_times_max", {8{16'h8000}}, {8{16'h7fff}}, -64'sd8589672448);
        check_case("all_max_times_min", {8{16'h7fff}}, {8{16'h8000}}, -64'sd8589672448);
        check_case("mixed_extrema", {4{32'h8000_7fff}}, {8{16'h7fff}}, -131068);
        check_case("cancellation", {4{32'h8001_7fff}}, {8{16'h7fff}}, 0);

        // With one nonzero per operand, only equal lane indices may contribute.
        for (int i = 0; i < 8; i++) begin
            for (int j = 0; j < 8; j++) begin
                a = 0;
                b = 0;
                a[16*i +: 16] = -16'sd7;
                b[16*j +: 16] = 16'sd9;
                tick(1, 0, a, b);
                tick(0, 1, 0, 0);
                if (result !== ((i == j) ? -64'sd63 : 64'sd0))
                    $fatal(1, "lane pairing: vs1[%0d] vs2[%0d] got=%0d", i, j, result);
                lane_cases++;
            end
        end
        $display("LANE_PAIRING combinations=%0d PASS", lane_cases);

        // Distinct successive sums expose an off-by-one register or bypass.
        tick(1, 1, {8{16'd1}}, {8{16'd3}});
        tick(1, 1, {8{16'd2}}, {8{16'd5}});
        if (result !== 64'sd24) $fatal(1, "first back-to-back result");
        tick(0, 0, '0, '0);
        tick(0, 1, '0, '0);
        if (result !== 64'sd80) $fatal(1, "second back-to-back result");
        $display("PIPELINE consecutive_edges=2 held_result=24 next_result=80 PASS");

        repeat (STREAM_VECTORS) begin
            random_inputs(a, b);
            tick(1, 1, a, b);
        end
        tick(0, 1, 0, 0);
        $display("RANDOM_STREAM seed=%08h vectors=%0d PASS", SEED, STREAM_VECTORS);

        repeat (ENABLE_CYCLES) begin
            control = next_word();
            random_inputs(a, b);
            tick(control[0], control[1], a, b);
            seen_enables[{enable1, enable2}] = 1;
        end
        tick(0, 1, 0, 0);
        if (seen_enables != 4'b1111) $fatal(1, "missing enable combination");
        $display("RANDOM_ENABLE cycles=%0d enable_combinations_seen=%04b PASS",
                 ENABLE_CYCLES, seen_enables);
        $display("PASS tb_vdot16 directed=%0d lane_pairs=%0d cycles=%0d output_checks=%0d",
                 directed_cases, lane_cases, cycles, comparisons);
        $finish;
    end
endmodule
