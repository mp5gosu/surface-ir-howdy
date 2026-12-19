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

## Stand 2026-12-19 abends: Face Unlock aktiv
- IPU-Fix dauerhaft: DKMS `sp7-ipu4p-ir/1.0` (ersetzt sp7-ipu4p/rfcv2), v4l2loopback 0.15.4 (DKMS, /dev/video99 "IR Camera")
- authFace (pfalkingham, glibc-Build) in /usr/local/bin, Modelle in /usr/local/share/face-auth, Config /etc/face-auth.toml
- Bridge: /usr/local/libexec/ir-face/ir-bridge (Python, nicht blockierend, Watchdog bei IPU-Stall), ir-bridge.service on demand
- Root-Helfer ir-face.socket/ir-face@.service (SO_PEERCRED, nur eigener Account), PAM-Client ir-face-pam
- PAM: /etc/pam.d/kde (Sperrbildschirm), /etc/pam.d/plasmalogin (Kopie der Vendor-Datei!) – Backups *.ir-face.bak
- Install/Uninstall: install.sh [--pam], uninstall.sh; Enroll: pkexec ir-face-enroll <user>
- Erkennung 0.6 s, Gegenprobe ok
- Offen: sporadischer IPU-Stall beim IR-Stream (2x beim Enroll), WirePlumber-Ausblenden greift nicht,
  plasmalogin-Vendor-Updates werden wegen /etc-Kopie nicht übernommen, ISYS-Debug (IR-EXP dev_info) noch drin

## IPU-Hänger: Ursache gefunden (2026-12-19)
- Symptom: EOF von Bild N kommt, aber nie PIN_DATA_READY; danach SOF N+1 und Stille.
  Kein CSI-Fehler im Moment des Hängers. Stop läuft danach in 2+2 s FW-Timeouts.
- Stresstest (scripts/stall-ab.sh, 40 Zyklen Start/Lesen/Stopp, Debug als Verstärker):
  - 3 Puffer, Belichtung 600: 10 Hänger; 8 Puffer + 1-MB-Pipe: 6 (Puffermangel widerlegt,
    alle 8 Puffer waren bei jedem Hänger in der FW)
  - IR-LED aus (ov7251 ir_led=0): 0
  - LED an, Belichtung 150 + Gain 512 (gleiche Helligkeit): 0
- Ursache: Der LED-Strobe (Dauer = Belichtung) überlappt das Auslesen; der Stromimpuls
  stört offenbar die Übertragung so, dass die FW das Bild nicht abschließt.
- Fix: ir-bridge Standard EXP=150, GAIN=512 (per IR_EXPOSURE/IR_GAIN übersteuerbar),
  dazu 8 Puffer und 1-MB-Pipe. Watchdog bleibt als Sicherheitsnetz.
- KORREKTUR nach Praxistest am Sperrbildschirm: mit 150/512 erkennt face-auth nicht mehr
  (Rauschen) UND es gab 4 Hänger in 44 s bei dauerhaft lesendem face-auth (hohe CPU-Last).
  Der Stresstest (nur 2-Bild-Lesungen) bildete die Last nicht ab. -> zurück auf 600/128.
  Neue Hypothese: Hänger korrelieren mit CPU-Last (Debug-Ausgabe, face-auth, Einlernen).
- Weitere Messungen: CPU-Last und Temperatur (bis 77 °C) ohne Einfluss. Hänger = seltenes
  Zufallsereignis pro Bild (~1/1000–3000, 2-min-Dauerlauf: 1 Hänger nach 1012 Bildern),
  nur mit IR-LED. Nach vielen Hängern bleibt die IPU anfällig, bis intel_ipu6_isys neu
  geladen wird.
- Weg 1 (Erholung statt Ursache), umgesetzt:
  - sp7-ipu4p-ir 1.1: Parameter stop_timeout_ms=600 / close_timeout_ms=300 statt 2 s
    (gesunder Stopp ~240 ms, Close ~1 ms) -> ein Hänger kostet ~1 s statt ~4 s.
  - ir-bridge schreibt Hängerzahl nach /run/ir-bridge.stalls, loggt Erholungsdauer.
  - ir-face-helper: ab 2 Hängern in einem Brückenlauf (oder Brücke startet nicht) nach der
    Antwort an PAM: WirePlumber aller Nutzer kurz stoppen, rmmod/modprobe intel_ipu6_isys.
    Übersprungen, wenn Front- oder Rückkamera aktiv ist (runtime_status != suspended).
- sp7-ipu4p-ir 1.2: IR-EXP-Debugausgaben und Testparameter (combo_mode, combo_data_ticks,
  bb8_init, bb8_afe) entfernt, feste Werte IPU4P_COMBO_DATA_TICKS=1227 und BB8
  {8,13,32,0} + AFE 0x44104015. Übrig: stop_timeout_ms/close_timeout_ms.
  Gesamt-Patch gegen ~/sp7-camera-dkms/dkms: ipu4p-ir.patch (alter: src-dl/ipu4p-combo-timing.patch.old).
- Boot mit abgedeckter Kamera: 6 Hänger in 11 s, Autologin -> Login-Bildschirm (Rückfall ok),
  ISYS-Reload FAILED (Grund nicht geloggt; jetzt 3 Versuche + rmmod-Fehler/refcnt im Log).
  Test übersteuert (exp 2400/gain 2047, 100 % weiß) vs dunkel (exp 30): 0 vs 2 Hänger in
  je 1800 Bildern -> Bildinhalt nicht ursächlich, Abdecken war Zufall.
- PAM: /etc/pam.d/plasmalogin + plasmalogin-autologin sind jetzt Vorbauten (Gesichtszeile +
  include /usr/lib/pam.d/<vendor> per absolutem Pfad), vor Installation per
  install/pam-selftest.py geprüft (inkl. Negativtest mit kaputtem include).
- Kernel-Check: ~/.local/bin/sp7-camera-check + User-Unit sp7-camera-check.service
  (Quelle install/user/): nach dem Login prüfen, ob intel_ipu6(_isys), ov7251, ov5693, ov8865,
  v4l2loopback für den laufenden Kernel aus DKMS (/extra) kommen und /dev/video99 existiert;
  sonst kritische Desktop-Benachrichtigung (englisch). Test: SP7_KERNEL=<version>.
- Ersatzkernel 7.3.6: ov7251-surface und v4l2loopback nachgebaut (fehlten).
