//! Durable transaction journal with strict integrity and toolchain pinning.

use std::fs;
use std::path::Path;

use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::error::HostError;
use crate::io::{atomic_write_bytes, WriteOptions};

/// Current transaction journal schema identifier.
pub const JOURNAL_SCHEMA: &str = "wasmoffice.transaction.v1";

/// Persisted transaction record used for deterministic batch commit/replay verification.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TransactionJournal {
    pub schema: String,
    pub source_sha256: String,
    pub abi_version: i32,
    pub sdk_version: String,
    pub font_fingerprint: String,
    pub format: String,
    pub batch: Value,
    pub status: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub committed_revision: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub output_sha256: Option<String>,
}

impl TransactionJournal {
    /// Atomically persist this journal as UTF-8 JSON, honoring the explicit overwrite policy.
    pub fn write_atomic(&self, path: &Path, force: bool) -> Result<(), HostError> {
        let json = serde_json::to_vec_pretty(self).map_err(|e| {
            HostError::internal("journal-serialize", format!("Failed to serialize journal: {e}"))
        })?;
        atomic_write_bytes(None, path, &json, "json", &WriteOptions { force })
    }

    /// Load a journal from disk and reject any mismatch against expected identity fields.
    pub fn load_and_verify(
        path: &Path,
        expected_source_sha256: &str,
        expected_abi_version: i32,
        expected_sdk_version: &str,
        expected_font_fingerprint: &str,
        expected_format: &str,
    ) -> Result<Self, HostError> {
        let raw = fs::read(path).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                HostError::not_found(format!("Journal not found: {}", path.display()))
            } else {
                HostError::input(
                    "journal-read",
                    format!("Failed to read journal {}: {e}", path.display()),
                )
            }
        })?;
        let text = std::str::from_utf8(&raw).map_err(|e| {
            HostError::invalid_utf8(format!("Journal {} is not valid UTF-8: {e}", path.display()))
        })?;
        let journal: Self = serde_json::from_str(text).map_err(|e| {
            HostError::input(
                "journal-parse",
                format!("Failed to parse journal {}: {e}", path.display()),
            )
        })?;
        if journal.schema != JOURNAL_SCHEMA {
            return Err(HostError::input(
                "journal-mismatch",
                format!(
                    "Journal schema mismatch: expected \"{JOURNAL_SCHEMA}\", got \"{}\"",
                    journal.schema
                ),
            ));
        }
        if journal.source_sha256 != expected_source_sha256 {
            return Err(HostError::input(
                "journal-mismatch",
                format!(
                    "Journal source_sha256 mismatch: expected \"{expected_source_sha256}\", got \"{}\"",
                    journal.source_sha256
                ),
            ));
        }
        if journal.abi_version != expected_abi_version {
            return Err(HostError::input(
                "journal-mismatch",
                format!(
                    "Journal abi_version mismatch: expected {expected_abi_version}, got {}",
                    journal.abi_version
                ),
            ));
        }
        if journal.sdk_version != expected_sdk_version {
            return Err(HostError::input(
                "journal-mismatch",
                format!(
                    "Journal sdk_version mismatch: expected \"{expected_sdk_version}\", got \"{}\"",
                    journal.sdk_version
                ),
            ));
        }
        if journal.font_fingerprint != expected_font_fingerprint {
            return Err(HostError::input(
                "journal-mismatch",
                format!(
                    "Journal font_fingerprint mismatch: expected \"{expected_font_fingerprint}\", got \"{}\"",
                    journal.font_fingerprint
                ),
            ));
        }
        if journal.format != expected_format {
            return Err(HostError::input(
                "journal-mismatch",
                format!(
                    "Journal format mismatch: expected \"{expected_format}\", got \"{}\"",
                    journal.format
                ),
            ));
        }
        Ok(journal)
    }
}
