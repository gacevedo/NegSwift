"""Preview render — shared by CLI and NDJSON protocol."""

from __future__ import annotations

import base64
import io
import threading
from pathlib import Path
from typing import Any

import numpy as np
from negpy.domain.models import WorkspaceConfig
from negpy.features.geometry.logic import autocrop_detection_key, resolve_autocrop_rect
from negpy.features.process.logic import effective_linear_raw
from negpy.infrastructure.display.color_mgmt import apply_display_transform
from negpy.infrastructure.display.color_spaces import WORKING_COLOR_SPACE
from negpy.infrastructure.gpu.resources import GPUTexture
from negpy.kernel.image.logic import float_to_uint8
from negpy.kernel.system.config import APP_CONFIG, DEFAULT_WORKSPACE_CONFIG
from negpy.services.rendering.image_processor import ImageProcessor
from negpy.services.rendering.preview_manager import PreviewManager
from PIL import Image

from negswift_engine.file_hash_cache import cached_file_hash, clear_file_hash_cache
from negswift_engine.jobs import JobCancelled
from negswift_engine.metering import (
    _has_manual_crop_rect,
    default_auto_density_uses_crop,
    negpy_flat_for_pipeline,
    negpy_flat_for_save,
    negswift_sidecar_extras,
)
from negswift_engine.sidecar_io import clear_sidecar_cache, delete_sidecar, read_raw_sidecar, write_raw_sidecar

DEFAULT_PREVIEW_JPEG_QUALITY = 90
SPLASH_JPEG_QUALITY = 85
VALID_PREVIEW_FORMATS = frozenset({"png", "jpeg"})
_PREVIEW_METRIC_KEYS = frozenset({"gpu_fallback", "autocrop_resolved_rect", "autocrop_resolved_key"})


def _check_cancel(cancel: threading.Event | None) -> None:
    if cancel is not None and cancel.is_set():
        raise JobCancelled()


def _use_camera_wb(config: WorkspaceConfig) -> bool:
    """Match export decode and NegPy desktop preview: neutral only when linear_raw is on."""
    return not effective_linear_raw(config.process)


def _detected_crop_rect(metrics: dict[str, Any], frame_width: int, frame_height: int) -> list[float] | None:
    """Map NegPy ``active_roi`` (y1, y2, x1, x2) pixels to normalized manual crop coords."""
    roi = metrics.get("active_roi")
    if not roi or len(roi) != 4:
        return None
    if frame_width <= 0 or frame_height <= 0:
        return None
    y1, y2, x1, x2 = (float(v) for v in roi)
    return [x1 / frame_width, y1 / frame_height, x2 / frame_width, y2 / frame_height]


_processor: ImageProcessor | None = None
_preview_manager: PreviewManager | None = None
_active_asset_path: str | None = None
# Preview and thumbnail renders run on separate engine threads; the shared
# ImageProcessor GPU pool must not be torn down while another render holds textures.
_pipeline_lock = threading.Lock()


def _processor_instance() -> ImageProcessor:
    global _processor
    if _processor is None:
        _processor = ImageProcessor()
    return _processor


def _preview_manager_instance() -> PreviewManager:
    global _preview_manager
    if _preview_manager is None:
        _preview_manager = PreviewManager()
    return _preview_manager


def reset_render_cache() -> None:
    """Drop singleton processor/preview manager — benchmarks and tests only."""
    global _processor, _preview_manager, _active_asset_path
    with _pipeline_lock:
        if _processor is not None:
            _processor.cleanup(release_source_cache=True, collect=True)
        _processor = None
        _preview_manager = None
        _active_asset_path = None
    clear_file_hash_cache()
    clear_sidecar_cache()


def _evict_source_cache_if_asset_changed(path: str) -> None:
    """Release NegPy source cache when switching to a different scan."""
    global _active_asset_path
    resolved = str(Path(path).resolve())
    if _active_asset_path is not None and _active_asset_path != resolved:
        proc = _processor
        if proc is not None:
            proc.cleanup(release_source_cache=True, collect=True)
    _active_asset_path = resolved


# Lite-shell overrides on NegPy DEFAULT_WORKSPACE_CONFIG (match native default_workspace.json).
_NEGSWIFT_LITE_DEFAULTS: dict[str, Any] = {
    "grade": 100.0,
    "crosstalk_strength": 0.5,
    "autocrop_ratio": "3:2",
    "autocrop_offset": 1,
    "auto_density_uses_crop": True,
    "crop_from_auto": True,
}


def _base_flat_dict(path: str) -> dict[str, Any]:
    raw = read_raw_sidecar(path)
    if raw is not None:
        return dict(raw)
    flat = DEFAULT_WORKSPACE_CONFIG.to_dict()
    flat.update(_NEGSWIFT_LITE_DEFAULTS)
    return flat


def load_config_dict(path: str) -> dict[str, Any]:
    has_sidecar = read_raw_sidecar(path) is not None
    flat = _base_flat_dict(path)
    if "auto_density_uses_crop" not in flat:
        flat["auto_density_uses_crop"] = True
    if "crop_from_auto" not in flat and "auto_crop_enabled" not in flat:
        flat["crop_from_auto"] = True
    return {"config": flat, "has_sidecar": has_sidecar}


def resolve_config(path: str, overrides: dict[str, Any] | None = None) -> WorkspaceConfig:
    flat = _base_flat_dict(path)
    if overrides:
        flat.update(overrides)
    return WorkspaceConfig.from_flat_dict(negpy_flat_for_pipeline(flat))


def save_config_dict(path: str, overrides: dict[str, Any] | None = None) -> dict[str, Any]:
    """Merge overrides onto stored/default config and write a ``.negpy`` sidecar."""
    flat = _base_flat_dict(path)
    if overrides:
        flat.update(overrides)
    extras = negswift_sidecar_extras(flat)
    if "auto_density_uses_crop" not in extras:
        extras["auto_density_uses_crop"] = default_auto_density_uses_crop(flat)
    config = WorkspaceConfig.from_flat_dict(negpy_flat_for_save(flat))
    payload = config.to_dict()
    payload.update(extras)
    sidecar_path = write_raw_sidecar(path, payload)
    return {"sidecar_path": sidecar_path}


def reset_config_dict(path: str) -> dict[str, Any]:
    """Delete the frame sidecar so the next load uses NegPy defaults."""
    removed = delete_sidecar(path)
    return {"sidecar_removed": removed}


def _splash_payload_from_buffer(splash_buf: np.ndarray, splash_dims: tuple[int, int]) -> dict[str, Any]:
    rgb = splash_buf[:, :, :3] if splash_buf.ndim == 3 else splash_buf
    u8 = float_to_uint8(np.ascontiguousarray(rgb.astype(np.float32, copy=False)))
    jpeg_bytes, _ = _encode_preview_raster(u8, "jpeg", SPLASH_JPEG_QUALITY)
    return {
        "splash_width": splash_dims[1],
        "splash_height": splash_dims[0],
        "splash_jpeg_base64": base64.standard_b64encode(jpeg_bytes).decode("ascii"),
    }


def _suggest_auto_crop_payload(buffer: np.ndarray, flat: dict[str, Any]) -> dict[str, Any]:
    """Detect film border once on the warmed preview buffer (NegPy open path)."""
    if _has_manual_crop_rect(flat):
        return {}
    crop_from_auto = bool(flat.get("crop_from_auto", False)) or bool(flat.get("auto_crop_enabled", False))
    if not crop_from_auto:
        return {}
    config = WorkspaceConfig.from_flat_dict(negpy_flat_for_pipeline(flat))
    geom = config.geometry
    if geom.crop_rect is not None:
        return {}
    rect = resolve_autocrop_rect(buffer, geom, APP_CONFIG.preview_render_size)
    if rect is None:
        return {}
    return {
        "suggested_crop_rect": [float(v) for v in rect],
        "crop_detect_key": autocrop_detection_key(geom),
    }


def _flat_for_open(path: str, config_overrides: dict[str, Any] | None) -> dict[str, Any]:
    flat = _base_flat_dict(path)
    if config_overrides:
        flat.update(config_overrides)
    return flat


def open_asset(
    path: str,
    *,
    include_splash: bool = False,
    config_overrides: dict[str, Any] | None = None,
) -> dict[str, Any]:
    with _pipeline_lock:
        _evict_source_cache_if_asset_changed(path)
    pm = _preview_manager_instance()
    f_hash = cached_file_hash(path)
    open_flat = _flat_for_open(path, config_overrides)
    open_config = WorkspaceConfig.from_flat_dict(negpy_flat_for_pipeline(open_flat))
    use_camera_wb = _use_camera_wb(open_config)
    if include_splash:
        splash_pair, linear = pm.load_splash_and_linear(
            path,
            color_space=WORKING_COLOR_SPACE,
            file_hash=f_hash,
            use_camera_wb=use_camera_wb,
        )
        buffer, dims, _meta = linear
    else:
        splash_pair = None
        buffer, dims, _meta = pm.load_linear_preview(
            path,
            color_space=WORKING_COLOR_SPACE,
            file_hash=f_hash,
            use_camera_wb=use_camera_wb,
        )
    result: dict[str, Any] = {
        "path": path,
        "hash": f_hash,
        "width": dims[1] if dims else buffer.shape[1],
        "height": dims[0] if dims else buffer.shape[0],
        "has_sidecar": read_raw_sidecar(path) is not None,
    }
    if splash_pair is not None:
        splash_buf, splash_dims = splash_pair
        result.update(_splash_payload_from_buffer(splash_buf, splash_dims))
    result.update(_suggest_auto_crop_payload(buffer, open_flat))
    return result


def _slim_preview_metrics(
    metrics: dict[str, Any],
    *,
    frame_width: int,
    frame_height: int,
    crop_preview_full: bool,
) -> dict[str, Any]:
    slim = {key: metrics[key] for key in _PREVIEW_METRIC_KEYS if key in metrics}
    # NegPy 0.70+: ``autocrop_resolved`` is an ArmedCrop; expose the prior wire keys.
    resolved = metrics.get("autocrop_resolved")
    if resolved is not None:
        rect = getattr(resolved, "rect", None)
        key = getattr(resolved, "key", None)
        if rect is not None and "autocrop_resolved_rect" not in slim:
            slim["autocrop_resolved_rect"] = [float(v) for v in rect]
        if key is not None and "autocrop_resolved_key" not in slim:
            slim["autocrop_resolved_key"] = key
        skew = getattr(resolved, "skew", None)
        if skew is not None:
            slim["autocrop_resolved_fine_rotation"] = float(skew[0])
        if getattr(resolved, "squared", False):
            slim["autocrop_squared"] = True
    if crop_preview_full:
        detected = _detected_crop_rect(metrics, frame_width, frame_height)
        if detected is not None:
            slim["detected_crop_rect"] = detected
    return slim


def _render_preview_raster_preview_manager(
    path: str,
    config: WorkspaceConfig,
    f_hash: str,
    preview_size: float,
    prefer_gpu: bool,
    cancel: threading.Event | None,
    *,
    crop_preview_full: bool = False,
    readback_metrics: bool = False,
) -> tuple[np.ndarray, int, int, dict[str, Any]]:
    """Fast path: PreviewManager decode + ``run_pipeline`` (strip thumbs, crop-tool overlay)."""
    _check_cancel(cancel)
    load_full_res = preview_size > float(APP_CONFIG.preview_render_size)
    pm = _preview_manager_instance()
    buffer, _dims, meta = pm.load_linear_preview(
        path,
        color_space=WORKING_COLOR_SPACE,
        file_hash=f_hash,
        use_camera_wb=_use_camera_wb(config),
        full_resolution=load_full_res,
    )
    _check_cancel(cancel)
    ir_buffer = meta.get("ir_preview")

    processor = _processor_instance()
    result, metrics = processor.run_pipeline(
        buffer,
        config,
        f_hash,
        render_size_ref=preview_size,
        prefer_gpu=prefer_gpu and APP_CONFIG.use_gpu,
        readback_metrics=readback_metrics,
        ir_buffer=ir_buffer,
        crop_preview_full=crop_preview_full,
    )

    if isinstance(result, GPUTexture):
        rgb = np.ascontiguousarray(result.readback()[:, :, :3])
    elif isinstance(result, np.ndarray):
        rgb = result[:, :, :3] if result.ndim == 3 and result.shape[2] >= 3 else result
    else:
        raise TypeError(f"Unexpected pipeline result type: {type(result)!r}")

    rgb = apply_display_transform(rgb.astype(np.float32, copy=False), WORKING_COLOR_SPACE)
    u8 = float_to_uint8(rgb)
    frame_h, frame_w = u8.shape[:2]
    long_edge = max(frame_h, frame_w)
    if long_edge > preview_size:
        scale = preview_size / long_edge
        target_w = max(1, int(frame_w * scale))
        target_h = max(1, int(frame_h * scale))
        # NegPy 0.70+ no longer depends on OpenCV; BOX matches INTER_AREA on a shrink.
        u8 = np.asarray(
            Image.fromarray(u8).resize((target_w, target_h), Image.Resampling.BOX),
            dtype=np.uint8,
        )
    h, w = u8.shape[:2]

    slim_metrics = _slim_preview_metrics(
        metrics,
        frame_width=frame_w,
        frame_height=frame_h,
        crop_preview_full=crop_preview_full,
    )
    return u8, w, h, slim_metrics


def _render_preview_raster_crop_tool(
    path: str,
    config: WorkspaceConfig,
    f_hash: str,
    preview_size: float,
    prefer_gpu: bool,
    cancel: threading.Event | None,
    *,
    readback_metrics: bool = False,
) -> tuple[np.ndarray, int, int, dict[str, Any]]:
    """Crop-tool overlay: full uncropped frame + ``detected_crop_rect`` metrics."""
    return _render_preview_raster_preview_manager(
        path,
        config,
        f_hash,
        preview_size,
        prefer_gpu,
        cancel,
        crop_preview_full=True,
        readback_metrics=readback_metrics,
    )


def render_preview_raster(
    path: str,
    config_overrides: dict[str, Any] | None = None,
    long_edge_px: int | None = None,
    prefer_gpu: bool = True,
    crop_preview_full: bool = False,
    fast_preview: bool = False,
    cancel: threading.Event | None = None,
) -> tuple[np.ndarray, int, int, dict[str, Any]]:
    """Run the NegPy preview pipeline; return RGB uint8 raster, width, height, metrics."""
    _ = fast_preview  # IPC flag for strip-thumbnail job classification; same path as canvas.
    with _pipeline_lock:
        _check_cancel(cancel)
        _evict_source_cache_if_asset_changed(path)
        _check_cancel(cancel)
        config = resolve_config(path, config_overrides)
        _check_cancel(cancel)
        f_hash = cached_file_hash(path)
        _check_cancel(cancel)
        preview_size = float(long_edge_px or APP_CONFIG.preview_render_size)
        readback_metrics = not fast_preview
        if crop_preview_full:
            return _render_preview_raster_crop_tool(
                path, config, f_hash, preview_size, prefer_gpu, cancel, readback_metrics=readback_metrics
            )
        return _render_preview_raster_preview_manager(
            path,
            config,
            f_hash,
            preview_size,
            prefer_gpu,
            cancel,
            crop_preview_full=False,
            readback_metrics=readback_metrics,
        )


def render_preview_png(
    path: str,
    config_overrides: dict[str, Any] | None = None,
    long_edge_px: int | None = None,
    prefer_gpu: bool = True,
    crop_preview_full: bool = False,
    fast_preview: bool = False,
    cancel: threading.Event | None = None,
) -> tuple[bytes, int, int, dict[str, Any]]:
    """Run the NegPy preview pipeline; return PNG bytes, width, height, metrics."""
    u8, w, h, metrics = render_preview_raster(
        path,
        config_overrides=config_overrides,
        long_edge_px=long_edge_px,
        prefer_gpu=prefer_gpu,
        crop_preview_full=crop_preview_full,
        fast_preview=fast_preview,
        cancel=cancel,
    )
    image_bytes, _ = _encode_preview_raster(u8, "png", DEFAULT_PREVIEW_JPEG_QUALITY)
    return image_bytes, w, h, metrics


def _encode_preview_raster(u8: np.ndarray, preview_format: str, jpeg_quality: int) -> tuple[bytes, str]:
    """Encode RGB uint8 raster as PNG or JPEG bytes."""
    if preview_format == "jpeg":
        img = Image.fromarray(u8, mode="RGB")
        out = io.BytesIO()
        img.save(out, format="JPEG", quality=jpeg_quality)
        return out.getvalue(), "jpeg"
    png = Image.fromarray(u8, mode="RGB")
    out = io.BytesIO()
    png.save(out, format="PNG")
    return out.getvalue(), "png"


def render_preview_base64(
    path: str,
    config_overrides: dict[str, Any] | None = None,
    long_edge_px: int | None = None,
    prefer_gpu: bool = True,
    crop_preview_full: bool = False,
    fast_preview: bool = False,
    preview_format: str = "png",
    jpeg_quality: int = DEFAULT_PREVIEW_JPEG_QUALITY,
    cancel: threading.Event | None = None,
) -> dict[str, Any]:
    if preview_format not in VALID_PREVIEW_FORMATS:
        raise ValueError(f"preview_format must be one of {sorted(VALID_PREVIEW_FORMATS)}")
    u8, width, height, metrics = render_preview_raster(
        path,
        config_overrides=config_overrides,
        long_edge_px=long_edge_px,
        prefer_gpu=prefer_gpu,
        crop_preview_full=crop_preview_full,
        fast_preview=fast_preview,
        cancel=cancel,
    )
    image_bytes, fmt = _encode_preview_raster(u8, preview_format, jpeg_quality)
    payload: dict[str, Any] = {
        "width": width,
        "height": height,
        "preview_format": fmt,
        "metrics": metrics,
    }
    if fmt == "jpeg":
        payload["jpeg_base64"] = base64.standard_b64encode(image_bytes).decode("ascii")
    else:
        payload["png_base64"] = base64.standard_b64encode(image_bytes).decode("ascii")
    return payload
