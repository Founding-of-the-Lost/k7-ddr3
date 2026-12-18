S=$(cd "$(dirname "$0")/../.." && pwd)   # repo root
D=/opt/mcpu-pcie-mcpu-x1-v1/build-deps
W=/opt/mcpu-ddr3-feas/build80
B=/root/.apio/packages/openxc7/bin
export PYTHONPATH=$D/migen:$D/litex:$S/litedram
python3 $S/gen.py --sys-clk-freq 80e6 --output-dir $W > /dev/null 2>&1 || echo genfail
cd $W/gateware
/root/.apio/packages/oss-cad-suite/bin/yosys -q -l k7ddr3.rpt k7ddr3.ys > /dev/null 2>&1; echo yosys $?
for s in 1 2 3; do
 ( $B/nextpnr-xilinx --json k7ddr3.json --xdc k7ddr3.xdc --chipdb /opt/mcpu-build/xc7k325tffg676.bin --fasm k7ddr3_s$s.fasm --freq 80 --timing-allow-fail --seed $s > nextpnr_s$s.log 2>&1; echo "seed $s rc=$?: $(grep "Max frequency for clock" nextpnr_s$s.log | tail -3 | tr '\n' ' ')" ) &
done
wait
grep "ODELAY_Y0.ODELAY_VALUE" k7ddr3_s1.fasm | sort | uniq -c | awk '{print $1, $3,$4,$5}' | sort | uniq -c
