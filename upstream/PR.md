# Pull request for RWS-HeNa93/sp7-camera-dkms

Branch `ir-camera` in /data/dev/surface-ir-howdy/upstream/sp7-camera-dkms
(one commit, also as pr/0001-*.patch).
Opened 2026-12-20 as https://github.com/RWS-HeNa93/sp7-camera-dkms/pull/2 (signed, Robert Hitzer).
Description corrected 2026-12-21 (0002 is needed, earlier reports credited).

---

**Title:** Infrared camera (OV7251): power, IR LED, PHY block 8 and stall fix

This makes the Windows Hello IR camera of the Surface Pro 7 usable: Y10 640x480 at 30 fps with the IR flood LED on. I use it for face unlock on login, lock screen and boot.

| Problem | Fix |
|---|---|
| Sensor probes with -110: int3472 offers `avdd`, the driver asks for `vdda` | `ov7251` falls back to `avdd` (source/sensors/ov7251-sp7.patch) |
| Stream starts, but no frame ever arrives | 0001: configure PHY building block 8, which feeds the IR port (CSI-2 port 1); 0002: receiver timing for that port |
| IR LED stays dark | `ov7251` enables the STROBE pad at stream on (parameters `ir_led`, `ir_led_pattern`) |
| Stream wedges now and then: EOF, then no answer from the firmware | 0004: keep the ISYS LTR on IPU4P while streaming |

0002 writes the data-lane settle ticks to the shifted register location for combo ports without a DMI quirk. I only tested it together with 0001, but [tests on another Surface Pro 7](https://github.com/linux-surface/linux-surface/discussions/1353#discussioncomment-19188496) show that it is needed: the IR camera had 10 of 10 clean starts with the shifted layout and 1 of 10 without. 0003 shortens the firmware stop/close timeouts, so that a wedged stream recovers in about 1 s instead of 4 s.

PHY block 8 and the shifted timing were already reported in [linux-surface discussion #1353](https://github.com/linux-surface/linux-surface/discussions/1353) before this PR, by loafecho and JValdivia23. The stall is known there too, with a 100 us CPU latency limit as the workaround. 0004 is a different fix for it.

**The stall (0004).** The RFC skips `set_iwake_ltrdid()` on IPU4P, but the fabric control register (buttress 0x68) exists there with the IPU6 layout. Without it the package reaches PC3 between frames, the CSI-2 receiver FIFO overflows and the firmware stops answering. In a 40 minute test that alternated the two settings, the LTR gave 0 stalls in 28800 frames. Without it there were 96 stalls, and none of the 16 segments completed. The patch has the details.

libcamera lists the OV7251, but its software ISP cannot process monochrome RAW10, so apps cannot use it; it is read with V4L2. `regenerate.sh` applies the four patches after the RFC series and adds ov7251: `RESULT: IDENTICAL to dkms/`.

Tested on a Surface Pro 7 (1866), Fedora 45, linux-surface 7.3.9 and 7.3.6, Secure Boot on. The front and rear cameras were re-tested. The patches were developed with an AI assistant (Claude), and I tested every change on my device.

---

# Note for Ruslan Bay (IPU4P RFC v2 series, ruslanbay/ipu4-drivers)

Sent by mail; the text is in ruslan-mail.txt.

Subject: IPU4P: PHY building block 8 and LTR (Surface Pro 7 IR camera)

Hi Ruslan,

thanks for the IPU4P series. Getting the Surface Pro 7 IR camera to work
turned up two findings. The camera is an OV7251 on ISYS CSI-2 port 1
(firmware source 6, 1 lane). Patches are attached.

1. ipu4p_isys_phy_setup() configures PHY building blocks 4, 6, 10, 12 and
   14, but not 8, which feeds that port. The stream starts, but no frame
   arrives. Block 8 with { 8, 13, 32, 0 } (D-PHY Table B) and AFE_CONFIG
   0x44104015 fixes it, and front and rear are unaffected (0001).

2. v2-0007 makes set_iwake_ltrdid() return early on IPU4P. But buttress
   0x68 exists there with the IPU6 layout: it reads 0x0bff17ff
   (LTR_ISYS_OFF) while idle, and LTR_ISYS_ON written there takes effect.
   - Without it the package reaches PC3 between frames, the CSI-2
     receiver FIFO overflows, and the firmware stops answering for the
     stream: EOF, no PIN_DATA_READY, stop/close time out.
   - 0004 writes LTR_ISYS_ON/OFF on IPU4P and skips the iwake values,
     since IPU4P has no watermark logic.
   - In an alternating 40 minute test there were 0 stalls in 28800 frames
     with it, and 96 stalls without it.
   - Other IPU4P sensors may be affected too. The IR camera shows it most
     because of its long vertical blanking.

0002 (settle ticks for combo ports without a DMI quirk) and 0003 (shorter
stop/close timeouts) are minor.

Tested on a Surface Pro 7 (1866) with linux-surface 7.3.9. The patches
were developed with an AI assistant (Claude); every change was tested on
the device.
