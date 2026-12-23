module axis_stream_fifo #(
    parameter integer DATA_WIDTH = 512,
    parameter integer KEEP_WIDTH = DATA_WIDTH / 8,
    parameter integer USER_WIDTH = 1,
    parameter integer DEPTH = 16,
    parameter integer PTR_WIDTH = (DEPTH > 1) ? $clog2(DEPTH) : 1,
    parameter integer COUNT_WIDTH = $clog2(DEPTH + 1)
) (
    input  logic                     clk,
    input  logic                     reset_n,

    input  logic                     s_axis_tvalid,
    output logic                     s_axis_tready,
    input  logic [DATA_WIDTH-1:0]    s_axis_tdata,
    input  logic [KEEP_WIDTH-1:0]    s_axis_tkeep,
    input  logic                     s_axis_tlast,
    input  logic [USER_WIDTH-1:0]    s_axis_tuser,

    output logic                     m_axis_tvalid,
    input  logic                     m_axis_tready,
    output logic [DATA_WIDTH-1:0]    m_axis_tdata,
    output logic [KEEP_WIDTH-1:0]    m_axis_tkeep,
    output logic                     m_axis_tlast,
    output logic [USER_WIDTH-1:0]    m_axis_tuser,

    output logic                     full,
    output logic                     empty
);

    generate
        if (DATA_WIDTH <= 0 || DATA_WIDTH % 8 != 0)
            initial $error("DATA_WIDTH must be a positive multiple of 8");
        if (KEEP_WIDTH != DATA_WIDTH / 8)
            initial $error("KEEP_WIDTH must equal DATA_WIDTH / 8");
        if (USER_WIDTH <= 0)
            initial $error("USER_WIDTH must be greater than zero");
        if (DEPTH < 2)
            initial $error("DEPTH must be at least 2");
        if (PTR_WIDTH != ((DEPTH > 1) ? $clog2(DEPTH) : 1))
            initial $error("PTR_WIDTH does not match DEPTH");
        if (COUNT_WIDTH != $clog2(DEPTH + 1))
            initial $error("COUNT_WIDTH does not match DEPTH");
    endgenerate

    logic [DATA_WIDTH-1:0] data_mem [0:DEPTH-1];
    logic [KEEP_WIDTH-1:0] keep_mem [0:DEPTH-1];
    logic                  last_mem [0:DEPTH-1];
    logic [USER_WIDTH-1:0] user_mem [0:DEPTH-1];
    logic [PTR_WIDTH-1:0]  read_ptr;
    logic [PTR_WIDTH-1:0]  write_ptr;
    logic [COUNT_WIDTH-1:0] count;

    logic push;
    logic pop;

    assign empty = (count == 0);
    assign full = (count == DEPTH);
    assign m_axis_tvalid = !empty;
    assign s_axis_tready = !full || (m_axis_tvalid && m_axis_tready);
    assign push = s_axis_tvalid && s_axis_tready;
    assign pop = m_axis_tvalid && m_axis_tready;

    assign m_axis_tdata = data_mem[read_ptr];
    assign m_axis_tkeep = keep_mem[read_ptr];
    assign m_axis_tlast = last_mem[read_ptr];
    assign m_axis_tuser = user_mem[read_ptr];

    always_ff @(posedge clk) begin
        if (!reset_n) begin
            read_ptr <= '0;
            write_ptr <= '0;
            count <= '0;
        end else begin
            if (push) begin
                data_mem[write_ptr] <= s_axis_tdata;
                keep_mem[write_ptr] <= s_axis_tkeep;
                last_mem[write_ptr] <= s_axis_tlast;
                user_mem[write_ptr] <= s_axis_tuser;
                write_ptr <= (write_ptr == DEPTH - 1) ? '0 : write_ptr + 1'b1;
            end

            if (pop)
                read_ptr <= (read_ptr == DEPTH - 1) ? '0 : read_ptr + 1'b1;

            case ({push, pop})
                2'b10: count <= count + 1'b1;
                2'b01: count <= count - 1'b1;
                default: count <= count;
            endcase
        end
    end
endmodule
