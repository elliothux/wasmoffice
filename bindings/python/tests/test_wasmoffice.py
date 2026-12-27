"""Comprehensive test suite for the wasmoffice Python SDK."""

from __future__ import annotations

import os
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
DEFAULT_LIB = REPO_ROOT / "modules" / "ffi-native" / "_build" / "native" / "release" / "libwasmoffice_native.so"


def _native_lib() -> Path:
    env = os.environ.get("WASMOFFICE_NATIVE_LIB")
    candidate = Path(env) if env else DEFAULT_LIB
    if not candidate.is_file():
        pytest.skip(f"Native library not yet built: {candidate}")
    return candidate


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
    missing = tmp_path / "does-not-exist.so"
    with pytest.raises(LibraryError):
        open_document(b"fake", format="docx", library_path=missing)

    monkeypatch.setenv("WASMOFFICE_NATIVE_LIB", str(missing))
    with pytest.raises(LibraryError):
        create_document("docx")
    monkeypatch.delenv("WASMOFFICE_NATIVE_LIB", raising=False)

    # Compile a tiny stub shared library returning wrong ABI version (99).
    stub_c = tmp_path / "bad_abi.c"
    stub_so = tmp_path / "libbad_abi.so"
    stub_c.write_text(
        """
#include <stddef.h>
#include <stdint.h>
int32_t wasmoffice_abi_version(void) { return 99; }
const char *wasmoffice_sdk_version(void) { return "0.0.5"; }
int32_t wasmoffice_init(void) { return 0; }
int32_t wasmoffice_context_new(int32_t f, void **o) { *o = NULL; return 1; }
int32_t wasmoffice_context_close(void *c) { return 0; }
void wasmoffice_context_free(void *c) {}
int32_t wasmoffice_context_is_closed(const void *c) { return 1; }
int32_t wasmoffice_add_font(void *c, const uint8_t *fp, size_t fl, const uint8_t *ip, size_t il, void *out) { return 1; }
int32_t wasmoffice_call(void *c, const uint8_t *rp, size_t rl, const void *att, size_t ac, void *out) { return 1; }
int32_t wasmoffice_take_output(void *c, int32_t slot, void *out, int32_t *found) { return 1; }
int32_t wasmoffice_last_error(const void *c, const uint8_t **ptr, size_t *len) { return 1; }
void wasmoffice_bytes_free(void *b) {}
""".lstrip()
    )
    subprocess.run(["gcc", "-shared", "-fPIC", "-o", str(stub_so), str(stub_c)], check=True)
    with pytest.raises(LibraryError, match="ABI mismatch"):
        create_document("docx", library_path=stub_so)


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


def test_negative_mypy_rejects_mismatched_command_result() -> None:
    mypy_bin = Path("/opt/pipx/bin/mypy")
    if not mypy_bin.is_file():
        pytest.skip("mypy not installed")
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
            [str(mypy_bin), "--strict", str(bad)],
            env=env,
            capture_output=True,
            text=True,
        )
        assert proc.returncode != 0, f"mypy unexpectedly accepted mismatched type:\n{proc.stdout}\n{proc.stderr}"
