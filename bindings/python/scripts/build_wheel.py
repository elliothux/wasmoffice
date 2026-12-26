#!/usr/bin/env python3
"""Build PEP 427 platform wheels (embedding libwasmoffice_native) and sdist for PyPI."""

from __future__ import annotations

import argparse
import base64
import hashlib
import io
import re
import tarfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC_PKG = ROOT / "src" / "wasmoffice"
LIB_NAMES = {
    "manylinux_2_28_x86_64": "libwasmoffice_native.so",
    "manylinux_2_28_aarch64": "libwasmoffice_native.so",
    "macosx_13_0_arm64": "libwasmoffice_native.dylib",
    "win_amd64": "wasmoffice_native.dll",
}


def read_version() -> str:
    text = (ROOT / "pyproject.toml").read_text(encoding="utf-8")
    m = re.search(r'^version\s*=\s*"([^"]+)"', text, flags=re.MULTILINE)
    if not m:
        raise RuntimeError("Could not read version from pyproject.toml")
    return m.group(1)


def metadata_text(version: str) -> str:
    readme = (ROOT / "README.md").read_text(encoding="utf-8") if (ROOT / "README.md").is_file() else ""
    return (
        "Metadata-Version: 2.3\n"
        "Name: wasmoffice\n"
        f"Version: {version}\n"
        "Summary: Python ctypes SDK bindings for the WasmOffice native C ABI (ABI 19).\n"
        "Home-page: https://wasmoffice.dev\n"
        "Author: WasmOffice contributors\n"
        "License: Apache-2.0\n"
        "Project-URL: Homepage, https://wasmoffice.dev\n"
        "Project-URL: Repository, https://github.com/elliothux/wasmoffice\n"
        "Project-URL: Issues, https://github.com/elliothux/wasmoffice/issues\n"
        "Requires-Python: >=3.11\n"
        "Classifier: License :: OSI Approved :: Apache Software License\n"
        "Classifier: Programming Language :: Python :: 3\n"
        "Classifier: Programming Language :: Python :: 3.11\n"
        "Classifier: Programming Language :: Python :: 3.12\n"
        "Classifier: Typing :: Typed\n"
        "Description-Content-Type: text/markdown\n"
        "\n"
        f"{readme}\n"
    )


def record_entry(arcname: str, data: bytes) -> str:
    digest = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b"=").decode("ascii")
    return f"{arcname},sha256={digest},{len(data)}"


def build_wheel(version: str, platform_tag: str, native_lib: Path, out_dir: Path) -> Path:
    if platform_tag not in LIB_NAMES:
        raise ValueError(f"Unsupported platform tag: {platform_tag}")
    if not native_lib.is_file():
        raise FileNotFoundError(f"Native library not found: {native_lib}")

    out_dir.mkdir(parents=True, exist_ok=True)
    wheel_name = f"wasmoffice-{version}-py3-none-{platform_tag}.whl"
    wheel_path = out_dir / wheel_name
    dist_info = f"wasmoffice-{version}.dist-info"
    lib_filename = LIB_NAMES[platform_tag]

    records: list[str] = []
    with zipfile.ZipFile(wheel_path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
        def add_bytes(arcname: str, data: bytes, mode: int = 0o644) -> None:
            info = zipfile.ZipInfo(arcname)
            info.external_attr = (mode & 0o7777) << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            zf.writestr(info, data)
            records.append(record_entry(arcname, data))

        for path in sorted(SRC_PKG.rglob("*")):
            if not path.is_file() or "__pycache__" in path.parts or path.suffix == ".pyc":
                continue
            rel = path.relative_to(SRC_PKG).as_posix()
            add_bytes(f"wasmoffice/{rel}", path.read_bytes())

        add_bytes(f"wasmoffice/_native/{lib_filename}", native_lib.read_bytes(), mode=0o755)
        add_bytes(f"{dist_info}/METADATA", metadata_text(version).encode("utf-8"))
        wheel_meta = (
            "Wheel-Version: 1.0\n"
            "Generator: wasmoffice-build-wheel\n"
            "Root-Is-Purelib: false\n"
            f"Tag: py3-none-{platform_tag}\n"
        )
        add_bytes(f"{dist_info}/WHEEL", wheel_meta.encode("utf-8"))
        for extra in ("LICENSE", "NOTICE"):
            src = ROOT / extra
            if src.is_file():
                add_bytes(f"{dist_info}/licenses/{extra}", src.read_bytes())

        record_name = f"{dist_info}/RECORD"
        records.append(f"{record_name},,")
        zf.writestr(record_name, ("\n".join(records) + "\n").encode("utf-8"))

    print(f"Built wheel: {wheel_path} ({wheel_path.stat().st_size} bytes)")
    return wheel_path


def build_sdist(version: str, out_dir: Path) -> Path:
    out_dir.mkdir(parents=True, exist_ok=True)
    stem = f"wasmoffice-{version}"
    sdist_path = out_dir / f"{stem}.tar.gz"
    pkg_info = metadata_text(version).encode("utf-8")

    with tarfile.open(sdist_path, "w:gz") as tf:
        def add_bytes(rel: str, data: bytes) -> None:
            ti = tarfile.TarInfo(name=f"{stem}/{rel}")
            ti.size = len(data)
            ti.mode = 0o644
            tf.addfile(ti, io.BytesIO(data))

        add_bytes("PKG-INFO", pkg_info)
        for name in ("pyproject.toml", "README.md", "LICENSE", "NOTICE"):
            src = ROOT / name
            if src.is_file():
                add_bytes(name, src.read_bytes())
        for path in sorted(SRC_PKG.rglob("*")):
            if not path.is_file() or "__pycache__" in path.parts or path.suffix == ".pyc":
                continue
            rel = path.relative_to(ROOT).as_posix()
            add_bytes(rel, path.read_bytes())

    print(f"Built sdist: {sdist_path} ({sdist_path.stat().st_size} bytes)")
    return sdist_path


def main() -> None:
    parser = argparse.ArgumentParser(description="Build WasmOffice Python wheel / sdist")
    parser.add_argument("--platform-tag", choices=sorted(LIB_NAMES.keys()))
    parser.add_argument("--native-lib", type=Path)
    parser.add_argument("--sdist", action="store_true")
    parser.add_argument("--out-dir", type=Path, required=True)
    args = parser.parse_args()

    version = read_version()
    if args.sdist:
        build_sdist(version, args.out_dir)
    if args.platform_tag:
        if not args.native_lib:
            parser.error("--native-lib is required when --platform-tag is specified")
        build_wheel(version, args.platform_tag, args.native_lib, args.out_dir)
    if not args.sdist and not args.platform_tag:
        parser.error("Specify --platform-tag and/or --sdist")


if __name__ == "__main__":
    main()
