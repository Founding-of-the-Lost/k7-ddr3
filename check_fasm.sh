W=/opt/mcpu-ddr3-feas/build/gateware
cd $W
echo "== feature classes in IOI/IOB tiles"
grep -E "^(RIOI|RIOB18)" k7ddr3.fasm | sed -E 's/^[A-Z0-9_]+_X[0-9]+Y[0-9]+\.//; s/\[[0-9]+\]//g' | sort | uniq -c | sort -rn | head -70
echo "== IDELAYCTRL / HCLK_IOI"
grep -E "IDELAYCTRL|HCLK_IOI" k7ddr3.fasm | sed -E 's/_X[0-9]+Y[0-9]+//' | sort | uniq -c | head -20
echo "== sample one DQ IOI tile (AF14)"
grep -n "" /dev/null
echo "== critical path"
grep -n "Critical path report for clock 'crg_clkout_buf0'" -A60 nextpnr.log | tail -62 | head -70
