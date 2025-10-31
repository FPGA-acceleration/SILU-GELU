// act_interconnect.v
// 3-bit mode-controlled shared module for SiLU/GELU/bypass
// mode encoding:
//   3'b000: SiLU  path
//   3'b001: GELU  path
//   3'b010: bypass (direct)

`timescale 1ns/1ps

module act_interconnect #(
    parameter integer DATA_W = 128
)(
    input  wire                    aclk,
    input  wire                    aresetn,
    input  wire [2:0]              mode,

    input  wire [DATA_W-1:0]       S_AXIS_tdata,
    input  wire                    S_AXIS_tvalid,
    output wire                    S_AXIS_tready,

    output wire [DATA_W-1:0]       M_AXIS_tdata,
    output wire                    M_AXIS_tvalid,
    input  wire                    M_AXIS_tready,

    output wire [2:0]              mode_out
);

    // localparam integer PARALLEL_NUM = (DATA_W/16);

    wire is_silu   = (mode == 3'b000);
    wire is_gelu   = (mode == 3'b001);
    wire is_bypass = (mode == 3'b010);

    // --------------------------------------------------------------------
    // Input gating to processing graph vs bypass
    // --------------------------------------------------------------------
    wire                  proc_S_tvalid = (is_silu || is_gelu) ? S_AXIS_tvalid : 1'b0;
    wire                  proc_S_tready;
    wire [DATA_W-1:0]     proc_S_tdata  = S_AXIS_tdata;

    // Top-level ready depends on active path
    assign S_AXIS_tready = is_bypass ? M_AXIS_tready : proc_S_tready;

    // --------------------------------------------------------------------
    // Broadcast input to two branches
    //   - M0 -> shift RAM(s) for delayed x
    //   - M1 -> compute chain (optional mul1702 -> Negative -> expv2 -> add_one -> reciprocal)
    // --------------------------------------------------------------------
    wire [DATA_W-1:0] brc_M0_tdata, brc_M1_tdata;
    wire               brc_M0_tvalid, brc_M1_tvalid;
    wire               brc_M0_tready, brc_M1_tready;
    // ready from multiply A side used to backpressure shift_ram(_gelu)
    wire               mul_a_tready;

    axi_broadcast #(
        .DATA_WIDTH(DATA_W)
    ) u_broadcast (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_TDATA  (proc_S_tdata),
        .S_AXIS_TVALID (proc_S_tvalid),
        .S_AXIS_TREADY (proc_S_tready),
        .M0_AXIS_TDATA (brc_M0_tdata),
        .M0_AXIS_TREADY(brc_M0_tready),
        .M0_AXIS_TVALID(brc_M0_tvalid),
        .M1_AXIS_TDATA (brc_M1_tdata),
        .M1_AXIS_TREADY(brc_M1_tready),
        .M1_AXIS_TVALID(brc_M1_tvalid)
    );

    // --------------------------------------------------------------------
    // Branch 0: delayed original x (for multiply alignment)
    // - SiLU uses shift_ram (LATENCY=25)
    // - GELU uses shift_ram_gelu (LATENCY tuned for GELU path)
    // --------------------------------------------------------------------
    wire [DATA_W-1:0] silu_shift_tdata;
    wire               silu_shift_tvalid;
    wire               silu_shift_tready;

    shift_ram u_shift_silu (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_tdata  (brc_M0_tdata),
        .S_AXIS_tvalid (is_silu ? brc_M0_tvalid : 1'b0),
        .S_AXIS_tready (silu_shift_tready),
        .M_AXIS_tdata  (silu_shift_tdata),
        .M_AXIS_tvalid (silu_shift_tvalid),
        .M_AXIS_tready ((is_silu) ? mul_a_tready : 1'b0)
    );

    wire [DATA_W-1:0] gelu_shift_tdata;
    wire               gelu_shift_tvalid;
    wire               gelu_shift_tready;

    shift_ram_gelu u_shift_gelu (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_tdata  (brc_M0_tdata),
        .S_AXIS_tvalid (is_gelu ? brc_M0_tvalid : 1'b0),
        .S_AXIS_tready (gelu_shift_tready),
        .M_AXIS_tdata  (gelu_shift_tdata),
        .M_AXIS_tvalid (gelu_shift_tvalid),
        .M_AXIS_tready ((is_gelu) ? mul_a_tready : 1'b0)
    );

    // Always ready to consume branch 0 broadcast (drop when unused)
    assign brc_M0_tready = 1'b1;

    // Select delayed x used for final multiply
    wire [DATA_W-1:0] delayed_x_tdata  = is_silu ? silu_shift_tdata  :
                                          is_gelu ? gelu_shift_tdata : {DATA_W{1'b0}};
    wire               delayed_x_tvalid = is_silu ? silu_shift_tvalid :
                                          is_gelu ? gelu_shift_tvalid: 1'b0;

    // --------------------------------------------------------------------
    // Branch 1: compute chain
    //   optional mul1702 (for GELU) -> Negative -> expv2 -> add_one -> reciprocal_para
    // --------------------------------------------------------------------
    // Front select: brc_M1 -> mul1702 (GELU) else direct to Negative
    wire [DATA_W-1:0] mul_out_tdata;
    wire               mul_out_tvalid;
    wire               mul_in_tready;
    wire               mul_out_tready;

    mul1702 u_mul1702 (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_TDATA  (brc_M1_tdata),
        .S_AXIS_TVALID (is_gelu ? brc_M1_tvalid : 1'b0),
        .S_AXIS_TREADY (mul_in_tready),
        .M_AXIS_TDATA  (mul_out_tdata),
        .M_AXIS_TVALID (mul_out_tvalid),
        .M_AXIS_TREADY (mul_out_tready)
    );

    wire [DATA_W-1:0] neg_in_tdata  = is_gelu ? mul_out_tdata  : brc_M1_tdata;
    wire               neg_in_tvalid = is_gelu ? mul_out_tvalid : brc_M1_tvalid;
    wire               neg_in_tready;
    assign mul_out_tready = is_gelu ? neg_in_tready : 1'b0;
    assign brc_M1_tready  = is_gelu ? mul_in_tready : neg_in_tready;

    wire [DATA_W-1:0] neg_out_tdata;
    wire               neg_out_tvalid;
    wire               neg_out_tready;

    Negative u_negative (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_TDATA  (neg_in_tdata),
        .S_AXIS_TVALID (neg_in_tvalid),
        .S_AXIS_TREADY (neg_in_tready),
        .M_AXIS_TDATA  (neg_out_tdata),
        .M_AXIS_TVALID (neg_out_tvalid),
        .M_AXIS_TREADY (neg_out_tready)
    );

    wire [DATA_W-1:0] exp_out_tdata;
    wire               exp_out_tvalid;
    wire               exp_out_tready;

    expv2 u_expv2 (
        .aclk          (aclk),
        .arstn         (aresetn),
        .S_AXIS_TDATA  (neg_out_tdata),
        .S_AXIS_TVALID (neg_out_tvalid),
        .S_AXIS_TREADY (neg_out_tready),
        .M_AXIS_TDATA  (exp_out_tdata),
        .M_AXIS_TVALID (exp_out_tvalid),
        .M_AXIS_TREADY (exp_out_tready)
    );

    wire [DATA_W-1:0] add1_out_tdata;
    wire               add1_out_tvalid;
    wire               add1_out_tready;

    add_one u_add_one (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_TDATA  (exp_out_tdata),
        .S_AXIS_TVALID (exp_out_tvalid),
        .S_AXIS_TREADY (exp_out_tready),
        .M_AXIS_TDATA  (add1_out_tdata),
        .M_AXIS_TVALID (add1_out_tvalid),
        .M_AXIS_TREADY (add1_out_tready)
    );

    wire [DATA_W-1:0] recip_out_tdata;
    wire               recip_out_tvalid;
    wire               recip_out_tready;

    reciprocal_para u_recip (
        .aclk          (aclk),
        .aresetn       (aresetn),
        .S_AXIS_TDATA  (add1_out_tdata),
        .S_AXIS_TVALID (add1_out_tvalid),
        .S_AXIS_TREADY (add1_out_tready),
        .M_AXIS_TDATA  (recip_out_tdata),
        .M_AXIS_TVALID (recip_out_tvalid),
        .M_AXIS_TREADY (recip_out_tready)
    );

    // --------------------------------------------------------------------
    // Final multiply: delayed x (*) reciprocal path output
    // --------------------------------------------------------------------
    wire [DATA_W-1:0] mul_res_tdata;
    wire               mul_res_tvalid;
    wire               mul_res_tready = (is_silu || is_gelu) ? M_AXIS_tready : 1'b0;

    multiply_para u_mul_para (
        .aclk              (aclk),
        .aresetn           (aresetn),
        .S_AXIS_A_TDATA    (delayed_x_tdata),
        .S_AXIS_A_TVALID   ((is_silu || is_gelu) ? delayed_x_tvalid : 1'b0),
        .S_AXIS_A_TREADY   (mul_a_tready),
        .S_AXIS_B_TDATA    (recip_out_tdata),
        .S_AXIS_B_TVALID   ((is_silu || is_gelu) ? recip_out_tvalid : 1'b0),
        .S_AXIS_B_TREADY   (recip_out_tready),
        .M_AXIS_TDATA      (mul_res_tdata),
        .M_AXIS_TVALID     (mul_res_tvalid),
        .M_AXIS_TREADY     (mul_res_tready)
    );

    // --------------------------------------------------------------------
    // Output mux: bypass vs computed
    // --------------------------------------------------------------------
    assign M_AXIS_tdata  = is_bypass ? S_AXIS_tdata  : mul_res_tdata;
    assign M_AXIS_tvalid = is_bypass ? S_AXIS_tvalid : mul_res_tvalid;

    // Mode passthrough (not latency-aligned)
    assign mode_out = mode;

endmodule
