#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# IR bridge: OV7251 (IPU4P raw Y10, 640x480, sideways) -> upright 8-bit GREY 480x640 on v4l2loopback.
# Env: IR_LOOPBACK (default /dev/video99), IR_EXPOSURE (default 600), IR_GAIN (default 32)
set -euo pipefail
OUT=${IR_LOOPBACK:-/dev/video99}
EXP=${IR_EXPOSURE:-600}; GAIN=${IR_GAIN:-32}
MD=/dev/media0
SD=$(media-ctl -d $MD -e 'ov7251 2-0060')
VD=$(media-ctl -d $MD -e 'Intel IPU6 ISYS Capture 8')
media-ctl -d $MD -l '"Intel IPU6 CSI2 1":1 -> "Intel IPU6 ISYS Capture 8":0[1]'
media-ctl -d $MD -V '"ov7251 2-0060":0 [fmt:Y10_1X10/640x480]'
media-ctl -d $MD -V '"Intel IPU6 CSI2 1":0 [fmt:Y10_1X10/640x480]'
media-ctl -d $MD -V '"Intel IPU6 CSI2 1":1 [fmt:Y10_1X10/640x480]'
v4l2-ctl -d "$SD" -c exposure=$EXP,analogue_gain=$GAIN
v4l2-ctl -d "$VD" --set-fmt-video=width=640,height=480,pixelformat='Y10 '
exec v4l2-ctl -d "$VD" --stream-mmap --stream-count=0 --stream-to=- 2>/dev/null \
  | ffmpeg -hide_banner -loglevel error -f rawvideo -pix_fmt gray10le -video_size 640x480 -framerate 30 -i - \
      -vf "transpose=2,format=gray" -f v4l2 "$OUT"
