# M1 results: DDR3 on the K7 Base C board with the open-source flow (2026-12-08)

**Verdict: PASS.** All 1 GiB of on-board DDR3 (2x MT41K256M16, 32-bit bus) works, with the bitstream built by
Yosys + nextpnr-xilinx + prjxray. That removes the main hardware risk in the 1 GB on-card producer plan.

## Setup
- Gateware: LiteX MemtestSoC (`gen.py`): LiteDRAM K7DDRPHY 1:4, sys clock 80 MHz (DDR3-640), BIST generator/checker,
  UARTBone bridge, no soft CPU. Image `image/memtest-80.bit` (sha256 ff473172...1320), nextpnr seed 9, Fmax 84.3 MHz.
  VREF patched to 750 mV (nextpnr writes 675 mV). Pin audit (`audit_pins.py`): 71 DDR3 pins match vendor UCF, 3 LVCMOS33 pins.
- Host: `host/ddrinit.exe`: LiteX's own `liblitedram` (sdram.c, accessors.c, unmodified) compiled for Windows. Each CSR
  access goes over the board's CH340 UART (USB-C "UART" port, COM18 on this PC) at 115200 baud.
- Loaded into FPGA SRAM over JTAG (no flash write). Afterwards v37 was rebooted from flash (`reload-from-flash.tcl`).

## Results (run 4, `results/hw-20261208-run4/`)
| Stage | Byte lane 0 | 1 | 2 | 3 |
|---|---|---|---|---|
| Write leveling (DQS taps) | 10 | 10 | 13 | 11 |
| Write DQ-DQS window (taps) | 9 ± 8 | 8 ± 7 | 11 ± 7 | 10 ± 7 |
| Read leveling (bitslip, taps) | b1, 23 ± 8 | b1, 23 ± 8 | b1, 21 ± 8 | b1, 21 ± 8 |

One tap is about 78 ps. Cmd/clk delay: 0 taps.

- BIST: 64 KiB, 1 MiB, 16 MiB, 256 MiB, every 64 MiB chunk of 0-1024 MiB, and two single passes of 992 MiB (at 0 and at
  +32 MiB; each crosses the top address bit, so aliasing would show). **Every pass reported 0 errors (23 passes).**
- Throughput (gateware BIST, 80 MHz): **write 2063 MiB/s, read 2089 MiB/s**, about 81% of the 2560 MiB/s DFI peak.
- **Negative control:** a write with random data checked against the counter pattern gave **32768 errors in 1 MiB**
  (every 32-byte burst). Then a re-check with the matching pattern gave 0. The checker does count errors.
- **Repeatability:** run 2 (with the bug below) also passed the full 1 GiB, and its calibration still passed about 8 hours later.
  Read windows were identical in runs 2 and 4.

## Bugs found on the way (all in my tooling, not the board)
1. COM12 (CP210x) is not this board. The UART is a CH340E on its own USB-C port. The run script now accepts only a CH340 port.
2. The BIST base/end/length registers are 30 bits wide, so a 1 GiB length wraps to 0 and the engine never finishes. Its address mask
   is (length-1), so lengths must be multiples of 32 MiB. The tool now uses 992 MiB single passes.
3. The host port skipped `sdram_init()`'s reset of the forced-value tables. C zero-init then pinned the write-leveling delay and
   write bitslip to 0. Run 2 passed even so, with a write window of only 3 ± 3 taps. Fixed in run 4, where the window
   is 9 ± 8 taps (about 2x the margin).
4. The text extracted from the schematic PDF misaligns the pin-table columns (it showed C22/B20 as LEDs). The rendered page image is right:
   G22 CLK_50M, C22 UART_TXD, B20 UART_RXD, A23/A24 LED1/2, D26 KEY1.

## Notes for M2/M3
- Calibration over the UART takes about 25 minutes (about 1.1 M CSR accesses at 115200 baud). Options for the real design:
  hard-code these delays as reset values (the board/temperature looks stable), drive the same CSRs over PCIe BAR0 (far faster),
  or add a tiny soft CPU. Hard-coding plus a PCIe-driven re-calibration fallback is the likely choice.
- DDR3 bandwidth (about 2 GB/s) is about 25x the Gen1 x1 link, so card-side producer + tracker + delta readout have plenty of headroom.
- `sys_clk` must stay at or above about 76 MHz (DDR3 DLL-on minimum tCK 3.3 ns). 80 MHz meets timing with margin on seed 9 only.
