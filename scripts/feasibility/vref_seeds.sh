W=/opt/mcpu-ddr3-feas/build/gateware
B=/root/.apio/packages/openxc7/bin
DB=/opt/mcpu-toolchain-source/prjxray-db/kintex7
cd $W
# Workaround: nextpnr hard-codes VREF.V_675_MV (SSTL135) for any SSTL input bank; SSTL15 needs 750 mV.
sed 's/VREF\.V_675_MV/VREF.V_750_MV/' k7ddr3.fasm > k7ddr3_vref750.fasm
grep VREF k7ddr3_vref750.fasm
$B/fasm2frames --part xc7k325tffg676-1 --db-root $DB k7ddr3_vref750.fasm > k7ddr3_vref750.frames && \
$B/xc7frames2bit --part_file $DB/xc7k325tffg676-1/part.yaml --part_name xc7k325tffg676-1 --frm_file k7ddr3_vref750.frames --output_file k7ddr3_vref750.bit && echo "vref750 bit OK"
cmp -l k7ddr3.bit k7ddr3_vref750.bit | wc -l
for s in 2 3 4; do
 ( $B/nextpnr-xilinx --json k7ddr3.json --xdc k7ddr3.xdc --chipdb /opt/mcpu-build/xc7k325tffg676.bin --freq 100 --timing-allow-fail --seed $s > nextpnr_s$s.log 2>&1; echo "seed $s: $(grep "Max frequency for clock  'crg_clkout_buf0'" nextpnr_s$s.log | tail -1)" ) &
done
wait
