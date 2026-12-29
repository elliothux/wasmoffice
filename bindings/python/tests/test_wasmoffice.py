"""Comprehensive test suite for the wasmoffice Python SDK."""

from __future__ import annotations

import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import pytest

from wasmoffice import (
    BudgetExceededError,
    BytesRangeReader,
    CancelledError,
    CancelToken,
    ClosedSessionError,
    DocumentSession,
    EXPECTED_ABI_VERSION,
    EXPECTED_SDK_VERSION,
    FileRangeReader,
    InputError,
    InvalidArgumentError,
    LibraryError,
    OutputError,
    WASMOFFICE_INPUT_BYTE_BUDGET,
    atomic_write_bytes,
    create_document,
    import_external,
    inspect,
    open_document,
    parse_range_required,
    protocol,
    verify_output_bytes,
)
from wasmoffice._native import FormatCode, load_native_library, reset_library_cache

REPO_ROOT = Path(__file__).resolve().parents[3]


def _shared_lib_spec() -> tuple[str, str]:
    if sys.platform == "darwin":
        return "libwasmoffice_native.dylib", ".dylib"
    if sys.platform.startswith("win"):
        return "wasmoffice_native.dll", ".dll"
    return "libwasmoffice_native.so", ".so"


DEFAULT_LIB_NAME, SHARED_LIB_SUFFIX = _shared_lib_spec()
DEFAULT_LIB = REPO_ROOT / "modules" / "ffi-native" / "_build" / "native" / "release" / DEFAULT_LIB_NAME


def _native_lib() -> Path:
    env = os.environ.get("WASMOFFICE_NATIVE_LIB")
    candidate = Path(env) if env else DEFAULT_LIB
    if not candidate.is_file():
        pytest.fail(f"Native library not built: {candidate}")
    return candidate


def _compile_stub_shared_lib(stub_c: Path, stub_lib: Path) -> None:
    if sys.platform.startswith("win"):
        for compiler in ("cl", "gcc", "clang"):
            resolved = shutil.which(compiler)
            if resolved is None:
                continue
            if compiler == "cl":
                cmd = [resolved, "/nologo", "/LD", f"/Fe:{stub_lib}", str(stub_c)]
            else:
                cmd = [resolved, "-shared", "-o", str(stub_lib), str(stub_c)]
            subprocess.run(cmd, check=True)
            return
        pytest.fail("No C compiler found on PATH (expected cl, gcc, or clang) to compile bad-ABI stub")

    for compiler in ("cc", "clang", "gcc"):
        resolved = shutil.which(compiler)
        if resolved is None:
            continue
        if sys.platform == "darwin":
            cmd = [resolved, "-dynamiclib", "-o", str(stub_lib), str(stub_c)]
        else:
            cmd = [resolved, "-shared", "-fPIC", "-o", str(stub_lib), str(stub_c)]
        subprocess.run(cmd, check=True)
        return
    pytest.fail("No C compiler found on PATH (expected cc, clang, or gcc) to compile bad-ABI stub")


def test_parse_range_required_64bit_and_bounds() -> None:
    assert parse_range_required({"part": "5000000000:4096", "offset": -1}) == (5_000_000_000, 4096)
    assert parse_range_required({"part": "1234", "offset": 65536}) == (65536, 1234)
    assert parse_range_required({"part": "18446744073709551615:1", "offset": -1}) == (
        18_446_744_073_709_551_615,
        1,
    )
    with pytest.raises(InputError):
        parse_range_required({"part": "100", "offset": -1})
    with pytest.raises(InputError):
        parse_range_required({"part": "0:0", "offset": -1})
    with pytest.raises(BudgetExceededError):
        parse_range_required({"part": "0:67108865", "offset": -1})


def test_missing_library_and_abi_mismatch_fail_immediately(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    reset_library_cache()
    missing = tmp_path / f"does-not-exist{SHARED_LIB_SUFFIX}"
    with pytest.raises(LibraryError):
        open_document(b"fake", format="docx", library_path=missing)

    monkeypatch.setenv("WASMOFFICE_NATIVE_LIB", str(missing))
    with pytest.raises(LibraryError):
        create_document("docx")
    monkeypatch.delenv("WASMOFFICE_NATIVE_LIB", raising=False)

    # Compile a tiny stub shared library returning wrong ABI version (99).
    stub_c = tmp_path / "bad_abi.c"
    stub_lib = tmp_path / f"libbad_abi{SHARED_LIB_SUFFIX}"
    stub_c.write_text(
        f"""
#include <stddef.h>
#include <stdint.h>
#ifdef _WIN32
#define WO_EXPORT __declspec(dllexport)
#else
#define WO_EXPORT __attribute__((visibility("default")))
#endif
WO_EXPORT int32_t wasmoffice_abi_version(void) {{ return 99; }}
WO_EXPORT const char *wasmoffice_sdk_version(void) {{ return "{EXPECTED_SDK_VERSION}"; }}
WO_EXPORT int32_t wasmoffice_init(void) {{ return 0; }}
WO_EXPORT int32_t wasmoffice_context_new(int32_t f, void **o) {{ *o = NULL; return 1; }}
WO_EXPORT int32_t wasmoffice_context_close(void *c) {{ return 0; }}
WO_EXPORT void wasmoffice_context_free(void *c) {{}}
WO_EXPORT int32_t wasmoffice_context_is_closed(const void *c) {{ return 1; }}
WO_EXPORT int32_t wasmoffice_add_font(void *c, const uint8_t *fp, size_t fl, const uint8_t *ip, size_t il, void *out) {{ return 1; }}
WO_EXPORT int32_t wasmoffice_call(void *c, const uint8_t *rp, size_t rl, const void *att, size_t ac, void *out) {{ return 1; }}
WO_EXPORT int32_t wasmoffice_take_output(void *c, int32_t slot, void *out, int32_t *found) {{ return 1; }}
WO_EXPORT int32_t wasmoffice_last_error(const void *c, const uint8_t **ptr, size_t *len) {{ return 1; }}
WO_EXPORT void wasmoffice_bytes_free(void *b) {{}}
""".lstrip()
    )
    _compile_stub_shared_lib(stub_c, stub_lib)
    with pytest.raises(LibraryError, match="ABI mismatch"):
        create_document("docx", library_path=stub_lib)


def test_atomic_save_preserves_original_on_failure(tmp_path: Path) -> None:
    dest = tmp_path / "doc.pdf"
    valid_pdf = b"%PDF-1.7\n1 0 obj\n<<>>\nendobj\n%%EOF\n"
    atomic_write_bytes(dest, valid_pdf, "pdf", force=False)
    assert dest.read_bytes() == valid_pdf

    with pytest.raises(InvalidArgumentError):
        atomic_write_bytes(dest, valid_pdf, "pdf", force=False)

    with pytest.raises(OutputError):
        atomic_write_bytes(dest, b"CORRUPT", "pdf", force=True)
    assert dest.read_bytes() == valid_pdf

    # Input/output overlap refused.
    with pytest.raises(InvalidArgumentError):
        atomic_write_bytes(dest, valid_pdf, "pdf", force=True, source_path=dest)

    leftovers = [p for p in tmp_path.iterdir() if ".tmp" in p.name]
    assert leftovers == []


def test_four_format_roundtrip_and_typed_mismatch(tmp_path: Path) -> None:
    lib = _native_lib()

    # DOCX
    docx_path = tmp_path / "sample.docx"
    with create_document("docx", library_path=lib) as s:
        assert s.abi_version == EXPECTED_ABI_VERSION
        assert s.sdk_version == EXPECTED_SDK_VERSION
        s.save_to(docx_path, force=True)
    verify_output_bytes("docx", docx_path.read_bytes())
    with open_document(docx_path, library_path=lib) as s:
        txt = s.execute(protocol.ExtractDocxTextCommand())
        assert isinstance(txt["text"], str)

    # XLSX: formula edit -> save -> reopen -> verify revision & formula
    xlsx_path = tmp_path / "sample.xlsx"
    with create_document("xlsx", library_path=lib) as s:
        q = s.execute(protocol.QueryXlsxCommand(request=protocol.QueryXlsxRequest()))
        sheet_id = q["sheets"][0]["id"]
        e1 = s.execute(
            protocol.SetXlsxCellCommand(
                request=protocol.SetXlsxCellRequest(
                    revision=q["revision"], sheet=sheet_id, address="A1", value="10", literal=False
                )
            )
        )
        e2 = s.execute(
            protocol.SetXlsxCellCommand(
                request=protocol.SetXlsxCellRequest(
                    revision=e1["revision"], sheet=sheet_id, address="A2", value="=A1*3", literal=False
                )
            )
        )
        assert e2["revision"] == q["revision"] + 2
        with pytest.raises(InvalidArgumentError):
            s.execute(protocol.ExtractDocxTextCommand())
        s.save_to(xlsx_path, revision=e2["revision"], force=True)

    with open_document(xlsx_path, library_path=lib) as s:
        q2 = s.execute(protocol.QueryXlsxCommand(request=protocol.QueryXlsxRequest()))
        cell = s.execute(
            protocol.GetXlsxCellCommand(
                request=protocol.GetXlsxCellRequest(sheet=q2["sheets"][0]["id"], address="A2")
            )
        )
        assert cell["formula"] in {"A1*3", "=A1*3"}

    # PPTX
    pptx_path = tmp_path / "sample.pptx"
    with create_document("pptx", library_path=lib) as s:
        s.save_to(pptx_path, force=True)
    with open_document(pptx_path, library_path=lib) as s:
        pq = s.execute(protocol.QueryPptxCommand())
        assert isinstance(pq["revision"], int)

    # PDF: create -> save -> reopen -> rotate -> save -> reopen
    pdf_path = tmp_path / "sample.pdf"
    with create_document("pdf", library_path=lib) as s:
        s.save_to(pdf_path, force=True)
    with open_document(pdf_path, library_path=lib) as s:
        fq = s.execute(protocol.QueryPdfCommand())
        page_id = fq["pages"][0]["id"]
        rotated = s.execute(
            protocol.RotatePdfPagesCommand(
                request=protocol.RotatePdfPagesRequest(revision=fq["revision"], pages=[page_id], degrees=90)
            )
        )
        rotated_pdf_path = tmp_path / "sample-rotated.pdf"
        with pytest.raises(InvalidArgumentError):
            s.save_to(pdf_path, revision=rotated["revision"], force=True)
        s.save_to(rotated_pdf_path, revision=rotated["revision"], force=True)
    verify_output_bytes("pdf", rotated_pdf_path.read_bytes())


def test_attachments_invalid_input_budget_cancel_and_multi_session(tmp_path: Path) -> None:
    lib = _native_lib()

    # Custom BytesRangeReader inspect + quick/full
    with create_document("pdf", library_path=lib) as s:
        pdf_bytes = s.save_bytes(0)
    probe = inspect(BytesRangeReader(pdf_bytes), filename="mem.pdf", library_path=lib)
    assert probe["format"] == "pdf"

    # Invalid input error classification
    with pytest.raises(InputError):
        open_document(b"not a real office file", format="docx", library_path=lib)

    # Empty attachment & multi-attachment path on an unopened DOCX context
    raw_handle = load_native_library(lib).create_context(FormatCode.DOCX)
    with DocumentSession(raw_handle, FormatCode.DOCX, "docx") as s:
        # Zero-byte attachment allowed by C ABI without crashing.
        with pytest.raises(InputError):
            s.call_json({"operation": "openDocx", "bytes": 0, "budget": s.call_json({"operation": "budget"})}, (b"",))
        # Multiple attachments accepted cleanly without pointer issues.
        with pytest.raises(InputError):
            s.call_json(
                {"operation": "openDocx", "bytes": 0, "budget": s.call_json({"operation": "budget"})},
                (b"bad", b"extra"),
            )

    # Budget rejection before entering runtime
    token = CancelToken()
    token.cancel()
    with pytest.raises(CancelledError):
        open_document(pdf_bytes, format="pdf", cancel=token, library_path=lib)

    # Oversized length rejected without allocating 256 MiB+1 buffer inside C runtime.
    with pytest.raises(BudgetExceededError):
        verify_len = WASMOFFICE_INPUT_BYTE_BUDGET + 1
        fake_reader = _OversizedReader(verify_len)
        open_document(fake_reader, format="pdf", library_path=lib)

    # Exception exit closes context deterministically
    leaked_session = None
    with pytest.raises(RuntimeError, match="boom"):
        with create_document("pdf", library_path=lib) as s:
            leaked_session = s
            raise RuntimeError("boom")
    assert leaked_session is not None
    assert leaked_session.is_closed
    with pytest.raises(ClosedSessionError):
        leaked_session.execute(protocol.QueryPdfCommand())

    # Multi-session repeated open/close release
    for _ in range(25):
        with open_document(pdf_bytes, format="pdf", library_path=lib) as s:
            assert not s.is_closed
            _ = s.execute(protocol.QueryPdfCommand())
        assert s.is_closed

    # External import (RTF -> DOCX)
    imported = import_external(rb"{\rtf1\ansi Python Importer Test}", format="rtf", library_path=lib)
    assert imported.target_format == "docx"
    with open_document(imported.package_bytes, format="docx", library_path=lib) as ds:
        out = ds.execute(protocol.ExtractDocxTextCommand())
        assert "Python Importer Test" in out["text"]


class _OversizedReader:
    def __init__(self, size: int) -> None:
        self._size = size

    def __len__(self) -> int:
        return self._size

    def read_at(self, offset: int, length: int) -> bytes:
        raise AssertionError("Should reject oversized reader before reading")


class _TrackingSparseReader:
    def __init__(self, size: int, *, cancel_on_read: CancelToken | None = None, short_read: bool = False) -> None:
        self._size = size
        self._cancel_on_read = cancel_on_read
        self._short_read = short_read
        self.requests: list[tuple[int, int]] = []

    def __len__(self) -> int:
        return self._size

    def read_at(self, offset: int, length: int) -> bytes:
        self.requests.append((offset, length))
        if self._cancel_on_read is not None:
            self._cancel_on_read.cancel()
            return b"\x00" * min(length, 16)
        if self._short_read:
            return b""
        if offset < 0 or offset > self._size or length > self._size - offset:
            raise InputError("Out of bounds range read", code="truncated-source")
        data = bytearray(length)
        if offset == 0 and length >= 4:
            data[0:4] = b"PK\x03\x04"
        # Return valid EOCD signature when tail is queried near the >4 GiB boundary.
        if offset + length >= self._size and length >= 22:
            data[-22:-18] = b"PK\x05\x06"
        return bytes(data)


def test_range_reader_64bit_sparse_short_oob_cancel_and_preservation(tmp_path: Path) -> None:
    lib = _native_lib()

    # 1. Real >4 GiB sparse file via truncate (zero allocated bulk blocks).
    sparse_size = 5_000_000_000
    sparse_path = tmp_path / "sparse-5gib.bin"
    marker = b"HI_OFFSET_64BIT!"
    marker_off = sparse_size - len(marker)
    with sparse_path.open("wb+") as fh:
        fh.truncate(sparse_size)
        fh.seek(marker_off)
        fh.write(marker)
    try:
        with FileRangeReader(sparse_path) as reader:
            assert len(reader) == sparse_size
            assert reader.read_at(marker_off, len(marker)) == marker
            # Out-of-bounds and negative range checks
            with pytest.raises(InputError):
                reader.read_at(sparse_size, 1)
            with pytest.raises(InputError):
                reader.read_at(sparse_size - 4, 8)
            with pytest.raises(InvalidArgumentError):
                reader.read_at(-1, 4)
            with pytest.raises(InvalidArgumentError):
                reader.read_at(0, -1)
            with pytest.raises(BudgetExceededError):
                reader.read_at(0, 64 * 1024 * 1024 + 1)
    finally:
        sparse_path.unlink(missing_ok=True)

    # BytesRangeReader OOB checks
    mem_reader = BytesRangeReader(b"0123456789")
    with pytest.raises(InputError):
        mem_reader.read_at(10, 1)
    with pytest.raises(InputError):
        mem_reader.read_at(8, 4)
    with pytest.raises(InvalidArgumentError):
        mem_reader.read_at(-1, 1)
    # BytesRangeReader checks bounds before the 64 MiB cap (FileRangeReader above covers >64 MiB in-bounds).
    with pytest.raises(InputError):
        mem_reader.read_at(0, 64 * 1024 * 1024 + 1)

    # 2. >4 GiB logical offset passed end-to-end through inspect()
    huge_reader = _TrackingSparseReader(sparse_size)
    report = inspect(huge_reader, mode="quick", filename="huge.docx", library_path=lib)
    assert isinstance(report, dict)
    assert any(off >= (1 << 32) for off, _ in huge_reader.requests), (
        f"Expected at least one >4 GiB logical offset request, got: {huge_reader.requests}"
    )

    # 3. Short read / unexpected EOF fails cleanly with InputError
    short_reader = _TrackingSparseReader(1024, short_read=True)
    with pytest.raises(InputError, match="Unexpected EOF"):
        open_document(short_reader, format="pdf", library_path=lib)

    # 4. Mid-transfer cancel during inspect stops cleanly with CancelledError
    mid_cancel = CancelToken()
    cancelling_reader = _TrackingSparseReader(sparse_size, cancel_on_read=mid_cancel)
    with pytest.raises(CancelledError):
        inspect(cancelling_reader, mode="quick", filename="huge.docx", cancel=mid_cancel, library_path=lib)
    assert len(cancelling_reader.requests) >= 1

    # 5. Original file bytes preserved on read-only inspect, failed overwrite, and stale revision save
    orig_pdf = tmp_path / "original.pdf"
    with create_document("pdf", library_path=lib) as s:
        pdf_bytes = s.save_bytes(0)
    orig_pdf.write_bytes(pdf_bytes)
    _ = inspect(orig_pdf, mode="quick", library_path=lib)
    assert orig_pdf.read_bytes() == pdf_bytes
    with open_document(orig_pdf, library_path=lib) as s:
        with pytest.raises(InvalidArgumentError):
            s.save_to(orig_pdf, revision=0, force=True)
    assert orig_pdf.read_bytes() == pdf_bytes
    with pytest.raises(InvalidArgumentError):
        with create_document("pdf", library_path=lib) as s:
            s.save_to(orig_pdf, revision=0, force=False)
    assert orig_pdf.read_bytes() == pdf_bytes
    assert [p for p in tmp_path.iterdir() if ".tmp" in p.name] == []


def test_negative_mypy_rejects_mismatched_command_result() -> None:
    mypy_path = shutil.which("mypy")
    if mypy_path is None:
        pytest.fail("mypy not found on PATH")
    with tempfile.TemporaryDirectory(prefix="wasmoffice-mypy-neg-") as tmp:
        bad = Path(tmp) / "bad_usage.py"
        bad.write_text(
            "from wasmoffice import open_document, protocol\n"
            "with open_document('a.xlsx') as s:\n"
            "    wrong: protocol.ExtractDocxTextResult = s.execute(\n"
            "        protocol.QueryXlsxCommand(request=protocol.QueryXlsxRequest())\n"
            "    )\n"
        )
        env = dict(os.environ)
        env["MYPYPATH"] = str(REPO_ROOT / "bindings" / "python" / "src")
        proc = subprocess.run(
            [mypy_path, "--strict", str(bad)],
            env=env,
            capture_output=True,
            text=True,
        )
        assert proc.returncode != 0, f"mypy unexpectedly accepted mismatched type:\n{proc.stdout}\n{proc.stderr}"
