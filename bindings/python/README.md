# wasmoffice Python SDK

Thin, strictly typed Python (`>=3.11`) `ctypes` bindings for the `wasmoffice` native C ABI (`ABI 19`, SDK version `0.0.4`).

## Native library resolution

The loader resolves `libwasmoffice_native.{so,dylib,dll}` in strict order:

1. Explicit `library_path` argument passed to `open_document`, `create_document`, `inspect`, or `import_external`.
2. The `WASMOFFICE_NATIVE_LIB` environment variable (must exist if set).
3. A packaged library co-located inside `wasmoffice/` (`libwasmoffice_native.so`, `libwasmoffice_native.dylib`, or `wasmoffice_native.dll`).

Initialization fails immediately with `LibraryError` if the library is missing, fails `wasmoffice_init()`, reports an ABI version other than `19`, or reports an SDK version other than `"0.0.4"`.

## Usage

```python
from wasmoffice import open_document, protocol

with open_document("workbook.xlsx") as session:
    query = session.execute(
        protocol.QueryXlsxCommand(request=protocol.QueryXlsxRequest())
    )
    sheet_id = query["sheets"][0]["id"]
    edited = session.execute(
        protocol.SetXlsxCellCommand(
            request=protocol.SetXlsxCellRequest(
                revision=query["revision"],
                sheet=sheet_id,
                address="B2",
                value="=SUM(A1:A2)",
                literal=False,
            )
        )
    )
    session.save_to("workbook-updated.xlsx", revision=edited["revision"], force=True)
```

See `examples/headless_workflow.py` for read-only text extraction, XLSX formula editing, and external format conversion (`Format::Importer`) without a browser.

## Safety and ownership

- No raw C pointers are exposed to callers; `wasmoffice_owned_bytes_t` buffers are always freed via `wasmoffice_bytes_free` and contexts via `wasmoffice_context_close` / `wasmoffice_context_free`.
- `save_to()` writes to a sibling temp file, fsyncs, validates the output format signature/trailer independently, and atomically replaces the target while preserving the original file on any failure.
- `RangeReader` offsets preserve full 64-bit Python integer precision.
- Supports cooperative cancellation via `CancelToken`.

## Build and checks

```bash
# Type check
mypy --strict src/wasmoffice

# Tests (requires built libwasmoffice_native.so)
WASMOFFICE_NATIVE_LIB=/path/to/libwasmoffice_native.so pytest

# Offline wheel build (when poetry-core + build are installed)
python -m build --no-isolation --wheel
```
