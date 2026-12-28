"""High-level Python session API, inspect, create/open, and external importer helpers."""

from __future__ import annotations

import json
import os
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Final, Literal, TypeVar, cast

from ._native import (
    EXPECTED_ABI_VERSION,
    EXPECTED_SDK_VERSION,
    WASMOFFICE_INPUT_BYTE_BUDGET,
    FormatCode,
    _ContextHandle,
    _NativeLibrary,
    load_native_library,
)
from .errors import (
    BudgetExceededError,
    CancelToken,
    InputError,
    InternalError,
    InvalidArgumentError,
    InvalidUtf8Error,
    NotFoundError,
    error_from_bridge,
)
from .io_helpers import (
    DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE,
    MAX_RANGE_STEPS,
    MAX_SINGLE_RANGE_BYTES,
    BytesRangeReader,
    FileRangeReader,
    FontPackSource,
    FontPendingEnvelope,
    RangeReader,
    _random_seed_32,
    atomic_write_bytes,
    is_font_pending_envelope,
    load_font_pack,
    parse_pending_envelope,
    parse_range_required,
    verify_output_bytes,
)
from .protocol_generated import Command, Format

TResult = TypeVar("TResult")

_EXT_TO_FORMAT: Final[dict[str, Format]] = {
    ".docx": "docx",
    ".docm": "docx",
    ".dotx": "docx",
    ".dotm": "docx",
    ".xlsx": "xlsx",
    ".xlsm": "xlsx",
    ".xltx": "xlsx",
    ".xltm": "xlsx",
    ".pptx": "pptx",
    ".pptm": "pptx",
    ".potx": "pptx",
    ".potm": "pptx",
    ".pdf": "pdf",
}

_FORMAT_TO_CODE: Final[dict[Format, FormatCode]] = {
    "docx": FormatCode.DOCX,
    "xlsx": FormatCode.XLSX,
    "pptx": FormatCode.PPTX,
    "pdf": FormatCode.PDF,
}

_SUPPLY_RANGE_OP: Final[dict[FormatCode, str]] = {
    FormatCode.INSPECT: "supplyInspectRange",
    FormatCode.DOCX: "supplyDocxRange",
    FormatCode.XLSX: "supplyXlsxRange",
    FormatCode.PPTX: "supplyPptxRange",
    FormatCode.PDF: "supplyPdfRange",
}


def _as_format(raw: str) -> Format | None:
    lower = raw.strip().lower()
    if lower == "docx":
        return "docx"
    if lower == "xlsx":
        return "xlsx"
    if lower == "pptx":
        return "pptx"
    if lower == "pdf":
        return "pdf"
    return None


@dataclass(frozen=True, kw_only=True)
class ImportResult:
    """Result returned by `import_external`."""

    target_format: str
    template: bool
    preview_only: bool
    preview_available: bool
    package_bytes: bytes
    preview_pdf_bytes: bytes | None
    diagnostics: object
    loss_report: object


class DocumentSession:
    """Context-managed document session wrapping a single isolated native engine context."""

    def __init__(self, handle: _ContextHandle, format_code: FormatCode, doc_format: Format | None) -> None:
        self._handle = handle
        self._format_code = format_code
        self._format = doc_format
        self._font_packs: dict[str, FontPackSource] = {}
        self._max_fetch_rounds_per_stage = DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE
        self._domains: dict[str, tuple[int, object]] = {}
        self._source_path: Path | None = None

    @property
    def format(self) -> Format | None:
        return self._format

    @property
    def format_code(self) -> FormatCode:
        return self._format_code

    @property
    def abi_version(self) -> int:
        return self._handle.abi_version

    @property
    def sdk_version(self) -> str:
        return self._handle.sdk_version

    @property
    def is_closed(self) -> bool:
        return self._handle.is_closed()

    def __enter__(self) -> DocumentSession:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()

    def close(self) -> None:
        self._domains.clear()
        self._font_packs.clear()
        self._handle.close()

    def add_font(self, font_bytes: bytes, identity: str) -> dict[str, object]:
        raw = self._handle.add_font(font_bytes, identity)
        outcome = self._parse_outcome(raw)
        if isinstance(outcome, FontPendingEnvelope):
            raise InternalError("Unexpected pending envelope from add_font", code="unexpected-pending")
        if isinstance(outcome, dict):
            return cast(dict[str, object], outcome)
        return {}

    def set_font_catalog(
        self,
        source_key: str,
        kind: str,
        manifest_json: str,
        *,
        trust: str | None = None,
    ) -> dict[str, object]:
        req: dict[str, object] = {
            "operation": "setFontCatalog",
            "sourceKey": source_key,
            "kind": kind,
            "manifestJson": manifest_json,
        }
        if trust is not None:
            req["trust"] = trust
        val = self._call_control(req)
        return cast(dict[str, object], val) if isinstance(val, dict) else {}

    def set_font_policy(
        self,
        *,
        mode: str | None = None,
        allow_synthetic_bold: bool | None = None,
        allow_fallback: bool | None = None,
        allowed_aliases: Sequence[str] | None = None,
        budget: Mapping[str, int] | None = None,
    ) -> dict[str, object]:
        req: dict[str, object] = {"operation": "setFontPolicy"}
        if mode is not None:
            req["mode"] = mode
        if allow_synthetic_bold is not None:
            req["allowSyntheticBold"] = allow_synthetic_bold
        if allow_fallback is not None:
            req["allowFallback"] = allow_fallback
        if allowed_aliases is not None:
            req["allowedAliases"] = list(allowed_aliases)
        if budget is not None:
            req["budget"] = dict(budget)
            rounds = budget.get("maxFetchRoundsPerStage")
            if isinstance(rounds, int) and not isinstance(rounds, bool) and rounds >= 1:
                self._max_fetch_rounds_per_stage = min(rounds, 64)
        val = self._call_control(req)
        return cast(dict[str, object], val) if isinstance(val, dict) else {}

    def get_font_snapshot(self) -> dict[str, object]:
        val = self._call_control({"operation": "getFontSnapshot"})
        return cast(dict[str, object], val) if isinstance(val, dict) else {}

    def supply_font_resource(
        self,
        operation_id: int,
        request_id: int,
        status: str,
        *,
        data: bytes | None = None,
        reason: str | None = None,
    ) -> dict[str, object]:
        req: dict[str, object] = {
            "operation": "supplyFontResource",
            "operationId": operation_id,
            "requestId": request_id,
            "status": status,
        }
        attachments: tuple[bytes, ...] = ()
        if data is not None:
            req["bytes"] = 0
            attachments = (data,)
        if reason is not None:
            req["reason"] = reason
        val = self._call_control(req, attachments)
        return cast(dict[str, object], val) if isinstance(val, dict) else {}

    def resume_font_operation(self, operation_id: int) -> object:
        outcome = self._call_raw_outcome(
            {"operation": "resumeFontOperation", "operationId": operation_id},
            (),
        )
        if isinstance(outcome, FontPendingEnvelope):
            return {
                "pending": {
                    "operationId": outcome.operation_id,
                    "commitPhase": outcome.commit_phase,
                    "catalogEpoch": outcome.catalog_epoch,
                    "requests": [
                        {
                            "requestId": item.request_id,
                            "operationId": item.operation_id,
                            "sourceKey": item.source_key,
                            "fileId": item.file_id,
                            "sfntKey": item.sfnt_key,
                            "offset": item.offset,
                            "length": item.length,
                            "stage": item.stage,
                        }
                        for item in outcome.requests
                    ],
                }
            }
        return outcome

    def cancel_font_operation(self, operation_id: int) -> dict[str, object]:
        val = self._call_control({"operation": "cancelFontOperation", "operationId": operation_id})
        return cast(dict[str, object], val) if isinstance(val, dict) else {}

    def register_font_pack(self, pack: FontPackSource) -> dict[str, object]:
        result = self.set_font_catalog(
            pack.source_key,
            pack.kind,
            pack.manifest_json,
            trust=pack.trust,
        )
        canonical_key = result.get("sourceKey")
        key = canonical_key if isinstance(canonical_key, str) and canonical_key else pack.source_key
        self._font_packs[key] = pack
        return result

    def load_font_pack(
        self,
        font_dir: str | os.PathLike[str],
        *,
        source_key: str | None = None,
        kind: str = "local-pack",
        trust: str | None = None,
    ) -> FontPackSource:
        pack = load_font_pack(font_dir, source_key=source_key, kind=kind, trust=trust)
        self.register_font_pack(pack)
        return pack

    def _parse_outcome(self, raw: bytes) -> object | FontPendingEnvelope:
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as exc:
            raise InvalidUtf8Error(f"Bridge response is not valid UTF-8: {exc}") from exc
        try:
            parsed: object = json.loads(text)
        except json.JSONDecodeError as exc:
            raise InternalError(f"Failed to parse bridge JSON: {exc}", code="invalid-bridge-json") from exc
        if not isinstance(parsed, dict):
            raise InternalError("Bridge response is not a JSON object", code="invalid-bridge-envelope")
        if parsed.get("ok") is True:
            value: object = parsed.get("value")
            return self._hydrate_domains(value)
        pending = parse_pending_envelope(parsed)
        if pending is not None:
            return pending
        err = parsed.get("error")
        if isinstance(err, dict):
            raise error_from_bridge(err)
        raise InternalError("Bridge response missing ok/error/pending envelope", code="invalid-bridge-envelope")

    def _hydrate_domains(self, value: object) -> object:
        if isinstance(value, list):
            return [self._hydrate_domains(item) for item in value]
        if isinstance(value, dict):
            name = value.get("_domain")
            epoch = value.get("epoch")
            if isinstance(name, str) and isinstance(epoch, int) and not isinstance(epoch, bool):
                if "value" in value:
                    hydrated = self._hydrate_domains(value["value"])
                    self._domains[name] = (epoch, hydrated)
                    return hydrated
                base = value.get("base")
                length = value.get("length")
                changes = value.get("changes")
                if (
                    isinstance(base, int)
                    and not isinstance(base, bool)
                    and isinstance(length, int)
                    and not isinstance(length, bool)
                    and isinstance(changes, list)
                ):
                    cached = self._domains.get(name)
                    if cached is not None and cached[0] == base and isinstance(cached[1], list):
                        next_items = list(cached[1])
                        if len(next_items) > length:
                            next_items = next_items[:length]
                        elif len(next_items) < length:
                            next_items.extend([None] * (length - len(next_items)))
                        for change in changes:
                            if (
                                isinstance(change, list)
                                and len(change) == 2
                                and isinstance(change[0], int)
                                and 0 <= change[0] < len(next_items)
                            ):
                                next_items[change[0]] = change[1]
                        hydrated = self._hydrate_domains(next_items)
                        self._domains[name] = (epoch, hydrated)
                        return hydrated
                cached = self._domains.get(name)
                if cached is not None and cached[0] == epoch:
                    return cached[1]
                return value
            return {str(k): self._hydrate_domains(v) for k, v in value.items()}
        return value

    def _call_raw_outcome(
        self,
        request: Mapping[str, object],
        attachments: Sequence[bytes] = (),
    ) -> object | FontPendingEnvelope:
        req_bytes = json.dumps(request, separators=(",", ":")).encode("utf-8")
        raw = self._handle.call(req_bytes, attachments)
        return self._parse_outcome(raw)

    def _call_control(
        self,
        request: Mapping[str, object],
        attachments: Sequence[bytes] = (),
    ) -> object:
        outcome = self._call_raw_outcome(request, attachments)
        if isinstance(outcome, FontPendingEnvelope):
            try:
                self._call_raw_outcome(
                    {"operation": "cancelFontOperation", "operationId": outcome.operation_id},
                    (),
                )
            except Exception:
                pass
            raise InternalError(
                "Bridge returned unexpected font pending envelope for control operation",
                code="unexpected-pending",
            )
        return outcome

    def _drive_pull(
        self,
        initial: FontPendingEnvelope,
        *,
        cancel: CancelToken | None = None,
    ) -> object:
        rounds: dict[str, int] = {"pre-commit": 0, "post-commit-view": 0}
        current = initial
        active_op: int | None = current.operation_id
        try:
            while True:
                rounds[current.commit_phase] += 1
                if rounds[current.commit_phase] > self._max_fetch_rounds_per_stage:
                    raise BudgetExceededError(
                        f"Font pull exceeded maxFetchRoundsPerStage ({self._max_fetch_rounds_per_stage}) "
                        f"in {current.commit_phase}",
                        code="font-budget-exceeded",
                    )
                for item in current.requests:
                    if cancel is not None:
                        cancel.check()
                    pack = self._font_packs.get(item.source_key)
                    if pack is None:
                        self.supply_font_resource(
                            current.operation_id,
                            item.request_id,
                            "unavailable",
                            reason="font-source-not-registered",
                        )
                        continue
                    try:
                        if item.offset is not None and item.length is not None:
                            data = pack.read_range(item.file_id, item.offset, item.length)
                        elif item.offset is None and item.length is None:
                            data = pack.read_file(item.file_id)
                        else:
                            raise InvalidArgumentError("Invalid font range request")
                    except InputError as err:
                        reason = err.code if err.code == "woff2-decoder-unavailable" else err.message
                        self.supply_font_resource(
                            current.operation_id,
                            item.request_id,
                            "unavailable",
                            reason=reason,
                        )
                        continue
                    except Exception as exc:
                        self.supply_font_resource(
                            current.operation_id,
                            item.request_id,
                            "unavailable",
                            reason=str(exc) or "font-fetch-failed",
                        )
                        continue
                    if cancel is not None:
                        cancel.check()
                    self.supply_font_resource(
                        current.operation_id,
                        item.request_id,
                        "supplied",
                        data=data,
                    )
                if cancel is not None:
                    cancel.check()
                outcome = self._call_raw_outcome(
                    {"operation": "resumeFontOperation", "operationId": current.operation_id},
                    (),
                )
                if isinstance(outcome, FontPendingEnvelope):
                    current = outcome
                    active_op = outcome.operation_id
                    continue
                active_op = None
                return outcome
        finally:
            if active_op is not None:
                try:
                    self._call_raw_outcome(
                        {"operation": "cancelFontOperation", "operationId": active_op},
                        (),
                    )
                except Exception:
                    pass

    def call_json(
        self,
        request: Mapping[str, object],
        attachments: Sequence[bytes] = (),
        *,
        cancel: CancelToken | None = None,
    ) -> object:
        if cancel is not None:
            cancel.check()
        outcome = self._call_raw_outcome(request, attachments)
        if isinstance(outcome, FontPendingEnvelope):
            return self._drive_pull(outcome, cancel=cancel)
        return outcome

    def call_with_ranges(
        self,
        request: Mapping[str, object],
        attachments: Sequence[bytes],
        reader: RangeReader,
        *,
        cancel: CancelToken | None = None,
    ) -> object:
        supply_op = _SUPPLY_RANGE_OP.get(self._format_code)
        if supply_op is None:
            raise InvalidArgumentError(
                f"Session format {self._format_code.name.lower()} does not support ranged reads"
            )
        prev_progress = ""
        for _ in range(MAX_RANGE_STEPS):
            if cancel is not None:
                cancel.check()
            try:
                return self.call_json(request, attachments)
            except InputError as err:
                if err.code == "source-range-required":
                    offset, length = parse_range_required(
                        {"code": err.code, "part": err.part, "offset": err.offset, "message": err.message}
                    )
                    chunk = reader.read_at(offset, length)
                    if cancel is not None:
                        cancel.check()
                    supply_req: dict[str, object] = (
                        {"operation": supply_op, "offset": offset, "bytes": 0}
                        if self._format_code == FormatCode.INSPECT
                        else {"operation": supply_op, "bytes": 0}
                    )
                    self.call_json(supply_req, (chunk,))
                    continue
                if err.code == "row-index-required":
                    key = f"{err.part}:{err.offset}"
                    if key == prev_progress:
                        raise
                    prev_progress = key
                    continue
                raise
        raise BudgetExceededError("Exceeded maximum source range retry steps", code="limit-exceeded")

    def take_output(self, slot: int) -> bytes | None:
        return self._handle.take_output(slot)

    def execute(
        self,
        command: Command[TResult],
        *,
        cancel: CancelToken | None = None,
    ) -> TResult:
        """Execute a generated typed command, validating format match and preserving `TResult`."""
        if self._format is None or self._format != command.format:
            actual = self._format if self._format is not None else self._format_code.name.lower()
            raise InvalidArgumentError(
                f"Command {command.operation} requires format {command.format}, but session is {actual}"
            )
        payload = command.to_request_dict()
        attachments = command.attachments()
        result = self.call_json(payload, attachments, cancel=cancel)
        return cast(TResult, result)

    def save_bytes(self, revision: int = 0) -> bytes:
        if self._format is None:
            raise InvalidArgumentError(f"{self._format_code.name.lower()} session cannot be saved")
        if self._format == "docx":
            req: dict[str, object] = {"operation": "saveDocx"}
        elif self._format == "xlsx":
            req = {"operation": "saveXlsx"}
        elif self._format == "pptx":
            req = {"operation": "savePptx", "revision": revision}
        else:
            req = {"operation": "savePdf", "revision": revision}
        reply = self.call_json(req)
        if not isinstance(reply, dict):
            raise InternalError("Save response missing output slot", code="missing-output-slot")
        slot = reply.get("bytes")
        if not isinstance(slot, int) or isinstance(slot, bool):
            raise InternalError('Save response missing output slot field "bytes"', code="missing-output-slot")
        data = self.take_output(slot)
        if data is None:
            raise InternalError(f"Save output slot {slot} was empty or already consumed", code="missing-output-bytes")
        return data

    def save_to(self, dest: str | os.PathLike[str], revision: int = 0, *, force: bool = False) -> None:
        """Serialize, independently verify, and atomically write the document preserving original on failure."""
        if self._format is None:
            raise InvalidArgumentError(f"{self._format_code.name.lower()} session cannot be saved")
        data = self.save_bytes(revision)
        atomic_write_bytes(dest, data, self._format, force=force, source_path=self._source_path)

    def _open_bytes(
        self,
        data: bytes,
        *,
        password: str | None = None,
        cancel: CancelToken | None = None,
    ) -> object:
        if cancel is not None:
            cancel.check()
        if len(data) > WASMOFFICE_INPUT_BYTE_BUDGET:
            raise BudgetExceededError(f"Input bytes ({len(data)}) exceed 256 MiB budget")
        if self._format == "docx":
            budget = self.call_json({"operation": "budget"}, cancel=cancel)
            req: dict[str, object] = {"operation": "openDocx", "bytes": 0, "budget": budget}
            if password is not None:
                req["password"] = password
            return self.call_json(req, (data,), cancel=cancel)
        if self._format == "xlsx":
            budget = self.call_json({"operation": "budget"}, cancel=cancel)
            seed = _random_seed_32()
            req = {"operation": "openXlsx", "bytes": 0, "randomSeed": 1, "budget": budget}
            return self.call_json(req, (data, seed), cancel=cancel)
        if self._format == "pptx":
            budget = self.call_json({"operation": "budget"}, cancel=cancel)
            req = {"operation": "openPptx", "bytes": 0, "budget": budget}
            return self.call_json(req, (data,), cancel=cancel)
        if self._format == "pdf":
            budget = self.call_json({"operation": "defaultPdfBudget"}, cancel=cancel)
            req = {"operation": "openPdf", "bytes": 0, "budget": budget}
            if password is not None:
                req["password"] = password
            return self.call_json(req, (data,), cancel=cancel)
        raise InvalidArgumentError(f"Cannot open bytes on {self._format_code.name.lower()} session")


def _inspect_quick_reader(
    lib: _NativeLibrary,
    reader: RangeReader,
    filename: str,
    *,
    max_read_bytes: int | None,
    max_range_requests: int | None,
    cancel: CancelToken | None,
) -> dict[str, object]:
    handle = lib.create_context(FormatCode.INSPECT)
    with DocumentSession(handle, FormatCode.INSPECT, None) as session:
        start_req: dict[str, object] = {
            "operation": "startInspectReader",
            "size": len(reader),
            "filename": filename,
        }
        if max_read_bytes is not None:
            start_req["maxReadBytes"] = max_read_bytes
        if max_range_requests is not None:
            start_req["maxRangeRequests"] = max_range_requests
        session.call_json(start_req, cancel=cancel)
        step_req: dict[str, object] = {"operation": "stepInspectReader"}
        for _ in range(MAX_RANGE_STEPS):
            if cancel is not None and cancel.is_cancelled:
                session.call_json({"operation": "cancelInspectReader"})
                cancel.check()
            try:
                report = session.call_json(step_req)
                if isinstance(report, dict):
                    return _normalize_probe_case(cast(dict[str, object], report))
                raise InternalError("Inspect returned non-object report", code="invalid-inspect-report")
            except InputError as err:
                if err.code == "source-range-required":
                    offset, length = parse_range_required(
                        {"code": err.code, "part": err.part, "offset": err.offset, "message": err.message}
                    )
                    try:
                        chunk = reader.read_at(offset, length)
                    except Exception:
                        try:
                            session.call_json({"operation": "cancelInspectReader"})
                        except Exception:
                            pass
                        raise
                    if cancel is not None and cancel.is_cancelled:
                        session.call_json({"operation": "cancelInspectReader"})
                        cancel.check()
                    session.call_json({"operation": "supplyInspectRange", "offset": offset, "bytes": 0}, (chunk,))
                    continue
                try:
                    session.call_json({"operation": "cancelInspectReader"})
                except Exception:
                    pass
                raise
        try:
            session.call_json({"operation": "cancelInspectReader"})
        except Exception:
            pass
        raise BudgetExceededError("Inspect exceeded maximum source range requests", code="limit-exceeded")


def _normalize_probe_case(report: dict[str, object]) -> dict[str, object]:
    out = dict(report)
    for key in ("format", "status"):
        val = out.get(key)
        if isinstance(val, str):
            out[key] = val.lower()
    return out


def _read_all_from_reader(reader: RangeReader) -> bytes:
    total = len(reader)
    if total > WASMOFFICE_INPUT_BYTE_BUDGET:
        raise BudgetExceededError(f"Input reader ({total} bytes) exceeds 256 MiB budget")
    if total == 0:
        return b""
    chunks: list[bytes] = []
    pos = 0
    while pos < total:
        take = min(MAX_SINGLE_RANGE_BYTES, total - pos)
        chunk = reader.read_at(pos, take)
        if not chunk:
            raise InputError(f"Unexpected EOF from RangeReader at offset {pos}", code="truncated-source")
        chunks.append(chunk)
        pos += len(chunk)
    return b"".join(chunks)


def inspect(
    source: str | os.PathLike[str] | bytes | RangeReader,
    *,
    mode: Literal["quick", "full"] = "quick",
    filename: str = "document",
    password: str | None = None,
    font_pack: str | os.PathLike[str] | None = None,
    max_read_bytes: int | None = None,
    max_range_requests: int | None = None,
    cancel: CancelToken | None = None,
    library_path: str | os.PathLike[str] | None = None,
) -> dict[str, object]:
    """Inspect a path, `bytes`, or 64-bit `RangeReader` in `'quick'` or `'full'` mode."""
    if cancel is not None:
        cancel.check()
    lib = load_native_library(library_path)
    full_bytes: bytes | None = None

    if isinstance(source, (bytes, bytearray, memoryview)):
        raw = bytes(source)
        if len(raw) > WASMOFFICE_INPUT_BYTE_BUDGET:
            raise BudgetExceededError(f"Inspect input ({len(raw)} bytes) exceeds 256 MiB budget")
        full_bytes = raw
        handle = lib.create_context(FormatCode.INSPECT)
        with DocumentSession(handle, FormatCode.INSPECT, None) as session:
            req: dict[str, object] = {"operation": "inspectBytes", "bytes": 0, "filename": filename}
            if max_read_bytes is not None:
                req["maxReadBytes"] = max_read_bytes
            if max_range_requests is not None:
                req["maxRangeRequests"] = max_range_requests
            report = session.call_json(req, (raw,), cancel=cancel)
            if not isinstance(report, dict):
                raise InternalError("Inspect returned non-object report", code="invalid-inspect-report")
            quick = _normalize_probe_case(cast(dict[str, object], report))
    elif isinstance(source, (str, os.PathLike)):
        path = Path(source)
        eff_name = path.name or filename
        with FileRangeReader(path) as reader:
            quick = _inspect_quick_reader(
                lib,
                reader,
                eff_name,
                max_read_bytes=max_read_bytes,
                max_range_requests=max_range_requests,
                cancel=cancel,
            )
            if mode == "full":
                if len(reader) > WASMOFFICE_INPUT_BYTE_BUDGET:
                    raise BudgetExceededError(f"Full inspect of {path} exceeds 256 MiB budget")
                full_bytes = path.read_bytes()
    else:
        quick = _inspect_quick_reader(
            lib,
            source,
            filename,
            max_read_bytes=max_read_bytes,
            max_range_requests=max_range_requests,
            cancel=cancel,
        )
        if mode == "full":
            full_bytes = _read_all_from_reader(source)

    if mode != "full":
        return quick
    raw_fmt = quick.get("format")
    detected = _as_format(raw_fmt) if isinstance(raw_fmt, str) else None
    if detected is None or full_bytes is None:
        return quick
    with open_document(
        full_bytes,
        format=detected,
        password=password,
        font_pack=font_pack,
        cancel=cancel,
        library_path=library_path,
    ) as session:
        if detected == "docx":
            full_req: dict[str, object] = {"operation": "inspectDocxFull", "quickOnly": False}
        elif detected == "xlsx":
            full_req = {"operation": "inspectXlsxFull", "quickOnly": False}
        elif detected == "pptx":
            full_req = {"operation": "inspectPptxFull", "quickOnly": False}
        else:
            full_req = {"operation": "inspectPdfFull"}
        if detected != "pdf" and max_read_bytes is not None:
            full_req["maxReadBytes"] = max_read_bytes
        full_report = session.call_json(full_req, cancel=cancel)
    merged: dict[str, object] = dict(quick)
    merged["quick"] = quick
    merged["full"] = full_report
    return merged


def create_document(
    format: Format,
    *,
    width: float = 612.0,
    height: float = 792.0,
    font_pack: str | os.PathLike[str] | None = None,
    library_path: str | os.PathLike[str] | None = None,
) -> DocumentSession:
    """Create a blank isolated document session for `docx`, `xlsx`, `pptx`, or `pdf`."""
    lib = load_native_library(library_path)
    code = _FORMAT_TO_CODE[format]
    session = DocumentSession(lib.create_context(code), code, format)
    try:
        if font_pack is not None:
            session.load_font_pack(font_pack)
        if format == "docx":
            budget = session.call_json({"operation": "budget"})
            session.call_json({"operation": "createDocx", "budget": budget})
        elif format == "xlsx":
            budget = session.call_json({"operation": "budget"})
            session.call_json({"operation": "createXlsx", "budget": budget, "randomSeed": 0}, (_random_seed_32(),))
        elif format == "pptx":
            budget = session.call_json({"operation": "budget"})
            session.call_json({"operation": "createPptx", "budget": budget})
        else:
            budget = session.call_json({"operation": "defaultPdfBudget"})
            session.call_json({"operation": "createPdf", "width": width, "height": height, "budget": budget})
        return session
    except BaseException:
        session.close()
        raise


def open_document(
    source: str | os.PathLike[str] | bytes | RangeReader,
    *,
    format: Format | None = None,
    password: str | None = None,
    filename: str | None = None,
    font_pack: str | os.PathLike[str] | None = None,
    cancel: CancelToken | None = None,
    library_path: str | os.PathLike[str] | None = None,
) -> DocumentSession:
    """Open a document from a file path, `bytes`, or custom 64-bit `RangeReader`."""
    if cancel is not None:
        cancel.check()
    lib = load_native_library(library_path)
    source_path: Path | None = None
    detected: Format | None = format
    raw_bytes: bytes

    if isinstance(source, (bytes, bytearray, memoryview)):
        raw_bytes = bytes(source)
        if len(raw_bytes) > WASMOFFICE_INPUT_BYTE_BUDGET:
            raise BudgetExceededError(f"Input bytes ({len(raw_bytes)}) exceed 256 MiB budget")
        if detected is None:
            if filename:
                detected = _EXT_TO_FORMAT.get(Path(filename).suffix.lower())
            if detected is None:
                probe = inspect(raw_bytes, filename=filename or "document", cancel=cancel, library_path=library_path)
                raw_fmt = probe.get("format")
                detected = _as_format(raw_fmt) if isinstance(raw_fmt, str) else None
    elif isinstance(source, (str, os.PathLike)):
        source_path = Path(source)
        if not source_path.exists():
            raise NotFoundError(f"Input file not found: {source_path}")
        if not source_path.is_file():
            raise InputError(f"Input path is not a regular file: {source_path}", code="invalid-source")
        size = source_path.stat().st_size
        if size > WASMOFFICE_INPUT_BYTE_BUDGET:
            raise BudgetExceededError(f"Input file {source_path} ({size} bytes) exceeds 256 MiB budget")
        if detected is None:
            detected = _EXT_TO_FORMAT.get(source_path.suffix.lower())
            if detected is None:
                probe = inspect(source_path, cancel=cancel, library_path=library_path)
                raw_fmt = probe.get("format")
                detected = _as_format(raw_fmt) if isinstance(raw_fmt, str) else None
        raw_bytes = source_path.read_bytes()
    else:
        if detected is None:
            probe = inspect(source, filename=filename or "document", cancel=cancel, library_path=library_path)
            raw_fmt = probe.get("format")
            detected = _as_format(raw_fmt) if isinstance(raw_fmt, str) else None
        raw_bytes = _read_all_from_reader(source)

    if detected is None:
        raise InputError("Could not detect supported document format (docx/xlsx/pptx/pdf)", code="unsupported-format")

    code = _FORMAT_TO_CODE[detected]
    session = DocumentSession(lib.create_context(code), code, detected)
    session._source_path = source_path
    try:
        if font_pack is not None:
            session.load_font_pack(font_pack)
        session._open_bytes(raw_bytes, password=password, cancel=cancel)
        return session
    except BaseException:
        session.close()
        raise


def import_external(
    source: str | os.PathLike[str] | bytes,
    *,
    format: str | None = None,
    prefer_preview: bool = False,
    budget: Mapping[str, int] | None = None,
    cancel: CancelToken | None = None,
    library_path: str | os.PathLike[str] | None = None,
) -> ImportResult:
    """Convert an external document format (ODF, RTF, HWPX, EML, iWork, etc.) using `Format::Importer`."""
    if cancel is not None:
        cancel.check()
    if isinstance(source, (bytes, bytearray, memoryview)):
        raw_bytes = bytes(source)
    else:
        path = Path(source)
        if not path.exists():
            raise NotFoundError(f"Input file not found: {path}")
        if not path.is_file():
            raise InputError(f"Input path is not a regular file: {path}", code="invalid-source")
        if path.stat().st_size > WASMOFFICE_INPUT_BYTE_BUDGET:
            raise BudgetExceededError(f"Import input {path} exceeds 256 MiB budget")
        raw_bytes = path.read_bytes()

    if len(raw_bytes) > WASMOFFICE_INPUT_BYTE_BUDGET:
        raise BudgetExceededError(f"Import input ({len(raw_bytes)} bytes) exceeds 256 MiB budget")

    lib = load_native_library(library_path)
    handle = lib.create_context(FormatCode.IMPORTER)
    with DocumentSession(handle, FormatCode.IMPORTER, None) as session:
        req: dict[str, object] = {
            "operation": "importBytes",
            "bytes": 0,
            "preferPreview": prefer_preview,
        }
        if format is not None and format.strip():
            req["format"] = format.strip()
        if budget is not None:
            req["budget"] = dict(budget)
        reply = session.call_json(req, (raw_bytes,), cancel=cancel)
        if not isinstance(reply, dict):
            raise InternalError("Importer returned non-object response", code="invalid-bridge-envelope")
        package_bytes = session.take_output(0)
        if package_bytes is None:
            raise InternalError("Importer output slot 0 was empty", code="missing-output-bytes")
        preview_only = bool(reply.get("previewOnly", False))
        preview_available = bool(reply.get("previewAvailable", False))
        preview_pdf = session.take_output(1) if (not preview_only and preview_available) else None
        target = reply.get("targetFormat")
        return ImportResult(
            target_format=target if isinstance(target, str) else "",
            template=bool(reply.get("template", False)),
            preview_only=preview_only,
            preview_available=preview_available,
            package_bytes=package_bytes,
            preview_pdf_bytes=preview_pdf,
            diagnostics=reply.get("diagnostics", []),
            loss_report=reply.get("lossReport", []),
        )


__all__ = [
    "BytesRangeReader",
    "DEFAULT_MAX_FETCH_ROUNDS_PER_STAGE",
    "DocumentSession",
    "EXPECTED_ABI_VERSION",
    "EXPECTED_SDK_VERSION",
    "FileRangeReader",
    "FontPackSource",
    "FontPendingEnvelope",
    "ImportResult",
    "RangeReader",
    "WASMOFFICE_INPUT_BYTE_BUDGET",
    "atomic_write_bytes",
    "create_document",
    "import_external",
    "inspect",
    "is_font_pending_envelope",
    "load_font_pack",
    "open_document",
    "parse_pending_envelope",
    "parse_range_required",
    "verify_output_bytes",
]
