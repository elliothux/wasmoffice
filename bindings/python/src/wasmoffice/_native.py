"""Private ctypes loader and ownership wrapper around `wasmoffice.h` (ABI 19)."""

from __future__ import annotations

import ctypes
import os
import sys
import threading
from collections.abc import Sequence
from enum import IntEnum
from pathlib import Path
from typing import Final

from .errors import (
    BudgetExceededError,
    ClosedSessionError,
    InvalidArgumentError,
    LibraryError,
    NativeStatus,
    error_from_status,
)
from .protocol_generated import SDK_PROTOCOL_ABI

EXPECTED_ABI_VERSION: Final[int] = SDK_PROTOCOL_ABI
EXPECTED_SDK_VERSION: Final[str] = "0.0.5"
WASMOFFICE_INPUT_BYTE_BUDGET: Final[int] = 268_435_456


class FormatCode(IntEnum):
    INSPECT = 0
    DOCX = 1
    XLSX = 2
    PPTX = 3
    PDF = 4
    IMPORTER = 5


class _Slice(ctypes.Structure):
    _fields_ = [
        ("ptr", ctypes.POINTER(ctypes.c_uint8)),
        ("len", ctypes.c_size_t),
    ]


class _OwnedBytes(ctypes.Structure):
    _fields_ = [
        ("data", ctypes.POINTER(ctypes.c_uint8)),
        ("len", ctypes.c_size_t),
    ]


def _default_lib_filename() -> str:
    if sys.platform == "darwin":
        return "libwasmoffice_native.dylib"
    if sys.platform.startswith("win"):
        return "wasmoffice_native.dll"
    return "libwasmoffice_native.so"


def resolve_library_path(library_path: str | os.PathLike[str] | None = None) -> Path:
    """Resolve native shared library strictly without falling back across missing explicit paths."""
    if library_path is not None:
        explicit = Path(library_path)
        if not explicit.is_file():
            raise LibraryError(
                f"Native library not found at explicit path: {explicit}",
                code="library-missing",
            )
        return explicit

    env_path = os.environ.get("WASMOFFICE_NATIVE_LIB")
    if env_path is not None:
        candidate = Path(env_path)
        if not candidate.is_file():
            raise LibraryError(
                f"Native library specified by WASMOFFICE_NATIVE_LIB does not exist: {candidate}",
                code="library-missing",
            )
        return candidate

    lib_name = _default_lib_filename()
    pkg_dir = Path(__file__).resolve().parent
    for packaged in (pkg_dir / "_native" / lib_name, pkg_dir / lib_name):
        if packaged.is_file():
            return packaged

    raise LibraryError(
        f"Native library {lib_name} not found in {pkg_dir / '_native'} or {pkg_dir}; "
        "set WASMOFFICE_NATIVE_LIB or pass library_path explicitly.",
        code="library-missing",
    )


def _bind_bytes(buf: bytes) -> tuple[ctypes.Array[ctypes.c_uint8] | None, ctypes.POINTER(ctypes.c_uint8), int]:  # type: ignore[valid-type]
    length = len(buf)
    if length == 0:
        return None, ctypes.POINTER(ctypes.c_uint8)(), 0
    arr = (ctypes.c_uint8 * length).from_buffer_copy(buf)
    ptr = ctypes.cast(arr, ctypes.POINTER(ctypes.c_uint8))
    return arr, ptr, length


class _NativeLibrary:
    """Loaded and strictly ABI-verified native library handle."""

    def __init__(self, path: Path) -> None:
        self.path = path
        self._dll_dir_cookie: object | None = None
        try:
            if sys.platform.startswith("win") and hasattr(os, "add_dll_directory"):
                self._dll_dir_cookie = os.add_dll_directory(str(path.parent))
            lib = ctypes.CDLL(str(path))
        except OSError as exc:
            raise LibraryError(
                f"Failed to load native library {path}: {exc}",
                code="library-load-failed",
            ) from exc

        self._lib = lib
        self._configure_signatures()

        status = int(lib.wasmoffice_init())
        if status != NativeStatus.OK:
            raise error_from_status(status, f"wasmoffice_init failed for {path}")

        abi_ver = int(lib.wasmoffice_abi_version())
        if abi_ver != EXPECTED_ABI_VERSION:
            raise LibraryError(
                f"ABI mismatch for {path}: expected {EXPECTED_ABI_VERSION}, got {abi_ver}",
                code="abi-mismatch",
            )

        raw_sdk_ver = lib.wasmoffice_sdk_version()
        if not raw_sdk_ver:
            raise LibraryError(
                f"SDK version mismatch for {path}: native library returned null version",
                code="sdk-version-mismatch",
            )
        sdk_ver = bytes(raw_sdk_ver).decode("utf-8", errors="replace")
        if sdk_ver != EXPECTED_SDK_VERSION:
            raise LibraryError(
                f"SDK version mismatch for {path}: expected {EXPECTED_SDK_VERSION!r}, got {sdk_ver!r}",
                code="sdk-version-mismatch",
            )

        self.abi_version: int = abi_ver
        self.sdk_version: str = sdk_ver

    def _configure_signatures(self) -> None:
        lib = self._lib
        try:
            lib.wasmoffice_abi_version.argtypes = []
            lib.wasmoffice_abi_version.restype = ctypes.c_int32

            lib.wasmoffice_sdk_version.argtypes = []
            lib.wasmoffice_sdk_version.restype = ctypes.c_char_p

            lib.wasmoffice_init.argtypes = []
            lib.wasmoffice_init.restype = ctypes.c_int32

            lib.wasmoffice_context_new.argtypes = [ctypes.c_int32, ctypes.POINTER(ctypes.c_void_p)]
            lib.wasmoffice_context_new.restype = ctypes.c_int32

            lib.wasmoffice_context_close.argtypes = [ctypes.c_void_p]
            lib.wasmoffice_context_close.restype = ctypes.c_int32

            lib.wasmoffice_context_free.argtypes = [ctypes.c_void_p]
            lib.wasmoffice_context_free.restype = None

            lib.wasmoffice_context_is_closed.argtypes = [ctypes.c_void_p]
            lib.wasmoffice_context_is_closed.restype = ctypes.c_int32

            lib.wasmoffice_add_font.argtypes = [
                ctypes.c_void_p,
                ctypes.POINTER(ctypes.c_uint8),
                ctypes.c_size_t,
                ctypes.POINTER(ctypes.c_uint8),
                ctypes.c_size_t,
                ctypes.POINTER(_OwnedBytes),
            ]
            lib.wasmoffice_add_font.restype = ctypes.c_int32

            lib.wasmoffice_call.argtypes = [
                ctypes.c_void_p,
                ctypes.POINTER(ctypes.c_uint8),
                ctypes.c_size_t,
                ctypes.POINTER(_Slice),
                ctypes.c_size_t,
                ctypes.POINTER(_OwnedBytes),
            ]
            lib.wasmoffice_call.restype = ctypes.c_int32

            lib.wasmoffice_take_output.argtypes = [
                ctypes.c_void_p,
                ctypes.c_int32,
                ctypes.POINTER(_OwnedBytes),
                ctypes.POINTER(ctypes.c_int32),
            ]
            lib.wasmoffice_take_output.restype = ctypes.c_int32

            lib.wasmoffice_last_error.argtypes = [
                ctypes.c_void_p,
                ctypes.POINTER(ctypes.POINTER(ctypes.c_uint8)),
                ctypes.POINTER(ctypes.c_size_t),
            ]
            lib.wasmoffice_last_error.restype = ctypes.c_int32

            lib.wasmoffice_bytes_free.argtypes = [ctypes.POINTER(_OwnedBytes)]
            lib.wasmoffice_bytes_free.restype = None
        except AttributeError as exc:
            raise LibraryError(
                f"Native library {self.path} is missing required C ABI symbol: {exc}",
                code="missing-symbol",
            ) from exc

    def _copy_and_free(self, owned: _OwnedBytes) -> bytes:
        try:
            length = int(owned.len)
            if length == 0 or not owned.data:
                return b""
            return ctypes.string_at(owned.data, length)
        finally:
            self._lib.wasmoffice_bytes_free(ctypes.byref(owned))

    def _last_error(self, ctx: ctypes.c_void_p, fallback: str) -> str:
        if not ctx.value:
            return fallback
        ptr = ctypes.POINTER(ctypes.c_uint8)()
        length = ctypes.c_size_t(0)
        st = int(self._lib.wasmoffice_last_error(ctx, ctypes.byref(ptr), ctypes.byref(length)))
        if st == NativeStatus.OK and ptr and length.value > 0:
            raw = ctypes.string_at(ptr, int(length.value))
            text = raw.decode("utf-8", errors="replace")
            if text:
                return text
        return fallback

    def create_context(self, fmt: FormatCode) -> _ContextHandle:
        ctx = ctypes.c_void_p(None)
        st = int(self._lib.wasmoffice_context_new(int(fmt), ctypes.byref(ctx)))
        if st != NativeStatus.OK:
            raise error_from_status(st, f"Failed to create {fmt.name.lower()} context")
        if not ctx.value:
            raise LibraryError(f"Native runtime returned null {fmt.name.lower()} context", code="null-context")
        return _ContextHandle(self, ctx)


class _ContextHandle:
    """Private owner of a single `wasmoffice_context_t *`; never exposed to callers."""

    def __init__(self, lib: _NativeLibrary, ctx: ctypes.c_void_p) -> None:
        self._lib = lib
        self._ctx: ctypes.c_void_p | None = ctx
        self._lock = threading.Lock()

    @property
    def abi_version(self) -> int:
        return self._lib.abi_version

    @property
    def sdk_version(self) -> str:
        return self._lib.sdk_version

    def _require_open_locked(self) -> ctypes.c_void_p:
        ctx = self._ctx
        if ctx is None or not ctx.value:
            raise ClosedSessionError("Session is closed")
        if int(self._lib._lib.wasmoffice_context_is_closed(ctx)) != 0:
            raise ClosedSessionError("Session is closed")
        return ctx

    def is_closed(self) -> bool:
        with self._lock:
            ctx = self._ctx
            if ctx is None or not ctx.value:
                return True
            return int(self._lib._lib.wasmoffice_context_is_closed(ctx)) != 0

    def add_font(self, font_bytes: bytes, identity: str) -> bytes:
        if not identity:
            raise InvalidArgumentError("Font identity must be non-empty")
        if len(font_bytes) > WASMOFFICE_INPUT_BYTE_BUDGET:
            raise BudgetExceededError("Font bytes exceed 256 MiB budget")
        id_bytes = identity.encode("utf-8")
        with self._lock:
            ctx = self._require_open_locked()
            _f_keep, f_ptr, f_len = _bind_bytes(font_bytes)
            _i_keep, i_ptr, i_len = _bind_bytes(id_bytes)
            owned = _OwnedBytes()
            st = int(
                self._lib._lib.wasmoffice_add_font(
                    ctx,
                    f_ptr,
                    f_len,
                    i_ptr,
                    i_len,
                    ctypes.byref(owned),
                )
            )
            if st != NativeStatus.OK:
                msg = self._lib._last_error(ctx, "wasmoffice_add_font failed")
                self._lib._lib.wasmoffice_bytes_free(ctypes.byref(owned))
                raise error_from_status(st, msg)
            return self._lib._copy_and_free(owned)

    def call(self, req_bytes: bytes, attachments: Sequence[bytes]) -> bytes:
        total = 0
        keep_alive: list[object] = []
        slices = (_Slice * len(attachments))() if attachments else None
        for idx, buf in enumerate(attachments):
            if not isinstance(buf, (bytes, bytearray, memoryview)):
                raise InvalidArgumentError(f"Attachment {idx} must be bytes-like")
            raw = bytes(buf) if not isinstance(buf, bytes) else buf
            if len(raw) > WASMOFFICE_INPUT_BYTE_BUDGET - total:
                raise BudgetExceededError("Cumulative attachment bytes exceed 256 MiB budget")
            total += len(raw)
            arr, ptr, length = _bind_bytes(raw)
            if arr is not None:
                keep_alive.append(arr)
            assert slices is not None
            slices[idx] = _Slice(ptr=ptr, len=length)

        with self._lock:
            ctx = self._require_open_locked()
            _r_keep, r_ptr, r_len = _bind_bytes(req_bytes)
            if _r_keep is not None:
                keep_alive.append(_r_keep)
            slices_ptr = ctypes.cast(slices, ctypes.POINTER(_Slice)) if slices is not None else ctypes.POINTER(_Slice)()
            owned = _OwnedBytes()
            st = int(
                self._lib._lib.wasmoffice_call(
                    ctx,
                    r_ptr,
                    r_len,
                    slices_ptr,
                    len(attachments),
                    ctypes.byref(owned),
                )
            )
            if st != NativeStatus.OK:
                msg = self._lib._last_error(ctx, "wasmoffice_call failed")
                self._lib._lib.wasmoffice_bytes_free(ctypes.byref(owned))
                raise error_from_status(st, msg)
            return self._lib._copy_and_free(owned)

    def take_output(self, slot: int) -> bytes | None:
        if slot < 0:
            raise InvalidArgumentError(f"Negative output slot: {slot}")
        with self._lock:
            ctx = self._require_open_locked()
            owned = _OwnedBytes()
            found = ctypes.c_int32(0)
            st = int(
                self._lib._lib.wasmoffice_take_output(
                    ctx,
                    slot,
                    ctypes.byref(owned),
                    ctypes.byref(found),
                )
            )
            if st != NativeStatus.OK:
                msg = self._lib._last_error(ctx, "wasmoffice_take_output failed")
                self._lib._lib.wasmoffice_bytes_free(ctypes.byref(owned))
                raise error_from_status(st, msg)
            data = self._lib._copy_and_free(owned)
            return data if found.value != 0 else None

    def close(self) -> None:
        with self._lock:
            ctx = self._ctx
            if ctx is None:
                return
            self._ctx = None
            try:
                if ctx.value:
                    self._lib._lib.wasmoffice_context_close(ctx)
            finally:
                if ctx.value:
                    self._lib._lib.wasmoffice_context_free(ctx)

    def __del__(self) -> None:
        ctx = getattr(self, "_ctx", None)
        if ctx is not None and ctx.value:
            self._ctx = None
            try:
                self._lib._lib.wasmoffice_context_free(ctx)
            except Exception:
                pass


_CACHE_LOCK = threading.Lock()
_LOADED_LIBS: dict[Path, _NativeLibrary] = {}


def load_native_library(library_path: str | os.PathLike[str] | None = None) -> _NativeLibrary:
    """Resolve, load, ABI-verify, and cache the native library by canonical path."""
    path = resolve_library_path(library_path).resolve()
    with _CACHE_LOCK:
        cached = _LOADED_LIBS.get(path)
        if cached is not None:
            return cached
        loaded = _NativeLibrary(path)
        _LOADED_LIBS[path] = loaded
        return loaded


def reset_library_cache() -> None:
    """Clear the cached library map (used by tests covering loader failures)."""
    with _CACHE_LOCK:
        _LOADED_LIBS.clear()
