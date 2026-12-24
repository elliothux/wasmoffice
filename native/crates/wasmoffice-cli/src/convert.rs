//! `wasmoffice convert` subcommand covering the exact contracted format conversion matrix.

use std::fs;
use std::path::{Path, PathBuf};

use serde_json::{json, Value};
use wasmoffice_host::{
    atomic_write_bytes, check_output_path, Engine, Format, OpenSessionOptions, Session,
    WriteOptions,
};

use crate::args::ConvertArgs;
use crate::exit::{CliError, EXIT_BUDGET, EXIT_OK};
use crate::extract::extract_revision;
use crate::inspect::detect_format;

const MAX_EXPORT_BYTES: i64 = 67_108_864; // 64 MiB (@layout.ExportBytes)
const MAX_MARKUP_IMPORT_BYTES: u64 = 256 * 1024 * 1024;

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
enum SourceKind {
    Office(Format),
    MarkupHtml,
    MarkupMarkdown,
}

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
enum TargetKind {
    Pdf,
    Html,
    Markdown,
    Csv,
    Docx,
    Xlsx,
    Pptx,
    Txt,
}

impl TargetKind {
    fn parse(raw: &str) -> Result<Self, CliError> {
        match raw.trim().trim_start_matches('.').to_ascii_lowercase().as_str() {
            "pdf" => Ok(Self::Pdf),
            "html" => Ok(Self::Html),
            "md" | "markdown" => Ok(Self::Markdown),
            "csv" => Ok(Self::Csv),
            "docx" => Ok(Self::Docx),
            "xlsx" => Ok(Self::Xlsx),
            "pptx" => Ok(Self::Pptx),
            "txt" => Ok(Self::Txt),
            other => Err(CliError::usage(
                "unsupported-conversion",
                format!("Unsupported target format \"{other}\""),
            )),
        }
    }

    fn extension(self) -> &'static str {
        match self {
            Self::Pdf => "pdf",
            Self::Html => "html",
            Self::Markdown => "md",
            Self::Csv => "csv",
            Self::Docx => "docx",
            Self::Xlsx => "xlsx",
            Self::Pptx => "pptx",
            Self::Txt => "txt",
        }
    }

    fn protocol_name(self) -> &'static str {
        match self {
            Self::Pdf => "pdf",
            Self::Html => "html",
            Self::Markdown => "markdown",
            Self::Csv => "csv",
            Self::Docx => "docx",
            Self::Xlsx => "xlsx",
            Self::Pptx => "pptx",
            Self::Txt => "txt",
        }
    }
}

fn detect_source_kind(
    engine: &Engine,
    path: &Path,
    password: Option<&str>,
    font_dir: Option<&Path>,
) -> Result<SourceKind, CliError> {
    if let Some(ext) = path.extension().and_then(|s| s.to_str()) {
        match ext.to_ascii_lowercase().as_str() {
            "html" | "htm" => return Ok(SourceKind::MarkupHtml),
            "md" | "markdown" => return Ok(SourceKind::MarkupMarkdown),
            _ => {}
        }
    }
    let fmt = detect_format(engine, path, password, font_dir)?;
    Ok(SourceKind::Office(fmt))
}

fn assert_pair_supported(src: SourceKind, dst: TargetKind) -> Result<(), CliError> {
    let ok = matches!(
        (src, dst),
        (SourceKind::Office(Format::Docx), TargetKind::Pdf)
            | (SourceKind::Office(Format::Docx), TargetKind::Html)
            | (SourceKind::Office(Format::Docx), TargetKind::Markdown)
            | (SourceKind::Office(Format::Xlsx), TargetKind::Pdf)
            | (SourceKind::Office(Format::Xlsx), TargetKind::Csv)
            | (SourceKind::Office(Format::Pptx), TargetKind::Pdf)
            | (SourceKind::Office(Format::Pdf), TargetKind::Docx)
            | (SourceKind::Office(Format::Pdf), TargetKind::Xlsx)
            | (SourceKind::Office(Format::Pdf), TargetKind::Pptx)
            | (SourceKind::Office(Format::Pdf), TargetKind::Txt)
            | (SourceKind::MarkupHtml, TargetKind::Docx)
            | (SourceKind::MarkupMarkdown, TargetKind::Docx)
    );
    if !ok {
        let src_name = match src {
            SourceKind::Office(f) => f.as_str(),
            SourceKind::MarkupHtml => "html",
            SourceKind::MarkupMarkdown => "markdown",
        };
        return Err(CliError::usage(
            "unsupported-conversion",
            format!("Unsupported conversion pair: {src_name} -> {}", dst.protocol_name()),
        ));
    }
    Ok(())
}

fn resolve_dest(input: &Path, args: &ConvertArgs, target: TargetKind) -> Result<PathBuf, CliError> {
    if let Some(out) = &args.out {
        return Ok(out.clone());
    }
    let dir = args.out_dir.as_ref().ok_or_else(|| {
        CliError::usage(
            "missing-output",
            "`convert` requires --out <path> or --out-dir <dir>",
        )
    })?;
    let stem = input.file_stem().ok_or_else(|| {
        CliError::usage(
            "invalid-input-path",
            format!("Cannot determine file stem for {}", input.display()),
        )
    })?;
    let mut name = stem.to_os_string();
    name.push(".");
    name.push(target.extension());
    Ok(dir.join(name))
}

fn take_slot_bytes(session: &Session, res: &Value, context: &str) -> Result<Vec<u8>, CliError> {
    let slot = res
        .get("bytes")
        .and_then(Value::as_i64)
        .and_then(|n| i32::try_from(n).ok())
        .ok_or_else(|| {
            CliError::internal(
                "missing-output-slot",
                format!("{context} response missing output byte slot"),
            )
        })?;
    session
        .take_output(slot)
        .map_err(CliError::from)?
        .ok_or_else(|| {
            CliError::internal(
                "missing-output-bytes",
                format!("{context} output slot {slot} was empty"),
            )
        })
}

fn select_xlsx_sheet_for_csv(
    session: &Session,
    revision: i64,
    requested: &str,
) -> Result<i64, CliError> {
    let query = session
        .call_json(&json!({ "operation": "queryXlsx" }), &[])
        .map_err(CliError::from)?;
    let sheets = query
        .get("sheets")
        .and_then(Value::as_array)
        .ok_or_else(|| CliError::input("invalid-workbook", "queryXlsx returned no sheets array"))?;
    let mut resolved: Option<String> = None;
    for s in sheets {
        let id = s.get("id").and_then(Value::as_str).unwrap_or("");
        let name = s.get("name").and_then(Value::as_str).unwrap_or("");
        if id == requested || name == requested {
            resolved = Some(id.to_string());
            break;
        }
    }
    let sheet_id = resolved.ok_or_else(|| {
        CliError::usage(
            "sheet-not-found",
            format!("Sheet \"{requested}\" not found in workbook"),
        )
    })?;
    let selected = session
        .call_json(
            &json!({
                "operation": "selectXlsx",
                "revision": revision,
                "sheet": sheet_id,
                "range": "A1",
            }),
            &[],
        )
        .map_err(CliError::from)?;
    Ok(extract_revision(&selected))
}

fn convert_markup_to_docx(
    engine: &Engine,
    path: &Path,
    markup_kind: &str,
    font_dir: Option<&Path>,
) -> Result<Vec<u8>, CliError> {
    let meta = fs::metadata(path).map_err(|e| {
        CliError::input(
            "open-failed",
            format!("Failed to stat {}: {e}", path.display()),
        )
    })?;
    if !meta.is_file() {
        return Err(CliError::input(
            "invalid-source",
            format!("Input path is not a regular file: {}", path.display()),
        ));
    }
    if meta.len() > MAX_MARKUP_IMPORT_BYTES {
        return Err(CliError {
            exit_code: EXIT_BUDGET,
            code: "limit-exceeded".into(),
            message: format!("Markup input {} exceeds 256 MiB limit", path.display()),
            part: String::new(),
            offset: -1,
        });
    }
    let input_bytes = fs::read(path).map_err(|e| {
        CliError::input(
            "open-failed",
            format!("Failed to read {}: {e}", path.display()),
        )
    })?;
    let session = engine.open_session(Format::Docx).map_err(CliError::from)?;
    if let Some(dir) = font_dir {
        session.load_font_dir(dir).map_err(CliError::from)?;
    }
    let budget = session
        .call_json(&json!({ "operation": "budget" }), &[])
        .map_err(CliError::from)?;
    let filename = path
        .file_name()
        .and_then(|s| s.to_str())
        .unwrap_or("input");
    let imported = session
        .call_json(
            &json!({
                "operation": "importDocxMarkup",
                "budget": budget,
                "bytes": 0,
                "kind": markup_kind,
                "filename": filename,
            }),
            &[&input_bytes],
        )
        .map_err(CliError::from)?;
    let revision = extract_revision(&imported);
    session.save_bytes(revision).map_err(CliError::from)
}

fn convert_one(engine: &Engine, path: &Path, args: &ConvertArgs, target: TargetKind) -> Result<Value, CliError> {
    let dest = resolve_dest(path, args, target)?;
    check_output_path(Some(path), &dest, args.force).map_err(CliError::from)?;

    let src = detect_source_kind(
        engine,
        path,
        args.password.as_deref(),
        args.font_dir.as_deref(),
    )?;
    assert_pair_supported(src, target)?;

    let output_bytes = match (src, target) {
        (SourceKind::MarkupHtml, TargetKind::Docx) => {
            convert_markup_to_docx(engine, path, "html", args.font_dir.as_deref())?
        }
        (SourceKind::MarkupMarkdown, TargetKind::Docx) => {
            convert_markup_to_docx(engine, path, "markdown", args.font_dir.as_deref())?
        }
        (SourceKind::Office(fmt), dst) => {
            let session = engine.open_session(fmt).map_err(CliError::from)?;
            if let Some(dir) = &args.font_dir {
                session.load_font_dir(dir).map_err(CliError::from)?;
            }
            let profile = session.profile();
            let open_opts = OpenSessionOptions {
                password: args.password.clone(),
                filename: path.file_name().and_then(|s| s.to_str()).map(ToOwned::to_owned),
                profile: profile.clone(),
                cancel: None,
            };
            let state = session.open_file(path, &open_opts).map_err(CliError::from)?;
            let revision = extract_revision(&state);
            let profile_json = serde_json::to_value(&profile).unwrap_or_else(|_| json!({}));

            match (fmt, dst) {
                (Format::Docx, TargetKind::Pdf) => {
                    let res = session
                        .call_json(
                            &json!({
                                "operation": "exportDocxPdf",
                                "profile": profile_json,
                                "outputBytes": MAX_EXPORT_BYTES,
                            }),
                            &[],
                        )
                        .map_err(CliError::from)?;
                    take_slot_bytes(&session, &res, "exportDocxPdf")?
                }
                (Format::Docx, TargetKind::Html | TargetKind::Markdown) => {
                    let res = session
                        .call_json(
                            &json!({
                                "operation": "exportDocxMarkup",
                                "revision": revision,
                                "format": dst.protocol_name(),
                                "outputBytes": MAX_EXPORT_BYTES,
                            }),
                            &[],
                        )
                        .map_err(CliError::from)?;
                    take_slot_bytes(&session, &res, "exportDocxMarkup")?
                }
                (Format::Xlsx, TargetKind::Pdf) => {
                    let mut req = json!({
                        "operation": "exportXlsxDocumentPdf",
                        "revision": revision,
                        "profile": profile_json,
                        "outputBytes": MAX_EXPORT_BYTES,
                    });
                    if let Some(ref sheet) = args.sheet {
                        req["sheet"] = Value::String(sheet.clone());
                    }
                    let res = session.call_json(&req, &[]).map_err(CliError::from)?;
                    take_slot_bytes(&session, &res, "exportXlsxDocumentPdf")?
                }
                (Format::Xlsx, TargetKind::Csv) => {
                    let csv_rev = if let Some(ref sheet) = args.sheet {
                        select_xlsx_sheet_for_csv(&session, revision, sheet)?
                    } else {
                        revision
                    };
                    let res = session
                        .call_json(
                            &json!({
                                "operation": "exportXlsxCsv",
                                "revision": csv_rev,
                                "selection": false,
                            }),
                            &[],
                        )
                        .map_err(CliError::from)?;
                    take_slot_bytes(&session, &res, "exportXlsxCsv")?
                }
                (Format::Pptx, TargetKind::Pdf) => {
                    let res = session
                        .call_json(
                            &json!({
                                "operation": "exportPptxPdf",
                                "revision": revision,
                                "all": true,
                                "hidden": false,
                                "profile": profile_json,
                                "outputBytes": MAX_EXPORT_BYTES,
                            }),
                            &[],
                        )
                        .map_err(CliError::from)?;
                    take_slot_bytes(&session, &res, "exportPptxPdf")?
                }
                (Format::Pdf, TargetKind::Txt) => {
                    let res = session
                        .call_json(
                            &json!({
                                "operation": "extractPdfDocumentText",
                                "revision": revision,
                                "profile": profile_json,
                            }),
                            &[],
                        )
                        .map_err(CliError::from)?;
                    let text = res.get("text").and_then(Value::as_str).unwrap_or("");
                    text.as_bytes().to_vec()
                }
                (Format::Pdf, TargetKind::Docx | TargetKind::Xlsx | TargetKind::Pptx) => {
                    let query = session
                        .call_json(&json!({ "operation": "queryPdf" }), &[])
                        .map_err(CliError::from)?;
                    let pages: Vec<String> = query
                        .get("pages")
                        .and_then(Value::as_array)
                        .map(|arr| {
                            arr.iter()
                                .filter_map(|p| p.get("id").and_then(Value::as_str).map(ToOwned::to_owned))
                                .collect()
                        })
                        .unwrap_or_default();
                    if pages.is_empty() {
                        return Err(CliError::input("empty-pdf", "PDF contains no pages to convert"));
                    }
                    let budget = session
                        .call_json(&json!({ "operation": "defaultPdfOfficeBudget" }), &[])
                        .map_err(CliError::from)?;
                    let res = session
                        .call_json(
                            &json!({
                                "operation": "convertPdfOffice",
                                "revision": revision,
                                "pages": pages,
                                "format": dst.protocol_name(),
                                "acceptLoss": true,
                                "budget": budget,
                                "profile": profile_json,
                            }),
                            &[],
                        )
                        .map_err(CliError::from)?;
                    if matches!(res.get("bytes"), None | Some(Value::Null)) {
                        let reason = res
                            .get("reason")
                            .and_then(Value::as_str)
                            .unwrap_or("conversion produced no output");
                        return Err(CliError::input("conversion-failed", reason.to_string()));
                    }
                    take_slot_bytes(&session, &res, "convertPdfOffice")?
                }
                _ => unreachable!("assert_pair_supported guards valid pairs"),
            }
        }
        _ => unreachable!("assert_pair_supported guards valid pairs"),
    };

    atomic_write_bytes(
        Some(path),
        &dest,
        &output_bytes,
        target.extension(),
        &WriteOptions { force: args.force },
    )
    .map_err(CliError::from)?;

    let src_label = match src {
        SourceKind::Office(f) => f.as_str(),
        SourceKind::MarkupHtml => "html",
        SourceKind::MarkupMarkdown => "markdown",
    };

    Ok(json!({
        "input": path.display().to_string(),
        "output": dest.display().to_string(),
        "from": src_label,
        "to": target.protocol_name(),
        "bytesWritten": output_bytes.len(),
    }))
}

pub fn run(engine: &Engine, args: &ConvertArgs) -> Result<(Value, i32), CliError> {
    let target = TargetKind::parse(&args.to)?;
    if args.files.len() == 1 {
        let out = convert_one(engine, &args.files[0], args, target)?;
        return Ok((out, EXIT_OK));
    }

    let mut results = Vec::with_capacity(args.files.len());
    let mut first_fail: Option<i32> = None;
    for path in &args.files {
        match convert_one(engine, path, args, target) {
            Ok(data) => {
                results.push(json!({
                    "input": path.display().to_string(),
                    "output": data.get("output").cloned().unwrap_or(Value::Null),
                    "ok": true,
                    "exitCode": EXIT_OK,
                    "bytesWritten": data.get("bytesWritten").cloned().unwrap_or(Value::Null),
                }));
            }
            Err(err) => {
                let code = err.exit_code;
                eprintln!("wasmoffice convert: {}: {err}", path.display());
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
