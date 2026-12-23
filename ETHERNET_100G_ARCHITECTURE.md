# 100 Gb/s Ethernet and NVIDIA AI architecture

## Design goals

- Keep the UART as an independent, low-speed management interface.
- Keep Ethernet packet movement deterministic and outside the AI inference loop.
- Start with a 100 Gb/s-capable design and leave room for multiple ports or a faster
  Ethernet generation. **Suggestion:** define this as 100 Gb/s per direction,
  full duplex; 100 GB/s would mean 800 Gb/s and is a substantially larger target.
- Use a vendor-supported hardened MAC/PCS where the selected FPGA family and kit
  provide one. Adapt its stream interface to a portable AXI4-Stream boundary.
- Use an NVIDIA GPU as an optional analytics/inference sidecar, not as part of the
  real-time Ethernet forwarding path.

## Proposed datapath

```text
QSFP optical/copper link
        |
FPGA transceiver + vendor Ethernet MAC/PCS (hard IP, where supported)
        | AXI4-Stream RX: tdata, tkeep, tvalid, tready, tlast, tuser
        v
Packet parser / counters / optional deterministic filter
        +---------------------------> forwarding / packet output
        |
        +--> bounded packet buffer --> DMA or network transport --> NVIDIA GPU host

NVIDIA inference result --> advisory/control message --> validated control registers

UART management <--> status, configuration, diagnostics (never packet payload)
```

The reusable [`axis_stream_fifo.sv`](./axis_stream_fifo.sv) is a single-clock,
parameterized AXI4-Stream buffering boundary. It preserves `TKEEP`, `TLAST`, and
`TUSER`, and applies backpressure. It is not a MAC, PHY, clock-domain crossing,
packet parser, or complete-frame atomic buffer. Connect it only to interfaces that
share the same clock; add a vendor-supported asynchronous FIFO or CDC bridge where
clocks differ. **Implementation suggestion:** treat this RTL as a portable
functional reference; for the final 100G design, use the selected vendor's
memory-backed FIFO/AXI infrastructure and verify resource inference and timing
closure at the configured width and clock rate.

### Stream contract

- Parameters: `DATA_WIDTH`, `KEEP_WIDTH = DATA_WIDTH / 8`, `USER_WIDTH`, and FIFO
  `DEPTH`.
- A beat transfers only when `TVALID && TREADY` are both high at the active clock
  edge. Producers must hold data and sidebands stable while valid and not ready.
- `TLAST` marks the final beat of a frame. `TKEEP` marks valid bytes in a beat.
- `TUSER` is preserved, but its meaning is vendor/IP-specific. A thin vendor wrapper
  must map documented error/status bits into a common project-level convention.
- Configure widths and clock frequency from the selected MAC IP. `DATA_WIDTH=512`
  is only a starting point, not a guarantee of 100 Gb/s.
- **Suggestion:** include byte counters, frame counters, error counters, and
  backpressure/drop counters at the MAC boundary. This makes later performance
  tuning measurable without adding logic to the critical path.
- Approximate raw stream capacity is `DATA_WIDTH * stream_clock_hz`; usable payload
  is lower due to Ethernet framing, inter-packet gaps, and protocol overhead. Verify
  the selected vendor IP's exact line-rate configuration and timing constraints.
- The UART remains separate; its control plane should cross into any MAC/AXI clock
  domain through a documented CDC mechanism and must not gate or stall packet flow.

## Decisions required before calling the design production-ready

- **Define the rate precisely:** target 100 Gb/s per direction, aggregate throughput,
  or a higher rate such as 400 Gb/s. Specify whether the target is wire rate or
  application payload rate, and whether full duplex is required.
- **Define traffic and protocol:** Ethernet frame-size distribution, port count,
  MTU, burst duration, and whether traffic is raw Layer 2, UDP/IP, TCP/IP, or
  RoCEv2. **Suggestion:** start with standard Ethernet/IP/UDP unless a measured
  requirement needs RoCEv2; add IEEE 1588 PTP or SyncE only if the application has a
  synchronization requirement.
- **Budget buffering:** at 100 Gb/s, a 1 ms downstream stall represents 12.5 MB of
  incoming data before accounting for overhead. Choose a maximum stall/burst budget
  and then size on-chip and external-memory queues; specify whether congestion
  causes backpressure, packet drop, or upstream flow control. **Suggestion:** set a
  maximum queueing-latency target and explicit drop policy before choosing FIFO
  depth; an unbounded “never drop” requirement cannot be met with finite memory.
- **Specify clocking and reset:** document MAC, stream, control, and memory clock
  domains; use supported CDC/FIFO IP and a reset-release strategy for each domain.
- **Specify host/GPU transport:** choose PCIe DMA or an external Ethernet/RDMA path,
  and define driver, buffer ownership, ordering, and recovery behavior. Validate
  GPUDirect compatibility on the actual GPU/NIC/PCIe topology.
- **Specify AI behavior:** choose the inference task, input features, sampling or
  batching policy, latency/throughput target, model update process, and safe
  fallback. **Suggestion:** begin with flow/health metadata (rates, sizes, errors,
  timing) rather than raw packet payloads; this is easier to validate and reduces
  data exposure. Never make AI a mandatory forwarding dependency.
- **Specify production security and operations:** authenticated management access,
  signed/verified FPGA images and models, access control, error/health telemetry,
  watchdogs, recovery, and a documented update/rollback path.
- **Suggestion:** treat UART as a local maintenance port: add command framing,
  versioning, bounded input lengths, authorization, and a way to disable or restrict
  it in deployment. Never accept unauthenticated remote configuration over UART or
  allow AI output to change link/security settings directly.
- **Freeze a board/IP bill of materials:** exact FPGA and board revision, hard-IP
  configuration and license, transceiver/optics, clocks, memory, host connection,
  and supported vendor tool release. **Suggestion:** compare the exact vendor
  reference design and license terms, not just FPGA-family peak-rate figures.

## NVIDIA AI integration

The recommended first implementation is an NVIDIA GPU server as an external
sidecar. A ConnectX-class adapter at or above the target rate can receive traffic;
the application can use NVIDIA GPUDirect RDMA only when the NIC, driver, GPU,
software stack, PCIe topology, and memory-mapping requirements are compatible.
GPUDirect RDMA is not an AXI interface and does not automatically connect an FPGA
stream to GPU memory. **Suggestion:** first measure a conventional host-buffer
pipeline, then benchmark GPUDirect on the selected server; do not assume zero-copy
or a 100 Gb/s inference rate until the NIC/GPU/PCIe topology is tested.

Start with a measured host-buffer path, then evaluate RDMA/GPU-direct transport.
For direct FPGA-to-GPU DMA, the FPGA needs a suitable PCIe endpoint/DMA engine,
driver support, and a compatible peer-to-peer PCIe topology; these are separate
design and validation items. An external Ethernet route also needs a defined
transport/protocol and receiver software.

AI should consume selected features, sampled packets, or buffered windows. **Suggestion:**
define a bounded sampling/batching policy and let the FPGA continue forwarding if
the GPU, driver, or model is unavailable. AI must
not be inserted in the forwarding critical path. Keep outputs advisory or subject
to bounded, validated configuration changes, with a deterministic fallback. Define
the inference workload and latency budget before selecting the GPU.

## Platform comparison before purchase

| Platform | Why consider it | Important qualification |
| --- | --- | --- |
| AMD Versal Premium evaluation kit (VPK180 family) | First candidate for a vendor-integrated high-speed Ethernet design; AMD documents the VPK180 kit and Versal Premium IP/tool flow. | Confirm the exact board revision's QSFP connector type, lane routing, supported hard MAC/PCS rate and port count, IP entitlement, and current availability. Do not infer 100G/400G support from the FPGA family name alone. |
| AMD Versal Premium evaluation kit (VHK158 family) | Candidate to compare if the requirement grows beyond one 100G link or calls for 200/400G-class transceivers. | Confirm the exact kit's port/module configuration, hard-IP capability, speed grades, tool release, licenses, and reference design before purchase. |
| Intel Agilex transceiver development kit | Alternative if the project/tooling team prefers Quartus and Intel's Ethernet IP ecosystem. | Select a specific kit/device first. Verify whether the chosen MAC/PCS functions are hardened or FPGA fabric IP, the supported line rate, licensing, port routing, and reference design; generic Agilex branding is not enough. |

**Suggestion:** shortlist VPK180 first for a 100G-class prototype, and evaluate
VHK158 only if the target is explicitly above 100G; get written confirmation of
the exact hard-IP, port, and license configuration before purchasing either board.

These are evaluation-platform families, not a purchase recommendation or verified
bill of materials. Board revisions, IP licensing, tool versions, module support, and
stock change. The VPK180 is the initial research candidate; no specific board is
locked until its user guide and exact IP configuration are checked against the
target port count and rate.

A low-cost 1GbE SoC board is useful for control-plane prototyping, but it does not
validate a 100Gb/s datapath and should not be used as the performance target.

## Simulation and hardware verification

### Verifiable in RTL simulation

- AXI4-Stream ready/valid rules, backpressure, beat ordering, and sideband preservation.
- FIFO full/empty handling, simultaneous push/pop, reset behavior, and error paths.
- Packet parser, counters, arbitration, deterministic filters, control/status logic,
  and synthetic traffic at configured widths and rates.
- **Suggestion:** include constrained-random traffic, long backpressure intervals,
  reset during traffic, minimum/maximum frames, malformed sidebands, and regression
  seeds; add assertions for stable payload while `TVALID && !TREADY`.
- Vendor IP behavior only to the extent that a supported simulation model is
  available and correctly configured.

### Requires vendor tools or physical hardware

- MAC/PCS hard-IP configuration, generated wrappers, synthesis, timing closure,
  transceiver placement, and clock/reset constraints.
- Actual 100G/200G/400G line rate, optics/copper compatibility, link training,
  signal integrity, BER, jitter, interoperability, thermal limits, and power.
- Sustained end-to-end throughput and packet loss under realistic frame-size mixes.
- PCIe DMA, host-driver behavior, GPU-direct/peer access, and performance on the
  actual motherboard/root-complex topology.
- AI inference throughput, latency, and model quality on the chosen NVIDIA GPU and
  real captured workload.

Simulation is necessary but cannot certify line rate or physical link behavior.
Hardware validation should include a vendor reference design, loopback or a second
compatible endpoint, traffic generation/capture, and BER/error counters.
**Suggestion:** require measured full-duplex throughput and packet-loss results at
minimum, typical, and jumbo frame sizes before calling the design line-rate capable.

## Sources

- [AMD VPK180 Evaluation Kit](https://www.amd.com/en/products/adaptive-socs-and-fpgas/evaluation-boards/vpk180.html)
- [AMD VPK180 Evaluation Kit Datasheet](https://docs.amd.com/v/u/en-US/vpk180-eval-kit-datasheet)
- [AMD Versal Premium MRMAC documentation](https://docs.amd.com/r/en-US/pg314-mrmac)
- [Intel Agilex 7 development kit family](https://www.intel.com/content/www/us/en/products/details/fpga/development-kits/agilex/7/f-series-transceiver-soc.html)
- [NVIDIA GPUDirect RDMA documentation](https://docs.nvidia.com/cuda/gpudirect-rdma/)
