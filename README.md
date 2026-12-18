# k7-ddr3

Bring-up of the 1 GB DDR3 memory on a Kintex-7 "Base C" board (XC7K325T-2FFG676), built only with open tools
(Yosys, nextpnr-xilinx, prjxray). It contains a small memory-test design for the FPGA and a Windows program that
calibrates the memory and tests all of it.

In technical terms: a LiteX/LiteDRAM SoC with no soft CPU (K7DDRPHY 1:4, sys clock 80 MHz = DDR3-640, gateware
BIST generator/checker, UARTBone bridge). The calibration runs on the PC: `ddrinit.exe` compiles LiteX's own
`liblitedram` (`sdram.c`, `accessors.c`, unmodified) for Windows and sends every CSR access over the board's USB
UART. After leveling, the gateware BIST checks the whole 1 GiB.

Before starting we found no public report of LiteDRAM DDR3 built with nextpnr-xilinx (we may have missed one).

## Status

| What | State |
|---|---|
| Memtest image, 1 GiB BIST, 0 errors (23 passes) | **verified on hardware** (2026-12-08, run 4) |
| Negative control (wrong pattern gives errors, matching pattern gives 0) | verified on hardware |
| Same calibration still passing about 8 hours later | verified on hardware (one board) |
| `fast` mode (load the run-4 delays instead of scanning) | verified on hardware, as part of the v38 image in mcpu-change-filter |
| Other boards, temperatures, clock rates other than 80 MHz | not tested |

Full write-up: [docs/M1-results.md](docs/M1-results.md).

## Results (run 4, one board)

| Item | Value |
|---|---|
| Write leveling (DQS taps, byte lanes 0-3) | 10 / 10 / 13 / 11 |
| Write DQ-DQS window (taps) | 9±8 / 8±7 / 11±7 / 10±7 |
| Read leveling (bitslip 1, delay taps) | 23±8 / 23±8 / 21±8 / 21±8 |
| BIST throughput at 80 MHz | write 2063 MiB/s, read 2089 MiB/s (about 81 % of the 2560 MiB/s DFI peak) |
| Full calibration over the UART | about 25 minutes (about 1.1 M CSR accesses at 115200 baud) |
| `fast` mode (replay of the delays above + 16 MiB check BIST) | 0.7 s; with the full 1 GiB BIST, 4.6 s in total (v38 image) |

One tap is about 78 ps. Caveats:
- One board, one room temperature. The `fast` delays in `host/ddrinit.c` are this board's values. On another board,
  run the full leveling first; `fast` falls back to full leveling by itself if its 16 MiB check fails.
- 80 MHz met timing on nextpnr seed 9 only, with little margin. `sys_clk` must stay at or above about 76 MHz
  (DDR3 DLL-on minimum tCK 3.3 ns).
- nextpnr-xilinx (rev 0eae9fbb) writes the SSTL135 internal VREF (0.675 V) for SSTL input banks. SSTL15 needs 0.75 V.
  `build_memtest.sh` patches the FASM (`VREF.V_675_MV` -> `VREF.V_750_MV`) before making the bitstream. Without
  this patch the memory does not work.

## Hardware needed

- Kintex-7 Base C board (XC7K325T-2FFG676, 2x MT41K256M16 = 1 GiB on a 32-bit bus).
- The board's own USB-C "UART" port (CH340E, P2). Pins: C22 = UART TX, B20 = UART RX, G22 = 50 MHz clock.
- A JTAG cable, to load the bitstream into FPGA SRAM. The scripts use Vivado's hardware manager for this step only
  (no Vivado synthesis or IP).
- A Windows PC for `ddrinit.exe`. The build runs in WSL/Linux.

## Build

Run in WSL/Linux. Dependencies (revisions used):
- migen e19524c9, LiteX 9f322608, LiteDRAM 3506dc02 (all BSD-2-Clause; clone them yourself).
- openXC7 toolchain: Yosys, nextpnr-xilinx 0eae9fbb, prjxray tools + prjxray-db (kintex7). A chipdb for xc7k325tffg676.
- mingw-w64 (`x86_64-w64-mingw32-gcc`) for `ddrinit.exe`.

```sh
# 1. gateware: generate Verilog/XDC with LiteX, synthesize, place/route over seeds, patch VREF, write the bitstream
LITEX_DEPS=/path/with/migen-and-litex LITEDRAM=/path/to/litedram ./build_memtest.sh 80 "1 2 3 9"
# 2. host tool: needs the generated headers from step 1 (software/include of the build dir)
GEN=/opt/mcpu-ddr3-v1/sys80/software/include LITEX_SW=/path/to/litex/litex/soc/software host/build_host.sh
```

The scripts still contain the author's default tool locations (`/opt/...`, `/root/.apio/...`). Change them or set
the variables shown. Output goes to `results/` (bitstream and FASM are ignored by git).

## Run (Windows, as Administrator)

```powershell
.\run-ddr3-test.ps1 -Bit results\memtest-80.bit -MiB 1024            # full leveling (about 25 min) + BIST
.\run-ddr3-test.ps1 -Bit results\memtest-80.bit -MiB 1024 -Mode fast # replay known delays, then BIST
host\ddrinit.exe COM5 1024 negctl                                    # negative control on a calibrated board
```

`run-ddr3-test.ps1` disables the card's PCIe device in Windows, loads the bitstream into SRAM over JTAG (no flash
write), runs `ddrinit.exe` on the CH340 port, then reboots the FPGA from flash. A PC restart is needed afterwards
for a PCIe image to enumerate again. Edit the cable serial in the two `.tcl` files first
(`REPLACE_WITH_YOUR_CABLE_SERIAL`); the scripts refuse any other target on purpose.

`ddrinit.exe COMn [MiB] [bist|negctl|fast]`. Mode `bist` reuses an existing calibration. When it is built against an
image that has the `scn2ctl` CSR (the v38 image in mcpu-change-filter), it also sets SCN2's "ready" bit, and only
after a clean BIST.

## Bugs found on the way (all in our tooling, not the board)

1. The BIST base/end/length registers are 30 bits wide, so a 1 GiB length wraps to 0. The address mask is
   (length-1), so lengths must be multiples of 32 MiB. The tool uses two 992 MiB passes (at 0 and +32 MiB).
2. The host port first skipped `sdram_init()`'s reset of the forced-value tables, which pinned write leveling to 0.
   It still passed, but with a much smaller window (3±3 taps). Fixed in run 4.
3. Text extracted from the schematic PDF misaligned the pin table. The rendered page was right.

## Layout

```
gen.py                  LiteX memtest SoC (pins, PLL, K7DDRPHY, LiteDRAM, BIST, UARTBone)
build_memtest.sh        gateware build: LiteX -> Yosys -> nextpnr (seeds) -> VREF patch -> bitstream
audit_pins.py           pre-flash pin audit (our XDC vs board UCF, bank VCCO, FASM IOBs); needs the board UCF
check_fasm.sh           FASM inspection helper
load-memtest-sram.tcl   JTAG: load a bitstream into SRAM (no flash)
reload-from-flash.tcl   JTAG: reboot the FPGA from its flash image
run-ddr3-test.ps1       one-shot hardware run (disable device, load, ddrinit, reload)
host/ddrinit.c          Windows calibration + BIST tool (liblitedram over UARTBone)
host/build_host.sh      cross-build of ddrinit.exe
scripts/feasibility/    first feasibility builds (100 MHz trial, seed sweeps, VREF experiment)
results/                hardware run logs (ddrinit output, transcripts) and csr.csv
docs/M1-results.md      full M1 write-up
```

`host/gen/` and `host/shim/` are created by `build_host.sh` (LiteX-generated headers and a patched LiteX
`hw/common.h`); they are not stored here. The board UCF used by `audit_pins.py` is the vendor's and is not included.

## Related repos

- [mcpu-change-filter](https://github.com/Founding-of-the-Lost/mcpu-change-filter): uses this DDR3 setup (same PHY, CSR map and
  `ddrinit.c`) inside the PCIe image for the 1 GB change-filter experiment.
- [k7-pcie-endpoint](https://github.com/Founding-of-the-Lost/k7-pcie-endpoint): the open-toolchain PCIe endpoint for the same board.
- [mcpu-notes](https://github.com/Founding-of-the-Lost/mcpu-notes): project hub (idea, retrospective, reviews).

License: MIT, see `LICENSE`. Copyright (c) 2026 Founding-of-the-Lost. Third-party parts keep their own licenses: files adapted from LiteX/LitePCIe/LiteDRAM keep their BSD-2-Clause notices, and anything derived from the UCI handwritten-digits dataset stays under CC BY 4.0 with its attribution. No AMD/Xilinx files are included.
