# Synth + P&R + FASM + bitstream for the generated LiteDRAM memtest SoC.
W=/opt/mcpu-ddr3-feas/build/gateware
B=/root/.apio/packages/openxc7/bin
Y=/root/.apio/packages/oss-cad-suite/bin/yosys
DB=/opt/mcpu-toolchain-source/prjxray-db/kintex7
cd $W
grep -v "^$" k7ddr3.xdc | grep -c . ; grep -i "clock\|IDELAY\|IOSTANDARD.*\(clk50\|serial\)" k7ddr3.xdc | head
SECONDS=0
$Y -q -l k7ddr3.rpt k7ddr3.ys > yosys.out 2>&1; echo "yosys rc=$? t=${SECONDS}s"
grep -A80 "Printing statistics" k7ddr3.rpt | grep -E "^\s+[0-9]+ .*(SERDES|DELAY|IDELAYCTRL|BUF|PLL|MMCM|LUT|FD|RAM)" | tail -40
SECONDS=0
$B/nextpnr-xilinx --json k7ddr3.json --xdc k7ddr3.xdc --fasm k7ddr3.fasm --chipdb /opt/mcpu-build/xc7k325tffg676.bin --write k7ddr3_routed.json --freq 100 --timing-allow-fail --seed 1 > nextpnr.log 2>&1; echo "nextpnr rc=$? t=${SECONDS}s"
grep -iE "error|warning" nextpnr.log | sort | uniq -c | sort -rn | head -30
grep -E "Max frequency|Info: Device utilisation" -A0 nextpnr.log | tail -12
sed -n '/Device utilisation/,/^$/p' nextpnr.log | head -60
[ -f k7ddr3.fasm ] || exit 1
$B/fasm2frames --part xc7k325tffg676-1 --db-root $DB k7ddr3.fasm > k7ddr3.frames 2> fasm2frames.err; echo "fasm2frames rc=$?"; tail -5 fasm2frames.err
$B/xc7frames2bit --part_file $DB/xc7k325tffg676-1/part.yaml --part_name xc7k325tffg676-1 --frm_file k7ddr3.frames --output_file k7ddr3.bit; echo "frames2bit rc=$?"; ls -la k7ddr3.bit
