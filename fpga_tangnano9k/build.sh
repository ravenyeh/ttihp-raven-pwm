#!/bin/sh
# 需要 OSS CAD Suite
set -e
yosys -p "read_verilog top.v ../src/tt_um_raven_pwm.v; synth_gowin -top top -json top.json"
nextpnr-himbaechel --device GW1NR-LV9QN88PC6/I5 --vopt family=GW1N-9C --vopt cst=tangnano9k.cst --json top.json --freq 27 --write pnr.json
gowin_pack -d GW1N-9C -o raven_pwm_tangnano9k.fs pnr.json
# 燒錄：openFPGALoader -b tangnano9k raven_pwm_tangnano9k.fs   （加 -f 可斷電保存）
