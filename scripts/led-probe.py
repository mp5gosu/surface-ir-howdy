#!/usr/bin/python3 -I
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
"""Measure the IR LED contribution while the bridge streams to /dev/video99.

usage: led-probe.py [REG=VAL ...]      e.g. led-probe.py 0x3b81=0xa5 0x3b90=0x02

Writes the given OV7251 registers (16-bit address, 8-bit value) over I2C,
waits a few frames, grabs 24 frames and prints the mean brightness of even and
odd frames. With strobe pattern 0xa5 the LED fires every other frame, so
|even - odd| is the LED's share of the image.
"""
import subprocess, sys, time

import numpy as np

W, H, N = 480, 640, 24  # bridge output is rotated: 480 wide, 640 high


def wr(reg, val):
    subprocess.run(["sudo", "-n", "i2ctransfer", "-f", "-y", "2",
                    f"w3@0x60", hex(reg >> 8), hex(reg & 0xff), hex(val)], check=True)


def rd(reg, n=1):
    out = subprocess.run(["sudo", "-n", "i2ctransfer", "-f", "-y", "2",
                          f"w2@0x60", hex(reg >> 8), hex(reg & 0xff), f"r{n}"],
                         check=True, capture_output=True, text=True).stdout.split()
    return [int(x, 16) for x in out]


def grab():
    raw = subprocess.run(["v4l2-ctl", "-d", "/dev/video99", "--stream-mmap",
                          f"--stream-count={N}", "--stream-to=-"],
                         check=True, capture_output=True, timeout=15).stdout
    f = np.frombuffer(raw[: N * W * H], np.uint8).reshape(-1, H, W)
    return f.reshape(len(f), -1).mean(axis=1)


writes = [(int(r, 0), int(v, 0)) for r, v in (a.split("=") for a in sys.argv[1:])]
for attempt in range(4):
    try:
        for r, v in writes:
            wr(r, v)
        time.sleep(0.4)
        m = grab()
        # a stream restart (stall recovery) powers the sensor up again and drops the writes
        if all(rd(r)[0] == v for r, v in writes) and len(m) == N:
            break
    except (subprocess.CalledProcessError, subprocess.TimeoutExpired, ValueError):
        pass
    time.sleep(1.5)
else:
    print(f"FAILED  {' '.join(sys.argv[1:])}")
    sys.exit(1)
even, odd = m[0::2].mean(), m[1::2].mean()
print(f"even {even:6.1f}  odd {odd:6.1f}  led {abs(even - odd):5.1f}  "
      f"spread {m.std():4.1f}  {' '.join(sys.argv[1:])}")
