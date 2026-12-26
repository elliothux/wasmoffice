# WasmOffice (Rust SDK)

Unified Rust SDK for inspecting, editing, converting, and rasterizing DOCX, XLSX, PPTX, and PDF documents using the WasmOffice native C ABI (`libwasmoffice_native`).

## Usage

```toml
[dependencies]
wasmoffice = "0.0.5"
```

Disable the default `raster` feature if you only need document parsing and editing:

```toml
[dependencies]
wasmoffice = { version = "0.0.5", default-features = false }
```
