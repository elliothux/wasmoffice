//! Deterministic `fonts.manifest.json` (v1) pack loading, validation, Pull envelope
//! parsing, and content fingerprinting.

use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File};
use std::io::{Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};

use crate::error::HostError;
use crate::io::sha256_hex;

/// Maximum individual font payload size (64 MiB, matching MoonBit `FontBudget::node_default()`).
pub const MAX_FONT_FILE_BYTES: u64 = 64 * 1024 * 1024;
/// Maximum number of files/faces loaded from a single font pack manifest.
pub const MAX_FONT_COUNT: usize = 256;
/// Maximum total font bytes declared by a single local font pack manifest (256 MiB).
pub const MAX_TOTAL_FONT_BYTES: u64 = 256 * 1024 * 1024;
/// Maximum `fonts.manifest.json` document size (4 MiB).
pub const MAX_FONT_MANIFEST_BYTES: u64 = 4 * 1024 * 1024;
/// Default Pull fetch round cap per commit stage (matching MoonBit `PullCoordinator`).
pub const DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE: usize = 4;

const MAX_MANIFEST_PATH_LEN: usize = 512;
const WOFF2_MAGIC: &[u8; 4] = b"wOF2";

/// A raw font payload ready to register directly via `wasmoffice_add_font`.
#[derive(Clone, Debug)]
pub struct FontSource {
    pub path: PathBuf,
    pub identity: String,
    pub bytes: Vec<u8>,
}

/// Validated file entry inside a v1 `fonts.manifest.json`.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct FontManifestFile {
    pub file_id: String,
    pub file: String,
    pub bytes: u64,
    pub format: String,
    pub file_sha256: String,
    pub sfnt_sha256: Option<String>,
}

/// Verified local font pack backed by a v1 `fonts.manifest.json`.
///
/// Font files are read and SHA-256 verified lazily on Pull requests rather than
/// eagerly loaded into memory.
#[derive(Clone, Debug)]
pub struct FontPackSource {
    pub source_key: String,
    pub kind: String,
    pub trust: Option<String>,
    pub dir: PathBuf,
    pub manifest_json: String,
    pub manifest_sha256: String,
    pub files: BTreeMap<String, FontManifestFile>,
    pub face_count: usize,
}

/// Commit phase reported inside an ABI 20 Pull `pending` envelope.
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub enum FontCommitPhase {
    #[serde(rename = "pre-commit")]
    PreCommit,
    #[serde(rename = "post-commit-view")]
    PostCommitView,
}

impl FontCommitPhase {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::PreCommit => "pre-commit",
            Self::PostCommitView => "post-commit-view",
        }
    }
}

/// Individual resource request item inside an ABI 20 Pull `pending` envelope.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct FontPendingRequestItem {
    #[serde(rename = "requestId")]
    pub request_id: i32,
    #[serde(rename = "operationId")]
    pub operation_id: i32,
    #[serde(rename = "sourceKey")]
    pub source_key: String,
    #[serde(rename = "fileId")]
    pub file_id: String,
    #[serde(rename = "sfntKey", default)]
    pub sfnt_key: Option<String>,
    #[serde(default)]
    pub offset: Option<u64>,
    #[serde(default)]
    pub length: Option<u64>,
    pub stage: String,
}

/// ABI 20 Pull suspension envelope returned as `{"ok":false,"pending":{...}}`.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct FontPendingEnvelope {
    #[serde(rename = "operationId")]
    pub operation_id: i32,
    #[serde(rename = "commitPhase")]
    pub commit_phase: FontCommitPhase,
    #[serde(rename = "catalogEpoch")]
    pub catalog_epoch: i32,
    pub requests: Vec<FontPendingRequestItem>,
}

fn is_lower_hex_64(s: &str) -> bool {
    s.len() == 64 && s.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
}

fn has_url_scheme(raw: &str) -> bool {
    if raw.contains("://") {
        return true;
    }
    let mut bytes = raw.bytes();
    let Some(first) = bytes.next() else {
        return false;
    };
    if !first.is_ascii_alphabetic() {
        return false;
    }
    for b in bytes {
        if b == b':' {
            return true;
        }
        if b == b'/' {
            return false;
        }
        if !(b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.')) {
            return false;
        }
    }
    false
}

/// Validate a manifest-relative font path against traversal, absolute paths, URL schemes,
/// encoded separators, and control characters.
pub fn validate_manifest_rel_path(raw: &str, field: &str) -> Result<String, HostError> {
    if raw.is_empty() || raw.len() > MAX_MANIFEST_PATH_LEN {
        return Err(HostError::input(
            "manifest-invalid-path",
            format!("Invalid path length for {field}"),
        ));
    }
    if raw.starts_with('/') || raw.starts_with('\\') {
        return Err(HostError::input(
            "manifest-invalid-path",
            format!("Absolute path forbidden in {field}"),
        ));
    }
    if has_url_scheme(raw) {
        return Err(HostError::input(
            "manifest-invalid-path",
            format!("URL scheme forbidden in {field}"),
        ));
    }
    for b in raw.bytes() {
        if b < 0x20 || b == 0x7f || matches!(b, b'\\' | b'?' | b'#') {
            return Err(HostError::input(
                "manifest-invalid-path",
                format!("Forbidden character in path {field}"),
            ));
        }
    }
    let lower = raw.to_ascii_lowercase();
    if lower.contains("%2e")
        || lower.contains("%2f")
        || lower.contains("%5c")
        || lower.contains("%00")
    {
        return Err(HostError::input(
            "manifest-invalid-path",
            format!("Encoded path traversal or separator forbidden in {field}"),
        ));
    }
    let mut normalized = Vec::new();
    for seg in raw.split('/') {
        if seg.is_empty() || seg == "." || seg == ".." {
            return Err(HostError::input(
                "manifest-invalid-path",
                format!("Invalid path segment in {field}"),
            ));
        }
        normalized.push(seg);
    }
    Ok(normalized.join("/"))
}

fn forbid_trust_field(obj: &serde_json::Map<String, Value>, ctx: &str) -> Result<(), HostError> {
    if obj.contains_key("trust") || obj.contains_key("trustLevel") {
        return Err(HostError::input(
            "manifest-forbidden-field",
            format!("Manifest field {ctx} must not declare trust level"),
        ));
    }
    Ok(())
}

fn expect_non_empty_str<'a>(
    obj: &'a serde_json::Map<String, Value>,
    key: &str,
) -> Result<&'a str, HostError> {
    obj.get(key)
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| {
            HostError::input(
                "manifest-missing-field",
                format!("Expected non-empty string for \"{key}\""),
            )
        })
}

fn resolve_contained_regular_file(root: &Path, rel_path: &str) -> Result<PathBuf, HostError> {
    let mut candidate = root.to_path_buf();
    for seg in rel_path.split('/') {
        candidate.push(seg);
        let meta = fs::symlink_metadata(&candidate).map_err(|e| {
            if e.kind() == std::io::ErrorKind::NotFound {
                HostError::not_found(format!("Font pack file not found: {rel_path}"))
            } else {
                HostError::input(
                    "font-read",
                    format!("Failed to stat font pack entry {rel_path}: {e}"),
                )
            }
        })?;
        if meta.file_type().is_symlink() {
            return Err(HostError::input(
                "manifest-invalid-path",
                format!("Symlink forbidden inside font pack path: {rel_path}"),
            ));
        }
    }
    let canonical = fs::canonicalize(&candidate).map_err(|e| {
        HostError::input(
            "font-read",
            format!("Failed to resolve font pack entry {rel_path}: {e}"),
        )
    })?;
    if !canonical.starts_with(root) {
        return Err(HostError::input(
            "manifest-invalid-path",
            format!("Font pack entry escapes root directory: {rel_path}"),
        ));
    }
    let meta = fs::metadata(&canonical).map_err(|e| {
        HostError::input(
            "font-read",
            format!("Failed to stat font pack file {rel_path}: {e}"),
        )
    })?;
    if !meta.is_file() {
        return Err(HostError::input(
            "manifest-invalid-path",
            format!("Font pack entry is not a regular file: {rel_path}"),
        ));
    }
    Ok(canonical)
}

fn read_bounded_file(path: &Path, max_bytes: u64, label: &str) -> Result<Vec<u8>, HostError> {
    let file = File::open(path).map_err(|e| {
        HostError::input("font-read", format!("Failed to open {label}: {e}"))
    })?;
    let meta = file.metadata().map_err(|e| {
        HostError::input("font-read", format!("Failed to stat {label}: {e}"))
    })?;
    if meta.len() > max_bytes {
        return Err(HostError::budget(
            "limit-exceeded",
            format!("{label} ({} bytes) exceeds {max_bytes}-byte limit", meta.len()),
        ));
    }
    let mut buf = Vec::with_capacity(meta.len() as usize);
    file.take(max_bytes.saturating_add(1))
        .read_to_end(&mut buf)
        .map_err(|e| HostError::input("font-read", format!("Failed to read {label}: {e}")))?;
    if buf.len() as u64 > max_bytes {
        return Err(HostError::budget(
            "limit-exceeded",
            format!("{label} exceeds {max_bytes}-byte limit"),
        ));
    }
    Ok(buf)
}

/// Check whether a raw font payload starts with the WOFF2 magic header.
pub fn has_woff2_magic(bytes: &[u8]) -> bool {
    bytes.len() >= 4 && &bytes[..4] == WOFF2_MAGIC
}

/// Parse and validate a v1 `fonts.manifest.json` from `dir` without eagerly reading font bytes.
pub fn load_font_pack(
    dir: &Path,
    source_key: Option<&str>,
    kind: &str,
    trust: Option<&str>,
) -> Result<FontPackSource, HostError> {
    let canonical_root = fs::canonicalize(dir).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            HostError::not_found(format!("Font pack directory not found: {}", dir.display()))
        } else {
            HostError::input(
                "font-pack-read",
                format!("Failed to access font pack {}: {e}", dir.display()),
            )
        }
    })?;
    let root_meta = fs::metadata(&canonical_root).map_err(|e| {
        HostError::input(
            "font-pack-read",
            format!("Failed to stat font pack {}: {e}", dir.display()),
        )
    })?;
    if !root_meta.is_dir() {
        return Err(HostError::input(
            "font-pack-read",
            format!("Font pack path is not a directory: {}", dir.display()),
        ));
    }

    let manifest_path = resolve_contained_regular_file(&canonical_root, "fonts.manifest.json")?;
    let manifest_bytes =
        read_bounded_file(&manifest_path, MAX_FONT_MANIFEST_BYTES, "fonts.manifest.json")?;
    let manifest_json = String::from_utf8(manifest_bytes).map_err(|e| {
        HostError::invalid_utf8(format!("fonts.manifest.json is not valid UTF-8: {e}"))
    })?;
    let manifest_sha256 = sha256_hex(manifest_json.as_bytes());
    let parsed: Value = serde_json::from_str(&manifest_json).map_err(|e| {
        HostError::input(
            "manifest-invalid-json",
            format!("Failed to parse fonts.manifest.json: {e}"),
        )
    })?;
    let root = parsed.as_object().ok_or_else(|| {
        HostError::input("manifest-invalid-type", "fonts.manifest.json root must be an object")
    })?;
    forbid_trust_field(root, "root")?;

    let schema_version = root
        .get("schemaVersion")
        .and_then(Value::as_i64)
        .ok_or_else(|| {
            HostError::input("manifest-missing-field", "Expected integer schemaVersion")
        })?;
    if schema_version != 1 {
        return Err(HostError::input(
            "manifest-unsupported-version",
            format!("Unsupported fonts.manifest.json schemaVersion: {schema_version}"),
        ));
    }

    let pack_id = expect_non_empty_str(root, "packId")?;
    let _version = expect_non_empty_str(root, "version")?;
    if let Some(notice) = root.get("noticeFile").and_then(Value::as_str) {
        if !notice.is_empty() {
            validate_manifest_rel_path(notice, "noticeFile")?;
        }
    }

    let raw_files = root
        .get("files")
        .and_then(Value::as_array)
        .ok_or_else(|| HostError::input("manifest-missing-field", "Expected array for files"))?;
    if raw_files.len() > MAX_FONT_COUNT {
        return Err(HostError::budget(
            "manifest-oversized",
            format!("Font pack declares {} files (max {MAX_FONT_COUNT})", raw_files.len()),
        ));
    }

    let mut files = BTreeMap::new();
    let mut seen_paths = BTreeSet::new();
    let mut total_bytes: u64 = 0;

    for item in raw_files {
        let obj = item.as_object().ok_or_else(|| {
            HostError::input("manifest-invalid-type", "Expected object entry in files[]")
        })?;
        forbid_trust_field(obj, "files[]")?;
        let file_id = expect_non_empty_str(obj, "fileId")?;
        if files.contains_key(file_id) {
            return Err(HostError::input(
                "manifest-duplicate-file-id",
                format!("Duplicate fileId: {file_id}"),
            ));
        }
        let rel = validate_manifest_rel_path(expect_non_empty_str(obj, "file")?, "file")?;
        if !seen_paths.insert(rel.clone()) {
            return Err(HostError::input(
                "manifest-duplicate-path",
                format!("Duplicate file path: {rel}"),
            ));
        }
        let bytes = obj
            .get("bytes")
            .and_then(Value::as_u64)
            .filter(|&n| n > 0)
            .ok_or_else(|| {
                HostError::input(
                    "manifest-invalid-bytes",
                    format!("File bytes must be > 0 for {file_id}"),
                )
            })?;
        if bytes > MAX_FONT_FILE_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!("File {file_id} ({bytes} bytes) exceeds 64 MiB limit"),
            ));
        }
        total_bytes = total_bytes.saturating_add(bytes);
        if total_bytes > MAX_TOTAL_FONT_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!("Font pack declared bytes exceed {MAX_TOTAL_FONT_BYTES}-byte limit"),
            ));
        }
        let format = expect_non_empty_str(obj, "format")?.to_ascii_lowercase();
        if !matches!(format.as_str(), "ttf" | "otf" | "ttc" | "otc" | "woff2") {
            return Err(HostError::input(
                "manifest-invalid-format",
                format!("Unsupported font file format \"{format}\" for {file_id}"),
            ));
        }
        let file_sha256 = expect_non_empty_str(obj, "fileSha256")?;
        if !is_lower_hex_64(file_sha256) {
            return Err(HostError::input(
                "manifest-invalid-sha256",
                format!("Invalid fileSha256 for {file_id}"),
            ));
        }
        let sfnt_sha256 = match obj.get("sfntSha256").and_then(Value::as_str) {
            None | Some("") => None,
            Some(h) if is_lower_hex_64(h) => Some(h.to_string()),
            Some(_) => {
                return Err(HostError::input(
                    "manifest-invalid-sha256",
                    format!("Invalid sfntSha256 for {file_id}"),
                ));
            }
        };
        files.insert(
            file_id.to_string(),
            FontManifestFile {
                file_id: file_id.to_string(),
                file: rel,
                bytes,
                format,
                file_sha256: file_sha256.to_string(),
                sfnt_sha256,
            },
        );
    }

    let raw_faces = root
        .get("faces")
        .and_then(Value::as_array)
        .ok_or_else(|| HostError::input("manifest-missing-field", "Expected array for faces"))?;
    if raw_faces.len() > MAX_FONT_COUNT {
        return Err(HostError::budget(
            "manifest-too-many-faces",
            format!("Font pack declares {} faces (max {MAX_FONT_COUNT})", raw_faces.len()),
        ));
    }
    let mut seen_face_ids = BTreeSet::new();
    for item in raw_faces {
        let obj = item.as_object().ok_or_else(|| {
            HostError::input("manifest-invalid-type", "Expected object entry in faces[]")
        })?;
        forbid_trust_field(obj, "faces[]")?;
        let face_id = expect_non_empty_str(obj, "faceId")?;
        if !seen_face_ids.insert(face_id.to_string()) {
            return Err(HostError::input(
                "manifest-duplicate-face-id",
                format!("Duplicate faceId: {face_id}"),
            ));
        }
        let file_id = expect_non_empty_str(obj, "fileId")?;
        if !files.contains_key(file_id) {
            return Err(HostError::input(
                "manifest-unknown-file-id",
                format!("Face {face_id} references unknown fileId: {file_id}"),
            ));
        }
    }

    let resolved_key = source_key.unwrap_or(pack_id).trim();
    if resolved_key.is_empty() {
        return Err(HostError::invalid_arg("Font sourceKey must be non-empty"));
    }

    Ok(FontPackSource {
        source_key: resolved_key.to_string(),
        kind: kind.to_string(),
        trust: trust.map(ToOwned::to_owned),
        dir: canonical_root,
        manifest_json,
        manifest_sha256,
        files,
        face_count: raw_faces.len(),
    })
}

impl FontPackSource {
    /// Read and SHA-256 verify the full font file for `file_id`.
    pub fn read_file(&self, file_id: &str) -> Result<Vec<u8>, HostError> {
        let entry = self.files.get(file_id).ok_or_else(|| {
            HostError::not_found(format!(
                "Font fileId \"{file_id}\" not in pack \"{}\"",
                self.source_key
            ))
        })?;
        if entry.format == "woff2" {
            return Err(HostError::input(
                "woff2-decoder-unavailable",
                format!("WOFF2 decoder unavailable for \"{file_id}\""),
            ));
        }
        let path = resolve_contained_regular_file(&self.dir, &entry.file)?;
        let bytes = read_bounded_file(&path, MAX_FONT_FILE_BYTES, &entry.file)?;
        if bytes.len() as u64 != entry.bytes {
            return Err(HostError::input(
                "font-size-mismatch",
                format!(
                    "Font \"{file_id}\" byte length mismatch: expected {}, got {}",
                    entry.bytes,
                    bytes.len()
                ),
            ));
        }
        let digest = sha256_hex(&bytes);
        if digest != entry.file_sha256 {
            return Err(HostError::input(
                "font-sha256-mismatch",
                format!("Font \"{file_id}\" SHA-256 mismatch"),
            ));
        }
        if has_woff2_magic(&bytes) {
            return Err(HostError::input(
                "woff2-decoder-unavailable",
                format!("WOFF2 decoder unavailable for \"{file_id}\""),
            ));
        }
        Ok(bytes)
    }

    /// Read a bounded byte slice from the font file for `file_id`.
    pub fn read_range(&self, file_id: &str, offset: u64, length: u64) -> Result<Vec<u8>, HostError> {
        let entry = self.files.get(file_id).ok_or_else(|| {
            HostError::not_found(format!(
                "Font fileId \"{file_id}\" not in pack \"{}\"",
                self.source_key
            ))
        })?;
        if entry.format == "woff2" {
            return Err(HostError::input(
                "woff2-decoder-unavailable",
                format!("WOFF2 decoder unavailable for \"{file_id}\""),
            ));
        }
        let end = offset.checked_add(length).ok_or_else(|| {
            HostError::invalid_arg(format!("Font range overflows u64 for \"{file_id}\""))
        })?;
        if end > entry.bytes {
            return Err(HostError::input(
                "font-range-oob",
                format!(
                    "Font range {offset}+{length} exceeds {} bytes for \"{file_id}\"",
                    entry.bytes
                ),
            ));
        }
        if length > MAX_FONT_FILE_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!("Font range {length} exceeds 64 MiB limit for \"{file_id}\""),
            ));
        }
        let path = resolve_contained_regular_file(&self.dir, &entry.file)?;
        let mut file = File::open(&path).map_err(|e| {
            HostError::input("font-read", format!("Failed to open {}: {e}", entry.file))
        })?;
        file.seek(SeekFrom::Start(offset)).map_err(|e| {
            HostError::input("font-read", format!("Failed to seek {}: {e}", entry.file))
        })?;
        let mut buf = vec![0u8; length as usize];
        file.read_exact(&mut buf).map_err(|e| {
            HostError::input("font-read", format!("Failed to read range in {}: {e}", entry.file))
        })?;
        if has_woff2_magic(&buf) {
            return Err(HostError::input(
                "woff2-decoder-unavailable",
                format!("WOFF2 decoder unavailable for \"{file_id}\""),
            ));
        }
        Ok(buf)
    }

    /// Deterministic SHA-256 fingerprint over this pack's source key, manifest, and file hashes.
    pub fn fingerprint(&self) -> String {
        let mut hasher = Sha256::new();
        hasher.update(self.source_key.as_bytes());
        hasher.update(b":");
        hasher.update(self.manifest_sha256.as_bytes());
        hasher.update(b"\n");
        for (file_id, file) in &self.files {
            hasher.update(file_id.as_bytes());
            hasher.update(b":");
            hasher.update(file.file_sha256.as_bytes());
            hasher.update(b"\n");
        }
        hex_lower(&hasher.finalize())
    }
}

/// Parse an ABI 20 Pull `{"ok":false,"pending":{...}}` response object when present.
pub fn parse_pending_envelope(parsed: &Value) -> Result<Option<FontPendingEnvelope>, HostError> {
    if parsed.get("ok").and_then(Value::as_bool) != Some(false) {
        return Ok(None);
    }
    let Some(pending_val) = parsed.get("pending") else {
        return Ok(None);
    };
    let envelope: FontPendingEnvelope = serde_json::from_value(pending_val.clone()).map_err(|e| {
        HostError::internal(
            "invalid-pending-envelope",
            format!("Invalid ABI 20 font pending envelope: {e}"),
        )
    })?;
    Ok(Some(envelope))
}

/// Deterministic SHA-256 fingerprint for an optional loaded font pack.
pub fn font_pack_fingerprint(pack: Option<&FontPackSource>) -> String {
    match pack {
        Some(p) => p.fingerprint(),
        None => sha256_hex(b""),
    }
}

/// Deterministic SHA-256 fingerprint over sorted `(identity, sha256(bytes))` entries.
pub fn font_fingerprint(fonts: &[FontSource]) -> String {
    let mut entries: Vec<(&str, String)> = fonts
        .iter()
        .map(|f| (f.identity.as_str(), sha256_hex(&f.bytes)))
        .collect();
    entries.sort_by(|a, b| a.0.cmp(b.0).then_with(|| a.1.cmp(&b.1)));
    let mut hasher = Sha256::new();
    for (id, digest) in entries {
        hasher.update(id.as_bytes());
        hasher.update(b":");
        hasher.update(digest.as_bytes());
        hasher.update(b"\n");
    }
    hex_lower(&hasher.finalize())
}

fn hex_lower(digest: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(digest.len() * 2);
    for &b in digest {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}
