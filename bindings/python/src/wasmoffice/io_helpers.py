"""64-bit RangeReader, atomic verified writes, and deterministic font directory loading."""

from __future__ import annotations

import os
import struct
import threading
from collections.abc import Mapping
from pathlib import Path
from typing import Final, Protocol

from .errors import (
    BudgetExceededError,
    InputError,
    InvalidArgumentError,
    NotFoundError,
    OutputError,
)

MAX_SINGLE_RANGE_BYTES: Final[int] = 64 * 1024 * 1024
MAX_RANGE_STEPS: Final[int] = 4096
MAX_FONT_FILE_BYTES: Final[int] = 32 * 1024 * 1024
MAX_FONT_COUNT: Final[int] = 64
MAX_TOTAL_FONT_BYTES: Final[int] = 64 * 1024 * 1024

_ZIP_EOCD_SIG: Final[bytes] = b"PK\x05\x06"
_ZIP_EOCD_MIN_LEN: Final[int] = 22
_ZIP_EOCD_SEARCH_TAIL: Final[int] = 65_557
_PDF_EOF_SEARCH_TAIL: Final[int] = 1024
_O_BINARY: Final[int] = getattr(os, "O_BINARY", 0)

_TEMP_SEQ_LOCK = threading.Lock()
_TEMP_SEQ = 0
_SEED_SEQ = 0


_BUNDLED_FONT_PROFILES: Final[dict[str, tuple[str, dict[str, str]]]] = {
    "LiberationSans-Regular.ttf": (
        "preview-sans",
        {
            "*": "preview-sans",
            "Liberation Sans": "preview-sans",
            "default": "preview-sans",
            "sans": "preview-sans",
            "regular": "preview-sans",
        },
    ),
    "LiberationSans-Bold.ttf": (
        "preview-bold",
        {"*|bold": "preview-bold", "Liberation Sans|bold": "preview-bold", "bold": "preview-bold"},
    ),
    "LiberationSans-Italic.ttf": (
        "preview-italic",
        {"*|italic": "preview-italic", "Liberation Sans|italic": "preview-italic", "italic": "preview-italic"},
    ),
    "LiberationSans-BoldItalic.ttf": (
        "preview-bold-italic",
        {
            "*|bold|italic": "preview-bold-italic",
            "Liberation Sans|bold|italic": "preview-bold-italic",
            "boldItalic": "preview-bold-italic",
        },
    ),
    "NotoSansSC-Regular.ttf": (
        "preview-cjk",
        {"Noto Sans SC": "preview-cjk", "cjk": "preview-cjk"},
    ),
    "DejaVuMathTeXGyre.ttf": (
        "preview-math",
        {
            "Cambria Math": "preview-math",
            "Cambria Math|bold": "preview-math",
            "Cambria Math|italic": "preview-math",
            "Cambria Math|bold|italic": "preview-math",
            "DejaVu Math TeX Gyre": "preview-math",
            "math": "preview-math",
        },
    ),
}


class RangeReader(Protocol):
    """Random-access 64-bit byte source protocol for ranged inspect and open operations."""

    def __len__(self) -> int: ...

    def read_at(self, offset: int, length: int) -> bytes: ...


class FileRangeReader:
    """File-backed 64-bit range reader using positional reads (`os.pread`) on Unix."""

    def __init__(self, path: str | os.PathLike[str]) -> None:
        self.path = Path(path)
        try:
            st = self.path.stat()
        except FileNotFoundError as exc:
            raise NotFoundError(f"Failed to open {self.path}: {exc}") from exc
        except OSError as exc:
            raise InputError(f"Failed to stat {self.path}: {exc}", code="stat-failed") from exc
        if not os.path.isfile(self.path):
            raise InputError(f"Source path is not a regular file: {self.path}", code="invalid-source")
        self._len = int(st.st_size)
        self._fd = os.open(self.path, os.O_RDONLY | _O_BINARY)

    def __len__(self) -> int:
        return self._len

    def read_at(self, offset: int, length: int) -> bytes:
        if offset < 0 or length < 0:
            raise InvalidArgumentError(f"Negative range request: offset={offset} length={length}")
        if offset > self._len or length > self._len - offset:
            raise InputError(
                f"Requested range offset={offset} len={length} exceeds source size {self._len}",
                code="truncated-source",
            )
        if length > MAX_SINGLE_RANGE_BYTES:
            raise BudgetExceededError(
                f"Requested range length {length} exceeds 64 MiB limit",
                code="limit-exceeded",
            )
        if length == 0:
            return b""
        if hasattr(os, "pread"):
            chunks: list[bytes] = []
            remaining = length
            pos = offset
            while remaining > 0:
                chunk = os.pread(self._fd, remaining, pos)
                if not chunk:
                    raise InputError(
                        f"Unexpected EOF reading offset={pos} remaining={remaining}",
                        code="truncated-source",
                    )
                chunks.append(chunk)
                pos += len(chunk)
                remaining -= len(chunk)
            return b"".join(chunks)
        os.lseek(self._fd, offset, os.SEEK_SET)
        data = os.read(self._fd, length)
        if len(data) != length:
            raise InputError(
                f"Unexpected EOF reading offset={offset} len={length}",
                code="truncated-source",
            )
        return data

    def close(self) -> None:
        fd = getattr(self, "_fd", -1)
        if fd >= 0:
            self._fd = -1
            os.close(fd)

    def __enter__(self) -> FileRangeReader:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()


class BytesRangeReader:
    """In-memory `RangeReader` over an immutable `bytes` object."""

    def __init__(self, data: bytes) -> None:
        self._data = bytes(data)

    def __len__(self) -> int:
        return len(self._data)

    def read_at(self, offset: int, length: int) -> bytes:
        total = len(self._data)
        if offset < 0 or length < 0:
            raise InvalidArgumentError(f"Negative range request: offset={offset} length={length}")
        if offset > total or length > total - offset:
            raise InputError(
                f"Requested range offset={offset} len={length} exceeds source size {total}",
                code="truncated-source",
            )
        if length > MAX_SINGLE_RANGE_BYTES:
            raise BudgetExceededError(
                f"Requested range length {length} exceeds 64 MiB limit",
                code="limit-exceeded",
            )
        return self._data[offset : offset + length]


def _parse_u64_decimal(text: str, label: str) -> int:
    if not text or not text.isascii() or not text.isdigit():
        raise InputError(f'Invalid decimal {label}: "{text}"', code="invalid-source")
    val = int(text, 10)
    if val < 0 or val > 0xFFFF_FFFF_FFFF_FFFF:
        raise InputError(f'{label} overflows u64: "{text}"', code="invalid-source")
    return val


def parse_range_required(err: Mapping[str, object]) -> tuple[int, int]:
    """Parse a bridge `source-range-required` error object into exact 64-bit `(offset, length)`."""
    part = err.get("part")
    if not isinstance(part, str):
        raise InputError("Missing range error part field", code="invalid-source")
    if ":" in part:
        off_str, len_str = part.split(":", 1)
        offset = _parse_u64_decimal(off_str, "range offset")
        length = _parse_u64_decimal(len_str, "range length")
    else:
        raw_offset = err.get("offset")
        if not isinstance(raw_offset, int) or isinstance(raw_offset, bool):
            raise InputError("Missing range error offset field", code="invalid-source")
        if raw_offset < 0:
            raise InputError(
                f"Negative range offset without offset:length part: {raw_offset}",
                code="invalid-source",
            )
        offset = raw_offset
        length = _parse_u64_decimal(part, "range length")
    if length == 0:
        raise InputError("Source range length must be positive", code="invalid-source")
    if length > MAX_SINGLE_RANGE_BYTES:
        raise BudgetExceededError(
            f"Requested source range length {length} exceeds 64 MiB limit",
            code="limit-exceeded",
        )
    return offset, length


def _has_zip_header(data: bytes) -> bool:
    return len(data) >= 4 and (
        data.startswith(b"PK\x03\x04") or data.startswith(b"PK\x05\x06") or data.startswith(b"PK\x07\x08")
    )


def _has_valid_zip_eocd(tail: bytes) -> bool:
    if len(tail) < _ZIP_EOCD_MIN_LEN:
        return False
    for pos in range(len(tail) - _ZIP_EOCD_MIN_LEN, -1, -1):
        if tail[pos : pos + 4] == _ZIP_EOCD_SIG:
            comment_len = int(struct.unpack_from("<H", tail, pos + 20)[0])
            if pos + _ZIP_EOCD_MIN_LEN + comment_len == len(tail):
                return True
    return False


def verify_output_bytes(format_hint: str, data: bytes) -> None:
    """Independently verify structural signature/trailer of serialized output bytes."""
    if not data:
        raise OutputError(f'Output bytes for "{format_hint}" are empty', code="output-empty")
    hint = format_hint.strip().lstrip(".").lower()
    if hint in {"docx", "xlsx", "pptx", "zip"}:
        if not _has_zip_header(data):
            raise OutputError(f"Output {hint} is missing ZIP header signature", code="output-invalid-zip")
        tail = data[max(0, len(data) - _ZIP_EOCD_SEARCH_TAIL) :]
        if not _has_valid_zip_eocd(tail):
            raise OutputError(f"Output {hint} is missing valid ZIP EOCD trailer", code="output-invalid-zip")
    elif hint == "pdf":
        if not data.startswith(b"%PDF-"):
            raise OutputError("Output PDF is missing %PDF- header", code="output-invalid-pdf")
        tail = data[max(0, len(data) - _PDF_EOF_SEARCH_TAIL) :]
        if b"%%EOF" not in tail:
            raise OutputError("Output PDF is missing %%EOF trailer", code="output-invalid-pdf")
    elif hint in {"txt", "html", "md", "markdown", "csv", "json"}:
        try:
            data.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise OutputError(f"Output {hint} is not valid UTF-8: {exc}", code="output-invalid-utf8") from exc


def _next_temp_seq() -> int:
    global _TEMP_SEQ
    with _TEMP_SEQ_LOCK:
        _TEMP_SEQ += 1
        return _TEMP_SEQ


def _random_seed_32() -> bytes:
    try:
        return os.urandom(32)
    except OSError:
        import hashlib

        global _SEED_SEQ
        with _TEMP_SEQ_LOCK:
            _SEED_SEQ += 1
            seq = _SEED_SEQ
        return hashlib.sha256(f"{os.getpid()}:{seq}".encode("ascii")).digest()


def _check_output_path(dest: Path, *, force: bool, source_path: Path | None) -> None:
    if not dest.name:
        raise InvalidArgumentError(f'Output path must refer to a file: "{dest}"')
    if dest.is_dir():
        raise InvalidArgumentError(f'Output path is a directory: "{dest}"')
    if dest.exists() and not force:
        raise InvalidArgumentError(f'Output file already exists (pass force=True to overwrite): "{dest}"')
    if source_path is not None:
        try:
            if source_path.exists() and dest.exists() and os.path.samefile(source_path, dest):
                raise InvalidArgumentError("Output path must not overlap with input path")
        except OSError:
            pass
        if source_path.resolve(strict=False) == dest.resolve(strict=False):
            raise InvalidArgumentError("Output path must not overlap with input path")


def atomic_write_bytes(
    dest: str | os.PathLike[str],
    data: bytes,
    format_hint: str,
    *,
    force: bool = False,
    source_path: str | os.PathLike[str] | None = None,
) -> None:
    """Validate payload, write sibling temp file, fsync, and atomically rename onto `dest`."""
    dest_path = Path(dest)
    src_path = Path(source_path) if source_path is not None else None
    _check_output_path(dest_path, force=force, source_path=src_path)
    verify_output_bytes(format_hint, data)

    parent = dest_path.parent if str(dest_path.parent) else Path(".")
    pid = os.getpid()
    tmp_path: Path | None = None
    fd = -1
    for _ in range(32):
        seq = _next_temp_seq()
        candidate = parent / f".{dest_path.name}.wasmoffice.{pid}.{seq}.tmp"
        try:
            fd = os.open(candidate, os.O_WRONLY | os.O_CREAT | os.O_EXCL | _O_BINARY, 0o600)
            tmp_path = candidate
            break
        except FileExistsError:
            continue
        except OSError as exc:
            raise OutputError(
                f"Failed to create temporary file in {parent}: {exc}",
                code="output-temp-create-failed",
            ) from exc

    if tmp_path is None or fd < 0:
        raise OutputError(
            f"Exhausted attempts creating temp file for {dest_path}",
            code="output-temp-create-failed",
        )

    committed = False
    try:
        view = memoryview(data)
        written = 0
        while written < len(view):
            n = os.write(fd, view[written:])
            if n <= 0:
                raise OutputError(f"Short write to temporary file {tmp_path}", code="output-write-failed")
            written += n
        os.fsync(fd)
        os.close(fd)
        fd = -1
        os.replace(tmp_path, dest_path)
        committed = True
    except OutputError:
        raise
    except OSError as exc:
        raise OutputError(f"Failed atomic write to {dest_path}: {exc}", code="output-write-failed") from exc
    finally:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        if not committed and tmp_path.exists():
            try:
                tmp_path.unlink()
            except OSError:
                pass


def load_font_dir(font_dir: str | os.PathLike[str]) -> tuple[list[tuple[str, bytes]], dict[str, str]]:
    """Load supported font files in deterministic filename order and synthesize a profile map."""
    dir_path = Path(font_dir)
    if not dir_path.exists():
        raise NotFoundError(f"Font directory not found: {dir_path}")
    if not dir_path.is_dir():
        raise InputError(f"Font path is not a directory: {dir_path}", code="font-dir-read")

    entries: list[Path] = []
    for item in sorted(dir_path.iterdir(), key=lambda p: p.name):
        if item.is_file() and item.suffix.lower() in {".ttf", ".otf", ".ttc", ".woff", ".woff2"}:
            entries.append(item)

    if len(entries) > MAX_FONT_COUNT:
        raise BudgetExceededError(f"Font directory exceeds maximum count ({MAX_FONT_COUNT})")

    fonts: list[tuple[str, bytes]] = []
    profile: dict[str, str] = {}
    total = 0
    for path in entries:
        size = path.stat().st_size
        if size > MAX_FONT_FILE_BYTES:
            raise BudgetExceededError(f"Font file {path.name} exceeds 32 MiB limit")
        if size > MAX_TOTAL_FONT_BYTES - total:
            raise BudgetExceededError("Cumulative font bytes exceed 64 MiB limit")
        data = path.read_bytes()
        total += len(data)
        bundled = _BUNDLED_FONT_PROFILES.get(path.name)
        if bundled is not None:
            identity, mapping = bundled
            profile.update(mapping)
        else:
            stem = path.stem
            identity = stem
            profile.setdefault(stem, identity)
            if "-" in stem:
                family, style = stem.rsplit("-", 1)
                if family:
                    if style == "Regular":
                        profile.setdefault(family, identity)
                        profile.setdefault("*", identity)
                        profile.setdefault("default", identity)
                        profile.setdefault("regular", identity)
                    elif style == "Bold":
                        profile.setdefault(f"{family}|bold", identity)
                        profile.setdefault("*|bold", identity)
                        profile.setdefault("bold", identity)
                    elif style == "Italic":
                        profile.setdefault(f"{family}|italic", identity)
                        profile.setdefault("*|italic", identity)
                        profile.setdefault("italic", identity)
                    elif style == "BoldItalic":
                        profile.setdefault(f"{family}|bold|italic", identity)
                        profile.setdefault("*|bold|italic", identity)
                        profile.setdefault("boldItalic", identity)
        fonts.append((identity, data))
    return fonts, profile



__all__ = [
    "BytesRangeReader",
    "FileRangeReader",
    "MAX_FONT_COUNT",
    "MAX_FONT_FILE_BYTES",
    "MAX_RANGE_STEPS",
    "MAX_SINGLE_RANGE_BYTES",
    "MAX_TOTAL_FONT_BYTES",
    "RangeReader",
    "atomic_write_bytes",
    "load_font_dir",
    "parse_range_required",
    "verify_output_bytes",
]
