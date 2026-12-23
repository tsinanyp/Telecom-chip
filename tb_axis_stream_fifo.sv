`timescale 1ns/1ps

module tb_axis_stream_fifo;
    localparam integer DATA_WIDTH = 64;
    localparam integer KEEP_WIDTH = DATA_WIDTH / 8;
    localparam integer USER_WIDTH = 2;
    localparam integer DEPTH = 2;

    logic clk = 1'b0;
    logic reset_n = 1'b0;
    logic s_axis_tvalid = 1'b0;
    logic s_axis_tready;
    logic [DATA_WIDTH-1:0] s_axis_tdata = '0;
    logic [KEEP_WIDTH-1:0] s_axis_tkeep = '0;
    logic s_axis_tlast = 1'b0;
    logic [USER_WIDTH-1:0] s_axis_tuser = '0;
    logic m_axis_tvalid;
    logic m_axis_tready = 1'b0;
    logic [DATA_WIDTH-1:0] m_axis_tdata;
    logic [KEEP_WIDTH-1:0] m_axis_tkeep;
    logic m_axis_tlast;
    logic [USER_WIDTH-1:0] m_axis_tuser;
    logic full;
    logic empty;

    always #5 clk = ~clk;

    axis_stream_fifo #(
        .DATA_WIDTH(DATA_WIDTH),
        .KEEP_WIDTH(KEEP_WIDTH),
        .USER_WIDTH(USER_WIDTH),
        .DEPTH(DEPTH)
    ) dut (.*);

    task automatic send_beat(
        input logic [DATA_WIDTH-1:0] data,
        input logic [KEEP_WIDTH-1:0] keep,
        input logic last,
        input logic [USER_WIDTH-1:0] user
    );
        begin
            @(negedge clk);
            s_axis_tdata = data;
            s_axis_tkeep = keep;
            s_axis_tlast = last;
            s_axis_tuser = user;
            s_axis_tvalid = 1'b1;
            #1;
            if (!s_axis_tready)
                $fatal(1, "FIFO rejected a beat while input-ready");
            @(posedge clk);
            @(negedge clk);
            s_axis_tvalid = 1'b0;
        end
    endtask

    task automatic expect_beat(
        input logic [DATA_WIDTH-1:0] data,
        input logic [KEEP_WIDTH-1:0] keep,
        input logic last,
        input logic [USER_WIDTH-1:0] user
    );
        begin
            if (!m_axis_tvalid
                || m_axis_tdata !== data
                || m_axis_tkeep !== keep
                || m_axis_tlast !== last
                || m_axis_tuser !== user)
                $fatal(1, "AXI4-Stream beat mismatch");
        end
    endtask

    initial begin
        repeat (2) @(negedge clk);
        reset_n = 1'b1;
        @(negedge clk);

        if (!empty || m_axis_tvalid)
            $fatal(1, "FIFO reset state incorrect");

        send_beat(64'h0123_4567_89AB_CDEF, 8'hFF, 1'b0, 2'b01);
        send_beat(64'hFEDC_BA98_7654_3210, 8'h3F, 1'b1, 2'b10);

        if (!full || s_axis_tready)
            $fatal(1, "FIFO full/backpressure state incorrect");

        expect_beat(64'h0123_4567_89AB_CDEF, 8'hFF, 1'b0, 2'b01);
        repeat (3) begin
            @(posedge clk);
            #1;
            expect_beat(64'h0123_4567_89AB_CDEF, 8'hFF, 1'b0, 2'b01);
        end

        @(negedge clk);
        m_axis_tready = 1'b1;
        s_axis_tdata = 64'hA5A5_5A5A_C3C3_3C3C;
        s_axis_tkeep = 8'hFF;
        s_axis_tlast = 1'b1;
        s_axis_tuser = 2'b11;
        s_axis_tvalid = 1'b1;
        #1;
        if (!s_axis_tready)
            $fatal(1, "Full FIFO did not allow simultaneous pop and push");
        @(posedge clk);
        @(negedge clk);
        s_axis_tvalid = 1'b0;
        expect_beat(64'hFEDC_BA98_7654_3210, 8'h3F, 1'b1, 2'b10);

        @(posedge clk);
        @(negedge clk);
        expect_beat(64'hA5A5_5A5A_C3C3_3C3C, 8'hFF, 1'b1, 2'b11);

        @(posedge clk);
        @(negedge clk);
        if (!empty || m_axis_tvalid)
            $fatal(1, "FIFO did not become empty after draining");

        $display("PASS: AXI4-Stream FIFO backpressure, sidebands, and full-rate replacement");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "Simulation timed out");
    end
endmodule
