#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Stalls per stream start: N runs of one bridge start + FRAMES continuous frames.
# After a stall the IPU modules are reloaded with ipu-load.sh <mode> (clean state).
# usage: start-test.sh <runs> <frames> <stock|diag> [isys params...]
# Prints each stall's frame position and a summary line.
N=$1; FRAMES=$2; MODE=$3; shift 3
B=/data/dev/surface-ir-howdy/install/libexec/ir-bridge
LOAD=/data/dev/surface-ir-howdy/scripts/ipu-load.sh
L=$(mktemp); stalls=0; pos=()
$LOAD "$MODE" "$@" >/dev/null 2>&1
for i in $(seq "$N"); do
    : > "$L"; $B 2>"$L" & bp=$!
    for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
    timeout $(( FRAMES / 25 + 10 )) v4l2-ctl -d /dev/video99 --stream-mmap --stream-count="$FRAMES" --stream-to=/dev/null >/dev/null 2>&1
    pkill -TERM -P $bp 2>/dev/null; kill $bp 2>/dev/null; wait $bp 2>/dev/null
    if grep -q stalled "$L"; then
        stalls=$((stalls+1)); pos+=("$(grep -m1 -oE 'after [0-9]+' "$L" | cut -d' ' -f2)")
        $LOAD "$MODE" "$@" >/dev/null 2>&1
    fi
    sleep 1
done
rm -f "$L"
echo "$MODE $*: $stalls stalls in $N runs x $FRAMES frames; stall at frame: ${pos[*]}"
