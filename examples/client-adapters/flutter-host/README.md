# P45.4 Flutter / Dart Isolate Host Candidate

Status: **research prototype** (isolated outside the default `@wasmoffice/*` SDK dependency tree; no edits to root `package.json`, `moon.work`, or `native/Cargo.toml`).

## Research Decision: `defer`

Do not commit to a Flutter mobile product client yet.

- The isolate architecture cleanly isolates the native session from Flutter's UI thread: the background `Isolate` owns the session, emits immutable `PageGeometrySnapshot` hit data, and sends RGBA tiles over `TransferableTypedData` wrapped in explicitly disposable `TileFrame` handles.
- On this Linux environment, verification covers **headless Dart SDK logic and isolate transfers only**. There is **no physical iOS/Android device, no GPU compositor, no mobile soft keyboard, and no 120 Hz frame-pacing evidence**.
- `pubspec.yaml` depends directly on `../../../bindings/dart` (`wasmoffice`), wrapped by `lib/src/native_backend.dart` (`WasmofficeNativeBackend`). However, `libwasmoffice_native.so` is not built yet in this slice, and the `bindings/dart` C ABI does not yet expose `wasmoffice-raster` tile rendering (`renderPageTiles` throws `UnsupportedError`). Full native FFI `edit -> undo -> save -> reopen` parity is therefore explicitly skipped in `test/flutter_host_test.dart` until Wave 4 integration.

## Architecture

| File                               | Responsibility                                                                                                                                     |
| ---------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------- |
| `lib/src/tile_frame.dart`          | `TransferableTilePayload`, immutable `TileFrame` with idempotent `dispose()` and use-after-dispose guard, `TileFrameTracker`, `TileFrameRegistry`. |
| `lib/src/geometry.dart`            | Lightweight P31 `PageGeometrySnapshot`, rotated inverse-matrix object hit testing, and nearest caret stop lookup.                                  |
| `lib/src/native_backend.dart`      | `WasmofficeNativeBackend` adapting `package:wasmoffice/wasmoffice.dart` (`bindings/dart`) strictly inside the background `Isolate`.                |
| `lib/src/session_isolate.dart`     | `SessionIsolateHost` spawning a dedicated worker `Isolate`, monotonic request/generation stale cancellation, `IsolateSessionBackend` seam.         |
| `lib/src/touch_controller.dart`    | Pinch-zoom clamping with focal-point pinning, zoomed caret rects, long-press selection, single-commit handle drag, UTF-16-safe IME deltas, panels. |
| `lib/src/lifecycle.dart`           | `HostLifecycleManager` cancelling stale work on `inactive`/`paused`/`detached`, freeing live tiles on `paused`, protecting unsaved edits.          |
| `lib/src/viewport_view_model.dart` | Pure-Dart `ViewportRenderModel` mapping controllers into declarative state for a Flutter `CustomPainter` / `Stack` shell.                          |
| `test/flutter_host_test.dart`      | Headless `dart test` suite covering isolate cancellation, tile disposal, touch/zoom/IME/panel state, lifecycle protection, and Wave 4 parity hook. |

## Flutter Widget Integration Mapping

- **Canvas layer**: Paint each `TileFrame` in `ViewportRenderModel.tiles` using `ui.decodeImageFromPixels` (disposing GPU `ui.Image` handles alongside `TileFrame.dispose()`).
- **Gesture layer**: Wire `ScaleGestureRecognizer` -> `pinchZoom`, `LongPressGestureRecognizer` -> `beginLongPress`/`triggerLongPress`, and overlay handle drags -> `beginHandleDrag`/`updateHandleDrag`/`endHandleDrag`.
- **Keyboard & IME**: Wire `TextInputClient.updateEditingValue` -> `updateImeComposing`/`commitImeComposing`/`applySoftKeyboardText` and `MediaQuery.viewInsetsOf(context).bottom` -> `setKeyboardInset`.
- **App lifecycle**: Forward `WidgetsBindingObserver.didChangeAppLifecycleState` -> `HostLifecycleManager.transitionTo`.
- **Native backend (`bindings/dart`)**: `WasmofficeNativeBackend` consumes `WasmofficeEngine` / `WasmofficeSession` from `../../../bindings/dart`. Before product use, expose a C/Rust raster bridge over `wasmoffice-raster` (or decode ODC2 scenes in Flutter/native) and validate `.so`/`.dylib`/`.xcframework` lifecycle on physical devices.

## Verification

```bash
cd examples/client-adapters/flutter-host
dart pub get
dart analyze --fatal-infos --fatal-warnings
dart test -r expanded
```

Do **not** claim iOS/Android compatibility, native library lifecycle completeness, or 120 Hz performance from headless Linux Dart runs.
