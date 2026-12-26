//! `wasmoffice extract` subcommand reusing P28 structured extraction and P36 outline ops.

use std::path::Path;

use serde_json::{json, Value};
use wasmoffice_host::{Engine, Format, OpenSessionOptions, Session};

use crate::args::{ExtractArgs, ExtractMode};
use crate::exit::{CliError, EXIT_OK};
use crate::inspect::detect_format;

const MAX_EXTRACT_BATCH_SIZE: i64 = 64;
const DEFAULT_MAX_EXTRACT_BYTES: u64 = 1_048_576;

pub fn extract_revision(state: &Value) -> i64 {
    state
        .get("revision")
        .and_then(Value::as_i64)
        .or_else(|| {
            state
                .get("query")
                .and_then(|q| q.get("revision"))
                .and_then(Value::as_i64)
        })
        .unwrap_or(0)
}

fn resolve_default_sheet_id(session: &Session, requested: Option<&str>) -> Result<String, CliError> {
    let query = session
        .call_json(&json!({ "operation": "queryXlsx" }), &[])
        .map_err(CliError::from)?;
    let sheets = query
        .get("sheets")
        .and_then(Value::as_array)
        .ok_or_else(|| CliError::input("invalid-workbook", "queryXlsx returned no sheets array"))?;
    if sheets.is_empty() {
        return Err(CliError::input("empty-workbook", "Workbook contains no sheets"));
    }
    if let Some(target) = requested {
        for sheet in sheets {
            let id = sheet.get("id").and_then(Value::as_str).unwrap_or("");
            let name = sheet.get("name").and_then(Value::as_str).unwrap_or("");
            if id == target || name == target {
                return Ok(id.to_string());
            }
        }
        return Err(CliError::usage(
            "sheet-not-found",
            format!("Sheet \"{target}\" not found in workbook"),
        ));
    }
    for sheet in sheets {
        if sheet.get("state").and_then(Value::as_str) == Some("visible") {
            if let Some(id) = sheet.get("id").and_then(Value::as_str) {
                return Ok(id.to_string());
            }
        }
    }
    sheets[0]
        .get("id")
        .and_then(Value::as_str)
        .map(ToOwned::to_owned)
        .ok_or_else(|| CliError::input("invalid-workbook", "First sheet missing id"))
}

fn wrap_location(format: &str, revision: i64, anchor: Value) -> Value {
    json!({
        "protocolVersion": 1,
        "format": format,
        "revision": revision,
        "anchor": anchor,
    })
}

fn extract_docx_blocks(
    session: &Session,
    revision: i64,
    max_bytes: u64,
    from: Option<i64>,
    to: Option<i64>,
) -> Result<Value, CliError> {
    let start_idx = from.map(|f| f.saturating_sub(1)).unwrap_or(0);
    let mut index = start_idx;
    let mut blocks = Vec::new();
    let mut truncated = false;
    let mut end_reason = "complete".to_string();
    let mut out_rev = revision;

    loop {
        let req = json!({
            "operation": "extractDocxBlocks",
            "startIndex": index,
            "limit": MAX_EXTRACT_BATCH_SIZE,
            "maxBytes": max_bytes,
        });
        let res = session.call_json(&req, &[]).map_err(CliError::from)?;
        if let Some(r) = res.get("revision").and_then(Value::as_i64) {
            out_rev = r;
        }
        if let Some(arr) = res.get("blocks").and_then(Value::as_array) {
            for b in arr {
                let mut item = b.clone();
                if let Some(obj) = item.as_object_mut() {
                    let anchor = obj.remove("anchor").unwrap_or(Value::Null);
                    obj.insert("format".into(), Value::String("docx".into()));
                    obj.insert("location".into(), wrap_location("docx", out_rev, anchor));
                }
                blocks.push(item);
                if let Some(limit_to) = to {
                    if (blocks.len() as i64) >= limit_to.saturating_sub(start_idx) {
                        return Ok(json!({
                            "protocolVersion": 1,
                            "format": "docx",
                            "revision": out_rev,
                            "blocks": blocks,
                            "truncated": true,
                            "endReason": "range-limit",
                        }));
                    }
                }
            }
        }
        if res.get("truncated").and_then(Value::as_bool) == Some(true) {
            truncated = true;
        }
        if let Some(reason) = res.get("endReason").and_then(Value::as_str) {
            end_reason = reason.to_string();
        }
        if res.get("done").and_then(Value::as_bool).unwrap_or(true) {
            break;
        }
        let next = res.get("nextIndex").and_then(Value::as_i64).unwrap_or(index);
        if next <= index {
            return Err(CliError::internal(
                "cursor-stalled",
                "DOCX block extraction cursor failed to advance",
            ));
        }
        index = next;
    }

    Ok(json!({
        "protocolVersion": 1,
        "format": "docx",
        "revision": out_rev,
        "blocks": blocks,
        "truncated": truncated,
        "endReason": end_reason,
    }))
}

fn extract_xlsx_blocks(
    session: &Session,
    revision: i64,
    max_bytes: u64,
    sheet_filter: Option<&str>,
    from: Option<i64>,
    to: Option<i64>,
) -> Result<Value, CliError> {
    let resolved_sheet = match sheet_filter {
        Some(s) => Some(resolve_default_sheet_id(session, Some(s))?),
        None => None,
    };
    let mut sheet_idx = 0i64;
    let mut row = from.unwrap_or(1);
    let mut col = 1i64;
    let mut seg_idx: Option<i64> = None;
    let mut blocks = Vec::new();
    let mut merges_complete = true;
    let mut truncated = false;
    let mut end_reason = "complete".to_string();
    let mut out_rev = revision;

    loop {
        let mut req = json!({
            "operation": "extractXlsxBlocks",
            "startSheetIndex": sheet_idx,
            "startRow": row,
            "startCol": col,
            "limit": MAX_EXTRACT_BATCH_SIZE,
            "maxBytes": max_bytes,
        });
        if let Some(seg) = seg_idx {
            req["startSegmentIndex"] = Value::from(seg);
        }
        let res = session.call_json(&req, &[]).map_err(CliError::from)?;
        if let Some(r) = res.get("revision").and_then(Value::as_i64) {
            out_rev = r;
        }
        if res.get("mergesComplete").and_then(Value::as_bool) == Some(false) {
            merges_complete = false;
        }
        if let Some(arr) = res.get("blocks").and_then(Value::as_array) {
            for b in arr {
                let b_sheet_id = b.get("sheetId").and_then(Value::as_str).unwrap_or("");
                if let Some(ref want) = resolved_sheet {
                    if b_sheet_id != want.as_str() {
                        continue;
                    }
                }
                let b_row = b.get("row").and_then(Value::as_i64).unwrap_or(1);
                if let Some(f) = from {
                    if b_row < f {
                        continue;
                    }
                }
                if let Some(t) = to {
                    if b_row > t {
                        continue;
                    }
                }
                let mut item = b.clone();
                if let Some(obj) = item.as_object_mut() {
                    let loc_anchor = obj.get("location").cloned().unwrap_or(Value::Null);
                    obj.insert("format".into(), Value::String("xlsx".into()));
                    obj.insert("location".into(), wrap_location("xlsx", out_rev, loc_anchor));
                }
                blocks.push(item);
            }
        }
        if res.get("truncated").and_then(Value::as_bool) == Some(true) {
            truncated = true;
        }
        if let Some(reason) = res.get("endReason").and_then(Value::as_str) {
            end_reason = reason.to_string();
        }
        let done = res.get("done").and_then(Value::as_bool).unwrap_or(true);
        let next_sheet = res.get("nextSheetIndex").and_then(Value::as_i64);
        let next_row = res.get("nextRow").and_then(Value::as_i64);
        let next_col = res.get("nextCol").and_then(Value::as_i64);
        let next_seg = res.get("nextSegmentIndex").and_then(Value::as_i64);
        if done || next_sheet.is_none() || next_row.is_none() || next_col.is_none() {
            break;
        }
        let ns = next_sheet.unwrap_or(sheet_idx);
        let nr = next_row.unwrap_or(row);
        let nc = next_col.unwrap_or(col);
        if ns == sheet_idx && nr == row && nc == col && next_seg == seg_idx {
            return Err(CliError::internal(
                "cursor-stalled",
                "XLSX block extraction cursor failed to advance",
            ));
        }
        sheet_idx = ns;
        row = nr;
        col = nc;
        seg_idx = next_seg;
    }

    Ok(json!({
        "protocolVersion": 1,
        "format": "xlsx",
        "revision": out_rev,
        "blocks": blocks,
        "mergesComplete": merges_complete,
        "truncated": truncated,
        "endReason": end_reason,
    }))
}

fn extract_pptx_blocks(
    session: &Session,
    revision: i64,
    max_bytes: u64,
    from: Option<i64>,
    to: Option<i64>,
) -> Result<Value, CliError> {
    let mut slide = from.unwrap_or(1);
    let mut blocks = Vec::new();
    let mut truncated = false;
    let mut end_reason = "complete".to_string();
    let mut out_rev = revision;

    loop {
        if let Some(t) = to {
            if slide > t {
                truncated = true;
                end_reason = "range-limit".to_string();
                break;
            }
        }
        let req = json!({
            "operation": "extractPptxBlocks",
            "startSlide": slide,
            "limit": MAX_EXTRACT_BATCH_SIZE,
            "maxBytes": max_bytes,
        });
        let res = session.call_json(&req, &[]).map_err(CliError::from)?;
        if let Some(r) = res.get("revision").and_then(Value::as_i64) {
            out_rev = r;
        }
        if let Some(arr) = res.get("blocks").and_then(Value::as_array) {
            for b in arr {
                let s_idx = b.get("slideIndex").and_then(Value::as_i64).unwrap_or(slide);
                if let Some(t) = to {
                    if s_idx > t {
                        continue;
                    }
                }
                let mut item = b.clone();
                if let Some(obj) = item.as_object_mut() {
                    let loc_anchor = obj.get("location").cloned().unwrap_or(Value::Null);
                    obj.insert("format".into(), Value::String("pptx".into()));
                    obj.insert("location".into(), wrap_location("pptx", out_rev, loc_anchor));
                }
                blocks.push(item);
            }
        }
        if res.get("truncated").and_then(Value::as_bool) == Some(true) {
            truncated = true;
        }
        if let Some(reason) = res.get("endReason").and_then(Value::as_str) {
            end_reason = reason.to_string();
        }
        let done = res.get("done").and_then(Value::as_bool).unwrap_or(true);
        let next_slide = res.get("nextSlide").and_then(Value::as_i64);
        if done || next_slide.is_none() {
            break;
        }
        let ns = next_slide.unwrap_or(slide);
        if ns <= slide {
            return Err(CliError::internal(
                "cursor-stalled",
                "PPTX block extraction cursor failed to advance",
            ));
        }
        slide = ns;
    }

    Ok(json!({
        "protocolVersion": 1,
        "format": "pptx",
        "revision": out_rev,
        "blocks": blocks,
        "truncated": truncated,
        "endReason": end_reason,
    }))
}

fn extract_pdf_blocks(
    session: &Session,
    revision: i64,
    max_bytes: u64,
    from: Option<i64>,
    to: Option<i64>,
) -> Result<Value, CliError> {
    let q = session
        .call_json(&json!({ "operation": "queryPdf" }), &[])
        .map_err(CliError::from)?;
    let total_pages = q
        .get("pages")
        .and_then(Value::as_array)
        .map(|a| a.len() as i64)
        .unwrap_or(0);
    if total_pages == 0 {
        return Ok(json!({
            "protocolVersion": 1,
            "format": "pdf",
            "revision": revision,
            "blocks": [],
        }));
    }
    let start_page = from.unwrap_or(1);
    if start_page > total_pages {
        return Err(CliError::usage(
            "invalid-page",
            format!("PDF --from {start_page} is out of range 1..={total_pages}"),
        ));
    }
    let end_page = to.map(|t| t.min(total_pages)).unwrap_or(total_pages);
    let mut blocks = Vec::new();
    let mut out_rev = revision;

    for page in start_page..=end_page {
        let mut block_index = 0i64;
        loop {
            let req = json!({
                "operation": "extractPdfBlocks",
                "page": page,
                "startIndex": block_index,
                "limit": MAX_EXTRACT_BATCH_SIZE,
                "maxBytes": max_bytes,
            });
            let res = session.call_json(&req, &[]).map_err(CliError::from)?;
            if let Some(r) = res.get("revision").and_then(Value::as_i64) {
                out_rev = r;
            }
            let page_id = res
                .get("pageId")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let reason = res
                .get("reason")
                .and_then(Value::as_str)
                .unwrap_or("")
                .to_string();
            let arr = res.get("blocks").and_then(Value::as_array);
            let arr_len = arr.map(|a| a.len()).unwrap_or(0);
            if let Some(items) = arr {
                for (i, b) in items.iter().enumerate() {
                    let id = b.get("id").and_then(Value::as_str).unwrap_or("");
                    let text = b.get("text").and_then(Value::as_str).unwrap_or("");
                    let anchor = json!({
                        "part": format!("page:{page}"),
                        "page": page,
                        "pageId": page_id,
                        "blockId": id,
                        "blockIndex": block_index + (i as i64),
                        "startUtf16": 0,
                        "endUtf16": text.encode_utf16().count(),
                    });
                    blocks.push(json!({
                        "format": "pdf",
                        "id": id,
                        "kind": b.get("kind").cloned().unwrap_or(Value::Null),
                        "page": page,
                        "pageId": page_id,
                        "width": res.get("width").cloned().unwrap_or(Value::Null),
                        "height": res.get("height").cloned().unwrap_or(Value::Null),
                        "cropBox": res.get("cropBox").cloned().unwrap_or(Value::Null),
                        "rotation": res.get("rotation").cloned().unwrap_or(Value::Null),
                        "displayMatrix": res.get("displayMatrix").cloned().unwrap_or(Value::Null),
                        "text": text,
                        "quad": b.get("quad").cloned().unwrap_or_else(|| json!([])),
                        "lines": b.get("lines").cloned().unwrap_or_else(|| json!([])),
                        "reason": reason,
                        "textComplete": res.get("textComplete").cloned().unwrap_or(Value::Bool(true)),
                        "displayComplete": res.get("displayComplete").cloned().unwrap_or(Value::Bool(true)),
                        "location": wrap_location("pdf", out_rev, anchor),
                    }));
                }
            }
            if block_index == 0 && arr_len == 0 && reason == "scanned-page" {
                let anchor = json!({
                    "part": format!("page:{page}"),
                    "page": page,
                    "pageId": page_id,
                });
                blocks.push(json!({
                    "format": "pdf",
                    "id": format!("p{page}-scanned"),
                    "kind": "scanned-page",
                    "page": page,
                    "pageId": page_id,
                    "text": "",
                    "quad": [],
                    "lines": [],
                    "reason": "scanned-page",
                    "location": wrap_location("pdf", out_rev, anchor),
                }));
            }
            let has_more = res.get("hasMore").and_then(Value::as_bool).unwrap_or(false);
            let next_index = res.get("nextIndex").and_then(Value::as_i64);
            if has_more {
                if let Some(ni) = next_index {
                    if ni <= block_index {
                        return Err(CliError::internal(
                            "cursor-stalled",
                            "PDF block extraction cursor failed to advance",
                        ));
                    }
                    block_index = ni;
                    continue;
                }
            }
            break;
        }
    }

    Ok(json!({
        "protocolVersion": 1,
        "format": "pdf",
        "revision": out_rev,
        "blocks": blocks,
    }))
}

fn extract_xlsx_rows(
    session: &Session,
    revision: i64,
    args: &ExtractArgs,
    max_bytes: u64,
) -> Result<Value, CliError> {
    let sheet_id = resolve_default_sheet_id(session, args.sheet.as_deref())?;
    let sparse = args.range.is_none();
    let mut row = args.from.unwrap_or(1);
    let mut col = 1i64;
    let mut seg_idx: Option<i64> = None;
    let mut rows = Vec::new();
    let mut merges_complete = true;
    let mut truncated = false;
    let mut end_reason = "complete".to_string();
    let mut out_rev = revision;

    loop {
        let mut req = json!({
            "operation": "extractXlsxRows",
            "sheetId": sheet_id,
            "sparse": sparse,
            "batchSize": MAX_EXTRACT_BATCH_SIZE,
            "startRow": row,
            "startCol": col,
            "maxBytes": max_bytes,
        });
        if let Some(r) = &args.range {
            req["range"] = Value::String(r.clone());
        }
        if let Some(seg) = seg_idx {
            req["startSegmentIndex"] = Value::from(seg);
        }
        let res = session.call_json(&req, &[]).map_err(CliError::from)?;
        if let Some(r) = res.get("revision").and_then(Value::as_i64) {
            out_rev = r;
        }
        if res.get("mergesComplete").and_then(Value::as_bool) == Some(false) {
            merges_complete = false;
        }
        if let Some(arr) = res.get("rows").and_then(Value::as_array) {
            for seg in arr {
                let seg_row = seg.get("row").and_then(Value::as_i64).unwrap_or(1);
                if let Some(t) = args.to {
                    if seg_row > t {
                        truncated = true;
                        end_reason = "range-limit".to_string();
                        return Ok(json!({
                            "protocolVersion": 1,
                            "format": "xlsx",
                            "revision": out_rev,
                            "sheetId": sheet_id,
                            "rows": rows,
                            "mergesComplete": merges_complete,
                            "truncated": truncated,
                            "endReason": end_reason,
                        }));
                    }
                }
                let start_col = seg.get("startCol").and_then(Value::as_i64).unwrap_or(1);
                let end_col = seg.get("endCol").and_then(Value::as_i64).unwrap_or(start_col);
                let mut item = seg.clone();
                if let Some(obj) = item.as_object_mut() {
                    obj.insert(
                        "location".into(),
                        wrap_location(
                            "xlsx",
                            out_rev,
                            json!({
                                "sheetId": sheet_id,
                                "row": seg_row,
                                "startCol": start_col,
                                "endCol": end_col,
                            }),
                        ),
                    );
                }
                rows.push(item);
            }
        }
        if res.get("truncated").and_then(Value::as_bool) == Some(true) {
            truncated = true;
        }
        if let Some(reason) = res.get("endReason").and_then(Value::as_str) {
            end_reason = reason.to_string();
        }
        let done = res.get("done").and_then(Value::as_bool).unwrap_or(true);
        let next_row = res.get("nextRow").and_then(Value::as_i64);
        let next_col = res.get("nextCol").and_then(Value::as_i64);
        let next_seg = res.get("nextSegmentIndex").and_then(Value::as_i64);
        if done || next_row.is_none() || next_col.is_none() {
            break;
        }
        let nr = next_row.unwrap_or(row);
        let nc = next_col.unwrap_or(col);
        if nr == row && nc == col && next_seg == seg_idx {
            return Err(CliError::internal(
                "cursor-stalled",
                "XLSX row extraction cursor failed to advance",
            ));
        }
        row = nr;
        col = nc;
        seg_idx = next_seg;
    }

    Ok(json!({
        "protocolVersion": 1,
        "format": "xlsx",
        "revision": out_rev,
        "sheetId": sheet_id,
        "rows": rows,
        "mergesComplete": merges_complete,
        "truncated": truncated,
        "endReason": end_reason,
    }))
}

fn extract_text(
    session: &Session,
    format: Format,
    revision: i64,
    args: &ExtractArgs,
    max_bytes: u64,
) -> Result<Value, CliError> {
    match format {
        Format::Docx => {
            let res = session
                .call_json(&json!({ "operation": "extractDocxText" }), &[])
                .map_err(CliError::from)?;
            let text = res.get("text").and_then(Value::as_str).unwrap_or("");
            Ok(json!({
                "protocolVersion": 1,
                "format": "docx",
                "revision": revision,
                "text": text,
            }))
        }
        Format::Pdf => {
            let profile = session.profile();
            let text = if args.from.is_some() || args.to.is_some() {
                let q = session
                    .call_json(&json!({ "operation": "queryPdf" }), &[])
                    .map_err(CliError::from)?;
                let total = q
                    .get("pages")
                    .and_then(Value::as_array)
                    .map(|a| a.len() as i64)
                    .unwrap_or(0);
                let start = args.from.unwrap_or(1);
                if total == 0 {
                    String::new()
                } else {
                    if start > total {
                        return Err(CliError::usage(
                            "invalid-page",
                            format!("PDF --from {start} is out of range 1..={total}"),
                        ));
                    }
                    let end = args.to.map(|t| t.min(total)).unwrap_or(total);
                    let mut parts = Vec::new();
                    for page in start..=end {
                        let res = session
                            .call_json(
                                &json!({
                                    "operation": "extractPdfDocumentText",
                                    "revision": revision,
                                    "page": page,
                                    "profile": profile,
                                }),
                                &[],
                            )
                            .map_err(CliError::from)?;
                        if let Some(t) = res.get("text").and_then(Value::as_str) {
                            parts.push(t.to_string());
                        }
                    }
                    parts.join("\n\n")
                }
            } else {
                let res = session
                    .call_json(
                        &json!({
                            "operation": "extractPdfDocumentText",
                            "revision": revision,
                            "profile": profile,
                        }),
                        &[],
                    )
                    .map_err(CliError::from)?;
                res.get("text")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .to_string()
            };
            Ok(json!({
                "protocolVersion": 1,
                "format": "pdf",
                "revision": revision,
                "text": text,
            }))
        }
        Format::Xlsx => {
            let block_res = extract_xlsx_blocks(
                session,
                revision,
                max_bytes,
                args.sheet.as_deref(),
                args.from,
                args.to,
            )?;
            let text = block_res
                .get("blocks")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|b| b.get("text").and_then(Value::as_str))
                        .collect::<Vec<_>>()
                        .join("\n")
                })
                .unwrap_or_default();
            Ok(json!({
                "protocolVersion": 1,
                "format": "xlsx",
                "revision": extract_revision(&block_res),
                "text": text,
            }))
        }
        Format::Pptx => {
            let block_res = extract_pptx_blocks(session, revision, max_bytes, args.from, args.to)?;
            let text = block_res
                .get("blocks")
                .and_then(Value::as_array)
                .map(|arr| {
                    arr.iter()
                        .filter_map(|b| b.get("text").and_then(Value::as_str))
                        .collect::<Vec<_>>()
                        .join("\n\n")
                })
                .unwrap_or_default();
            Ok(json!({
                "protocolVersion": 1,
                "format": "pptx",
                "revision": extract_revision(&block_res),
                "text": text,
            }))
        }
        Format::Inspect | Format::Importer => Err(CliError::usage(
            "unsupported-format",
            format!("Cannot extract text from {} format", format.as_str()),
        )),
    }
}

fn extract_outline(session: &Session, format: Format, revision: i64) -> Result<Value, CliError> {
    let op = match format {
        Format::Docx => "outlineDocx",
        Format::Xlsx => "outlineXlsx",
        Format::Pptx => "outlinePptx",
        Format::Pdf => "outlinePdf",
        Format::Inspect | Format::Importer => {
            return Err(CliError::usage(
                "unsupported-format",
                format!("Cannot extract outline from {} format", format.as_str()),
            ));
        }
    };
    let mut res = session
        .call_json(&json!({ "operation": op, "revision": revision }), &[])
        .map_err(CliError::from)?;
    if let Some(obj) = res.as_object_mut() {
        obj.entry("protocolVersion".to_string())
            .or_insert_with(|| Value::from(1));
        obj.entry("format".to_string())
            .or_insert_with(|| Value::String(format.as_str().to_string()));
        obj.entry("revision".to_string())
            .or_insert_with(|| Value::from(revision));
    }
    Ok(res)
}

fn extract_one(engine: &Engine, path: &Path, args: &ExtractArgs) -> Result<Value, CliError> {
    let max_bytes = args.max_bytes.unwrap_or(DEFAULT_MAX_EXTRACT_BYTES);
    if max_bytes == 0 || max_bytes > DEFAULT_MAX_EXTRACT_BYTES {
        return Err(CliError::usage(
            "invalid-budget",
            format!("--max-bytes must be between 1 and {DEFAULT_MAX_EXTRACT_BYTES} (got {max_bytes})"),
        ));
    }
    let format = detect_format(
        engine,
        path,
        args.password.as_deref(),
        args.font_dir.as_deref(),
    )?;
    let session = engine.open_session(format).map_err(CliError::from)?;
    if let Some(dir) = &args.font_dir {
        session.load_font_dir(dir).map_err(CliError::from)?;
    }
    let open_opts = OpenSessionOptions {
        password: args.password.clone(),
        filename: path.file_name().and_then(|s| s.to_str()).map(ToOwned::to_owned),
        profile: session.profile(),
        cancel: None,
    };
    let state = session.open_file(path, &open_opts).map_err(CliError::from)?;
    let revision = extract_revision(&state);

    match args.mode {
        ExtractMode::Blocks => match format {
            Format::Docx => extract_docx_blocks(&session, revision, max_bytes, args.from, args.to),
            Format::Xlsx => extract_xlsx_blocks(
                &session,
                revision,
                max_bytes,
                args.sheet.as_deref(),
                args.from,
                args.to,
            ),
            Format::Pptx => extract_pptx_blocks(&session, revision, max_bytes, args.from, args.to),
            Format::Pdf => extract_pdf_blocks(&session, revision, max_bytes, args.from, args.to),
            Format::Inspect | Format::Importer => Err(CliError::usage(
                "unsupported-format",
                format!("Cannot extract blocks from {} format", format.as_str()),
            )),
        },
        ExtractMode::Text => extract_text(&session, format, revision, args, max_bytes),
        ExtractMode::Rows => {
            if format != Format::Xlsx {
                return Err(CliError::usage(
                    "unsupported-mode",
                    format!("--mode rows is only supported for xlsx inputs (got {})", format.as_str()),
                ));
            }
            extract_xlsx_rows(&session, revision, args, max_bytes)
        }
        ExtractMode::Outline => extract_outline(&session, format, revision),
    }
}

pub fn run(engine: &Engine, args: &ExtractArgs) -> Result<(Value, i32), CliError> {
    if args.files.len() == 1 {
        let out = extract_one(engine, &args.files[0], args)?;
        return Ok((out, EXIT_OK));
    }

    let mut results = Vec::with_capacity(args.files.len());
    let mut first_fail: Option<i32> = None;
    for path in &args.files {
        match extract_one(engine, path, args) {
            Ok(data) => {
                results.push(json!({
                    "input": path.display().to_string(),
                    "ok": true,
                    "exitCode": EXIT_OK,
                    "result": data,
                }));
            }
            Err(err) => {
                let code = err.exit_code;
                eprintln!("wasmoffice extract: {}: {err}", path.display());
                if first_fail.is_none() {
                    first_fail = Some(code);
                }
                results.push(json!({
                    "input": path.display().to_string(),
                    "ok": false,
                    "exitCode": code,
                    "error": err.to_json(),
                }));
            }
        }
    }

    let ok = first_fail.is_none();
    let exit_code = first_fail.unwrap_or(EXIT_OK);
    Ok((json!({ "ok": ok, "results": results }), exit_code))
}
