//! Unified Rust SDK entry point for WasmOffice.
//!
//! Re-exports [`wasmoffice_host`] at the crate root and exposes it under [`host`].
//! When the default `raster` feature is enabled, [`wasmoffice_raster`] is re-exported
//! as [`raster`].

pub use wasmoffice_host as host;
pub use wasmoffice_host::*;

#[cfg(feature = "raster")]
pub use wasmoffice_raster as raster;

#[cfg(test)]
mod tests {
    #[test]
    fn reexports_core_types() {
        let _ = crate::Format::Docx;
        let _ = crate::host::CancelToken::new();
    }
}
