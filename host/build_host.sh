#!/bin/bash
# Builds ddrinit.exe (Windows) in WSL: LiteX liblitedram sdram.c/accessors.c unmodified + UARTBone shim.
set -e
H=$(cd "$(dirname "$0")" && pwd)
SW=${LITEX_SW:-/opt/mcpu-pcie-mcpu-x1-v1/build-deps/litex/litex/soc/software}
GEN=${GEN:-/opt/mcpu-ddr3-v1/sys80/software/include}; EXE=${EXE:-ddrinit.exe}
rm -rf $H/gen; mkdir -p $H/shim/hw $H/gen/generated
# hw/common.h with the CPU nop-loop cdelay renamed away (host cdelay is a timed wait instead)
sed 's/static inline void cdelay(int i) {/static inline void cdelay_cpu_unused(int i) {/' $SW/include/hw/common.h > $H/shim/hw/common.h
cp $GEN/generated/*.h $H/gen/generated/
cd $H
rm -f $EXE
x86_64-w64-mingw32-gcc -O2 -std=gnu11 -Wall -Wno-unused-function -Wno-unused-variable -Wno-unused-but-set-variable \
  -DNOMINMAX -DCSR_ACCESSORS_DEFINED -DCONFIG_BIOS_NO_DELAYS -DCONFIG_CPU_NOP='"nop"' \
  -DMAIN_RAM_BASE=0x40000000UL -DMAIN_RAM_BASE_VA=0x40000000UL \
  -Ishim -Igen -I$SW -I$SW/libbase \
  ddrinit.c $SW/liblitedram/sdram.c $SW/liblitedram/accessors.c -o $EXE -static
ls -la $EXE
