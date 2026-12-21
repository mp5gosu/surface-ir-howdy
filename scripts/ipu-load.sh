#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
# Switch the loaded IPU modules (intel-ipu6 + intel-ipu6-isys) without installing anything.
#   ipu-load.sh diag [isys params...]   load ${DIAG_PKG:-sp7-ipu4p-diag}/${DIAG_VER:-0.2} from the DKMS tree (signed, not installed)
#   ipu-load.sh stock [isys params...]  load the installed modules (sp7-ipu4p-ir 1.2)
set -u
MODE=$1; shift
K=$(uname -r)
systemctl --user stop wireplumber
sudo -n rmmod intel_ipu6_isys 2>/dev/null
if lsmod | grep -q "^intel_ipu6 "; then sudo -n rmmod intel_ipu6 || { echo "rmmod intel_ipu6 failed"; systemctl --user start wireplumber; exit 1; }; fi
if [ "$MODE" = diag ]; then
    M=/var/lib/dkms/${DIAG_PKG:-sp7-ipu4p-diag}/${DIAG_VER:-0.2}/$K/x86_64/module
    sudo -n insmod $M/intel-ipu6.ko.xz && sleep 2
    # udev may already have autoloaded the installed isys for the new aux device
    lsmod | grep -q '^intel_ipu6_isys' && sudo -n rmmod intel_ipu6_isys
    sudo -n insmod $M/intel-ipu6-isys.ko.xz "$@"
else
    sudo -n modprobe intel_ipu6 && sleep 2 && sudo -n modprobe intel_ipu6_isys "$@"
fi
rc=$?
sleep 3
systemctl --user start wireplumber
lsmod | grep -E '^intel_ipu6' ; [ -e /sys/module/intel_ipu6_isys/parameters/stall_watch_ms ] && echo "diag active"
exit $rc
