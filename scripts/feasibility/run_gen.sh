set -e
S=$(cd "$(dirname "$0")/../.." && pwd)   # repo root
D=/opt/mcpu-pcie-mcpu-x1-v1/build-deps
W=/opt/mcpu-ddr3-feas
mkdir -p $W
export PYTHONPATH=$D/migen:$D/litex:$S/litedram
cd $W
python3 $S/gen.py --output-dir $W/build 2>&1 | tail -30
ls $W/build/gateware
cat $W/build/gateware/build_k7ddr3.sh
cat $W/build/gateware/k7ddr3.ys 2>/dev/null
