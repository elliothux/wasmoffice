//! Thread-safe engine and document session wrappers over `wasmoffice-sys`.

use std::collections::{BTreeMap, HashMap};
use std::ffi::CStr;
use std::fs;
use std::io::Write;
use std::path::Path;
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
use crate::fonts::load_font_dir;
use crate::io::{atomic_write_bytes, check_output_path, verify_output_file, TempOutputFile, WriteOptions};
use crate::range::{parse_range_required, RangeReader};

static NEXT_SESSION_ID: AtomicU64 = AtomicU64::new(1);
static SEED_COUNTER: AtomicU64 = AtomicU64::new(1);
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
}

impl Format {
    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Inspect => "inspect",
            Self::Docx => "docx",
            Self::Xlsx => "xlsx",
            Self::Pptx => "pptx",
            Self::Pdf => "pdf",
        }
    }

    pub fn from_str_name(name: &str) -> Option<Self> {
        match name.trim().to_ascii_lowercase().as_str() {
            "inspect" => Some(Self::Inspect),
            "docx" => Some(Self::Docx),
            "xlsx" => Some(Self::Xlsx),
            "pptx" => Some(Self::Pptx),
            "pdf" => Some(Self::Pdf),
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
                profile: BTreeMap::new(),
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
    pub profile: BTreeMap<String, String>,
    pub cancel: Option<CancelToken>,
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

struct SessionInner {
    ctx: *mut wasmoffice_context_t,
    resource_generation: u64,
    profile: BTreeMap<String, String>,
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

    fn parse_envelope(&self, json_bytes: &[u8]) -> Result<Value, HostError> {
        let text = core::str::from_utf8(json_bytes).map_err(|e| {
            HostError::invalid_utf8(format!("Bridge response is not valid UTF-8: {e}"))
        })?;
        let parsed: Value = serde_json::from_str(text).map_err(|e| {
            HostError::internal("invalid-bridge-json", format!("Failed to parse bridge JSON: {e}"))
        })?;
        if parsed.get("ok").and_then(Value::as_bool) == Some(true) {
            return Ok(parsed.get("value").cloned().unwrap_or(Value::Null));
        }
        if let Some(err) = parsed.get("error") {
            return Err(HostError::from_bridge_error(err));
        }
        Err(HostError::internal(
            "invalid-bridge-envelope",
            "Bridge response missing ok/error envelope",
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

    fn call_json(&mut self, req: &Value, attachments: &[&[u8]]) -> Result<Value, HostError> {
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
        let mut val = self.parse_envelope(&bytes)?;
        self.hydrate_domains(&mut val);
        Ok(val)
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
        let value = self.parse_envelope(&out_json.copy_to_vec())?;
        self.resource_generation = self.resource_generation.wrapping_add(1);
        self.xlsx_font_context_ready = false;
        self.cached_outlines.clear();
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

    pub fn load_font_dir(&self, dir: &Path) -> Result<BTreeMap<String, String>, HostError> {
        let (fonts, profile) = load_font_dir(dir)?;
        let mut inner = self.lock_inner()?;
        for font in &fonts {
            inner.add_font(&font.bytes, &font.identity)?;
        }
        inner.profile = profile.clone();
        inner.resource_generation = inner.resource_generation.wrapping_add(1);
        inner.xlsx_font_context_ready = false;
        inner.cached_outlines.clear();
        Ok(profile)
    }

    pub fn set_profile(&self, profile: BTreeMap<String, String>) -> Result<(), HostError> {
        let mut inner = self.lock_inner()?;
        inner.profile = profile;
        inner.resource_generation = inner.resource_generation.wrapping_add(1);
        inner.xlsx_font_context_ready = false;
        Ok(())
    }

    pub fn profile(&self) -> BTreeMap<String, String> {
        self.inner
            .lock()
            .map(|g| g.profile.clone())
            .unwrap_or_default()
    }

    pub fn call_json(&self, req: &Value, attachments: &[&[u8]]) -> Result<Value, HostError> {
        self.lock_inner()?.call_json(req, attachments)
    }

    /// Execute a bridge request while satisfying any `source-range-required` retries from `reader`.
    pub fn call_with_ranges<'r>(
        &self,
        req: &Value,
        attachments: &[&[u8]],
        reader: &mut (dyn RangeReader + 'r),
        cancel: Option<&CancelToken>,
    ) -> Result<Value, HostError> {
        let supply_op = self.supply_range_op()?;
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
                    let supply_req = if self.format == Format::Inspect {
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

    /// Open a document payload from memory using the format's default budget and optional password.
    pub fn open_bytes(
        &self,
        bytes: &[u8],
        options: &OpenSessionOptions,
    ) -> Result<Value, HostError> {
        if let Some(tok) = &options.cancel {
            tok.check()?;
        }
        if bytes.len() > WASMOFFICE_INPUT_BYTE_BUDGET {
            return Err(HostError::budget(
                "limit-exceeded",
                format!(
                    "Input bytes ({}) exceed 256 MiB budget",
                    bytes.len()
                ),
            ));
        }
        if !options.profile.is_empty() {
            self.set_profile(options.profile.clone())?;
        }
        let result = match self.format {
            Format::Inspect => {
                return Err(HostError::invalid_arg(
                    "Use inspect_bytes/inspect_path for Inspect sessions",
                ));
            }
            Format::Docx => {
                let budget = self.call_json(&json!({ "operation": "budget" }), &[])?;
                let mut req = json!({
                    "operation": "openDocx",
                    "bytes": 0,
                    "budget": budget,
                });
                if let Some(pw) = &options.password {
                    req["password"] = Value::String(pw.clone());
                }
                self.call_json(&req, &[bytes])?
            }
            Format::Xlsx => {
                let budget = self.call_json(&json!({ "operation": "budget" }), &[])?;
                let seed = random_seed_32();
                let req = json!({
                    "operation": "openXlsx",
                    "bytes": 0,
                    "randomSeed": 1,
                    "budget": budget,
                });
                self.call_json(&req, &[bytes, &seed])?
            }
            Format::Pptx => {
                let budget = self.call_json(&json!({ "operation": "budget" }), &[])?;
                let req = json!({
                    "operation": "openPptx",
                    "bytes": 0,
                    "budget": budget,
                });
                self.call_json(&req, &[bytes])?
            }
            Format::Pdf => {
                let budget = self.call_json(&json!({ "operation": "defaultPdfBudget" }), &[])?;
                let mut req = json!({
                    "operation": "openPdf",
                    "bytes": 0,
                    "budget": budget,
                });
                if let Some(pw) = &options.password {
                    req["password"] = Value::String(pw.clone());
                }
                self.call_json(&req, &[bytes])?
            }
        };
        if let Ok(mut inner) = self.inner.lock() {
            inner.resource_generation = inner.resource_generation.wrapping_add(1);
            inner.xlsx_font_context_ready = false;
            inner.cached_outlines.clear();
        }
        Ok(result)
    }

    /// Read a document file within the 256 MiB input budget and open it into this session.
    pub fn open_file(
        &self,
        path: &Path,
        options: &OpenSessionOptions,
    ) -> Result<Value, HostError> {
        if let Some(tok) = &options.cancel {
            tok.check()?;
        }
        let meta = fs::metadata(path).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                HostError::not_found(format!("Input file not found: {}", path.display()))
            } else {
                HostError::input("open-failed", format!("Failed to stat {}: {e}", path.display()))
            }
        })?;
        if !meta.is_file() {
            return Err(HostError::input(
                "invalid-source",
                format!("Input path is not a regular file: {}", path.display()),
            ));
        }
        if meta.len() > WASMOFFICE_INPUT_BYTE_BUDGET as u64 {
            return Err(HostError::budget(
                "limit-exceeded",
                format!(
                    "Input file {} ({} bytes) exceeds 256 MiB budget",
                    path.display(),
                    meta.len()
                ),
            ));
        }
        let bytes = fs::read(path).map_err(|e| {
            HostError::input("open-failed", format!("Failed to read {}: {e}", path.display()))
        })?;
        let mut opts = options.clone();
        if opts.filename.is_none() {
            opts.filename = path
                .file_name()
                .and_then(|s| s.to_str())
                .map(ToOwned::to_owned);
        }
        self.open_bytes(&bytes, &opts)
    }

    /// Serialize the current document state and consume the output slot exactly once.
    pub fn save_bytes(&self, revision: i64) -> Result<Vec<u8>, HostError> {
        let req = match self.format {
            Format::Inspect => {
                return Err(HostError::invalid_arg("Inspect session cannot be saved"));
            }
            Format::Docx => json!({ "operation": "saveDocx" }),
            Format::Xlsx => json!({ "operation": "saveXlsx" }),
            Format::Pptx => json!({ "operation": "savePptx", "revision": revision }),
            Format::Pdf => json!({ "operation": "savePdf", "revision": revision }),
        };
        let reply = self.call_json(&req, &[])?;
        let slot = reply
            .get("bytes")
            .and_then(Value::as_i64)
            .and_then(|n| i32::try_from(n).ok())
            .ok_or_else(|| {
                HostError::internal("missing-output-slot", "Save response missing byte slot")
            })?;
        self.take_output(slot)?
            .ok_or_else(|| HostError::internal("missing-output-bytes", "Save output slot was empty"))
    }

    /// Stream-save the current document to `dest` atomically, falling back to `save_bytes`
    /// only when the format explicitly requires the byte entry (e.g. encrypted DOCX or non-ranged PDF).
    pub fn save_stream_to_path(
        &self,
        dest: &Path,
        revision: i64,
        mut source_reader: Option<&mut dyn RangeReader>,
        options: &WriteOptions,
    ) -> Result<(), HostError> {
        check_output_path(None, dest, options.force)?;
        let (begin_req, pull_op, cancel_op) = match self.format {
            Format::Inspect => {
                return Err(HostError::invalid_arg("Inspect session cannot be saved"));
            }
            Format::Docx => (
                json!({ "operation": "beginDocxStream" }),
                "pullDocxStream",
                "cancelDocxStream",
            ),
            Format::Xlsx => (
                json!({ "operation": "beginXlsxStream", "revision": revision }),
                "pullXlsxStream",
                "cancelXlsxStream",
            ),
            Format::Pptx => (
                json!({ "operation": "beginPptxStream", "revision": revision }),
                "pullPptxStream",
                "cancelPptxStream",
            ),
            Format::Pdf => (
                json!({ "operation": "beginPdfStream", "revision": revision }),
                "pullPdfStream",
                "cancelPdfStream",
            ),
        };

        let begin_res = if let Some(reader) = source_reader.as_deref_mut() {
            self.call_with_ranges(&begin_req, &[], reader, None)
        } else {
            self.call_json(&begin_req, &[])
        };
        if let Err(err) = begin_res {
            let can_fallback = (self.format == Format::Pdf && err.code == "invalid-operation")
                || (self.format == Format::Docx && err.code == "unsupported-package");
            if can_fallback {
                let bytes = self.save_bytes(revision)?;
                return atomic_write_bytes(None, dest, &bytes, self.format.as_str(), options);
            }
            return Err(err);
        }

        let stream_res = (|| -> Result<TempOutputFile, HostError> {
            let mut tmp = TempOutputFile::create_for(dest)?;
            let pull_req = json!({ "operation": pull_op });
            loop {
                let piece = if let Some(reader) = source_reader.as_deref_mut() {
                    self.call_with_ranges(&pull_req, &[], reader, None)?
                } else {
                    self.call_json(&pull_req, &[])?
                };
                if piece.get("host").and_then(Value::as_bool) == Some(true) {
                    return Err(HostError::input(
                        "unsupported-external-media",
                        "Streaming save requested unsupported external host media span",
                    ));
                }
                let slot = piece
                    .get("bytes")
                    .and_then(Value::as_i64)
                    .and_then(|n| i32::try_from(n).ok())
                    .ok_or_else(|| {
                        HostError::internal("missing-output-slot", "Stream chunk missing byte slot")
                    })?;
                let chunk = self.take_output(slot)?.unwrap_or_default();
                if !chunk.is_empty() {
                    tmp.file_mut()?.write_all(&chunk).map_err(|e| {
                        HostError::output(
                            "output-write-failed",
                            format!("Failed writing streamed chunk to {}: {e}", tmp.path().display()),
                        )
                    })?;
                }
                let more = piece.get("more").and_then(Value::as_bool).unwrap_or(false);
                if !more {
                    let validated = piece
                        .get("validated")
                        .and_then(Value::as_bool)
                        .unwrap_or(false);
                    if !validated {
                        return Err(HostError::output(
                            "output-unvalidated",
                            "Streaming save completed without validation",
                        ));
                    }
                    break;
                }
            }
            tmp.sync_and_close()?;
            verify_output_file(self.format.as_str(), tmp.path())?;
            Ok(tmp)
        })();

        match stream_res {
            Ok(tmp) => tmp.commit(dest),
            Err(err) => {
                let _ = self.call_json(&json!({ "operation": cancel_op }), &[]);
                Err(err)
            }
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
        if let Some(reader) = source_reader {
            self.call_with_ranges(req, attachments, reader, cancel)
        } else {
            if let Some(tok) = cancel {
                tok.check()?;
            }
            self.call_json(req, attachments)
        }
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

    fn lock_inner(&self) -> Result<std::sync::MutexGuard<'_, SessionInner>, HostError> {
        self.inner
            .lock()
            .map_err(|_| HostError::internal("poisoned-mutex", "Session mutex poisoned"))
    }

    fn supply_range_op(&self) -> Result<&'static str, HostError> {
        match self.format {
            Format::Inspect => Ok("supplyInspectRange"),
            Format::Docx => Ok("supplyDocxRange"),
            Format::Xlsx => Ok("supplyXlsxRange"),
            Format::Pptx => Ok("supplyPptxRange"),
            Format::Pdf => Ok("supplyPdfRange"),
        }
    }
}

fn random_seed_32() -> [u8; 32] {
    let mut seed = [0u8; 32];
    #[cfg(unix)]
    {
        use std::io::Read;
        if let Ok(mut f) = fs::File::open("/dev/urandom") {
            if f.read_exact(&mut seed).is_ok() {
                return seed;
            }
        }
    }
    use sha2::{Digest, Sha256};
    let mut hasher = Sha256::new();
    hasher.update(std::process::id().to_le_bytes());
    hasher.update(SEED_COUNTER.fetch_add(1, Ordering::Relaxed).to_le_bytes());
    if let Ok(now) = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH) {
        hasher.update(now.as_nanos().to_le_bytes());
    }
    seed.copy_from_slice(&hasher.finalize());
    seed
}
