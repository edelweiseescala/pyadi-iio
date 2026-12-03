# Copyright (C) 2026 Analog Devices, Inc.
#
# SPDX short identifier: ADIBSD
"""PyInstaller runtime hook used by build_exe.py.

Puts the bundle directory first on PATH so pylibiio's
ctypes.util.find_library("libiio.dll") finds the bundled libiio.dll, and
libiio finds its bundled libxml2, libusb and libserialport.
"""
import os
import sys

if hasattr(sys, "_MEIPASS"):
    os.environ["PATH"] = sys._MEIPASS + os.pathsep + os.environ.get("PATH", "")
