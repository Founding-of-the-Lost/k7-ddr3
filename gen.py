#!/usr/bin/env python3
# Minimal LiteDRAM DDR3 memtest SoC for Kintex-7 Base C (XC7K325T-2FFG676).
# No CPU: UARTBone (host-driven init/leveling via litex_server) + SDRAM + BIST.
# Generates Verilog + XDC only (run=False); P&R is done by run_pnr.sh.
import argparse

from migen import *
from litex.gen import *
from litex.build.generic_platform import *
from litex.build.xilinx import XilinxPlatform
from litex.soc.cores.clock import S7PLL, S7MMCM, S7IDELAYCTRL
from litex.soc.integration.soc_core import SoCCore
from litex.soc.integration.builder import Builder

from litedram.modules import MT41K256M16
from litedram.phy import s7ddrphy

# Pins: DDR3 LOCs read from vendor kintex_basec_ddr3_pin.ucf; clk/uart from vendor xdc.
_io = [
    ("clk50", 0, Pins("G22"), IOStandard("LVCMOS33")),
    ("serial", 0,
        Subsignal("tx", Pins("C22")),
        Subsignal("rx", Pins("B20")),
        IOStandard("LVCMOS33")),
    ("ddram", 0,
        Subsignal("a", Pins("AF8 AB10 V9 Y7 AC9 W8 Y11 V8 AA8 AC11 AD9 AA10 AF9 V7 Y8"),
            IOStandard("SSTL15")),
        Subsignal("ba", Pins("AA7 AB11 AF7"), IOStandard("SSTL15")),
        Subsignal("ras_n", Pins("AD8"), IOStandard("SSTL15")),
        Subsignal("cas_n", Pins("W10"), IOStandard("SSTL15")),
        Subsignal("we_n",  Pins("W9"),  IOStandard("SSTL15")),
        Subsignal("cs_n",  Pins("AB7"), IOStandard("SSTL15")),
        Subsignal("dm", Pins("AF15 AA15 AB19 V14"), IOStandard("SSTL15")),
        Subsignal("dq", Pins(
            "AF14 AF17 AE15 AE17 AD16 AF20 AD15 AF19 "
            "AB15 AC14 AA18 AA14 AB16 AB14 AA17 AD14 "
            "AD19 AC19 AD18 AA19 AC17 AA20 AC18 AB17 "
            "Y17  V16  V17  W14  V18  W15  V19  W16"),
            IOStandard("SSTL15")),
        Subsignal("dqs_p", Pins("AE18 Y15 AD20 W18"), IOStandard("DIFF_SSTL15")),
        Subsignal("dqs_n", Pins("AF18 Y16 AE20 W19"), IOStandard("DIFF_SSTL15")),
        Subsignal("clk_p", Pins("AA9"), IOStandard("DIFF_SSTL15")),
        Subsignal("clk_n", Pins("AB9"), IOStandard("DIFF_SSTL15")),
        Subsignal("cke",   Pins("AF10"), IOStandard("SSTL15")),
        Subsignal("odt",   Pins("AC8"),  IOStandard("SSTL15")),
        Subsignal("reset_n", Pins("Y10"), IOStandard("SSTL15")),
        Misc("SLEW=FAST"),
    ),
]


class Platform(XilinxPlatform):
    default_clk_name   = "clk50"
    default_clk_period = 1e9/50e6

    def __init__(self):
        XilinxPlatform.__init__(self, "xc7k325tffg676-2", _io, toolchain="openxc7")


class CRG(LiteXModule):
    def __init__(self, platform, sys_clk_freq):
        self.rst          = Signal()
        self.cd_sys       = ClockDomain()
        self.cd_sys4x     = ClockDomain()
        self.cd_sys4x_dqs = ClockDomain()
        self.cd_idelay    = ClockDomain()

        self.pll = pll = S7PLL(speedgrade=-2)
        self.comb += pll.reset.eq(self.rst)  # D26/A23 not confirmed on schematic (A23 is the PUDC_B strap): unused
        pll.register_clkin(platform.request("clk50"), 50e6)
        pll.create_clkout(self.cd_sys,       sys_clk_freq)
        pll.create_clkout(self.cd_sys4x,     4*sys_clk_freq)
        pll.create_clkout(self.cd_sys4x_dqs, 4*sys_clk_freq, phase=90)
        pll.create_clkout(self.cd_idelay,    200e6)
        platform.add_false_path_constraints(self.cd_sys.clk, pll.clkin)

        self.idelayctrl = S7IDELAYCTRL(self.cd_idelay)


class MemtestSoC(SoCCore):
    def __init__(self, sys_clk_freq=100e6):
        platform = Platform()
        self.crg = CRG(platform, sys_clk_freq)
        SoCCore.__init__(self, platform, sys_clk_freq,
            cpu_type            = None,
            integrated_rom_size = 0,
            integrated_sram_size= 0,
            with_uart           = False,
            with_timer          = False,
            ident               = "K7 Base C LiteDRAM memtest",
        )
        self.add_uartbone(uart_name="serial", baudrate=115200)
        self.ddrphy = s7ddrphy.K7DDRPHY(platform.request("ddram"),
            memtype      = "DDR3",
            nphases      = 4,
            sys_clk_freq = sys_clk_freq)
        self.add_sdram("sdram",
            phy       = self.ddrphy,
            module    = MT41K256M16(sys_clk_freq, "1:4"),
            with_bist = True,
            with_soc_interconnect = False,
        )


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--sys-clk-freq", type=float, default=100e6)
    p.add_argument("--output-dir", default="build")
    a = p.parse_args()
    soc = MemtestSoC(a.sys_clk_freq)
    b = Builder(soc, output_dir=a.output_dir, compile_software=False, compile_gateware=False,
                csr_csv=a.output_dir + "/csr.csv")
    b.build(run=False, build_name="k7ddr3")


if __name__ == "__main__":
    main()
