#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Per-scan stall probability from a clean IPU: one 3 s continuous read per cycle,
# reload intel_ipu6_isys after any stall. usage: stall-clean.sh <cycles> <load 0|1>
N=$1; LOAD=$2; B=/data/dev/surface-ir-howdy/install/libexec/ir-bridge; hits=0
for c in $(seq $N); do
  L=$(mktemp); $B 2>$L & bp=$!
  for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
  lp=(); [ "$LOAD" = 1 ] && for _ in $(seq $(nproc)); do timeout 4 sh -c 'while :; do :; done' & lp+=($!); done
  timeout 4 v4l2-ctl -d /dev/video99 --stream-mmap --stream-count=90 --stream-to=/dev/null >/dev/null 2>&1
  for p in "${lp[@]}"; do kill $p 2>/dev/null; done; wait "${lp[@]}" 2>/dev/null
  pkill -TERM -P $bp 2>/dev/null; kill $bp 2>/dev/null; wait $bp 2>/dev/null
  s=$(grep -c stalled $L); if [ "$s" -gt 0 ]; then hits=$((hits+1))
    systemctl --user stop wireplumber; sudo -n rmmod intel_ipu6_isys && sudo -n modprobe intel_ipu6_isys; sleep 3; systemctl --user start wireplumber
  fi; echo "cycle $c: $s stall(s), pkg=$(( $(cat /sys/class/thermal/thermal_zone*/temp | sort -n | tail -1)/1000 ))C" >&2; rm -f $L; sleep 1
done
echo $hits
