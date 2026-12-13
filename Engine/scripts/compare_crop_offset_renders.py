"""Crop Offset gate: Python CPU vs Swift MAE for autocrop_offset with and without a crop.

NegPy insets its active ROI by Crop Offset (preview px, scaled by long edge / 1600) whether a
crop_rect is stored or not, and meters that inset region. The synthetic negative carries a clear
rebate strip at the border, so an inset that is missed changes both the frame size and the bounds.
All at the S8 pin. Exit 0 when every MAE <= --max-mae and each inset size matches NegPy.
"""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
from pathlib import Path

import numpy as np
import tifffile
from compare_s4a_renders import compare_print
from compare_s8_renders import S8_PIN

OFFSET = 12


def _write_negative_tiff(path: Path, h: int = 1067, w: int = 1600, seed: int = 11) -> None:
    """C-41-like negative of a textured scene, with a clear film-base strip along every edge."""
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    scene = 0.01 + 0.8 * (x / w) ** 1.5 * (0.6 + 0.4 * np.cos(y / 27.0) * np.sin(x / 39.0))
    rgb = np.repeat(scene[..., None], 3, axis=2)
    rgb[60:270, 90:360] *= (1.3, 0.8, 0.7)
    rgb[420:660, 600:990] *= (0.7, 1.0, 1.3)
    rgb *= 1.0 + rng.normal(0, 0.03, rgb.shape)
    density = 0.65 * np.log10(np.clip(rgb, 1e-3, None) / 0.004)
    mask = np.array([0.85, 0.52, 0.33], dtype=np.float32)
    neg = np.clip(mask * 10.0 ** (-density), 0.0, 1.0)
    strip = 8
    for sl in (np.s_[:strip], np.s_[-strip:]):
        neg[sl, :] = mask
        neg[:, sl] = mask
    tifffile.imwrite(path, (neg * 65535.0 + 0.5).astype(np.uint16), photometric="rgb")


def _auto_crop(rect: list[float]) -> dict:
    """A resolved auto crop: the detection key NegPy would store, so no engine re-detects."""
    from negpy.domain.models import WorkspaceConfig
    from negpy.features.geometry.logic import autocrop_detection_key

    # A float fine_rotation, as a saved sidecar holds: the key prints it as "0.0", not "0".
    crop = {"crop_rect": rect, "crop_from_auto": True, "fine_rotation": 0.0, "autocrop_offset": OFFSET}
    key = autocrop_detection_key(WorkspaceConfig.from_flat_dict({**S8_PIN, **crop}).geometry)
    return {**crop, "crop_detect_key": key}


def _inset_dims(h: int, w: int, offset: int) -> tuple[int, int]:
    from negpy.features.geometry.logic import apply_margin_to_roi

    y1, y2, x1, x2 = apply_margin_to_roi((0, h, 0, w), h, w, offset * max(h, w) / 1600.0)
    return y2 - y1, x2 - x1


def main() -> None:
    parser = argparse.ArgumentParser(description="Crop Offset Python vs Swift MAE")
    parser.add_argument("--max-mae", type=float, default=0.02)
    parser.add_argument("--out", help="Optional JSON report path")
    args = parser.parse_args()

    variants = (
        ("offset-0", None, {"autocrop_offset": 0}, "No crop, no offset: the full frame."),
        ("offset", None, {"autocrop_offset": OFFSET}, "No crop: NegPy insets and meters the full frame."),
        ("offset-800", 800, {"autocrop_offset": OFFSET}, "No crop at an 800 px long edge: the inset scales."),
        (
            "manual-crop-offset",
            None,
            {"crop_rect": [0.1, 0.12, 0.92, 0.9], "crop_from_auto": False, "autocrop_offset": OFFSET},
            "Stored manual crop + offset.",
        ),
        (
            "auto-crop-offset",
            None,
            _auto_crop([0.1, 0.12, 0.92, 0.9]),
            "Resolved auto crop + offset: meters the inset.",
        ),
    )
    reports = []
    ok = True
    with tempfile.TemporaryDirectory(prefix="negswift-offset-") as tmp:
        scan = Path(tmp) / "negative.tif"
        _write_negative_tiff(scan)
        for name, long_edge, overrides, note in variants:
            config = {**S8_PIN, **overrides}
            report = compare_print(scan, long_edge, config, name, args.max_mae, note)
            report["overrides"] = overrides
            if name.startswith("offset") and "width" in report:
                full = (1067, 1600) if long_edge is None else (534, 800)
                want = _inset_dims(*full, overrides["autocrop_offset"])
                report["expected_dims"] = [want[1], want[0]]
                report["dims_ok"] = (report["height"], report["width"]) == want
                report["ok"] = report["ok"] and report["dims_ok"]
            reports.append(report)
            ok = ok and bool(report.get("ok"))
            print(json.dumps(report, indent=2))

    summary = {"ok": ok, "variants": reports}
    if args.out:
        Path(args.out).write_text(json.dumps(summary, indent=2) + "\n")
    if not ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
