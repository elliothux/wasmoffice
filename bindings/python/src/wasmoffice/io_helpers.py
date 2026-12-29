"""64-bit RangeReader, atomic verified writes, and deterministic font directory loading."""

from __future__ import annotations

import hashlib
import json
import os
import struct
import threading
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Final, Literal, Protocol

from .errors import (
    BudgetExceededError,
    InputError,
    InternalError,
    InvalidArgumentError,
    InvalidUtf8Error,
    NotFoundError,
    OutputError,
)

MAX_SINGLE_RANGE_BYTES: Final[int] = 64 * 1024 * 1024
MAX_RANGE_STEPS: Final[int] = 4096
MAX_FONT_FILE_BYTES: Final[int] = 64 * 1024 * 1024
MAX_FONT_COUNT: Final[int] = 256
MAX_TOTAL_FONT_BYTES: Final[int] = 256 * 1024 * 1024
MAX_FONT_MANIFEST_BYTES: Final[int] = 4 * 1024 * 1024
DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE: Final[int] = 4

_MAX_MANIFEST_PATH_LEN: Final[int] = 512
_WOFF2_MAGIC: Final[bytes] = b"wOF2"
_FONT_FILE_FORMATS: Final[frozenset[str]] = frozenset({"ttf", "otf", "ttc", "otc", "woff2"})
_ZIP_EOCD_SIG: Final[bytes] = b"PK\x05\x06"
_ZIP_EOCD_MIN_LEN: Final[int] = 22
_ZIP_EOCD_SEARCH_TAIL: Final[int] = 65_557
_PDF_EOF_SEARCH_TAIL: Final[int] = 1024
_O_BINARY: Final[int] = getattr(os, "O_BINARY", 0)

_TEMP_SEQ_LOCK = threading.Lock()
_TEMP_SEQ = 0
_SEED_SEQ = 0


FontCommitPhase = Literal["pre-commit", "post-commit-view"]


@dataclass(frozen=True, kw_only=True)
class FontManifestFile:
    """Validated file entry from a v1 `fonts.manifest.json`."""

    file_id: str
    file: str
    bytes: int
    format: str
    file_sha256: str
    sfnt_sha256: str | None = None


@dataclass(frozen=True, kw_only=True)
class FontPendingRequestItem:
    """Individual resource request item inside an ABI 20 Pull `pending` envelope."""

    request_id: int
    operation_id: int
    source_key: str
    file_id: str
    sfnt_key: str | None
    offset: int | None
    length: int | None
    stage: str


@dataclass(frozen=True, kw_only=True)
class FontPendingEnvelope:
    """ABI 20 Pull suspension envelope returned as `{\"ok\":false,\"pending\":{...}}`."""

    operation_id: int
    commit_phase: FontCommitPhase
    catalog_epoch: int
    requests: tuple[FontPendingRequestItem, ...]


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


def _is_lower_hex_64(raw: str) -> bool:
    return len(raw) == 64 and all(ch in "0123456789abcdef" for ch in raw)


def _has_url_scheme(raw: str) -> bool:
    if "://" in raw:
        return True
    if not raw or not raw[0].isascii() or not raw[0].isalpha():
        return False
    for ch in raw[1:]:
        if ch == ":":
            return True
        if ch == "/":
            return False
        if not (ch.isascii() and (ch.isalnum() or ch in "+-.")):
            return False
    return False


def validate_manifest_rel_path(raw: str, field: str = "file") -> str:
    """Validate a manifest-relative font path against traversal, schemes, and encodings."""
    if not raw or len(raw) > _MAX_MANIFEST_PATH_LEN:
        raise InputError(f"Invalid path length for {field}", code="manifest-invalid-path")
    if raw.startswith(("/", "\\")):
        raise InputError(f"Absolute path forbidden in {field}", code="manifest-invalid-path")
    if _has_url_scheme(raw):
        raise InputError(f"URL scheme forbidden in {field}", code="manifest-invalid-path")
    for ch in raw:
        code = ord(ch)
        if code < 0x20 or code == 0x7F or ch in ("\\", "?", "#"):
            raise InputError(f"Forbidden character in path {field}", code="manifest-invalid-path")
    lower = raw.lower()
    if any(token in lower for token in ("%2e", "%2f", "%5c", "%00")):
        raise InputError(
            f"Encoded path traversal or separator forbidden in {field}",
            code="manifest-invalid-path",
        )
    parts = raw.split("/")
    for seg in parts:
        if not seg or seg in (".", ".."):
            raise InputError(f"Invalid path segment in {field}", code="manifest-invalid-path")
    return "/".join(parts)


def has_woff2_magic(data: bytes) -> bool:
    """Return True when raw bytes start with the WOFF2 magic signature."""
    return len(data) >= 4 and data[:4] == _WOFF2_MAGIC


def _resolve_contained_regular_file(root: Path, rel_path: str) -> Path:
    current = root
    for seg in rel_path.split("/"):
        current = current / seg
        try:
            st = os.lstat(current)
        except FileNotFoundError as exc:
            raise NotFoundError(f"Font pack file not found: {rel_path}") from exc
        except OSError as exc:
            raise InputError(f"Failed to stat font pack entry {rel_path}: {exc}", code="font-read") from exc
        if os.path.islink(current):
            raise InputError(
                f"Symlink forbidden inside font pack path: {rel_path}",
                code="manifest-invalid-path",
            )
        _ = st
    resolved = current.resolve(strict=True)
    if resolved != root and root not in resolved.parents:
        raise InputError(
            f"Font pack entry escapes root directory: {rel_path}",
            code="manifest-invalid-path",
        )
    if not resolved.is_file():
        raise InputError(
            f"Font pack entry is not a regular file: {rel_path}",
            code="manifest-invalid-path",
        )
    return resolved


def _read_bounded_file(path: Path, max_bytes: int, label: str) -> bytes:
    st = path.stat()
    if st.st_size > max_bytes:
        raise BudgetExceededError(f"{label} ({st.st_size} bytes) exceeds {max_bytes}-byte limit")
    with path.open("rb") as fh:
        data = fh.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise BudgetExceededError(f"{label} exceeds {max_bytes}-byte limit")
    return data


def _forbid_trust_field(obj: Mapping[str, object], ctx: str) -> None:
    if "trust" in obj or "trustLevel" in obj:
        raise InputError(
            f"Manifest field {ctx} must not declare trust level",
            code="manifest-forbidden-field",
        )


def _expect_non_empty_str(obj: Mapping[str, object], key: str) -> str:
    val = obj.get(key)
    if not isinstance(val, str) or not val:
        raise InputError(f'Expected non-empty string for "{key}"', code="manifest-missing-field")
    return val


def _is_safe_int(value: object) -> bool:
    return isinstance(value, int) and not isinstance(value, bool)


class FontPackSource:
    """Verified local font pack backed by a v1 `fonts.manifest.json`."""

    def __init__(
        self,
        *,
        source_key: str,
        kind: str,
        trust: str | None,
        root: Path,
        manifest_json: str,
        manifest_sha256: str,
        files: Mapping[str, FontManifestFile],
        face_count: int,
    ) -> None:
        self.source_key = source_key
        self.kind = kind
        self.trust = trust
        self.dir = root
        self.manifest_json = manifest_json
        self.manifest_sha256 = manifest_sha256
        self.files: dict[str, FontManifestFile] = dict(files)
        self.face_count = face_count

    def read_file(self, file_id: str) -> bytes:
        entry = self.files.get(file_id)
        if entry is None:
            raise NotFoundError(f'Font fileId "{file_id}" not in pack "{self.source_key}"')
        if entry.format == "woff2":
            raise InputError(
                f'WOFF2 decoder unavailable for "{file_id}"',
                code="woff2-decoder-unavailable",
            )
        path = _resolve_contained_regular_file(self.dir, entry.file)
        data = _read_bounded_file(path, MAX_FONT_FILE_BYTES, entry.file)
        if len(data) != entry.bytes:
            raise InputError(
                f'Font "{file_id}" byte length mismatch: expected {entry.bytes}, got {len(data)}',
                code="font-size-mismatch",
            )
        if hashlib.sha256(data).hexdigest() != entry.file_sha256:
            raise InputError(f'Font "{file_id}" SHA-256 mismatch', code="font-sha256-mismatch")
        if has_woff2_magic(data):
            raise InputError(
                f'WOFF2 decoder unavailable for "{file_id}"',
                code="woff2-decoder-unavailable",
            )
        return data

    def read_range(self, file_id: str, offset: int, length: int) -> bytes:
        entry = self.files.get(file_id)
        if entry is None:
            raise NotFoundError(f'Font fileId "{file_id}" not in pack "{self.source_key}"')
        if entry.format == "woff2":
            raise InputError(
                f'WOFF2 decoder unavailable for "{file_id}"',
                code="woff2-decoder-unavailable",
            )
        if offset < 0 or length < 0:
            raise InvalidArgumentError(f'Negative font range for "{file_id}"')
        if offset > entry.bytes or length > entry.bytes - offset:
            raise InputError(
                f'Font range {offset}+{length} exceeds {entry.bytes} bytes for "{file_id}"',
                code="font-range-oob",
            )
        if length > MAX_FONT_FILE_BYTES:
            raise BudgetExceededError(f'Font range {length} exceeds 64 MiB limit for "{file_id}"')
        path = _resolve_contained_regular_file(self.dir, entry.file)
        with path.open("rb") as fh:
            fh.seek(offset)
            data = fh.read(length)
        if len(data) != length:
            raise InputError(f'Unexpected EOF reading font range in "{file_id}"', code="font-read")
        if has_woff2_magic(data):
            raise InputError(
                f'WOFF2 decoder unavailable for "{file_id}"',
                code="woff2-decoder-unavailable",
            )
        return data

    def fingerprint(self) -> str:
        hasher = hashlib.sha256()
        hasher.update(f"{self.source_key}:{self.manifest_sha256}\n".encode("utf-8"))
        for file_id in sorted(self.files):
            hasher.update(f"{file_id}:{self.files[file_id].file_sha256}\n".encode("utf-8"))
        return hasher.hexdigest()


def load_font_pack(
    font_dir: str | os.PathLike[str],
    *,
    source_key: str | None = None,
    kind: str = "local-pack",
    trust: str | None = None,
) -> FontPackSource:
    """Parse and validate a v1 `fonts.manifest.json` without eagerly reading font files."""
    dir_path = Path(font_dir)
    if not dir_path.exists():
        raise NotFoundError(f"Font pack directory not found: {dir_path}")
    if not dir_path.is_dir():
        raise InputError(f"Font pack path is not a directory: {dir_path}", code="font-pack-read")
    root = dir_path.resolve(strict=True)
    manifest_path = _resolve_contained_regular_file(root, "fonts.manifest.json")
    raw_manifest = _read_bounded_file(manifest_path, MAX_FONT_MANIFEST_BYTES, "fonts.manifest.json")
    try:
        manifest_json = raw_manifest.decode("utf-8")
    except UnicodeDecodeError as exc:
        raise InvalidUtf8Error(f"fonts.manifest.json is not valid UTF-8: {exc}") from exc
    manifest_sha256 = hashlib.sha256(manifest_json.encode("utf-8")).hexdigest()
    try:
        parsed: object = json.loads(manifest_json)
    except json.JSONDecodeError as exc:
        raise InputError(
            f"Failed to parse fonts.manifest.json: {exc}",
            code="manifest-invalid-json",
        ) from exc
    if not isinstance(parsed, dict):
        raise InputError(
            "fonts.manifest.json root must be an object",
            code="manifest-invalid-type",
        )
    _forbid_trust_field(parsed, "root")
    schema_version = parsed.get("schemaVersion")
    if not _is_safe_int(schema_version) or schema_version != 1:
        raise InputError(
            f"Unsupported fonts.manifest.json schemaVersion: {schema_version!r}",
            code="manifest-unsupported-version",
        )
    pack_id = _expect_non_empty_str(parsed, "packId")
    _expect_non_empty_str(parsed, "version")
    notice_file = parsed.get("noticeFile")
    if isinstance(notice_file, str) and notice_file:
        validate_manifest_rel_path(notice_file, "noticeFile")

    raw_files = parsed.get("files")
    if not isinstance(raw_files, list):
        raise InputError("Expected array for files", code="manifest-missing-field")
    if len(raw_files) > MAX_FONT_COUNT:
        raise BudgetExceededError(
            f"Font pack declares {len(raw_files)} files (max {MAX_FONT_COUNT})",
            code="manifest-oversized",
        )
    files: dict[str, FontManifestFile] = {}
    seen_paths: set[str] = set()
    total_bytes = 0
    for item in raw_files:
        if not isinstance(item, dict):
            raise InputError("Expected object entry in files[]", code="manifest-invalid-type")
        _forbid_trust_field(item, "files[]")
        file_id = _expect_non_empty_str(item, "fileId")
        if file_id in files:
            raise InputError(f"Duplicate fileId: {file_id}", code="manifest-duplicate-file-id")
        rel = validate_manifest_rel_path(_expect_non_empty_str(item, "file"), "file")
        if rel in seen_paths:
            raise InputError(f"Duplicate file path: {rel}", code="manifest-duplicate-path")
        seen_paths.add(rel)
        size = item.get("bytes")
        if not _is_safe_int(size) or size <= 0:
            raise InputError(
                f"File bytes must be > 0 for {file_id}",
                code="manifest-invalid-bytes",
            )
        if size > MAX_FONT_FILE_BYTES:
            raise BudgetExceededError(f"File {file_id} ({size} bytes) exceeds 64 MiB limit")
        if size > MAX_TOTAL_FONT_BYTES - total_bytes:
            raise BudgetExceededError(
                f"Font pack declared bytes exceed {MAX_TOTAL_FONT_BYTES}-byte limit"
            )
        total_bytes += size
        fmt = _expect_non_empty_str(item, "format").lower()
        if fmt not in _FONT_FILE_FORMATS:
            raise InputError(
                f'Unsupported font file format "{fmt}" for {file_id}',
                code="manifest-invalid-format",
            )
        file_sha = _expect_non_empty_str(item, "fileSha256")
        if not _is_lower_hex_64(file_sha):
            raise InputError(f"Invalid fileSha256 for {file_id}", code="manifest-invalid-sha256")
        raw_sfnt = item.get("sfntSha256")
        sfnt_sha: str | None = None
        if isinstance(raw_sfnt, str) and raw_sfnt:
            if not _is_lower_hex_64(raw_sfnt):
                raise InputError(f"Invalid sfntSha256 for {file_id}", code="manifest-invalid-sha256")
            sfnt_sha = raw_sfnt
        files[file_id] = FontManifestFile(
            file_id=file_id,
            file=rel,
            bytes=size,
            format=fmt,
            file_sha256=file_sha,
            sfnt_sha256=sfnt_sha,
        )

    raw_faces = parsed.get("faces")
    if not isinstance(raw_faces, list):
        raise InputError("Expected array for faces", code="manifest-missing-field")
    if len(raw_faces) > MAX_FONT_COUNT:
        raise BudgetExceededError(
            f"Font pack declares {len(raw_faces)} faces (max {MAX_FONT_COUNT})",
            code="manifest-too-many-faces",
        )
    seen_face_ids: set[str] = set()
    for item in raw_faces:
        if not isinstance(item, dict):
            raise InputError("Expected object entry in faces[]", code="manifest-invalid-type")
        _forbid_trust_field(item, "faces[]")
        face_id = _expect_non_empty_str(item, "faceId")
        if face_id in seen_face_ids:
            raise InputError(f"Duplicate faceId: {face_id}", code="manifest-duplicate-face-id")
        seen_face_ids.add(face_id)
        file_id = _expect_non_empty_str(item, "fileId")
        if file_id not in files:
            raise InputError(
                f"Face {face_id} references unknown fileId: {file_id}",
                code="manifest-unknown-file-id",
            )

    resolved_key = (source_key if source_key is not None else pack_id).strip()
    if not resolved_key:
        raise InvalidArgumentError("Font sourceKey must be non-empty")

    return FontPackSource(
        source_key=resolved_key,
        kind=kind,
        trust=trust,
        root=root,
        manifest_json=manifest_json,
        manifest_sha256=manifest_sha256,
        files=files,
        face_count=len(raw_faces),
    )


def parse_pending_envelope(parsed: Mapping[str, object]) -> FontPendingEnvelope | None:
    """Parse an ABI 20 Pull `{\"ok\":false,\"pending\":{...}}` envelope when present."""
    if parsed.get("ok") is not False or "pending" not in parsed:
        return None
    raw_pending = parsed.get("pending")
    if not isinstance(raw_pending, dict):
        raise InternalError("Invalid ABI 20 pending envelope", code="invalid-pending-envelope")
    op_id = raw_pending.get("operationId")
    phase = raw_pending.get("commitPhase")
    epoch = raw_pending.get("catalogEpoch")
    raw_reqs = raw_pending.get("requests")
    if (
        not _is_safe_int(op_id)
        or phase not in ("pre-commit", "post-commit-view")
        or not _is_safe_int(epoch)
        or not isinstance(raw_reqs, list)
    ):
        raise InternalError("Invalid ABI 20 pending envelope", code="invalid-pending-envelope")
    assert isinstance(op_id, int) and isinstance(epoch, int)
    commit_phase: FontCommitPhase = "pre-commit" if phase == "pre-commit" else "post-commit-view"
    items: list[FontPendingRequestItem] = []
    for raw in raw_reqs:
        if not isinstance(raw, dict):
            raise InternalError("Invalid pending request item", code="invalid-pending-envelope")
        req_id = raw.get("requestId")
        item_op_id = raw.get("operationId")
        source_key = raw.get("sourceKey")
        file_id = raw.get("fileId")
        sfnt_key = raw.get("sfntKey")
        offset = raw.get("offset")
        length = raw.get("length")
        stage = raw.get("stage")
        if (
            not _is_safe_int(req_id)
            or not _is_safe_int(item_op_id)
            or not isinstance(source_key, str)
            or not isinstance(file_id, str)
            or (sfnt_key is not None and not isinstance(sfnt_key, str))
            or (offset is not None and (not _is_safe_int(offset) or offset < 0))
            or (length is not None and (not _is_safe_int(length) or length < 0))
            or not isinstance(stage, str)
        ):
            raise InternalError("Invalid pending request item", code="invalid-pending-envelope")
        assert isinstance(req_id, int) and isinstance(item_op_id, int)
        items.append(
            FontPendingRequestItem(
                request_id=req_id,
                operation_id=item_op_id,
                source_key=source_key,
                file_id=file_id,
                sfnt_key=sfnt_key,
                offset=offset if isinstance(offset, int) else None,
                length=length if isinstance(length, int) else None,
                stage=stage,
            )
        )
    return FontPendingEnvelope(
        operation_id=op_id,
        commit_phase=commit_phase,
        catalog_epoch=epoch,
        requests=tuple(items),
    )


def is_font_pending_envelope(value: object) -> bool:
    """Return True when `value` is a `{\"pending\": {...}}` continuation payload."""
    if not isinstance(value, dict) or set(value.keys()) != {"pending"}:
        return False
    raw = value.get("pending")
    return (
        isinstance(raw, dict)
        and _is_safe_int(raw.get("operationId"))
        and raw.get("commitPhase") in ("pre-commit", "post-commit-view")
        and _is_safe_int(raw.get("catalogEpoch"))
        and isinstance(raw.get("requests"), list)
    )


__all__ = [
    "BytesRangeReader",
    "DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE",
    "FileRangeReader",
    "FontCommitPhase",
    "FontManifestFile",
    "FontPackSource",
    "FontPendingEnvelope",
    "FontPendingRequestItem",
    "MAX_FONT_COUNT",
    "MAX_FONT_FILE_BYTES",
    "MAX_FONT_MANIFEST_BYTES",
    "MAX_RANGE_STEPS",
    "MAX_SINGLE_RANGE_BYTES",
    "MAX_TOTAL_FONT_BYTES",
    "RangeReader",
    "atomic_write_bytes",
    "has_woff2_magic",
    "is_font_pending_envelope",
    "load_font_pack",
    "parse_pending_envelope",
    "parse_range_required",
    "validate_manifest_rel_path",
    "verify_output_bytes",
]
