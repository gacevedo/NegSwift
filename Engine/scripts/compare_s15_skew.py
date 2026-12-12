"""S15 gate: Square First (auto straighten), rotation only.

NegPy ``squared_geometry`` (keystone off) against Swift ``open`` with ``autocrop_square``.
Synthetic holder scans are turned by known tilts. Exit 0 when, for each tilt, both engines
trust or both reject the fit, and trusted angles agree within ``--tolerance`` degrees.
"""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
from pathlib import Path

import numpy as np
import tifffile
from compare_s11_renders import _stdio, _swift_bin

TILTS = (0.0, 0.8, 2.0, -3.0, 4.5, -7.0)
PIN = {
    "crop_from_auto": True,
    "auto_crop_enabled": True,
    "autocrop_ratio": "Free",
    "autocrop_offset": 0,
    "autocrop_square": True,
}


def _holder(h: int, w: int) -> np.ndarray:
    img = np.full((h, w, 3), 0.95, dtype=np.float32)
    fy1, fy2, fx1, fx2 = int(0.12 * h), int(0.88 * h), int(0.10 * w), int(0.90 * w)
    img[fy1:fy2, fx1:fx2] = 0.08
    iy1, iy2 = fy1 + int(0.05 * h), fy2 - int(0.05 * h)
    ix1, ix2 = fx1 + int(0.04 * w), fx2 - int(0.04 * w)
    yy, xx = np.mgrid[iy1:iy2, ix1:ix2]
    img[iy1:iy2, ix1:ix2] = (0.25 + 0.15 * np.sin(xx * 0.05) * np.cos(yy * 0.03))[..., None]
    return img


def _write_tilted(path: Path, tilt: float, h: int = 1200, w: int = 1800) -> None:
    from negpy.features.geometry.logic import apply_fine_rotation

    rgb = _holder(h, w)
    if tilt:
        rgb = apply_fine_rotation(rgb, tilt)
    tifffile.imwrite(path, (np.clip(rgb, 0, 1) * 65535.0 + 0.5).astype(np.uint16), photometric="rgb")


def _python_angle(path: Path) -> float | None:
    from compare_linear_decode import _python_linear
    from negpy.features.geometry import skew
    from negpy.features.geometry.models import GeometryConfig
    from negpy.features.process.models import ProcessMode

    rgb = _python_linear(path)
    geometry = GeometryConfig(crop_from_auto=True, autocrop_square=True)
    trusted = skew.trusted_frame_skew
    try:
        skew.trusted_frame_skew = lambda img, fit_keystone=True: trusted(img, fit_keystone=False)
        fit = skew.squared_geometry(rgb, geometry, ProcessMode.C41)
    finally:
        skew.trusted_frame_skew = trusted
    if fit is None:
        return None
    return float(fit[0].fine_rotation)


def main() -> None:
    parser = argparse.ArgumentParser(description="S15 Square First rotation parity")
    parser.add_argument("--tolerance", type=float, default=0.1, help="Max angle difference in degrees")
    parser.add_argument("--out", help="Optional JSON report path")
    parser.add_argument(
        "--scan",
        action="append",
        default=[],
        help="Real scan to compare as well (repeatable). Reported, not gated: lite's film box differs from NegPy's.",
    )
    args = parser.parse_args()

    swift = _swift_bin()
    reports = []
    with tempfile.TemporaryDirectory(prefix="negswift-s15-") as tmp:
        for tilt in TILTS:
            scan = Path(tmp) / f"tilt_{tilt:+.1f}.tif"
            _write_tilted(scan, tilt)
            py = _python_angle(scan)
            opened = _stdio(swift, "open", {"path": str(scan), "include_splash": True, "config": dict(PIN)}, "s15-open")
            assert opened.get("ok") is True, opened
            sw = (opened.get("result") or {}).get("suggested_fine_rotation")
            if py is None or sw is None:
                ok = py is None and sw is None
                delta = None
            else:
                delta = abs(py - float(sw))
                ok = delta <= args.tolerance
            reports.append({"tilt": tilt, "python": py, "swift": sw, "delta": delta, "ok": ok})
    for raw in args.scan:
        scan = Path(raw).expanduser().resolve()
        py = _python_angle(scan)
        opened = _stdio(swift, "open", {"path": str(scan), "config": dict(PIN)}, "s15-scan")
        sw = (opened.get("result") or {}).get("suggested_fine_rotation")
        delta = None if py is None or sw is None else abs(py - float(sw))
        agree = (py is None) == (sw is None) and (delta is None or delta <= args.tolerance)
        reports.append({"scan": scan.name, "python": py, "swift": sw, "delta": delta, "agree": agree, "gated": False})

    for row in reports:
        print(json.dumps(row))
    if args.out:
        Path(args.out).write_text(json.dumps(reports, indent=2))
    sys.exit(0 if all(row["ok"] for row in reports if "ok" in row) else 1)


if __name__ == "__main__":
    main()
