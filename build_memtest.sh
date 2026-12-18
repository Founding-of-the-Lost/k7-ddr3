#!/bin/bash
# DDR3 memtest image (LiteDRAM K7DDRPHY + BIST + UARTBone, no CPU), open flow. Run in WSL as root.
# usage: build_memtest.sh [SYS_MHZ=80] [SEEDS="1 2 3"]
set -e
MHZ=${1:-80}; SEEDS=${2:-"1 2 3"}
S=$(cd "$(dirname "$0")" && pwd)   # repo root
D=${LITEX_DEPS:-/opt/mcpu-pcie-mcpu-x1-v1/build-deps}   # contains migen/ and litex/
L=${LITEDRAM:-/opt/mcpu-ddr3-deps/litedram}
W=/opt/mcpu-ddr3-v1/sys${MHZ}
B=/root/.apio/packages/openxc7/bin; DB=/opt/mcpu-toolchain-source/prjxray-db/kintex7
[ -d $L ] || { echo "LiteDRAM not found at $L: clone enjoy-digital/litedram there (see README) or set LITEDRAM"; exit 1; }
echo "litedram $(cd $L && git rev-parse --short HEAD)"
export PYTHONPATH=$D/migen:$D/litex:$L
rm -rf $W; mkdir -p $W
python3 $S/gen.py --sys-clk-freq ${MHZ}e6 --output-dir $W > $W/gen.log 2>&1 || { tail $W/gen.log; exit 1; }
cd $W/gateware
/root/.apio/packages/oss-cad-suite/bin/yosys -q -l k7ddr3.rpt k7ddr3.ys > /dev/null 2>&1; echo "yosys rc=$?"
P=""
for s in $SEEDS; do
  ( $B/nextpnr-xilinx --json k7ddr3.json --xdc k7ddr3.xdc --chipdb /opt/mcpu-build/xc7k325tffg676.bin --fasm s$s.fasm --freq $MHZ --seed $s > pnr_s$s.log 2>&1; echo $? > s$s.rc ) &
done; wait
for s in $SEEDS; do
  f=$(grep "Max frequency for clock  '[a-z]*_clkout_buf0'" pnr_s$s.log | tail -1 | sed -E 's/.*: ([0-9.]+) MHz.*/\1/')
  echo "seed $s rc=$(cat s$s.rc) sys_clk ${f:-?} MHz"
  [ -z "$P" ] && [ "$(cat s$s.rc)" = 0 ] && [ -n "$f" ] && awk "BEGIN{exit !($f >= $MHZ)}" && P=$s
done
[ -n "$P" ] || { echo NO_SEED_MET_TIMING; exit 2; }
echo "using seed $P"
# nextpnr-xilinx 0eae9fbb writes the SSTL135 internal VREF (0.675 V) for any SSTL input bank; SSTL15 needs 0.75 V.
sed 's/\.VREF\.V_675_MV$/.VREF.V_750_MV/' s$P.fasm > final.fasm
echo "VREF features: $(grep -c 'VREF.V_' final.fasm) ($(grep 'VREF.V_' final.fasm | sed 's/.*\.VREF\.//' | sort | uniq -c | tr '\n' ' '))"
$B/fasm2frames --db-root $DB --part xc7k325tffg676-1 final.fasm final.frames
$B/xc7frames2bit --part_file $DB/xc7k325tffg676-1/part.yaml --part_name xc7k325tffg676-2 --frm_file final.frames --output_file memtest-${MHZ}.bit
sha256sum memtest-${MHZ}.bit; cp memtest-${MHZ}.bit k7ddr3.xdc final.fasm ../csr.csv $S/results/ 2>/dev/null || cp memtest-${MHZ}.bit k7ddr3.xdc final.fasm $S/results/
ls $W
