# @wasmoffice/dsh-wasmoffice

Local-first Office suite for DeepSeek Harness (DSH): open, preview, edit, and save **DOCX, XLSX, PPTX, and PDF** files in the standardized right-sidebar tab, with live agent updates.

## Supported Formats

- **DOCX**: Rich text, tables, comments, and tracked edits.
- **XLSX**: Spreadsheets, formula evaluation, and charts.
- **PPTX**: Slides with live page-by-page draft preview, editing, and visual assets.
- **PDF**: Reading, annotations, forms, and redaction.

## Highlights

- **Right-sidebar preview & edit**: Open workspace documents in standardized DSH tabs with format icons, switch between Preview and Edit, and save changes atomically back to the workspace.
- **Agent tools & skills**: Exposes structured Office tools and delayed-disclosure skills (`office`, `office-docx`, `office-xlsx`, `office-pptx`, `wasmoffice-slides`) backed by `@wasmoffice/agent-core` and `@wasmoffice/agent-mcp`.
- **Zero external runtime**: Runs on WasmOffice's local MoonBit/WasmGC engine with no headless browser or remote transcoding services.

## Links

- [WasmOffice Documentation](https://wasmoffice.dev/)
- [Source Repository](https://github.com/elliothux/wasmoffice)
