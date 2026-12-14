# Manual test checklist

Run these after each milestone before moving on. Record date, macOS version, and NegPy tag in the checklist header.

**Current app (M0–M15):** fully tested — automated gates and remaining manual rows below are checked. Re-run the [regression smoke](#regression-smoke-any-milestone-after-m4) before a release tag.

**NegPy 0.70 P0** (oracle pin + native default-path parity): **signed off** — automated gates and [human validation](#negpy-070-p0--human-validation) complete. **NegPy 0.70 P1** (edit-path parity: Oklab sat, knee warp, heal paint gate): **signed off** — automated gates and [human validation](#negpy-070-p1--human-validation) complete.

Native engine **S0–S14** automated gates are in. **S13** is done: S13a–m shipped and human rows checked; only optional **S13l** remains. Record the local ≥16 MP C-41 path in the header before any S look gate. S14 human A/B still needs a named local NEF and ARW.

**Header template:**

```
Date: 2026-09-05
macOS:
NegPy tag:
NegSwift commit:
Machine: (Apple Silicon / Intel)
Test scan path:
Native-engine scan (local C-41 TIFF ≥16 MP, not sample.tif): /Users/gacevedo/Downloads/Kodak Portra Gold 120 K6500-008.TIFF
Native-engine RAW NEF (S14): /Users/gacevedo/Downloads/Kodak Portra Gold 120 K6500-008.NEF
Native-engine RAW ARW (S14): /Users/gacevedo/Downloads/7C_04669.ARW
```

`App/NegSwiftUITests/Fixtures/sample.tif` is a tiny CI fixture. Every **S0–S14** look gate uses the named local ≥16 MP C-41 path above. Prefer a full-bleed or already-cropped frame for S4/S5 so holder borders do not dominate normalize bounds. S14 also names a local NEF and ARW.

---

## M0 — Bootstrap ✅

- [x] `cd Engine && uv sync` completes without error
- [x] Xcode builds NegSwift scheme (Debug) — `make build-app`
- [x] App launches; empty window; Quit from menu works

---

## M1 — Engine CLI ✅

- [x] `uv run negswift-engine info` prints negpy version and GPU status
- [x] `uv run negswift-engine open <tif>` prints JSON with hash and dimensions
- [x] Invalid path returns non-zero exit and readable stderr message

---

## M2 — Render PNG ✅

- [x] `render --out /tmp/test.png` produces a valid PNG (automated in pytest)
- [x] Output looks like a positive on a real orange-mask negative
- [x] Same frame in NegPy desktop at defaults looks broadly similar

---

## M3 — Daemon protocol ✅

- [x] `serve --stdio` responds to `ping` (pytest)
- [x] `render` via protocol returns base64 PNG (pytest)
- [x] Second `render` with same path is faster (warm cache) — manual
- [x] `cancel` during slow render (pytest)

---

## M4 — Swift preview ✅

- [x] Engine panel shows NegPy/Python/GPU on launch (⌘R)
- [x] Open File → preview in canvas
- [x] Error dialog for unsupported/corrupt file

---

## M5 — Film strip ✅

- [x] Import Folder lists supported files; thumbnails load progressively
- [x] Clicking strip item updates main preview
- [x] Import folder of 20+ frames — UI stays responsive between clicks

---

## M6 — Controls ✅

- [x] Process mode picker (C-41 / B&W)
- [x] Density slider updates preview (debounced, 300 ms)
- [x] Grade slider updates contrast
- [x] Chroma + WB sliders shift color
- [x] Auto Density / Auto Grade toggles wired to pipeline
- [x] Analysis Buffer slider (0–25%) — insets metering from frame/crop edge; visible when Auto Density is on
- [x] Apply Auto Density while cropping — in Crop pane while crop tool is open; live re-meter on drag when on
- [x] Values match NegPy desktop for same slider positions (± visual tolerance) — manual compare

---

## M7 — Persist ✅

- [x] Edit sliders → `.negpy` sidecar appears next to source (after ~1 s)
- [x] Quit and relaunch → edits restored via `load_config`
- [x] NegPy desktop opens same file with matching settings — manual compare

---

## M8 — Crop ✅

- [x] Crop Tool overlay — drag box, corner and edge handles, aspect ratio constraint
- [x] Click outside crop box applies crop and closes tool
- [x] Auto Density / Auto Grade stay stable while crop tool is open when **Apply Auto Density while cropping** is off
- [x] With **Apply Auto Density while cropping** on, crop drags re-meter live (debounced preview)
- [x] Analysis Buffer raises on full-frame scan — preview brightens/darkens vs 0% buffer
- [x] Rotate 90° CW / CCW
- [x] Fine rotation slider
- [x] Ratio picker (Free, 1:1, 3:2, …)
- [x] Export at full res reflects crop — automated in `test_export_applies_crop`

---

## M9 — Export ✅

- [x] Export JPEG / TIFF at full resolution (automated)
- [x] Export long edge (`target_px`) downsample (automated — `test_export_target_long_edge`, `ExportTests.exportTargetLongEdgeDownsamplesOutput`)
- [ ] Export sheet **Long edge** — default px follows crop ratio (1:1 → 1080, 4:5 → 1350, 3:2 → 1620, 16:9 → 1920, else 1080); output long edge matches stepper
- [x] Output dimensions reflect crop (automated)
- [x] NegPy desktop export matches (same config) — manual compare

---

## M9b — NegPy submodule (required before M10) ✅

- [x] Fresh `git clone --recurse-submodules` → `uv sync` → `negswift-engine info` works
- [x] No sibling `../../NegPy` required for engine to run
- [x] `Vendor/NegPy` at tag **0.71.1** (was 0.70.0); `git submodule status` clean
- [x] CI workflow checks out submodules and runs engine + Swift unit tests
- [x] Re-run M9 export smoke — output unchanged from pre-M9b

---

## M10 — Bundled app ✅ (superseded)

Historical: PyInstaller bundled `negswift-engine` into Release `.app`. **Superseded** — release is Swift-only; NegPy is dev oracle only.

- [x] `make build-release` produces Swift `.app` without `Contents/Resources/engine/`
- [x] Import → render → export on second Mac (no Python required)

---

## M11 — Polish ✅

- [x] Drag-and-drop import — folder, single file, or multiple scans onto the preview pane
- [x] Drop mixed folder + files shows an error (not both)
- [x] Drop multiple folders shows “one folder at a time” error
- [x] Dashed accent overlay while dragging over the preview pane only — not the sidebar (engine ready)
- [x] Process mode picker (C-41 / B&W)
- [x] Auto-detect C-41 / B&W on new scans (no sidecar); wand button re-runs detect on current frame
- [x] Preferences (⌘,) — preview quality, GPU toggle, optical dust removal (threshold, size), NegPy data folder (shared `edits.db` with desktop NegPy)
- [x] Keyboard: Space toggle fit, ⇧C crop tool, ⌘O import, ⌘E export; double-click preview toggles fit / 1:1
- [x] Keyboard (M13): ⇧S scratch tool; Enter finish polyline; ⌘Z undo last heal (M13b, scratch tool active)
- [x] Crop overlay hides during 90° rotation until preview catches up (no wrong-aspect flash)

---

## M12 — Performance (NegSwift-local) ✅

**Phase 0 — Measurement (do this first)** ✅

- [x] `docs/PERFORMANCE.md` exists with scenarios and capture commands
- [x] `uv run pytest tests/test_perf.py -v` (or `make bench-engine`) runs and emits JSON timings
- [x] Baseline recorded for: cold render, warm render, frame switch, export → preview
- [x] Baseline file archived at `Engine/tests/fixtures/perf_baseline.json` (machine, macOS, commit in JSON)
- [x] Optional: real-scan baseline with `NEGSWIFT_PERF_SCAN` on a ≥ 20 MP TIFF (manual, for PR notes)

**Phase 1 — Quick wins** ✅

- [x] Warm second `render` faster than cold (hash + cache path) — compare to Phase 0 baseline
- [x] Slider scrub — preview updates without main-thread hitch (decode off main)
- [x] Selected frame strip thumb updates without a second engine `render` after preview
- [x] Export then preview — softer cache cleanup (`release_source_cache=False` on export)
- [x] No preview parity regression vs NegPy desktop (spot-check M6)

**Phase 2 — Interactive editing** ✅ (engine)

- [x] `RenderExecutor` — single GPU worker; per-path supersession; cancel before hash/sidecar/load
- [x] Debounced slider — `previewGeneration` bumps when debounced task fires (not on every schedule)
- [x] Rapid density slider scrub — no pile-up of stale previews; UI stays responsive (manual M6)

**Phase 3 — Frame switch & strip** ✅ (Swift)

- [x] Preview preempts in-flight strip thumbnails; frame switch does not await previous-frame thumb
- [x] Parallel strip thumbs (`TaskGroup`, concurrency 3); selected/near-visible frames first
- [x] `open` prefetch on import / `selectFrame`; overlap `load_config` with prefetch
- [x] Skip `detect_process_mode` when a ``.negpy`` sidecar exists (`load_config.has_sidecar`)
- [x] Import folder 20+ frames — strip thumbs fill progressively; selected preview appears quickly (manual M5)
- [x] Frame switch baseline improved vs Phase 0

**Phase 4 — Preview transport (optional)** ✅

- [x] New transport format works; fallback PNG still works
- [x] IPC/decode baseline improved vs Phase 0 (re-run `make bench-engine` after merge)

**Phase 5 — Instant revisit (render memo)** ✅ (Swift)

- [x] Per-path preview memo LRU in `EngineSession` (`PreviewRenderMemo.swift`)
- [x] Memo hit on `selectFrame` skips engine `render`; loading overlay only on miss
- [x] Invalidate on edit, reset, export, save, preference change
- [x] Engine benchmark `frame_switch_revisit_ms` in `bench.py`
- [x] Navigate A → B → A with no edits — preview instant, no loading spinner (manual)
- [x] Edit on A, switch away, switch back — memo invalidated, fresh render shown (manual)
- [x] `frame_switch_revisit_ms` baseline recorded on real scan ≥ 20 MP
- [x] No preview parity regression vs NegPy desktop after memo paths (spot-check M6)

---

## M13 — Scratch Tool ✅

Sidebar **Scratch** section (toggle, brush size, Finish, undo). Canvas HUD shows zoom only. Default brush size **6** (NegPy `manual_dust_size`). See [PLAN.md](../PLAN.md) §7 M13.

**Phase 0 — Engine + config**

- [x] `manual_heal_strokes` / `manual_dust_size` round-trip in `FrameEditState` and sidecar save/load
- [x] `append_heal_stroke` IPC maps viewport points to source coords (pytest on rotated frame)
- [x] `render` with committed stroke changes preview pixels

**Phase 1 — Canvas**

- [x] ⇧S toggles scratch tool; mutual exclusion with crop tool
- [x] Click points along scratch/hair; double-click or Enter commits
- [x] Backspace removes last in-progress point; Esc clears points then exits tool
- [x] Sidebar Scratch section shows tool toggle, brush size (2–16), Finish, and hint text
- [x] Preview double-click zoom disabled while tool active
- [x] Quit/reopen — strokes restored from `.negpy`
- [x] Same sidecar opens in NegPy desktop with strokes visible
- [x] Export TIFF — repair at full resolution

**Phase 2 — Polish**

- [x] Placed-stroke overlay while tool active (optional)
- [x] Rotate frame 90° — new scratch still aligns with defect

**M13b — Undo last heal**

- [x] `undo_last_heal` engine IPC
- [x] ⌘Z with scratch tool active removes most recent committed stroke (not general edit undo)
- [x] Undo persists to sidecar and invalidates preview memo

---

## M14 — Batch export ✅

See [docs/BATCH_EXPORT.md](BATCH_EXPORT.md) and [PLAN.md](../PLAN.md) §7 M14.

**Phase 1 — Batch orchestration**

- [x] Export… sheet **All** scope exports every frame in the film strip
- [x] Each frame uses its own sidecar edits (crop, density, heals) — not the preview frame only
- [x] Progress overlay shows "N of M" and current filename; Cancel stops after current frame
- [x] Confirmation dialog when exporting 2+ frames
- [x] Frame switching disabled during batch export

**Phase 2 — Export sheet scope**

- [x] Export… sheet: scope picker (This Frame / Selected / All) when strip has 2+ frames
- [x] Summary line shows frame count and format
- [x] ⌘E default scope: current frame, or selected when 2+ strip items are selected
- [x] **Selected** scope when 2+ frames are multi-selected (⌘/shift-click in strip)

**Phase 3 — Automated tests**

- [x] `EngineSessionBatchExportTests` — all/selected scope, per-path configs, cancel, `isExporting` guard
- [x] `testBatchExportAllWritesMultipleJPEGs` UI test (folder import + batch export hook)

**Regression (manual)**

- [x] Single-frame Export… and Quick Export unchanged
- [x] Export All with 5+ mixed edits — all outputs correct dimensions and crop
- [x] Cancel mid-batch — no corrupt partial file; completed frames remain on disk
- [x] One output compared with NegPy desktop at same settings

---

## M15 — Zone tone controls ✅

See [PLAN.md](../PLAN.md) §7 M15.

- [x] Tone sidebar shows Shadows / Highlights Density pair below ISO-R Grade
- [x] Tone sidebar shows Shadows / Highlights Grade pair (split grade)
- [x] Shadows Density negative lifts deep shadows without midtone shift
- [x] Highlights Grade negative hardens highlights without flattening mids
- [x] Values match NegPy desktop Tone panel for same four sliders (± visual tolerance)
- [x] Quit and reopen — zone tone values restored from sidecar
- [x] `FrameEditStateTests` and `PreviewRenderMemoTests` pass for zone fields

---

## M16 — Build-time engine selection ✅

See [PLAN.md](../PLAN.md) §7 M16 and [ENGINE_SELECTION.md](ENGINE_SELECTION.md).

- [x] `make build-app` succeeds without `make sync` (Swift default)
- [x] Settings has **no** Engine picker
- [x] Settings ▸ Engine (formerly the Engine sheet) reports **Swift (native)** on default build
- [x] Import → preview → export works with no Python venv (default scheme **NegSwift**)
- [x] `make build-release` produces `.app` without `Contents/Resources/engine/`
- [x] ~~`make build-release-python`~~ — removed; use `make build-app-python` for dev oracle smoke

---

## M17 — Auto-orient (people and pets)

NegSwift-only (NegPy has no equivalent). Face roll decides the quarter turn; human body pose decides when no face does (backs of heads, small figures); animal body pose decides for a recognized cat or dog lying or standing. Frames without people or pets stay as scanned.

- [x] Automated: roll → turn mapping, vote and confidence gates; pose score threshold and lead (`AutoOrientTests`)
- [x] Automated: with every face painted out, body pose alone still turns `_DSF9238.RAF` upright (`bodyPoseTurnsAPortraitWithItsFaceHidden`)
- [x] Automated: a lying dog (`pet.TIF`, positive) is turned upright from all four quarter turns; the animal recognizer fires on none of the 12 RAFs (`petIsTurnedUprightFromEveryQuarterTurn`, `NEGSWIFT_AUTO_ORIENT_PET`)
- [x] Automated: on `_DSF9238.RAF` the answer follows the frame through all four quarter turns (`NEGSWIFT_AUTO_ORIENT_RAF`)
- [x] Automated: live import turns the portrait upright and crops on the turned frame; off leaves it; a hand-rotated sidecar is not turned again (`EngineSessionSquareFirstLiveTests`)
- [x] Automated: on 12 local camera-scan RAFs, every frame with people is decided correctly (4 turned, 1 left upright) and no frame without people is turned; with faces painted out, pose still decides 3 of 5 and gets none wrong; `open` costs about +67 ms per frame in a Debug build (face-free frames pay for the pose passes)
- [ ] Human: sideways portrait with no sidecar opens upright and cropped; sidecar has `rotation` and `negswift_auto_orient_checked: true`
- [ ] Human: Preferences → turn off **Turn people and pets upright**; a new sideways portrait stays sideways
- [ ] Human: rotate a turned frame back by hand, quit and reopen — it stays where you put it
- [x] Still wrong: frames without people or pets (buildings, streets, vehicles) are never turned; a sitting pet with no person is left alone; strip thumbnails show the scan as scanned until the frame is opened; Python oracle backend does not run the check

---

## M18 — Roll-average parity ✅

- [x] Automated: bounds selection matches NegPy 0.71.1 `resolve_bounds_detailed` / `luma_source_bounds` (luma only, color only, both, zero locked values, manual D-min/D-max) and the Cast average blend matches `blend_neutral_axis` (`RollBaselineTests`)
- [x] Automated: roll keys reach the in-process print from a sidecar and a lite save leaves them alone (`printInputsForwardsRollBaselineFromSidecar`, `rollKeysSurviveSave`); they are in the analysis and disk-cache keys
- [x] Automated oracle: `make compare-m18` — Swift vs Python MAE on a synthetic C-41 negative at the S8 pin (off, luma, color, both + Cast average, manual D-min/D-max)
- [x] Human: run Roll Analysis (Luma + Color) on a folder in NegPy desktop 0.71, open the same folder in NegSwift; frames match desktop, including a sunset or snow frame
- [x] Human: the same with Cast average on (C-41); frames match desktop
- [x] Human: edit Density on a roll-averaged frame, quit, open in desktop; the roll keys are unchanged and the frame still uses the roll average

---

## M20 — Copy and paste adjustments ✅

See [PLAN.md](../PLAN.md) §7 M20. Swift-only; each target saves its own full sidecar.

- [x] Automated: group rules — default groups, tone only, hand crop, auto crop pastes as armed, heal strokes replace (`AdjustmentPasteTests`)
- [x] Automated: live paste writes target sidecars, keeps the target's other edits and leaves the source alone; paste is off while the crop tool is on (`EngineSessionPasteAdjustmentsTests`)
- [x] Human: edit frame A, **Edit ▸ Copy Adjustments…** (⌘⇧C); sheet reads "From A"; Copy. ⌘-click B and C, ⌘⇧V — pastes at once, no sheet; notice reads "Pasted … to 2 images · ⌘Z to undo"; strip thumbs and canvas update
- [x] Human: copy only **Color**, paste onto a frame with a Density edit — Density is unchanged
- [x] Human: paste **Crop & Rotation** from an auto-cropped frame — each target crops to its own borders
- [x] Human: paste onto a B&W frame never opened (autodetect on, Process & Auto off) — it stays B&W
- [x] Human: group choice in the Copy sheet is remembered after it closes and after relaunch
- [x] Human: Edit menu reads **Paste Adjustments (Tone, Color)** for what was copied
- [x] Human: **Copy Adjustments (Last Choice)** (⌥⌘⇧C) copies with no sheet, using the last choice
- [x] Human: open a pasted frame in NegPy desktop — same density / grade / WB
- [x] Automated: Undo Paste puts back each target's edit and sidecar, removes sidecars the paste created, and turns off once a target is edited (`EngineSessionPasteAdjustmentsTests`); ⌘Z picks heal undo first (`MainWindowCommandBridgeTests`)
- [x] Automated: Shadows Density and heal brush size moved back to default reach the sidecar (`zoneToneBackToZeroReachesTheSidecar`)
- [x] Human: paste onto 3 frames, ⌘Z — Edit menu reads **Undo Paste Adjustments**; thumbs and canvas return to before; quit and reopen — values are the old ones
- [x] Human: paste, then move a slider on a target — ⌘Z no longer undoes the paste
- [x] Human: scratch tool on, commit a heal, ⌘Z — Edit menu reads **Undo Last Heal** and removes the stroke
- [x] Human: ⌘Z / ⌘⇧Z in the export long-edge field undo and redo typing, not a paste
- [x] Automated: Edit ▸ Undo routes to a focused text field, else to heal / paste undo (`undoMenuGoesToTheTextFieldWhileEditing`); undo stays on after the selected target re-renders with app-default autos (`undoStaysOnAfterTheSelectedTargetSettles`)


---

## M21 — Hold to compare

See [PLAN.md](../PLAN.md) §7 M21. Swift-only; no engine or protocol change. Clipping overlay rows come with that half of M21.

- [x] Automated: the baseline keeps process mode and framing and resets tone, color, autos and heal strokes; the key is plain `\` (Shift allowed, not ⌘ ⌥ ⌃) (`HoldToCompareTests`)
- [x] Automated: first hold renders the default once, the next hold after a slider edit reuses it, a framing change renders again, and the scratch tool blocks compare (`HoldToCompareTests`)
- [ ] Human: edit Density, Grade and CMY on a frame; hold `\` — badge reads **Before · Default Settings** and the canvas shows the default print at the same crop and turn; let go — the edit is back
- [ ] Human: hold `\` a second time on the same frame — default print shows with no spinner
- [ ] Human: crop or turn the frame, hold `\` — default print matches the new framing
- [ ] Human: crop tool (⇧C) or scratch tool (⇧S) on — `\` does nothing; typing `\` in the export long-edge field types it
- [ ] Human: hold `\`, ⌘-Tab away and back — the canvas shows the edit, not the default
- [ ] Human: the sidecar does not change from holding `\` (no save, no thumbnail change)
---

## UI modernization — Phase 1 (layout)

Sidebar is the film strip only; adjustments live in a trailing inspector; window title shows the frame. No engine or protocol change.

- [x] Automated: set-based film strip selection keeps the primary while it stays selected, promotes the first added frame otherwise, ignores empty sets (`EngineSessionFilmStripSelectionTests`)
- [x] Human: film strip thumbnails appear (spinner while loading)
- [ ] Human: click, ⌘-click, ⇧-click and arrow keys select frames; batch export "selected" uses that selection
- [x] Human: Open Folder… / Open File… sit at the top of the sidebar with and without frames loaded
- [ ] Human: inspector sections (Process Mode, Crop & Rotate, Repair, Tone, Color) collapse and expand; state survives relaunch
- [x] Human: Auto Density / Auto Grade are compact checkboxes, matching the slider labels
- [ ] Human: toolbar button and ⌃⌘I hide and show the inspector; window title shows frame name and "n of N · process mode"
- [ ] Human: new window opens at 1440×900

---

## UI modernization — Phase 2 (toolbar and tools)

Tools, geometry, zoom and export move to the toolbar; tool options appear in the inspector only while the tool is on.

- [x] Automated: UI tests find Open (+), Quick Export / Export…, Crop and Scratch toggles in the toolbar; Repair controls hide when the scratch tool turns off (`NegSwiftUITests`)
- [x] Human: + menu offers Open Folder… / Open File… with and without frames loaded
- [x] Human: Crop and Scratch toolbar toggles show their inspector section only while on; canvas shows a one-line hint for the active tool
- [x] Human: Rotate Left / Right, Flip Horizontal / Vertical buttons and zoom toggle act on the current frame
- [x] Human: Tone and Color sections start expanded
- [ ] Human: toolbar items fit at the default window width with sidebar and inspector open

---

## UI modernization — Phase 3 (polish)

Empty state, error notices, Export sheet, Reset and Engine placement, zone sliders.

- [x] Automated: Export sheet opens; preview error notice appears for a mixed drop (`NegSwiftUITests`)
- [ ] Human: with nothing open, the canvas shows "No Scans Open" with Open Folder… / Open File…; while the engine starts it shows a spinner
- [ ] Human: engine failure shows "Engine Unavailable" with a working Retry button
- [ ] Human: error notices have a warning icon and a close button that dismisses them
- [ ] Human: Export sheet — format, size, long edge, JPEG quality and destination work; switching JPEG/TIFF and Full size/Long edge does not hang or jump
- [ ] Human: Reset Adjustments… (inspector footer and Edit menu) asks for confirmation; "Reset All N Modified Images" appears only when more than one frame is modified
- [ ] Human: Settings has General and Engine tabs; Engine shows status and Restart Engine
- [ ] Human: zone sliders are full-width rows under Print Density and ISO-R Grade

---

## Native Swift engine (S0–S15)

Swift is the default **app** backend (M16). Parity A/B uses `make compare-*` scripts or a **NegSwift-Python** build on the **same** named scan, then the checks below. Do not fail a vertical for items listed under **Still wrong** in the native-engine plan. Do not compare Swift-at-S4 to Python-at-app-defaults (autos + sharpen on) — that is S5+S8.

Pinned S4 config (both backends): `auto_exposure=false`, `auto_normalize_contrast=false`, Lab off (`sharpen=0`, `skin_protection=0`, `saturation=1`), identity geometry, no heal/dust, `cast_removal_strength=0.5` (C-41), Neutral paper, BPC on (`paper_black=false`).

Pinned S5 config (both backends): S4 pin with `auto_exposure=true`, `auto_normalize_contrast=true`; Lab still off; identity geometry unless testing **Apply Auto Density while cropping**.

Pinned S8 config (both backends): S5 pin plus Lab defaults (`saturation=1`, `sharpen=0.25`, `skin_protection=0.5`). This is the first fair default-look A/B.

### S0 — Scaffold, A/B hook, harness

- [x] `Packages/NegSwiftEngine` builds for macOS (`make test-native-engine`)
- [x] ~~Preferences Engine toggle~~ removed in M16 — use `NegSwift-Python` scheme or `make compare-*` for A/B
- [x] ~~Switching backend restarts session~~ — build-time selection only (M16)
- [x] MAE harness runs on `/Users/gacevedo/Downloads/Kodak\ Portra\ Gold\ 120\ K6500-008.TIFF` and writes a report (no look claim) — `make compare-engines`
- [x] Header above names a local C-41 TIFF ≥16 MP
- [x] Still wrong at S0: Swift preview was a gray stub. From S2 it is a log-normalized positive (harsh/flat vs Python; not a look claim)

### S1 — Decode + process-mode detect

- [x] 16-bit untagged TIFF stays linear (`make test-native-engine`; `make compare-linear-decode` MAE 0 on `sample.tif`)
- [x] Swift backend, real scan: **orange mask still orange** (unprocessed linear)
- [x] Untagged 16-bit TIFF is not sRGB-decoded (no crushed/dark orange)
- [x] Process-mode detect / wand agrees with Python on this C-41
- [x] (If available) a B&W scan detects as B&W on both backends — `/Users/gacevedo/Downloads/Ilford HP5 Plus 135W-004.TIFF`
- [x] Still wrong: not a positive; sliders do nothing useful yet

### S2 — Log-normalize (not invert)

- [x] Ported `test_normalization_unclamped` numbers (`make test-native-engine`)
- [x] C-41 reads as a **color positive**; orange mask gone
- [x] Image is harsh/flat vs Python at app defaults
- [x] No leftover “crude invert” path in the package
- [x] Still wrong: density, grade, WB, sharpness, crop. Not a full-pipeline MAE gate

### S3 — Working OETF (unit / synthetic only)

- [x] Swift OETF unit tests / ramp goldens pass (563/256, no linear segment)
- [ ] Optional: linear vs encoded ramp PNGs look like a power curve (`negswift-engine-swift oetf-ramp --out-dir DIR`)
- [x] **Do not** A/B a scan against Python for this vertical
- [x] Still wrong: scan preview unchanged until S4a applies encode

### S4a — H&D + density/grade + cast + BPC + OETF

- [x] Both backends pinned as above (autos off, Lab off)
- [x] A/B same scan at defaults of that pin: Swift tracks Python (color/cast included)
- [x] Print Density moves both backends the same way
- [x] Grade moves both backends the same way
- [x] MAE gate: `make compare-s4a` MAE ≤ 0.02 on `sample.tif` (measured ~0.016) and the real scan at `--long-edge 256` (measured ~0.005). PSNR is informational; max-abs can spike on holder/edge pixels
- [x] Still wrong: autos, zone/CMY, Lab softness, crop, heal

### S4b — Zone + CMY

- [x] Unit goldens: zone density/grade slider-response + `filtration_offsets` (`make test-native-engine`)
- [x] MAE gate: `make compare-s4b` MAE ≤ 0.02 on `sample.tif` (zone ~0.018, CMY 0) and the real scan at `--long-edge 256` (zone ~0.006, CMY ~0.005)
- [x] Same S4 pin; one slider at a time vs Python
- [x] Shadows Density
- [x] Highlights Density
- [x] Shadows Grade
- [x] Highlights Grade
- [x] WB Cyan / Magenta / Yellow
- [x] Still wrong: autos, Lab, crop, heal

### S5 — Auto Density / Auto Grade + metering

- [x] MAE gate: `make compare-s5` MAE ≤ 0.02 on `sample.tif` (measured ~0.0006) and the real scan at `--long-edge 256` (measured ~0.011)
- [x] Autos on, Lab still off; A/B closer to current NegSwift
- [ ] Analysis Buffer changes the look on a full-frame scan
- [x] **Apply Auto Density while cropping** off: crop drag does not re-meter
- [x] Same toggle on: crop drag re-meters (debounced)
- [x] Still wrong: Lab softness; stored-crop overlay polish (S6)

### S6 — Stored geometry

- [x] MAE gate: `make compare-s6` MAE ≤ 0.02 on `sample.tif` (crop/rot/flip ~0.0006; fine-rot ~0.0023; cropped 24×16 vs full 48×32). Real scan at `--long-edge 1600`: rot/flip/fine-rot ~0.005; autos-off crop ~0.014; autos-on crop ~0.034 (preview resample vs full-res nearest — not a geometry miss)
- [x] Crop box matches Python; click-outside applies
- [x] 90° CW / CCW matches Python
- [x] Flip H/V and fine rotation match Python
- [x] Crop-tool preview is the uncropped frame (`crop_preview_full`)
- [x] Preview / CLI render pixel size shrinks with crop (same as M8 / `test_crop.py`; Swift export is S9)
- [x] Still wrong: autocrop *detect* (S11)
- [x] Crop Offset: `make compare-crop-offset` — Swift vs Python MAE and inset size with no crop (full and 800 px long edge), a manual crop and a resolved auto crop. Auto Density meters the inset region, as NegPy `active_roi`
- [ ] Crop Offset: a frame with no crop shows a thin inset border trimmed, and matches NegPy desktop on the same sidecar
- [ ] Crop Offset: an auto-cropped frame's exposure matches NegPy desktop on the same sidecar (offset 1, the NegSwift default)
- [ ] Crop Offset: a scratch stroke on a frame with no crop lands where it was drawn

### S7 — Sidecar + stdio

- [x] Quit/reopen restores edits from `.negpy` on the Swift backend
- [x] Python NegSwift opens the same sidecar
- [x] NegPy desktop opens the same sidecar (lite keys; hidden keys preserved)
- [x] Engine pytest (`make test-s7-stdio`) + `EngineClientIntegrationTests` (set `NEGSWIFT_ENGINE` to the Swift binary) against Swift `serve --stdio`
- [x] Still wrong: look (already gated in S4–S6). Desktop CLAHE/toning/HDR sidecars will not match

### S8 — Lab defaults (default look lock)

- [x] MAE gate: `make compare-s8` MAE ≤ 0.02 on `sample.tif` (defaults + chroma 1.3 ~0.0006) and the real scan at `--long-edge 256` (~0.013) / `--long-edge 1600` (~0.006). PSNR is informational; max-abs can spike on holder/edge pixels
- [x] A/B at **app defaults** (autos on + Lab on): Swift no longer softer than Python
- [x] Chroma slider matches Python
- [x] Default sharpen 0.25 and skin protection 0.5 are on (no extra UI)
- [x] Still wrong: export ICC details (S9), heal (S10a)

### S9 — Export

- [x] JPEG then TIFF, original resolution (`make compare-s9` on `sample.tif`: full 48×32, crop 24×16). Preview.app / Photos still a human open
- [x] Crop shrinks export pixels (`test_export_applies_crop` + Swift `exportAppliesStoredCrop`)
- [x] Overwrite suffix is `stem` then `stem_2` (same as Python `export.py`)
- [x] `make test-s9-stdio` — `test_export.py` against Swift `serve --stdio`
- [ ] Human: Preview.app / Photos open the files; pixel size matches Python export of the same sidecar
- [x] Still wrong: heal/dust/autocrop (S10–S11)

### S10a — Heal

- [x] `append_heal_stroke` maps viewport points through `uv_grid` (`make test-s10a-stdio` + Swift `HealTests`)
- [x] Preview-res inpaint bakes on decoded linear before geometry (speck / scratch unit tests)
- [x] Human: ⇧S polyline; scratch fades on preview
- [x] Human: ⌘Z pops last stroke
- [x] Human: rotate 90°, new stroke still hits the defect
- [x] Human: quit/reopen restores strokes from `.negpy`
- [x] Still wrong: optical dust (S10b); full-res Navier–Stokes

### S10b — Optical dust

- [x] Preferences `dust_remove` / threshold / size honor on Swift (`make compare-s10b` + `OpticalDustTests`)
- [x] Dust off is baseline; dust on recedes a synthetic speck vs Python (preview-res MAE)
- [x] Human: Preferences dust on — specks recede vs Python on a dirty scan
- [x] Human: Dust off restores them
- [x] Human: Threshold / size move the same way as Python
- [x] Still wrong: full-res OpenCV / Navier–Stokes hair inpaint

### S11 — Autocrop detect

- [x] Holder scan auto-crops; rect stored (`crop_from_auto`, `crop_detect_key`) (`make compare-s11` + Swift `AutocropTests`)
- [x] Second render with no edit does **not** change the rect (`make test-s11-stdio`)
- [x] Preview and export share the same crop
- [x] Human: holder scan auto-crops; sidecar freeze; preview and export share the same rect
- [x] Automated: the film box is NegPy's consensus detector (`FilmBoundsDetect`, port of `negpy_core` `detect.rs`); it matches NegPy's box on 12 local camera-scan RAFs and `sample.tif` (`FilmBoundsDetectTests`, `AutocropTests`)
- [ ] Human: Swift backend, `_DSF8434.RAF` (or another camera-scan RAW with no clipping bed) auto-crops in the same class as Python
- [x] Rotate 90°, flip, or Fine Rotation on a frozen auto crop re-detects once under the new key and re-freezes it; crop-tool drags keep the stored rect (`AutoCropBackendFlowTests`, `AutoCropSessionFlowTests`)
- [x] A frozen auto crop saves as `crop_from_auto: true` (no `auto_crop_enabled`, which migrates over it); a manual crop saves `crop_from_auto: false`; Reset Crop writes `crop_rect: null` (`AutoCropSidecarTests`)
- [ ] Human: auto-cropped holder scan, Fine Rotation ±2° then close the Crop Tool — crop re-fits with no holder wedges; sidecar `crop_detect_key` updates
- [x] Still wrong: keystone / k1 (unused in lite)

### S12 — Metal (optional)

- [x] S12: CPU-vs-Metal MAE on used WGSL stages (`make compare-s12` + Swift `MetalParityTests`). App Swift backend uses Metal when available; CLI/stdio stay CPU
- [x] S12 human: slider drag stays interactive on a ~20 MP scan (Swift backend)

### S13 — Interactive + first-load performance

S13a–m (slider reprints + one decode + Accelerate + splash/thumbs + progressive first paint + GPU present + X-Trans PPG + queue/prefetch + disk preview cache + **target_px export perf**) automated gates and human rows are done. Only optional **S13l** remains. Not a look gate except S13i X-Trans PPG (keep S8/S14 MAE).

- [x] S13a: density-only reprint skips heal / dust / orient / analyze (`make compare-s13` / `ReprintCacheTests`)
- [x] S13a human: Print Density / Grade drag on the ~20 MP scan; no look change vs S8
- [x] S13b: Metal geometry MAE vs CPU (`MetalGeometryTests`, S6 variants including fine-rot)
- [x] S13b human: 90° and fine-rot on the ~20 MP scan feel in the same class as Python GPU
- [x] S13c: in-process preview present skips JPEG/base64; slider/rotate does not re-upload linear
- [x] S13c human: frame switch then slider drag — canvas updates without a JPEG hitch
- [x] S13d: one linear decode per file — detect + open + render share one ImageIO/LibRaw pass; `PipelineStats.decode == 1` on first `selectFrame`; `make compare-s13` / `DecodeReuseTests`
- [x] S13e: vImage / vDSP replace extract, sRGB→linear, `areaDownsampled`, Metal RGB↔RGBA swizzle, and LibRaw `uint16→float`; `make compare-s13` / `AccelerateConvertTests`; linear/S8/S14 MAE stay green
- [x] S13e human: RAF folder open is in the same class as Python (no crushed lightbox)
- [x] S13f: `open(includeSplash: true)` returns embedded JPEG on RAW cold open; strip thumbs use ImageIO thumbnail or RAW embedded JPEG (not a full print) (`SplashThumbTests`)
- [x] S13f human: folder of 20 frames fills thumbs without blocking the selected preview
- [x] S13g: progressive first paint (512 or splash, then 1600/2400); `analysisOversample` deferred until Analysis Buffer or refine; settled frame matches S8 (`ProgressivePaintTests`)
- [x] S13g human: first paint appears quickly, then refine; settled canvas matches S8
- [x] S13h: GPU present with no full-buffer `getBytes`; slider reprint upload/download stays 0; CPU-vs-Metal MAE unchanged (`GPUPresentTests`)
- [x] S13h human: first present and slider reprints on the ~20 MP scan stay in the same class as Python GPU (no ColorSync hitch)
- [x] S13i: X-Trans preview uses PPG (not AHD); one `libraw` handle per file (`RawDecodeTests`); S14 MAE on named NEF/ARW/RAF (`NEGSWIFT_S14_RAF`)
- [x] S13i human: X-Trans preview faster than AHD with no crushed crop
- [x] S13j: TIFF/JPEG decode in parallel; selected-frame preview outranks strip jobs; neighbor prefetch loads linear buffers (`QueuePrefetchTests`)
- [x] S13j human: import 20+ TIFFs stays responsive; clicking frame B cancels queued thumbs
- [x] S13k: processed-preview disk cache + longer-lived working sets (`ProcessedPreviewDiskCacheTests`); look unchanged vs S8 on cache hit
- [x] S13k human: quit/reopen same folder restores canvas without a full decode when the sidecar is unchanged; look unchanged
- [x] S13m: `target_px` export prints at `export_target_long_edge_px` (not full-res then shrink); a cropped print short of the target renders again at a larger decode edge (`ExportTests.exportTargetLongEdgeNeverUpscalesACroppedPrint`); reuses preview linear / reprint cache when export edge ≤ preview edge; `native_export_ms` in `NEGSWIFT_PERF_LOG` (`make compare-s9-target` / `ExportPerfTests`)
- [x] S13m human: Quick Export / Instagram-sized export on the ~20 MP scan feels in the same class as preview-settled work (no multi-second full-res stall after editing)
- [ ] S13l: optional — Metal dust / autocrop / histograms only if Instruments still shows those CPU stages hot after S13d–h (profile first; UX knobs were tried and dropped)
- [x] Stage timers in `NEGSWIFT_PERF_LOG` / `PipelineStats`: detect, open-autocrop, LibRaw, `areaDownsampled`, Metal upload+download, ColorSync (LibRaw and `areaDownsampled` count in `decode_ms`; ColorSync in `present_ms`)
- [x] Human: Swift backend, 16-bit TIFF ≥16 MP — first open in the same class as Python
- [x] Human: Swift backend, folder of 3+ RAF — thumbs fill; first preview auto-crops; clicking another frame leaves “Loading image…” and shows a preview
- [x] Still wrong until later phases: JXL / Coolscan NEF / Noritsu / FFF / Pakon special loaders (S14); export may stay CPU readback; Python IPC remains M12

### S14 — Camera RAW (LibRaw)

- [x] Discover / Open accept camera RAW on the Swift backend (NEF, ARW, CR2, DNG, … — not only NEF/ARW)
- [x] Automated: `make compare-s14` keeps `sample.tif` green; synthetic LinearRaw DNG when LibRaw is linked; local RAW is skip-if-missing (`NEGSWIFT_S14_NEF` / `NEGSWIFT_S14_ARW` / `NEGSWIFT_S14_RAF` / `NEGSWIFT_S14_RAW`)
- [x] Automated: preview/thumb RAW decode uses LibRaw `half_size` (LINEAR) when a long edge is set; export stays full-size (`RawDecodeTests`)
- [x] Automated: lightbox RAF auto-crop print is not crushed — preview shrink is box-average, not nearest (`fujiRAFLightboxCropPrintIsNotCrushed`)
- [x] Linear decode MAE vs Python on named local NEF and ARW (`compare-s14`; sensor-native, not ImageIO camera RGB; MAE ~1e-10)
- [x] S8 working-space MAE on those files at `--long-edge 256` (MAE ~1e-7)
- [x] Human: Swift backend, NEF — orange mask still orange; A/B at app defaults vs Python
- [x] Human: same for ARW (and any other camera RAW you have)
- [x] Human: Swift backend, Import Folder of 3+ RAWs — tracked under S13f / S13j (thumbs + first-open), not a closed S14 look gate
- [ ] Human: Xcode ⌘R (Debug, scheme NegSwift) opens a camera RAW with no `DECODE_FAILED`, and the build log has no `NegSwiftLibRaw built WITHOUT LibRaw` warning (if present: reset package caches — [ENGINE_SELECTION.md](ENGINE_SELECTION.md#libraw-swift-builds))
- [x] Still wrong: JXL, Coolscan NEF, Noritsu / FFF / Pakon special loaders, demosaic picker, IR sidecars

### S15 — Square First (auto straighten, rotation only)

- [x] Automated: NumPy `default_rng(0)` draws match (`pcg64MatchesNumPyDefaultRngZero`); tilted holder fits undo ±0.8–7° within 0.15° (`FrameSkewTests`)
- [x] Automated: squares once per arm; own Fine Rotation or Square First off never turns; key gains `|square` (`FrameSkewTests`, `AutoCropBackendFlowTests`)
- [x] Automated: open and render report the angle; the session freezes `fine_rotation` + `autocrop_squared`; Reset Crop re-arms (`AutoCropSessionFlowTests`)
- [x] Automated oracle: `make compare-s15` — Swift vs NegPy `squared_geometry` (keystone off), angle Δ ≤ 0.1° on the synthetic tilts
- [ ] Human: tilted holder scan with no sidecar opens level and cropped; sidecar has `autocrop_square`, `autocrop_squared`, `fine_rotation`
- [ ] Human: Preferences → turn off **Straighten to film edges**; a new tilted scan stays tilted and still crops
- [ ] Human: the same scan in desktop NegPy shows the same Fine Rotation (Tilt/Swing stay 0)
- [x] Automated: on 12 local camera-scan RAFs, all 12 match NegPy's trust decision and land within 0.06° (`compare_s15_skew.py --scan …`, report only)
- [x] Automated: a holder whose far edge leaks a thin line of light stays out of the squared crop (`FilmBoundsDetectTests`; `_DSF9229.RAF` locally)
- [x] Automated: live session on the native backend freezes the squared angle on import, TIFF and RAF (`EngineSessionSquareFirstLiveTests`; RAF via `NEGSWIFT_S14_RAF`)
- [x] Still wrong: keystone (Tilt/Swing) fit, LSD start angles, profile-line fallback for frames with no film box, cheap strip thumbs before the first freeze

---

## UI automation (NegSwiftUITests)

Run from `App/` (requires `cd Engine && uv sync` first):

```bash
xcodebuild -scheme NegSwift -configuration Debug -destination 'platform=macOS' \
  -only-testing:NegSwiftUITests test
```

- **Quit any manually launched NegSwift** (e.g. from Xcode ⌘R) before UI tests — XCTest launches its own instance; a running copy can cause hangs or failures.
- Functional tests use launch hooks (`-UITesting`, `NEGSWIFT_UI_TEST_*` env) for import, drop simulation, and export paths — not real drag-and-drop or `NSOpenPanel`.
- Fixture scan: `App/NegSwiftUITests/Fixtures/sample.tif`

---

## NegPy 0.70 P0 — human validation

Validate the oracle pin and native default-path ports (Adobe RGB luma, Shadow Hold, cast rewrite, chroma denoise, sidecar migration). Use scheme **NegSwift** (native). For A/B, open the same scan in **NegPy desktop 0.70** at matching settings, or build **NegSwift-Python** after `make sync`.

**Header for this pass:** fill Date / macOS / NegPy tag `0.70.0` / NegSwift commit / named ≥16 MP C-41 path above.

### Automated (confirm locally)

- [x] `git -C Vendor/NegPy describe --tags` → `0.70.0`
- [x] `cd Engine && uv run negswift-engine info` → `negpy_version` is `0.70.0`
- [x] `make compare-s4a compare-s4b compare-s5 compare-s8` — all `ok: true`
- [x] `make compare-s12` — MetalParityTests green
- [x] `cd Engine && uv run pytest tests/ -q` — green

### App smoke (native Swift)

- [x] `make build-app` (or Xcode ⌘R, scheme NegSwift) — app launches
- [x] Import Folder with a real C-41 roll (≥3 frames) — strip thumbs load; selecting a frame paints a positive preview
- [x] New frame without sidecar: orange-mask C-41 stays **C-41**; true B&W film detects **B&W** (wand re-detect OK)
- [x] App defaults (autos on): midtones look stable; soft Auto Grade does not crush shadows oddly (Shadow Hold)
- [x] Cast: a cool/warm cast negative cleans up with Cast Removal at default strength; no wild green/magenta swing vs NegPy 0.70
- [x] Chroma denoise (default on): color grain softens vs a forced `chroma_denoise: 0` sidecar; B&W mode does not blur luminance grain the same way
- [x] Density / Grade / Saturation / zone tone / CMY still update the preview; export JPEG of one frame looks like the canvas
- [x] Quit and reopen — edits restore from `.negpy`

### Sidecar / migration

- [x] Open a **pre-0.70** `.negpy` that had `toe_width` / `shoulder_width` — app loads without error; file re-saves without those keys
- [x] Same migrated sidecar opens in NegPy desktop 0.70 (lite keys match; no unknown-key storm)
- [x] Optional: old `narrowband_scan: true` on a C-41 frame migrates to `paper_profile: pakon` (Neutral LUT path may still ignore stock look — expected for P0)

### A/B look (same scan, app defaults)

- [x] Named local C-41 TIFF: NegSwift native vs NegPy 0.70 desktop — density, color cast, and Lab sharpen/denoise feel matched (not pixel-identical; holder edges can differ)
- [x] Optional: NegSwift vs NegSwift-Python at the same defaults — same check
- [x] Deferred edit-path items moved to [P1](#negpy-070-p1--human-validation) (signed off). Later still: print-stock LUTs, Preflash / Hold Black UI

### Still wrong after P0

- [x] No frame documented where native and NegPy 0.70 disagree badly enough to block P0 (holder/edge MAE spikes remain expected)

---

## NegPy 0.70 P1 — human validation

Edit-path parity after P0: Oklab saturation, Toe/Shoulder `knee_warp`, heal optical paint gate. Use scheme **NegSwift** (native). A/B against NegPy desktop 0.70 or **NegSwift-Python**.

**Header for this pass:** fill Date / macOS / NegPy tag `0.70.0` / NegSwift commit / named scan above.

### Automated

- [x] `make compare-s4a compare-s4b compare-s5 compare-s8 compare-s12` — still green (sat=1 / toe=0 / no-heal defaults); S4b-knee + S8-chroma pins green
- [x] Native unit tests: PhotoLab Oklab sat, PrintCurve knee warp, HealInpaint paint gate (`make test-native-engine` filters as needed)
- [x] Saturation ≠ 1 compare pin (S8-chroma) + PhotoLab/MetalParity CPU↔Metal MAE at 0.7 / 1.3 green

### App / look

- [x] Saturation scrub below and above 1.0 updates preview; skin tones do not shift hue oddly vs NegPy at the same sat
- [x] Sidecar with non-zero `toe` / `shoulder` (from NegPy desktop or hand-edit) changes shadow/highlight roll-off vs 0/0; 0/0 matches P0 look
- [x] Scratch tool: dense hair/speck under a stroke heals; clean grain under the same stroke stays (optical gate)
- [x] Export JPEG of a sat-adjusted + healed frame matches the canvas

### Deferred beyond P1

- [ ] Preflash / Hold Black lite UI
- [ ] Print-stock LUTs (non-Neutral `paper_profile`)
- [ ] RAW `user_sat` white-level pin

---

## NegPy 0.71 pin — bounds under flip and turn

NegPy 0.71.0 (2e2bfbb6) trims the block-median analysis grid symmetrically, so an odd-sized frame meters the same auto bounds after a flip or a quarter turn. The native port is in `LogNormalization.blockMedianGrid`. Odd-sized frames meter slightly differently once; the processed-preview disk cache format is bumped to 2 so old previews rebuild.

**Header for this pass:** fill Date / macOS / NegPy tag `0.71.1` / NegSwift commit / named scan.

### Automated

- [x] `git -C Vendor/NegPy describe --tags` → `0.71.1`; `uv sync --locked` passes; `uv run pytest tests/` green
- [x] `BoundsOrientationTests` (port of NegPy `test_bounds_orientation.py`): 4 turns × flip, bounds within 1e-6
- [x] `make test-native-engine` (373 tests) and `make compare-s5 compare-s6 compare-s8 compare-s13 compare-s14` green at the new pin (S5/S8 MAE ≈ 1.7e-5)

### App

- [ ] Odd-sized scan (for example a cropped TIFF): rotate 90° four times and flip — density and color do not shift
- [ ] A frame that auto-orient (M17) or Square First (S15) turns prints the same as the unturned frame at matching settings
- [ ] Previously viewed frames re-render once after upgrade (no stale preview from the old disk cache)

---

## Regression smoke (any milestone after M4)

Current app (M0–M15) last passed this list. Re-run before a release tag (and after the 0.70 P0 human section):

1. Open 3 different formats (TIFF, RAW if available, JPEG scan)
2. Adjust density + export
3. Open in NegPy desktop — sidecar still valid
4. (After M14) Export All on a folder of 3+ scans — correct file count and per-frame crops
