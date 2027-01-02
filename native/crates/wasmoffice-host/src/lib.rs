//! Safe Rust host API over the single-runtime WasmOffice native C ABI.

mod error;
mod session;

pub use error::NativeError;
pub use session::{
    ConfirmSaveOptions, NativeCancelToken, NativeFormat, NativeSession, OpenOptions, SaveOptions,
    SaveOutput,
};
pub use wasmoffice_sys::WO_ABI_VERSION;
