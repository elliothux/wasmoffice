use std::env;
use std::path::PathBuf;

fn main() {
    println!("cargo:rerun-if-env-changed=WASMOFFICE_NATIVE_LIB_DIR");

    let lib_dir = match env::var_os("WASMOFFICE_NATIVE_LIB_DIR") {
        Some(dir) => PathBuf::from(dir),
        None => {
            let manifest_dir = PathBuf::from(env::var_os("CARGO_MANIFEST_DIR").unwrap());
            manifest_dir
                .join("..")
                .join("..")
                .join("..")
                .join("modules")
                .join("ffi-native")
                .join("_build")
                .join("native")
                .join("release")
        }
    };

    let archive = lib_dir.join("libwasmoffice_native.a");
    println!("cargo:rerun-if-changed={}", archive.display());
    println!("cargo:rustc-link-search=native={}", lib_dir.display());
    println!("cargo:rustc-link-lib=static=wasmoffice_native");
    println!("cargo:rustc-link-lib=m");
    println!("cargo:rustc-link-lib=pthread");
    println!("cargo:rustc-link-lib=dl");
}
