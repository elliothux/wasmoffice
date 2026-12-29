//! Raw C ABI bindings matching `modules/ffi-native/include/wasmoffice.h`.
//!
//! This crate intentionally contains no runtime logic.

#![allow(non_camel_case_types)]

use libc::c_char;

pub const WASMOFFICE_ABI_VERSION: i32 = 20;
pub const WASMOFFICE_INPUT_BYTE_BUDGET: usize = 268_435_456;

#[repr(C)]
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum wasmoffice_format_t {
    WASMOFFICE_FORMAT_INSPECT = 0,
    WASMOFFICE_FORMAT_DOCX = 1,
    WASMOFFICE_FORMAT_XLSX = 2,
    WASMOFFICE_FORMAT_PPTX = 3,
    WASMOFFICE_FORMAT_PDF = 4,
    WASMOFFICE_FORMAT_IMPORTER = 5,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum wasmoffice_status_t {
    WASMOFFICE_OK = 0,
    WASMOFFICE_ERR_INVALID_ARG = 1,
    WASMOFFICE_ERR_INVALID_UTF8 = 2,
    WASMOFFICE_ERR_BUDGET_EXCEEDED = 3,
    WASMOFFICE_ERR_CLOSED_CONTEXT = 4,
    WASMOFFICE_ERR_NOT_FOUND = 5,
    WASMOFFICE_ERR_INTERNAL = 6,
    WASMOFFICE_ERR_NOT_INITIALIZED = 7,
}

#[repr(C)]
#[derive(Copy, Clone, Debug)]
pub struct wasmoffice_slice_t {
    pub ptr: *const u8,
    pub len: usize,
}

impl wasmoffice_slice_t {
    pub const fn empty() -> Self {
        Self {
            ptr: core::ptr::null(),
            len: 0,
        }
    }

    pub const fn from_bytes(bytes: &[u8]) -> Self {
        Self {
            ptr: bytes.as_ptr(),
            len: bytes.len(),
        }
    }
}

#[repr(C)]
#[derive(Copy, Clone, Debug)]
pub struct wasmoffice_owned_bytes_t {
    pub data: *mut u8,
    pub len: usize,
}

impl wasmoffice_owned_bytes_t {
    pub const fn empty() -> Self {
        Self {
            data: core::ptr::null_mut(),
            len: 0,
        }
    }
}

#[repr(C)]
pub struct wasmoffice_context_t {
    _private: [u8; 0],
}

extern "C" {
    pub fn wasmoffice_abi_version() -> i32;

    pub fn wasmoffice_sdk_version() -> *const c_char;

    pub fn wasmoffice_init() -> wasmoffice_status_t;

    pub fn wasmoffice_context_new(
        format: wasmoffice_format_t,
        out_ctx: *mut *mut wasmoffice_context_t,
    ) -> wasmoffice_status_t;

    pub fn wasmoffice_context_close(ctx: *mut wasmoffice_context_t) -> wasmoffice_status_t;

    pub fn wasmoffice_context_free(ctx: *mut wasmoffice_context_t);

    pub fn wasmoffice_context_is_closed(ctx: *const wasmoffice_context_t) -> i32;

    pub fn wasmoffice_add_font(
        ctx: *mut wasmoffice_context_t,
        font_ptr: *const u8,
        font_len: usize,
        id_ptr: *const u8,
        id_len: usize,
        out_json: *mut wasmoffice_owned_bytes_t,
    ) -> wasmoffice_status_t;

    pub fn wasmoffice_call(
        ctx: *mut wasmoffice_context_t,
        req_ptr: *const u8,
        req_len: usize,
        attachments: *const wasmoffice_slice_t,
        attachment_count: usize,
        out_json: *mut wasmoffice_owned_bytes_t,
    ) -> wasmoffice_status_t;

    pub fn wasmoffice_take_output(
        ctx: *mut wasmoffice_context_t,
        slot: i32,
        out_bytes: *mut wasmoffice_owned_bytes_t,
        out_found: *mut i32,
    ) -> wasmoffice_status_t;

    pub fn wasmoffice_last_error(
        ctx: *const wasmoffice_context_t,
        out_ptr: *mut *const u8,
        out_len: *mut usize,
    ) -> wasmoffice_status_t;

    pub fn wasmoffice_bytes_free(bytes: *mut wasmoffice_owned_bytes_t);
}
