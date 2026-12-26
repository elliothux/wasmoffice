//! Document open, byte save, and locked atomic streaming save methods for `Session`.

use std::fs;
use std::io::Write;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};

use serde_json::{json, Value};
use wasmoffice_sys::WASMOFFICE_INPUT_BYTE_BUDGET;

use crate::error::HostError;
use crate::io::{
    atomic_write_bytes, check_output_path, verify_output_file, TempOutputFile, WriteOptions,
};
use crate::range::RangeReader;
use crate::session::{Format, OpenSessionOptions, Session, SessionInner};

static SEED_COUNTER: AtomicU64 = AtomicU64::new(1);

impl Session {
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
                format!("Input bytes ({}) exceed 256 MiB budget", bytes.len()),
            ));
        }
        if !options.profile.is_empty() {
            self.set_profile(options.profile.clone())?;
        }
        let result = match self.format() {
            Format::Inspect => {
                return Err(HostError::invalid_arg(
                    "Use inspect_bytes/inspect_path for Inspect sessions",
                ));
            }
            Format::Importer => {
                return Err(HostError::invalid_arg(
                    "Use import_external_bytes for Importer sessions",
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
        if let Ok(mut inner) = self.lock_inner() {
            inner.bump_generation_after_open();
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
                HostError::input(
                    "open-failed",
                    format!("Failed to stat {}: {e}", path.display()),
                )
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
            HostError::input(
                "open-failed",
                format!("Failed to read {}: {e}", path.display()),
            )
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

    /// Serialize the current document state and consume the output slot atomically under the session lock.
    pub fn save_bytes(&self, revision: i64) -> Result<Vec<u8>, HostError> {
        self.lock_inner()?.save_bytes(self.format(), revision)
    }

    /// Stream-save the current document to `dest` atomically, holding the session lock
    /// across the entire begin/pull/take_output/cancel lifecycle so cloned `Session` handles
    /// cannot interleave and corrupt output slots. Falls back to `save_bytes` only when the
    /// format explicitly requires the byte entry (e.g. encrypted DOCX or non-ranged PDF).
    pub fn save_stream_to_path(
        &self,
        dest: &Path,
        revision: i64,
        mut source_reader: Option<&mut dyn RangeReader>,
        options: &WriteOptions,
    ) -> Result<(), HostError> {
        check_output_path(None, dest, options.force)?;
        let format = self.format();
        let (begin_req, pull_op, cancel_op) = match format {
            Format::Inspect | Format::Importer => {
                return Err(HostError::invalid_arg(format!(
                    "{} session cannot be saved",
                    format.as_str()
                )));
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

        let mut inner = self.lock_inner()?;
        let begin_res =
            inner.call_maybe_ranged(format, &begin_req, &[], source_reader.as_deref_mut(), None);
        if let Err(err) = begin_res {
            let can_fallback = (format == Format::Pdf && err.code == "invalid-operation")
                || (format == Format::Docx && err.code == "unsupported-package");
            if can_fallback {
                let bytes = inner.save_bytes(format, revision)?;
                drop(inner);
                return atomic_write_bytes(None, dest, &bytes, format.as_str(), options);
            }
            return Err(err);
        }

        let stream_res = (|| -> Result<(TempOutputFile, u64), HostError> {
            let mut tmp = TempOutputFile::create_for(dest)?;
            let pull_req = json!({ "operation": pull_op });
            let mut written_bytes: u64 = 0;
            loop {
                let piece = inner.call_maybe_ranged(
                    format,
                    &pull_req,
                    &[],
                    source_reader.as_deref_mut(),
                    None,
                )?;
                if piece.get("host").and_then(Value::as_bool) == Some(true) {
                    return Err(HostError::input(
                        "unsupported-external-media",
                        "Streaming save requested unsupported external host media span",
                    ));
                }
                let slot = SessionInner::extract_output_slot(&piece, "bytes", "Stream chunk")?;
                let chunk = inner.take_required_output(slot, "Stream chunk")?;
                if !chunk.is_empty() {
                    if let Some(chunk_offset) = parse_optional_u64(piece.get("offset"))? {
                        if chunk_offset != written_bytes {
                            return Err(HostError::internal(
                                "stream-offset-mismatch",
                                format!(
                                    "Stream chunk offset mismatch: expected {written_bytes}, got {chunk_offset}"
                                ),
                            ));
                        }
                    }
                    tmp.file_mut()?.write_all(&chunk).map_err(|e| {
                        HostError::output(
                            "output-write-failed",
                            format!(
                                "Failed writing streamed chunk to {}: {e}",
                                tmp.path().display()
                            ),
                        )
                    })?;
                    written_bytes = written_bytes
                        .checked_add(chunk.len() as u64)
                        .ok_or_else(|| {
                            HostError::output(
                                "output-overflow",
                                "Streamed output length overflows u64",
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
                    if let Some(expected_total) = parse_optional_u64(piece.get("total"))? {
                        if written_bytes != expected_total {
                            return Err(HostError::internal(
                                "stream-length-mismatch",
                                format!(
                                    "Streamed byte length mismatch: expected {expected_total}, wrote {written_bytes}"
                                ),
                            ));
                        }
                    }
                    break;
                }
            }
            Ok((tmp, written_bytes))
        })();

        let (mut tmp, written_bytes) = match stream_res {
            Ok(pair) => {
                drop(inner);
                pair
            }
            Err(err) => {
                let _ = inner.call_json(&json!({ "operation": cancel_op }), &[]);
                return Err(err);
            }
        };

        tmp.sync_and_close()?;
        let actual_len = fs::metadata(tmp.path())
            .map_err(|e| {
                HostError::output(
                    "output-verify-failed",
                    format!("Failed to stat temp output {}: {e}", tmp.path().display()),
                )
            })?
            .len();
        if actual_len != written_bytes {
            return Err(HostError::internal(
                "stream-length-mismatch",
                format!(
                    "Streamed file length mismatch: expected {written_bytes}, found {actual_len}"
                ),
            ));
        }
        verify_output_file(format.as_str(), tmp.path())?;
        tmp.commit(dest)
    }
}

fn parse_optional_u64(val: Option<&Value>) -> Result<Option<u64>, HostError> {
    match val {
        None | Some(Value::Null) => Ok(None),
        Some(Value::Number(n)) => n.as_u64().map(Some).ok_or_else(|| {
            HostError::internal("invalid-stream-number", format!("Invalid stream integer: {n}"))
        }),
        Some(Value::String(s)) => s.parse::<u64>().map(Some).map_err(|_| {
            HostError::internal(
                "invalid-stream-number",
                format!("Invalid stream integer: \"{s}\""),
            )
        }),
        Some(other) => Err(HostError::internal(
            "invalid-stream-number",
            format!("Invalid stream integer value: {other}"),
        )),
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
