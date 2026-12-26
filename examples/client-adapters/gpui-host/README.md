# P45.3 GPUI Native Host Candidate

Status: **research prototype** (isolated via empty `[workspace]` in `Cargo.toml`; not part of `native/Cargo.toml` or the default SDK dependency tree).

## Research Decision: `defer`

Do not adopt GPUI as a product client target yet.

- The host boundary itself is clean: a background Rust worker owns `wasmoffice_host::Session`, range reading, and `wasmoffice_raster::SceneCache`, while the foreground viewport uses P31 geometry with zero duplicated layout, recalculation, or editing semantics.
- This Linux sandbox has **no GPU, no Wayland/X11/Metal display server, and no physical 120 Hz device evidence**. `gpui` itself is not linked in this headless research crate, and `crates.io` is blocked (`HTTP 403`) with no local Cargo registry cache, so full `cargo test` linking `wasmoffice-host` and `wasmoffice-raster` has not been executed here.
- Revisit GPUI (upgrade from `defer` to `adjust` / `continue`) once a supported GPU desktop environment and a populated/vendored Cargo registry + built `libwasmoffice_native.a` are available to run `main.rs` and measure real compositor frame times, GPU upload overhead, dropped frames, and native IME candidate windows.

## Architecture

| Module            | Responsibility                                                                                                                                                                                    | External Deps                          |
| ----------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------- |
| `src/tile.rs`     | Immutable `Arc<TileBuffer>` straight-alpha RGBA8888 tiles, atomic `TileTracker` (`live_buffers`, `live_bytes`, `peak_bytes`, `dropped_buffers`), edge-safe tile slicing, and `RenderRequestGate`. | Pure `std`                             |
| `src/geometry.rs` | P31 `PageGeometryCache`, screen/page transforms, rotated inverse-matrix object hit testing, vertical/BiDi/affinity caret snapping, and merged table lookup.                                       | Pure `std`                             |
| `src/viewport.rs` | Foreground `ViewportState`, `DragPreviewState` (zero worker commands on move, single commit on release), zoom/DPR caret scaling, and IME composition + candidate box placement.                   | Pure `std`                             |
| `src/worker.rs`   | Background worker thread owning `wasmoffice_host::Session`, `BytesRangeReader`/`FileRangeReader`, and `wasmoffice_raster::SceneCache`; stale-request cancellation; PDF parity helper.             | `wasmoffice-host`, `wasmoffice-raster` |
| `src/main.rs`     | Headless benchmark/probe CLI emitting JSON metrics (`tileRenderMs`, `hitAccuracy`, `zoomedCaretDeltaPx`, `activeTileBuffersAfterRelease`, `staleCancelledCount`, `editUndoSaveReopenParity`).     | `wasmoffice-host`, `wasmoffice-raster` |

## GPUI View Mapping (Next Step on a GPU Desktop)

- **Canvas paint**: Read the current `TileBatch` and upload each immutable `Arc<TileBuffer>` RGBA slice as a texture keyed by `TileKey`; drop superseded batches so `TileTracker::live_buffers()` returns to `0`.
- **Pointer & drag**: Route `pointer_down` / `pointer_move` / `pointer_up` into `ViewportState`; draw `drag_preview` as a lightweight overlay transform and send the single `ViewportCommand::CommitObjectDrag` returned by `pointer_up()` to `WorkerHandle::call_json`.
- **IME (`EntityInputHandler`)**: Map marked text updates to `ViewportState::ime_update`, return `candidate_rect_screen` for OS candidate window placement, clear via `ime_cancel`, and dispatch one `ViewportCommand::CommitText` on `ime_commit`.

## Verification Scope

Standalone pure-`std` checks runnable offline on Linux (`7/7` passed with `rustc 1.100.0`, `-D warnings`):

```bash
mkdir -p .temp/p45-gpui
printf '#[path = "../../examples/client-adapters/gpui-host/src/geometry.rs"] pub mod geometry;\n#[path = "../../examples/client-adapters/gpui-host/src/tile.rs"] pub mod tile;\n#[path = "../../examples/client-adapters/gpui-host/src/viewport.rs"] pub mod viewport;\n' > .temp/p45-gpui/root.rs
rustc --edition 2021 -D warnings --test .temp/p45-gpui/root.rs -o .temp/p45-gpui/test && .temp/p45-gpui/test
rm -rf .temp/p45-gpui
```

Full Cargo integration tests and headless JSON probe (requires Cargo registry access or vendored crates + built `modules/ffi-native/_build/native/release/libwasmoffice_native.a`):

```bash
cargo test --manifest-path examples/client-adapters/gpui-host/Cargo.toml
cargo run --release --manifest-path examples/client-adapters/gpui-host/Cargo.toml -- --scale 1.0 --tile-size 256
```

Do **not** treat headless software `tiny-skia` timings as GPU or 120 Hz performance evidence.
