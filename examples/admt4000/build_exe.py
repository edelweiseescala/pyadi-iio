# Copyright (C) 2026 Analog Devices, Inc.
#
# SPDX short identifier: ADIBSD
"""Build admt4000_app.py into a standalone Windows executable with PyInstaller.

Run it with the Python environment that has the app's requirements
installed (requirements.txt here and in the pyadi-iio root, hds_pyside6
and pyinstaller):

    python build_exe.py              # dist/admt4000_app.exe, no console
    python build_exe.py --console    # keep a console to see tracebacks

The script can be run from any directory; all paths are relative to it.

What it adds on top of a plain "pyinstaller admt4000_app.py":

- --paths to the pyadi-iio root, so the adi package is bundled even when
  pyadi-iio is an editable install, which PyInstaller cannot follow.
- The hds_pyside6 assets (the ADI logo SVG is loaded at runtime).
- libiio.dll and the DLLs it depends on, plus a runtime hook that puts
  the bundle directory first on PATH, so pylibiio's find_library() loads
  the bundled libiio and the exe runs on a PC without libiio installed.
- Excludes for the large Qt modules the GUI does not use.
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
PYADI_ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
APP = os.path.join(HERE, "admt4000_app.py")
RTHOOK = os.path.join(HERE, "rthook_libiio_path.py")

# libiio.dll and its dependencies as installed by the libiio Windows
# installer. libiio.dll is required; the others are bundled when present.
LIBIIO_DLL = "libiio.dll"
LIBIIO_DEPS = [
    "libxml2.dll",
    "libxml2-2.dll",
    "libusb-1.0.dll",
    "libserialport-0.dll",
]

# Qt modules pulled in by PySide6 that the GUI (QtCore, QtGui, QtWidgets,
# QtSvgWidgets) never imports.
EXCLUDED_QT_MODULES = [
    "QtWebEngineCore",
    "QtWebEngineWidgets",
    "QtWebEngineQuick",
    "QtWebChannel",
    "QtPdf",
    "QtPdfWidgets",
    "QtQml",
    "QtQuick",
    "QtQuickWidgets",
    "Qt3DCore",
    "QtMultimedia",
    "QtCharts",
    "QtDataVisualization",
    "QtGraphs",
    "QtSql",
    "QtTest",
    "QtDesigner",
]


def find_libiio_dlls(libiio_dir):
    """Return the libiio DLL paths to bundle, or exit if libiio.dll is missing."""
    main_dll = os.path.join(libiio_dir, LIBIIO_DLL)
    if not os.path.isfile(main_dll):
        sys.exit(
            f"error: {LIBIIO_DLL} not found in {libiio_dir}. Install libiio "
            "v0.x, or pass --libiio-dir, or --no-libiio to rely on the libiio "
            "installed on the target PC."
        )
    dlls = [main_dll]
    for name in LIBIIO_DEPS:
        path = os.path.join(libiio_dir, name)
        if os.path.isfile(path):
            dlls.append(path)
        else:
            print(f"note: {name} not found in {libiio_dir}, not bundled")
    return dlls


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument(
        "--console",
        action="store_true",
        help="build a console exe that prints tracebacks (for debugging)",
    )
    parser.add_argument(
        "--libiio-dir",
        default=os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32"),
        help="directory holding libiio.dll and its DLLs (default: System32)",
    )
    parser.add_argument(
        "--no-libiio",
        action="store_true",
        help="do not bundle libiio; the target PC must have libiio installed",
    )
    args = parser.parse_args()

    if sys.platform != "win32":
        sys.exit("error: this script builds a Windows executable; run it on Windows")

    build_dir = os.path.join(HERE, "build")
    cmd = [
        sys.executable,
        "-m",
        "PyInstaller",
        "--noconfirm",
        "--clean",
        "--onefile",
        "--console" if args.console else "--windowed",
        "--name",
        "admt4000_app",
        "--distpath",
        os.path.join(HERE, "dist"),
        "--workpath",
        build_dir,
        "--specpath",
        build_dir,
        "--paths",
        PYADI_ROOT,
        "--collect-data",
        "hds_pyside6",
    ]
    if not args.no_libiio:
        for dll in find_libiio_dlls(args.libiio_dir):
            cmd += ["--add-binary", f"{dll}{os.pathsep}."]
        cmd += ["--runtime-hook", RTHOOK]
    for module in EXCLUDED_QT_MODULES:
        cmd += ["--exclude-module", f"PySide6.{module}"]
    cmd.append(APP)

    try:
        subprocess.run(cmd, cwd=HERE, check=True)
    except FileNotFoundError:
        sys.exit(f"error: could not run {sys.executable}")
    except subprocess.CalledProcessError as err:
        sys.exit(
            f"error: PyInstaller failed ({err.returncode}). Is it installed? "
            "pip install pyinstaller"
        )
    print(f"\nBuilt {os.path.join(HERE, 'dist', 'admt4000_app.exe')}")


if __name__ == "__main__":
    main()
