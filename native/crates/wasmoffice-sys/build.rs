use std::env;
use std::fs;
use std::path::{Path, PathBuf};

fn find_archive(dir: &Path, names: &[&str]) -> Option<PathBuf> {
    for name in names {
        let candidate = dir.join(name);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    None
}

fn locate_archive(target_os: &str) -> PathBuf {
    let names: &[&str] = if target_os == "windows" {
        &["capi.lib", "wasmoffice_native.lib", "capi.a"]
    } else {
        &["capi.a", "libcapi.a", "libwasmoffice_native.a"]
    };

    if let Some(dir) = env::var_os("WASMOFFICE_NATIVE_LIB_DIR") {
        let dir_path = PathBuf::from(dir);
        if let Some(found) = find_archive(&dir_path, names) {
            return found;
        }
        panic!(
            "WASMOFFICE_NATIVE_LIB_DIR ({}) does not contain any of {:?}",
            dir_path.display(),
            names
        );
    }

    let manifest_dir = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
    let repo_root = manifest_dir.join("..").join("..").join("..");
    let candidate_dirs = [
        repo_root.join("_build/native/release/build/wasmoffice/ffi-native/capi"),
        repo_root.join("modules/ffi-native/_build/native/release/build/capi"),
        repo_root.join("modules/ffi-native/_build/native/release/build/wasmoffice/ffi-native/capi"),
        repo_root.join("modules/ffi-native/_build/native/release"),
        repo_root.join("_build/native/release/build/capi"),
    ];
    for dir in &candidate_dirs {
        if let Some(found) = find_archive(dir, names) {
            return found;
        }
    }

    panic!(
        "Could not locate built MoonBit native archive (checked {:?}). Run `node_modules/.bin/moon -C modules/ffi-native build --target native --release` or set WASMOFFICE_NATIVE_LIB_DIR.",
        candidate_dirs
            .iter()
            .map(|p| p.display().to_string())
            .collect::<Vec<_>>()
    );
}

fn emit_os_link_libs(target_os: &str) {
    match target_os {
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
                    "cargo:warning=wasmoffice_native.lib uses the static MSVC CRT (/MT); enable `-C target-feature=+crt-static` on x86_64-pc-windows-msvc if needed."
                );
            }
            for lib in ["ws2_32", "bcrypt", "advapi32", "userenv", "ntdll", "dbghelp"] {
                println!("cargo:rustc-link-lib={lib}");
            }
        }
        other => {
            println!("cargo:warning=Unsupported target OS '{other}'; omitting extra system libs");
        }
    }
}

fn main() {
    println!("cargo:rerun-if-env-changed=WASMOFFICE_NATIVE_LIB_DIR");

    let target_os = env::var("CARGO_CFG_TARGET_OS").unwrap_or_default();
    let archive = locate_archive(&target_os);
    println!("cargo:rerun-if-changed={}", archive.display());

    // Normalize archive name to libwasmoffice_native.a / wasmoffice_native.lib inside an
    // isolated directory so linkers accept capi.a and never shadow it with a shared library.
    let link_name = if target_os == "windows" {
        "wasmoffice_native.lib"
    } else {
        "libwasmoffice_native.a"
    };
    let link_dir = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("static-link");
    fs::create_dir_all(&link_dir).expect("failed to create static-link directory");
    let dst = link_dir.join(link_name);
    if dst.exists() || dst.symlink_metadata().is_ok() {
        let _ = fs::remove_file(&dst);
    }
    #[cfg(unix)]
    std::os::unix::fs::symlink(&archive, &dst).unwrap_or_else(|_| {
        fs::copy(&archive, &dst).expect("failed to copy native static archive");
    });
    #[cfg(not(unix))]
    fs::copy(&archive, &dst).expect("failed to copy native static archive");

    println!("cargo:rustc-link-search=native={}", link_dir.display());
    println!("cargo:rustc-link-lib=static=wasmoffice_native");
    emit_os_link_libs(&target_os);
}
