`timescale 1ns / 1ps

module tb_broadcast_simple;

    // 时钟和复位信号
    reg aclk;
    reg aresetn;
    
    // 输入AXI Stream信号
    reg [127:0] s_axis_tdata;
    reg s_axis_tvalid;
    wire s_axis_tready;
    reg [0:0] s_axis_tdest;
    
    // 输出AXI Stream信号 - Master 0
    wire [127:0] m0_axis_tdata;
    reg m0_axis_tready;
    wire m0_axis_tvalid;
    wire [0:0] m0_axis_tdest;
    
    // 输出AXI Stream信号 - Master 1  
    wire [127:0] m1_axis_tdata;
    reg m1_axis_tready;
    wire m1_axis_tvalid;
    wire [0:0] m1_axis_tdest;
    
    
    // 实例化被测试模块
    silu_gelu_wrapper #(
        .DATA_WIDTH(128)
    ) dut (
        .aclk_0(aclk),
        .aresetn_0(aresetn),
        .S_AXIS_0_tdata(s_axis_tdata),
        .S_AXIS_0_tvalid(s_axis_tvalid),
        .S_AXIS_0_tready(s_axis_tready),
        .S_AXIS_0_tdest(s_axis_tdest),
        .M_AXIS_0_tdata(m0_axis_tdata),
        .M_AXIS_0_tready(m0_axis_tready),
        .M_AXIS_0_tvalid(m0_axis_tvalid),
        .M_AXIS_0_tdest(m0_axis_tdest),
        .M_AXIS_1_tdata(m1_axis_tdata),
        .M_AXIS_1_tready(m1_axis_tready),
        .M_AXIS_1_tvalid(m1_axis_tvalid),
        .M_AXIS_1_tdest(m1_axis_tdest)
    );
    
    // 时钟生成 - 100MHz (10ns周期)
    initial begin
        aclk = 0;
        forever #5 aclk = ~aclk;
    end
    
    // 计数器用于跟踪接收到的数据
    integer m0_count, m1_count;
    
    // 监控Master 0输出
    always @(posedge aclk) begin
        if (aresetn && m0_axis_tvalid && m0_axis_tready) begin
            m0_count <= m0_count + 1;
            $display("时间 %0t ns: Master0 接收数据[%0d] = 0x%032x", 
                     $time, m0_count, m0_axis_tdata);
        end
    end
    
    // 监控Master 1输出  
    always @(posedge aclk) begin
        if (aresetn && m1_axis_tvalid && m1_axis_tready) begin
            m1_count <= m1_count + 1;
            $display("时间 %0t ns: Master1 接收数据[%0d] = 0x%032x", 
                     $time, m1_count, m1_axis_tdata);
        end
    end
    
    // 发送单个数据包的任务
    task send_data_packet;
        input [127:0] data;
        input [0:0] dest;
        begin
            $display("时间 %0t ns: 发送数据 0x%032x, TDEST=%0d", $time, data, dest);
            @(posedge aclk);
            s_axis_tdata <= data;
            s_axis_tdest <= dest;
            s_axis_tvalid <= 1'b1;
            
            // 等待ready信号
            while (!s_axis_tready) begin
                @(posedge aclk);
            end
            
            @(posedge aclk);
            s_axis_tvalid <= 1'b0;
            s_axis_tdata <= 128'h0;
        end
    endtask
    
    // 测试不同的背压场景
    task test_backpressure;
        input m0_ready;
        input m1_ready;
        input [127:0] test_data;
        begin
            $display("时间 %0t ns: 测试背压 - M0_ready=%0d, M1_ready=%0d", 
                     $time, m0_ready, m1_ready);
            m0_axis_tready <= m0_ready;
            m1_axis_tready <= m1_ready;
            send_data_packet(test_data, 1'b0);
            
            // 等待数据传输完成
            repeat(10) @(posedge aclk);
        end
    endtask
    
    // 主测试序列
    initial begin
        // 初始化信号
        aresetn = 1'b0;
        s_axis_tdata = 128'h0;
        s_axis_tvalid = 1'b0;
        s_axis_tdest = 3'b000;
        m0_axis_tready = 1'b1;
        m1_axis_tready = 1'b1;
        m0_count = 0;
        m1_count = 0;
        
        $display("========== 开始AXI广播器测试 ==========");
        
        // 复位序列
        repeat(10) @(posedge aclk);
        aresetn = 1'b1;
        $display("时间 %0t ns: 复位完成", $time);
        
        repeat(5) @(posedge aclk);
        
        // 测试1: 基本广播功能
        $display("\n===== 测试1: 基本广播功能 =====");
        send_data_packet(128'hDEADBEEF_CAFEBABE_12345678_87654321, 1'b0);
        send_data_packet(128'h11111111_22222222_33333333_44444444, 1'b0);
        send_data_packet(128'hAAAABBBB_CCCCDDDD_EEEEFFFF_12345678, 1'b1);
        
        repeat(20) @(posedge aclk);
        
        // 测试2: 不同的TDEST值
        $display("\n===== 测试2: 不同TDEST值 =====");
        send_data_packet(128'h5555AAAA_5555AAAA_5555AAAA_5555AAAA, 1'b0);
        send_data_packet(128'h6666BBBB_6666BBBB_6666BBBB_6666BBBB, 1'b1);
        
        repeat(20) @(posedge aclk);
        
        // 测试3: 背压测试 - 只有M0 ready
        $display("\n===== 测试3: 背压测试 - 只有M0 ready =====");
        test_backpressure(1'b1, 1'b0, 128'h1111_2222_3333_4444_5555_6666_7777_8888);
        
        // 重新使能两个输出
        m0_axis_tready <= 1'b1;
        m1_axis_tready <= 1'b1;
        repeat(20) @(posedge aclk);
        
        // 测试4: 背压测试 - 只有M1 ready  
        $display("\n===== 测试4: 背压测试 - 只有M1 ready =====");
        test_backpressure(1'b0, 1'b1, 128'h8888_7777_6666_5555_4444_3333_2222_1111);
        
        // 重新使能两个输出
        m0_axis_tready <= 1'b1;
        m1_axis_tready <= 1'b1;
        repeat(20) @(posedge aclk);
        
        // 测试5: 背压测试 - 两个都不ready
        $display("\n===== 测试5: 背压测试 - 两个输出都不ready =====");
        test_backpressure(1'b0, 1'b0, 128'hFEDC_BA98_7654_3210_0123_4567_89AB_CDEF);
        
        // 重新使能两个输出
        m0_axis_tready <= 1'b1;
        m1_axis_tready <= 1'b1;
        repeat(20) @(posedge aclk);
        
        // 测试6: 连续数据包
        $display("\n===== 测试6: 连续数据传输 =====");
        send_data_packet(128'h3f803f80_3f803f80_3f803f80_3f803f80, 1'b0);
        @(posedge aclk);
        send_data_packet(128'h44404440_44404440_44404440_44404440, 1'b1);
        @(posedge aclk);
        repeat(30) @(posedge aclk);
        
        $display("\n========== 测试完成 ==========");
        $display("Master0 总共接收: %0d 个数据包", m0_count);
        $display("Master1 总共接收: %0d 个数据包", m1_count);
        
        $finish;
    end
    
    // 可选的VCD波形文件生成
    initial begin
        if ($test$plusargs("vcd")) begin
            $dumpfile("tb_broadcast_simple.vcd");
            $dumpvars(0, tb_broadcast_simple);
        end
    end
    
    // 超时保护
    initial begin
        #10000; // 10us timeout
        $display("错误: 测试超时!");
        $finish;
    end

endmodule