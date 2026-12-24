//! Deterministic font directory loading, profile mapping, and fingerprinting.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};

use sha2::{Digest, Sha256};

use crate::error::HostError;
use crate::io::sha256_hex;

/// Maximum individual font payload size (32 MiB, matching `packages/wasm/src/assets-config.ts`).
pub const MAX_FONT_FILE_BYTES: u64 = 32 * 1024 * 1024;
/// Maximum number of fonts loaded from a single font directory.
pub const MAX_FONT_COUNT: usize = 64;
/// Maximum total font bytes loaded from a single font directory (64 MiB).
pub const MAX_TOTAL_FONT_BYTES: u64 = 64 * 1024 * 1024;

/// A loaded font file ready to register with a session via `wasmoffice_add_font`.
#[derive(Clone, Debug)]
pub struct FontSource {
    pub path: PathBuf,
    pub identity: String,
    pub bytes: Vec<u8>,
}

fn is_font_extension(ext: &str) -> bool {
    matches!(
        ext.to_ascii_lowercase().as_str(),
        "ttf" | "otf" | "ttc" | "woff" | "woff2"
    )
}

fn bundled_identity_and_profile(filename: &str, profile: &mut BTreeMap<String, String>) -> Option<&'static str> {
    match filename {
        "LiberationSans-Regular.ttf" => {
            let id = "preview-sans";
            profile.insert("*".into(), id.into());
            profile.insert("Liberation Sans".into(), id.into());
            profile.insert("default".into(), id.into());
            profile.insert("sans".into(), id.into());
            profile.insert("regular".into(), id.into());
            Some(id)
        }
        "LiberationSans-Bold.ttf" => {
            let id = "preview-bold";
            profile.insert("*|bold".into(), id.into());
            profile.insert("Liberation Sans|bold".into(), id.into());
            profile.insert("bold".into(), id.into());
            Some(id)
        }
        "LiberationSans-Italic.ttf" => {
            let id = "preview-italic";
            profile.insert("*|italic".into(), id.into());
            profile.insert("Liberation Sans|italic".into(), id.into());
            profile.insert("italic".into(), id.into());
            Some(id)
        }
        "LiberationSans-BoldItalic.ttf" => {
            let id = "preview-bold-italic";
            profile.insert("*|bold|italic".into(), id.into());
            profile.insert("Liberation Sans|bold|italic".into(), id.into());
            profile.insert("boldItalic".into(), id.into());
            Some(id)
        }
        "NotoSansSC-Regular.ttf" => {
            let id = "preview-cjk";
            profile.insert("Noto Sans SC".into(), id.into());
            profile.insert("cjk".into(), id.into());
            Some(id)
        }
        "DejaVuMathTeXGyre.ttf" => {
            let id = "preview-math";
            profile.insert("Cambria Math".into(), id.into());
            profile.insert("Cambria Math|bold".into(), id.into());
            profile.insert("Cambria Math|italic".into(), id.into());
            profile.insert("Cambria Math|bold|italic".into(), id.into());
            profile.insert("DejaVu Math TeX Gyre".into(), id.into());
            profile.insert("math".into(), id.into());
            Some(id)
        }
        _ => None,
    }
}

fn insert_custom_font_profile(stem: &str, identity: &str, profile: &mut BTreeMap<String, String>) {
    profile.entry(stem.to_string()).or_insert_with(|| identity.to_string());
    if let Some((family, style)) = stem.rsplit_once('-') {
        if !family.is_empty() {
            match style {
                "Regular" => {
                    profile.entry(family.to_string()).or_insert_with(|| identity.to_string());
                    profile.entry("*".into()).or_insert_with(|| identity.to_string());
                    profile.entry("default".into()).or_insert_with(|| identity.to_string());
                    profile.entry("regular".into()).or_insert_with(|| identity.to_string());
                }
                "Bold" => {
                    profile
                        .entry(format!("{family}|bold"))
                        .or_insert_with(|| identity.to_string());
                    profile.entry("*|bold".into()).or_insert_with(|| identity.to_string());
                    profile.entry("bold".into()).or_insert_with(|| identity.to_string());
                }
                "Italic" => {
                    profile
                        .entry(format!("{family}|italic"))
                        .or_insert_with(|| identity.to_string());
                    profile.entry("*|italic".into()).or_insert_with(|| identity.to_string());
                    profile.entry("italic".into()).or_insert_with(|| identity.to_string());
                }
                "BoldItalic" => {
                    profile
                        .entry(format!("{family}|bold|italic"))
                        .or_insert_with(|| identity.to_string());
                    profile
                        .entry("*|bold|italic".into())
                        .or_insert_with(|| identity.to_string());
                    profile.entry("boldItalic".into()).or_insert_with(|| identity.to_string());
                }
                _ => {}
            }
        }
    }
}

/// Load supported font files from `dir` in deterministic filename order and synthesize a profile map.
pub fn load_font_dir(dir: &Path) -> Result<(Vec<FontSource>, BTreeMap<String, String>), HostError> {
    let entries = fs::read_dir(dir).map_err(|e| {
        if e.kind() == std::io::ErrorKind::NotFound {
            HostError::not_found(format!("Font directory not found: {}", dir.display()))
        } else {
            HostError::input(
                "font-dir-read",
                format!("Failed to read font directory {}: {e}", dir.display()),
            )
        }
    })?;

    let mut paths: Vec<(String, PathBuf)> = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|e| {
            HostError::input(
                "font-dir-read",
                format!("Failed reading entry in {}: {e}", dir.display()),
            )
        })?;
        let path = entry.path();
        let meta = match fs::metadata(&path) {
            Ok(m) if m.is_file() => m,
            _ => continue,
        };
        let ext = path.extension().and_then(|s| s.to_str()).unwrap_or("");
        if !is_font_extension(ext) {
            continue;
        }
        let name = path
            .file_name()
            .and_then(|s| s.to_str())
            .ok_or_else(|| {
                HostError::invalid_utf8(format!("Non-UTF-8 font filename in {}", dir.display()))
            })?
            .to_string();
        if meta.len() > MAX_FONT_FILE_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!(
                    "Font file \"{name}\" ({} bytes) exceeds 32 MiB limit",
                    meta.len()
                ),
            ));
        }
        paths.push((name, path));
    }
    paths.sort_by(|a, b| a.0.cmp(&b.0));

    if paths.len() > MAX_FONT_COUNT {
        return Err(HostError::budget(
            "limit-exceeded",
            format!(
                "Font directory {} contains {} fonts (max {MAX_FONT_COUNT})",
                dir.display(),
                paths.len()
            ),
        ));
    }

    let mut fonts = Vec::with_capacity(paths.len());
    let mut profile = BTreeMap::new();
    let mut total_bytes: u64 = 0;

    for (name, path) in paths {
        let bytes = fs::read(&path).map_err(|e| {
            HostError::input(
                "font-read",
                format!("Failed to read font {}: {e}", path.display()),
            )
        })?;
        let len = bytes.len() as u64;
        if len > MAX_FONT_FILE_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!("Font file \"{name}\" ({len} bytes) exceeds 32 MiB limit"),
            ));
        }
        total_bytes = total_bytes.saturating_add(len);
        if total_bytes > MAX_TOTAL_FONT_BYTES {
            return Err(HostError::budget(
                "limit-exceeded",
                format!("Total font bytes exceed 64 MiB limit in {}", dir.display()),
            ));
        }
        let stem = path
            .file_stem()
            .and_then(|s| s.to_str())
            .unwrap_or(&name);
        let identity = if let Some(bundled_id) = bundled_identity_and_profile(&name, &mut profile) {
            // Also expose exact filename stem pointing to the registered identity.
            profile
                .entry(stem.to_string())
                .or_insert_with(|| bundled_id.to_string());
            bundled_id.to_string()
        } else {
            let id = stem.to_string();
            insert_custom_font_profile(stem, &id, &mut profile);
            id
        };
        fonts.push(FontSource {
            path,
            identity,
            bytes,
        });
    }

    // Ensure fallback alias keys remain valid registered identities if bundled regular wasn't present.
    if !profile.contains_key("default") {
        if let Some(first) = fonts.first() {
            profile.insert("*".into(), first.identity.clone());
            profile.insert("default".into(), first.identity.clone());
        }
    }

    Ok((fonts, profile))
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
    let final_digest = hasher.finalize();
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(final_digest.len() * 2);
    for b in final_digest {
        out.push(HEX[(b >> 4) as usize] as char);
        out.push(HEX[(b & 0x0f) as usize] as char);
    }
    out
}
