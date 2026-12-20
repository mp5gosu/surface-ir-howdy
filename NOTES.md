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
- Upstream (Punkt 12) vorbereitet in upstream/: Branch ir-camera im Klon von
  RWS-HeNa93/sp7-camera-dkms (ov7251 + source/ipu4p-ir/0001-0003, regenerate.sh -> IDENTICAL),
  Patch pr/0001-*.patch, Texte in PR.md (PR-Beschreibung + Nachricht an Ruslan Bay). Nicht gesendet.

## Hänger-Debugging, Session 2026-12-20
- OV7251-Strobe-Register (empirisch, LED-Anteil über abwechselndes Muster 0xaa gemessen,
  scripts/led-probe.py):
  - 0x3b8c..0x3b8f = Blitzdauer (big endian, ~1 Zeile/Einheit), Standard 0x1a = 26 Zeilen
    ≈ 0,5 ms; LED-Anteil linear bis zur Belichtungsgrenze (600 Zeilen).
  - 0x3b88..0x3b8a: 0xff in einem Byte -> LED nicht mehr im Bild; 0x3b8a Bit 2 schaltet
    den Blitz ab (4, 12 aus; 0, 1, 2, 8 an). Kein linearer Versatz.
  - 0x3b90..0x3b96 (Frame-PWM), 0x3b80, 0x3b82-87, 0x3b8b: ohne sichtbare Wirkung.
  - Die LED wird nur ~4 % genutzt; längere Blitze = viel helleres IR-Bild.
- Kein GPIO-/Strobe-Interrupt: beim Streamen feuert nur die IPU-MSI.
- KORREKTUR Statistik: Mit Reset der IPU nach jedem Hänger (scripts/stall-rate.sh) liegt die
  Rate bei ~1 pro 9000 Bilder (0,2/min mit dyndbg), auch mit Muster 0x00 (Pin aktiv, keine
  Blitze). Frühere hohe Zahlen waren Kaskaden aus dem angeschlagenen Zustand; "ohne LED 0
  Hänger" war bei dieser Rate nicht signifikant. LED als Ursache damit offen/unwahrscheinlich.
- Diagnose-Treiber ipu4p-diag (DKMS sp7-ipu4p-diag/0.1, nur per scripts/ipu-load.sh geladen):
  stall_watch_ms meldet >300 ms ohne FW-Antwort mit IRQ-Status + allen Queue-Zeigern und
  ruft bei stall_kick den ISR von Hand auf (Test auf verlorenen Interrupt).
- Diagnose-Dumps (365 Hänger): KEIN verlorener Interrupt. Antwort-Queue leer (recv wr==rd),
  keine IRQ-Statusbits, Handaufruf des ISR findet nie etwas. Die FW hat Aufträge angenommen
  (send wr>rd um 5), arbeitet sie aber nicht ab -> FW/DMA-Pfad hängt wirklich.
- CSI-Empfänger-Fehler werden nur bei PIN_DATA_READY ausgegeben, also bei Hängern nie. Im Dump
  sichtbar: csi2-1 Bit 3 = FIFO overflow (immer), teils Bit 14 (ULPS-Exit Taktleitung).
  -> Der Empfänger-FIFO läuft über, weil der Schreibpfad in den Speicher zu langsam ist.
- Treiber erlaubt beim Streamen CPU-Latenz 300 us (C2_ACPI 253 us erlaubt); der IPU4P-Pfad
  setzt kein LTR. Verdacht: tiefe Package-C-States -> Speicherlatenz -> FIFO-Überlauf.
  Passt zu "dyndbg ändert die Rate" (CPU-Aktivität im IRQ ändert die Schlafzustände).
- Nach Neuladen von intel_ipu6 (nicht nur isys) sofortige Hänger in Bild 0-4, mit Stock- und
  Diagnose-Treiber gleich (24/24 Starts).
- URSACHE (bestätigt): Package-C-States. CPU-Latenz-QoS < 253 us: 0/24 Starts hängen, 300 us:
  24/24 (gleicher Zustand, abwechselnd gemessen). 30 min mit 100 us: ~54000 Bilder, 0 Hänger.
- Undokumentiertes Register: Buttress 0x68 (IPU6 "fabric control", LTR/DID) existiert auf IPU4P
  mit gleichem Aufbau, liest im Leerlauf 0x0bff17ff (= IPU6 LTR_ISYS_OFF). Das RFC (v2-0007)
  überspringt es für IPU4P. Schreiben von LTR_ISYS_ON (0x08140814, ~20 us) wird zurückgelesen,
  das Paket bleibt beim Streamen in PC2 statt PC3. Bei QoS 300: 0/24 Starts hängen mit LTR,
  5/12 ohne. Die IPU6-iwake-Lockerung (LTR_IWAKE_ON) darf auf IPU4P nicht greifen: dort fehlt die
  Watermark-Logik, die den Speicher vor dem Überlauf weckt.
- Korrektur: sp7-ipu4p-ir 1.3 = 1.2 + set_iwake_ltrdid() programmiert auf IPU4P nur
  LTR_ISYS_ON/OFF (ipu4p-irtest/ipu6-isys.c). Upstream-Diff: scratchpad 0004.diff -> Patch 0004.
- Bild 0-4-Hänger ab ~14 Uhr kamen vermutlich nicht vom Modul-Neuladen, sondern
  vom ruhigeren System (AFK, tiefere Package-States; Rate schwankte 12/12 -> 5/12). Frühere
  Messreihen (LED, Last, dyndbg) sind durch diese Schwankung vermutlich verzerrt.
- 2026-12-20 ~17:00: sp7-ipu4p-ir 1.3 für 7.3.9 und 7.3.6 installiert (Dateien = DKMS-Build 1.3),
  1.2 aus DKMS entfernt (Quelle bleibt in /usr/src/sp7-ipu4p-ir-1.2). Diagnose 0.3 nur gebaut
  (AUTOINSTALL=no), laden: DIAG_VER=0.3 scripts/ipu-load.sh diag [pm_qos_us=.. ipu4p_ltr=1];
  beliebiges DKMS-Paket ohne Installation: DIAG_PKG=sp7-ipu4p-ir DIAG_VER=1.3 ipu-load.sh diag.
- ACHTUNG: Ab ~16:20 lief plasmashell mit >100 % CPU (Audio-Applet nach vielen WirePlumber-
  Neustarts der Tests), kwin ~60 %. Das Paket schlief dadurch gar nicht mehr. Der 30-min-
  Dauertest mit 1.3 (16:36-17:06) ist deshalb NICHT aussagekräftig. Gültig: die abwechselnd
  gemessenen A/B-Reihen (QoS, LTR) und der QoS-100-Dauertest (15:35-16:05).
  OFFEN: Dauertest 1.3 bei ruhigem System, mit Kontrolle (Diagnose 0.3, ipu4p_ltr=0).
- Upstream: Patch 0004 in upstream/ipu4p-ir-patches und sp7-camera-dkms/source/ipu4p-ir,
  regenerate.sh -> IDENTICAL; PR.md aktualisiert. Nichts committet, nichts gesendet.
- ABSCHLUSSTEST 2026-12-20 17:50-18:34 (System ruhig, plasmashell neu gestartet), scripts/final-ab.sh:
  Diagnose 0.3 einmal geladen, ipu4p_ltr live umgeschaltet, je 1800 Bilder, QoS 300:
  LTR an: 16 Abschnitte, 28800 Bilder, 0 Hänger. LTR aus: 16 Abschnitte, keiner fertig,
  96 Hänger (95x FIFO overflow, 66x zusätzlich ULPS-Exit Taktleitung). Registerschreibvorgänge
  16x an / 16x aus bestätigt. Nach Kontroll-Hängern lief LTR-an sofort sauber, ohne Neuladen.
  Danach installierter Treiber 1.3 geladen. -> Ursache und Korrektur bestätigt.
- Diagnose-Treiber im Repo nur als ipu4p-diag.patch (gegen ipu4p-irtest 1.3). Wiederherstellen:
  cp -r ipu4p-irtest ipu4p-diag && patch -d ipu4p-diag -p1 < ipu4p-diag.patch
  sudo dkms add ./ipu4p-diag && sudo dkms build sp7-ipu4p-diag/0.3 (AUTOINSTALL=no, nicht installieren)
