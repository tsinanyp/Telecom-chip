# Telecom chip project

Standalone FPGA/RTL work, separate from the website repository.

## Contents

- `telecom_uart_optimized.sv` — UART management interface with configurable TX/RX
  FIFOs and error counters.
- `tb_telecom_uart.sv` — UART FIFO, framing, and flow-control testbench.
- `axis_stream_fifo.sv` — parameterized, single-clock AXI4-Stream FIFO reference.
- `tb_axis_stream_fifo.sv` — AXI4-Stream FIFO testbench.
- `ETHERNET_100G_ARCHITECTURE.md` — 100 Gb/s Ethernet, board-selection, NVIDIA AI,
  and verification architecture notes.

The Ethernet MAC/PCS vendor IP and board-specific integration are not included yet;
the target board and IP licensing/configuration must be selected first.

## Run RTL testbenches

With Icarus Verilog installed:

```sh
export PATH="$HOME/.local/bin:$PATH"

iverilog -g2012 -s tb_uart_chip -o /tmp/tb_uart \
  telecom_uart_optimized.sv tb_telecom_uart.sv
vvp /tmp/tb_uart

iverilog -g2012 -s tb_axis_stream_fifo -o /tmp/tb_axis_fifo \
  axis_stream_fifo.sv tb_axis_stream_fifo.sv
vvp /tmp/tb_axis_fifo
```

The generic stream FIFO is a functional reference, not a validated 100 Gb/s
implementation. Use the selected FPGA vendor's memory-backed FIFO and hard Ethernet
IP for the hardware design, then validate timing and line rate on the target board.
