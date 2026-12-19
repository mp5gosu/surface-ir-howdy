# Surface Pro 7 – IR-Kamera (ov7251 / INT347E) für Howdy

## Ausgangslage (2026-12-19)
- Kernel 7.3.9-1.surface.fc45, IPU4P über DKMS `sp7-ipu4p/rfcv2` (~/sp7-camera-dkms, RWS-HeNa93)
- Front (ov5693) und Rück (ov8865) laufen über libcamera 0.7.2 / PipeWire
- ov7251: in-tree-Modul, Probe schlägt fehl mit -110 (I2C-Timeout)
- Ursache: int3472-discrete registriert die Versorgung als `avdd`, ov7251 fragt `vdda/vddd/vdddo` ab → Dummy-Regulator, Sensor bleibt aus

## Recherche
- vdda-Fix: Patch "int3472: map the ov7251 power enable GPIO to vdda" (D. Manresa, v2 31.08.2026, Reviewed-by Hans de Goede), nicht gemergt
  Ebenfalls in linux-surface PR #2252 (offen, für SP7+/IPU6)
- IR-LED: Strobe-Ausgang des Sensors, 0x3005=0x08, 0x3b81=0xff beim Streamstart (PR #2252)
- libcamera braucht V4L2_CID_ANALOGUE_GAIN im ov7251 (Patch von D. Scally)
- SP7/IPU4P: paicheck/surfacepro7-camera-ir hat einen gepatchten ov7251-Treiber, aber keinen Nachweis, dass er streamt
  csrong99/sp7-pro-ipu4-camera: IR "does not work (CSI-2 D-PHY sync errors)"
- Howdy-Pipeline-Vorbild: brrrassica/surface-howdy (IPU3): Y10 → GREY → ffmpeg → v4l2loopback → Howdy

## Plan
1. ov7251 als DKMS-Modul mit vdda-Fallback, ANALOGUE_GAIN und Strobe neu bauen
2. Probe ok? → media-ctl-Graph, Rohbild über die IPU4P-Pipeline holen (Risiko: D-PHY-Sync)
3. Bridge nach v4l2loopback, dann Howdy (COPR) + PAM, nur für den Login

## Ergebnis 2026-12-19: IR-Kamera liefert Bilder
1. ov7251 (DKMS `ov7251-surface/0.2`, ov7251-dkms/): Fallback vdda→avdd, V4L2_CID_ANALOGUE_GAIN,
   IR-LED über Strobe (0x3005=0x08, 0x3b81=ir_led_pattern, Default 0xff), Param extra_regs für Experimente.
   → Sensor startet ("OV7251 revision 7 detected").
2. ISYS (DKMS `sp7-ipu4p-irtest/0.2`, ipu4p-irtest/, Patch ipu4p-combo-timing.patch):
   - **Ursache für "keine Frames": PHY-Building-Block 8 (IR-Port, FW-Source 6) wurde nie konfiguriert.**
     Fix: BB8 cphy crc=13, dphy drc=32, AFE=0x44104015 (Werte aus paicheck "D-PHY Table B").
   - Combo-Port-Timing: verschobenes Registerlayout, data_ticks 1227 @ 0x3c (combo_mode=1).
   → 30 fps, 640x480 Y10, keine CSI-Fehler; Front/Rück laufen weiter.
   - Nur per insmod geladen, NICHT installiert (Original sp7-ipu4p/rfcv2 bleibt Boot-Default).
3. IR-LED feuert (Muster 0xa5: Frames abwechselnd 102/125), Wirkung bei Raumlicht auf 1–2 m moderat.
4. Bild ist 90° gedreht (Sensor seitlich verbaut).
5. libcamera: Kamera wird erkannt, Raw (R10) geht mit `cam`, GStreamer libcamerasrc kann R10 nicht → Howdy-Bridge über V4L2 direkt (scripts/ir-raw.sh).

## Offen
- ISYS-Fix dauerhaft machen (sp7-ipu4p ersetzen oder Patch ins sp7-camera-dkms-Repo)
- Bridge: v4l2-ctl Y10 → 8 bit + Rotation → v4l2loopback (nicht in Fedora-Repos, DKMS aus Quelle)
- Howdy (COPR) + YuNet-Detektor (dlib findet in IR-Bildern nichts, laut brrrassica), PAM erst nach Rückfrage
- ov7251 in WirePlumber ausblenden
