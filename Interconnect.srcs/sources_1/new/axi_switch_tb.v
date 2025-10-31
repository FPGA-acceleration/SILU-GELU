`timescale 1ns/1ps

// Simple simulation for axi_switch (broadcast 1->2)
// Drives S_AXIS and observes M0/M1 duplicated data and handshakes.
module axi_switch_tb;

  // Parameters
  localparam integer DATA_WIDTH = 128;

  // AXIS input
  reg  [DATA_WIDTH-1:0] S_AXIS_TDATA;
  reg                   S_AXIS_TVALID;
  wire                  S_AXIS_TREADY;
  reg  [0:0]            S_AXIS_TDEST;

  // AXIS outputs (two replicated streams)
  wire [DATA_WIDTH-1:0] M0_AXIS_TDATA;
  reg                   M0_AXIS_TREADY;
  wire                  M0_AXIS_TVALID;

  wire [DATA_WIDTH-1:0] M1_AXIS_TDATA;
  reg                   M1_AXIS_TREADY;
  wire                  M1_AXIS_TVALID;

  // DUT
  axi_switch #(
    .DATA_WIDTH(DATA_WIDTH)
  ) dut (
    .S_AXIS_TDATA (S_AXIS_TDATA),
    .S_AXIS_TVALID(S_AXIS_TVALID),
    .S_AXIS_TREADY(S_AXIS_TREADY),
    .S_AXIS_TDEST (S_AXIS_TDEST),

    .M0_AXIS_TDATA (M0_AXIS_TDATA),
    .M0_AXIS_TREADY(M0_AXIS_TREADY),
    .M0_AXIS_TVALID(M0_AXIS_TVALID),

    .M1_AXIS_TDATA (M1_AXIS_TDATA),
    .M1_AXIS_TREADY(M1_AXIS_TREADY),
    .M1_AXIS_TVALID(M1_AXIS_TVALID)
  );

  // Simple stimulus without a clock (combinational handshake model)
  initial begin
    S_AXIS_TDATA  = 128'b0;
    S_AXIS_TVALID = 1'b0;
    S_AXIS_TDEST  = 1'b0;
    M0_AXIS_TREADY = 1'b1;
    M1_AXIS_TREADY = 1'b1;

    // Wait a little before starting
    #20;

    $display("%0t ns : Start simple broadcast tests", $time);

    // Send a few beats with both outputs ready
    send_word(128'h1111_0000_2222_0001_3333_0002_4444_0003, 1'b0);
    #20;
    send_word(128'h1111_0010_2222_0011_3333_0012_4444_0013, 1'b1);
    #20;
    send_word(128'hAAAA_5555_BBBB_6666_CCCC_7777_DDDD_8888, 1'b0);

    // Apply backpressure on M1 only; expect S_AXIS_TREADY deasserted until both ready
    $display("%0t ns : Apply backpressure on M1", $time);
    M1_AXIS_TREADY = 1'b0;
    fork
      begin
        // attempt to send while M1 not ready; handshake must wait
        send_word(128'hDEAD_BEEF_CAFE_BABE_FEED_FACE_0123_4567, 1'b1);
      end
      begin
        // release backpressure later
        #100;
        M1_AXIS_TREADY = 1'b1;
      end
    join

    // Backpressure on M0 only
    $display("%0t ns : Apply backpressure on M0", $time);
    M0_AXIS_TREADY = 1'b0;
    fork
      begin
        send_word(128'h0123_4567_89AB_CDEF_FEDC_BA98_7654_3210, 1'b0);
      end
      begin
        #80;
        M0_AXIS_TREADY = 1'b1;
      end
    join

    // Both not ready, then both ready together
    $display("%0t ns : Both not ready -> ready", $time);
    M0_AXIS_TREADY = 1'b0;
    M1_AXIS_TREADY = 1'b0;
    send_word(128'h0, 1'b0);
    #40;
    M0_AXIS_TREADY = 1'b1;
    M1_AXIS_TREADY = 1'b1;

    #50;
    $display("%0t ns : TB done", $time);
    $finish;
  end

  // Task to drive one AXIS beat and check duplication
  task send_word;
    input [DATA_WIDTH-1:0] payload;
    input [0:0] tdest;
    begin
      S_AXIS_TDATA  = payload;
      S_AXIS_TDEST  = tdest;
      S_AXIS_TVALID = 1'b1;

      // Wait until broadcaster accepts (both outputs ready in this simple model)
      wait (S_AXIS_TREADY === 1'b1);
      // Small delta to allow outputs to settle in the same sim tick
      #1;
      if (M0_AXIS_TVALID && M1_AXIS_TVALID && M0_AXIS_TREADY && M1_AXIS_TREADY) begin
        $display("%0t ns : Handshake OK tdest=%0d data=0x%032x", $time, tdest, payload);
        if (M0_AXIS_TDATA !== payload) $display("  M0 DATA MISMATCH: got=0x%032x", M0_AXIS_TDATA);
        if (M1_AXIS_TDATA !== payload) $display("  M1 DATA MISMATCH: got=0x%032x", M1_AXIS_TDATA);
      end else begin
        $display(
          "%0t ns : WARNING handshake unexpected state V/R: M0=%0d/%0d M1=%0d/%0d",
          $time, M0_AXIS_TVALID, M0_AXIS_TREADY, M1_AXIS_TVALID, M1_AXIS_TREADY
        );
      end

      // Deassert TVALID after one transfer
      S_AXIS_TVALID = 1'b0;
      #10;
    end
  endtask

  // Optional VCD dump (for non-xsim tools)
  initial begin
    if ($test$plusargs("vcd")) begin
      $dumpfile("axi_switch_tb.vcd");
      $dumpvars(0, axi_switch_tb);
    end
  end

endmodule


// SIM-ONLY behavioral model of axis_broadcaster_0 matching the ports used by axi_switch.v
`ifndef SYNTHESIS
module axis_broadcaster_0 (
  input  wire [127:0] s_axis_tdata,
  input  wire         s_axis_tvalid,
  output wire         s_axis_tready,
  input  wire  [0:0]  s_axis_tdest,
  output wire [1:0]   m_axis_tvalid,
  input  wire [1:0]   m_axis_tready,
  output wire [255:0] m_axis_tdata
);
  // Simple combinational broadcaster: accept only when all outputs ready
  assign m_axis_tdata  = {s_axis_tdata, s_axis_tdata};
  assign m_axis_tvalid = {2{s_axis_tvalid}};
  assign s_axis_tready = &m_axis_tready; // ready only if both outputs ready
  // tdest is ignored in this simple model but kept for interface match
endmodule
`endif
