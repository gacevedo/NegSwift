# AGENTS.md

Guidance for AI agents working in the NegSwift repository.

**This file is NOT gospel.** You can question it, but do not deviate from its instructions without confirming with the user.

> **Keep this file current.** When a change alters commands, milestone gates, the engine protocol, or repo layout — update this file in the same change.

> **Keep user-facing docs current in the same change.** `PLAN.md` is the roadmap; `docs/ENGINE_PROTOCOL.md` is the IPC contract; `docs/MANUAL_TEST_CHECKLIST.md` is the per-milestone smoke list. A protocol or control change belongs in all three when it affects testers or contributors.

## What this repo is

NegSwift is a **macOS-only SwiftUI lite shell** for film-negative processing. The **shipping app** links the native engine in `Packages/NegSwiftEngine` (in-process). Python **NegPy** (`negpy` import) is the dev parity oracle via `Engine/`, `make compare-*`, and optional **NegSwift-Python** scheme builds — not bundled in release.

**Exception (native port only):** `Packages/NegSwiftEngine` is an approved third implementation of NegSwift-lite pipeline math (CPU-first, Python as oracle). Do **not** copy NegPy `.py` / `.wgsl` into `App/`. See the native-engine plan and `docs/MANUAL_TEST_CHECKLIST.md` § S0–S15. All other Swift code still must not reimplement pipeline math.

| Layer | Path | Owns |
|-------|------|------|
| Swift UI | `App/` | SwiftUI, engine lifecycle, display |
| Engine | `Engine/negswift_engine/` | IPC, orchestration, persist glue |
| Native engine | `Packages/NegSwiftEngine` | Approved lite-path port (S0–S15); Python is oracle |
| Upstream | `Vendor/NegPy` (git submodule) | Pipeline, loaders, export, configs |

**License:** GPL-3.0 for the whole product. NegPy is GPL-3.0 — do not introduce incompatible licenses.

**Platform:** macOS only. Do not add Windows/Linux code paths.

## Commands

### Engine (Python)

All engine commands run from `Engine/` via `uv`:

```bash
cd Engine
uv sync                                    # install deps (needs NegPy reachable)
uv run negswift-engine info
uv run negswift-engine open /path/to/scan.tif
uv run ruff check negswift_engine tests
uv run ruff format negswift_engine tests
uv run pytest tests/ -v
uv run pytest tests/test_render.py -v      # single test
uv run pytest tests/test_perf.py -v        # M12 perf harness (synthetic)
make bench-engine                          # from repo root — refresh perf_baseline.json
make test-native-engine                    # SwiftPM NegSwiftEngine tests (S0+); serial — suites share global caches/counters
make compare-engines                       # Python vs Swift display MAE (informational)
make compare-linear-decode                 # S1: Python vs Swift linear RGB MAE on sample.tif
make compare-s4a                           # S4a: working-space OETF MAE at pinned print config
make compare-s4b                           # S4b: MAE at one zone-offset and one CMY-offset config
make compare-s5                            # S5: MAE with autos on, Lab off
make compare-s6                            # S6: MAE for crop / 90° / flip / fine-rot
make compare-s8                            # S8: MAE at app defaults (autos + Lab on)
make compare-s12                           # S12: CPU-vs-Metal MAE on used WGSL stages
make compare-s13                           # S13a–k: reprint + geometry + decode reuse + Accelerate + splash/thumbs + progressive paint + GPU present + RAW PPG + queue/prefetch + disk preview cache
make compare-s14                           # S14: RAW linear + S8 MAE (synthetic DNG; skip-if-missing locals)
make compare-s15                           # S15: Square First angle vs NegPy squared_geometry (rotation only)
make compare-m18                           # M18: MAE with a NegPy roll baseline / Cast average / manual D-min/D-max
make compare-crop-offset                   # Crop Offset (autocrop_offset): inset + metering, with and without a crop
make compare-s9                            # S9: Python vs Swift export dimensions
make compare-s9-target                     # S13m: Python vs Swift target_px export MAE
make test-s9-stdio                         # S9: test_export.py against Swift serve --stdio
```

Never invoke `pytest` or `ruff` directly — use `uv run`.

### Swift app (once `App/` exists)

```bash
make build-app   # Swift default — no make sync required
xcodebuild -scheme NegSwift -configuration Debug test -destination 'platform=macOS'  # from App/
# Run from Xcode (⌘R) — scheme NegSwift (native engine in-process)
```

**Build-time engine (M16):** default scheme **NegSwift** links `Packages/NegSwiftEngine`. Dev oracle builds use **NegSwift-Python** (`Debug-Python` / `Release-Python`) with `Info-Python.plist` + venv; run `make sync` first. NegPy is not bundled in release builds. See [docs/ENGINE_SELECTION.md](docs/ENGINE_SELECTION.md).

The native package binary (`negswift-engine-swift serve --stdio`) speaks the same NDJSON contract. Point Engine pytest at it with `make test-s7-stdio` or `NEGSWIFT_ENGINE=/path/to/negswift-engine-swift`.

### NegPy (upstream — read-only for most NegSwift work)

When debugging render parity, use the submodule (or reinstall a sibling checkout for dual-repo hacking):

```bash
cd Vendor/NegPy
make test     # upstream test suite
```

Dual-repo override: `cd Engine && uv pip install -e ../../NegPy` (see `pyproject.override.toml.example`).

Pipeline and config details live in **NegPy's** `CLAUDE.md` / `docs/PIPELINE.md`. Do not duplicate pipeline math docs here.

## Milestones

Work incrementally per **`PLAN.md`**. Each milestone must be **manually testable** (see `docs/MANUAL_TEST_CHECKLIST.md`) before moving on.

| Milestone | Focus |
|-----------|--------|
| M0 | Repo + Xcode skeleton + engine `info` |
| M1–M3 | Engine CLI, PNG render, NDJSON daemon — **no Swift required** |
| M4–M9 | SwiftUI shell, controls, sidecars, crop, export |
| **M9b** | **Done** — NegPy submodule at `Vendor/NegPy` |
| M10 | PyInstaller / bundle — **Done** (superseded: Swift-only release; NegPy dev oracle only) |
| M11 | Polish — **Done** |
| **M12** | **Done** — Performance; Phase 4 JPEG transport + Phase 5 preview memo; manual benches done |
| **M13** | **Done** — Scratch tool (polyline heal); HUD controls; M13b ⌘Z undo last heal |
| **M14** | **Done** — Batch export (sheet scope + tests) — [docs/BATCH_EXPORT.md](docs/BATCH_EXPORT.md) |
| **M15** | **Done** — Zone tone controls (shadows/highlights density + split grade) |
| **M16** | **Done** — Build-time engine selection; Swift default — [docs/ENGINE_SELECTION.md](docs/ENGINE_SELECTION.md) |
| **M17** | **In** (automated) — Auto-orient people upright (Vision face roll, NegSwift-only) |
| **M18** | **Done** — Roll-average parity: renders NegPy desktop roll baselines, Cast average, manual D-min/D-max |
| **M19** | **Dropped** — Match frames on this roll: a roll baseline overrides per-frame autos; roll matching stays in NegPy desktop (M18 renders it) |
| **M20** | **Done** — Copy Adjustments sheet picks groups; Paste applies to the selection; ⌘Z undoes the last paste; Swift-only |
| **M21** | In progress — Hold to compare done (hold `\`, Swift-only); clipping overlay planned |
| **M22** | Planned — Watch a folder while scanning |
| **S0–S15** | Native Swift engine — **S13 done** (optional S13l). S13m export perf is in. S14 RAW look is in. S15 Square First (auto straighten, rotation only) is in. Checklist § S0–S15 |

**Current status (2026-12-13):** M0–M16 feature complete. Oracle pin **NegPy 0.71.1** (native block-median grid trims symmetrically, as NegPy BOUNDS_VERSION 9) — native **P0** default-path parity signed off; **P1** edit-path parity (Oklab saturation, Toe/Shoulder knee warp, heal optical paint gate) signed off — [docs/MANUAL_TEST_CHECKLIST.md](docs/MANUAL_TEST_CHECKLIST.md). **M16** — Swift is the default and only shipped app backend; Python oracle via `NegSwift-Python` scheme and `make compare-*` (dev only). Native engine **S14** is in; **S13m** export perf is in. **M12** and **S13** are done (manual benches and human rows) — [docs/PERFORMANCE.md](docs/PERFORMANCE.md). Next: release smoke, then sign and notarize. Camera RAW on the Swift backend needs Homebrew `libraw`. `NEGSWIFT_LIBRAW=0 swift test` still builds the stub. iOS is out of scope (GPL vs App Store).

## Architecture rules

### 1. Never fork NegPy algorithms

- **Do not copy** `negpy/features/*/logic.py`, shaders, or processors into `App/` or `Engine/`.
- **Do not reimplement** density curves, normalization, CLAHE, etc. in the Swift UI target.
- Engine Python code **imports** NegPy and wraps it. If an API is awkward, prefer a **small upstream PR** to NegPy over a local fork.
- **Exception:** `Packages/NegSwiftEngine` may reimplement the NegSwift-lite path against Python goldens. Gate each vertical with the S0–S15 cards (pinned config, MAE, human A/B).

### 2. Engine = orchestration only

Reference implementations in NegPy desktop:

| Task | NegPy reference |
|------|-----------------|
| Preview render | `negpy/desktop/workers/render.py` → `RenderWorker.process` |
| Export | `negpy/desktop/workers/export.py` → `ExportWorker` |
| Load buffer | `negpy/services/rendering/preview_manager.py` → `load_linear_preview` |
| Pipeline | `negpy/services/rendering/image_processor.py` → `run_pipeline`, `process_export` |
| Sidecar I/O | `negpy/services/assets/sidecar.py` |

NegSwift engine replicates **orchestration**, not Qt signals or widgets.

### 3. Swift never imports Python

Swift talks to the engine only via **`docs/ENGINE_PROTOCOL.md`** (NDJSON). No PythonKit in the app target unless the plan explicitly changes.

### 4. Config compatibility

- Serialize **`WorkspaceConfig`** as NegPy's flat dict (`to_dict` / `from_flat_dict`).
- Lite UI exposes a **subset** of controls; hidden fields stay at defaults.
- Edits must round-trip with desktop NegPy via `.negpy` sidecars.

### 5. Parity debugging

If the **Python** backend preview differs from NegPy desktop at the same config → **engine wiring bug**, not Swift UI bug. Fix the engine glue or config merge first.

If the **Swift** backend (`Packages/NegSwiftEngine`) differs from Python at the same pinned config → **port bug**. Do not “fix” it in the UI. Compare only at the vertical’s pinned keys (autos/Lab off until S5/S8).

## NegPy dependency layout

| Location | `Engine/pyproject.toml` |
|----------|-------------------------|
| **Canonical** | `negpy = { path = "../Vendor/NegPy", editable = true }` |

- **Clone:** `git clone --recurse-submodules` or `git submodule update --init --recursive`
- **Dual-repo hack:** `uv pip install -e ../../NegPy` after sync (see `pyproject.override.toml.example`)
- **M10+ packaging** uses `Vendor/NegPy` only — never a sibling path in CI

## Engine IPC

- Spec: **`docs/ENGINE_PROTOCOL.md`**
- Transport: NDJSON, one object per line
- Dev: `--stdio` or Unix socket; production: socket in Application Support
- Preview v1: PNG as base64 in JSON (simple; optimize later)
- Always support **`cancel`** for in-flight render/export jobs

When adding a protocol method: update `ENGINE_PROTOCOL.md`, engine dispatcher, Swift `EngineClient`, and a pytest protocol test.

## Lite UI scope (v1)

**In scope:** folder import, film strip, canvas preview, process mode, auto density/grade, density/grade/saturation, **zone tone (M15)** — shadows/highlights density and split grade, WB CMY, crop/rotation, **auto straighten (S15)** — Square First rotation only, no keystone, **auto-orient (M17)** — people and pets upright (face roll, then human and animal body pose), NegSwift-only, JPEG/TIFF export, **batch export (M14)** — all or multi-selected frames, **copy / paste adjustments (M20)** — process, tone, color, dust, crop and heal groups onto the selection, **hold to compare (M21)** — hold `\` to see default settings at the same framing, sidecar persist, **scratch tool (M13)** — polyline along scratch/hair into `manual_heal_strokes`.

**Out of scope (defer to full NegPy):** scanner/camera, dodge/burn, heal brush (paint), transport-line scratch tracer, lab/toning/finish panels, history/work prints, metadata gear library, soft proof, contact sheets, export presets/templates.

Do not expand scope without explicit user request. Prefer opening full NegPy for advanced edits.

## Project layout

```
NegSwift/
├── AGENTS.md              # this file
├── PLAN.md                # roadmap + milestones (M0–M16 + S0–S15 pointer)
├── NOTICE                 # NegPy upstream attribution
├── Vendor/NegPy/          # submodule (M9b+)
├── Packages/
│   └── NegSwiftEngine/    # native CPU engine (S0+; Python remains oracle)
├── App/                   # SwiftUI macOS app
├── Engine/
│   ├── pyproject.toml
│   ├── negswift_engine/   # CLI + serve + protocol
│   └── tests/
├── Packaging/             # signing + notarization scripts
├── Tests/                 # Swift XCTest
└── docs/
    ├── BATCH_EXPORT.md
    ├── ENGINE_PROTOCOL.md
    └── MANUAL_TEST_CHECKLIST.md
```

## Testing

| Layer | Tool | Notes |
|-------|------|-------|
| Engine unit | `uv run pytest` in `Engine/` | Required on engine changes |
| Lock file | `uv sync --locked` | Fails if `pyproject.toml` and `uv.lock` diverge |
| Protocol | pytest client → `serve --stdio` | M3+; Swift binary via `make test-s7-stdio` (S7) |
| Swift | XCTest with mocked `EngineClient` | M4+ |
| Integration | `@pytest.mark.integration` | GPU + real scan; optional in CI |
| Manual | `docs/MANUAL_TEST_CHECKLIST.md` | Before closing a milestone |

Add tests for new engine methods and non-trivial Swift logic. Do not add tests that only assert mocks or trivial getters.

Unit tests run inside the app as test host. `AppPreferencesStorage.defaults` switches to a throwaway suite under XCTest, so tests may set `AppPreferences` freely; UI tests pass `NEGSWIFT_UI_TEST_DEFAULTS_SUITE` plus launch arguments for sidebar state.

## Packaging

- `make build-release` produces a Swift-only `.app` (in-process `NegSwiftEngine`).
- NegPy is **not** bundled; it remains the dev parity oracle via `Engine/` and `make compare-*`.
- Dev oracle app builds use **NegSwift-Python** with the venv at `Engine/.venv/bin/negswift-engine`.

See `docs/RELEASE.md` for signing/notarization.

## Style

### Python (engine)

- Match NegPy: **ASD-STE100** prose in user strings; minimal comments.
- Comment only non-obvious constraints (IPC contract, thread safety, cancel semantics).
- Line length 120 (`ruff` in `Engine/pyproject.toml`).
- Run `uv run ruff format` before committing engine changes.

### Swift (app)

- Follow standard SwiftUI patterns: `@Observable` / `@State`, actors for `EngineClient`.
- Keep views thin; put engine I/O in services.
- Use native macOS APIs (`NSOpenPanel`, `@Observable`, `.fileImporter`).

## Common agent mistakes

1. **Implementing pipeline math in `App/` or `Engine/`** — import NegPy instead. The only approved Swift math is `Packages/NegSwiftEngine` (S0–S15).
2. **Editing `Vendor/NegPy` for NegSwift features** — upstream PR or sibling checkout; submodule is a pin, not a fork workspace (except submodule SHA bumps).
3. **Starting M10 before M9b** — submodule required for reproducible builds.
4. **Breaking sidecar compatibility** — always use full `WorkspaceConfig` serialization.
5. **Blocking the main thread** — all render/export on engine process; Swift async/await + cancel.
6. **Duplicating `docs/PIPELINE.md`** — link to NegPy docs for stage math.

## Upstream changes

When NegPy needs a change (e.g. `NEGPY_USER_DIR`, headless helpers):

1. Implement in **NegPy** repo (or coordinate with maintainer).
2. Bump submodule SHA in NegSwift (M9b+).
3. Re-run M2/M6/M9 manual smoke tests.

NegSwift engine should stay thin as upstream adds headless APIs.

## GPL compliance

- Ship `LICENSE` and `NOTICE` with the app (`make build-app` copies them into `App/NegSwift/Legal/`).
- About box (NegSwift menu → About NegSwift) and README credit Gabriel Acevedo, NegPy upstream, LibRaw (LGPL-2.1 / CDDL-1.0), and link to source.
- Credit NegPy as upstream/oracle in NOTICE and About; shipped binaries use the native Swift engine.

## Agent skills

### Issue tracker

Issues live in GitHub Issues on gacevedo/NegSwift (gh CLI). See `docs/agents/issue-tracker.md`.

### Triage labels

Default five-role vocabulary (needs-triage, needs-info, ready-for-agent, ready-for-human, wontfix). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: root `GLOSSARY.md` + `docs/adr/`, created lazily. See `docs/agents/domain.md`.

## Related docs

| Doc | Purpose |
|-----|---------|
| [PLAN.md](PLAN.md) | Full roadmap, milestones M0–M16 + native engine S0–S15 |
| [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) | Build, test, engines and repo layout (developer-facing; README is user-facing) |
| [docs/ENGINE_SELECTION.md](docs/ENGINE_SELECTION.md) | Build-time Swift vs Python engine (M16) |
| [docs/BATCH_EXPORT.md](docs/BATCH_EXPORT.md) | M14 batch export design |
| [docs/PERFORMANCE.md](docs/PERFORMANCE.md) | M12 benchmarks and baseline methodology (Phase 0) |
| [docs/ENGINE_PROTOCOL.md](docs/ENGINE_PROTOCOL.md) | NDJSON API |
| [docs/MANUAL_TEST_CHECKLIST.md](docs/MANUAL_TEST_CHECKLIST.md) | Manual smoke per milestone (M0–M15 and S0–S15) |
| [NegPy CLAUDE.md](Vendor/NegPy/CLAUDE.md) | Pipeline, `WorkspaceConfig`, feature pattern |
| [NegPy docs/PIPELINE.md](Vendor/NegPy/docs/PIPELINE.md) | Stage math (do not copy into NegSwift) |
