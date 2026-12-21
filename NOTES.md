# Surface Pro 7: IR camera (ov7251 / INT347E) for face unlock

Working log in chronological order. Later entries correct earlier ones: the first
explanations of the stream stalls (IR LED, CPU load) turned out to be wrong, the cause is
under "Stall debugging, session 2026-12-20". For an overview and installation see
[README.md](README.md).

## Starting point (2026-12-19)
- Kernel 7.3.9-1.surface.fc45, IPU4P via DKMS `sp7-ipu4p/rfcv2` (~/sp7-camera-dkms, RWS-HeNa93)
- Front (ov5693) and rear (ov8865) work through libcamera 0.7.2 / PipeWire
- ov7251: in-tree module, probe fails with -110 (I2C timeout)
- Cause: int3472-discrete registers the supply as `avdd`, ov7251 asks for `vdda/vddd/vdddo` → dummy regulator, the sensor stays off

## Research
- vdda fix: patch "int3472: map the ov7251 power enable GPIO to vdda" (D. Manresa, v2 2026-08-31, Reviewed-by Hans de Goede), not merged
  Also in linux-surface PR #2252 (open, for SP7+/IPU6)
- IR LED: strobe output of the sensor, 0x3005=0x08, 0x3b81=0xff at stream start (PR #2252)
- libcamera needs V4L2_CID_ANALOGUE_GAIN in ov7251 (patch by D. Scally)
- SP7/IPU4P: paicheck/surfacepro7-camera-ir has a patched ov7251 driver, but no evidence that it streams
  csrong99/sp7-pro-ipu4-camera: IR "does not work (CSI-2 D-PHY sync errors)"
- Model for the Howdy pipeline: brrrassica/surface-howdy (IPU3): Y10 → GREY → ffmpeg → v4l2loopback → Howdy

## Plan
1. Rebuild ov7251 as a DKMS module with vdda fallback, ANALOGUE_GAIN and strobe
2. Probe ok? → media-ctl graph, get a raw image through the IPU4P pipeline (risk: D-PHY sync)
3. Bridge to v4l2loopback, then Howdy (COPR) + PAM, for the login only

## Result 2026-12-19: the IR camera delivers images
1. ov7251 (DKMS `ov7251-surface/0.2`, ov7251-dkms/): fallback vdda→avdd, V4L2_CID_ANALOGUE_GAIN,
   IR LED via strobe (0x3005=0x08, 0x3b81=ir_led_pattern, default 0xff), parameter extra_regs for experiments.
   → The sensor starts ("OV7251 revision 7 detected").
2. ISYS (DKMS `sp7-ipu4p-irtest/0.2`, ipu4p-irtest/, patch ipu4p-combo-timing.patch):
   - **Cause of "no frames": PHY building block 8 (IR port, FW source 6) was never configured.**
     Fix: BB8 cphy crc=13, dphy drc=32, AFE=0x44104015 (values from paicheck "D-PHY Table B").
   - Combo port timing: shifted register layout, data_ticks 1227 @ 0x3c (combo_mode=1).
   → 30 fps, 640x480 Y10, no CSI errors; front/rear keep working.
   - Only loaded with insmod, NOT installed (the original sp7-ipu4p/rfcv2 stays the boot default).
3. The IR LED fires (pattern 0xa5: frames alternate 102/125), moderate effect in room light at 1–2 m.
4. The image is rotated by 90° (sensor mounted sideways).
5. libcamera: the camera is detected, raw (R10) works with `cam`, GStreamer libcamerasrc cannot do R10 → Howdy bridge directly via V4L2 (scripts/ir-raw.sh).

## Open
- Make the ISYS fix permanent (replace sp7-ipu4p, or a patch for the sp7-camera-dkms repo)
- Bridge: v4l2-ctl Y10 → 8 bit + rotation → v4l2loopback (not in the Fedora repos, DKMS from source)
- Howdy (COPR) + YuNet detector (dlib finds nothing in IR images, according to brrrassica), PAM only after asking
- Hide ov7251 in WirePlumber

## Status 2026-12-19, evening: face unlock active
- IPU fix permanent: DKMS `sp7-ipu4p-ir/1.0` (replaces sp7-ipu4p/rfcv2), v4l2loopback 0.15.4 (DKMS, /dev/video99 "IR Camera")
- authFace (pfalkingham, glibc build) in /usr/local/bin, models in /usr/local/share/face-auth, config /etc/face-auth.toml
- Bridge: /usr/local/libexec/ir-face/ir-bridge (Python, non-blocking, watchdog for IPU stalls), ir-bridge.service on demand
- Root helper ir-face.socket/ir-face@.service (SO_PEERCRED, own account only), PAM client ir-face-pam
- PAM: /etc/pam.d/kde (lock screen), /etc/pam.d/plasmalogin (copy of the vendor file!) – backups *.ir-face.bak
- Install/uninstall: install.sh [--pam], uninstall.sh; enrol: pkexec ir-face-enroll <user>
- Recognition 0.6 s, negative test ok
- Open: sporadic IPU stall of the IR stream (2x while enrolling), hiding in WirePlumber has no effect,
  plasmalogin vendor updates are not picked up because of the /etc copy, ISYS debug (IR-EXP dev_info) still in

## IPU stalls: cause found (2026-12-19)
- Symptom: EOF of frame N arrives, but never PIN_DATA_READY; then SOF N+1 and silence.
  No CSI error at the moment of the stall. Stopping then runs into 2+2 s of FW timeouts.
- Stress test (scripts/stall-ab.sh, 40 cycles start/read/stop, debug as amplifier):
  - 3 buffers, exposure 600: 10 stalls; 8 buffers + 1 MB pipe: 6 (buffer shortage ruled out,
    all 8 buffers were in the FW at every stall)
  - IR LED off (ov7251 ir_led=0): 0
  - LED on, exposure 150 + gain 512 (same brightness): 0
- Cause: the LED strobe (duration = exposure) overlaps the readout; the current pulse
  apparently disturbs the transfer so that the FW does not finish the frame.
- Fix: ir-bridge defaults EXP=150, GAIN=512 (override with IR_EXPOSURE/IR_GAIN),
  plus 8 buffers and a 1 MB pipe. The watchdog stays as a safety net.
- CORRECTION after real use on the lock screen: with 150/512 face-auth no longer recognises
  the face (noise) AND there were 4 stalls in 44 s with face-auth reading continuously (high CPU load).
  The stress test (2-frame reads only) did not reproduce that load. -> back to 600/128.
  New hypothesis: stalls correlate with CPU load (debug output, face-auth, enrolling).
- More measurements: CPU load and temperature (up to 77 °C) have no influence. Stall = rare
  random event per frame (~1/1000–3000, 2 min continuous run: 1 stall after 1012 frames),
  only with the IR LED. After many stalls the IPU stays prone to them until intel_ipu6_isys
  is reloaded.
- Way 1 (recovery instead of cause), implemented:
  - sp7-ipu4p-ir 1.1: parameters stop_timeout_ms=600 / close_timeout_ms=300 instead of 2 s
    (healthy stop ~240 ms, close ~1 ms) -> a stall costs ~1 s instead of ~4 s.
  - ir-bridge writes the stall count to /run/ir-bridge.stalls and logs the recovery time.
  - ir-face-helper: from 2 stalls in one bridge run (or if the bridge does not start), after the
    answer to PAM: briefly stop WirePlumber of all users, rmmod/modprobe intel_ipu6_isys.
    Skipped if the front or rear camera is active (runtime_status != suspended).
- sp7-ipu4p-ir 1.2: IR-EXP debug output and test parameters (combo_mode, combo_data_ticks,
  bb8_init, bb8_afe) removed, fixed values IPU4P_COMBO_DATA_TICKS=1227 and BB8
  {8,13,32,0} + AFE 0x44104015. Left: stop_timeout_ms/close_timeout_ms.
  Complete patch against ~/sp7-camera-dkms/dkms: ipu4p-ir.patch (old one: src-dl/ipu4p-combo-timing.patch.old).
- Boot with the camera covered: 6 stalls in 11 s, autologin -> login screen (fallback ok),
  ISYS reload FAILED (reason not logged; now 3 attempts + rmmod error/refcnt in the log).
  Test overexposed (exp 2400/gain 2047, 100 % white) vs dark (exp 30): 0 vs 2 stalls in
  1800 frames each -> image content is not the cause, the covering was a coincidence.
- PAM: /etc/pam.d/plasmalogin + plasmalogin-autologin are now wrappers (face line +
  include /usr/lib/pam.d/<vendor> by absolute path), checked before installation by
  install/pam-selftest.py (including a negative test with a broken include).
- Kernel check: ~/.local/bin/sp7-camera-check + user unit sp7-camera-check.service
  (source install/user/): after login, check that intel_ipu6(_isys), ov7251, ov5693, ov8865,
  v4l2loopback for the running kernel come from DKMS (/extra) and that /dev/video99 exists;
  otherwise a critical desktop notification (in English). Test: SP7_KERNEL=<version>.
- Fallback kernel 7.3.6: ov7251-surface and v4l2loopback built for it (they were missing).
- Upstream (item 12) prepared in upstream/: branch ir-camera in the clone of
  RWS-HeNa93/sp7-camera-dkms (ov7251 + source/ipu4p-ir/0001-0003, regenerate.sh -> IDENTICAL),
  patch pr/0001-*.patch, texts in PR.md (PR description + message to Ruslan Bay). Not sent.

## Stall debugging, session 2026-12-20
- OV7251 strobe registers (empirical, LED share measured with the alternating pattern 0xaa,
  scripts/led-probe.py):
  - 0x3b8c..0x3b8f = flash duration (big endian, ~1 line/unit), default 0x1a = 26 lines
    ≈ 0.5 ms; LED share is linear up to the exposure limit (600 lines).
  - 0x3b88..0x3b8a: 0xff in one byte -> LED no longer in the image; 0x3b8a bit 2 turns
    the flash off (4, 12 off; 0, 1, 2, 8 on). No linear offset.
  - 0x3b90..0x3b96 (frame PWM), 0x3b80, 0x3b82-87, 0x3b8b: no visible effect.
  - The LED is only used ~4 %; longer flashes = a much brighter IR image.
- No GPIO/strobe interrupt: only the IPU MSI fires while streaming.
- CORRECTION of the statistics: with an IPU reset after every stall (scripts/stall-rate.sh) the
  rate is ~1 per 9000 frames (0.2/min with dyndbg), also with pattern 0x00 (pin active, no
  flashes). The earlier high numbers were cascades from the degraded state; "without LED 0
  stalls" was not significant at this rate. The LED as the cause is therefore open/unlikely.
- Diagnostic driver ipu4p-diag (DKMS sp7-ipu4p-diag/0.1, only loaded via scripts/ipu-load.sh):
  stall_watch_ms reports >300 ms without a FW response, with IRQ status + all queue pointers, and
  with stall_kick calls the ISR by hand (test for a lost interrupt).
- Diagnostic dumps (365 stalls): NO lost interrupt. Response queue empty (recv wr==rd),
  no IRQ status bits, calling the ISR by hand never finds anything. The FW has accepted requests
  (send wr>rd by 5) but does not process them -> the FW/DMA path really hangs.
- CSI receiver errors are only printed on PIN_DATA_READY, so never for a stall. Visible in the
  dump: csi2-1 bit 3 = FIFO overflow (always), sometimes bit 14 (ULPS exit, clock lane).
  -> The receiver FIFO overflows because the write path to memory is too slow.
- While streaming, the driver allows 300 us of CPU latency (C2_ACPI 253 us allowed); the IPU4P path
  sets no LTR. Suspicion: deep package C-states -> memory latency -> FIFO overflow.
  Fits "dyndbg changes the rate" (CPU activity in the IRQ changes the sleep states).
- After reloading intel_ipu6 (not only isys) immediate stalls in frames 0-4, the same with the stock
  and the diagnostic driver (24/24 starts).
- CAUSE (confirmed): package C-states. CPU latency QoS < 253 us: 0/24 starts stall, 300 us:
  24/24 (same state, measured alternately). 30 min at 100 us: ~54000 frames, 0 stalls.
- Undocumented register: buttress 0x68 (IPU6 "fabric control", LTR/DID) exists on IPU4P
  with the same layout and reads 0x0bff17ff when idle (= IPU6 LTR_ISYS_OFF). The RFC (v2-0007)
  skips it for IPU4P. Writing LTR_ISYS_ON (0x08140814, ~20 us) reads back,
  and the package stays in PC2 instead of PC3 while streaming. At QoS 300: 0/24 starts stall with LTR,
  5/12 without. The IPU6 iwake relaxation (LTR_IWAKE_ON) must not apply on IPU4P: it lacks the
  watermark logic that wakes memory before the overflow.
- Fix: sp7-ipu4p-ir 1.3 = 1.2 + set_iwake_ltrdid() only programs
  LTR_ISYS_ON/OFF on IPU4P (ipu4p-irtest/ipu6-isys.c). Upstream diff: scratchpad 0004.diff -> patch 0004.
- The frame 0-4 stalls from ~14:00 on probably did not come from reloading the modules but
  from the quieter system (AFK, deeper package states; the rate varied 12/12 -> 5/12). Earlier
  series (LED, load, dyndbg) are probably skewed by this variation.
- 2026-12-20 ~17:00: sp7-ipu4p-ir 1.3 installed for 7.3.9 and 7.3.6 (files = DKMS build 1.3),
  1.2 removed from DKMS (source stays in /usr/src/sp7-ipu4p-ir-1.2). Diagnostic 0.3 only built
  (AUTOINSTALL=no), to load: DIAG_VER=0.3 scripts/ipu-load.sh diag [pm_qos_us=.. ipu4p_ltr=1];
  any DKMS package without installing it: DIAG_PKG=sp7-ipu4p-ir DIAG_VER=1.3 ipu-load.sh diag.
- CAUTION: from ~16:20 on plasmashell ran at >100 % CPU (audio applet after the many WirePlumber
  restarts of the tests), kwin ~60 %. The package then did not sleep at all. The 30 min
  endurance test with 1.3 (16:36-17:06) is therefore NOT meaningful. Valid: the alternating
  A/B series (QoS, LTR) and the QoS 100 endurance test (15:35-16:05).
  OPEN: endurance test of 1.3 on a quiet system, with control (diagnostic 0.3, ipu4p_ltr=0).
- Upstream: patch 0004 in upstream/ipu4p-ir-patches and sp7-camera-dkms/source/ipu4p-ir,
  regenerate.sh -> IDENTICAL; PR.md updated. Nothing committed, nothing sent.
- FINAL TEST 2026-12-20 17:50-18:34 (quiet system, plasmashell restarted), scripts/final-ab.sh:
  diagnostic 0.3 loaded once, ipu4p_ltr switched live, 1800 frames each, QoS 300:
  LTR on: 16 segments, 28800 frames, 0 stalls. LTR off: 16 segments, none completed,
  96 stalls (95x FIFO overflow, 66x also ULPS exit, clock lane). Register writes
  16x on / 16x off confirmed. After control stalls, LTR on ran cleanly right away, without a reload.
  Then loaded the installed driver 1.3. -> Cause and fix confirmed.
- The diagnostic driver is in the repo only as ipu4p-diag.patch (against ipu4p-irtest 1.3). To restore it:
  cp -r ipu4p-irtest ipu4p-diag && patch -d ipu4p-diag -p1 < ipu4p-diag.patch
  sudo dkms add ./ipu4p-diag && sudo dkms build sp7-ipu4p-diag/0.3 (AUTOINSTALL=no, do not install)

## Upstream and earlier reports (2026-12-21)
- PHY building block 8 and the shifted timing on port 1 had already been reported in
  linux-surface discussion #1353 (loafecho, October; JValdivia23, November). Their tests show
  that the shifted timing is needed: 10/10 clean starts with it, 1/10 without.
- The stall is known there too; the workaround is a CPU latency limit of 100 us. The LTR fix
  was not mentioned there. Posted: discussion #1353, discussioncomment-20592250.
- The vdda supply mapping was merged into the linux-surface kernel on 2026-12-17 (kernel PR #199).
- The description of sp7-camera-dkms PR #2 was corrected accordingly.
- The mail to Ruslan Bay (upstream/ruslan-mail.txt, patches 0001-0004) has been sent. It still
  presents block 8 as a new finding; the discussion comment has the corrected picture.
