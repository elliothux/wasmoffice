//! Thread-safe engine and document session wrappers over `wasmoffice-sys`.

use std::collections::HashMap;
use std::ffi::CStr;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

use serde_json::{json, Value};
use wasmoffice_sys::{
    wasmoffice_abi_version, wasmoffice_add_font, wasmoffice_bytes_free, wasmoffice_call,
    wasmoffice_context_close, wasmoffice_context_free, wasmoffice_context_is_closed,
    wasmoffice_context_new, wasmoffice_context_t, wasmoffice_format_t, wasmoffice_init,
    wasmoffice_last_error, wasmoffice_owned_bytes_t, wasmoffice_sdk_version, wasmoffice_slice_t,
    wasmoffice_status_t, wasmoffice_take_output, WASMOFFICE_INPUT_BYTE_BUDGET,
};

use crate::error::{CancelToken, HostError};
use crate::fonts::{
    parse_pending_envelope, FontPackSource, FontPendingEnvelope, DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE,
};
use crate::range::{parse_range_required, RangeReader};

static NEXT_SESSION_ID: AtomicU64 = AtomicU64::new(1);
pub(crate) const MAX_RANGE_STEPS: usize = 4096;
const DEFAULT_PDF_LIMIT_CAP: i32 = i32::MAX;

/// Supported native engine formats.
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum Format {
    Inspect,
    Docx,
    Xlsx,
    Pptx,
    Pdf,
    Importer,
}

impl Format {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Inspect => "inspect",
            Self::Docx => "docx",
            Self::Xlsx => "xlsx",
            Self::Pptx => "pptx",
            Self::Pdf => "pdf",
            Self::Importer => "importer",
        }
    }

    pub fn from_str_name(name: &str) -> Option<Self> {
        match name.trim().to_ascii_lowercase().as_str() {
            "inspect" => Some(Self::Inspect),
            "docx" => Some(Self::Docx),
            "xlsx" => Some(Self::Xlsx),
            "pptx" => Some(Self::Pptx),
            "pdf" => Some(Self::Pdf),
            "importer" => Some(Self::Importer),
            _ => None,
        }
    }

    pub fn from_extension(ext: &str) -> Option<Self> {
        match ext.trim().trim_start_matches('.').to_ascii_lowercase().as_str() {
            "docx" | "docm" | "dotx" | "dotm" => Some(Self::Docx),
            "xlsx" | "xlsm" | "xltx" | "xltm" => Some(Self::Xlsx),
            "pptx" | "pptm" | "potx" | "potm" => Some(Self::Pptx),
            "pdf" => Some(Self::Pdf),
            _ => None,
        }
    }

    pub(crate) fn to_sys_format(self) -> wasmoffice_format_t {
        match self {
            Self::Inspect => wasmoffice_format_t::WASMOFFICE_FORMAT_INSPECT,
            Self::Docx => wasmoffice_format_t::WASMOFFICE_FORMAT_DOCX,
            Self::Xlsx => wasmoffice_format_t::WASMOFFICE_FORMAT_XLSX,
            Self::Pptx => wasmoffice_format_t::WASMOFFICE_FORMAT_PPTX,
            Self::Pdf => wasmoffice_format_t::WASMOFFICE_FORMAT_PDF,
            Self::Importer => wasmoffice_format_t::WASMOFFICE_FORMAT_IMPORTER,
        }
    }
}

/// Shared handle to the initialized native `wasmoffice` runtime.
#[derive(Clone, Debug)]
pub struct Engine {
    abi_version: i32,
    sdk_version: &'static str,
}

impl Engine {
    /// Initialize the native MoonBit runtime once and return a cloneable engine handle.
    pub fn init() -> Result<Self, HostError> {
        static INIT: OnceLock<Result<Engine, HostError>> = OnceLock::new();
        INIT.get_or_init(|| {
            let status = unsafe { wasmoffice_init() };
            if status != wasmoffice_status_t::WASMOFFICE_OK {
                return Err(HostError::from_status(
                    status,
                    "Failed to initialize wasmoffice native runtime",
                ));
            }
            let abi_version = unsafe { wasmoffice_abi_version() };
            let raw_ver = unsafe { wasmoffice_sdk_version() };
            let sdk_version = if raw_ver.is_null() {
                "unknown"
            } else {
                unsafe { CStr::from_ptr(raw_ver) }
                    .to_str()
                    .unwrap_or("unknown")
            };
            Ok(Self {
                abi_version,
                sdk_version,
            })
        })
        .clone()
    }

    pub fn abi_version(&self) -> i32 {
        self.abi_version
    }

    pub fn sdk_version(&self) -> &'static str {
        self.sdk_version
    }

    /// Create a new isolated session context for `format`.
    pub fn open_session(&self, format: Format) -> Result<Session, HostError> {
        let mut ctx: *mut wasmoffice_context_t = core::ptr::null_mut();
        let status = unsafe { wasmoffice_context_new(format.to_sys_format(), &mut ctx) };
        if status != wasmoffice_status_t::WASMOFFICE_OK {
            return Err(HostError::from_status(
                status,
                format!("Failed to create {} context", format.as_str()),
            ));
        }
        if ctx.is_null() {
            return Err(HostError::internal(
                "null-context",
                format!("Native runtime returned null {} context", format.as_str()),
            ));
        }
        let session_id = NEXT_SESSION_ID.fetch_add(1, Ordering::Relaxed);
        Ok(Session {
            id: session_id,
            format,
            inner: Arc::new(Mutex::new(SessionInner {
                ctx,
                resource_generation: 0,
                font_packs: HashMap::new(),
                max_fetch_rounds_per_stage: DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE,
                xlsx_font_context_ready: false,
                cached_outlines: HashMap::new(),
                domains: HashMap::new(),
            })),
        })
    }
}

/// Options for opening a document into a `Session`.
#[derive(Clone, Debug, Default)]
pub struct OpenSessionOptions {
    pub password: Option<String>,
    pub filename: Option<String>,
    pub cancel: Option<CancelToken>,
}

pub(crate) enum CallOutcome {
    Value(Value),
    Pending(FontPendingEnvelope),
}

struct OwnedBytesGuard(wasmoffice_owned_bytes_t);

impl OwnedBytesGuard {
    fn new() -> Self {
        Self(wasmoffice_owned_bytes_t::empty())
    }

    fn as_mut_ptr(&mut self) -> *mut wasmoffice_owned_bytes_t {
        &mut self.0
    }

    fn copy_to_vec(&self) -> Vec<u8> {
        if self.0.len == 0 || self.0.data.is_null() {
            Vec::new()
        } else {
            unsafe { core::slice::from_raw_parts(self.0.data, self.0.len) }.to_vec()
        }
    }
}

impl Drop for OwnedBytesGuard {
    fn drop(&mut self) {
        unsafe {
            wasmoffice_bytes_free(&mut self.0);
        }
    }
}

pub(crate) struct SessionInner {
    ctx: *mut wasmoffice_context_t,
    resource_generation: u64,
    font_packs: HashMap<String, Arc<FontPackSource>>,
    max_fetch_rounds_per_stage: usize,
    xlsx_font_context_ready: bool,
    cached_outlines: HashMap<String, String>,
    domains: HashMap<String, (i64, Value)>,
}

// SAFETY: Access to `ctx` is strictly serialized by `Session::inner` (`Mutex`).
// The underlying C ABI explicitly permits independent contexts on different threads.
unsafe impl Send for SessionInner {}
unsafe impl Sync for SessionInner {}

impl SessionInner {
    fn last_error_message(&self, fallback: &str) -> String {
        if self.ctx.is_null() {
            return fallback.to_string();
        }
        let mut ptr: *const u8 = core::ptr::null();
        let mut len: usize = 0;
        let st = unsafe { wasmoffice_last_error(self.ctx, &mut ptr, &mut len) };
        if st == wasmoffice_status_t::WASMOFFICE_OK && !ptr.is_null() && len > 0 {
            let slice = unsafe { core::slice::from_raw_parts(ptr, len) };
            if let Ok(text) = core::str::from_utf8(slice) {
                if !text.is_empty() {
                    return text.to_string();
                }
            }
        }
        fallback.to_string()
    }

    fn ensure_open(&self) -> Result<*mut wasmoffice_context_t, HostError> {
        if self.ctx.is_null() {
            return Err(HostError::closed("Session is closed"));
        }
        let closed = unsafe { wasmoffice_context_is_closed(self.ctx) };
        if closed != 0 {
            return Err(HostError::closed("Session is closed"));
        }
        Ok(self.ctx)
    }

    fn parse_outcome(&self, json_bytes: &[u8]) -> Result<CallOutcome, HostError> {
        let text = core::str::from_utf8(json_bytes).map_err(|e| {
            HostError::invalid_utf8(format!("Bridge response is not valid UTF-8: {e}"))
        })?;
        let parsed: Value = serde_json::from_str(text).map_err(|e| {
            HostError::internal("invalid-bridge-json", format!("Failed to parse bridge JSON: {e}"))
        })?;
        if parsed.get("ok").and_then(Value::as_bool) == Some(true) {
            return Ok(CallOutcome::Value(
                parsed.get("value").cloned().unwrap_or(Value::Null),
            ));
        }
        if let Some(pending) = parse_pending_envelope(&parsed)? {
            return Ok(CallOutcome::Pending(pending));
        }
        if let Some(err) = parsed.get("error") {
            return Err(HostError::from_bridge_error(err));
        }
        Err(HostError::internal(
            "invalid-bridge-envelope",
            "Bridge response missing ok/error/pending envelope",
        ))
    }

    fn hydrate_domains(&mut self, value: &mut Value) {
        match value {
            Value::Object(map) => {
                if let (Some(Value::String(name)), Some(epoch)) = (
                    map.get("_domain"),
                    map.get("epoch").and_then(Value::as_i64),
                ) {
                    let name = name.clone();
                    if let Some(full) = map.get("value").cloned() {
                        self.domains.insert(name, (epoch, full.clone()));
                        *value = full;
                        self.hydrate_domains(value);
                        return;
                    }
                    if let (Some(base), Some(len), Some(Value::Array(changes))) = (
                        map.get("base").and_then(Value::as_i64),
                        map.get("length").and_then(Value::as_u64),
                        map.get("changes"),
                    ) {
                        if let Some((cached_epoch, Value::Array(base_items))) =
                            self.domains.get(&name)
                        {
                            if *cached_epoch == base {
                                let target_len = len as usize;
                                let mut next = base_items.clone();
                                if next.len() > target_len {
                                    next.truncate(target_len);
                                } else if next.len() < target_len {
                                    next.resize(target_len, Value::Null);
                                }
                                for change in changes {
                                    if let Some(pair) = change.as_array() {
                                        if pair.len() == 2 {
                                            if let Some(idx) = pair[0].as_u64() {
                                                let i = idx as usize;
                                                if i < next.len() {
                                                    next[i] = pair[1].clone();
                                                }
                                            }
                                        }
                                    }
                                }
                                let hydrated = Value::Array(next);
                                self.domains.insert(name, (epoch, hydrated.clone()));
                                *value = hydrated;
                                self.hydrate_domains(value);
                                return;
                            }
                        }
                    }
                    if let Some((cached_epoch, cached_val)) = self.domains.get(&name) {
                        if *cached_epoch == epoch {
                            *value = cached_val.clone();
                            return;
                        }
                    }
                    return;
                }
                for child in map.values_mut() {
                    self.hydrate_domains(child);
                }
            }
            Value::Array(items) => {
                for item in items.iter_mut() {
                    self.hydrate_domains(item);
                }
            }
            _ => {}
        }
    }

    pub(crate) fn insert_font_pack(&mut self, key: String, pack: Arc<FontPackSource>) {
        self.font_packs.insert(key, pack);
    }

    pub(crate) fn font_packs_snapshot(&self) -> HashMap<String, Arc<FontPackSource>> {
        self.font_packs.clone()
    }

    pub(crate) fn max_fetch_rounds(&self) -> usize {
        self.max_fetch_rounds_per_stage
    }

    pub(crate) fn set_max_fetch_rounds(&mut self, rounds: usize) {
        self.max_fetch_rounds_per_stage = rounds;
    }

    pub(crate) fn bump_font_generation(&mut self) {
        self.resource_generation = self.resource_generation.wrapping_add(1);
        self.xlsx_font_context_ready = false;
        self.cached_outlines.clear();
    }

    pub(crate) fn call_raw_outcome(
        &mut self,
        req: &Value,
        attachments: &[&[u8]],
    ) -> Result<CallOutcome, HostError> {
        let ctx = self.ensure_open()?;
        let req_bytes = serde_json::to_vec(req).map_err(|e| {
            HostError::internal("request-serialize", format!("Failed to serialize request: {e}"))
        })?;
        let mut total: usize = 0;
        let mut c_slices: Vec<wasmoffice_slice_t> = Vec::with_capacity(attachments.len());
        for buf in attachments {
            if buf.len() > WASMOFFICE_INPUT_BYTE_BUDGET - total {
                return Err(HostError::budget(
                    "limit-exceeded",
                    "Cumulative attachment bytes exceed 256 MiB budget",
                ));
            }
            total += buf.len();
            if buf.is_empty() {
                c_slices.push(wasmoffice_slice_t::empty());
            } else {
                c_slices.push(wasmoffice_slice_t::from_bytes(buf));
            }
        }
        let att_ptr = if c_slices.is_empty() {
            core::ptr::null()
        } else {
            c_slices.as_ptr()
        };
        let mut out_json = OwnedBytesGuard::new();
        let status = unsafe {
            wasmoffice_call(
                ctx,
                req_bytes.as_ptr(),
                req_bytes.len(),
                att_ptr,
                c_slices.len(),
                out_json.as_mut_ptr(),
            )
        };
        if status != wasmoffice_status_t::WASMOFFICE_OK {
            let msg = self.last_error_message("wasmoffice_call failed");
            return Err(HostError::from_status(status, msg));
        }
        let bytes = out_json.copy_to_vec();
        match self.parse_outcome(&bytes)? {
            CallOutcome::Value(mut val) => {
                self.hydrate_domains(&mut val);
                Ok(CallOutcome::Value(val))
            }
            CallOutcome::Pending(pending) => Ok(CallOutcome::Pending(pending)),
        }
    }

    pub(crate) fn call_control_json(
        &mut self,
        req: &Value,
        attachments: &[&[u8]],
    ) -> Result<Value, HostError> {
        match self.call_raw_outcome(req, attachments)? {
            CallOutcome::Value(val) => Ok(val),
            CallOutcome::Pending(pending) => {
                let _ = self.call_raw_outcome(
                    &json!({
                        "operation": "cancelFontOperation",
                        "operationId": pending.operation_id,
                    }),
                    &[],
                );
                Err(HostError::internal(
                    "unexpected-pending",
                    "Bridge returned unexpected font pending envelope for control operation",
                ))
            }
        }
    }

    pub(crate) fn call_json(
        &mut self,
        req: &Value,
        attachments: &[&[u8]],
    ) -> Result<Value, HostError> {
        self.call_control_json(req, attachments)
    }

    fn supply_range_op(format: Format) -> Result<&'static str, HostError> {
        match format {
            Format::Inspect => Ok("supplyInspectRange"),
            Format::Docx => Ok("supplyDocxRange"),
            Format::Xlsx => Ok("supplyXlsxRange"),
            Format::Pptx => Ok("supplyPptxRange"),
            Format::Pdf => Ok("supplyPdfRange"),
            Format::Importer => Err(HostError::invalid_arg(
                "Importer sessions do not support ranged source reads",
            )),
        }
    }

    fn call_with_ranges<'r>(
        &mut self,
        format: Format,
        req: &Value,
        attachments: &[&[u8]],
        reader: &mut (dyn RangeReader + 'r),
        cancel: Option<&CancelToken>,
    ) -> Result<Value, HostError> {
        let supply_op = Self::supply_range_op(format)?;
        let mut prev_progress = String::new();
        for _ in 0..MAX_RANGE_STEPS {
            if let Some(tok) = cancel {
                tok.check()?;
            }
            match self.call_json(req, attachments) {
                Ok(val) => return Ok(val),
                Err(err) if err.code == "source-range-required" => {
                    let err_json = json!({
                        "code": err.code,
                        "part": err.part,
                        "offset": err.offset,
                        "message": err.message,
                    });
                    let (offset, len) = parse_range_required(&err_json)?;
                    let slice = reader.read_at(offset, len)?;
                    if let Some(tok) = cancel {
                        tok.check()?;
                    }
                    let supply_req = if format == Format::Inspect {
                        json!({
                            "operation": supply_op,
                            "offset": offset,
                            "bytes": 0,
                        })
                    } else {
                        json!({
                            "operation": supply_op,
                            "bytes": 0,
                        })
                    };
                    self.call_json(&supply_req, &[&slice])?;
                }
                Err(err) if err.code == "row-index-required" => {
                    let key = format!("{}:{}", err.part, err.offset);
                    if key == prev_progress {
                        return Err(err);
                    }
                    prev_progress = key;
                }
                Err(err) => return Err(err),
            }
        }
        Err(HostError::budget(
            "limit-exceeded",
            "Exceeded maximum source range retry steps",
        ))
    }

    pub(crate) fn call_maybe_ranged<'r>(
        &mut self,
        format: Format,
        req: &Value,
        attachments: &[&[u8]],
        source_reader: Option<&mut (dyn RangeReader + 'r)>,
        cancel: Option<&CancelToken>,
    ) -> Result<Value, HostError> {
        if let Some(reader) = source_reader {
            self.call_with_ranges(format, req, attachments, reader, cancel)
        } else {
            if let Some(tok) = cancel {
                tok.check()?;
            }
            self.call_json(req, attachments)
        }
    }

    fn take_output(&self, slot: i32) -> Result<Option<Vec<u8>>, HostError> {
        if slot < 0 {
            return Err(HostError::invalid_arg(format!("Negative output slot: {slot}")));
        }
        let ctx = self.ensure_open()?;
        let mut out_bytes = OwnedBytesGuard::new();
        let mut found: i32 = 0;
        let status = unsafe { wasmoffice_take_output(ctx, slot, out_bytes.as_mut_ptr(), &mut found) };
        if status != wasmoffice_status_t::WASMOFFICE_OK {
            let msg = self.last_error_message("wasmoffice_take_output failed");
            return Err(HostError::from_status(status, msg));
        }
        if found == 0 {
            Ok(None)
        } else {
            Ok(Some(out_bytes.copy_to_vec()))
        }
    }

    pub(crate) fn take_required_output(&self, slot: i32, context: &str) -> Result<Vec<u8>, HostError> {
        self.take_output(slot)?.ok_or_else(|| {
            HostError::internal(
                "missing-output-bytes",
                format!("{context} output slot {slot} was empty or already consumed"),
            )
        })
    }

    pub(crate) fn bump_generation_after_open(&mut self) {
        self.resource_generation = self.resource_generation.wrapping_add(1);
        self.xlsx_font_context_ready = false;
        self.cached_outlines.clear();
    }

    pub(crate) fn extract_output_slot(
        reply: &Value,
        slot_field: &str,
        context: &str,
    ) -> Result<i32, HostError> {
        reply
            .get(slot_field)
            .and_then(Value::as_i64)
            .and_then(|n| i32::try_from(n).ok())
            .ok_or_else(|| {
                HostError::internal(
                    "missing-output-slot",
                    format!("{context} response missing output slot field \"{slot_field}\""),
                )
            })
    }

    pub(crate) fn save_bytes(&mut self, format: Format, revision: i64) -> Result<Vec<u8>, HostError> {
        let req = match format {
            Format::Inspect | Format::Importer => {
                return Err(HostError::invalid_arg(format!(
                    "{} session cannot be saved",
                    format.as_str()
                )));
            }
            Format::Docx => json!({ "operation": "saveDocx" }),
            Format::Xlsx => json!({ "operation": "saveXlsx" }),
            Format::Pptx => json!({ "operation": "savePptx", "revision": revision }),
            Format::Pdf => json!({ "operation": "savePdf", "revision": revision }),
        };
        let reply = self.call_json(&req, &[])?;
        let slot = Self::extract_output_slot(&reply, "bytes", "Save")?;
        self.take_required_output(slot, "Save")
    }

    fn add_font(&mut self, bytes: &[u8], identity: &str) -> Result<Value, HostError> {
        let ctx = self.ensure_open()?;
        if identity.is_empty() {
            return Err(HostError::invalid_arg("Font identity must be non-empty"));
        }
        if bytes.len() > WASMOFFICE_INPUT_BYTE_BUDGET {
            return Err(HostError::budget(
                "limit-exceeded",
                "Font bytes exceed 256 MiB budget",
            ));
        }
        let font_ptr = if bytes.is_empty() {
            core::ptr::null()
        } else {
            bytes.as_ptr()
        };
        let mut out_json = OwnedBytesGuard::new();
        let status = unsafe {
            wasmoffice_add_font(
                ctx,
                font_ptr,
                bytes.len(),
                identity.as_ptr(),
                identity.len(),
                out_json.as_mut_ptr(),
            )
        };
        if status != wasmoffice_status_t::WASMOFFICE_OK {
            let msg = self.last_error_message("wasmoffice_add_font failed");
            return Err(HostError::from_status(status, msg));
        }
        let value = match self.parse_outcome(&out_json.copy_to_vec())? {
            CallOutcome::Value(val) => val,
            CallOutcome::Pending(_) => {
                return Err(HostError::internal(
                    "unexpected-pending",
                    "wasmoffice_add_font returned unexpected pending envelope",
                ));
            }
        };
        self.bump_font_generation();
        Ok(value)
    }

    fn close(&mut self) -> Result<(), HostError> {
        if self.ctx.is_null() {
            return Ok(());
        }
        let status = unsafe { wasmoffice_context_close(self.ctx) };
        if status != wasmoffice_status_t::WASMOFFICE_OK {
            let msg = self.last_error_message("wasmoffice_context_close failed");
            return Err(HostError::from_status(status, msg));
        }
        Ok(())
    }
}

impl Drop for SessionInner {
    fn drop(&mut self) {
        if !self.ctx.is_null() {
            let ptr = self.ctx;
            self.ctx = core::ptr::null_mut();
            unsafe {
                wasmoffice_context_free(ptr);
            }
        }
    }
}

/// Isolated, thread-safe document engine session.
#[derive(Clone)]
pub struct Session {
    id: u64,
    format: Format,
    inner: Arc<Mutex<SessionInner>>,
}

impl std::fmt::Debug for Session {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Session")
            .field("id", &self.id)
            .field("format", &self.format)
            .finish()
    }
}

impl Session {
    pub fn session_id(&self) -> u64 {
        self.id
    }

    pub fn format(&self) -> Format {
        self.format
    }

    pub fn resource_generation(&self) -> u64 {
        self.inner
            .lock()
            .map(|g| g.resource_generation)
            .unwrap_or(0)
    }

    pub fn add_font(&self, bytes: &[u8], identity: &str) -> Result<Value, HostError> {
        self.lock_inner()?.add_font(bytes, identity)
    }

    fn execute_with_pull<'r>(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        mut source_reader: Option<&mut (dyn RangeReader + 'r)>,
        cancel: Option<&CancelToken>,
        slot_field: Option<&str>,
        optional_slot: bool,
        context: &str,
    ) -> Result<(Value, Option<Vec<u8>>), HostError> {
        let supply_op = if source_reader.is_some() {
            Some(SessionInner::supply_range_op(self.format)?)
        } else {
            None
        };
        let mut prev_progress = String::new();
        for _ in 0..MAX_RANGE_STEPS {
            if let Some(tok) = cancel {
                tok.check()?;
            }
            let step_res = {
                let mut inner = self.lock_inner()?;
                match inner.call_raw_outcome(req, attachments) {
                    Ok(CallOutcome::Value(val)) => {
                        let bytes = match slot_field {
                            None => None,
                            Some(field) => {
                                if optional_slot
                                    && matches!(val.get(field), None | Some(Value::Null))
                                {
                                    None
                                } else {
                                    let slot =
                                        SessionInner::extract_output_slot(&val, field, context)?;
                                    Some(inner.take_required_output(slot, context)?)
                                }
                            }
                        };
                        return Ok((val, bytes));
                    }
                    Ok(CallOutcome::Pending(env)) => Ok(env),
                    Err(err) => Err(err),
                }
            };
            let err = match step_res {
                Ok(pending) => {
                    match self.drive_pull_call(pending, slot_field, optional_slot, context, cancel) {
                        Ok(done) => return Ok(done),
                        Err(err) => err,
                    }
                }
                Err(err) => err,
            };
            if let (Some(reader), Some(op)) = (source_reader.as_deref_mut(), supply_op) {
                if err.code == "source-range-required" {
                    let err_json = json!({
                        "code": err.code,
                        "part": err.part,
                        "offset": err.offset,
                        "message": err.message,
                    });
                    let (offset, len) = parse_range_required(&err_json)?;
                    let slice = reader.read_at(offset, len)?;
                    if let Some(tok) = cancel {
                        tok.check()?;
                    }
                    let supply_req = if self.format == Format::Inspect {
                        json!({ "operation": op, "offset": offset, "bytes": 0 })
                    } else {
                        json!({ "operation": op, "bytes": 0 })
                    };
                    self.lock_inner()?.call_control_json(&supply_req, &[&slice])?;
                    continue;
                }
                if err.code == "row-index-required" {
                    let key = format!("{}:{}", err.part, err.offset);
                    if key == prev_progress {
                        return Err(err);
                    }
                    prev_progress = key;
                    continue;
                }
            }
            return Err(err);
        }
        Err(HostError::budget(
            "limit-exceeded",
            "Exceeded maximum source range retry steps",
        ))
    }

    pub fn call_json(&self, req: &Value, attachments: &[&[u8]]) -> Result<Value, HostError> {
        let (val, _) = self.execute_with_pull(req, attachments, None, None, None, false, "Bridge")?;
        Ok(val)
    }

    /// Execute a generated typed command, validating session format compatibility and
    /// deserializing the contracted `C::Output` type.
    pub fn execute_typed<C: crate::protocol::Command>(
        &self,
        command: &C,
    ) -> Result<C::Output, HostError> {
        if self.format != C::FORMAT {
            return Err(HostError::invalid_arg(format!(
                "Command {} requires format {}, but session format is {}",
                C::OPERATION,
                C::FORMAT.as_str(),
                self.format.as_str()
            )));
        }
        let req = command.to_request_json().map_err(|e| {
            HostError::internal(
                "request-serialize",
                format!("Failed to serialize command {}: {e}", C::OPERATION),
            )
        })?;
        let attachments = command.attachments();
        let value = self.call_json(&req, &attachments)?;
        serde_json::from_value::<C::Output>(value).map_err(|e| {
            HostError::internal(
                "response-deserialize",
                format!("Failed to deserialize response for {}: {e}", C::OPERATION),
            )
        })
    }

    /// Execute a bridge request (driving ABI 20 Pull rounds if needed) and consume its output
    /// slot atomically under the session lock.
    pub fn call_json_take_output(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        slot_field: &str,
    ) -> Result<(Value, Vec<u8>), HostError> {
        let (reply, bytes) =
            self.execute_with_pull(req, attachments, None, None, Some(slot_field), false, "Bridge")?;
        Ok((reply, bytes.unwrap_or_default()))
    }

    /// Execute a bridge request and consume its output slot atomically when the slot field is present and non-null.
    pub fn call_json_take_output_optional(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        slot_field: &str,
    ) -> Result<(Value, Option<Vec<u8>>), HostError> {
        self.execute_with_pull(req, attachments, None, None, Some(slot_field), true, "Bridge")
    }

    /// Execute a bridge request while satisfying any `source-range-required` retries from `reader`
    /// and ABI 20 Pull rounds without holding the session lock across host I/O.
    pub fn call_with_ranges<'r>(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        reader: &mut (dyn RangeReader + 'r),
        cancel: Option<&CancelToken>,
    ) -> Result<Value, HostError> {
        let (val, _) =
            self.execute_with_pull(req, attachments, Some(reader), cancel, None, false, "Bridge")?;
        Ok(val)
    }

    pub fn take_output(&self, slot: i32) -> Result<Option<Vec<u8>>, HostError> {
        self.lock_inner()?.take_output(slot)
    }

    pub fn close(&self) -> Result<(), HostError> {
        self.lock_inner()?.close()
    }

    pub fn is_closed(&self) -> bool {
        match self.inner.lock() {
            Ok(inner) => {
                if inner.ctx.is_null() {
                    true
                } else {
                    unsafe { wasmoffice_context_is_closed(inner.ctx) != 0 }
                }
            }
            Err(_) => true,
        }
    }

    pub(crate) fn default_pdf_limit_cap() -> i32 {
        DEFAULT_PDF_LIMIT_CAP
    }

    pub(crate) fn call_maybe_ranged<'r>(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        source_reader: Option<&mut (dyn RangeReader + 'r)>,
        cancel: Option<&CancelToken>,
    ) -> Result<Value, HostError> {
        let (val, _) =
            self.execute_with_pull(req, attachments, source_reader, cancel, None, false, "Bridge")?;
        Ok(val)
    }

    pub(crate) fn call_maybe_ranged_take_output<'r>(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        source_reader: Option<&mut (dyn RangeReader + 'r)>,
        cancel: Option<&CancelToken>,
        slot_field: &str,
        context: &str,
    ) -> Result<(Value, Vec<u8>), HostError> {
        let (reply, bytes) = self.execute_with_pull(
            req,
            attachments,
            source_reader,
            cancel,
            Some(slot_field),
            false,
            context,
        )?;
        Ok((reply, bytes.unwrap_or_default()))
    }

    pub(crate) fn call_maybe_ranged_raw_outcome<'r>(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        mut source_reader: Option<&mut (dyn RangeReader + 'r)>,
        cancel: Option<&CancelToken>,
        slot_field: Option<&str>,
        context: &str,
    ) -> Result<(Value, Option<Vec<u8>>), HostError> {
        self.execute_with_pull(req, attachments, source_reader.as_deref_mut(), cancel, slot_field, false, context)
    }

    pub(crate) fn xlsx_font_context_ready(&self) -> bool {
        self.inner
            .lock()
            .map(|g| g.xlsx_font_context_ready)
            .unwrap_or(false)
    }

    pub(crate) fn set_xlsx_font_context_ready(&self, ready: bool) {
        if let Ok(mut inner) = self.inner.lock() {
            inner.xlsx_font_context_ready = ready;
        }
    }

    pub(crate) fn cached_outlines_snapshot(&self) -> HashMap<String, String> {
        self.inner
            .lock()
            .map(|g| g.cached_outlines.clone())
            .unwrap_or_default()
    }

    pub(crate) fn merge_cached_outlines(&self, entries: &HashMap<String, String>) {
        if entries.is_empty() {
            return;
        }
        if let Ok(mut inner) = self.inner.lock() {
            for (k, v) in entries {
                inner.cached_outlines.insert(k.clone(), v.clone());
            }
        }
    }

    pub(crate) fn lock_inner(&self) -> Result<std::sync::MutexGuard<'_, SessionInner>, HostError> {
        self.inner
            .lock()
            .map_err(|_| HostError::internal("poisoned-mutex", "Session mutex poisoned"))
    }
}
