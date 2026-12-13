"""M18 gate: Python CPU vs Swift MAE when a sidecar carries a NegPy roll baseline.

Locks are the frame's own Python bounds shifted per channel, so each config moves the
print away from per-frame metering. Configs: luma average only, color average only,
both + roll Cast average, and manual D-min/D-max. All at the S8 pin. Exit 0 when every
MAE <= --max-mae.
"""

from __future__ import annotations

import argparse
import json
import sys
import tempfile
from pathlib import Path

import numpy as np
import tifffile
from compare_s4a_renders import _downsample_nearest, compare_print
from compare_s8_renders import S8_PIN


def _write_negative_tiff(path: Path, h: int = 240, w: int = 360, seed: int = 7) -> None:
    """Orange-masked C-41-like negative of a textured scene with a full density range and gray patches."""
    rng = np.random.default_rng(seed)
    y, x = np.mgrid[0:h, 0:w].astype(np.float32)
    scene = 0.01 + 0.8 * (x / w) ** 1.5 * (0.6 + 0.4 * np.cos(y / 9.0) * np.sin(x / 13.0))
    rgb = np.repeat(scene[..., None], 3, axis=2)
    rgb[20:90, 30:120] *= (1.3, 0.8, 0.7)
    rgb[140:220, 200:330] *= (0.7, 1.0, 1.3)
    rgb *= 1.0 + rng.normal(0, 0.03, rgb.shape)
    density = 0.65 * np.log10(np.clip(rgb, 1e-3, None) / 0.004)
    mask = np.array([0.85, 0.52, 0.33], dtype=np.float32)
    neg = np.clip(mask * 10.0 ** (-density), 0.0, 1.0)
    tifffile.imwrite(path, (neg * 65535.0 + 0.5).astype(np.uint16), photometric="rgb")


def _python_bounds(scan: Path, long_edge: int | None) -> tuple[list[float], list[float]]:
    from negpy.domain.models import WorkspaceConfig
    from negpy.infrastructure.loaders.tiff_loader import TiffLoader
    from negpy.services.rendering.image_processor import ImageProcessor

    from negswift_engine.metering import negpy_flat_for_pipeline

    wrapper, _meta = TiffLoader().load(str(scan))
    with wrapper as handle:
        rgb = np.asarray(handle.data, dtype=np.float32)
    if long_edge is not None:
        rgb = _downsample_nearest(rgb, long_edge)
    workspace = WorkspaceConfig.from_flat_dict(negpy_flat_for_pipeline(dict(S8_PIN)))
    _result, metrics = ImageProcessor().run_pipeline(
        rgb,
        workspace,
        "m18-bounds",
        render_size_ref=float(max(rgb.shape[0], rgb.shape[1])),
        prefer_gpu=False,
        wants_uv_grid=False,
    )
    b = metrics["log_bounds_base"]
    return [float(v) for v in b.floors], [float(v) for v in b.ceils]


def m18_configs(floors: list[float], ceils: list[float]) -> list[tuple[str, dict, str]]:
    # A warmer, denser roll than this frame: floors and ceils move unevenly per channel.
    locked_floors = [floors[0] + 0.06, floors[1] + 0.02, floors[2] - 0.04]
    locked_ceils = [ceils[0] - 0.03, ceils[1] + 0.05, ceils[2] + 0.02]
    span = [c - f for f, c in zip(floors, ceils)]

    def band(t: float, dr: float, db: float) -> list[float]:
        g = floors[1] + t * span[1]
        return [
            g + (floors[0] - floors[1]) + t * (span[0] - span[1]) + dr,
            g,
            g + (floors[2] - floors[1]) + t * (span[2] - span[1]) + db,
        ]

    pooled_axis = [band(0.5, 0.03, -0.02), band(0.8, 0.02, -0.01), band(0.2, 0.03, -0.03), 0.8, 0.7]
    roll = {"locked_floors": locked_floors, "locked_ceils": locked_ceils}

    def cfg(**extra) -> dict:
        out = dict(S8_PIN)
        out.update(roll)
        out.update(extra)
        return out

    return [
        ("M18-off", cfg(), "Locked values present, every average off: per-frame metering."),
        ("M18-luma", cfg(use_luma_average=True, use_color_average=False), "Roll luma average only."),
        ("M18-color", cfg(use_luma_average=False, use_color_average=True), "Roll color average only."),
        (
            "M18-both-cast",
            cfg(use_luma_average=True, use_color_average=True, use_cast_average=True, locked_neutral_axis=pooled_axis),
            "Roll luma + color + Cast average (pooled neutral axis).",
        ),
        (
            "M18-manual",
            cfg(manual_dmax=[f - 0.05 for f in floors], manual_dmin=[c + 0.04 for c in ceils]),
            "Manual D-max floors + D-min ceils, no roll average.",
        ),
    ]


def main() -> None:
    parser = argparse.ArgumentParser(description="M18 Python vs Swift roll-baseline MAE")
    parser.add_argument("--path", default=None, help="Optional scan; default is a synthetic C-41 negative")
    parser.add_argument("--long-edge", type=int, default=None)
    parser.add_argument("--max-mae", type=float, default=0.02)
    parser.add_argument("--out", help="Optional JSON report path")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="negswift-m18-") as tmp:
        if args.path is None:
            scan = Path(tmp) / "negative.tif"
            _write_negative_tiff(scan)
        else:
            scan = Path(args.path).expanduser().resolve()
            if not scan.is_file():
                print(f"scan not found: {scan}", file=sys.stderr)
                sys.exit(2)
        _run(scan, args)


def _run(scan: Path, args: argparse.Namespace) -> None:
    floors, ceils = _python_bounds(scan, args.long_edge)
    reports = [
        compare_print(scan, args.long_edge, config, name, args.max_mae, note)
        for name, config, note in m18_configs(floors, ceils)
    ]
    payload = {"ok": all(r["ok"] for r in reports), "frame_bounds": [floors, ceils], "reports": reports}
    print(json.dumps(payload, indent=2))
    if args.out:
        Path(args.out).write_text(json.dumps(payload, indent=2) + "\n")
    if not payload["ok"]:
        sys.exit(1)


if __name__ == "__main__":
    main()
