module uart_chip #(
    parameter integer CLK_HZ = 50_000_000,
    parameter integer BAUD = 115_200,
    parameter integer DATA_BITS = 8,
    parameter integer TX_FIFO_DEPTH = 16,
    parameter integer RX_FIFO_DEPTH = 16
) (
    input  logic       clk,
    input  logic       reset_n,

    input  logic       tx_valid,
    input  logic [7:0] tx_data,
    output logic       tx_ready,

    output logic       tx_out,

    input  logic       rx_in,
    input  logic       rx_ready,
    output logic       rx_valid,
    output logic [7:0] rx_data,

    output logic       framing_error,
    output logic       overrun_error,
    output logic       tx_fifo_full,
    output logic       rx_fifo_full,
    output logic       rx_fifo_empty,
    output logic [31:0] framing_error_count,
    output logic [31:0] overrun_error_count
);

    localparam integer SAFE_BAUD = (BAUD > 0) ? BAUD : 1;
    localparam integer BIT_DIV = (CLK_HZ > 0)
                                ? ((CLK_HZ + SAFE_BAUD / 2) / SAFE_BAUD)
                                : 1;
    localparam integer HALF_BIT_DIV = (BIT_DIV + 1) / 2;
    localparam integer TX_PTR_WIDTH =
        (TX_FIFO_DEPTH > 1) ? $clog2(TX_FIFO_DEPTH) : 1;
    localparam integer RX_PTR_WIDTH =
        (RX_FIFO_DEPTH > 1) ? $clog2(RX_FIFO_DEPTH) : 1;
    localparam integer COUNT_WIDTH = (BIT_DIV > 1) ? $clog2(BIT_DIV) : 1;
    localparam integer INDEX_WIDTH = (DATA_BITS > 1) ? $clog2(DATA_BITS) : 1;

    generate
        if (CLK_HZ <= 0 || BAUD <= 0)
            initial $error("CLK_HZ and BAUD must be greater than zero");
        if (BIT_DIV < 4)
            initial $error("CLK_HZ and BAUD must produce at least 4 clocks per bit");
        if (DATA_BITS < 5 || DATA_BITS > 8)
            initial $error("DATA_BITS must be between 5 and 8");
        if (TX_FIFO_DEPTH < 2)
            initial $error("TX_FIFO_DEPTH must be at least 2");
        if (RX_FIFO_DEPTH < 2)
            initial $error("RX_FIFO_DEPTH must be at least 2");
    endgenerate

    typedef enum logic [1:0] {
        TX_IDLE,
        TX_START,
        TX_DATA,
        TX_STOP
    } tx_state_t;

    tx_state_t tx_state;
    logic [COUNT_WIDTH-1:0] tx_count;
    logic [INDEX_WIDTH-1:0] tx_index;
    logic [7:0] tx_shift;

    logic [7:0] tx_fifo [0:TX_FIFO_DEPTH-1];
    logic [TX_PTR_WIDTH-1:0] tx_fifo_rd_ptr;
    logic [TX_PTR_WIDTH-1:0] tx_fifo_wr_ptr;
    logic [$clog2(TX_FIFO_DEPTH+1)-1:0] tx_fifo_count;
    logic tx_fifo_empty;
    logic tx_pop;

    assign tx_ready = (tx_fifo_count < TX_FIFO_DEPTH);
    assign tx_fifo_full = (tx_fifo_count == TX_FIFO_DEPTH);
    assign tx_fifo_empty = (tx_fifo_count == 0);
    assign tx_pop = tx_fifo_empty ? 1'b0 :
                    ((tx_state == TX_IDLE) ? 1'b1 : 1'b0);

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            tx_state <= TX_IDLE;
            tx_count <= '0;
            tx_index <= '0;
            tx_shift <= '0;
            tx_out <= 1'b1;
            tx_fifo_rd_ptr <= '0;
            tx_fifo_wr_ptr <= '0;
            tx_fifo_count <= '0;
        end else begin
            if (tx_valid && tx_ready) begin
                tx_fifo[tx_fifo_wr_ptr] <= tx_data;
                tx_fifo_wr_ptr <= (tx_fifo_wr_ptr == TX_FIFO_DEPTH-1)
                                ? '0 : tx_fifo_wr_ptr + 1'b1;
            end

            if (tx_pop) begin
                tx_shift <= tx_fifo[tx_fifo_rd_ptr];
                tx_out <= 1'b0;
                tx_count <= BIT_DIV - 1;
                tx_index <= '0;
                tx_state <= TX_START;
                tx_fifo_rd_ptr <= (tx_fifo_rd_ptr == TX_FIFO_DEPTH-1)
                                ? '0 : tx_fifo_rd_ptr + 1'b1;
            end else begin
                case (tx_state)
                    TX_IDLE: tx_out <= 1'b1;

                    TX_START: begin
                        if (tx_count == 0) begin
                            tx_out <= tx_shift[0];
                            tx_shift <= tx_shift >> 1;
                            tx_count <= BIT_DIV - 1;
                            tx_state <= TX_DATA;
                        end else begin
                            tx_count <= tx_count - 1'b1;
                        end
                    end

                    TX_DATA: begin
                        if (tx_count == 0) begin
                            if (tx_index == DATA_BITS - 1) begin
                                tx_out <= 1'b1;
                                tx_count <= BIT_DIV - 1;
                                tx_state <= TX_STOP;
                            end else begin
                                tx_out <= tx_shift[0];
                                tx_shift <= tx_shift >> 1;
                                tx_count <= BIT_DIV - 1;
                                tx_index <= tx_index + 1'b1;
                            end
                        end else begin
                            tx_count <= tx_count - 1'b1;
                        end
                    end

                    TX_STOP: begin
                        if (tx_count == 0) begin
                            tx_out <= 1'b1;
                            tx_count <= '0;
                            tx_state <= TX_IDLE;
                        end else begin
                            tx_count <= tx_count - 1'b1;
                        end
                    end

                    default: begin
                        tx_state <= TX_IDLE;
                        tx_count <= '0;
                        tx_out <= 1'b1;
                    end
                endcase
            end

            if ((tx_valid && tx_ready) && tx_pop)
                tx_fifo_count <= tx_fifo_count;
            else if (tx_valid && tx_ready)
                tx_fifo_count <= tx_fifo_count + 1'b1;
            else if (tx_pop)
                tx_fifo_count <= tx_fifo_count - 1'b1;
        end
    end

    logic rx_meta;
    logic rx_sync;
    logic rx_previous;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
        end else begin
            rx_meta <= rx_in;
            rx_sync <= rx_meta;
        end
    end

    typedef enum logic [1:0] {
        RX_IDLE,
        RX_START,
        RX_DATA,
        RX_STOP
    } rx_state_t;

    rx_state_t rx_state;
    logic [COUNT_WIDTH-1:0] rx_count;
    logic [INDEX_WIDTH-1:0] rx_index;
    logic [7:0] rx_shift;
    logic rx_sample_1;
    logic rx_sample_2;
    logic rx_push;
    logic rx_stop_sample;
    logic rx_stop_bit;

    logic [7:0] rx_fifo [0:RX_FIFO_DEPTH-1];
    logic [RX_PTR_WIDTH-1:0] rx_fifo_rd_ptr;
    logic [RX_PTR_WIDTH-1:0] rx_fifo_wr_ptr;
    logic [$clog2(RX_FIFO_DEPTH+1)-1:0] rx_fifo_count;
    logic rx_fifo_pop;

    assign rx_valid = (rx_fifo_count != 0);
    assign rx_data = rx_fifo[rx_fifo_rd_ptr];
    assign rx_fifo_empty = (rx_fifo_count == 0);
    assign rx_fifo_full = (rx_fifo_count == RX_FIFO_DEPTH);
    assign rx_fifo_pop = rx_valid && rx_ready;
    assign rx_stop_sample = (rx_state == RX_STOP) && (rx_count == 0);
    assign rx_stop_bit = (rx_sample_1 && rx_sample_2)
                       || (rx_sample_1 && rx_sync)
                       || (rx_sample_2 && rx_sync);
    assign rx_push = rx_stop_sample && rx_stop_bit;

    always_ff @(posedge clk or negedge reset_n) begin
        if (!reset_n) begin
            rx_state <= RX_IDLE;
            rx_count <= '0;
            rx_index <= '0;
            rx_shift <= '0;
            rx_previous <= 1'b1;
            rx_sample_1 <= 1'b0;
            rx_sample_2 <= 1'b0;
            rx_fifo_rd_ptr <= '0;
            rx_fifo_wr_ptr <= '0;
            rx_fifo_count <= '0;
            framing_error <= 1'b0;
            overrun_error <= 1'b0;
            framing_error_count <= '0;
            overrun_error_count <= '0;
        end else begin
            rx_previous <= rx_sync;
            framing_error <= 1'b0;
            overrun_error <= 1'b0;

            if (rx_fifo_pop) begin
                rx_fifo_rd_ptr <= (rx_fifo_rd_ptr == RX_FIFO_DEPTH-1)
                                ? '0 : rx_fifo_rd_ptr + 1'b1;
            end

            if (rx_push) begin
                if (rx_fifo_count == RX_FIFO_DEPTH && !rx_fifo_pop) begin
                    overrun_error <= 1'b1;
                    overrun_error_count <= overrun_error_count + 1'b1;
                end else begin
                    rx_fifo[rx_fifo_wr_ptr] <= rx_shift;
                    rx_fifo_wr_ptr <= (rx_fifo_wr_ptr == RX_FIFO_DEPTH-1)
                                    ? '0 : rx_fifo_wr_ptr + 1'b1;
                end
            end

            case (rx_state)
                RX_IDLE: begin
                    rx_count <= '0;
                    if (rx_previous && !rx_sync) begin
                        rx_state <= RX_START;
                        rx_count <= HALF_BIT_DIV - 1;
                    end
                end

                RX_START: begin
                    if (rx_count == 0) begin
                        if (!rx_sync) begin
                            rx_count <= BIT_DIV - 1;
                            rx_index <= '0;
                            rx_shift <= '0;
                            rx_sample_1 <= 1'b0;
                            rx_sample_2 <= 1'b0;
                            rx_state <= RX_DATA;
                        end else begin
                            rx_count <= '0;
                            rx_state <= RX_IDLE;
                        end
                    end else begin
                        rx_count <= rx_count - 1'b1;
                    end
                end

                RX_DATA: begin
                    if (rx_count == 2)
                        rx_sample_1 <= rx_sync;
                    if (rx_count == 1)
                        rx_sample_2 <= rx_sync;

                    if (rx_count == 0) begin
                        rx_shift[rx_index] <= (rx_sample_1 && rx_sample_2)
                                              || (rx_sample_1 && rx_sync)
                                              || (rx_sample_2 && rx_sync);
                        if (rx_index == DATA_BITS - 1) begin
                            rx_count <= BIT_DIV - 1;
                            rx_state <= RX_STOP;
                        end else begin
                            rx_count <= BIT_DIV - 1;
                            rx_index <= rx_index + 1'b1;
                        end
                        rx_sample_1 <= 1'b0;
                        rx_sample_2 <= 1'b0;
                    end else begin
                        rx_count <= rx_count - 1'b1;
                    end
                end

                RX_STOP: begin
                    if (rx_count == 2)
                        rx_sample_1 <= rx_sync;
                    if (rx_count == 1)
                        rx_sample_2 <= rx_sync;

                    if (rx_count == 0) begin
                        if (!rx_stop_bit) begin
                            framing_error <= 1'b1;
                            framing_error_count <= framing_error_count + 1'b1;
                        end
                        rx_count <= '0;
                        rx_state <= RX_IDLE;
                    end else begin
                        rx_count <= rx_count - 1'b1;
                    end
                end

                default: begin
                    rx_state <= RX_IDLE;
                    rx_count <= '0;
                end
            endcase

            case ({rx_push && ((rx_fifo_count < RX_FIFO_DEPTH) || rx_fifo_pop),
                   rx_fifo_pop})
                2'b10: rx_fifo_count <= rx_fifo_count + 1'b1;
                2'b01: rx_fifo_count <= rx_fifo_count - 1'b1;
                default: rx_fifo_count <= rx_fifo_count;
            endcase
        end
    end
endmodule
