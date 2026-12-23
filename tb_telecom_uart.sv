`timescale 1ns/1ps

module tb_uart_chip;
    localparam integer CLK_HZ = 100;
    localparam integer BAUD = 10;
    localparam integer BIT_CYCLES = (CLK_HZ + BAUD / 2) / BAUD;

    logic clk = 1'b0;
    logic reset_n = 1'b0;
    logic tx_valid = 1'b0;
    logic [7:0] tx_data = '0;
    logic tx_ready;
    logic tx_out;
    logic rx_in = 1'b1;
    logic rx_ready = 1'b1;
    logic rx_valid;
    logic [7:0] rx_data;
    logic framing_error;
    logic overrun_error;
    logic tx_fifo_full;
    logic rx_fifo_full;
    logic rx_fifo_empty;
    logic [31:0] framing_error_count;
    logic [31:0] overrun_error_count;

    always #5 clk = ~clk;

    uart_chip #(
        .CLK_HZ(CLK_HZ),
        .BAUD(BAUD),
        .DATA_BITS(8),
        .TX_FIFO_DEPTH(2),
        .RX_FIFO_DEPTH(2)
    ) dut (
        .clk(clk),
        .reset_n(reset_n),
        .tx_valid(tx_valid),
        .tx_data(tx_data),
        .tx_ready(tx_ready),
        .tx_out(tx_out),
        .rx_in(rx_in),
        .rx_ready(rx_ready),
        .rx_valid(rx_valid),
        .rx_data(rx_data),
        .framing_error(framing_error),
        .overrun_error(overrun_error),
        .tx_fifo_full(tx_fifo_full),
        .rx_fifo_full(rx_fifo_full),
        .rx_fifo_empty(rx_fifo_empty),
        .framing_error_count(framing_error_count),
        .overrun_error_count(overrun_error_count)
    );

    task automatic enqueue_tx(input logic [7:0] value);
        begin
            if (!tx_ready)
                $fatal(1, "TX FIFO unexpectedly full");
            @(negedge clk);
            tx_data = value;
            tx_valid = 1'b1;
            @(negedge clk);
            tx_valid = 1'b0;
        end
    endtask

    task automatic check_tx_byte(input logic [7:0] value);
        integer bit_index;
        begin
            wait (tx_out === 1'b0);

            repeat (BIT_CYCLES + BIT_CYCLES / 2) @(posedge clk);
            #1;
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                if (tx_out !== value[bit_index])
                    $fatal(1, "TX data bit %0d mismatch", bit_index);
                repeat (BIT_CYCLES) @(posedge clk);
                #1;
            end

            if (tx_out !== 1'b1)
                $fatal(1, "TX stop bit was not high");
        end
    endtask

    task automatic send_rx_byte(input logic [7:0] value);
        integer bit_index;
        begin
            @(negedge clk);
            rx_in = 1'b0;
            repeat (BIT_CYCLES) @(negedge clk);
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                rx_in = value[bit_index];
                repeat (BIT_CYCLES) @(negedge clk);
            end
            rx_in = 1'b1;
        end
    endtask

    task automatic send_bad_stop(input logic [7:0] value);
        integer bit_index;
        begin
            @(negedge clk);
            rx_in = 1'b0;
            repeat (BIT_CYCLES) @(negedge clk);
            for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
                rx_in = value[bit_index];
                repeat (BIT_CYCLES) @(negedge clk);
            end
            rx_in = 1'b0;
            repeat (BIT_CYCLES) @(negedge clk);
            rx_in = 1'b1;
        end
    endtask

    initial begin
        repeat (4) @(negedge clk);
        reset_n = 1'b1;

        if (!tx_ready || !tx_out || rx_fifo_empty !== 1'b1)
            $fatal(1, "Reset outputs are incorrect");

        fork
            begin
                check_tx_byte(8'hA6);
                check_tx_byte(8'h5C);
                check_tx_byte(8'h33);
            end
            begin
                enqueue_tx(8'hA6);
                enqueue_tx(8'h5C);
                enqueue_tx(8'h33);
                wait (tx_fifo_full === 1'b1);
                if (tx_ready)
                    $fatal(1, "TX ready asserted while FIFO is full");
            end
        join

        rx_ready = 1'b0;
        send_rx_byte(8'h5B);
        repeat (2 * BIT_CYCLES) @(negedge clk);
        if (!rx_valid || rx_data !== 8'h5B)
            $fatal(1, "First RX FIFO entry mismatch");

        send_rx_byte(8'hA7);
        repeat (2 * BIT_CYCLES) @(negedge clk);
        if (!rx_fifo_full || rx_data !== 8'h5B)
            $fatal(1, "RX FIFO full/backpressure behavior is incorrect");

        send_rx_byte(8'hE1);
        repeat (2 * BIT_CYCLES) @(negedge clk);
        if (overrun_error_count != 32'd1)
            $fatal(1, "RX overrun counter mismatch");

        @(negedge clk);
        rx_ready = 1'b1;
        @(negedge clk);
        if (!rx_valid || rx_data !== 8'hA7)
            $fatal(1, "Second RX FIFO entry mismatch");
        @(negedge clk);
        if (rx_valid)
            $fatal(1, "RX FIFO did not empty after both entries were read");
        rx_ready = 1'b0;

        send_bad_stop(8'h33);
        repeat (2 * BIT_CYCLES) @(negedge clk);
        if (framing_error_count != 32'd1)
            $fatal(1, "Framing error counter mismatch");

        @(negedge clk);
        rx_in = 1'b0;
        repeat (2) @(negedge clk);
        rx_in = 1'b1;
        repeat (20) @(negedge clk);
        if (rx_valid !== 1'b0)
            $fatal(1, "Short RX start glitch was accepted");

        $display("PASS: UART reset, FIFO flow control, errors, and back-to-back TX");
        $finish;
    end

    initial begin
        #500000;
        $fatal(1, "Simulation timed out");
    end
endmodule
