//! External document format import helper reusing `Format::Importer`.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use wasmoffice_sys::WASMOFFICE_INPUT_BYTE_BUDGET;

use crate::error::{CancelToken, HostError};
use crate::session::{Engine, Format, Session};

/// Optional resource bounds forwarded to `importBytes`.
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ImportBudget {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_inflate_bytes: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_objects: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_pixels: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_steps: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub max_output_bytes: Option<u64>,
}

/// Options for importing an external format into an editable OOXML package or PDF preview.
#[derive(Clone, Debug, Default)]
pub struct ImportExternalOptions {
    /// Explicit source format hint (e.g. `"odt"`, `"ods"`, `"odp"`, `"rtf"`, `"hwpx"`, `"eml"`, `"pages"`).
    /// When `None`, the native importer detects the format from content bytes.
    pub format: Option<String>,
    /// Prefer returning an embedded PDF preview when supported (e.g. iWork packages).
    pub prefer_preview: bool,
    /// Optional importer resource budget.
    pub budget: Option<ImportBudget>,
    /// Optional cooperative cancellation token checked before entering the runtime.
    pub cancel: Option<CancelToken>,
}

/// Result returned by [`import_external_bytes`].
#[derive(Clone, Debug, PartialEq)]
pub struct ImportExternalResult {
    pub target_format: String,
    pub template: bool,
    pub preview_only: bool,
    pub preview_available: bool,
    pub package_bytes: Vec<u8>,
    pub preview_pdf_bytes: Option<Vec<u8>>,
    pub diagnostics: Value,
    pub loss_report: Value,
}

struct CloseOnDrop<'a>(&'a Session);

impl Drop for CloseOnDrop<'_> {
    fn drop(&mut self) {
        let _ = self.0.close();
    }
}

/// Convert an external document payload into an OOXML package (or preview PDF) using `Format::Importer`.
pub fn import_external_bytes(
    engine: &Engine,
    bytes: &[u8],
    options: &ImportExternalOptions,
) -> Result<ImportExternalResult, HostError> {
    if let Some(tok) = &options.cancel {
        tok.check()?;
    }
    if bytes.len() > WASMOFFICE_INPUT_BYTE_BUDGET {
        return Err(HostError::budget(
            "limit-exceeded",
            format!("Import input ({} bytes) exceeds 256 MiB budget", bytes.len()),
        ));
    }

    let session = engine.open_session(Format::Importer)?;
    let _close_guard = CloseOnDrop(&session);

    let mut req = json!({
        "operation": "importBytes",
        "bytes": 0,
        "preferPreview": options.prefer_preview,
    });
    if let Some(fmt) = options.format.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        req["format"] = Value::String(fmt.to_string());
    }
    if let Some(budget) = &options.budget {
        req["budget"] = serde_json::to_value(budget).map_err(|e| {
            HostError::internal("request-serialize", format!("Failed to serialize import budget: {e}"))
        })?;
    }

    let (reply, package_bytes) = {
        let mut inner = session.lock_inner()?;
        let reply = inner.call_json(&req, &[bytes])?;
        let pkg = inner.take_required_output(0, "Import package")?;
        (reply, pkg)
    };

    let target_format = reply
        .get("targetFormat")
        .and_then(Value::as_str)
        .unwrap_or("")
        .to_string();
    let template = reply
        .get("template")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let preview_only = reply
        .get("previewOnly")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let preview_available = reply
        .get("previewAvailable")
        .and_then(Value::as_bool)
        .unwrap_or(false);
    let preview_pdf_bytes = if !preview_only && preview_available {
        session.take_output(1)?
    } else {
        None
    };
    let diagnostics = reply.get("diagnostics").cloned().unwrap_or_else(|| json!([]));
    let loss_report = reply.get("lossReport").cloned().unwrap_or_else(|| json!([]));

    session.close()?;

    Ok(ImportExternalResult {
        target_format,
        template,
        preview_only,
        preview_available,
        package_bytes,
        preview_pdf_bytes,
        diagnostics,
        loss_report,
    })
}
