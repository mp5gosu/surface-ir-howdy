#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# A/B stall test running the bridge directly as the session user (uaccess ACLs).
# usage: stall-ab.sh <cycles> <buffers> <pipe_bytes|0>   -> prints number of stalls
N=$1; export IR_BRIDGE_BUFFERS=$2 IR_BRIDGE_PIPE=$3
B=/data/dev/surface-ir-howdy/install/libexec/ir-bridge; L=$(mktemp); stalls=0
for c in $(seq $N); do
  $B 2>>$L & bp=$!
  for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
  for r in $(seq 12); do
    timeout 3 v4l2-ctl -d /dev/video99 --stream-mmap --stream-count=2 --stream-to=/dev/null >/dev/null 2>&1
    sleep 0.4
  done
  pkill -TERM -P $bp 2>/dev/null; kill $bp 2>/dev/null; wait $bp 2>/dev/null
  sleep 1
done
grep -c stalled $L; grep -v stalled $L | sort | uniq -c | head -3; rm -f $L
