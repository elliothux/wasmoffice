//! Safe 64-bit random-access range readers and `source-range-required` parsing.

use std::fs::File;
use std::path::Path;

use serde_json::Value;

use crate::error::HostError;

/// Maximum single range request allowed by the bridge `RangeInput` buffer (64 MiB).
pub const MAX_SINGLE_RANGE_BYTES: usize = 64 * 1024 * 1024;

/// Random-access byte source backed by a file, buffer, or custom store.
pub trait RangeReader {
    fn len(&self) -> u64;

    fn is_empty(&self) -> bool {
        self.len() == 0
    }

    fn read_at(&mut self, offset: u64, len: usize) -> Result<Vec<u8>, HostError>;
}

/// File-backed range reader using positional reads on Unix (`pread`).
pub struct FileRangeReader {
    file: File,
    len: u64,
}

impl FileRangeReader {
    pub fn open(path: &Path) -> Result<Self, HostError> {
        let file = File::open(path).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                HostError::not_found(format!("Failed to open {}: {e}", path.display()))
            } else {
                HostError::input("open-failed", format!("Failed to open {}: {e}", path.display()))
            }
        })?;
        let meta = file.metadata().map_err(|e| {
            HostError::input("stat-failed", format!("Failed to stat {}: {e}", path.display()))
        })?;
        if !meta.is_file() {
            return Err(HostError::input(
                "invalid-source",
                format!("Source path is not a regular file: {}", path.display()),
            ));
        }
        Ok(Self {
            file,
            len: meta.len(),
        })
    }
}

impl RangeReader for FileRangeReader {
    fn len(&self) -> u64 {
        self.len
    }

    fn read_at(&mut self, offset: u64, len: usize) -> Result<Vec<u8>, HostError> {
        let len_u64 = u64::try_from(len)
            .map_err(|_| HostError::budget("limit-exceeded", "Range length overflows u64"))?;
        if offset > self.len || len_u64 > self.len - offset {
            return Err(HostError::input(
                "truncated-source",
                format!(
                    "Requested range offset={offset} len={len} exceeds source size {}",
                    self.len
                ),
            ));
        }
        if len > MAX_SINGLE_RANGE_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!("Requested range length {len} exceeds 64 MiB limit"),
            ));
        }
        let mut buf = vec![0u8; len];
        if len == 0 {
            return Ok(buf);
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::FileExt;
            self.file.read_exact_at(&mut buf, offset).map_err(|e| {
                HostError::input(
                    "truncated-source",
                    format!("Failed to read range offset={offset} len={len}: {e}"),
                )
            })?;
        }
        #[cfg(not(unix))]
        {
            use std::io::{Read, Seek, SeekFrom};
            self.file.seek(SeekFrom::Start(offset)).map_err(|e| {
                HostError::input(
                    "truncated-source",
                    format!("Failed to seek to offset={offset}: {e}"),
                )
            })?;
            self.file.read_exact(&mut buf).map_err(|e| {
                HostError::input(
                    "truncated-source",
                    format!("Failed to read range offset={offset} len={len}: {e}"),
                )
            })?;
        }
        Ok(buf)
    }
}

/// In-memory `RangeReader` over an owned byte vector.
#[derive(Clone, Debug)]
pub struct BytesRangeReader {
    bytes: Vec<u8>,
}

impl BytesRangeReader {
    pub fn new(bytes: Vec<u8>) -> Self {
        Self { bytes }
    }
}

impl RangeReader for BytesRangeReader {
    fn len(&self) -> u64 {
        self.bytes.len() as u64
    }

    fn read_at(&mut self, offset: u64, len: usize) -> Result<Vec<u8>, HostError> {
        let total = self.bytes.len() as u64;
        let len_u64 = u64::try_from(len)
            .map_err(|_| HostError::budget("limit-exceeded", "Range length overflows u64"))?;
        if offset > total || len_u64 > total - offset {
            return Err(HostError::input(
                "truncated-source",
                format!(
                    "Requested range offset={offset} len={len} exceeds source size {total}"
                ),
            ));
        }
        let start = usize::try_from(offset)
            .map_err(|_| HostError::budget("limit-exceeded", "Range offset overflows usize"))?;
        let end = start
            .checked_add(len)
            .ok_or_else(|| HostError::budget("limit-exceeded", "Range end overflows usize"))?;
        Ok(self.bytes[start..end].to_vec())
    }
}

fn parse_u64_decimal(text: &str, label: &str) -> Result<u64, HostError> {
    if text.is_empty() || !text.bytes().all(|b| b.is_ascii_digit()) {
        return Err(HostError::input(
            "invalid-source",
            format!("Invalid decimal {label}: \"{text}\""),
        ));
    }
    text.parse::<u64>()
        .map_err(|_| HostError::input("invalid-source", format!("{label} overflows u64: \"{text}\"")))
}

/// Parse a bridge `source-range-required` error object into `(offset, length)`.
///
/// Supports both:
/// - `"<offset>:<length>"` in `part` (64-bit safe, used when offset > `i32::MAX`)
/// - length-only decimal `part` paired with non-negative numeric `offset`
pub fn parse_range_required(err: &Value) -> Result<(u64, usize), HostError> {
    let part = err
        .get("part")
        .and_then(Value::as_str)
        .ok_or_else(|| HostError::input("invalid-source", "Missing range error part field"))?;

    let (offset, len_u64) = if let Some((off_str, len_str)) = part.split_once(':') {
        let off = parse_u64_decimal(off_str, "range offset")?;
        let len = parse_u64_decimal(len_str, "range length")?;
        (off, len)
    } else {
        let off_raw = err
            .get("offset")
            .and_then(Value::as_i64)
            .ok_or_else(|| HostError::input("invalid-source", "Missing range error offset field"))?;
        if off_raw < 0 {
            return Err(HostError::input(
                "invalid-source",
                format!("Negative range offset without offset:length part: {off_raw}"),
            ));
        }
        let len = parse_u64_decimal(part, "range length")?;
        (off_raw as u64, len)
    };

    if len_u64 == 0 {
        return Err(HostError::input(
            "invalid-source",
            "Source range length must be positive",
        ));
    }
    if len_u64 > MAX_SINGLE_RANGE_BYTES as u64 {
        return Err(HostError::budget(
            "limit-exceeded",
            format!("Requested source range length {len_u64} exceeds 64 MiB limit"),
        ));
    }
    let len = usize::try_from(len_u64)
        .map_err(|_| HostError::budget("limit-exceeded", "Source range length overflows usize"))?;
    Ok((offset, len))
}
