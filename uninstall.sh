#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Removes IR face unlock again (keeps DKMS kernel modules; remove those with dkms if wanted).
set -u
[ "$(id -u)" -eq 0 ] || { echo "run as root (pkexec)"; exit 1; }
for f in /etc/pam.d/kde /etc/pam.d/kde-fingerprint /etc/pam.d/plasmalogin /etc/pam.d/plasmalogin-autologin; do
    [ -e $f ] && sed -i '/ir-face-pam/d' $f
    if [ -e $f.ir-face.created ]; then rm -f $f $f.ir-face.created $f.ir-face.bak
    elif grep -q 'surface-ir-howdy: face unlock' $f 2>/dev/null && [ -e $f.ir-face.bak ]; then
        mv $f.ir-face.bak $f; fi
done
systemctl disable --now ir-face.socket 2>/dev/null; systemctl stop ir-bridge-idle.timer ir-bridge.service 2>/dev/null
rm -f /etc/systemd/system/{ir-bridge.service,ir-face.socket,ir-face@.service}; systemctl daemon-reload
semodule -r ir_face 2>/dev/null
rm -f /etc/plasmalogin.conf.d/90-ir-face-autologin.conf
rm -rf /usr/local/libexec/ir-face /usr/local/bin/ir-face-enroll /usr/local/bin/face-auth /usr/local/bin/face-enroll /usr/local/share/face-auth
rm -f /etc/modprobe.d/ir-face-v4l2loopback.conf /etc/modules-load.d/ir-face.conf
echo "Removed. Face templates kept in /var/lib/face-auth and config in /etc/face-auth.toml (delete manually if wanted)."
