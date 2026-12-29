# WasmOffice (Rust SDK)

Unified Rust SDK for inspecting, editing, converting, and rasterizing DOCX, XLSX, PPTX, and PDF documents using the WasmOffice native C ABI (`libwasmoffice_native`).

## Usage

```toml
[dependencies]
wasmoffice = "0.0.6"
```

Disable the default `raster` feature if you only need document parsing and editing:

```toml
[dependencies]
wasmoffice = { version = "0.0.6", default-features = false }
```

On `x86_64-pc-windows-msvc`, enable `-C target-feature=+crt-static` (via `.cargo/config.toml`) to match `wasmoffice_native.lib`'s static MSVC CRT (`/MT`).
