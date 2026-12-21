#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Realistic stall test: bridge as session user, continuous 3 s reads like face-auth,
# optional CPU load on all cores. usage: stall-load.sh <cycles> <load 0|1>  -> stalls
N=$1; LOAD=$2
B=/data/dev/surface-ir-howdy/install/libexec/ir-bridge; L=$(mktemp)
for c in $(seq $N); do
  $B 2>>$L & bp=$!
  for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
  lp=()
  if [ "$LOAD" = 1 ]; then for _ in $(seq $(nproc)); do timeout 4 sh -c 'while :; do :; done' & lp+=($!); done; fi
  timeout 4 v4l2-ctl -d /dev/video99 --stream-mmap --stream-count=90 --stream-to=/dev/null >/dev/null 2>&1
  for p in "${lp[@]}"; do kill $p 2>/dev/null; done; wait "${lp[@]}" 2>/dev/null
  pkill -TERM -P $bp 2>/dev/null; kill $bp 2>/dev/null; wait $bp 2>/dev/null
  sleep 1
done
grep -c stalled $L; rm -f $L
