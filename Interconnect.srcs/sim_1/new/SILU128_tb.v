`timescale 1ns / 1ps

module SILU128_tb();
    // Configuration
    parameter integer ParallelNum  = 8;                 // 8 lanes of bf16
    parameter integer DATA_WIDTH   = 16*ParallelNum;    // 128-bit
    parameter integer CLK_PERIOD   = 10;                // 100 MHz
    parameter integer NUM_ELEMENTS = 64*768;            // number of scalar BF16 inputs

    // Clock and reset
    reg aclk    = 1'b0;
    reg aresetn = 1'b0;
    always #(CLK_PERIOD/2) aclk = ~aclk;

    // AXIS inputs (vectorized BF16)
    reg  [DATA_WIDTH-1:0] S_AXIS_tdata;
    reg                   S_AXIS_tvalid;
    wire                  S_AXIS_tready;

    // AXIS outputs (vectorized BF16)
    wire [DATA_WIDTH-1:0] M_AXIS_tdata;
    wire                  M_AXIS_tvalid;
    reg                   M_AXIS_tready = 1'b1;

    // mode control: 3'b000 SiLU, 3'b001 GELU
    reg  [2:0]            mode;

    // DUT: act_interconnect
    act_interconnect #(
        .DATA_W(DATA_WIDTH)
    ) dut (
        .aclk(aclk),
        .aresetn(aresetn),
        .mode(mode),
        .S_AXIS_tdata(S_AXIS_tdata),
        .S_AXIS_tvalid(S_AXIS_tvalid),
        .S_AXIS_tready(S_AXIS_tready),
        .M_AXIS_tdata(M_AXIS_tdata),
        .M_AXIS_tvalid(M_AXIS_tvalid),
        .M_AXIS_tready(M_AXIS_tready),
        .mode_out()
    );

    // Storage
    reg [15:0] in_mem  [0:NUM_ELEMENTS-1];   // scalar BF16 inputs
    integer fd_in;
    integer fd_out0;
    integer fd_out1;
    integer fd_current;
    integer nbytes;
    integer i;
    // Load input file and fix endianness if needed
    initial begin
        fd_in  = $fopen("X_test_tensor_bf16.bin", "rb");
        if (fd_in == 0) begin
            $display("ERROR: cannot open input file X_test_tensor_bf16.bin");
            $finish;
        end
        nbytes = $fread(in_mem, fd_in);
        $fclose(fd_in);
        // Swap bytes per prior flow
        for (i = 0; i < NUM_ELEMENTS; i = i + 1) begin
            in_mem[i] = {in_mem[i][7:0], in_mem[i][15:8]};
        end
        $display("%0d bytes loaded from X_test_tensor_bf16.bin", nbytes);
    end

    initial begin
        fd_out0 = $fopen("result_0.txt", "wb");
        if (fd_out0 == 0) begin
            $display("ERROR: cannot open output file result_0.txt");
            $finish;
        end
        fd_out1 = $fopen("result_1.txt", "wb");
        if (fd_out1 == 0) begin
            $display("ERROR: cannot open output file result_1.txt");
            $finish;
        end
        $display("result files opened (mode0->result_0.txt, mode1->result_1.txt)");
    end

    // Helper: pack 8 bf16 into 128-bit bus (lane 0 at bits [15:0])
    function [DATA_WIDTH-1:0] pack8;
        input [15:0] v0, v1, v2, v3, v4, v5, v6, v7;
        reg   [DATA_WIDTH-1:0] bus;
    begin
        bus = {DATA_WIDTH{1'b0}};
        bus[ 15:  0] = v0;
        bus[ 31: 16] = v1;
        bus[ 47: 32] = v2;
        bus[ 63: 48] = v3;
        bus[ 79: 64] = v4;
        bus[ 95: 80] = v5;
        bus[111: 96] = v6;
        bus[127:112] = v7;
        pack8 = bus;
    end
    endfunction

    // Drive inputs lane-packed; capture outputs and write bytes low->high per lane
    integer idx;
    integer beats;
    integer sent_elems;
    reg [15:0] v[0:ParallelNum-1];
    integer l;
    integer src_i;
    initial begin
        // init
        S_AXIS_tvalid     = 1'b0;
        S_AXIS_tdata      = {DATA_WIDTH{1'b0}};
        aresetn           = 1'b0;

        // reset
        repeat(10) @(posedge aclk);
        aresetn = 1'b1;
        repeat(5) @(posedge aclk);
        // Run mode 0 (SiLU)
        mode = 3'b000;
        fd_current = fd_out0;
        run_one_mode();

        // Reset between modes to flush pipelines
        repeat(10) @(posedge aclk);
        aresetn = 1'b0;
        repeat(10) @(posedge aclk);
        aresetn = 1'b1;
        repeat(10) @(posedge aclk);

        // Run mode 1 (GELU)
        mode = 3'b001;
        fd_current = fd_out1;
        run_one_mode();

        $display("Both modes completed");
        if (fd_out0) $fclose(fd_out0);
        if (fd_out1) $fclose(fd_out1);
        $finish;
    end
    integer l2;
    integer out_count;
    integer oc_incr;
    task run_one_mode;
        integer lcl_idx;
        integer lcl_beats;
        integer lcl_l;
        integer lcl_src_i;
    begin
        out_count   = 0;
        beats       = (NUM_ELEMENTS + ParallelNum - 1) / ParallelNum;
        sent_elems  = 0;
        for (lcl_idx = 0; lcl_idx < beats; lcl_idx = lcl_idx + 1) begin
            // gather
            for (lcl_l = 0; lcl_l < ParallelNum; lcl_l = lcl_l + 1) begin
                lcl_src_i = lcl_idx*ParallelNum + lcl_l;
                v[lcl_l]  = (lcl_src_i < NUM_ELEMENTS) ? in_mem[lcl_src_i] : 16'h0000;
            end
            S_AXIS_tdata  = pack8(v[0],v[1],v[2],v[3],v[4],v[5],v[6],v[7]);
            S_AXIS_tvalid = 1'b1;
            // wait for ready handshake
            while (!S_AXIS_tready) @(posedge aclk);
            @(posedge aclk);
            S_AXIS_tvalid = 1'b0;
        end
        // wait until outputs drained
        wait (out_count >= NUM_ELEMENTS);
        repeat(50) @(posedge aclk);
    end
    endtask

    // Output capture: write each lane as 2 bytes (low, high)
    reg [15:0] y;
    always @(posedge aclk or negedge aresetn) begin
        if (!aresetn) begin
            out_count <= 0;
        end else begin
            if (M_AXIS_tvalid && M_AXIS_tready) begin
                oc_incr = 0;
                for (l2 = 0; l2 < ParallelNum; l2 = l2 + 1) begin
                    y = M_AXIS_tdata[16*l2 +: 16];
                    $fwrite(fd_current, "%c", y[7:0]);
                    $fwrite(fd_current, "%c", y[15:8]);
                    oc_incr = oc_incr + 1;
                end
                out_count <= out_count + oc_incr;
            end
        end
    end

    // Close when done
    // (File is closed on normal finish or timeout below)

    // Always ready (can add backpressure if needed)
    initial begin
        M_AXIS_tready = 1'b1;
    end

    // Timeout guard
    initial begin
        #10000000; // 10 ms
        $display("Simulation timeout!");
        if (fd_out0) $fclose(fd_out0);
        if (fd_out1) $fclose(fd_out1);
        $finish;
    end

endmodule
