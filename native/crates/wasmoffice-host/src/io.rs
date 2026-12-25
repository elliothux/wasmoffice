//! Safe atomic output writing, format verification, and SHA-256 helpers.

use std::ffi::OsString;
use std::fs::{self, File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use sha2::{Digest, Sha256};

use crate::error::HostError;

static TEMP_SEQ: AtomicU64 = AtomicU64::new(1);

const ZIP_EOCD_SIG: &[u8; 4] = b"PK\x05\x06";
const ZIP_EOCD_MIN_LEN: usize = 22;
const ZIP_EOCD_SEARCH_TAIL: usize = 65_557; // 22 + u16::MAX (65535)
const PDF_EOF_SEARCH_TAIL: usize = 1024;
const TEXT_VERIFY_MAX_BYTES: u64 = 256 * 1024 * 1024;

/// Options controlling atomic destination writes.
#[derive(Copy, Clone, Debug, Default, Eq, PartialEq)]
pub struct WriteOptions {
    pub force: bool,
}

fn to_hex_lower(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &b in bytes {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}

/// Compute lowercase hexadecimal SHA-256 digest of `bytes`.
pub fn sha256_hex(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    to_hex_lower(&hasher.finalize())
}

/// Stream-hash a file on disk into lowercase hexadecimal SHA-256.
pub fn sha256_file_hex(path: &Path) -> Result<String, HostError> {
    let mut file = File::open(path).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            HostError::not_found(format!("Failed to open {} for hashing: {e}", path.display()))
        } else {
            HostError::input(
                "hash-read-failed",
                format!("Failed to open {} for hashing: {e}", path.display()),
            )
        }
    })?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 65_536];
    loop {
        let n = file.read(&mut buf).map_err(|e| {
            HostError::input(
                "hash-read-failed",
                format!("Failed to read {} while hashing: {e}", path.display()),
            )
        })?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(to_hex_lower(&hasher.finalize()))
}

/// Resolve a path to a canonical form even when trailing components do not yet exist.
/// Catches symlinked parent directories pointing at the same target directory.
fn resolve_path_preserving_missing(path: &Path) -> Result<PathBuf, HostError> {
    if let Ok(canon) = fs::canonicalize(path) {
        return Ok(canon);
    }
    let abs = if path.is_absolute() {
        path.to_path_buf()
    } else {
        std::env::current_dir()
            .map_err(|e| HostError::output("output-path-error", format!("cwd unavailable: {e}")))?
            .join(path)
    };
    let mut prefix = abs.as_path();
    let mut suffix: Vec<OsString> = Vec::new();
    loop {
        if prefix.exists() || fs::symlink_metadata(prefix).is_ok() {
            // If the deepest existing entry is a symlink to an existing dir/file, canonicalize it.
            if let Ok(canon) = fs::canonicalize(prefix) {
                let mut out = canon;
                for part in suffix.into_iter().rev() {
                    out.push(part);
                }
                return Ok(out);
            }
            // Dangling symlink: resolve its parent and keep the link name.
            if let Some(parent) = prefix.parent() {
                if let Ok(canon_parent) = fs::canonicalize(parent) {
                    let mut out = canon_parent;
                    if let Some(name) = prefix.file_name() {
                        out.push(name);
                    }
                    for part in suffix.into_iter().rev() {
                        out.push(part);
                    }
                    return Ok(out);
                }
            }
        }
        match (prefix.parent(), prefix.file_name()) {
            (Some(parent), Some(name)) => {
                suffix.push(name.to_os_string());
                prefix = parent;
            }
            _ => break,
        }
    }
    // Lexically normalize if nothing on the chain could be canonicalized.
    let mut normalized = PathBuf::new();
    for comp in abs.components() {
        match comp {
            Component::CurDir => {}
            Component::ParentDir => {
                normalized.pop();
            }
            other => normalized.push(other.as_os_str()),
        }
    }
    Ok(normalized)
}

#[cfg(unix)]
fn file_identity(path: &Path) -> Option<(u64, u64)> {
    use std::os::unix::fs::MetadataExt;
    fs::metadata(path).ok().map(|m| (m.dev(), m.ino()))
}

#[cfg(unix)]
fn parent_identity_and_name(path: &Path) -> Option<((u64, u64), OsString)> {
    use std::os::unix::fs::MetadataExt;
    let name = path.file_name()?.to_os_string();
    let parent = path
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    let meta = fs::metadata(parent).ok()?;
    Some(((meta.dev(), meta.ino()), name))
}

#[cfg(not(unix))]
fn file_identity(_path: &Path) -> Option<(u64, u64)> {
    None
}

#[cfg(not(unix))]
fn parent_identity_and_name(_path: &Path) -> Option<((u64, u64), OsString)> {
    None
}

fn resolve_symlink_chain_preserving_missing(path: &Path) -> Result<PathBuf, HostError> {
    let mut current = path.to_path_buf();
    for _ in 0..16 {
        let Ok(meta) = fs::symlink_metadata(&current) else {
            break;
        };
        if !meta.file_type().is_symlink() {
            break;
        }
        let Ok(target) = fs::read_link(&current) else {
            break;
        };
        current = if target.is_absolute() {
            target
        } else {
            current
                .parent()
                .filter(|p| !p.as_os_str().is_empty())
                .unwrap_or_else(|| Path::new("."))
                .join(target)
        };
    }
    resolve_path_preserving_missing(&current)
}

/// Return `true` when `a` and `b` refer to the same file or would create/overwrite the same path.
///
/// Checks direct equality, normalized/canonical paths (including symlink chains and missing
/// trailing components), Unix `(dev, ino)` identity for existing files, and parent directory
/// `(dev, ino)` plus filename for non-existent paths.
pub fn paths_overlap(a: &Path, b: &Path) -> Result<bool, HostError> {
    if a == b {
        return Ok(true);
    }
    let canon_a = resolve_symlink_chain_preserving_missing(a)?;
    let canon_b = resolve_symlink_chain_preserving_missing(b)?;
    if canon_a == canon_b {
        return Ok(true);
    }
    if let (Some(id_a), Some(id_b)) = (file_identity(a), file_identity(b)) {
        if id_a == id_b {
            return Ok(true);
        }
    }
    if let (Some(pa), Some(pb)) = (
        parent_identity_and_name(&canon_a),
        parent_identity_and_name(&canon_b),
    ) {
        if pa == pb {
            return Ok(true);
        }
    }
    Ok(false)
}

/// Validate that `dest` is safe to write without clobbering `input` or an existing file when `!force`.
pub fn check_output_path(
    input: Option<&Path>,
    dest: &Path,
    force: bool,
) -> Result<(), HostError> {
    if dest.as_os_str().is_empty() || dest.file_name().is_none() {
        return Err(HostError::invalid_arg(format!(
            "Output path must refer to a file: \"{}\"",
            dest.display()
        )));
    }
    let dest_meta = fs::symlink_metadata(dest).ok();
    if let Some(meta) = &dest_meta {
        if meta.file_type().is_dir() {
            return Err(HostError::invalid_arg(format!(
                "Output path is a directory: \"{}\"",
                dest.display()
            )));
        }
        if !force {
            return Err(HostError::invalid_arg(format!(
                "Output file already exists (pass --force to overwrite): \"{}\"",
                dest.display()
            )));
        }
    }

    if let Some(input_path) = input {
        if paths_overlap(input_path, dest)? {
            return Err(HostError::invalid_arg(
                "Output path must not overlap with input path",
            ));
        }
    }
    Ok(())
}

fn normalize_format_hint(hint: &str) -> String {
    hint.trim().trim_start_matches('.').to_ascii_lowercase()
}

fn has_valid_zip_eocd(tail: &[u8]) -> bool {
    if tail.len() < ZIP_EOCD_MIN_LEN {
        return false;
    }
    for pos in (0..=tail.len() - ZIP_EOCD_MIN_LEN).rev() {
        if &tail[pos..pos + 4] == ZIP_EOCD_SIG {
            let comment_len = u16::from_le_bytes([tail[pos + 20], tail[pos + 21]]) as usize;
            if pos + ZIP_EOCD_MIN_LEN + comment_len == tail.len() {
                return true;
            }
        }
    }
    false
}

fn has_zip_header(head: &[u8]) -> bool {
    head.len() >= 4
        && (head.starts_with(b"PK\x03\x04")
            || head.starts_with(b"PK\x05\x06")
            || head.starts_with(b"PK\x07\x08"))
}

fn has_pdf_eof(tail: &[u8]) -> bool {
    tail.windows(5).rev().any(|w| w == b"%%EOF")
}

/// Verify structural signature/trailer of serialized output bytes.
pub fn verify_output_bytes(format_hint: &str, bytes: &[u8]) -> Result<(), HostError> {
    if bytes.is_empty() {
        return Err(HostError::output(
            "output-empty",
            format!("Output bytes for \"{format_hint}\" are empty"),
        ));
    }
    let hint = normalize_format_hint(format_hint);
    match hint.as_str() {
        "docx" | "xlsx" | "pptx" | "zip" => {
            if !has_zip_header(bytes) {
                return Err(HostError::output(
                    "output-invalid-zip",
                    format!("Output {hint} is missing ZIP header signature"),
                ));
            }
            let start = bytes.len().saturating_sub(ZIP_EOCD_SEARCH_TAIL);
            if !has_valid_zip_eocd(&bytes[start..]) {
                return Err(HostError::output(
                    "output-invalid-zip",
                    format!("Output {hint} is missing valid ZIP EOCD trailer"),
                ));
            }
        }
        "pdf" => {
            if !bytes.starts_with(b"%PDF-") {
                return Err(HostError::output(
                    "output-invalid-pdf",
                    "Output PDF is missing %PDF- header",
                ));
            }
            let start = bytes.len().saturating_sub(PDF_EOF_SEARCH_TAIL);
            if !has_pdf_eof(&bytes[start..]) {
                return Err(HostError::output(
                    "output-invalid-pdf",
                    "Output PDF is missing %%EOF trailer",
                ));
            }
        }
        "txt" | "html" | "md" | "markdown" | "csv" | "json" => {
            std::str::from_utf8(bytes).map_err(|e| {
                HostError::output(
                    "output-invalid-utf8",
                    format!("Output {hint} is not valid UTF-8: {e}"),
                )
            })?;
        }
        _ => {}
    }
    Ok(())
}

/// Verify structural signature/trailer of a written file without buffering large binaries.
pub(crate) fn verify_output_file(format_hint: &str, path: &Path) -> Result<(), HostError> {
    let mut file = File::open(path).map_err(|e| {
        HostError::output(
            "output-verify-failed",
            format!("Failed to reopen temp output {}: {e}", path.display()),
        )
    })?;
    let len = file
        .metadata()
        .map_err(|e| {
            HostError::output(
                "output-verify-failed",
                format!("Failed to stat temp output {}: {e}", path.display()),
            )
        })?
        .len();
    if len == 0 {
        return Err(HostError::output(
            "output-empty",
            format!("Output file for \"{format_hint}\" is empty"),
        ));
    }
    let hint = normalize_format_hint(format_hint);
    match hint.as_str() {
        "docx" | "xlsx" | "pptx" | "zip" => {
            let mut head = [0u8; 4];
            file.read_exact(&mut head).map_err(|e| {
                HostError::output("output-invalid-zip", format!("Failed reading ZIP header: {e}"))
            })?;
            if !has_zip_header(&head) {
                return Err(HostError::output(
                    "output-invalid-zip",
                    format!("Output {hint} is missing ZIP header signature"),
                ));
            }
            let tail_len = len.min(ZIP_EOCD_SEARCH_TAIL as u64) as usize;
            file.seek(SeekFrom::End(-(tail_len as i64))).map_err(|e| {
                HostError::output("output-invalid-zip", format!("Failed seeking ZIP tail: {e}"))
            })?;
            let mut tail = vec![0u8; tail_len];
            file.read_exact(&mut tail).map_err(|e| {
                HostError::output("output-invalid-zip", format!("Failed reading ZIP tail: {e}"))
            })?;
            if !has_valid_zip_eocd(&tail) {
                return Err(HostError::output(
                    "output-invalid-zip",
                    format!("Output {hint} is missing valid ZIP EOCD trailer"),
                ));
            }
        }
        "pdf" => {
            let mut head = [0u8; 5];
            if len < 5 {
                return Err(HostError::output(
                    "output-invalid-pdf",
                    "Output PDF is too short",
                ));
            }
            file.read_exact(&mut head).map_err(|e| {
                HostError::output("output-invalid-pdf", format!("Failed reading PDF header: {e}"))
            })?;
            if &head != b"%PDF-" {
                return Err(HostError::output(
                    "output-invalid-pdf",
                    "Output PDF is missing %PDF- header",
                ));
            }
            let tail_len = len.min(PDF_EOF_SEARCH_TAIL as u64) as usize;
            file.seek(SeekFrom::End(-(tail_len as i64))).map_err(|e| {
                HostError::output("output-invalid-pdf", format!("Failed seeking PDF tail: {e}"))
            })?;
            let mut tail = vec![0u8; tail_len];
            file.read_exact(&mut tail).map_err(|e| {
                HostError::output("output-invalid-pdf", format!("Failed reading PDF tail: {e}"))
            })?;
            if !has_pdf_eof(&tail) {
                return Err(HostError::output(
                    "output-invalid-pdf",
                    "Output PDF is missing %%EOF trailer",
                ));
            }
        }
        "txt" | "html" | "md" | "markdown" | "csv" | "json" => {
            if len > TEXT_VERIFY_MAX_BYTES {
                return Err(HostError::budget(
                    "limit-exceeded",
                    format!("Text output exceeds verification budget ({len} bytes)"),
                ));
            }
            let mut bytes = Vec::with_capacity(len as usize);
            file.read_to_end(&mut bytes).map_err(|e| {
                HostError::output("output-verify-failed", format!("Failed reading text output: {e}"))
            })?;
            std::str::from_utf8(&bytes).map_err(|e| {
                HostError::output(
                    "output-invalid-utf8",
                    format!("Output {hint} is not valid UTF-8: {e}"),
                )
            })?;
        }
        _ => {}
    }
    Ok(())
}

/// RAII temporary sibling file that is deleted on drop unless committed via rename.
pub(crate) struct TempOutputFile {
    path: PathBuf,
    file: Option<File>,
    committed: bool,
}

impl TempOutputFile {
    pub(crate) fn create_for(dest: &Path) -> Result<Self, HostError> {
        let file_name = dest
            .file_name()
            .and_then(|s| s.to_str())
            .filter(|s| !s.is_empty())
            .unwrap_or("output");
        let parent = dest.parent().filter(|p| !p.as_os_str().is_empty()).unwrap_or_else(|| Path::new("."));
        let pid = std::process::id();

        for _ in 0..32 {
            let seq = TEMP_SEQ.fetch_add(1, Ordering::Relaxed);
            let tmp_name = format!(".{file_name}.wasmoffice.{pid}.{seq}.tmp");
            let tmp_path = parent.join(tmp_name);
            let mut opts = OpenOptions::new();
            opts.write(true).create_new(true);
            #[cfg(unix)]
            {
                use std::os::unix::fs::OpenOptionsExt;
                opts.mode(0o600);
            }
            match opts.open(&tmp_path) {
                Ok(file) => {
                    return Ok(Self {
                        path: tmp_path,
                        file: Some(file),
                        committed: false,
                    });
                }
                Err(e) if e.kind() == std::io::ErrorKind::AlreadyExists => continue,
                Err(e) => {
                    return Err(HostError::output(
                        "output-temp-create-failed",
                        format!("Failed to create temporary file in {}: {e}", parent.display()),
                    ));
                }
            }
        }
        Err(HostError::output(
            "output-temp-create-failed",
            format!("Exhausted attempts creating temp file for {}", dest.display()),
        ))
    }

    pub(crate) fn file_mut(&mut self) -> Result<&mut File, HostError> {
        self.file
            .as_mut()
            .ok_or_else(|| HostError::output("output-closed", "Temporary file already finalized"))
    }

    pub(crate) fn sync_and_close(&mut self) -> Result<(), HostError> {
        if let Some(mut file) = self.file.take() {
            file.flush().map_err(|e| {
                HostError::output(
                    "output-flush-failed",
                    format!("Failed to flush {}: {e}", self.path.display()),
                )
            })?;
            file.sync_all().map_err(|e| {
                HostError::output(
                    "output-sync-failed",
                    format!("Failed to fsync {}: {e}", self.path.display()),
                )
            })?;
        }
        Ok(())
    }

    pub(crate) fn path(&self) -> &Path {
        &self.path
    }

    pub(crate) fn commit(mut self, dest: &Path) -> Result<(), HostError> {
        self.sync_and_close()?;
        fs::rename(&self.path, dest).map_err(|e| {
            HostError::output(
                "output-rename-failed",
                format!(
                    "Failed to atomically move {} to {}: {e}",
                    self.path.display(),
                    dest.display()
                ),
            )
        })?;
        self.committed = true;
        Ok(())
    }
}

impl Drop for TempOutputFile {
    fn drop(&mut self) {
        // Close handle before removing the temp file.
        self.file.take();
        if !self.committed {
            let _ = fs::remove_file(&self.path);
        }
    }
}

/// Validate destination path, verify payload format, write temp sibling, fsync, and rename atomically.
pub fn atomic_write_bytes(
    input: Option<&Path>,
    dest: &Path,
    bytes: &[u8],
    format_hint: &str,
    options: &WriteOptions,
) -> Result<(), HostError> {
    check_output_path(input, dest, options.force)?;
    verify_output_bytes(format_hint, bytes)?;
    let mut tmp = TempOutputFile::create_for(dest)?;
    tmp.file_mut()?.write_all(bytes).map_err(|e| {
        HostError::output(
            "output-write-failed",
            format!("Failed to write {}: {e}", tmp.path().display()),
        )
    })?;
    tmp.commit(dest)
}
