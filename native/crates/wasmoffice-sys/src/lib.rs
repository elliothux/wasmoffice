//! Raw C ABI bindings matching `modules/ffi-native/include/wasmoffice.h`.

#![allow(non_camel_case_types)]

pub const WO_ABI_VERSION: i32 = 1;
pub const WO_INPUT_BYTE_BUDGET: usize = 268_435_456;

#[repr(C)]
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum wo_format_t {
    WO_FORMAT_DOCX = 1,
    WO_FORMAT_XLSX = 2,
    WO_FORMAT_PPTX = 3,
    WO_FORMAT_PDF = 4,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum wo_status_t {
    WO_OK = 0,
    WO_ERR_INVALID_ARG = 1,
    WO_ERR_INVALID_UTF8 = 2,
    WO_ERR_BUDGET_EXCEEDED = 3,
    WO_ERR_CLOSED_CONTEXT = 4,
    WO_ERR_NOT_FOUND = 5,
    WO_ERR_INTERNAL = 6,
    WO_ERR_NOT_INITIALIZED = 7,
}

#[repr(C)]
pub struct wo_ctx_t {
    _private: [u8; 0],
}

unsafe extern "C" {
    pub fn wo_abi_version() -> i32;

    pub fn wo_ctx_new(format_code: i32) -> *mut wo_ctx_t;

    pub fn wo_ctx_call_json(
        ctx: *mut wo_ctx_t,
        req_ptr: *const u8,
        req_len: usize,
        input_ptr: *const u8,
        input_len: usize,
        out_json_ptr: *mut *mut u8,
        out_json_len: *mut usize,
        out_bin_ptr: *mut *mut u8,
        out_bin_len: *mut usize,
    ) -> wo_status_t;

    pub fn wo_cancel_new() -> i32;

    pub fn wo_cancel_trigger(cancel_id: i32, reason_ptr: *const u8, reason_len: usize) -> i32;

    pub fn wo_cancel_free(cancel_id: i32) -> i32;

    pub fn wo_ctx_close(ctx: *mut wo_ctx_t) -> wo_status_t;

    pub fn wo_ctx_destroy(ctx: *mut wo_ctx_t);

    pub fn wo_ctx_is_closed(ctx: *const wo_ctx_t) -> i32;

    pub fn wo_bytes_free(ptr: *mut u8, len: usize);
}
