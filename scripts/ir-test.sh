#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Usage: ir-test.sh <label> [ov7251 module args...]
# Reloads ov7251 + test isys, captures 15 IR frames and prints brightness stats.
set -u
LABEL=$1; shift
OUT=${IR_OUT:-/tmp/ir-test}/$LABEL
ISYS=/var/lib/dkms/sp7-ipu4p-irtest/0.2/$(uname -r)/x86_64/module/intel-ipu6-isys.ko.xz
OV=/var/lib/dkms/ov7251-surface/0.2/$(uname -r)/x86_64/module/ov7251.ko.xz
mkdir -p "$OUT"; find "$OUT" -maxdepth 1 -name 'f-*.raw' -delete
sudo -n rmmod intel_ipu6_isys 2>/dev/null; sudo -n rmmod ov7251 2>/dev/null
sudo -n insmod "$OV" "$@" || exit 1
sudo -n insmod "$ISYS" || exit 1
sleep 3
timeout -s INT 10 cam -c '\_SB_.PCI0.I2C3.CAM3' --capture=15 -s role=raw --file="$OUT/f-#.raw" > "$OUT/cam.log" 2>&1
python3 -I - "$OUT" "$LABEL" <<'PY'
import sys,glob,array
d,label=sys.argv[1:3]
fs=sorted(glob.glob(d+'/f-*.raw'))
if not fs: print(label,'NO FRAMES'); sys.exit()
res=[]
for f in fs[-5:]:
    a=array.array('H'); a.frombytes(open(f,'rb').read())
    s=[a[r*640+c] for r in range(100,400,4) for c in range(0,200,4)]
    res.append((sum(a)/len(a), sum(s)/len(s)))
print(f"{label:10s} frames={len(fs)} mean={[round(x[0]) for x in res]} near={[round(x[1]) for x in res]}")
PY
v4l2-ctl -d "$(media-ctl -d /dev/media0 -e 'ov7251 2-0060' 2>/dev/null || true)" -C exposure,analogue_gain 2>/dev/null | tr '\n' ' '; echo
