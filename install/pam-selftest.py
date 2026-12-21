#!/usr/bin/python3 -I
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Robert Hitzer
"""Check that a PAM service file loads and runs its included vendor stack.

usage: pam-selftest.py <service> [--expect-success]   (root; file must exist in /etc/pam.d)

--expect-success: for stacks that never ask (autologin, tested with the face line made
"optional"): require PAM_SUCCESS, which only the included vendor stack can produce.

Authenticates a non-existent user with a wrong password. Success criteria:
  - the stack asked for a password (the included vendor stack really ran), and
  - pam_authenticate returned a normal failure, not a configuration error.
Exit 0 = OK.
"""
import ctypes, ctypes.util, sys

PAM_PROMPT_ECHO_OFF, PAM_PROMPT_ECHO_ON = 1, 2
CONFIG_ERRORS = {4: "PAM_SYSTEM_ERR", 26: "PAM_ABORT", 28: "PAM_MODULE_UNKNOWN",
                 2: "PAM_OPEN_ERR", 3: "PAM_SYMBOL_ERR", 5: "PAM_BUF_ERR"}
USER = "ir-face-selftest-nouser"

lib = ctypes.CDLL(ctypes.util.find_library("pam"))


class Message(ctypes.Structure):
    _fields_ = [("msg_style", ctypes.c_int), ("msg", ctypes.c_char_p)]


class Response(ctypes.Structure):
    _fields_ = [("resp", ctypes.c_char_p), ("resp_retcode", ctypes.c_int)]


CONV = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_int, ctypes.POINTER(ctypes.POINTER(Message)),
                        ctypes.POINTER(ctypes.POINTER(Response)), ctypes.c_void_p)


class Conv(ctypes.Structure):
    _fields_ = [("conv", CONV), ("appdata_ptr", ctypes.c_void_p)]


prompted = []
libc = ctypes.CDLL(None)
libc.calloc.restype = ctypes.c_void_p
libc.strdup.restype = ctypes.c_void_p


@CONV
def conv(n, msgs, resp, _):
    arr = libc.calloc(n, ctypes.sizeof(Response))
    out = ctypes.cast(arr, ctypes.POINTER(Response))
    for i in range(n):
        if msgs[i].contents.msg_style in (PAM_PROMPT_ECHO_OFF, PAM_PROMPT_ECHO_ON):
            prompted.append(msgs[i].contents.msg)
            out[i].resp = ctypes.cast(libc.strdup(b"wrong-password"), ctypes.c_char_p)
    resp[0] = out
    return 0


service = sys.argv[1].encode()
handle = ctypes.c_void_p()
c = Conv(conv, None)
rc = lib.pam_start(service, USER.encode(), ctypes.byref(c), ctypes.byref(handle))
if rc != 0:
    print(f"pam_start failed: {rc}")
    sys.exit(1)
rc = lib.pam_authenticate(handle, 0)
lib.pam_end(handle, rc)
if rc in CONFIG_ERRORS:
    print(f"FAIL: configuration error {CONFIG_ERRORS[rc]} ({rc})")
    sys.exit(1)
if "--expect-success" in sys.argv[2:]:
    if rc != 0:
        print(f"FAIL: expected PAM_SUCCESS from the vendor stack, got rc={rc}")
        sys.exit(1)
    print("OK: vendor stack ran (PAM_SUCCESS)")
    sys.exit(0)
if not prompted:
    print(f"FAIL: no password prompt, vendor stack not reached (rc={rc})")
    sys.exit(1)
print(f"OK: vendor stack ran (prompt {prompted[0]!r}), rc={rc}")
