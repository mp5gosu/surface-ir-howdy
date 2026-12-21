# Surface Pro 7: face unlock with the infrared camera

Makes the Windows Hello infrared camera (OV7251) of the Surface Pro 7 work on Linux and uses it for face unlock on the lock screen, the login screen and at boot.

> **Read this first**
>
> - Tested on **one** Surface Pro 7 (model 1866): Fedora 45, KDE Plasma with plasmalogin, linux-surface kernels 7.3.6 and 7.3.9, Secure Boot on.
> - The camera driver builds on **linux-surface 7.3.x kernels only**. It is based on an RFC patch series that is still under review.
> - Face unlock here is a convenience, not strong security. There is no liveness check, and it has not been tested against photos or masks. The password always keeps working.
> - The code was developed with an AI assistant (Claude) and tested on the device above.

## What it fixes

| Problem | Fix |
|---|---|
| The sensor does not power up (probe fails with -110) | `ov7251` falls back to the `avdd` supply. linux-surface merged a mapping for this in [kernel PR #199](https://github.com/linux-surface/kernel/pull/199); kernels that include it do not need the fallback |
| The stream starts, but no frame arrives | IPU4P driver: PHY building block 8 and the shifted receiver timing for the infrared port |
| The infrared LED stays dark | `ov7251` drives it through the sensor's strobe output (module parameters `ir_led`, `ir_led_pattern`) |
| The stream stalls until the driver is reloaded | IPU4P driver: keep the ISYS latency tolerance (LTR) set while streaming, so that the package does not enter PC3 and the receiver FIFO does not overflow |

With the last fix, an alternating 40 minute test gave 0 stalls in 28800 frames. Without it there were 96 stalls, and none of the 16 segments completed. The measurements are in [NOTES.md](NOTES.md).

## How it works

```
OV7251 -> IPU4P driver -> ir-bridge -> /dev/video99 -> face-auth
          (raw Y10)       (rotate,     (v4l2loopback)      ^
                          8 bit)                           |
PAM -> ir-face-pam -> /run/ir-face.sock -> ir-face-helper -+
```

- The camera and its LED only run during a scan, and for up to 8 seconds after a failed one.
- `ir-face-helper` runs as root and is started by systemd for each request. A user can only ask about their own account.
- If the stream stalls anyway, `ir-bridge` restarts it. After two stalls in one run the helper reloads the driver, unless another camera is in use.
- Recognition is done by [authFace](https://github.com/pfalkingham/authFace).

| Where | What happens |
|---|---|
| Lock screen | Scans automatically while the unlock screen is visible |
| Login screen | Press Enter on the empty password field |
| Boot | Logs in automatically if the face matches, otherwise shows the login screen |
| `sudo`, `pkexec` | Not changed, on purpose |

## Install

These are the steps used on the test device. There is no installer for the kernel modules and dependencies.

**1. Front and rear cameras first.** Install [sp7-camera-dkms](https://github.com/RWS-HeNa93/sp7-camera-dkms) and reboot. It brings Intel's firmware and sets up module signing for Secure Boot.

**2. Packages and this repository**

```bash
sudo dnf install dkms v4l-utils python3-numpy rust cargo git unzip
git clone https://github.com/mp5gosu/surface-ir-howdy.git
cd surface-ir-howdy
```

**3. Kernel modules.** `sp7-ipu4p-ir` contains the same modules as `sp7-ipu4p` plus the infrared fixes, so it replaces that package.

```bash
sudo dkms remove sp7-ipu4p/rfcv2 --all
sudo dkms add ./ipu4p-irtest
sudo dkms install sp7-ipu4p-ir/1.3
sudo dkms add ./ov7251-dkms
sudo dkms install ov7251-surface/0.2

git clone https://github.com/v4l2loopback/v4l2loopback ext/v4l2loopback
sudo dkms add ./ext/v4l2loopback
sudo dkms install v4l2loopback/0.15.4    # use the version that "dkms add" prints
```

**4. authFace and its models**

```bash
git clone https://github.com/pfalkingham/authFace ext/authFace    # tested with commit 96a2fda
(cd ext/authFace && cargo build --release -p face-auth -p face-enroll)

mkdir -p models/dl
curl -fL -o models/dl/buffalo_sc.zip https://github.com/deepinsight/insightface/releases/download/v0.7/buffalo_sc.zip
unzip -j models/dl/buffalo_sc.zip w600k_mbf.onnx -d models
curl -fL -o models/version-slim-320.onnx https://raw.githubusercontent.com/Linzaer/Ultra-Light-Fast-Generic-Face-Detector-1MB/0f9ca4a9fc80170fd505168fd1132b837141f7df/models/onnx/version-slim-320.onnx

sha256sum -c <<'EOF'
9cc6e4a75f0e2bf0b1aed94578f144d15175f357bdc05e815e5c4a02b319eb4f  models/w600k_mbf.onnx
e9adbd0f920ddcce9368434c4d34d72520dc0c19b526fd44b4ef49bde2c3b1a8  models/version-slim-320.onnx
EOF
```

Reboot, so that the new modules are loaded.

**5. Services, then enrol and test**

```bash
pkexec "$PWD/install.sh"
pkexec ir-face-enroll "$USER"
pkexec env PAM_USER="$USER" /usr/local/libexec/ir-face/ir-face-pam; echo $?    # 0 = recognised
```

**6. Turn it on for lock screen, login and boot.** Only do this once the test above prints 0.

```bash
pkexec "$PWD/install.sh" --pam
```

This changes files in `/etc/pam.d` and **turns on automatic login at boot** for your user, which only goes through if the face matches. The login screen files are checked with a self test before they are replaced. Keep a root shell open the first time.

**Optional**

- Hide the infrared camera from apps: copy `install/etc/51-hide-ir-camera.conf` to `~/.config/wireplumber/wireplumber.conf.d/` and restart WirePlumber.
- Get a desktop notification when a kernel update leaves you without the camera modules: copy `install/user/sp7-camera-check` to `~/.local/bin/` and `install/user/sp7-camera-check.service` to `~/.config/systemd/user/`, then run `systemctl --user enable sp7-camera-check.service`.

## Uninstall

```bash
pkexec "$PWD/uninstall.sh"
```

This keeps the kernel modules, the enrolled faces in `/var/lib/face-auth` and `/etc/face-auth.toml`. To go back to the plain camera driver, run `sudo dkms remove sp7-ipu4p-ir/1.3 --all` and the sp7-camera-dkms installer again.

## Troubleshooting

```bash
dkms status                                    # all three packages installed for the running kernel?
journalctl -b -u 'ir-face@*' -u ir-bridge      # result, duration and stalls of each scan
```

- **All cameras are gone after a kernel update:** DKMS skips the driver on kernels other than linux-surface 7.3.x. Boot the previous kernel.
- **Settings:** the recognition threshold and scan time are in `/etc/face-auth.toml`.

## What is in here

| Path | Contents |
|---|---|
| `ipu4p-irtest/` | Source of the DKMS package `sp7-ipu4p-ir`: `intel-ipu6` with IPU4P support, plus `ov5693`, `ov8865` and `dw9719` |
| `ov7251-dkms/` | Source of the DKMS package `ov7251-surface` |
| `ipu4p-ir.patch`, `ov7251-surface.patch` | The changes against the sources they are based on |
| `ipu4p-diag.patch` | Diagnostic build used to find the stall |
| `install/`, `install.sh`, `uninstall.sh` | Bridge, helper, PAM client, systemd units, SELinux module |
| `scripts/` | Capture and stall test scripts. Most of them contain the path `/data/dev/surface-ir-howdy` |
| `upstream/` | Patches and texts for upstream |
| `NOTES.md` | Working log with all measurements |

## Upstream

- [sp7-camera-dkms PR #2](https://github.com/RWS-HeNa93/sp7-camera-dkms/pull/2) adds the driver changes there. Once it is merged, the kernel modules from this repository should no longer be needed.
- [linux-surface discussion #1353](https://github.com/linux-surface/linux-surface/discussions/1353) is where IPU4P camera support is discussed.

## Credits

- Ruslan Bay for the [IPU4P driver series](https://github.com/ruslanbay/ipu4-drivers), and RWS-HeNa93 for [sp7-camera-dkms](https://github.com/RWS-HeNa93/sp7-camera-dkms), which the driver source here is based on
- loafecho and JValdivia23, who reported PHY building block 8, the shifted timing and the CPU latency workaround in discussion #1353 first
- [paicheck/surfacepro7-camera-ir](https://github.com/paicheck/surfacepro7-camera-ir) for the PHY values, [brrrassica/surface-howdy](https://github.com/brrrassica/surface-howdy) for the idea of the loopback bridge
- pfalkingham for [authFace](https://github.com/pfalkingham/authFace)

## Licence

| Part | Licence |
|---|---|
| Face unlock and tools: `install/`, `install.sh`, `uninstall.sh`, `scripts/`, and the documentation | [MIT](LICENSE-MIT) |
| Kernel code: `ipu4p-irtest/`, `ov7251-dkms/`, and every `.patch` file | [GPL-2.0](LICENSE-GPL-2.0), as marked in each source file |

The kernel code is based on Linux drivers, so it cannot be offered under MIT. The face unlock part is separate from it and can be reused under MIT terms, for example in authFace or surface-howdy.

authFace, v4l2loopback and the face models are not part of this repository and have their own licences.
