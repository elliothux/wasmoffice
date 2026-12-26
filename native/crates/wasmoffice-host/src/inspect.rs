//! Quick (ranged) and full document inspection orchestration.

use std::fs;
use std::path::{Path, PathBuf};

use serde_json::{json, Value};
use wasmoffice_sys::WASMOFFICE_INPUT_BYTE_BUDGET;

use crate::error::{CancelToken, HostError};
use crate::range::{parse_range_required, FileRangeReader, RangeReader};
use crate::session::{Engine, Format, OpenSessionOptions, Session, MAX_RANGE_STEPS};

/// Options for quick or full document inspection.
#[derive(Clone, Debug)]
pub struct InspectOptions {
    pub mode: String,
    pub password: Option<String>,
    pub font_dir: Option<PathBuf>,
    pub max_read_bytes: Option<u64>,
    pub max_range_requests: Option<u32>,
    pub cancel: Option<CancelToken>,
}

impl Default for InspectOptions {
    fn default() -> Self {
        Self {
            mode: "quick".to_string(),
            password: None,
            font_dir: None,
            max_read_bytes: None,
            max_range_requests: None,
            cancel: None,
        }
    }
}

struct CloseOnDrop<'a>(&'a Session);

impl Drop for CloseOnDrop<'_> {
    fn drop(&mut self) {
        let _ = self.0.close();
    }
}

fn run_inspect_full(
    engine: &Engine,
    fmt: Format,
    bytes: &[u8],
    options: &InspectOptions,
) -> Result<Value, HostError> {
    if let Some(tok) = &options.cancel {
        tok.check()?;
    }
    let session = engine.open_session(fmt)?;
    let _close_guard = CloseOnDrop(&session);
    if let Some(font_dir) = &options.font_dir {
        session.load_font_dir(font_dir)?;
    }
    let open_opts = OpenSessionOptions {
        password: options.password.clone(),
        filename: None,
        profile: session.profile(),
        cancel: options.cancel.clone(),
    };
    session.open_bytes(bytes, &open_opts)?;
    let mut req = match fmt {
        Format::Docx => json!({ "operation": "inspectDocxFull", "quickOnly": false }),
        Format::Xlsx => json!({ "operation": "inspectXlsxFull", "quickOnly": false }),
        Format::Pptx => json!({ "operation": "inspectPptxFull", "quickOnly": false }),
        Format::Pdf => json!({ "operation": "inspectPdfFull" }),
        Format::Inspect | Format::Importer => {
            return Err(HostError::invalid_arg(
                "Cannot run full inspect on Inspect or Importer session",
            ));
        }
    };
    if fmt == Format::Docx {
        let profile = session.profile();
        if !profile.is_empty() {
            req["profile"] = serde_json::to_value(profile).unwrap_or(Value::Null);
        }
    }
    if fmt != Format::Pdf {
        if let Some(max_read) = options.max_read_bytes {
            req["maxReadBytes"] = json!(max_read);
        }
    }
    session.call_json(&req, &[])
}

fn normalize_probe_case(mut report: Value) -> Value {
    if let Some(map) = report.as_object_mut() {
        for key in ["format", "status"] {
            if let Some(Value::String(s)) = map.get_mut(key) {
                let lower = s.to_ascii_lowercase();
                if *s != lower {
                    *s = lower;
                }
            }
        }
    }
    report
}

fn merge_inspect_reports(quick: Value, full: Option<Value>) -> Value {
    let quick = normalize_probe_case(quick);
    match full {
        None => quick,
        Some(full_val) => {
            let mut merged = match quick.clone() {
                Value::Object(map) => map,
                _ => serde_json::Map::new(),
            };
            merged.insert("quick".to_string(), quick);
            merged.insert("full".to_string(), full_val);
            Value::Object(merged)
        }
    }
}

fn inspect_quick_with_reader(
    engine: &Engine,
    reader: &mut dyn RangeReader,
    filename: &str,
    options: &InspectOptions,
) -> Result<Value, HostError> {
    let session = engine.open_session(Format::Inspect)?;
    let _close_guard = CloseOnDrop(&session);
    let mut start_req = json!({
        "operation": "startInspectReader",
        "size": reader.len(),
        "filename": filename,
    });
    if let Some(max_read) = options.max_read_bytes {
        start_req["maxReadBytes"] = json!(max_read);
    }
    if let Some(max_reqs) = options.max_range_requests {
        start_req["maxRangeRequests"] = json!(max_reqs);
    }
    session.call_json(&start_req, &[])?;

    let step_req = json!({ "operation": "stepInspectReader" });
    for _ in 0..MAX_RANGE_STEPS {
        if let Some(tok) = &options.cancel {
            if tok.is_cancelled() {
                let _ = session.call_json(&json!({ "operation": "cancelInspectReader" }), &[]);
                return Err(HostError::cancelled("Inspect cancelled"));
            }
        }
        match session.call_json(&step_req, &[]) {
            Ok(report) => return Ok(report),
            Err(err) if err.code == "source-range-required" => {
                let err_json = json!({
                    "code": err.code,
                    "part": err.part,
                    "offset": err.offset,
                    "message": err.message,
                });
                let (offset, len) = parse_range_required(&err_json)?;
                let slice = match reader.read_at(offset, len) {
                    Ok(s) => s,
                    Err(e) => {
                        let _ = session.call_json(&json!({ "operation": "cancelInspectReader" }), &[]);
                        return Err(e);
                    }
                };
                if let Some(tok) = &options.cancel {
                    if tok.is_cancelled() {
                        let _ = session.call_json(&json!({ "operation": "cancelInspectReader" }), &[]);
                        return Err(HostError::cancelled("Inspect cancelled"));
                    }
                }
                let supply_req = json!({
                    "operation": "supplyInspectRange",
                    "offset": offset,
                    "bytes": 0,
                });
                session.call_json(&supply_req, &[&slice])?;
            }
            Err(err) => {
                let _ = session.call_json(&json!({ "operation": "cancelInspectReader" }), &[]);
                return Err(err);
            }
        }
    }
    let _ = session.call_json(&json!({ "operation": "cancelInspectReader" }), &[]);
    Err(HostError::budget(
        "limit-exceeded",
        "Inspect exceeded maximum source range requests",
    ))
}

/// Inspect a document file on disk in `"quick"` (ranged) or `"full"` mode.
pub fn inspect_path(
    engine: &Engine,
    path: &Path,
    options: InspectOptions,
) -> Result<Value, HostError> {
    if let Some(tok) = &options.cancel {
        tok.check()?;
    }
    let filename = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("document");
    let mut reader = FileRangeReader::open(path)?;
    let quick = inspect_quick_with_reader(engine, &mut reader, filename, &options)?;
    let mode = options.mode.trim().to_ascii_lowercase();
    if mode != "full" {
        return Ok(normalize_probe_case(quick));
    }
    let detected = quick
        .get("format")
        .and_then(Value::as_str)
        .and_then(Format::from_str_name)
        .filter(|f| !matches!(f, Format::Inspect | Format::Importer));
    let Some(fmt) = detected else {
        return Ok(normalize_probe_case(quick));
    };
    if reader.len() > WASMOFFICE_INPUT_BYTE_BUDGET as u64 {
        return Err(HostError::budget(
            "limit-exceeded",
            format!(
                "Full inspect of {} ({} bytes) exceeds 256 MiB budget",
                path.display(),
                reader.len()
            ),
        ));
    }
    let bytes = fs::read(path).map_err(|e| {
        HostError::input("open-failed", format!("Failed to read {}: {e}", path.display()))
    })?;
    let full = run_inspect_full(engine, fmt, &bytes, &options)?;
    Ok(merge_inspect_reports(quick, Some(full)))
}

/// Inspect an in-memory document buffer in `"quick"` or `"full"` mode.
pub fn inspect_bytes(
    engine: &Engine,
    bytes: &[u8],
    filename: &str,
    options: InspectOptions,
) -> Result<Value, HostError> {
    if let Some(tok) = &options.cancel {
        tok.check()?;
    }
    if bytes.len() > WASMOFFICE_INPUT_BYTE_BUDGET {
        return Err(HostError::budget(
            "limit-exceeded",
            format!("Inspect input ({} bytes) exceeds 256 MiB budget", bytes.len()),
        ));
    }
    let session = engine.open_session(Format::Inspect)?;
    let _close_guard = CloseOnDrop(&session);
    let mut req = json!({
        "operation": "inspectBytes",
        "bytes": 0,
        "filename": filename,
    });
    if let Some(max_read) = options.max_read_bytes {
        req["maxReadBytes"] = json!(max_read);
    }
    if let Some(max_reqs) = options.max_range_requests {
        req["maxRangeRequests"] = json!(max_reqs);
    }
    let quick = session.call_json(&req, &[bytes])?;
    drop(_close_guard);

    let mode = options.mode.trim().to_ascii_lowercase();
    if mode != "full" {
        return Ok(normalize_probe_case(quick));
    }
    let detected = quick
        .get("format")
        .and_then(Value::as_str)
        .and_then(Format::from_str_name)
        .filter(|f| !matches!(f, Format::Inspect | Format::Importer));
    let Some(fmt) = detected else {
        return Ok(normalize_probe_case(quick));
    };
    let full = run_inspect_full(engine, fmt, bytes, &options)?;
    Ok(merge_inspect_reports(quick, Some(full)))
}
