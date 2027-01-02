use crate::error::NativeError;
use serde_json::{Map, Value, json};
use std::ptr;
use std::sync::Mutex;
use std::sync::atomic::{AtomicBool, Ordering};
use wasmoffice_sys::{
    wo_abi_version, wo_bytes_free, wo_cancel_free, wo_cancel_new, wo_cancel_trigger,
    wo_ctx_call_json, wo_ctx_close, wo_ctx_destroy, wo_ctx_is_closed, wo_ctx_new, wo_ctx_t,
    wo_format_t, wo_status_t,
};

#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash)]
pub enum NativeFormat {
    Docx = wo_format_t::WO_FORMAT_DOCX as isize,
    Xlsx = wo_format_t::WO_FORMAT_XLSX as isize,
    Pptx = wo_format_t::WO_FORMAT_PPTX as isize,
    Pdf = wo_format_t::WO_FORMAT_PDF as isize,
}

impl NativeFormat {
    pub const fn as_code(self) -> i32 {
        self as i32
    }
}

#[derive(Default, Clone, Debug)]
pub struct OpenOptions<'a> {
    pub source_id: Option<&'a str>,
    pub source_version: Option<u64>,
    pub doc_id: Option<u64>,
    pub permissions: Option<&'a [&'a str]>,
    pub cancel: Option<&'a NativeCancelToken>,
    pub calc_mode: Option<&'a str>,
}

#[derive(Default, Clone, Debug)]
pub struct SaveOptions<'a> {
    pub expected_source_version: Option<u64>,
    pub target: Option<&'a str>,
    pub target_id: Option<&'a str>,
    pub track_receipt: Option<bool>,
    pub suffix_only: Option<bool>,
    pub cancel: Option<&'a NativeCancelToken>,
}

#[derive(Clone, Debug)]
pub struct ConfirmSaveOptions<'a> {
    pub receipt_id: u64,
    pub outcome: &'a str,
    pub reason: Option<&'a str>,
    pub bytes_written: Option<i32>,
    pub total_bytes: Option<i32>,
    pub target: Option<&'a str>,
    pub target_id: Option<&'a str>,
    pub request_version: Option<u64>,
    pub content_hash: Option<&'a str>,
    pub doc_id: Option<u64>,
    pub source_id: Option<&'a str>,
}

#[derive(Clone, Debug)]
pub struct SaveOutput {
    pub bytes: Vec<u8>,
    pub meta: Value,
}

#[derive(Debug)]
pub struct NativeCancelToken {
    id: i32,
    freed: AtomicBool,
}

impl NativeCancelToken {
    pub fn new() -> Result<Self, NativeError> {
        let id = unsafe { wo_cancel_new() };
        if id <= 0 {
            return Err(NativeError::new("IoError", "failed to allocate cancel token"));
        }
        Ok(Self {
            id,
            freed: AtomicBool::new(false),
        })
    }

    pub fn id(&self) -> i32 {
        self.id
    }

    pub fn trigger(&self, reason: &str) -> Result<bool, NativeError> {
        if self.freed.load(Ordering::Acquire) {
            return Err(NativeError::new("ClosedSession", "cancel token already freed"));
        }
        let bytes = reason.as_bytes();
        let rc = unsafe { wo_cancel_trigger(self.id, bytes.as_ptr(), bytes.len()) };
        if rc < 0 {
            return Err(NativeError::new("IoError", "failed to trigger cancel token"));
        }
        Ok(rc == 1)
    }

    pub fn cancel(&self) -> Result<bool, NativeError> {
        self.trigger("cancelled")
    }
}

impl Drop for NativeCancelToken {
    fn drop(&mut self) {
        if !self.freed.swap(true, Ordering::AcqRel) {
            unsafe {
                wo_cancel_free(self.id);
            }
        }
    }
}

struct OwnedCtx {
    ptr: *mut wo_ctx_t,
}

unsafe impl Send for OwnedCtx {}

impl Drop for OwnedCtx {
    fn drop(&mut self) {
        if !self.ptr.is_null() {
            unsafe {
                wo_ctx_destroy(self.ptr);
            }
            self.ptr = ptr::null_mut();
        }
    }
}

struct OwnedBytesGuard {
    ptr: *mut u8,
    len: usize,
}

impl OwnedBytesGuard {
    fn into_vec(self) -> Vec<u8> {
        if self.ptr.is_null() || self.len == 0 {
            return Vec::new();
        }
        let slice = unsafe { std::slice::from_raw_parts(self.ptr, self.len) };
        slice.to_vec()
    }
}

impl Drop for OwnedBytesGuard {
    fn drop(&mut self) {
        if !self.ptr.is_null() || self.len > 0 {
            unsafe {
                wo_bytes_free(self.ptr, self.len);
            }
            self.ptr = ptr::null_mut();
            self.len = 0;
        }
    }
}

pub struct NativeSession {
    format: NativeFormat,
    ctx: Mutex<OwnedCtx>,
}

// `NativeSession` synchronizes per-context handle access via `self.ctx` while the
// C layer serializes every entry into the single MoonBit runtime via a global mutex.
unsafe impl Send for NativeSession {}
unsafe impl Sync for NativeSession {}

impl NativeSession {
    pub fn abi_version() -> i32 {
        unsafe { wo_abi_version() }
    }

    pub fn new(format: NativeFormat) -> Result<Self, NativeError> {
        let ptr = unsafe { wo_ctx_new(format.as_code()) };
        if ptr.is_null() {
            return Err(NativeError::new(
                "IoError",
                format!("failed to create native context for format {format:?}"),
            ));
        }
        Ok(Self {
            format,
            ctx: Mutex::new(OwnedCtx { ptr }),
        })
    }

    pub fn format(&self) -> NativeFormat {
        self.format
    }

    pub fn is_closed(&self) -> bool {
        let guard = self.ctx.lock().unwrap_or_else(|e| e.into_inner());
        unsafe { wo_ctx_is_closed(guard.ptr) != 0 }
    }

    pub fn close(&self) -> Result<(), NativeError> {
        let guard = self.ctx.lock().unwrap_or_else(|e| e.into_inner());
        let st = unsafe { wo_ctx_close(guard.ptr) };
        if st == wo_status_t::WO_OK {
            Ok(())
        } else {
            Err(NativeError::from_status(st))
        }
    }

    pub fn call_raw(
        &self,
        req_bytes: &[u8],
        input: Option<&[u8]>,
    ) -> Result<(Value, Option<Vec<u8>>), NativeError> {
        let (in_ptr, in_len) = match input {
            Some(bytes) => (bytes.as_ptr(), bytes.len()),
            None => (ptr::null(), 0),
        };
        let mut json_ptr: *mut u8 = ptr::null_mut();
        let mut json_len: usize = 0;
        let mut bin_ptr: *mut u8 = ptr::null_mut();
        let mut bin_len: usize = 0;

        let status = {
            let guard = self.ctx.lock().unwrap_or_else(|e| e.into_inner());
            unsafe {
                wo_ctx_call_json(
                    guard.ptr,
                    req_bytes.as_ptr(),
                    req_bytes.len(),
                    in_ptr,
                    in_len,
                    &mut json_ptr,
                    &mut json_len,
                    &mut bin_ptr,
                    &mut bin_len,
                )
            }
        };

        let json_guard = OwnedBytesGuard {
            ptr: json_ptr,
            len: json_len,
        };
        let bin_guard = OwnedBytesGuard {
            ptr: bin_ptr,
            len: bin_len,
        };

        if status != wo_status_t::WO_OK {
            return Err(NativeError::from_status(status));
        }

        let json_bytes = json_guard.into_vec();
        let has_bin = !bin_guard.ptr.is_null() || bin_guard.len > 0;
        let bin_bytes = if has_bin {
            Some(bin_guard.into_vec())
        } else {
            drop(bin_guard);
            None
        };

        let envelope: Value = serde_json::from_slice(&json_bytes)
            .map_err(|e| NativeError::new("IoError", format!("invalid response JSON: {e}")))?;
        let ok = envelope
            .get("ok")
            .and_then(|v| v.as_bool())
            .ok_or_else(|| NativeError::new("IoError", "response JSON missing boolean 'ok'"))?;
        if !ok {
            let err = envelope.get("error").unwrap_or(&Value::Null);
            return Err(NativeError::from_wire(err));
        }
        let value = envelope.get("value").cloned().unwrap_or(Value::Null);
        Ok((value, bin_bytes))
    }

    pub fn call_json(
        &self,
        req: &Value,
        input: Option<&[u8]>,
    ) -> Result<(Value, Option<Vec<u8>>), NativeError> {
        let encoded = serde_json::to_vec(req)
            .map_err(|e| NativeError::new("InvalidTarget", format!("JSON encode error: {e}")))?;
        self.call_raw(&encoded, input)
    }

    fn cmd(&self, req: Value) -> Result<Value, NativeError> {
        self.call_json(&req, None).map(|(v, _)| v)
    }

    pub fn open_bytes(&self, bytes: &[u8], opts: OpenOptions<'_>) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("open"));
        obj.insert("bytesSlot".into(), json!(0));
        if let Some(id) = opts.source_id {
            obj.insert("sourceId".into(), json!(id));
        }
        if let Some(ver) = opts.source_version {
            obj.insert("sourceVersion".into(), json!(ver.to_string()));
        }
        if let Some(doc_id) = opts.doc_id {
            obj.insert("docId".into(), json!(doc_id.to_string()));
        }
        if let Some(perms) = opts.permissions {
            obj.insert("permissions".into(), json!(perms));
        }
        if let Some(cancel) = opts.cancel {
            obj.insert("cancelId".into(), json!(cancel.id()));
        }
        if let Some(mode) = opts.calc_mode {
            obj.insert("calcMode".into(), json!(mode));
        }
        self.call_json(&Value::Object(obj), Some(bytes))
            .map(|(v, _)| v)
    }

    pub fn undo(&self) -> Result<Value, NativeError> {
        self.cmd(json!({ "command": "undo" }))
    }

    pub fn redo(&self) -> Result<Value, NativeError> {
        self.cmd(json!({ "command": "redo" }))
    }

    pub fn save(
        &self,
        expected_source_version: Option<u64>,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<SaveOutput, NativeError> {
        self.save_with_options(SaveOptions {
            expected_source_version,
            cancel,
            ..SaveOptions::default()
        })
    }

    pub fn save_pdf(
        &self,
        expected_source_version: Option<u64>,
        suffix_only: bool,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<SaveOutput, NativeError> {
        self.save_with_options(SaveOptions {
            expected_source_version,
            suffix_only: Some(suffix_only),
            cancel,
            ..SaveOptions::default()
        })
    }

    pub fn begin_save(&self, opts: SaveOptions<'_>) -> Result<SaveOutput, NativeError> {
        self.save_with_options(SaveOptions {
            target: Some(opts.target.unwrap_or("primary")),
            track_receipt: Some(opts.track_receipt.unwrap_or(true)),
            ..opts
        })
    }

    pub fn save_with_options(&self, opts: SaveOptions<'_>) -> Result<SaveOutput, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("save"));
        if let Some(ver) = opts.expected_source_version {
            obj.insert("expectedSourceVersion".into(), json!(ver.to_string()));
        }
        if let Some(target) = opts.target {
            obj.insert("target".into(), json!(target));
        }
        if let Some(target_id) = opts.target_id {
            obj.insert("targetId".into(), json!(target_id));
        }
        if let Some(track) = opts.track_receipt {
            obj.insert("trackReceipt".into(), json!(track));
        }
        if let Some(suffix) = opts.suffix_only {
            obj.insert("suffixOnly".into(), json!(suffix));
        }
        if let Some(tok) = opts.cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        let (meta, bin) = self.call_json(&Value::Object(obj), None)?;
        let expected_len = meta
            .get("byteLength")
            .and_then(|v| v.as_u64())
            .unwrap_or(0) as usize;
        let bytes = match bin {
            Some(b) => b,
            None if expected_len == 0 => Vec::new(),
            None => {
                return Err(NativeError::new(
                    "IoError",
                    format!("save reported {expected_len} bytes but no binary output was returned"),
                ));
            }
        };
        Ok(SaveOutput { bytes, meta })
    }

    pub fn confirm_save(&self, opts: ConfirmSaveOptions<'_>) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("confirm_save"));
        obj.insert("receiptId".into(), json!(opts.receipt_id.to_string()));
        obj.insert("outcome".into(), json!(opts.outcome));
        if let Some(reason) = opts.reason {
            obj.insert("reason".into(), json!(reason));
        }
        if let Some(bw) = opts.bytes_written {
            obj.insert("bytesWritten".into(), json!(bw));
        }
        if let Some(tb) = opts.total_bytes {
            obj.insert("totalBytes".into(), json!(tb));
        }
        if let Some(target) = opts.target {
            obj.insert("target".into(), json!(target));
        }
        if let Some(target_id) = opts.target_id {
            obj.insert("targetId".into(), json!(target_id));
        }
        if let Some(rv) = opts.request_version {
            obj.insert("requestVersion".into(), json!(rv.to_string()));
        }
        if let Some(hash) = opts.content_hash {
            obj.insert("contentHash".into(), json!(hash));
        }
        if let Some(doc_id) = opts.doc_id {
            obj.insert("docId".into(), json!(doc_id.to_string()));
        }
        if let Some(source_id) = opts.source_id {
            obj.insert("sourceId".into(), json!(source_id));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn cancel_save(&self, receipt_id: u64) -> Result<Value, NativeError> {
        self.cmd(json!({
            "command": "cancel_save",
            "receiptId": receipt_id.to_string(),
        }))
    }

    pub fn save_status(&self) -> Result<Value, NativeError> {
        self.cmd(json!({ "command": "save_status" }))
    }

    pub fn is_dirty(&self) -> Result<bool, NativeError> {
        let status = self.save_status()?;
        status
            .get("isDirty")
            .and_then(|v| v.as_bool())
            .ok_or_else(|| NativeError::new("IoError", "missing 'isDirty' field"))
    }

    pub fn saved_version(&self) -> Result<Option<u64>, NativeError> {
        let status = self.save_status()?;
        match status.get("savedVersion") {
            None | Some(Value::Null) => Ok(None),
            Some(Value::String(s)) => s
                .parse::<u64>()
                .map(Some)
                .map_err(|e| NativeError::new("IoError", format!("invalid savedVersion '{s}': {e}"))),
            Some(Value::Number(n)) => Ok(n.as_u64()),
            Some(_) => Err(NativeError::new("IoError", "invalid 'savedVersion' field")),
        }
    }

    // --- DOCX helpers ---

    pub fn paragraph_ids(&self) -> Result<Vec<u64>, NativeError> {
        let val = self.cmd(json!({ "command": "paragraph_ids" }))?;
        parse_u64_array(&val, "ids")
    }

    pub fn paragraph_text(&self, paragraph_id: u64) -> Result<String, NativeError> {
        let val = self.cmd(json!({
            "command": "paragraph_text",
            "paragraphId": paragraph_id.to_string(),
        }))?;
        val.get("text")
            .and_then(|v| v.as_str())
            .map(|s| s.to_owned())
            .ok_or_else(|| NativeError::new("IoError", "missing 'text' field"))
    }

    pub fn replace_paragraph_text(
        &self,
        paragraph_id: u64,
        text: &str,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("replace_paragraph_text"));
        obj.insert("paragraphId".into(), json!(paragraph_id.to_string()));
        obj.insert("text".into(), json!(text));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    // --- XLSX helpers ---

    pub fn sheet_names(&self) -> Result<Vec<String>, NativeError> {
        let val = self.cmd(json!({ "command": "sheet_names" }))?;
        let arr = val
            .get("names")
            .and_then(|v| v.as_array())
            .ok_or_else(|| NativeError::new("IoError", "missing 'names' field"))?;
        Ok(arr
            .iter()
            .filter_map(|v| v.as_str().map(|s| s.to_owned()))
            .collect())
    }

    pub fn get_cell(&self, sheet_name: &str, coord: &str) -> Result<Value, NativeError> {
        self.cmd(json!({
            "command": "get_cell",
            "sheetName": sheet_name,
            "coord": coord,
        }))
    }

    pub fn set_cell_number(
        &self,
        sheet_name: &str,
        coord: &str,
        value: f64,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("set_cell_number"));
        obj.insert("sheetName".into(), json!(sheet_name));
        obj.insert("coord".into(), json!(coord));
        obj.insert("value".into(), json!(value));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn set_cell_string(
        &self,
        sheet_name: &str,
        coord: &str,
        value: &str,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("set_cell_string"));
        obj.insert("sheetName".into(), json!(sheet_name));
        obj.insert("coord".into(), json!(coord));
        obj.insert("value".into(), json!(value));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn set_cell_formula(
        &self,
        sheet_name: &str,
        coord: &str,
        formula: &str,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("set_cell_formula"));
        obj.insert("sheetName".into(), json!(sheet_name));
        obj.insert("coord".into(), json!(coord));
        obj.insert("formula".into(), json!(formula));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn recalculate(&self) -> Result<Value, NativeError> {
        self.cmd(json!({ "command": "recalculate" }))
    }

    // --- PPTX helpers ---

    pub fn slide_count(&self) -> Result<usize, NativeError> {
        let val = self.cmd(json!({ "command": "slide_count" }))?;
        val.get("count")
            .and_then(|v| v.as_u64())
            .map(|c| c as usize)
            .ok_or_else(|| NativeError::new("IoError", "missing 'count' field"))
    }

    pub fn slide_shapes(&self, slide_index: i32) -> Result<Value, NativeError> {
        self.cmd(json!({
            "command": "slide_shapes",
            "slideIndex": slide_index,
        }))
    }

    pub fn set_shape_text(
        &self,
        slide_id: u64,
        shape_id: u32,
        paragraphs: &[&str],
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("set_shape_text"));
        obj.insert("slideId".into(), json!(slide_id.to_string()));
        obj.insert("shapeId".into(), json!(shape_id));
        obj.insert("paragraphs".into(), json!(paragraphs));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn delete_shape(
        &self,
        slide_id: u64,
        shape_id: u32,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("delete_shape"));
        obj.insert("slideId".into(), json!(slide_id.to_string()));
        obj.insert("shapeId".into(), json!(shape_id));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn set_theme_color(
        &self,
        slot: &str,
        r: u8,
        g: u8,
        b: u8,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("set_theme_color"));
        obj.insert("slot".into(), json!(slot));
        obj.insert("r".into(), json!(r));
        obj.insert("g".into(), json!(g));
        obj.insert("b".into(), json!(b));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    // --- PDF helpers ---

    pub fn page_count(&self) -> Result<usize, NativeError> {
        let val = self.cmd(json!({ "command": "page_count" }))?;
        val.get("count")
            .and_then(|v| v.as_u64())
            .map(|c| c as usize)
            .ok_or_else(|| NativeError::new("IoError", "missing 'count' field"))
    }

    pub fn page_meta(&self, page_index: i32) -> Result<Value, NativeError> {
        self.cmd(json!({
            "command": "page_meta",
            "pageIndex": page_index,
        }))
    }

    pub fn security_info(&self) -> Result<Value, NativeError> {
        self.cmd(json!({ "command": "security_info" }))
    }

    pub fn rotate_page(
        &self,
        page_id: u64,
        degrees: i32,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("rotate_page"));
        obj.insert("pageId".into(), json!(page_id.to_string()));
        obj.insert("degrees".into(), json!(degrees));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }

    pub fn rotate_page_by(
        &self,
        page_id: u64,
        delta_degrees: i32,
        cancel: Option<&NativeCancelToken>,
    ) -> Result<Value, NativeError> {
        let mut obj = Map::new();
        obj.insert("command".into(), json!("rotate_page_by"));
        obj.insert("pageId".into(), json!(page_id.to_string()));
        obj.insert("deltaDegrees".into(), json!(delta_degrees));
        if let Some(tok) = cancel {
            obj.insert("cancelId".into(), json!(tok.id()));
        }
        self.cmd(Value::Object(obj))
    }
}

fn parse_u64_array(val: &Value, field: &str) -> Result<Vec<u64>, NativeError> {
    let arr = val
        .get(field)
        .and_then(|v| v.as_array())
        .ok_or_else(|| NativeError::new("IoError", format!("missing '{field}' array")))?;
    let mut out = Vec::with_capacity(arr.len());
    for item in arr {
        let parsed = if let Some(s) = item.as_str() {
            s.parse::<u64>()
                .map_err(|e| NativeError::new("IoError", format!("invalid u64 '{s}': {e}")))?
        } else if let Some(n) = item.as_u64() {
            n
        } else {
            return Err(NativeError::new("IoError", format!("non-u64 entry in '{field}'")));
        };
        out.push(parsed);
    }
    Ok(out)
}
