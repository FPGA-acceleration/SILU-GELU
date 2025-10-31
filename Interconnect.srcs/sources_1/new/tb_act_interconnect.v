`timescale 1ns/1ps

module tb_act_interconnect;
    localparam integer DATA_W = 128;
    localparam integer PARALLEL_NUM = DATA_W/16;

    reg                 aclk;
    reg                 aresetn;
    reg  [2:0]          mode;

    reg  [DATA_W-1:0]   S_AXIS_tdata;
    reg                 S_AXIS_tvalid;
    wire                S_AXIS_tready;

    wire [DATA_W-1:0]   M_AXIS_tdata;
    wire                M_AXIS_tvalid;
    reg                 M_AXIS_tready;

    // DUT
    act_interconnect dut (
        .aclk(aclk),
        .aresetn(aresetn),
        .mode(mode),
        .S_AXIS_tdata(S_AXIS_tdata),
        .S_AXIS_tvalid(S_AXIS_tvalid),
        .S_AXIS_tready(S_AXIS_tready),
        .M_AXIS_tdata(M_AXIS_tdata),
        .M_AXIS_tvalid(M_AXIS_tvalid),
        .M_AXIS_tready(M_AXIS_tready)
    );

    // 100 MHz clock
    initial aclk = 1'b0;
    always #5 aclk = ~aclk; // 10ns period

    integer i;
    reg [15:0] vec [0:7];

    // Pack 8x16bf into 128-bit vector
    task pack_vec(input [15:0] v0, v1, v2, v3, v4, v5, v6, v7);
    begin
        S_AXIS_tdata = {v7, v6, v5, v4, v3, v2, v1, v0};
    end
    endtask

    initial begin
        aresetn        = 1'b0;
        mode           = 3'b000;
        S_AXIS_tdata   = {DATA_W{1'b0}};
        S_AXIS_tvalid  = 1'b0;
        M_AXIS_tready  = 1'b1;

        // reset low for 5 cycles
        repeat (5) @(posedge aclk);
        aresetn = 1'b1;

        // Prepare 8 samples of simple patterns
        // Example bf16 patterns (not meaningful numerically without FP IP models)
        vec[0] = 16'h3f85; // 1.0
        vec[1] = 16'h4000; // 2.0
        vec[2] = 16'h4040; // 3.0
        vec[3] = 16'h4080; // 4.0
        vec[4] = 16'h40a0; // 5.0
        vec[5] = 16'h40c0; // 6.0
        vec[6] = 16'h4027; 
        vec[7] = 16'h3f85; 

        // Feed 8 frames per mode
        mode = 3'b000; // SiLU
        send_frames(1);
        repeat (24) @(posedge aclk);

        mode = 3'b001; // GELU
        send_frames(1); 
        repeat (50) @(posedge aclk);

        // mode = 3'b010; // bypass
        // send_frames(1);
        // @ (posedge aclk);

        repeat (20) @(posedge aclk);
        $finish;
    end

    task send_frames(input integer n);
        integer k;
    begin
        for (k = 0; k < n; k = k + 1) begin
            @(posedge aclk);
            S_AXIS_tvalid <= 1'b1;
            // vary inputs slightly per frame
            pack_vec(vec[0]+k, vec[1]+k, vec[2]+k, vec[3]+k, vec[4]+k, vec[5]+k, vec[6]+k, vec[7]+k);
            // wait for ready
            while (!S_AXIS_tready) @(posedge aclk);
        end
        @(posedge aclk);
        S_AXIS_tvalid <= 1'b0;
    end
    endtask

endmodule

