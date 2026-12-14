# NegSwift — macOS Lite Shell Plan

A macOS-only SwiftUI app that reuses **upstream NegPy** as a drop-in processing engine. The shipping path has no algorithm fork: NegSwift owns UI, orchestration, and packaging; NegPy owns pixels, pipeline, and file formats.

**Native engine exception:** `Packages/NegSwiftEngine` is an approved third implementation of the **NegSwift lite** path (CPU-first, Python as oracle). Do not copy NegPy sources into `App/`. Milestones **S0–S14** are in §14; **M16** removes runtime dual-engine switching (build-time selection, Swift default). This file also keeps the M0–M16 lite-shell roadmap.

**License:** GPL-3.0 for the whole shipped product (Swift shell + native engine). NegPy is GPL-3.0 and remains the dev parity oracle; source availability applies to NegSwift’s own code.

---

## Plan status (last updated: 2026-12-13)

NegPy **0.71.1** oracle pin (bumped from 0.70.0 with the native port of NegPy's symmetric block-median trim, so auto bounds no longer change when an odd-sized frame is flipped or turned; 0.71 otherwise changes only desktop UI, rolls and scanners). Native **P0** (signed off at 0.70.0); **P1** edit-path parity (Oklab sat, knee warp, heal paint gate) signed off — automated and human rows in [docs/MANUAL_TEST_CHECKLIST.md](docs/MANUAL_TEST_CHECKLIST.md).

| Milestone | Status | Notes |
|-----------|--------|-------|
| **M0** Bootstrap | **Done** | `Makefile`; GitHub CI |
| **M1** Engine CLI | **Done** | `info`, `open`; `tests/test_cli.py` |
| **M2** Render PNG | **Done** | `render` CLI; `tests/test_render.py` |
| **M3** NDJSON daemon | **Done** | `serve --stdio`, `serve --socket`, `cancel`; Unix socket for production |
| **M4** Swift + preview | **Done** | Engine spawn, Open File → canvas |
| **M5** Film strip | **Done** | Import Folder, lazy thumbnails |
| **M6** Controls | **Done** | Sliders, process mode, debounced preview |
| **M7** Persist | **Done** | `save_config`, debounced `.negpy` sidecars |
| **M8** Crop | **Done** | Crop overlay, rotation, aspect ratio, fine rotation |
| **M9** Export | **Done** | Engine `export`, Swift export sheet |
| **M9b** NegPy submodule | **Done** | `Vendor/NegPy` @ 0.71.1, CI, `uv.lock` |
| **M10** Bundle | **Done** (superseded) | Was PyInstaller bundle; release is Swift-only; NegPy dev oracle only |
| M11 | **Done** | DnD edge cases verified; ⇧C crop shortcut; crop overlay sync on 90° rotate |
| **M12** Performance | **Done** | Phases 0–5 done (JPEG preview IPC, instant revisit); manual benches on a real ≥20 MP scan done |
| **M13** Scratch Tool | **Done** | Polyline scratch/hair heal; sidebar Scratch panel; ⇧S; M13b ⌘Z undo last heal |
| **M14** Batch export | **Done** | Sheet scope + tests — [docs/BATCH_EXPORT.md](docs/BATCH_EXPORT.md) |
| **M15** Zone tone controls | **Done** | Shadows/Highlights Density + Shadows/Highlights Grade (ISO-R split grade), same as NegPy Tone panel |
| **M16** Build-time engine | **Done** | Runtime toggle removed; **Swift default**; oracle via `NegSwift-Python` scheme. See §7 M16, [docs/ENGINE_SELECTION.md](docs/ENGINE_SELECTION.md) |
| **M17** Auto-orient (people and pets) | **In** (automated) | NegSwift-only, not in NegPy. `AutoOrient` (Vision on a quick 512 px positive of the `open` detection buffer) picks the quarter turn before auto crop, once per new scan: face roll first, human body pose (neck and shoulders, all four orientations) when no face settles it, then animal body pose (lying or standing cats and dogs, body across the frame head-up) when the animal recognizer finds one. Frames without people or pets stay as scanned. Preferences **Turn people and pets upright**, on by default. Swift backend only; sidecar extras `negswift_auto_orient` / `negswift_auto_orient_checked`. |
| **M18** Roll-average parity | **Done** | Swift engine renders with the roll baseline a NegPy desktop sidecar carries (`use_luma_average` / `use_color_average` + `locked_floors` / `locked_ceils`), the roll Cast average (`use_cast_average` / `locked_neutral_axis`, C-41) and manual D-min/D-max. `RollBaseline.swift`; `make compare-m18`. Human rows done. See §7 M18 |
| **M19** Match frames on this roll | **Dropped** (2026-12-12) | Built and tested, then removed: a roll baseline overrides per-frame Auto Density, which already suits each frame, and threw well-exposed frames off. Roll matching stays a NegPy desktop feature; NegSwift renders its result (M18). See §7 M19 |
| **M21** Hold to compare + clipping overlay | **In progress** | Hold to compare done: hold `\` for default settings at the same framing (Swift-only, memoized per frame). Clipping overlay planned. See §7 M21 |
| **S0–S15** Native Swift engine | **S13 done** | S13a–m done (through export perf), human rows done. Optional **S13l** (Metal dust / autocrop / histograms) only if profiling shows hot CPU stages. S14 RAW look is in. S15 Square First (rotation only) is in. Crop Offset (`autocrop_offset`) is NegPy's active ROI: it insets a frame with no crop too, and the meters read the inset region (`make compare-crop-offset`). `crop_to_valid` is not ported. See §14 |

**Resume here:** **release smoke** (M10 checklist) and sign/notarize per [docs/RELEASE.md](docs/RELEASE.md). Native engine **S13m** export perf is in (`target_px` prints at export long edge, reuses preview cache, `make compare-s9-target`, `ExportPerfTests`). Full-res `original` export and JPEG/TIFF encode still use CPU readback by design.

**Verify:** `make test` · `make build-app` (Swift default; no `make sync` required) · `make build-release` · copy `.app` to Mac without Python.

---

## 1. Goals

| Goal | Detail |
|------|--------|
| **Simpler UI** | Import → preview → essential sliders → export. No scanner tabs, dodge/burn editor, gear library, contact sheets, etc. in v1. |
| **Drop-in NegPy** | Engine imports `negpy` from a path/git/PyPI dependency. Upstream updates = bump dependency, re-run tests. |
| **Incremental delivery** | Each milestone produces something you can run and **manually verify** before the next. |
| **Edit compatibility** | Same `WorkspaceConfig` JSON, `.negpy` sidecars, and optional shared `edits.db` as desktop NegPy. |
| **macOS first** | Metal via NegPy’s existing `wgpu` path; native SwiftUI chrome; ColorSync-friendly preview. |

### Non-goals (lite v1)

- Windows/Linux
- SANE scanner UI, gphoto2 tethering, RGB-scan merge UI, stitch UI
- Full panel parity with NegPy desktop (history branching, work prints, metadata gear library, soft-proof UI, printing notes)
- Rewriting pipeline in Swift/Metal **in `App/`** — the approved port is `Packages/NegSwiftEngine` (S0–S14), not a UI-side fork

---

## 2. Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│  NegSwift.app (Swift / SwiftUI)                                 │
│  • Film strip, canvas, simplified controls                      │
│  • Engine lifecycle (spawn, health, cancel)                       │
│  • Display: NSImage / Metal texture from engine bytes           │
└───────────────────────────┬─────────────────────────────────────┘
                            │ JSON-RPC over Unix domain socket
                            │ (dev: stdio or TCP localhost)
┌───────────────────────────▼─────────────────────────────────────┐
│  negswift-engine (Python helper — dev oracle only)               │
│  • Thin wrapper: no duplicated math                             │
│  • Imports: negpy.services.*, negpy.domain.*, negpy.features.*  │
│  • Long-lived daemon OR one-shot CLI per milestone              │
└───────────────────────────┬─────────────────────────────────────┘
                            │ import
┌───────────────────────────▼─────────────────────────────────────┐
│  negpy (upstream — git submodule from M9b; sibling path in early dev) │
│  PreviewManager, ImageProcessor, StorageRepository, sidecar I/O   │
│  DarkroomEngine / GPUEngine (WGSL → Metal on macOS)             │
└─────────────────────────────────────────────────────────────────┘
```

### Why a separate engine process

- **Isolation:** NumPy/Numba/wgpu crashes do not take down SwiftUI.
- **Cancellation:** Kill or supersede in-flight render without fighting the GIL on the UI thread.
- **Packaging:** One frozen helper binary inside `Contents/Resources/`; Swift stays a normal Xcode app.
- **Future portability:** A stable JSON boundary is easier to swap (embedded CPython today, different host tomorrow) than linking Python into the app binary.

### Key NegPy APIs (no fork required)

| Need | Upstream module |
|------|-----------------|
| Load scan | `PreviewManager.load_preview(...)` |
| Render preview | `ImageProcessor.run_pipeline(...)` + display transform |
| Export | `ImageProcessor.process_export(...)` |
| Config | `WorkspaceConfig.to_dict()` / `from_flat_dict()` |
| Persist | `StorageRepository`, `negpy.services.assets.sidecar` |
| Hash / identity | `negpy.kernel.image.logic.calculate_file_hash` |
| Defaults | `negpy.kernel.system.config.DEFAULT_WORKSPACE_CONFIG` |

The desktop app’s `RenderWorker` is the reference implementation for preview rendering — NegSwift’s engine replicates that **orchestration**, not the Qt signals.

---

## 3. Upstream NegPy as drop-in

NegPy is wired in two phases:

| Phase | Milestones | Source layout |
|-------|------------|---------------|
| **Early dev** | M0–M9 | Sibling checkout (`../../NegPy`) *or* submodule — either works |
| **Pinned upstream** | **M9b → M10+** | **Git submodule required** at `Vendor/NegPy` |

M9b is a **hard gate before M10**. Packaging and CI must not rely on a machine-specific sibling path.

### Dependency declaration

**M0–M9 (early dev)** — sibling checkout is fine for fast iteration:

```toml
# Engine/pyproject.toml
[tool.uv.sources]
negpy = { path = "../../NegPy", editable = true }
```

**M9b onward (canonical)** — submodule inside the NegSwift repo:

```toml
[tool.uv.sources]
negpy = { path = "../Vendor/NegPy", editable = true }
```

Add the submodule once (during M9b):

```bash
git submodule add https://github.com/marcinz606/NegPy.git Vendor/NegPy
git submodule update --init --recursive
# Pin to a tag or commit validated by M9 export tests, then commit the submodule SHA.
cd Vendor/NegPy && git checkout 0.49.0  # example tag
cd ../.. && git add Vendor/NegPy && git commit -m "Pin NegPy submodule for M9b"
```

Clone instructions for contributors:

```bash
git clone --recurse-submodules https://github.com/you/NegSwift.git
# or after a plain clone:
git submodule update --init --recursive
```

**Dual-repo hacking (optional escape hatch):** a local `Engine/pyproject.override.toml` (gitignored; see `Engine/pyproject.override.toml.example`) can point `uv` at a sibling checkout (`../../NegPy` from `Engine/`, or any absolute path) without changing the committed submodule SHA. CI and release builds **never** use the override — always `Vendor/NegPy`.

```toml
# Example gitignored Engine/pyproject.override.toml
[tool.uv.sources]
negpy = { path = "/absolute/path/to/NegPy", editable = true }
```

### Rules

1. **Never copy** `negpy/features/*/logic.py` or shaders into NegSwift.
2. **Engine code only** wraps imports, IPC, and lite-specific defaults (e.g. hidden config fields fixed to defaults).
3. **Upstream gaps** get small PRs to NegPy (optional headless entrypoint, env var for user dir) rather than forks.
4. **Version pin** — from M9b on, the submodule commit (or tag) is the pin; bump it deliberately with parity + manual export tests.
5. **M10 builds** consume `Vendor/NegPy` only — no `../../NegPy` in CI or PyInstaller scripts.

### Suggested upstream contributions (optional, small)

| Change in NegPy | Why |
|-----------------|-----|
| `negpy/headless/` package with stable render/export functions | Keeps NegSwift engine thin; benefits CLI/automation too |
| `NEGPY_USER_DIR` env override in `kernel/system/paths.py` | Sandbox engine data under `~/Library/Application Support/NegSwift/` |
| Document minimal render recipe in `docs/PIPELINE.md` | Onboarding for alternate UIs |

None of these block Milestone 1 — the engine can call existing APIs immediately.

---

## 4. Packaging: PyInstaller vs embedded CPython

> **Superseded (2026-09-10):** Release builds are Swift-only. NegPy remains the dev parity oracle. The PyInstaller path below is historical M10 context.

Both ship a self-contained app with **no user Python install**. Recommendation: **hybrid**.

| Phase | Approach | Rationale |
|-------|----------|-----------|
| **Dev (M0–M9)** | `uv run` + sibling NegPy *or* submodule | Fast iteration, normal tracebacks |
| **M9b** | Switch to **`Vendor/NegPy` submodule** | Reproducible pin before any bundling |
| **Beta (M10)** | **PyInstaller `--onedir`** for `negswift-engine` only | Freeze from submodule tree; no Qt → smaller than full NegPy |
| **Release (M10+)** | Evaluate **embedded CPython 3.13 framework** in bundle | Easier engine updates without full freeze; closer to long-term embedding story |

### PyInstaller (engine only)

- Entry: `Engine/negswift_engine/__main__.py` (no PyQt6).
- Reuse NegPy’s hidden-import list **minus** Qt/scanner/camera unless lite adds them later.
- Must bundle: WGSL shader dirs, `icc/`, `crosstalk/`, `gear/` data from NegPy package resources.
- Output: `negswift-engine/` directory → copy to `NegSwift.app/Contents/Resources/engine/`.

**Pros:** Single artifact, no `.venv` in bundle, matches NegPy release engineering.  
**Cons:** Slow rebuilds, opaque tracebacks in production, PyInstaller + numba/wgpu quirks.

### Embedded CPython (future-friendly)

- Ship `Python.framework` (or python.org standalone build) + venv with `negpy` wheels inside the app bundle.
- Launch: `Contents/Resources/engine/python -m negswift_engine`.
- Code-sign the framework and all `.so` extensions.

**Pros:** Swap venv for engine updates; debug with same layout as dev; aligns with experimental **Python embed** paths (not App Store Python — see §10).  
**Cons:** Larger bundle if not stripped; signing complexity.

### Decision gate (Milestone 10)

**Prerequisite:** M9b complete — submodule pinned, CI uses `--recurse-submodules`, `Engine/pyproject.toml` points at `Vendor/NegPy`.

Ship PyInstaller if freeze works reliably on arm64 + x86_64 within one week. Otherwise embed CPython and document the signing steps. **Do not block UI milestones M4–M9 on packaging or submodule work.**

---

## 5. Engine IPC protocol

Spec lives in `docs/ENGINE_PROTOCOL.md`. Summary:

- **Transport:** Unix domain socket at `~/Library/Application Support/NegSwift/engine.sock` (dev: `--stdio` or `--port 17352`).
- **Framing:** newline-delimited JSON (NDJSON), one request → one response (or chunked preview).
- **Auth:** local only; socket file mode `0600`.

### Core methods (v1)

| Method | Purpose |
|--------|---------|
| `ping` | Health check |
| `info` | Version, negpy version, GPU backend name |
| `open` | Register path → `{ hash, width, height, has_sidecar }` |
| `load_preview` | Decode to working buffer (optional splash JPEG first) |
| `render` | `{ path, config }` → `{ png_base64 \| shared_memory_handle, metrics }` |
| `export` | `{ path, config, export_settings, dest }` → `{ output_path }` |
| `load_config` / `save_config` | Sidecar + optional DB |
| `append_heal_stroke` | **M13** — viewport polyline → `manual_heal_strokes` (source coords) |
| `undo_last_heal` | **M13b** — pop last manual heal stroke/spot |
| `cancel` | Abort in-flight `render` / `export` by job id |

Preview responses use **PNG bytes (base64)** in v1 for simplicity; Milestone 7+ can add shared memory or raw RGBA + width/height for Metal upload.

---

## 6. Lite UI scope

### Included in v1

- Folder import + film strip (grid of thumbnails)
- Canvas preview (fit / 1:1 zoom, pan)
- **Setup:** process mode (C-41 / B&W; slides/E-6 deferred to full NegPy), auto density / auto grade
- **Tone:** density, grade, saturation (single slider); **M15:** shadows/highlights density (zone ΔD) and shadows/highlights grade (ISO-R split grade)
- **Color:** WB cyan/magenta/yellow
- **Geometry:** auto crop, rotation, aspect ratio preset
- **Export:** JPEG + TIFF, sRGB, next to source or chosen folder
- Persist edits (`.negpy` sidecar; optional same DB path as NegPy)
- **Retouch (M13):** scratch tool — click polyline along scratch/hair; commits to NegPy `manual_heal_strokes` (see [§7 M13](#m13--scratch-tool-planned))
- **Copy / paste adjustments (M20):** paste chosen groups from one frame onto the selection
- **Hold to compare (M21):** hold `\` to see the frame at default settings with the same framing
- **Planned:** clipping overlay (M21); watch a folder while scanning (M22)

### Deferred (open in full NegPy)

- Dodge/burn, heal brush (paint), transport-line scratch tracer, local masks
- Lab sharpening/clahe sliders, toning, finish borders/carrier
- Scanner/camera capture, flat-field profile editor
- History panel, work prints, metadata/gear, export presets/templates
- Roll Analysis itself (roll library, scenes, Detect Scenes, roll averages, borrowed baselines). NegSwift renders a desktop roll baseline (M18) but never computes one (M19 dropped)
- Soft proof, printing notes, contact sheets

Lite edits remain **forward-compatible**: fields left at defaults round-trip in desktop NegPy.

---

## 7. Incremental milestones

Each milestone lists **automated** checks and a **manual smoke test** you can run locally.

---

### M0 — Repository bootstrap ✅

**Deliverables**

- [x] Xcode macOS app target (`App/NegSwift/`) — empty window, menu bar
- [x] `Engine/pyproject.toml` with path dep on NegPy (sibling `../../NegPy` is fine until M9b)
- [x] `Engine/negswift_engine/` package skeleton
- [x] GPL-3.0 LICENSE, README, this plan, `.gitignore`
- [x] CI: GitHub Actions (`ruff` + `pytest` + `xcodebuild`) — `.github/workflows/ci.yml`

**Automated:** `uv sync` in `Engine/` succeeds; `xcodebuild -scheme NegSwift build` succeeds.

**Manual:** Launch empty NegSwift.app — window appears, Quit works.

---

### M1 — Engine CLI (no Swift yet) ✅

**Deliverables**

- [x] `negswift-engine info` — prints NegPy version, GPU available
- [x] `negswift-engine open <path>` — prints content hash and dimensions
- [x] Logging to stderr; JSON result on stdout

**Uses:** `calculate_file_hash`, `PreviewManager` or lightweight loader.

**Automated:** `tests/test_cli.py` (was planned as `test_cli_open.py`).

**Manual:**

```bash
cd Engine && uv run negswift-engine info
uv run negswift-engine open ~/Pictures/scans/frame001.tif
# Expect JSON with hash, width, height; no Python traceback
```

---

### M2 — Preview render to PNG ✅

**Deliverables**

- [x] `negswift-engine render --path ... --out preview.png [--config config.json]`
- [x] Default `WorkspaceConfig`; optional JSON overrides
- [x] GPU with CPU fallback (same as NegPy)

**Uses:** `PreviewManager.load_linear_preview`, `ImageProcessor.run_pipeline`, `apply_display_transform`, PNG encode (`Engine/negswift_engine/render.py`).

**Automated:** pytest compares output shape and finite pixels; optional SSIM vs golden if checked in small test asset.

**Manual:**

```bash
uv run negswift-engine render --path ~/Pictures/scans/frame001.tif --out /tmp/negswift_preview.png
open /tmp/negswift_preview.png
# Expect recognizable positive; compare with same frame in NegPy desktop
```

---

### M3 — Engine daemon + NDJSON protocol ✅

**Deliverables**

- [x] `negswift-engine serve --stdio`
- [x] `negswift-engine serve --socket PATH`
- [x] Implement `ping`, `info`, `open`, `render` over NDJSON
- [x] `discover` (added for M5; not in original v0.1 sketch)
- [x] `load_config` (M6)
- [x] `save_config`
- [x] Job ids + `cancel` (async `render` / `export`)
- [x] `docs/ENGINE_PROTOCOL.md` v0.1 (evolving)

**Automated:** `tests/test_protocol.py`, `tests/test_render.py`, `tests/test_discover.py`, `tests/test_cancel.py`, `tests/test_socket.py`.

**Manual:**

```bash
uv run negswift-engine serve --stdio
# In another terminal:
echo '{"id":1,"method":"ping"}' | uv run negswift-engine serve --stdio
echo '{"id":2,"method":"render","params":{"path":"..."}}' | ...
# Or use Engine/scripts/smoke_client.py
```

---

### M4 — Swift shell: connect + show image ✅

**Deliverables**

- [x] `EngineClient` Swift actor — spawn engine subprocess, NDJSON over stdin/stdout (dev)
- [x] Open file dialog → `render` → display `NSImage` in canvas
- [x] Loading spinner + error alert
- [x] `NegSwiftEnginePath` via merged `Info.plist` + `NEGSWIFT_ENGINE_PATH` build setting

**Automated:** Swift unit tests with mocked transport — **partial** (`FrameEditState`, `NormalizedRect`, `DebounceScheduler`; no `EngineClient` mock yet).

**Manual:** Run from Xcode → Open → pick scan → preview appears within ~5s for a typical TIFF.

---

### M5 — Film strip + folder import ✅

**Deliverables**

- [x] Folder import (`fileImporter` + engine `discover`); extensions match NegPy loaders
- [x] Lazy thumbnail generation via engine (`render` at 256px long edge)
- [x] Selection drives main canvas

**Automated:** `tests/test_discover.py`.

**Manual:** Import folder of 20+ frames; scroll strip; click each — preview updates; no UI freeze > 1s between clicks (stale preview ok while rendering).

---

### M6 — Essential controls (live preview) ✅

**Deliverables**

- [x] SwiftUI sliders: density, grade, saturation (Chroma), WB CMY
- [x] Debounced render (300 ms) + stale-job generation guard
- [x] `Auto Density` / `Auto Grade` toggles (`auto_exposure`, `auto_normalize_contrast`)
- [x] `Analysis Buffer` slider (`analysis_buffer`, 0–25%) for Auto Density metering
- [x] **Apply Auto Density while cropping** toggle in Crop pane (`auto_density_uses_crop`; live re-meter on drag when on)
- [x] Engine `load_config` + `render` with partial `WorkspaceConfig`

**Uses:** `WorkspaceConfig` patches via `resolve_config`; auto metering in NegPy exposure stage.

**Automated:** `tests/test_config.py`; `DebounceSchedulerTests`, `NormalizedRectTests`, `FrameEditStateTests` in NegSwiftTests.

**Manual:** Load orange-mask negative; toggle auto density — preview brightens sensibly; drag grade — contrast changes; compare side-by-side with NegPy desktop same sliders.

---

### M7 — Persist edits ✅

**Deliverables**

- [x] Auto-save `WorkspaceConfig` to `.negpy` sidecar on change (1 s debounce)
- [x] Flush save on frame switch, background, and engine restart
- [x] Load sidecar on frame select via `load_config`
- [ ] Optional: shared `edits.db` via `NEGPY_USER_DIR` — deferred

**Uses:** `write_sidecar`, `load_sidecar`; engine `save_config` merges partial edits onto stored config.

**Automated:** `tests/test_config.py::test_save_config_round_trip`.

**Manual:** Edit frame → quit → reopen → edits restored; NegPy desktop opens same sidecar.

---

### M8 — Crop + rotation ✅

**Deliverables**

- [x] Canvas overlay: crop rect with corner handles + dimmed outside region
- [x] Rotation ±90° (NegPy quarter-turn `rotation` field)
- [x] Fine rotation slider (±45°, NegPy `fine_rotation` convention)
- [x] Aspect ratio picker (``CROP_RATIO_CHOICES`` subset)
- [x] Crop Tool toggle + Reset; geometry persisted in sidecar

**Uses:** `GeometryConfig` — `manual_crop_rect`, `rotation`, `fine_rotation`, `autocrop_ratio`.

**Automated:** `tests/test_config.py`; `tests/test_crop.py`; `DebounceSchedulerTests`, `NormalizedRectTests`, `FrameEditStateTests` in NegSwiftTests (via `make test`).

**Manual:** Crop to 3:2; rotate CW; quit/reopen — crop and rotation restored.

---

### M9 — Export ✅

**Deliverables**

- [x] Engine `export` method — JPEG/TIFF, sRGB
- [x] Swift export sheet: format, destination
- [x] Progress indicator + cancel (Swift task + engine `cancel`)

**Uses:** `ImageProcessor.process_export`, same as `ExportWorker`.

**Automated:** `tests/test_export.py` — valid JPEG/TIFF, crop dimensions, NOT_FOUND.

**Manual:** Export full-res JPEG; open in Preview/Photos; compare with NegPy desktop export same settings.

---

### M9b — NegPy git submodule (required before M10) ✅

Switch from an ad-hoc sibling checkout to a **pinned git submodule**. This milestone is packaging prep, not user-facing features — but it must pass before any bundling work.

**Deliverables**

- [x] `Vendor/NegPy` submodule → `https://github.com/marcinz606/NegPy.git`
- [x] Submodule SHA pinned to NegPy **0.71.1** (validated by engine tests; was 0.70.0)
- [x] `Engine/pyproject.toml` → `negpy = { path = "../Vendor/NegPy", editable = true }`
- [x] `uv lock` refreshed; `uv sync` works from a clean `--recurse-submodules` clone
- [x] CI: `git submodule update --init --recursive` before engine tests (`.github/workflows/ci.yml`)
- [x] README + `Engine/README.md`: clone with `--recurse-submodules`; `pyproject.override.toml.example` for dual-repo dev
- [x] `.gitmodules` committed; sibling path marked early-dev only in docs

**Automated:** CI green on a fresh clone with submodules only (no sibling NegPy).

**Manual:**

```bash
# Simulate a new contributor
cd /tmp && git clone --recurse-submodules <NegSwift repo>
cd NegSwift/Engine && uv sync && uv run negswift-engine info
# Re-run M9 export smoke test — same output as before M9b
```

**Bump procedure (ongoing):** merge or tag upstream NegPy → `cd Vendor/NegPy && git fetch && git checkout <tag>` → run M2/M6/M9 manual checks → commit updated submodule SHA in NegSwift.

---

### M10 — Bundle for distribution ✅

**Deliverables**

- [x] **M9b complete** (submodule is the only NegPy source for this milestone)
- [x] PyInstaller build script in `Packaging/` — inputs from `Vendor/NegPy`
- [x] Stage bundled engine into Release `.app` via `make build-release` (`ditto` post-xcodebuild)
- [x] App finds engine relative to bundle; sets `NEGPY_USER_DIR` to Application Support
- [x] Signed/notarized build instructions in `docs/RELEASE.md`

**Automated:** (historical) CI bundled PyInstaller engine — removed; release is Swift-only.

**Manual:** Copy Swift `.app` to another Mac → import → render → export.

---

### M11 — Polish (post-MVP) ✅

- [x] Drag-and-drop import (folder, single file, or multiple scans)
- [x] DnD edge cases — mixed folder+files error, multiple-folders error, dashed accent drag overlay (manual verify)
- [x] Process mode picker — C-41 / B&W (`ProcessModePickerView`; maps to NegPy `process_mode`)
- [x] Preferences: preview quality, GPU toggle, NegPy data folder (`NEGPY_USER_DIR` — isolated vs shared with desktop NegPy)
- [x] Keyboard: Space toggle fit/1:1, ⇧C toggle crop tool, ⌘O import, ⌘E export
- [x] Crop overlay hides during 90° rotation until crop-preview render catches up (no transient wrong aspect ratio)

---

### M12 — Performance (NegSwift-local) ✅

Improve preview latency, frame-switch time, and memory without forking NegPy pipeline math or waiting on upstream API changes. All work stays in `Engine/negswift_engine/`, `App/`, and `docs/ENGINE_PROTOCOL.md` (transport only).

**Non-goals:** Reimplementing density curves, shaders, or `ImageProcessor` stages in Swift; PyInstaller size optimization; iOS.

Work in order — **do not ship optimizations before baselines exist** for the scenarios they target.

#### Phase 0 — Measurement (first) ✅

- [x] `docs/PERFORMANCE.md` — scenarios, commands, how to record before/after
- [x] Engine benchmark harness — `Engine/scripts/bench_render.py` + `tests/test_perf.py` (synthetic asset for CI; `@pytest.mark.integration` + `NEGSWIFT_PERF_SCAN` for GPU realism)
- [x] Baseline metrics (wall time, ms) for at least:
  - cold `render` (first touch of a scan)
  - warm `render` (same path + config, NegPy cache hot)
  - slider settle (one debounced preview after config change)
  - frame switch (select frame B after editing frame A)
  - export → next preview (cache eviction path)
  - hash-only / sidecar-only timing (isolates orchestration overhead)
- [x] Checked-in baseline snapshot — `Engine/tests/fixtures/perf_baseline.json` (machine label + commit; regression compare via `NEGSWIFT_PERF_COMPARE=1`)
- [x] Swift Debug timing hooks — `NEGSWIFT_PERF_LOG=1` → `frame_switch_total`, `render_ipc`, `render_decode_png`

**Automated:** `uv run pytest tests/test_perf.py -v` (or `make bench-engine`) completes and writes comparable JSON.

**Manual:** Run benchmark script on a representative scan (≥ 20 MP TIFF); archive output in PR / milestone notes. Repeat after each M12 phase to confirm impact.

#### Phase 1 — Quick wins (highest ROI)

Engine:

- [x] File hash cache keyed by `(path, mtime_ns, size)` — avoid re-reading head/tail on every `render` / `open` / `export` / `detect`
- [x] Sidecar read cache keyed by `(path, sidecar_mtime_ns)`
- [x] Softer export cleanup — do not `release_source_cache=True` on every export; evict on asset switch or explicit pressure only

Swift:

- [x] Chunked NDJSON stdout read (replace byte-by-byte loop in `EngineClient`)
- [x] Off-main-thread PNG/base64 decode; release base64 `String` before holding bitmap
- [x] Skip redundant strip thumbnail `render` after preview — derive selected-frame thumb from preview `CGImage`; IPC thumbs only for non-selected frames when config unchanged

**Gate:** Phase 0 baselines show measurable improvement on warm render, frame switch, and/or decode time without preview parity regression (manual M6 compare).

#### Phase 2 — Interactive editing

- [x] Single GPU render executor (one worker thread) — no unbounded `threading.Thread` per job
- [x] Per-path job supersession (“latest wins”; drop queued stale renders)
- [x] Cancel checks before hash, sidecar read, and `load_linear_preview` (pipeline mid-flight still best-effort without upstream hooks)
- [x] Swift: defer `previewGeneration` bump until debounced task starts (fewer cancel IPC storms while dragging)

**Gate:** Rapid slider scrub — fewer completed stale renders; UI stays responsive (manual M6 scrub test).

#### Phase 3 — Frame switch & strip

- [x] `EngineClient.open` + prefetch on import / `selectFrame` (warm `PreviewManager` before first `render`)
- [x] Overlap `load_config` and first `render` where safe; defer previous-frame thumbnail refresh
- [x] Parallel strip thumbnail loading (`TaskGroup`, concurrency 2–3, prioritize selected / near-visible)
- [x] Skip `detect_process_mode` IPC when `load_config` already has `process_mode`

**Gate:** Baseline “frame switch” and strip-fill metrics improve; folder of 20+ frames stays responsive (manual M5).

#### Phase 4 — Preview transport (larger, optional within M12)

- [x] Optional preview format in protocol — `jpeg_base64` with `jpeg_quality` param; PNG remains default
- [x] Swift client support + fallback to PNG for compatibility

**Gate:** IPC + decode time down on baseline; no visible quality regression at default settings.

**Regression:** Full `make test`; manual regression smoke; re-run M6 parity spot-check after engine transport changes.

#### Phase 5 — Instant revisit (render memo)

NegPy desktop paints navigate-back **instantly** from `RenderMemo` (`negpy/desktop/render_memo.py`): the last displayed render per file is keyed by config fingerprint and reused when edits have not changed. NegSwift today always runs a full `render` on every `selectFrame`, so revisit feels slow even when the linear decode buffer is still hot (~100 ms synthetic baseline, often seconds on large scans when `PreviewBufferCache` misses). Phase 3 prefetch warms decode; it does not skip the pipeline or IPC round-trip.

**Goal:** Selecting a frame you already viewed with the same edit state shows the last preview immediately (no loading overlay); authoritative render may refresh quietly in the background when needed.

Swift (primary — no protocol change required):

- [x] Per-path preview memo in `EngineSession` — `(config fingerprint, NSImage, pixel size)` LRU (budget aligned with NegPy defaults, e.g. 8 entries)
- [x] Config fingerprint matches engine pipeline inputs (same fields as `pipelineConfig` / sidecar merge — process mode, density, grade, crop, WB, etc.)
- [x] On `selectFrame`: if memo hit, set `previewImage` / `currentPath` immediately (`isPreviewStale` false); skip engine `render` unless memo miss or forced refresh (export, crop overlay, explicit `refreshPreviewNow`)
- [x] Invalidate memo entry on edit, crop close, reset, export, or config save for that path
- [ ] Optional background `render` after memo hit to refresh metrics / parity (same pattern as NegPy desktop quiet refresh)

Engine (optional follow-on if Swift memo insufficient):

- [ ] Engine-side processed-preview memo keyed by `(file_hash, memo_key)` — orchestration only; reference `RenderMemo` + controller store/get, do not fork pipeline math
- [ ] Protocol hint or internal fast path so revisit avoids full pipeline when memo + `PreviewBufferCache` both hot

UX:

- [x] Loading overlay only when there is no memo hit for the selected frame (not merely because `currentPath != selected` during a redundant re-render)

**Gate:** Navigate A → B → A with no edits: preview appears instantly (perceived under 50 ms); Swift `frame_switch_total` on revisit near zero when memo hits. Large folder (20+ frames): back-navigation to recently viewed frames does not show spinner. Re-run M6 parity spot-check after memo invalidation paths.

**Benchmarks:** Add `frame_switch_revisit_ms` (memo hit) to `docs/PERFORMANCE.md`; compare before/after on real scan ≥ 20 MP.

---

### M13 — Scratch Tool (done)

Manual scratch and hair repair via a click-polyline on the canvas. NegPy already implements the repair math (`strokes_to_score` on `manual_heal_strokes`); NegSwift adds canvas UX, config round-trip, and engine-side coordinate mapping. No algorithm fork.

**Non-goals:** Heal brush (drag-paint), transport-line tool (`trace_scratch` / `scratch_lines`), IR removal UI, dust overlay inspector, right-click delete of placed strokes. A Retouch sidebar section may come later if heal brush or more tools are added.

#### Locked decisions

| Decision | Choice |
|----------|--------|
| **Panel location (v1)** | **Scratch** sidebar section (toggle, brush size, Finish, undo). Canvas HUD shows zoom only. |
| **M13b priority** | **⌘Z undo last heal** when scratch tool is active (NegPy context-undo pattern). Revisit delete-stroke / Clear All later. |
| **Default brush size** | **6** px diameter — match NegPy `manual_dust_size` default (`HEAL_SIZE_REF` = 1600 px long edge). |

#### NegPy reference (orchestration only)

| Concern | Upstream |
|---------|----------|
| Stroke storage | `RetouchConfig.manual_heal_strokes` — `(points, size, 0.0, 0.0)`; `points` are **source-normalized** `[nx, ny]` |
| Brush size key | `manual_dust_size` (default `6`) |
| Repair | `negpy/features/retouch/logic.py` → `strokes_to_score` |
| Desktop UX | `ToolMode.SCRATCH_PICK` — `negpy/desktop/view/canvas/overlay.py` |
| Commit | `handle_heal_stroke_completed` → `CoordinateMapping.map_click_to_raw` via render `uv_grid` |
| Shortcut | **⇧S** — `pick_scratch` in `negpy/desktop/view/shortcut_registry.py` |

#### Interaction spec (match NegPy desktop)

| Input | Behavior |
|-------|----------|
| **Left-click** | Append vertex on the image (ignore clicks outside image rect) |
| **Double-click** | Finish polyline (dedupe near-duplicate last point from double-click) |
| **Enter / Return** | Same as double-click when ≥ 1 point placed |
| **Backspace** | Remove last in-progress point |
| **Esc** | Ladder: (1) clear in-progress points → (2) deactivate tool |
| **⇧S** | Toggle scratch tool (does not conflict with ⇧C crop) |
| **⌘Z (M13b)** | While scratch tool active: remove most recent committed heal stroke (not general edit undo) |

While active: show in-progress polyline; disable preview double-click zoom (same as crop tool); tool stays active after commit for multiple scratches per session.

#### Architecture

```
SwiftUI — ScratchToolOverlayView + canvas HUD (toggle, brush size)
    → EngineSession (tool state, manual_heal_strokes, debounced render/save)
    → negswift-engine append_heal_stroke (viewport pts → source pts via uv_grid)
    → NegPy ImageProcessor source bake (strokes_to_score)
```

**Coordinate mapping:** Preview clicks are in **display-normalized** space (0–1 in the bitmap Swift shows). NegPy stores strokes in **source-normalized** space. With rotation/fine rotation they differ. Do **not** reimplement `CoordinateMapping` in the Swift UI. The native engine (**S10a**) must bake heals in source space on the decoded linear buffer, before geometry — same contract as NegPy.

New engine IPC (see [docs/ENGINE_PROTOCOL.md](docs/ENGINE_PROTOCOL.md)):

- **`append_heal_stroke`** — map viewport points, append to `manual_heal_strokes`, return full updated list.
- **`undo_last_heal` (M13b)** — pop last stroke from `manual_heal_strokes` (+ legacy `manual_dust_spots` if needed for parity); return updated list.

Swift sends the **full** `manual_heal_strokes` array on `save_config` once it owns the field. Sidecar merge preserves other retouch keys (e.g. desktop `scratch_lines`) when Swift does not send them.

#### Data model (`FrameEditState`)

| Field | Flat key | Default |
|-------|----------|---------|
| `manualHealStrokes` | `manual_heal_strokes` | `[]` |
| `manualDustSize` | `manual_dust_size` | `6` |

Wire format per stroke: `[[[nx, ny], ...], size, 0.0, 0.0]`. Include in `PreviewRenderMemo` fingerprint; invalidate memo on stroke commit.

#### UI (canvas HUD v1)

Extend `PreviewCanvasView` HUD (bottom-leading, beside zoom/crop hints):

- Scratch tool toggle (active state visible)
- Brush size control (2–16 px) — visible when tool active
- Short hint: “Click along scratch — Enter to finish”

New `ScratchToolOverlayView` (pattern: `CropOverlayView`) — polyline capture, `PreviewCanvasGeometry.aspectFitRect` for hit testing. Mutual exclusion with crop tool in `EngineSession`.

Menu / commands: **⇧S** in `NegSwiftApp` + `MainWindowCommandBridge`; Enter finishes in-progress polyline when tool active.

#### Phased delivery

**Phase 0 — Config + engine commit (no canvas UI)**

- [x] `FrameEditState` fields + round-trip tests
- [x] `append_heal_stroke` IPC + `docs/ENGINE_PROTOCOL.md` + pytest (mapping on rotated frame)
- [x] Render/export apply strokes; memo fingerprint includes heals

**Phase 1 — Canvas polyline**

- [x] `EngineSession.isScratchToolActive`; exclude crop tool
- [x] `ScratchToolOverlayView` — click, draw, double-click / Enter finish
- [x] Commit via `append_heal_stroke`; debounced preview + save
- [x] Esc / Backspace; HUD toggle + brush size (default 6)

**Phase 2 — Shortcut + polish**

- [x] ⇧S menu shortcut
- [ ] Placed-stroke overlay while tool active (optional; match NegPy `_draw_placed_heals`)
- [ ] Manual checklist M13 complete

**M13b — Undo last heal**

- [x] `undo_last_heal` engine IPC + protocol test
- [x] ⌘Z when scratch tool active → pop last stroke (NegPy `_context_undo` behavior)
- [x] Persist + memo invalidation

**Deferred (post-M13b):** right-click delete stroke, transport-line tool, Retouch sidebar, Clear All heals.

#### Testing

| Layer | Coverage |
|-------|----------|
| Engine | `test_append_heal_stroke.py`, `test_undo_last_heal.py`; config round-trip |
| Swift | `FrameEditStateTests`; overlay normalized coords; tool vs crop exclusion |
| Manual | `docs/MANUAL_TEST_CHECKLIST.md` M13 |

**Manual smoke:** ⇧S → polyline along defect → Enter → preview heals; quit/reopen; open sidecar in NegPy desktop; rotate 90° and place scratch (mapping); export TIFF at full res.

#### Risks

| Risk | Mitigation |
|------|------------|
| Coordinate drift with rotation | Engine-only `uv_grid` mapping; parity test vs NegPy |
| Memo serves stale preview | Invalidate on commit; strokes in fingerprint |
| ⌘Z conflicts with edit undo | Only when scratch tool active (match NegPy) |

---

### M14 — Batch export (in progress)

Export all frames in the film strip, or a multi-selected subset, with the same format and destination as single-frame export. **Swift-only** — sequential calls to the existing engine `export` method; no protocol change.

Full design: **[docs/BATCH_EXPORT.md](docs/BATCH_EXPORT.md)**.

**Phases 1–2 complete** — batch orchestration, progress/cancel, confirmation; Export… sheet scope picker (This Frame / Selected / All).

#### Goals

| Action | Behavior |
|--------|----------|
| Export current | Unchanged — primary-selected preview frame |
| Export selected | Multi-selected strip items, in strip order |
| Export all | Every frame in the strip, in strip order |

#### Locked decisions (v1)

| Decision | Choice |
|----------|--------|
| Engine protocol | No change — sequential `export` IPC |
| Per-frame config | Each frame's `frameEdits[path]`; shared `ExportSettings` |
| Quick Export | Current frame only |
| Batch failure | Stop on first error |
| Confirmation | Alert when exporting 2+ frames |
| Out of scope | Export presets, per-frame paths, overwrite UI, partial-failure resume |

NegPy reference: `request_batch_export`, `request_export_selected` in `negpy/desktop/controller.py`.

#### Phased delivery

**Phase 1 — Batch orchestration (no multi-select UI)**

- [x] `ExportScope` enum + `frames(for:)` resolution in strip order
- [x] `EngineSession.exportBatch(scope:to:settings:)` — flush saves, per-frame config, sequential `client.export`
- [x] `BatchExportProgress` + updated `ExportProgressView` (N of M, cancel)
- [x] Block `selectFrame` while `isExporting`

**Phase 2 — Export sheet scope**

- [x] Scope picker in `ExportSheetView` (This Frame / Selected / All)
- [x] Batch summary line with frame count and format
- [x] ⌘E opens sheet with smart default scope (`.selected` when 2+ strip items selected, else `.current`)

**Phase 3 — Tests and docs**

- [x] Swift unit tests (mocked export handler) — scope, per-path configs, cancel
- [x] UI test: batch Export All → N files in `NEGSWIFT_UI_TEST_EXPORT_DIR`
- [ ] Manual checklist M14 regression (mixed edits, cancel, NegPy parity)

#### Testing

| Layer | Coverage |
|-------|----------|
| Swift | `ExportScope` resolution; batch calls export N times with correct configs |
| UI | Export All with 3+ fixture scans |
| Manual | `docs/MANUAL_TEST_CHECKLIST.md` M14 |

**Manual smoke:** Import folder of 5+ scans; edit crop/density on 2 frames; Export All JPEG; Export Selected (3 frames) TIFF; cancel mid-batch; compare one output with NegPy desktop.

#### Risks

| Risk | Mitigation |
|------|------------|
| Wrong config on non-active frames | `ensureEditLoaded` + `frameEdits[path]` per export |
| Long batch blocks UI | Progress overlay + cancel; `isExporting` disables controls |
| Stale session export settings on batch | Pass sheet `ExportSettings` to every call (NegPy #750 pattern) |

---

### M15 — Zone tone controls (done)

Add **Shadows / Highlights Density** and **Shadows / Highlights Grade** sliders to the Tone sidebar — the zone-density (ΔD) and split-grade (ISO-R) controls that sit beside Print Density and ISO-R Grade in NegPy desktop. **Swift-only** — no engine or protocol change; NegPy pipeline already applies these `ExposureConfig` fields.

**Non-goals:** Per-layer R/G/B trims (`shadow_grade_trim_*`, `highlight_grade_trim_*`); keyboard shortcuts for zone sliders (NegPy has `shadow_density_inc` etc.); toe/shoulder, contrast mask, snap, or other Tone panel controls not already in lite.

#### NegPy reference

| Control | Flat key | Range | Default | NegPy UI |
|---------|----------|-------|---------|----------|
| Shadows Density | `shadow_density` | −0.9 … 0.9 | `0.0` | Zone ΔD, weighted to deep shadows; positive darkens, negative lifts |
| Highlights Density | `highlight_density` | −0.5 … 0.5 | `0.0` | Zone ΔD, weighted to highlights; positive burns, negative bleaches |
| Shadows Grade | `shadow_grade` | −50 … 50 ISO-R | `0.0` | Split grade — local contrast in shadow zone; negative = harder |
| Highlights Grade | `highlight_grade` | −50 … 50 ISO-R | `0.0` | Split grade — local contrast in highlight zone; negative = harder |

Upstream: `negpy/desktop/view/sidebar/tone.py` (`ToneSidebar` zone-density and split-grade rows); math in `docs/PIPELINE.md` (Zone Density ΔD, Split Grade). Grade sliders use inverted drag direction in NegPy (right = harder); match lite ISO-R Grade convention.

HDR merge seeding of `shadow_density` (`seed_shadow_density`) is NegPy desktop behavior — lite loads sidecars with seeded values but does not replicate merge seeding.

#### Deliverables

**Swift model + IPC**

- [x] `FrameEditState` fields + `CodingKeys` / `fromFlatConfig` / encode (always written: saves merge onto the stored sidecar, so an omitted `0.0` kept a stale value — fixed in M20)
- [x] `EditControlRanges` and `EditControlDefaults` for all four controls
- [x] `EngineSession` setters + debounced preview (same as density/grade)
- [x] `PreviewRenderMemo` fingerprint includes the four fields

**UI**

- [x] Tone section: paired rows below ISO-R Grade (match NegPy layout)
  - Row 1: Shadows Density + Highlights Density (`GradientSlider` or paired compact sliders)
  - Row 2: Shadows Grade + Highlights Grade (ISO-R labels; inverted like main Grade)
- [x] Optional: short caption under rows (“Zone density” / “Split grade”) if space allows

**Tests**

- [x] `FrameEditStateTests` — round-trip flat config for all four keys
- [x] `PreviewRenderMemoTests` — fingerprint changes when zone fields change

**Docs**

- [x] `docs/MANUAL_TEST_CHECKLIST.md` M15 smoke items

**Automated:** `xcodebuild test`; existing engine `tests/test_config.py` already round-trips full `WorkspaceConfig` (no engine change).

**Manual:** Load frame with strong shadow or highlight detail; drag Shadows Density negative — shadows open without midtone shift; drag Highlights Grade negative — highlights harden without flattening mids; compare same four sliders in NegPy desktop; quit/reopen — values restored from sidecar.

#### Risks

| Risk | Mitigation |
|------|------------|
| Sidecar values ignored on load | `fromFlatConfig` must read keys desktop already saves |
| Memo serves stale preview | Include four fields in fingerprint |
| UI clutter in Tone section | Paired half-width sliders like NegPy; collapse under Tone expander |

---

### M16 — Build-time engine selection (done)

Remove **runtime** dual-engine support. Each built `.app` links exactly one rendering backend, chosen at **build time**. **Swift (native)** is the default for Debug, Release, CI, and `make build-release`. The Python `negswift-engine` subprocess path remains in the repo as the **parity oracle** — not a user-facing Settings toggle.

**Non-goals:** Deleting `Engine/` or `Vendor/NegPy`; removing `negswift-engine-swift serve --stdio`.

#### Current vs target

| | Today | After M16 |
|---|--------|-----------|
| Selection | Settings → Rendering → Engine (`EngineBackendKind` in UserDefaults) | Xcode scheme / build setting `NEGSWIFT_ENGINE=swift\|python` |
| Default | Python subprocess | Swift in-process (`NegSwiftEngine`) |
| Release | PyInstaller bundle in `Contents/Resources/engine/` | Swift-only `.app` (no NegPy bundle) |
| A/B in app | Preferences picker restarts session | `make compare-*` scripts + optional `NegSwift-Python` scheme |

#### Build knob

Canonical name everywhere:

```
NEGSWIFT_ENGINE = swift | python    # default: swift
```

Maps to Swift active compilation condition `NEGSWIFT_ENGINE_SWIFT` or `NEGSWIFT_ENGINE_PYTHON`.

**Recommended wiring:** two shared Xcode schemes — `NegSwift` (Swift, default) and `NegSwift-Python` (oracle). Alternative: `Debug-Python` / `Release-Python` build configurations.

#### Deliverables

**Build infrastructure**

- [x] User-defined build setting `NEGSWIFT_ENGINE` (`swift` default) → `SWIFT_ACTIVE_COMPILATION_CONDITIONS`
- [x] Schemes: `NegSwift` (Swift) and `NegSwift-Python` (oracle)
- [x] `make build-app` / `make build-release` — Swift only (no `make sync`, no PyInstaller)
- [x] `make build-app-python` — dev oracle build (`make sync` + Debug-Python)
- [x] ~~`make build-release-python`~~ — removed; NegPy not bundled in release

**App code**

- [x] Remove `EngineBackendKind`, UserDefaults key `negSwift.preferences.engineBackend`, and Settings engine picker
- [x] Remove `EngineBackendFactory` — compile-time `SelectedEngineBackend` alias (`NativeEngineBackend` vs `PythonEngineBackend`)
- [x] Remove `onEngineBackendChanged` / engine-toggle restart path from `EngineSession`
- [x] `#if NEGSWIFT_ENGINE_PYTHON` around `PythonEngineBackend`, `EngineClient`, `EngineProcess`, `EngineLocator`, `Info-Python.plist` `NegSwiftEnginePath`
- [x] `EngineSheetView` — Swift build shows native backend; hide Python row
- [x] Ignore stored `engineBackend` preference on upgrade (no migration needed)

**Tests**

- [x] Remove `AppPreferencesTests` engine-backend storage tests
- [x] `NativeEngineBackendTests` — drop factory python/swift cases; keep native behavior
- [x] `EngineClientIntegrationTests` — `#if NEGSWIFT_ENGINE_PYTHON`
- [x] UI tests — stop requiring Python venv (`NEGSWIFT_ENGINE` launch env); run on Swift build

**CI**

- [x] Default job: `xcodebuild -scheme NegSwift` (Swift); drop PyInstaller from required path
- [x] Keep `Engine/` pytest and `make test-s7-stdio` for protocol parity
- [x] ~~Optional `workflow_dispatch` oracle bundle job~~ — removed with bundled release

**Packaging**

- [x] Default `make build-release` — Xcode Release only; no `Contents/Resources/engine/`
- [ ] Revisit App Sandbox for Swift Release (`docs/RELEASE.md`)
- [x] Document LibRaw distribution for Swift-only release (`docs/ENGINE_SELECTION.md`)

**Docs**

- [x] New [docs/ENGINE_SELECTION.md](docs/ENGINE_SELECTION.md) — how to choose engine at build time
- [x] Update `README.md`, `AGENTS.md`, `docs/RELEASE.md`, `PLAN.md`

#### PR sequence

1. Build flag + schemes (default flips to Swift; both backends still compile)
2. Remove runtime picker + UserDefaults
3. Makefile + CI
4. Tests (UI off Python; conditional integration tests)
5. Docs (`ENGINE_SELECTION.md` + cross-refs)
6. Release packaging (Swift-only `build-release`; optional sandbox)

#### Acceptance criteria

- [x] Fresh clone: `make build-app` succeeds **without** `make sync`
- [x] Settings has **no** Engine picker
- [x] `EngineSheetView` reports Swift backend on default build
- [x] `make test` passes (Swift app tests + `Engine/` pytest + `NegSwiftEngine` tests)
- [x] `make build-release` produces a runnable `.app` without `Contents/Resources/engine/`
- [x] `make build-app-python` after `make sync` still produces a working Python-subprocess app
- [x] `docs/ENGINE_SELECTION.md` explains build-time selection

#### Risks

| Risk | Mitigation |
|------|------------|
| Swift parity gaps at app defaults | S8 MAE already gated; checklist **Still wrong** rows |
| UI tests depended on Python subprocess | Migrate to Swift build; optional Python UI job |
| Contributors lose in-app A/B | `make compare-*` + `NegSwift-Python` scheme |
| LibRaw not bundled in Swift Release | Track in packaging deliverable; document dev dep |
| GPL NegPy still in tree | Keep `NOTICE`; Python engine stays for oracle |

**Automated:** `make test` · `make test-s7-stdio` · `xcodebuild -scheme NegSwift test`.

**Manual:** Default build — import → preview → export with no venv; Settings ▸ Engine (formerly the Engine sheet) shows Swift; `make build-app-python` smoke for dev oracle.

---

### M18 — Roll-average parity (done)

**Why:** NegPy desktop **Roll Analysis** writes the roll's baseline into each frame's config: `use_luma_average`, `use_color_average`, `locked_floors`, `locked_ceils` (and, for Cast, `use_cast_average` + `locked_neutral_axis`). The Swift engine reads none of these outside `ConfigMigrations.swift`, so a folder analyzed in NegPy desktop renders in NegSwift with per-frame metering. Prints then do not match desktop, and nothing tells the user. This is a parity bug, not new scope: no analysis runs in NegSwift.

**NegPy reference (oracle):** `negpy/features/process/models.py` (`ProcessConfig` roll fields); how normalization picks locked vs measured bounds per axis in `negpy/features/exposure/normalization.py` and the process processor. Port only the selection logic, not Roll Analysis.

#### Deliverables

- [x] `Packages/NegSwiftEngine`: when `use_luma_average` is set and `locked_floors` / `locked_ceils` are non-zero, the luma span uses the locked bounds; when `use_color_average` is set, the color balance uses them. Each axis is independent, as in NegPy
- [x] Locked bounds bypass the per-frame bounds meter and the analysis cache key includes them (`ReprintCache.analysisKey`)
- [x] Cast average (`use_cast_average` / `locked_neutral_axis`): **decided 2026-12-12 — port it** (C-41 only, as NegPy `pooled_neutral_axis`). Port `blend_neutral_axis`, `_axis_curve_residuals` and `_cast_hue_strength`; the per-frame neutral-axis meter is already native. NegSwift applies a desktop cast average; it does not compute one
- [x] Manual D-min / D-max (`manual_dmax` → floors, `manual_dmin` → ceils): **added 2026-12-12** — same bounds resolver, same parity bug (desktop sidecars that set them render differently today)
- [x] Save path keeps the roll keys unchanged (`MeteringRemap.flatForSave` already keeps them; add a round-trip test)

**Selection rules (NegPy 0.71.1 `resolve_bounds_detailed` / `luma_source_bounds`):**

- Roll axis on = flag set **and** `locked_floors` not all zero. Both on → final = locked; per-frame bounds analysis is skipped
- Otherwise base = per-frame analysis, then `manual_dmax` / `manual_dmin` override floors / ceils; final = `mix_luma_color_bounds(luma src, color src)` (color source's per-channel shape, shifted to the luma source's luma-weighted centre and range)
- Anchor, shadow point and highlight point meter against the **luma source** (locked if luma average on, else base). Neutral axis and `lumRange` use the **final** mix
- Cast average blends the frame's own axis toward the pooled axis; a frame with no own axis renders with the pooled axis
- [ ] Optional: a small badge or notice on frames that print on a roll average, so the user knows why autos do not move

#### Testing

- `make compare-m18`: synthetic C-41 negative (a real density range; the 48×32 `sample.tif` has zero-range bounds, where float32 vs float64 normalization makes the anchor arbitrary), locks derived from the frame's own bounds, Swift vs Python MAE inside the S8 gate
- Swift unit tests: luma-only, color-only and both; a frame with the flags on but zero locked values falls back to its own metering, as in NegPy
- Manual: run Roll Analysis on a folder in NegPy desktop 0.71, open the same folder in NegSwift; frames match desktop

#### Risks

| Risk | Mitigation |
|------|------------|
| NegPy's selection rules differ by process mode (C-41 / B&W) | Pin one config per mode in the compare harness |
| Users edit density/grade on top of a locked baseline and expect autos to react | Badge (optional deliverable); document in README |

---

### M19 — Match frames on this roll (dropped)

**Decision (2026-12-12):** not in NegSwift. A lite Roll Analysis (open folder or selection pooled into Luma, Color and Cast averages) was built to full parity with NegPy and removed before merge. Per-frame Auto Density and Auto Grade are on by default and already suit each frame; a roll baseline replaces the frame's own black and white points, so frames with different content (not different exposure) printed off, and undoing that cost a click per frame. Color-only matching and per-frame opt-in were considered and not taken.

Do not propose roll matching again unless the user asks. A roll baseline made in NegPy desktop still renders in NegSwift (M18).

---

### M20 — Copy and paste adjustments (done)

**Why:** a roll is edited in runs: frames 12–18 share light, so the user sets density, grade and white balance once and wants them on the rest. Today each frame is edited by hand. **Swift-only**: no engine, protocol or pipeline change. Each target saves its own full sidecar, so NegPy desktop reads the result as usual.

This is not roll matching (M19). Pasted values are the frame's own sliders; per-frame Auto Density and Auto Grade still meter each target.

#### Behavior

- **Edit ▸ Copy Adjustments… (⌘⇧C)** opens a sheet (as Lightroom Classic Copy Settings): source name, one checkbox per group, **Copy**. It stores the selected frame's edit state and the chosen groups in the session (not the system pasteboard). The group choice is remembered. **Copy Adjustments (Last Choice)** (⌥⌘⇧C) skips the sheet.
- **Edit ▸ Paste Adjustments (Tone, Color) (⌘⇧V)** applies at once — no sheet — and shows a short canvas notice ("Pasted Tone, Color to 3 images · ⌘Z to undo"). Targets are the film-strip selection (or the current frame), minus the source. The menu label names the copied groups.
- Off while the crop or scratch tool is on, or during export.
- **Undo Paste Adjustments (⌘Z):** the last paste only, while every target still holds what the paste wrote (any later edit of a target turns it off). Targets with no sidecar before the paste lose it again. Edit ▸ Undo / Redo replace the standard items (AppKit gives ⌘Z to the first matching menu item even when it is disabled, so a second ⌘Z item never fires). While a text field is edited they send `undo:` / `redo:` to it; otherwise ⌘Z is Undo Last Heal (scratch tool on) or Undo Paste Adjustments. Full undo history is future work.

| Group | Keys | Default |
|-------|------|---------|
| Process & Auto | `process_mode`, `auto_exposure`, `auto_normalize_contrast`, `analysis_buffer`, `auto_density_uses_crop` | on |
| Tone | `density`, `grade`, `shadow_density`, `highlight_density`, `shadow_grade`, `highlight_grade`, `saturation` | on |
| Color | `wb_cyan`, `wb_magenta`, `wb_yellow` | on |
| Dust Removal | `dust_remove`, `dust_threshold`, `dust_size` | on |
| Crop & Rotation | `rotation`, flips, `autocrop_ratio`, hand crop + `fine_rotation`; an auto crop pastes as "auto crop on" so each target finds its own borders and Square First angle | off |
| Heal Strokes | `manual_heal_strokes`, `manual_dust_size` (replaces the target's strokes; for dust on the holder or sensor) | off |

Never pasted: roll baseline keys (M18, read-only), `negswift_auto_orient_checked` except that pasting Crop & Rotation marks the target checked so auto-orient does not turn it again.

When Process & Auto is not pasted and a target has no sidecar, process-mode autodetect runs on it first (as on Reset), so a B&W frame is not saved as C-41.

#### Deliverables

- [x] `AdjustmentGroup` + `FrameEditState.pasting(_:from:)` (pure, unit-tested)
- [x] `EngineSession.copyAdjustments(groups:)`, `pasteAdjustments()`, `canPasteAdjustments`, `pasteTargetFrames`
- [x] Edit menu items + command bridge; `CopyAdjustmentsSheet` (group choice at copy time; paste is instant)
- [x] Tests: group rules (`AdjustmentPasteTests`), live session paste writes target sidecars and leaves the source alone
- [x] `docs/MANUAL_TEST_CHECKLIST.md` M20 rows
- [x] Undo Paste Adjustments (⌘Z) — one Edit-menu undo item shared with Undo Last Heal
- [x] Fix: zone tone keys and `manual_dust_size` are always written (a slider moved back to 0 did not save, since saves merge onto the stored sidecar)
- [ ] Optional: film-strip context menu (Copy / Paste)

#### Risks

| Risk | Mitigation |
|------|------------|
| Paste on an unopened frame drops its stored edits | Load the target's sidecar before applying groups |
| Frozen auto crop of frame A lands on frame B | Auto crop pastes as armed auto crop, not as a rect |
| Overwrites many frames with no confirmation | Notice names the count; geometry and heal off by default; ⌘Z undoes the last paste |

---

### M21 — Hold to compare and clipping overlay (in progress)

**Why:** you cannot see what your sliders did without undoing them, and clipped shadows on a scan often go unnoticed until the print is done.

- **Hold to compare (done):** while `\` is held, the canvas shows the frame at default edit state (autos on, sliders neutral, no heal strokes, dust removal as in Preferences) with the frame's own process mode, crop, turn, flip and Fine Rotation. A **Before · Default Settings** badge shows at the top of the canvas. Let go to see the edit again. The default print renders once per frame and is memoized beside the edit preview (`compareMemo`); its fingerprint holds only process mode and framing, so slider edits keep it valid. Off while the crop or scratch tool is on; a frame switch, a tool, or the window losing focus ends it. `FrameEditState.compareBaseline`, `CompareKeyMonitorView`; `HoldToCompareTests`. Swift-only; no engine or protocol change.
- **Clipping overlay:** a View toggle that tints pixels at 0 or 255 in the displayed preview (shadows blue, highlights red). It reads display pixels only, so it lives in `App/` without touching pipeline math.

**Decided:** compare is against defaults, not the sidecar as last opened (defaults also show what autos alone give).

**Open question:** whether the overlay needs per-channel clipping or luma only.

**Testing:** memo key unit tests; overlay mask on a synthetic image; manual A/B on a real scan.

---

### M22 — Watch a folder while scanning (planned)

**Why:** the user checks focus, dust and framing at the copy stand, before the roll goes back in the sleeve.

- **File ▸ Watch Folder…** picks the scanner or camera output folder. An FSEvents watcher adds each new supported file to the film strip once its size is stable (the writer has finished).
- New frames get the usual first-open work: autodetect, auto crop, Square First, auto-orient, thumbnail and disk preview cache, through the existing import and prefetch queue at background priority.
- Optional: select the newest frame when it lands, unless the user is editing another frame.
- Swift-only; no engine or protocol change. Watching stops when another folder is opened or the window closes.

**Risks:** partially written files (wait for a stable size, then retry on decode failure); sandbox access (the security-scoped bookmark from the picker); RAW bursts flooding the queue (cap the queue and keep the canvas first).

**Testing:** watcher unit test with a temp folder (write a file in chunks, expect one add); manual run against a tethered camera or a scanner's save folder.

---

## 8. Project structure

```
NegSwift/
├── PLAN.md                          # This document
├── README.md
├── LICENSE                          # GPL-3.0
├── .gitmodules                      # NegPy submodule (from M9b)
├── Vendor/
│   └── NegPy/                       # git submodule — canonical upstream pin (M9b+)
├── App/
│   ├── NegSwift.xcodeproj
│   └── NegSwift/
│       ├── NegSwiftApp.swift
│       ├── Models/
│       │   └── WorkspaceConfig+Lite.swift   # Codable mirror of flat dict subset
│       ├── Services/
│       │   ├── EngineClient.swift
│       │   └── EngineProcess.swift
│       └── Views/
│           ├── ContentView.swift
│           ├── FilmStripView.swift
│           ├── CanvasView.swift
│           └── Controls/
│               ├── ToneControls.swift
│               └── ColorControls.swift
├── Engine/
│   ├── pyproject.toml
│   ├── negswift_engine/
│   │   ├── __init__.py
│   │   ├── main.py                  # CLI + serve
│   │   ├── protocol.py              # NDJSON dispatch
│   │   ├── render.py                # PreviewManager + ImageProcessor glue
│   │   ├── persist.py               # sidecar + repository
│   │   └── paths.py                 # NEGSWIFT_USER_DIR / NEGPY_USER_DIR
│   └── tests/
│       ├── test_cli_open.py
│       ├── test_render.py
│       └── test_protocol.py
├── Packaging/
│   ├── sign_app.sh                  # codesign release .app
│   └── notarize_app.sh              # notarytool wrapper
├── Tests/
│   └── NegSwiftTests/               # Swift tests
└── docs/
    ├── ENGINE_PROTOCOL.md
    ├── MANUAL_TEST_CHECKLIST.md
    ├── PERFORMANCE.md                 # M12 baselines and benchmark methodology
    └── RELEASE.md
```

---

## 9. Testing strategy

| Layer | Tool | When |
|-------|------|------|
| Engine unit | `pytest` via `uv run` | Every commit (`make test`) |
| Swift unit | `xcodebuild test` | Every commit (`make test`) |
| Protocol | Python client → `serve --stdio` | M3+ |
| Render parity | Optional: same frame NegSwift vs NegPy SSIM threshold | M2, M6, M9 |
| Swift UI | XCTest + mocked `EngineClient` | M4+ |
| Integration | Tag `@pytest.mark.integration` — needs GPU + sample scan | CI optional / nightly |
| Manual | `docs/MANUAL_TEST_CHECKLIST.md` per milestone | Before tagging |
| Performance | `docs/PERFORMANCE.md` + `tests/test_perf.py` / `Engine/scripts/bench_render.py` | M12+; before/after each optimization phase |

**Parity rule:** The Python backend does not reimplement math; if that preview differs from NegPy desktop, treat as **engine wiring bug**, not “Swift UI bug”. `Packages/NegSwiftEngine` is the exception: compare it to Python at the vertical’s **pinned config**, not to app defaults until S5+S8.

---

## 10. iOS and long-term notes

**iOS is permanently out of scope.** NegSwift ships under GPL-3.0 (via NegPy); Apple’s App Store terms are incompatible with distributing GPL-licensed apps there. Even aside from licensing, no arbitrary subprocesses and no full CPython/NumPy stack make “drop-in NegPy” impractical on iPhone/iPad.

NegSwift is **macOS-only**. `Packages/NegSwiftEngine` exists to replace the Python subprocess on Mac, not to seed an iOS product.

---

## 11. GPL-3.0 compliance checklist

- [x] `LICENSE` in NegSwift repo
- [x] `NOTICE` crediting Gabriel Acevedo, NegPy upstream, and copyright holders
- [x] Source link in About box + README (NegSwift, NegPy, LibRaw)
- [ ] If distributing binary: offer corresponding source (GitHub satisfies for public repo)
- [x] Document that shipped bundle contains NegPy under GPL-3.0 (`NOTICE`, About box)

---

## 12. Risks and mitigations

| Risk | Mitigation |
|------|------------|
| Submodule drift / forgotten init | Document `--recurse-submodules`; CI fails fast if `Vendor/NegPy` empty |
| PyInstaller + wgpu/numba fails | Fall back to embedded CPython; build always from submodule tree |
| Large app size (~200MB+) | Engine-only freeze (no Qt); strip tests/docs from bundle |
| Preview latency | M12: measure first; debounce, cancel/supersede jobs, hash/sidecar cache, softer export cleanup, render memo (Phase 5), transport v2 (Phase 4) |
| Config drift vs NegPy | Always serialize full `WorkspaceConfig`; lite UI only *shows* subset |
| GPU OOM on huge scans | Same preview downscale as desktop (`preview_render_size`) |
| Code signing embedded Python | Document entitlements; sign all `.so`; use `--onedir` |

---

## 13. Immediate next steps

1. **M12 manual:** Navigate A→B→A on real scan ≥ 20 MP; record `frame_switch_revisit_ms` and JPEG transport baselines. — **Done**
2. **Release smoke (parallel):** Manual M10 checklist on a Mac without system Python — `make build-release`, copy `.app`, import → render → export (see `docs/MANUAL_TEST_CHECKLIST.md` M10).
3. **M15:** Wire zone tone sliders (shadows/highlights density + ISO-R split grade) per §7 M15. — **Done**
4. **Ship:** Sign and notarize per `docs/RELEASE.md` when ready to distribute.
5. **M16:** Build-time engine selection — **Done**. See §7 M16, [docs/ENGINE_SELECTION.md](docs/ENGINE_SELECTION.md).
6. **Native engine S13:** **Done** (S13a–m and human rows); optional **S13l** if profiling shows hot CPU stages. See §14.
7. **M18:** Roll-average parity — **Done**. See §7 M18.
8. ~~**M19:** Match Frames on This Roll~~ — dropped. See §7 M19.
9. **M20:** Copy and paste adjustments — **Done**. See §7 M20.
10. **M21 / M22:** Hold to compare — **Done**; clipping overlay and watch a folder while scanning — planned.

---

## 14. Native Swift engine (S0–S14)

Approved exception to “never reimplement pipeline math”: **`Packages/NegSwiftEngine` only**. Python remains the **oracle** for parity gates (`make compare-*`, `Engine/` pytest). After **M16**, Swift is the default **app** backend; build-time selection replaces the Settings toggle.

S13 phase cards live in this section. Human rows are in [`docs/MANUAL_TEST_CHECKLIST.md`](docs/MANUAL_TEST_CHECKLIST.md) § S0–S14. First-load timers are in [`docs/PERFORMANCE.md`](docs/PERFORMANCE.md).

| Milestone | Focus | First human gate |
|-----------|--------|------------------|
| **S0** | SwiftPM + `EngineBackend` + MAE harness | **Done** — was runtime toggle (removed in **M16**); name a local ≥16 MP C-41 TIFF |
| **S1** | Linear ImageIO decode + `detect_process_mode` (0.12 crop) | Orange mask still orange |
| **S2** | Kept log-normalize (not invert) | C-41 is a harsh positive |
| **S3** | Adobe RGB 563/256 OETF | Unit/synthetic only — no scan A/B |
| **S4a** | H&D + density/grade + cast 0.5 + BPC + OETF | First Python MAE / A/B (autos+Lab **off**) |
| **S4b** | Zone density/grade + CMY | One slider at a time vs Python |
| **S5** | Autos + `metering.py` remap | Auto Density while cropping |
| **S6** | Stored crop / 90° / flip / fine rot | Overlay + export dims |
| **S7** | `.negpy` + `serve --stdio` | Quit/reopen; desktop NegPy opens sidecar |
| **S8** | Lab sat + sharpen 0.25 + skin 0.5 | Default look lock |
| **S9** | sRGB JPEG/TIFF export | **Done** — goldens / stdio for `original` + `target_px` downsample; Instagram long-edge in Export sheet + Quick Export. Full-res `original` and encode path still CPU readback. `target_px` perf: **S13m** (done). |
| **S10a** | Heal mapping + preview inpaint | **Done** — ⇧S / ⌘Z / rotate / sidecar restore |
| **S10b** | Optical dust | **Done** — Preferences toggle vs Python on a dirty scan |
| **S11** | Autocrop detect-once | **Done** — holder fixture + detect-once stdio; human holder-scan A/B done. The film box ports NegPy's consensus detector (`FilmBoundsDetect`, `negpy_core` `detect.rs`) |
| **S12** | Metal (optional) | **Done** — CPU-vs-Metal MAE (`make compare-s12`); slider feel on ~20 MP. Not a look gate. |
| **S13** | Interactive + first-load performance | **Done** — S13a–m shipped; human checklist rows done. **S13l** optional (Metal dust / autocrop / histograms if profiling shows hot CPU stages). Not a look gate except S13i X-Trans PPG (keep S8/S14 MAE). |
| **S14** | Camera RAW (LibRaw) | **Done** — sensor-native linear for NegPy’s camera RAW list; ImageIO is not the look path. Preview/thumb uses LibRaw `half_size` (Bayer) like NegPy |
| **S15** | Square First (auto straighten), rotation only | **In** (automated) — `FrameSkew` ports NegPy `skew.py` film/gate edge fit (RANSAC, NumPy PCG64, rotation-only solve) into `Autocrop.resolveArmed`; no keystone in lite. The fit starts square, then again from the angle it finds (NegPy uses LSD angles); a self-consistent start sweep runs only when no opposite pair is found. The film box is the S11 consensus detector, as in NegPy. No profile-line fallback (those fits cannot pass the trust gate). `make compare-s15 --scan …` reports real scans (not gated). Preferences toggle **Straighten to film edges**, on by default for new scans. Gate: `make compare-s15` (angle Δ ≤ 0.1° vs NegPy `squared_geometry`, keystone off) + `FrameSkewTests` |

Do not start S12–S14 before S4a. Do not start S11 before S6. Do not compare Swift-at-S4 to Python-at-app-defaults.

### S13 — Interactive + first-load performance

S13a–m shipped (slider reprints + one linear decode per file + Accelerate convert/resize + embedded-preview splash + cheap strip thumbs + progressive draft / refine first paint + GPU present without float `getBytes` + X-Trans preview PPG + queue/prefetch + processed-preview disk cache + **`target_px` export at export long edge with preview cache reuse**). In-process preview presents an Adobe RGB `CIImage` from an `rgba16Float` IOSurface. **Export / CLI stay CPU encoded readback**; full-res `original` export (RAW AHD) is unchanged by design.

Sequence: **S13d → S13e → S13f → S13g** in parallel with **S13i → S13h → S13j → S13k → S13m** (all done). **S13l** (Metal dust / autocrop / histograms) only if Instruments shows those CPU stages hot.

| Phase | Focus | Gate |
|-------|--------|------|
| **S13a** | Reprint cache | **Done** — density-only reprint skips heal / dust / orient / analyze (`make compare-s13` / `ReprintCacheTests`) |
| **S13b** | Metal geometry | **Done** — MAE vs CPU (`MetalGeometryTests`, S6 variants including fine-rot) |
| **S13c** | Resident texture + skip JPEG present | **Done** — in-process `CGImage`; slider/rotate does not re-upload linear |
| **S13d** | One linear decode per file | **Done** — detect + open + render share one ImageIO/LibRaw pass (`LinearBufferCache` LRU; `DecodeReuseTests`; `PipelineStats.decode == 1`). Open armed-crop reuses the oversampled sample (not a separate 1800 px ImageIO pass). |
| **S13e** | Accelerate convert and resize | **Done** — `AccelerateConvert` (vImage extract / sRGB→linear / RGB↔RGBA; vDSP INTER_AREA; LibRaw `vDSP_vfltu16`). `AccelerateConvertTests`; linear / S8 / S14 MAE unchanged. |
| **S13f** | Splash and cheap thumbs | **Done** — `open(includeSplash: true)` returns LibRaw embedded JPEG (BITMAP falls back to the TIFF preview page). Strip `fast_preview` / `stripThumbnail` uses ImageIO thumbnail or RAW embedded JPEG plus a cheap invert — not H&D+Lab. `SplashThumbTests`. |
| **S13g** | Progressive / draft first paint | **Done** — Swift `selectFrame` paints a 512 processed draft (no analysis oversample, skip Lab sharpen / optical dust), then refines at 1600/2400. `NEGSWIFT_PERF_LOG` `native_first_paint` / `native_full_preview`. Settled look matches S8 (`ProgressivePaintTests`). |
| **S13h** | GPU present, no float readback | **Done** — in-process present is Adobe RGB `CIImage` / `CGImage` from an `rgba16Float` IOSurface (`LiteKernels.metallib`, reused ping/pong). First present does not `getBytes` the float working set; slider upload/download stays 0 (`GPUPresentTests`). CPU-vs-Metal MAE unchanged. Export / CLI stay encoded readback. |
| **S13i** | RAW decode | **Done** — X-Trans preview is PPG (1-pass Markesteijn), not AHD. One `libraw` handle per file shares `open`/`unpack` (`RawSessionCache`). Keep LibRaw OpenMP on the selected frame (do not pin `OMP_NUM_THREADS=1`). `RawDecodeTests`; S14 MAE oracles stay closed. |
| **S13j** | Queue split and prefetch | **Done** — TIFF/JPEG decode in parallel; RAW serial. Selected-frame preview outranks strip. Neighbor prefetch loads linear buffers (`QueuePrefetchTests`). |
| **S13k** | Longer-lived caches | **Done** — `ProcessedPreviewDiskCache` (path + mtime + sidecar + config fingerprint) under `~/Library/Application Support/NegSwift/processed_previews`. Reprint / linear / Metal working sets raised (16 / 16+1.2 GB / 12). `ProcessedPreviewDiskCacheTests`. Human quit/reopen row done. |
| **S13l** | Later GPU stages (optional) | Metal dust / autocrop / histograms only if Instruments still shows those CPU stages hot after S13d–h. UX knobs (Fast 1200, defer autocrop, process-mode from splash) were tried and dropped. Optional; profile first. |
| **S13m** | Export performance | **Done** — `target_px` calls `renderPrint(longEdgePx: export_target_long_edge_px)` (not full-res-then-shrink); a crop or rotation that leaves the print short of the target renders again at a scaled decode edge (full-res last), so the final resize never enlarges a cropped print; reuses settled preview linear / reprint cache when export edge ≤ preview edge; logs `native_export_ms` under `NEGSWIFT_PERF_LOG`; `make compare-s9-target` + `ExportPerfTests`. Full-res `original` export keeps AHD on RAW. Gate: dimensions + MAE — not a new look milestone. |

S14 RAW look gates stay closed; S13 consumes them as oracles. `make compare-s13` is reprint + geometry + decode reuse + Accelerate convert + splash/thumbs + progressive paint + GPU present + RAW PPG (`RawDecodeTests`) + queue/prefetch (`QueuePrefetchTests`) + disk preview cache (`ProcessedPreviewDiskCacheTests`) + export perf (`ExportPerfTests`). `make compare-s9-target` is the Python-vs-Swift `target_px` MAE gate.

---

## Appendix A — Reference render flow (engine)

Pseudocode matching desktop `RenderWorker`:

```python
from dataclasses import replace
from negpy.kernel.system.config import APP_CONFIG, DEFAULT_WORKSPACE_CONFIG
from negpy.services.rendering.preview_manager import PreviewManager
from negpy.services.rendering.image_processor import ImageProcessor
from negpy.infrastructure.display.color_mgmt import apply_display_transform
from negpy.kernel.image.logic import float_to_uint8

def render_preview(path: str, config: WorkspaceConfig, source_hash: str) -> np.ndarray:
    pm = PreviewManager()
    processor = ImageProcessor()
    buffer, dims, meta = pm.load_preview(path, ...)  # see PreviewLoadWorker for args
    result, metrics = processor.run_pipeline(
        buffer, config, source_hash,
        render_size_ref=APP_CONFIG.preview_render_size,
        prefer_gpu=True,
    )
    if hasattr(result, "readback"):
        result = result.readback()[:, :, :3]
    rgb = apply_display_transform(result, working_color_space)
    return float_to_uint8(rgb)
```

Export path: `processor.process_export(file_info, params, export_settings, ...)`.

---

## Appendix B — Milestone dependency graph

```mermaid
flowchart LR
  M0 --> M1 --> M2 --> M3
  M3 --> M4 --> M5 --> M6 --> M7
  M6 --> M8
  M7 --> M9 --> M9b --> M10
  M8 --> M9
  M10 --> M11 --> M12
  M9 --> M14
  M6 --> M15
  M15 --> M16
  S14 --> M16
  M7 --> M20
  M14 --> M20
  M12 --> M21
  M5 --> M22
```

M1–M3 require no Swift. M4 is the first end-to-end user-visible app. **M9b blocks M10** — submodule pin before bundling. **M12** is independent of release signing; run measurement (Phase 0) before optimization PRs. **M15** is Swift-only UI on top of M6 controls — no engine work. **M16** depends on S14 (Swift default is shippable). Native engine **S0–S14** is a parallel track (§14); S11 depends on S6 stored-crop, S12–S14 depend on S4a goldens. **S13** is done (automated gates and human rows); only optional **S13l** remains.
