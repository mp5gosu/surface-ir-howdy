#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Installs IR face unlock (authFace + IR bridge) for the Surface Pro 7.
#   pkexec /data/dev/surface-ir-howdy/install.sh          # everything except PAM
#   pkexec /data/dev/surface-ir-howdy/install.sh --pam    # add face unlock to login + lock screen
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "run as root (pkexec)"; exit 1; }
P=$(cd "$(dirname "$0")" && pwd); I=$P/install
PAM_LINE='auth        sufficient    pam_exec.so quiet /usr/local/libexec/ir-face/ir-face-pam'

if [ "${1:-}" = "--pam" ]; then
    # lock screen: kscreenlocker runs the "kde-fingerprint" stack in the background while
    # its UI is visible -> face unlock without pressing Enter. Keep it out of the password
    # stack ("kde") so a typed password is never delayed by a scan.
    sed -i '/ir-face-pam/d' /etc/pam.d/kde
    f=/etc/pam.d/kde-fingerprint
    grep -q ir-face-pam $f || { cp -a $f $f.ir-face.bak; sed -i "0,/^auth/s##$PAM_LINE\n&#" $f; }
    # login + boot autologin (plasmalogin): the vendor files live in /usr/lib/pam.d and an
    # /etc file overrides them. Instead of a copy (which would freeze the vendor stack), the
    # /etc file is a small wrapper: the face line, then the UNCHANGED vendor file included by
    # absolute path, so Fedora updates keep applying.
    #  - plasmalogin: face is "sufficient" (Enter on the empty password field)
    #  - plasmalogin-autologin: autologin normally has no auth at all (pam_permit); face is
    #    REQUISITE, so no match -> autologin fails -> the normal login screen is shown.
    wrapper() {  # <vendor service> <control>
        printf '#%%PAM-1.0\n# surface-ir-howdy: face unlock, then the unchanged vendor stack\n'
        printf 'auth       %-11s pam_exec.so quiet /usr/local/libexec/ir-face/ir-face-pam\n' "$2"
        for t in auth account password session; do
            printf '%-10s include     /usr/lib/pam.d/%s\n' $t "$1"
        done
    }
    T=/etc/pam.d/ir-face-selftest
    trap 'rm -f $T' EXIT
    # the self test must be able to fail: a wrapper with a missing include has to be rejected
    wrapper ir-face-does-not-exist sufficient > $T
    if python3 -I $I/pam-selftest.py ir-face-selftest >/dev/null 2>&1; then
        echo "ERROR: PAM self test cannot detect a broken include - nothing changed"; exit 1
    fi
    for svc in plasmalogin:sufficient plasmalogin-autologin:requisite; do
        name=${svc%%:*}; ctl=${svc##*:}; f=/etc/pam.d/$name
        # autologin never prompts: test with the face line "optional" and require success
        opt=; tctl=$ctl; [ $name = plasmalogin-autologin ] && { opt=--expect-success; tctl=optional; }
        wrapper $name $tctl > $T
        python3 -I $I/pam-selftest.py ir-face-selftest $opt \
            || { echo "ERROR: wrapper for $name failed the self test - $f left unchanged"; exit 1; }
        # remember whether an /etc file existed before us (uninstall then restores or deletes)
        if [ ! -e $f ]; then touch $f.ir-face.created
        elif [ ! -e $f.ir-face.bak ] && [ ! -e $f.ir-face.created ]; then cp -a $f $f.ir-face.bak; fi
        wrapper $name $ctl > $f.new && chmod 644 $f.new && mv $f.new $f && restorecon $f
    done
    rm -f $T
    AUTO_USER=$(id -nu "${PKEXEC_UID:-${SUDO_UID:-1000}}")
    install -d /etc/plasmalogin.conf.d
    printf '# installed by surface-ir-howdy: face-gated automatic login at boot only\n[Autologin]\nUser=%s\nSession=plasma\nRelogin=false\n' "$AUTO_USER" \
        > /etc/plasmalogin.conf.d/90-ir-face-autologin.conf
    grep -n ir-face-pam /etc/pam.d/kde /etc/pam.d/kde-fingerprint /etc/pam.d/plasmalogin /etc/pam.d/plasmalogin-autologin || true
    cat /etc/plasmalogin.conf.d/90-ir-face-autologin.conf
    echo "PAM configured. Password always works as fallback."
    exit 0
fi

echo "== binaries, models, helpers"
install -Dm755 $P/ext/authFace/target/release/face-auth   /usr/local/bin/face-auth
install -Dm755 $P/ext/authFace/target/release/face-enroll /usr/local/bin/face-enroll
install -Dm644 $P/models/w600k_mbf.onnx        /usr/local/share/face-auth/w600k_mbf.onnx
install -Dm644 $P/models/version-slim-320.onnx /usr/local/share/face-auth/version-slim-320.onnx
install -d -m755 /usr/local/libexec/ir-face
for f in ir-bridge ir-face-helper ir-face-pam ir-face-enroll; do install -m755 $I/libexec/$f /usr/local/libexec/ir-face/$f; done
ln -sf /usr/local/libexec/ir-face/ir-face-enroll /usr/local/bin/ir-face-enroll
[ -e /etc/face-auth.toml ] || install -m644 $I/etc/face-auth.toml /etc/face-auth.toml
install -d -o root -g root -m700 /var/lib/face-auth

echo "== v4l2loopback (/dev/video99)"
install -m644 $I/etc/ir-face-v4l2loopback.conf /etc/modprobe.d/ir-face-v4l2loopback.conf
install -m644 $I/etc/ir-face-modules.conf /etc/modules-load.d/ir-face.conf
if [ ! -e /dev/video99 ]; then modprobe -r v4l2loopback 2>/dev/null || true; modprobe v4l2loopback; fi

echo "== systemd"
for u in ir-bridge.service ir-face.socket ir-face@.service; do install -m644 $I/systemd/$u /etc/systemd/system/$u; done
systemctl daemon-reload
systemctl enable --now ir-face.socket

echo "== SELinux (login screen may use the helper socket)"
semodule -i $I/selinux/ir_face.pp
systemctl restart ir-face.socket
ls -Z /run/ir-face.sock

restorecon -R /usr/local/bin /usr/local/libexec/ir-face /usr/local/share/face-auth /etc/face-auth.toml /etc/systemd/system /var/lib/face-auth 2>/dev/null || true
echo
echo "Installed. Next:"
echo "  1. enrol:  pkexec ir-face-enroll $(id -nu "${PKEXEC_UID:-0}" 2>/dev/null)"
echo "  2. test:   pkexec env PAM_USER=<user> /usr/local/libexec/ir-face/ir-face-pam; echo \$?"
echo "  3. PAM:    pkexec $P/install.sh --pam"
