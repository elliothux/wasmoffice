use sha2::{Digest, Sha256};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

const PREBUILT_CHECKSUMS: &str = include_str!("prebuilt-sha256.txt");

fn platform_spec() -> Option<(&'static str, &'static str, &'static str)> {
    let os = env::var("CARGO_CFG_TARGET_OS").ok()?;
    let arch = env::var("CARGO_CFG_TARGET_ARCH").ok()?;
    match (os.as_str(), arch.as_str()) {
        ("linux", "x86_64") => Some(("linux-x64", "tar.gz", "libwasmoffice_native.a")),
        ("linux", "aarch64") => Some(("linux-arm64", "tar.gz", "libwasmoffice_native.a")),
        ("macos", "aarch64") => Some(("darwin-arm64", "tar.gz", "libwasmoffice_native.a")),
        ("windows", "x86_64") => Some(("windows-x64", "zip", "wasmoffice_native.lib")),
        _ => None,
    }
}

fn lookup_checksum(filename: &str) -> Option<String> {
    for line in PREBUILT_CHECKSUMS.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        let mut parts = trimmed.split_whitespace();
        let hash = parts.next()?;
        let name = parts.next()?;
        if name.trim_start_matches('*') == filename && hash.len() == 64 {
            return Some(hash.to_ascii_lowercase());
        }
    }
    None
}

fn sha256_file_hex(path: &Path) -> String {
    let bytes = fs::read(path).unwrap_or_else(|e| {
        panic!("Failed to read {} for SHA-256 verification: {e}", path.display())
    });
    let mut hasher = Sha256::new();
    hasher.update(&bytes);
    format!("{:x}", hasher.finalize())
}

fn find_file_recursive(dir: &Path, target_name: &str) -> Option<PathBuf> {
    let entries = fs::read_dir(dir).ok()?;
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            if let Some(found) = find_file_recursive(&path, target_name) {
                return Some(found);
            }
        } else if path.file_name().and_then(|n| n.to_str()) == Some(target_name) {
            return Some(path);
        }
    }
    None
}

fn download_prebuilt(archive_name: &str, ext: &str, static_name: &str) -> PathBuf {
    let version = env::var("CARGO_PKG_VERSION").unwrap();
    let url = env::var("WASMOFFICE_NATIVE_URL").unwrap_or_else(|_| {
        format!(
            "https://github.com/elliothux/wasmoffice/releases/download/v{version}/{archive_name}"
        )
    });
    let expected_sha = env::var("WASMOFFICE_NATIVE_SHA256")
        .ok()
        .map(|s| s.trim().to_ascii_lowercase())
        .filter(|s| !s.is_empty())
        .or_else(|| lookup_checksum(archive_name))
        .unwrap_or_else(|| {
            panic!(
                "No prebuilt SHA-256 found for {archive_name}. Set WASMOFFICE_NATIVE_LIB_DIR to a directory containing {static_name}, or set WASMOFFICE_NATIVE_URL and WASMOFFICE_NATIVE_SHA256."
            )
        });

    let out_dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    let cache_dir = out_dir.join("wasmoffice-native-prebuilt");
    let extract_dir = cache_dir.join("unpacked");
    if let Some(existing) = find_file_recursive(&extract_dir, static_name) {
        return existing.parent().unwrap().to_path_buf();
    }

    fs::create_dir_all(&extract_dir).expect("Failed to create prebuilt cache directory");
    let archive_path = cache_dir.join(archive_name);
    let status = Command::new("curl")
        .args(["-fsSL", "--retry", "3", "-o"])
        .arg(&archive_path)
        .arg(&url)
        .status()
        .unwrap_or_else(|e| panic!("Failed to invoke curl to download {url}: {e}"));
    if !status.success() {
        panic!("Failed to download prebuilt native archive from {url} (exit {status})");
    }

    let actual_sha = sha256_file_hex(&archive_path);
    if actual_sha != expected_sha {
        let _ = fs::remove_file(&archive_path);
        panic!(
            "SHA-256 mismatch for {archive_name}: expected {expected_sha}, got {actual_sha}"
        );
    }

    let unpack_status = if ext == "zip" {
        if cfg!(windows) {
            Command::new("powershell")
                .args([
                    "-NoProfile",
                    "-NonInteractive",
                    "-Command",
                    &format!(
                        "Expand-Archive -LiteralPath '{}' -DestinationPath '{}' -Force",
                        archive_path.display().to_string().replace('\'', "''"),
                        extract_dir.display().to_string().replace('\'', "''")
                    ),
                ])
                .status()
        } else {
            Command::new("unzip")
                .args(["-q", "-o"])
                .arg(&archive_path)
                .arg("-d")
                .arg(&extract_dir)
                .status()
        }
    } else {
        Command::new("tar")
            .args(["-xzf"])
            .arg(&archive_path)
            .arg("-C")
            .arg(&extract_dir)
            .status()
    }
    .unwrap_or_else(|e| panic!("Failed to extract {}: {e}", archive_path.display()));
    if !unpack_status.success() {
        panic!("Extraction failed for {} (exit {unpack_status})", archive_path.display());
    }
    let _ = fs::remove_file(&archive_path);

    let found = find_file_recursive(&extract_dir, static_name).unwrap_or_else(|| {
        panic!(
            "Extracted {} did not contain expected static archive {static_name}",
            archive_name
        )
    });
    found.parent().unwrap().to_path_buf()
}

fn emit_os_link_libs() {
    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    match target_os.as_str() {
        "linux" => {
            println!("cargo:rustc-link-lib=m");
            println!("cargo:rustc-link-lib=pthread");
            println!("cargo:rustc-link-lib=dl");
        }
        "macos" => {
            println!("cargo:rustc-link-lib=m");
            println!("cargo:rustc-link-lib=pthread");
        }
        "windows" => {
            let env_name = env::var("CARGO_CFG_TARGET_ENV").unwrap_or_default();
            let features = env::var("CARGO_CFG_TARGET_FEATURE").unwrap_or_default();
            if env_name == "msvc" && !features.split(',').any(|f| f == "crt-static") {
                println!(
                    "cargo:warning=wasmoffice_native.lib uses the static MSVC CRT (/MT); enable `-C target-feature=+crt-static` on x86_64-pc-windows-msvc to avoid CRT conflicts (LNK4098)."
                );
            }
            for lib in ["ws2_32", "bcrypt", "advapi32", "userenv", "ntdll", "dbghelp"] {
                println!("cargo:rustc-link-lib={lib}");
            }
        }
        other => {
            println!("cargo:warning=Unsupported target OS '{other}'; omitting platform system libs");
        }
    }
}

fn main() {
    println!("cargo:rerun-if-env-changed=WASMOFFICE_NATIVE_LIB_DIR");
    println!("cargo:rerun-if-env-changed=WASMOFFICE_NATIVE_URL");
    println!("cargo:rerun-if-env-changed=WASMOFFICE_NATIVE_SHA256");
    println!("cargo:rerun-if-changed=prebuilt-sha256.txt");

    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let static_name = if target_os == "windows" {
        "wasmoffice_native.lib"
    } else {
        "libwasmoffice_native.a"
    };

    let lib_dir = if let Some(dir) = env::var_os("WASMOFFICE_NATIVE_LIB_DIR") {
        PathBuf::from(dir)
    } else {
        let manifest_dir = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
        let workspace_dir = manifest_dir
            .join("..")
            .join("..")
            .join("..")
            .join("modules")
            .join("ffi-native")
            .join("_build")
            .join("native")
            .join("release");
        if workspace_dir.join(static_name).is_file() {
            workspace_dir
        } else {
            let (platform, ext, expected_file) = platform_spec().unwrap_or_else(|| {
                panic!(
                    "No prebuilt WasmOffice native binary for this target. Build locally and set WASMOFFICE_NATIVE_LIB_DIR."
                )
            });
            let archive_name = format!("wasmoffice-native-{platform}.{ext}");
            download_prebuilt(&archive_name, ext, expected_file)
        }
    };

    let archive = lib_dir.join(static_name);
    if !archive.is_file() {
        panic!("Missing native static archive at {}", archive.display());
    }
    println!("cargo:rerun-if-changed={}", archive.display());
    // Isolate the static archive when a sibling shared library exists so ld64/ld
    // honors static linking instead of shadowing with @rpath/libwasmoffice_native.dylib.
    let sibling_shared = match target_os.as_str() {
        "macos" => Some(lib_dir.join("libwasmoffice_native.dylib")),
        "linux" => Some(lib_dir.join("libwasmoffice_native.so")),
        _ => None,
    };
    let link_dir = if sibling_shared.as_ref().is_some_and(|p| p.exists()) {
        let isolated = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("static-link");
        fs::create_dir_all(&isolated).expect("failed to create static link dir");
        let dst = isolated.join(static_name);
        if dst.exists() || dst.symlink_metadata().is_ok() {
            let _ = fs::remove_file(&dst);
        }
        #[cfg(unix)]
        std::os::unix::fs::symlink(&archive, &dst).unwrap_or_else(|_| {
            fs::copy(&archive, &dst).expect("failed to copy native static archive");
        });
        #[cfg(not(unix))]
        fs::copy(&archive, &dst).expect("failed to copy native static archive");
        isolated
    } else {
        lib_dir.clone()
    };
    println!("cargo:rustc-link-search=native={}", link_dir.display());
    println!("cargo:rustc-link-lib=static=wasmoffice_native");
    emit_os_link_libs();
}
