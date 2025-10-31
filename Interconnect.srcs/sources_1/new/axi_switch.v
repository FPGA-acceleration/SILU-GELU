`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 2025/10/30 11:29:31
// Design Name: 
// Module Name: axi_switch
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////


module axi_switch #(
    parameter DATA_WIDTH = 128
) (
    input wire aclk,
    input wire aresetn,

    input wire [DATA_WIDTH-1:0] S_AXIS_TDATA,
    input wire S_AXIS_TVALID,
    output wire S_AXIS_TREADY,
    input wire [0:0] S_AXIS_TDEST, // use TDEST to select  0 for SILU /1 for GELU

    output wire [DATA_WIDTH-1:0] M0_AXIS_TDATA,
    input wire M0_AXIS_TREADY,
    output wire M0_AXIS_TVALID,
    output wire [0:0] M0_AXIS_TDEST,

    output wire [DATA_WIDTH-1:0] M1_AXIS_TDATA,
    input wire M1_AXIS_TREADY,
    output wire M1_AXIS_TVALID,
    output wire [0:0] M1_AXIS_TDEST
);
// 广播器输出信号
wire [DATA_WIDTH-1:0] tdata_for_shift;
wire tvalid_for_shift;
wire tready_for_shift;
wire [0:0] tdest_for_shift;


wire [DATA_WIDTH-1:0] tdata_for_onetotwo;
wire tvalid_for_onetotwo;
wire tready_for_onetotwo;
wire [0:0] tdest_for_onetotwo;


axis_broadcaster_0 u_axis_broadcaster (
    .aclk           (aclk),          // input wire aclk
    .aresetn        (aresetn),          // input wire aresetn
    
    .s_axis_tdata   (S_AXIS_TDATA),
    .s_axis_tvalid  (S_AXIS_TVALID),
    .s_axis_tready  (S_AXIS_TREADY),
    .s_axis_tdest   (S_AXIS_TDEST),

    .m_axis_tdata   ({tdata_for_shift, tdata_for_onetotwo}),     // [255:0] - 两个128位数据
    .m_axis_tvalid  ({tvalid_for_shift, tvalid_for_onetotwo}),   // [1:0] - 两个valid信号
    .m_axis_tready  ({tready_for_shift, tready_for_onetotwo}),   // [1:0] - 两个ready信号
    .m_axis_tdest   ({tdest_for_shift, tdest_for_onetotwo})      // [1:0] - 两个tdest信号
);

// switch模块的输出信号
wire [DATA_WIDTH-1:0] tdata_for_twotoone;     // TDEST=0 SiLU路径，直接输出
wire tvalid_for_twotoone;
wire tready_for_twotoone;
wire [0:0] tdest_for_twotoone;

wire [DATA_WIDTH-1:0] tdata_for_mul1702;       // TDEST=1 GELU路径，需要经过mul1702
wire tvalid_for_mul1702;
wire tready_for_mul1702;
wire [0:0] tdest_for_mul1702;

// mul1702模块的输出信号  
wire [DATA_WIDTH-1:0] tdata_after_mul;
wire tvalid_after_mul;
wire tready_after_mul;

// mul1702 : switch based on TDEST
axis_switch_onetotwo u_axis_switch_onetotwo (
    .aclk           (aclk),          // input wire aclk
    .aresetn        (aresetn),          // input wire aresetn

    .s_axis_tvalid  (tvalid_for_onetotwo),  // input wire [0 : 0] s_axis_tvalid
    .s_axis_tready  (tready_for_onetotwo),  // output wire [0 : 0] s_axis_tready
    .s_axis_tdata   (tdata_for_onetotwo),    // input wire [127 : 0] s_axis_tdata
    .s_axis_tdest   (tdest_for_onetotwo),    // input wire [0 : 0] s_axis_tdest

    .m_axis_tvalid  ({tvalid_for_mul1702, tvalid_for_twotoone}),  // output wire [1 : 0] m_axis_tvalid
    .m_axis_tready  ({tready_for_mul1702, tready_for_twotoone}),  // input wire [1 : 0] m_axis_tready
    .m_axis_tdata   ({tdata_for_mul1702, tdata_for_twotoone}),    // output wire [255 : 0] m_axis_tdata
    .m_axis_tdest   ({tdest_for_mul1702, tdest_for_twotoone}),    // output wire [1 : 0] m_axis_tdest

    .s_decode_err   ()    // output wire [0 : 0] s_decode_err
);

// mul1702模块 - 只对TDEST=0的数据进行处理
mul1702 u_mul1702 (
    .aclk           (aclk),          // input wire aclk
    .aresetn        (aresetn),          // input wire aresetn

    .S_AXIS_TDATA   (tdata_for_mul1702),   // 从switch输出的数据
    .S_AXIS_TVALID  (tvalid_for_mul1702),
    .S_AXIS_TREADY  (tready_for_mul1702),

    .M_AXIS_TDATA   (tdata_after_mul), 
    .M_AXIS_TVALID  (tvalid_after_mul),
    .M_AXIS_TREADY  (tready_after_mul)
);

// 输出连接
// M0: TDEST=0的数据经过mul1702处理后输出 (SiLU)
assign M0_AXIS_TDATA = tdata_after_mul;
assign M0_AXIS_TVALID = tvalid_after_mul;
assign tready_after_mul = M0_AXIS_TREADY;
assign M0_AXIS_TDEST = tdest_for_mul1702;  // SiLU输出

// M1: TDEST=1的数据直接输出 (GELU)  
assign M1_AXIS_TDATA = tdata_for_twotoone;
assign M1_AXIS_TVALID = tvalid_for_twotoone;
assign tready_for_twotoone = M1_AXIS_TREADY;
assign M1_AXIS_TDEST = tdest_for_twotoone;  // GELU输出

// 广播器的ready信号连接
assign tready_for_shift = 1'b1;  // shift路径暂时不用，设为always ready
// tready_for_onetotwo 由switch模块内部控制，不需要额外assign

endmodule
