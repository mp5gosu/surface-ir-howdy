#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Stall rate under one OV7251 register condition, from a clean IPU every time.
# usage: stall-rate.sh <seconds> <label> [REG=VAL ...]
# The bridge streams continuously; REG=VAL are written over I2C after every
# (re)start. On a stall the bridge is stopped and intel_ipu6_isys reloaded
# (optionally with dyndbg: STALL_DYNDBG=1; diag build: STALL_DIAG=1 [STALL_DIAG_PARAMS=...]),
# then streaming resumes.
# Prints: label, streaming seconds, stalls, stalls per streaming minute.
DUR=$1; LABEL=$2; shift 2; REGS=("$@")
B=/data/dev/surface-ir-howdy/install/libexec/ir-bridge
L=$(mktemp); stream_s=0; stalls=0; end=$(( $(date +%s) + DUR ))
wr() { sudo -n i2ctransfer -f -y 2 w3@0x60 $(printf '0x%02x 0x%02x' $(( $1>>8 )) $(( $1&255 ))) $2; }
reload() {
    systemctl --user stop wireplumber
    sudo -n rmmod intel_ipu6_isys
    if [ -n "${STALL_DIAG:-}" ]; then   # diag build: keep diag intel-ipu6, reinsert diag isys
        sudo -n insmod /var/lib/dkms/${DIAG_PKG:-sp7-ipu4p-diag}/${DIAG_VER:-0.2}/$(uname -r)/x86_64/module/intel-ipu6-isys.ko.xz \
            ${STALL_DYNDBG:+dyndbg=+p} ${STALL_DIAG_PARAMS:-}
    else
        sudo -n modprobe intel_ipu6_isys ${STALL_DYNDBG:+dyndbg=+p}
    fi
    sleep 3; systemctl --user start wireplumber; sleep 1
}
reload
while [ "$(date +%s)" -lt "$end" ]; do
    : > "$L"; $B 2>"$L" & bp=$!
    for _ in $(seq 50); do v4l2-ctl -d /dev/video99 --get-fmt-video 2>/dev/null | grep -q GREY && break; sleep 0.1; done
    sleep 0.3
    for rv in "${REGS[@]}"; do wr "${rv%%=*}" "${rv##*=}" || echo "write $rv failed" >&2; done
    v4l2-ctl -d /dev/video99 --stream-mmap --stream-count=0 --stream-to=/dev/null >/dev/null 2>&1 & rp=$!
    t0=$(date +%s)
    while [ "$(date +%s)" -lt "$end" ] && ! grep -q stalled "$L" && kill -0 $bp 2>/dev/null; do sleep 0.5; done
    stream_s=$(( stream_s + $(date +%s) - t0 ))
    kill $rp 2>/dev/null; pkill -TERM -P $bp 2>/dev/null; kill $bp 2>/dev/null; wait $bp $rp 2>/dev/null
    if grep -q stalled "$L"; then stalls=$((stalls+1)); reload; fi
done
rm -f "$L"
awk -v l="$LABEL" -v s=$stream_s -v n=$stalls 'BEGIN{printf "%-34s %5ds  %3d stalls  %.2f/min\n", l, s, n, (s>0? n*60/s : 0)}'
