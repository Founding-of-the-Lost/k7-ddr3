# Load the DDR3 memtest bitstream into FPGA configuration SRAM over JTAG. No flash access.
# Side effect: the v37 PCIe endpoint disappears until reload-from-flash.tcl + a PC restart.
# usage: vivado -mode batch -nojournal -source load-memtest-sram.tcl -tclargs <memtest.bit>
set bit [lindex $argv 0]
if {![file exists $bit]} {error "bitstream not found: $bit"}
open_hw_manager
if {[catch {connect_hw_server -url localhost:3121}]} { connect_hw_server }
set t [get_hw_targets -quiet *Digilent/REPLACE_WITH_YOUR_CABLE_SERIAL]
if {[llength $t] != 1} {error "Expected reviewed target"}
current_hw_target [lindex $t 0]
set_property PARAM.FREQUENCY 6000000 [current_hw_target]
open_hw_target
set dev [lindex [get_hw_devices xc7k325t_0] 0]
current_hw_device $dev
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE {} $dev
program_hw_devices $dev
refresh_hw_device $dev
puts "MEMTEST_SRAM_LOAD DONE=[get_property REGISTER.CONFIG_STATUS.BIT14_DONE_PIN $dev] CRC_ERROR=[get_property REGISTER.CONFIG_STATUS.BIT00_CRC_ERROR $dev]"
close_hw_target
exit
