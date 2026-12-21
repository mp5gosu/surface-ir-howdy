#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Final A/B of the buttress LTR fix without module reloads (no WirePlumber restarts):
# the diag build (ipu4p_ltr live parameter) must already be loaded. Rounds alternate
# ipu4p_ltr=1 (as driver 1.3) and ipu4p_ltr=0 (control, as 1.2), FRAMES frames each,
# one bridge start per arm. The bridge restarts a stalled stream itself.
# usage: final-ab.sh <minutes> <frames per arm>
MIN=$1; FRAMES=$2
B=/data/dev/surface-ir-howdy/install/libexec/ir-bridge
P=/sys/module/intel_ipu6_isys/parameters
RT=/sys/bus/auxiliary/devices/intel_ipu6.isys.40/power/runtime_status
L=$(mktemp); end=$(( $(date +%s) + MIN*60 ))
declare -A fr st ru
wait_suspended() { for _ in $(seq 100); do [ "$(cat $RT)" = suspended ] && return 0; sleep 0.1; done; return 1; }
arm() {
    wait_suspended || echo "warning: isys not suspended before ltr=$1" >&2
    echo "$1" | sudo -n tee $P/ipu4p_ltr >/dev/null
    : > "$L"; $B 2>"$L" & bp=$!
    for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
    timeout $(( FRAMES / 25 + 20 )) v4l2-ctl -d /dev/video99 --stream-mmap --stream-count="$FRAMES" --stream-to=/dev/null >/dev/null 2>&1
    rc=$?
    pkill -TERM -P $bp 2>/dev/null; kill $bp 2>/dev/null; wait $bp 2>/dev/null
    s=$(grep -c stalled "$L")
    st[$1]=$(( ${st[$1]:-0} + s )); ru[$1]=$(( ${ru[$1]:-0} + 1 ))
    [ $rc -eq 0 ] && fr[$1]=$(( ${fr[$1]:-0} + FRAMES ))
    echo "$(date +%T) ltr=$1 rc=$rc stalls=$s"
    sleep 2
}
while [ "$(date +%s)" -lt "$end" ]; do arm 1; arm 0; done
wait_suspended
echo 0 | sudo -n tee $P/ipu4p_ltr >/dev/null
rm -f "$L"
for a in 1 0; do echo "SUMMARY ltr=$a: ${ru[$a]} runs, ${fr[$a]:-0} frames completed, ${st[$a]:-0} stalls"; done
