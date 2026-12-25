"""Typed error hierarchy and cooperative cancellation for wasmoffice Python SDK."""

from __future__ import annotations

import threading
from collections.abc import Mapping
from enum import IntEnum
from typing import Literal

ErrorKind = Literal[
    "invalid-arg",
    "invalid-utf8",
    "input",
    "protection",
    "budget",
    "output",
    "cancelled",
    "closed",
    "not-found",
    "internal",
    "library",
]


class NativeStatus(IntEnum):
    """Status codes matching `wasmoffice_status_t` in `wasmoffice.h`."""

    OK = 0
    ERR_INVALID_ARG = 1
    ERR_INVALID_UTF8 = 2
    ERR_BUDGET_EXCEEDED = 3
    ERR_CLOSED_CONTEXT = 4
    ERR_NOT_FOUND = 5
    ERR_INTERNAL = 6
    ERR_NOT_INITIALIZED = 7


class WasmofficeError(Exception):
    """Base exception raised by all wasmoffice SDK operations."""

    kind: ErrorKind
    code: str
    message: str
    part: str
    offset: int

    def __init__(
        self,
        message: str,
        *,
        kind: ErrorKind = "internal",
        code: str = "internal",
        part: str = "",
        offset: int = -1,
    ) -> None:
        self.kind = kind
        self.code = code
        self.message = message
        self.part = part
        self.offset = offset
        suffix = ""
        if part:
            suffix += f" (part={part})"
        if offset >= 0:
            suffix += f" (offset={offset})"
        super().__init__(f"[{kind}:{code}] {message}{suffix}")


class LibraryError(WasmofficeError):
    """Raised when the native library is missing, unloadable, or fails ABI/version checks."""

    def __init__(self, message: str, *, code: str = "library-error") -> None:
        super().__init__(message, kind="library", code=code)


class InvalidArgumentError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "invalid-arg", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="invalid-arg", code=code, part=part, offset=offset)


class InvalidUtf8Error(WasmofficeError):
    def __init__(self, message: str, *, code: str = "invalid-utf8", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="invalid-utf8", code=code, part=part, offset=offset)


class InputError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "invalid-source", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="input", code=code, part=part, offset=offset)


class ProtectionError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "protected", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="protection", code=code, part=part, offset=offset)


class BudgetExceededError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "limit-exceeded", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="budget", code=code, part=part, offset=offset)


class OutputError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "output-error", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="output", code=code, part=part, offset=offset)


class CancelledError(WasmofficeError):
    def __init__(self, message: str = "Operation was cancelled", *, code: str = "cancelled") -> None:
        super().__init__(message, kind="cancelled", code=code)


class ClosedSessionError(WasmofficeError):
    def __init__(self, message: str = "Session is closed", *, code: str = "closed-session") -> None:
        super().__init__(message, kind="closed", code=code)


class NotFoundError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "not-found") -> None:
        super().__init__(message, kind="not-found", code=code)


class InternalError(WasmofficeError):
    def __init__(self, message: str, *, code: str = "internal", part: str = "", offset: int = -1) -> None:
        super().__init__(message, kind="internal", code=code, part=part, offset=offset)


def error_from_status(status: int, message: str) -> WasmofficeError:
    """Convert a raw `wasmoffice_status_t` integer code into a typed exception."""
    if status == NativeStatus.ERR_INVALID_ARG:
        return InvalidArgumentError(message)
    if status == NativeStatus.ERR_INVALID_UTF8:
        return InvalidUtf8Error(message)
    if status == NativeStatus.ERR_BUDGET_EXCEEDED:
        return BudgetExceededError(message)
    if status == NativeStatus.ERR_CLOSED_CONTEXT:
        return ClosedSessionError(message)
    if status == NativeStatus.ERR_NOT_FOUND:
        return NotFoundError(message)
    if status == NativeStatus.ERR_NOT_INITIALIZED:
        return LibraryError(message, code="not-initialized")
    if status == NativeStatus.OK:
        return InternalError("Expected error status code", code="unexpected-ok")
    return InternalError(message, code="internal")


def _classify_bridge_code(code: str) -> ErrorKind:
    if (
        code in {"encrypted", "password-required", "wrong-password"}
        or code.endswith(("-password-required", "-wrong-password", "-encrypted"))
        or code.startswith("protected")
    ):
        return "protection"
    if code in {"limit-exceeded", "invalid-budget"} or code.startswith("source-range-budget"):
        return "budget"
    if code == "closed-session":
        return "closed"
    if code in {"aborted", "cancelled"}:
        return "cancelled"
    if code in {"invalid-operation", "forbidden-operation"}:
        return "invalid-arg"
    if code in {
        "invalid-zip",
        "invalid-xml",
        "invalid-pdf",
        "invalid-source",
        "invalid-image",
        "invalid-scene",
        "empty-target",
        "no-visible-target",
        "strict-font-missing",
        "conversion-failed",
        "source-range-required",
        "row-index-required",
    } or code.startswith(("corrupt", "malformed", "truncated", "unsupported")):
        return "input"
    if code == "not-found":
        return "not-found"
    return "internal"


def error_from_bridge(err: Mapping[str, object]) -> WasmofficeError:
    """Convert a bridge JSON error object into a typed exception."""
    raw_code = err.get("code")
    code = raw_code if isinstance(raw_code, str) and raw_code else "internal"
    raw_msg = err.get("message")
    message = raw_msg if isinstance(raw_msg, str) else "Bridge operation failed"
    raw_part = err.get("part")
    part = raw_part if isinstance(raw_part, str) else ""
    raw_offset = err.get("offset")
    offset = raw_offset if isinstance(raw_offset, int) and not isinstance(raw_offset, bool) else -1
    kind = _classify_bridge_code(code)

    if kind == "protection":
        return ProtectionError(message, code=code, part=part, offset=offset)
    if kind == "budget":
        return BudgetExceededError(message, code=code, part=part, offset=offset)
    if kind == "closed":
        return ClosedSessionError(message, code=code)
    if kind == "cancelled":
        return CancelledError(message, code=code)
    if kind == "invalid-arg":
        return InvalidArgumentError(message, code=code, part=part, offset=offset)
    if kind == "input":
        return InputError(message, code=code, part=part, offset=offset)
    if kind == "not-found":
        return NotFoundError(message, code=code)
    return InternalError(message, code=code, part=part, offset=offset)


class CancelToken:
    """Thread-safe cooperative cancellation token checked between host/bridge steps."""

    def __init__(self) -> None:
        self._event = threading.Event()

    def cancel(self) -> None:
        self._event.set()

    @property
    def is_cancelled(self) -> bool:
        return self._event.is_set()

    def check(self) -> None:
        if self._event.is_set():
            raise CancelledError("Operation was cancelled")
