"""Config load, save, and override tests."""

from __future__ import annotations

import shutil
from pathlib import Path

from ndjson_helpers import ndjson_request
from negpy.domain.models import WorkspaceConfig


def test_open_reports_sidecar_without_negpy_deserialization_warning(sample_tiff: Path, tmp_path: Path, caplog) -> None:
    import logging

    from negswift_engine.render import open_asset
    from negswift_engine.sidecar_io import write_raw_sidecar

    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    write_raw_sidecar(str(frame), {"density": 1.2, "auto_density_uses_crop": False})

    with caplog.at_level(logging.WARNING):
        result = open_asset(str(frame))

    assert result["has_sidecar"] is True
    assert not any("Dropping unknown config keys" in record.message for record in caplog.records)


def test_load_config_defaults(sample_tiff: Path) -> None:
    msg = ndjson_request("load_config", {"path": str(sample_tiff)}, req_id="load-1")
    assert msg["ok"] is True
    result = msg["result"]
    assert result["has_sidecar"] is False
    config = result["config"]
    assert config["process_mode"] == "Color Negative"
    assert config["density"] == 1.0
    assert config["grade"] == 100.0
    assert config["auto_exposure"] is True
    assert config["auto_normalize_contrast"] is True
    assert config["saturation"] == 1.0
    assert config["analysis_buffer"] == 0.05
    # NegPy's default; the native engine has no channel unmix, so a sidecar must not ask desktop for one.
    assert config["crosstalk_strength"] == 0.0
    assert config["auto_density_uses_crop"] is True
    assert config["crop_from_auto"] is True
    assert config["dust_remove"] is False
    assert config["dust_threshold"] == 0.66
    assert config["dust_size"] == 4


def test_load_config_reports_sidecar(sample_tiff: Path, tmp_path: Path) -> None:
    from negswift_engine.sidecar_io import write_raw_sidecar

    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    write_raw_sidecar(str(frame), {"process_mode": "B&W Negative"})

    msg = ndjson_request("load_config", {"path": str(frame)}, req_id="load-sidecar")
    assert msg["ok"] is True
    result = msg["result"]
    assert result["has_sidecar"] is True
    assert result["config"]["process_mode"] == "B&W Negative"


def test_render_with_optical_dust_removal(sample_tiff: Path) -> None:
    params = {
        "path": str(sample_tiff),
        "prefer_gpu": False,
        "config": {
            "dust_remove": True,
            "dust_threshold": 0.55,
            "dust_size": 5,
        },
    }
    msg = ndjson_request("render", params, req_id="render-dust")
    assert msg["ok"] is True
    assert msg["result"]["width"] > 0


def test_save_dust_config_round_trip(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    overrides = {
        "dust_remove": True,
        "dust_threshold": 0.5,
        "dust_size": 6,
    }
    save_msg = ndjson_request(
        "save_config",
        {"path": str(frame), "config": overrides},
        req_id="dust-save",
    )
    assert save_msg["ok"] is True

    loaded = ndjson_request("load_config", {"path": str(frame)}, req_id="dust-load")["result"]["config"]
    assert loaded["dust_remove"] is True
    assert loaded["dust_threshold"] == 0.5
    assert loaded["dust_size"] == 6
    WorkspaceConfig.from_flat_dict(loaded)


def test_render_with_analysis_buffer(sample_tiff: Path) -> None:
    params = {
        "path": str(sample_tiff),
        "prefer_gpu": False,
        "config": {"analysis_buffer": 0.15, "auto_exposure": True},
    }
    msg = ndjson_request("render", params, req_id="render-buffer")
    assert msg["ok"] is True
    assert msg["result"]["width"] > 0


def test_render_bw_process_mode(sample_tiff: Path) -> None:
    params = {
        "path": str(sample_tiff),
        "prefer_gpu": False,
        "config": {"process_mode": "B&W Negative"},
    }
    msg = ndjson_request("render", params, req_id="render-bw")
    assert msg["ok"] is True
    assert msg["result"]["width"] > 0


def test_render_with_manual_exposure(sample_tiff: Path) -> None:
    params = {
        "path": str(sample_tiff),
        "prefer_gpu": False,
        "config": {
            "auto_exposure": False,
            "auto_normalize_contrast": False,
            "density": 1.4,
        },
    }
    msg = ndjson_request("render", params, req_id="render-manual")
    assert msg["ok"] is True
    assert msg["result"]["width"] > 0


def test_render_respects_auto_crop_disabled(sample_tiff: Path) -> None:
    params = {
        "path": str(sample_tiff),
        "prefer_gpu": False,
        "config": {"auto_crop_enabled": False},
    }
    msg = ndjson_request("render", params, req_id="render-no-autocrop")
    assert msg["ok"] is True
    assert msg["result"]["width"] > 0


def test_save_config_round_trip(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    overrides = {
        "density": 1.25,
        "wb_cyan": 0.1,
        "auto_exposure": False,
        "analysis_buffer": 0.18,
    }
    save_msg = ndjson_request(
        "save_config",
        {"path": str(frame), "config": overrides},
        req_id="save-1",
    )
    assert save_msg["ok"] is True
    sidecar_path = Path(save_msg["result"]["sidecar_path"])
    assert sidecar_path.exists()
    assert sidecar_path.suffix == ".negpy"

    load_msg = ndjson_request("load_config", {"path": str(frame)}, req_id="load-2")
    assert load_msg["ok"] is True
    loaded = load_msg["result"]["config"]
    assert loaded["density"] == 1.25
    assert loaded["wb_cyan"] == 0.1
    assert loaded["auto_exposure"] is False
    assert loaded["analysis_buffer"] == 0.18
    assert loaded["grade"] == 100.0


def test_save_config_merge_preserves_unset_fields(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    ndjson_request(
        "save_config",
        {"path": str(frame), "config": {"density": 1.1, "saturation": 0.8}},
        req_id="merge-save",
    )
    loaded = ndjson_request("load_config", {"path": str(frame)}, req_id="merge-load")["result"]["config"]
    assert loaded["density"] == 1.1
    assert loaded["saturation"] == 0.8
    assert loaded["grade"] == 100.0
    assert loaded["auto_exposure"] is True


def test_save_geometry_round_trip(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    overrides = {
        "rotation": 1,
        "fine_rotation": -2.5,
        "autocrop_ratio": "3:2",
        "crop_rect": [0.1, 0.15, 0.9, 0.85],
        "crop_from_auto": False,
    }
    save_msg = ndjson_request("save_config", {"path": str(frame), "config": overrides}, req_id="geo-save")
    assert save_msg["ok"] is True

    load_msg = ndjson_request("load_config", {"path": str(frame)}, req_id="geo-load")
    loaded = load_msg["result"]["config"]
    assert loaded["rotation"] == 1
    assert loaded["fine_rotation"] == -2.5
    assert loaded["autocrop_ratio"] == "3:2"
    assert loaded["crop_rect"] == [0.1, 0.15, 0.9, 0.85]

    WorkspaceConfig.from_flat_dict(loaded)


def test_save_heal_strokes_round_trip(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    stroke = [[[0.2, 0.3], [0.7, 0.8]], 6.0, 0.0, 0.0]
    overrides = {
        "manual_heal_strokes": [stroke],
        "manual_dust_size": 6,
    }
    save_msg = ndjson_request(
        "save_config",
        {"path": str(frame), "config": overrides},
        req_id="heal-save",
    )
    assert save_msg["ok"] is True

    loaded = ndjson_request("load_config", {"path": str(frame)}, req_id="heal-load")["result"]["config"]
    assert loaded["manual_dust_size"] == 6
    assert len(loaded["manual_heal_strokes"]) == 1
    assert loaded["manual_heal_strokes"][0][0] == [[0.2, 0.3], [0.7, 0.8]]
    WorkspaceConfig.from_flat_dict(loaded)


def test_auto_density_uses_crop_round_trip(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    overrides = {
        "crop_rect": [0.2, 0.2, 0.8, 0.8],
        "crop_from_auto": False,
        "auto_density_uses_crop": False,
    }
    save_msg = ndjson_request(
        "save_config",
        {"path": str(frame), "config": overrides},
        req_id="meter-save",
    )
    assert save_msg["ok"] is True

    loaded = ndjson_request("load_config", {"path": str(frame)}, req_id="meter-load")["result"]["config"]
    assert loaded["crop_rect"] == [0.2, 0.2, 0.8, 0.8]
    assert loaded["auto_density_uses_crop"] is False
    assert loaded.get("analysis_rect") in (None, [])

    WorkspaceConfig.from_flat_dict({k: v for k, v in loaded.items() if k != "auto_density_uses_crop"})


def test_reset_config_removes_sidecar(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    ndjson_request(
        "save_config",
        {"path": str(frame), "config": {"density": 1.5, "manual_crop_rect": [0.2, 0.2, 0.8, 0.8]}},
        req_id="pre-reset-save",
    )
    reset_msg = ndjson_request("reset_config", {"path": str(frame)}, req_id="reset-1")
    assert reset_msg["ok"] is True
    assert reset_msg["result"]["sidecar_removed"] is True

    loaded = ndjson_request("load_config", {"path": str(frame)}, req_id="post-reset-load")["result"]["config"]
    assert loaded["density"] == 1.0
    assert loaded.get("crop_rect") in (None, [])


def test_save_preserves_hidden_desktop_keys(sample_tiff: Path, tmp_path: Path) -> None:
    """NegSwift-subset save must not wipe desktop keys (CLAHE / toning / retouch)."""
    from negswift_engine.sidecar_io import write_raw_sidecar

    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    write_raw_sidecar(
        str(frame),
        {
            "density": 1.0,
            "clahe_strength": 0.4,
            "selenium_strength": 0.2,
            "scratch_lines": [[[0.1, 0.2], [0.3, 0.4]]],
        },
    )
    ndjson_request(
        "save_config",
        {"path": str(frame), "config": {"density": 1.3}},
        req_id="hidden-save",
    )
    loaded = ndjson_request("load_config", {"path": str(frame)}, req_id="hidden-load")["result"]["config"]
    assert loaded["density"] == 1.3
    assert loaded["clahe_strength"] == 0.4
    assert loaded["selenium_strength"] == 0.2
    assert loaded["scratch_lines"] == [[[0.1, 0.2], [0.3, 0.4]]]
    WorkspaceConfig.from_flat_dict({k: v for k, v in loaded.items() if k != "auto_density_uses_crop"})


def test_reset_config_without_sidecar(sample_tiff: Path, tmp_path: Path) -> None:
    frame = tmp_path / "frame.tif"
    shutil.copy(sample_tiff, frame)
    reset_msg = ndjson_request("reset_config", {"path": str(frame)}, req_id="reset-empty")
    assert reset_msg["ok"] is True
    assert reset_msg["result"]["sidecar_removed"] is False


def test_render_thumbnail_long_edge_honors_crop(sample_tiff: Path) -> None:
    base = {
        "path": str(sample_tiff),
        "prefer_gpu": False,
        "long_edge_px": 256,
        "crop_preview_full": False,
    }
    cropped = ndjson_request(
        "render",
        {**base, "config": {"crop_rect": [0.25, 0.25, 0.75, 0.75], "crop_from_auto": False}},
        req_id="thumb-crop",
    )
    full = ndjson_request("render", {**base, "config": {}}, req_id="thumb-full")
    assert cropped["ok"] is True
    assert full["ok"] is True
    crop_pixels = cropped["result"]["width"] * cropped["result"]["height"]
    full_pixels = full["result"]["width"] * full["result"]["height"]
    assert crop_pixels < full_pixels
    assert cropped["result"]["width"] < full["result"]["width"]
    assert cropped["result"]["height"] < full["result"]["height"]
