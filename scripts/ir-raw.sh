#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Usage: ir-raw.sh <outfile.raw> [frames] [exposure] [gain]
# Raw Y10 capture from the OV7251 via media-ctl/v4l2-ctl (no libcamera, fixed exposure).
OUT=$1; N=${2:-10}; EXP=${3:-400}; GAIN=${4:-64}
MD=/dev/media0
SD=$(media-ctl -d $MD -e 'ov7251 2-0060')
VD=$(media-ctl -d $MD -e 'Intel IPU6 ISYS Capture 8')
media-ctl -d $MD -l '"Intel IPU6 CSI2 1":1 -> "Intel IPU6 ISYS Capture 8":0[1]' || exit 1
media-ctl -d $MD -V '"ov7251 2-0060":0 [fmt:Y10_1X10/640x480]' || exit 1
media-ctl -d $MD -V '"Intel IPU6 CSI2 1":0 [fmt:Y10_1X10/640x480]' || exit 1
media-ctl -d $MD -V '"Intel IPU6 CSI2 1":1 [fmt:Y10_1X10/640x480]' || exit 1
v4l2-ctl -d $SD -c exposure=$EXP,analogue_gain=$GAIN || exit 1
v4l2-ctl -d $VD --set-fmt-video=width=640,height=480,pixelformat='Y10 ' || exit 1
timeout 15 v4l2-ctl -d $VD --stream-mmap --stream-count=$N --stream-to="$OUT" 2>&1 | tail -2
