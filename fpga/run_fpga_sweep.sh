#!/bin/bash
# run_fpga_sweep.sh -- FPGA sweep of GENERIC_MODE protocol images on Zybo.
# Per protocol: swap loader ROM (gen_fw_rom.py), RTL-sim pre-check of the
# exact harness+loopback (predicts milestones/signature), Vivado build,
# program + test_tt.tcl on hardware, compare FPGA signature vs sim.
# Usage: bash fpga/run_fpga_sweep.sh [proto ...]   (default: 25 expansion)
# Results appended to fpga/logs/fpga_sweep_2026-12-22.csv; per-proto logs
# in fpga/logs/sweep_<proto>_{sim,build,test}.log. Continues on failure.
# SPDX-License-Identifier: Apache-2.0
set -u
cd "$(dirname "$0")/.." || exit 1
export PATH=/home/prasadp4009/tools/xilinx/2026.1/Vivado/bin:/home/jarvis/asic/tools/oss-cad-suite/bin:$PATH
export XILINXD_LICENSE_FILE=/home/prasadp4009/licences/xilinx.lic
export LD_LIBRARY_PATH=/home/jarvis/lib/ncurses5/lib/x86_64-linux-gnu:${LD_LIBRARY_PATH:-}
PY=/home/jarvis/asic/venv/bin/python
CSV=fpga/logs/fpga_sweep_2026-12-22.csv
mkdir -p fpga/logs
[ -f "$CSV" ] || echo "proto,sim_pass,sim_fail,sim_ms,sim_sig,fpga_pass,fpga_fail,fpga_ms,fpga_sig,sig_match" > "$CSV"
PROTOS="${*:-nec rc5 dshot sent dht22 servo stepper quadrature wiegand hx711 modbus dali qspi i2s smbus hd44780 apa102 sdspi spiflash sbus crsf sport lora nrf24 cc1101}"
for p in $PROTOS; do
  echo "=== $p $(date +%H:%M:%S) ==="
  $PY fpga/gen_fw_rom.py "$p" > "fpga/logs/sweep_${p}_gen.log" 2>&1 || { echo "$p GEN FAIL"; echo "$p,GENFAIL,,,,,,,," >> "$CSV"; continue; }
  DEFS="-DGENERIC_MODE"
  [ "$p" = "dht22" ] && DEFS="-DGENERIC_MODE -DFABRIC_PEER_MODE -DDHT22_PEER_MODE"
  [ "$p" = "quadrature" ] && DEFS="-DGENERIC_MODE -DFABRIC_PEER_MODE -DQUADRATURE_PEER_MODE"
  iverilog -g2012 $DEFS -DNO_VCD -o /home/jarvis/tb_tt fpga/tb_emu_tt.v fpga/emu_tt_loader.v fpga/fabric_peers.v fpga/sram_emu.v src/tt_um_pemu.v src/tt_um_pemu_pe.v src/tt_um_pemu_host.v src/tt_um_pemu_observer.v 2> "fpga/logs/sweep_${p}_sim.log"
  timeout 600 vvp /home/jarvis/tb_tt >> "fpga/logs/sweep_${p}_sim.log" 2>&1
  sim_pass=$(grep -o "tt_pass=[01]" "fpga/logs/sweep_${p}_sim.log" | head -1 | cut -d= -f2)
  sim_fail=$(grep -o "fail_code=0x[0-9a-f]*" "fpga/logs/sweep_${p}_sim.log" | head -1 | cut -d= -f2)
  sim_ms=$(grep -o "milestones=0x[0-9a-fA-F]*" "fpga/logs/sweep_${p}_sim.log" | head -1 | cut -d= -f2)
  sim_sig=$(grep -o "signature=0x[0-9a-f]*" "fpga/logs/sweep_${p}_sim.log" | head -1 | cut -d= -f2)
  echo "$p sim: pass=$sim_pass fail=$sim_fail ms=$sim_ms sig=$sim_sig"
  vivado -mode batch -source fpga/build_tt.tcl -tclargs 50 "$p" > "fpga/logs/sweep_${p}_build.log" 2>&1
  if ! grep -q "INFO: TT build done" "fpga/logs/sweep_${p}_build.log"; then
    echo "$p BUILD FAIL"; echo "$p,$sim_pass,$sim_fail,$sim_ms,$sim_sig,BUILDFAIL,,,," >> "$CSV"; continue
  fi
  vivado -mode batch -source fpga/test_tt.tcl -tclargs 50 0 "$p" > "fpga/logs/sweep_${p}_test.log" 2>&1
  fpga_sig=$(grep -o "^signature=0x[0-9a-f]*" "fpga/logs/sweep_${p}_test.log" | head -1 | cut -d= -f2)
  fpga_ms=$(grep "^status=" "fpga/logs/sweep_${p}_test.log" | head -1 | grep -o "milestones=0x[0-9a-fA-F]*" | cut -d= -f2)
  fpga_fail=$(grep "^status=" "fpga/logs/sweep_${p}_test.log" | head -1 | grep -o "fail_code=0x[0-9a-fA-F]*" | cut -d= -f2)
  if grep -q "^PASS:" "fpga/logs/sweep_${p}_test.log"; then fpga_pass=1; else fpga_pass=0; fi
  match=no; [ "$fpga_sig" = "$sim_sig" ] && match=yes
  echo "$p fpga: pass=$fpga_pass fail=$fpga_fail ms=$fpga_ms sig=$fpga_sig match=$match"
  echo "$p,$sim_pass,$sim_fail,$sim_ms,$sim_sig,$fpga_pass,$fpga_fail,$fpga_ms,$fpga_sig,$match" >> "$CSV"
done
# restore committed loader ROM image (onewire, 132 words)
$PY fpga/gen_fw_rom.py onewire > fpga/logs/sweep_restore_gen.log 2>&1
echo "SWEEP DONE $(date +%H:%M:%S)"
cat "$CSV"
