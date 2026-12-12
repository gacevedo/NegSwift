# Developing NegSwift

How NegSwift is built, tested and laid out. For using the app, see the [README](../README.md). Contributors and coding agents: read [AGENTS.md](../AGENTS.md) first.

## Engines

The shipping app links the **native Swift engine** in `Packages/NegSwiftEngine` (in-process, CPU-first, Metal for selected stages). The Python engine in `Engine/` wraps upstream [NegPy](https://github.com/marcinz606/NegPy) and is the **parity oracle** for `make compare-*` and the engine pytest suite. It is not shipped.

| Backend | Role | How it runs |
|---------|------|-------------|
| **Swift (native)** — default | Approved in-process port of the NegSwift lite path | Linked into the app; no subprocess |
| **Python (oracle)** — dev only | Full NegPy pipeline | `Engine/.venv` subprocess via the **NegSwift-Python** scheme |

Both backends speak the same [NDJSON protocol](ENGINE_PROTOCOL.md). Engine selection is compile-time — see [ENGINE_SELECTION.md](ENGINE_SELECTION.md).

## Requirements

- macOS 26.5 or later, Xcode
- [uv](https://docs.astral.sh/uv/) and Python 3.13 (Python engine and tests only)
- Camera RAW: `brew install libraw libomp` (build without it using `NEGSWIFT_LIBRAW=0`)

## Build and test

```bash
git clone --recurse-submodules https://github.com/gacevedo/NegSwift.git
cd NegSwift
make build-app             # Swift Debug build; run from Xcode (⌘R), scheme NegSwift
make sync                  # init submodule + uv sync (Python oracle and pytest)
make test                  # native SwiftPM + Swift tests + engine pytest
make test-native-engine    # NegSwiftEngine package only
make bench-engine          # refresh synthetic perf baseline JSON
make compare-engines       # Python vs Swift display MAE (informational)
make build-release         # Swift Release .app
```

Cloned without submodules? Run `git submodule update --init --recursive`.

If LibRaw was installed after Xcode first opened the project, camera RAW stays disabled until you reset the package cache: **File ▸ Packages ▸ Reset Package Caches**, then **Product ▸ Clean Build Folder**.

**Python oracle:** scheme **NegSwift-Python** or `make build-app-python` after `make sync`. Override the subprocess path with the `NEGSWIFT_ENGINE` env var. The standalone CLI `negswift-engine-swift serve --stdio` passes the protocol tests via `make test-s7-stdio`.

NegPy contributors can point the Python engine at a sibling checkout via `Engine/pyproject.override.toml` (see [Engine/README.md](../Engine/README.md)).

Distribution builds, signing and notarization: [RELEASE.md](RELEASE.md).

## Layout

```
NegSwift/
├── Vendor/NegPy/            # upstream color science (git submodule, pinned SHA)
├── Packages/NegSwiftEngine/ # native Swift engine + negswift-engine-swift CLI
├── App/                     # SwiftUI macOS app (Xcode)
├── Engine/                  # thin Python daemon + CLI (imports negpy)
├── Packaging/               # signing + notarization scripts
└── docs/                    # protocol, performance, batch export, release, manual checklist
```

## Documentation

| Doc | Purpose |
|-----|---------|
| [PLAN.md](../PLAN.md) | Roadmap and milestones |
| [AGENTS.md](../AGENTS.md) | Agent and contributor conventions |
| [ENGINE_SELECTION.md](ENGINE_SELECTION.md) | Build-time Swift vs Python engine |
| [ENGINE_PROTOCOL.md](ENGINE_PROTOCOL.md) | NDJSON IPC between app and engine |
| [BATCH_EXPORT.md](BATCH_EXPORT.md) | Batch export design |
| [PERFORMANCE.md](PERFORMANCE.md) | Benchmarks and native-engine perf gates |
| [MANUAL_TEST_CHECKLIST.md](MANUAL_TEST_CHECKLIST.md) | Per-milestone smoke tests |
| [NegPy PIPELINE.md](../Vendor/NegPy/docs/PIPELINE.md) | Pipeline and color science (upstream) |
