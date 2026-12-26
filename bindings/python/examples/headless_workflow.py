"""Headless Python SDK workflow without a browser.

Demonstrates:
1. External format conversion (RTF -> DOCX) via `import_external`.
2. Read-only text extraction via typed `ExtractDocxTextCommand`.
3. XLSX formula edit and atomic save via typed commands.

Run:
  WASMOFFICE_NATIVE_LIB=/path/to/libwasmoffice_native.so \
    PYTHONPATH=bindings/python/src python3 bindings/python/examples/headless_workflow.py
"""

from __future__ import annotations

import json
import tempfile
from pathlib import Path

from wasmoffice import create_document, import_external, open_document, protocol


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="wasmoffice-py-demo-") as tmp:
        out_dir = Path(tmp)

        # 1. External format conversion (no browser required).
        rtf_bytes = rb"{\rtf1\ansi Headless Python SDK conversion demo}"
        imported = import_external(rtf_bytes, format="rtf")
        docx_path = out_dir / "converted.docx"
        docx_path.write_bytes(imported.package_bytes)

        # 2. Read-only text extraction from the converted DOCX.
        with open_document(docx_path) as doc_session:
            extracted = doc_session.execute(protocol.ExtractDocxTextCommand())

        # 3. Create XLSX, write formula, save atomically, reopen and inspect calculated value.
        xlsx_path = out_dir / "budget.xlsx"
        with create_document("xlsx") as wb:
            query = wb.execute(protocol.QueryXlsxCommand(request=protocol.QueryXlsxRequest()))
            sheet_id = query["sheets"][0]["id"]
            rev = query["revision"]
            rev = wb.execute(
                protocol.SetXlsxCellCommand(
                    request=protocol.SetXlsxCellRequest(
                        revision=rev, sheet=sheet_id, address="A1", value="15", literal=False
                    )
                )
            )["revision"]
            rev = wb.execute(
                protocol.SetXlsxCellCommand(
                    request=protocol.SetXlsxCellRequest(
                        revision=rev, sheet=sheet_id, address="A2", value="27", literal=False
                    )
                )
            )["revision"]
            rev = wb.execute(
                protocol.SetXlsxCellCommand(
                    request=protocol.SetXlsxCellRequest(
                        revision=rev, sheet=sheet_id, address="A3", value="=SUM(A1:A2)", literal=False
                    )
                )
            )["revision"]
            wb.save_to(xlsx_path, revision=rev, force=True)

        with open_document(xlsx_path) as wb_check:
            q2 = wb_check.execute(protocol.QueryXlsxCommand(request=protocol.QueryXlsxRequest()))
            cell = wb_check.execute(
                protocol.GetXlsxCellCommand(
                    request=protocol.GetXlsxCellRequest(sheet=q2["sheets"][0]["id"], address="A3")
                )
            )

        print(
            json.dumps(
                {
                    "convertedFormat": imported.target_format,
                    "extractedText": extracted["text"].strip(),
                    "xlsxFormulaCell": cell,
                },
                indent=2,
            )
        )


if __name__ == "__main__":
    main()
