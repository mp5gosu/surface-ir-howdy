#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Stress test for sporadic IPU4P IR stream stalls: N bridge start/read/stop cycles.
N=${1:-40}; OUT=${2:-/tmp/stall-stress.log}
mkdir -p "$(dirname "$OUT")"; : > "$OUT"
for c in $(seq $N); do
  T=$(date '+%Y-%m-%d %H:%M:%S')
  sudo -n systemctl start ir-bridge.service
  for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
  ok=0
  for r in $(seq 12); do   # face-enroll-like: open, grab 2 frames, close, pause
    timeout 3 v4l2-ctl -d /dev/video99 --stream-mmap --stream-count=2 --stream-to=/dev/null >/dev/null 2>&1 && ok=$((ok+1))
    sleep 0.4
  done
  sudo -n systemctl stop ir-bridge.service
  st=$(sudo -n journalctl -u ir-bridge.service --since "$T" --no-pager | grep -c 'stalled\|ended')
  echo "cycle $c: reads_ok=$ok/12 watchdog_restarts=$st" | tee -a "$OUT"
  sleep 1
done
