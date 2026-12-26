//! `wasmoffice exec` subcommand with strict P34 allowlist validation and durable journaling.

use std::fs;
use std::io::{self, Read};
use std::path::{Path, PathBuf};

use serde_json::{json, Value};
use wasmoffice_host::{
    atomic_write_bytes, check_output_path, font_fingerprint, load_font_dir, paths_overlap,
    sha256_file_hex, sha256_hex, Engine, Format, HostError, OpenSessionOptions,
    TransactionJournal, WriteOptions, JOURNAL_SCHEMA,
};

use crate::args::{BatchSource, ExecArgs};
use crate::exit::{CliError, EXIT_BUDGET, EXIT_OK};
use crate::extract::extract_revision;
use crate::inspect::detect_format;

const MAX_LABEL_UTF16_UNITS: usize = 256;
const MAX_BATCH_INPUT_BYTES: usize = 16 * 1024 * 1024;

const DOCX_ALLOWLIST: &[&str] = &[
    "selectDocx",
    "replaceRange",
    "insertText",
    "deleteSelection",
    "formatCharacter",
    "formatParagraph",
    "setStyle",
    "setList",
    "setHyperlink",
    "replaceMatches",
    "insertTable",
    "editTableCell",
];

const XLSX_ALLOWLIST: &[&str] = &[
    "setXlsxCell",
    "clearXlsxCells",
    "formatXlsxCells",
    "setXlsxNumberFormat",
    "setXlsxBorders",
    "mergeXlsxCells",
    "unmergeXlsxCells",
    "setXlsxRowHeight",
    "setXlsxColumnWidth",
    "insertXlsxRows",
    "deleteXlsxRows",
    "insertXlsxColumns",
    "deleteXlsxColumns",
    "setXlsxNote",
    "setXlsxHyperlink",
    "setXlsxValidation",
];

const PPTX_ALLOWLIST: &[&str] = &[
    "selectPptx",
    "editPptxText",
    "formatPptxText",
    "formatPptxParagraph",
    "editPptxObjects",
    "editPptxSlides",
];

const PDF_ALLOWLIST: &[&str] = &[
    "addPdfAnnotation",
    "updatePdfAnnotation",
    "deletePdfAnnotation",
    "setPdfFieldValue",
    "setPdfCheckbox",
    "rotatePdfPages",
    "reorderPdfPages",
    "deletePdfPages",
];

const FORBIDDEN_OP_PREFIXES: &[&str] = &[
    "executeBatch",
    "save",
    "export",
    "undo",
    "redo",
    "open",
    "create",
];

const FORBIDDEN_PPTX_OBJECT_ACTIONS: &[&str] = &[
    "insertExternalMedia",
    "fillExternalMedia",
    "insertMedia",
    "fillMedia",
];

struct BatchSpec {
    label: String,
    commands: Vec<Value>,
    tracking_author: Option<String>,
    tracking_date: Option<String>,
    raw_value: Value,
}

fn format_limits(format: Format) -> Result<(&'static str, &'static str, usize, bool, &'static [&'static str]), CliError> {
    match format {
        Format::Docx => Ok(("op", "executeBatchDocx", 64, true, DOCX_ALLOWLIST)),
        Format::Xlsx => Ok(("operation", "executeBatchXlsx", 64, false, XLSX_ALLOWLIST)),
        Format::Pptx => Ok(("operation", "executeBatchPptx", 1024, true, PPTX_ALLOWLIST)),
        Format::Pdf => Ok(("operation", "executeBatchPdf", 64, false, PDF_ALLOWLIST)),
        Format::Inspect | Format::Importer => Err(CliError::usage(
            "unsupported-format",
            format!("Cannot execute batch commands on {} format", format.as_str()),
        )),
    }
}

fn is_forbidden_prefix(op: &str) -> bool {
    FORBIDDEN_OP_PREFIXES.iter().any(|p| op.starts_with(p))
}

fn read_batch_json(source: &BatchSource) -> Result<Value, CliError> {
    let bytes = match source {
        BatchSource::Stdin => {
            let mut buf = Vec::new();
            io::stdin()
                .take((MAX_BATCH_INPUT_BYTES + 1) as u64)
                .read_to_end(&mut buf)
                .map_err(|e| CliError::input("batch-read-failed", format!("Failed to read batch from stdin: {e}")))?;
            if buf.len() > MAX_BATCH_INPUT_BYTES {
                return Err(CliError {
                    exit_code: EXIT_BUDGET,
                    code: "limit-exceeded".into(),
                    message: format!("Batch stdin payload exceeds {MAX_BATCH_INPUT_BYTES} bytes"),
                    part: "batch".into(),
                    offset: -1,
                });
            }
            buf
        }
        BatchSource::File(path) => {
            let meta = fs::metadata(path).map_err(|e| {
                CliError::input(
                    "batch-read-failed",
                    format!("Failed to stat batch file {}: {e}", path.display()),
                )
            })?;
            if meta.len() > MAX_BATCH_INPUT_BYTES as u64 {
                return Err(CliError {
                    exit_code: EXIT_BUDGET,
                    code: "limit-exceeded".into(),
                    message: format!("Batch file {} exceeds {MAX_BATCH_INPUT_BYTES} bytes", path.display()),
                    part: "batch".into(),
                    offset: -1,
                });
            }
            fs::read(path).map_err(|e| {
                CliError::input(
                    "batch-read-failed",
                    format!("Failed to read batch file {}: {e}", path.display()),
                )
            })?
        }
    };
    let text = std::str::from_utf8(&bytes)
        .map_err(|e| CliError::input("invalid-utf8", format!("Batch JSON is not valid UTF-8: {e}")))?;
    serde_json::from_str(text)
        .map_err(|e| CliError::usage("invalid-batch-json", format!("Failed to parse batch JSON: {e}")))
}

fn validate_batch(format: Format, raw: Value) -> Result<BatchSpec, CliError> {
    let (op_key, _wire_op, max_commands, _supports_profile, allowlist) = format_limits(format)?;
    let (label, commands, tracking_author, tracking_date) = match &raw {
        Value::Array(arr) => ("cli-batch".to_string(), arr.clone(), None, None),
        Value::Object(obj) => {
            if obj.contains_key("script") || obj.contains_key("eval") || obj.contains_key("code") {
                return Err(CliError::usage(
                    "forbidden-operation",
                    "Batch specification must not contain arbitrary script/eval/code fields",
                ));
            }
            let label = match obj.get("label") {
                None => "cli-batch".to_string(),
                Some(Value::String(s)) => s.clone(),
                Some(_) => {
                    return Err(CliError::usage(
                        "invalid-operation",
                        "Batch label must be a string",
                    ));
                }
            };
            let cmds = obj
                .get("commands")
                .and_then(Value::as_array)
                .ok_or_else(|| {
                    CliError::usage(
                        "invalid-operation",
                        "Batch object must contain a \"commands\" array",
                    )
                })?
                .clone();
            let tracking_author = match obj.get("trackingAuthor") {
                None => None,
                Some(Value::String(s)) if !s.is_empty() => Some(s.clone()),
                Some(_) => {
                    return Err(CliError::usage(
                        "invalid-operation",
                        "Batch trackingAuthor must be a non-empty string",
                    ));
                }
            };
            let tracking_date = match obj.get("trackingDate") {
                None => None,
                Some(Value::String(s)) if !s.is_empty() => Some(s.clone()),
                Some(_) => {
                    return Err(CliError::usage(
                        "invalid-operation",
                        "Batch trackingDate must be a non-empty string",
                    ));
                }
            };
            (label, cmds, tracking_author, tracking_date)
        }
        _ => {
            return Err(CliError::usage(
                "invalid-batch-json",
                "Batch specification must be a JSON object with \"commands\" or a JSON array",
            ));
        }
    };

    if label.encode_utf16().count() > MAX_LABEL_UTF16_UNITS {
        return Err(CliError {
            exit_code: EXIT_BUDGET,
            code: "limit-exceeded".into(),
            message: format!("Batch label exceeds {MAX_LABEL_UTF16_UNITS} UTF-16 units"),
            part: "label".into(),
            offset: 0,
        });
    }
    if commands.is_empty() {
        return Err(CliError::usage(
            "invalid-operation",
            "Batch requires at least one command",
        ));
    }
    if commands.len() > max_commands {
        return Err(CliError {
            exit_code: EXIT_BUDGET,
            code: "limit-exceeded".into(),
            message: format!(
                "{} batch exceeds {max_commands} commands (got {})",
                format.as_str().to_uppercase(),
                commands.len()
            ),
            part: "commands".into(),
            offset: 0,
        });
    }

    let alt_key = if op_key == "op" { "operation" } else { "op" };
    for (idx, step) in commands.iter().enumerate() {
        let obj = step.as_object().ok_or_else(|| CliError {
            exit_code: crate::exit::EXIT_USAGE,
            code: "invalid-operation".into(),
            message: format!("Command at index {idx} must be a JSON object"),
            part: format!("commands[{idx}]"),
            offset: idx as i64,
        })?;
        let op = match obj.get(op_key).and_then(Value::as_str) {
            Some(s) if !s.is_empty() => s,
            _ => {
                if let Some(alt) = obj.get(alt_key).and_then(Value::as_str) {
                    if !alt.is_empty() && is_forbidden_prefix(alt) {
                        return Err(CliError {
                            exit_code: crate::exit::EXIT_USAGE,
                            code: "forbidden-operation".into(),
                            message: format!(
                                "Operation \"{alt}\" is forbidden inside a {} batch",
                                format.as_str()
                            ),
                            part: format!("commands[{idx}].{op_key}"),
                            offset: idx as i64,
                        });
                    }
                    return Err(CliError {
                        exit_code: crate::exit::EXIT_USAGE,
                        code: "invalid-operation".into(),
                        message: format!(
                            "{} batch commands require a non-empty \"{op_key}\" field (got \"{alt_key}\")",
                            format.as_str().to_uppercase()
                        ),
                        part: format!("commands[{idx}].{op_key}"),
                        offset: idx as i64,
                    });
                }
                return Err(CliError {
                    exit_code: crate::exit::EXIT_USAGE,
                    code: "invalid-operation".into(),
                    message: format!("Batch command requires a non-empty \"{op_key}\" string"),
                    part: format!("commands[{idx}].{op_key}"),
                    offset: idx as i64,
                });
            }
        };

        if is_forbidden_prefix(op) || !allowlist.contains(&op) {
            return Err(CliError {
                exit_code: crate::exit::EXIT_USAGE,
                code: "forbidden-operation".into(),
                message: format!(
                    "Operation \"{op}\" is not allowed inside a {} batch",
                    format.as_str()
                ),
                part: format!("commands[{idx}].{op_key}"),
                offset: idx as i64,
            });
        }

        if format == Format::Pptx && op == "editPptxObjects" {
            if let Some(action) = obj
                .get("change")
                .and_then(Value::as_object)
                .and_then(|c| c.get("action"))
                .and_then(Value::as_str)
            {
                if FORBIDDEN_PPTX_OBJECT_ACTIONS.contains(&action) {
                    return Err(CliError {
                        exit_code: crate::exit::EXIT_USAGE,
                        code: "forbidden-operation".into(),
                        message: format!(
                            "Object action \"{action}\" is forbidden inside a pptx batch"
                        ),
                        part: format!("commands[{idx}].change.action"),
                        offset: idx as i64,
                    });
                }
            }
        }
    }

    Ok(BatchSpec {
        label,
        commands,
        tracking_author,
        tracking_date,
        raw_value: raw,
    })
}

fn resolve_requested_output(input: &Path, args: &ExecArgs) -> Result<Option<PathBuf>, CliError> {
    if let Some(out) = &args.out {
        return Ok(Some(out.clone()));
    }
    if let Some(dir) = &args.out_dir {
        let name = input.file_name().ok_or_else(|| {
            CliError::usage(
                "invalid-input-path",
                format!("Cannot determine filename for {}", input.display()),
            )
        })?;
        return Ok(Some(dir.join(name)));
    }
    Ok(None)
}

fn resolve_exec_output(input: &Path, args: &ExecArgs) -> Result<Option<PathBuf>, CliError> {
    if args.dry_run {
        return Ok(None);
    }
    resolve_requested_output(input, args)
}

fn validate_journal_path(
    label: &str,
    journal_path: &Path,
    inputs: &[PathBuf],
    outputs: &[PathBuf],
) -> Result<(), CliError> {
    for input in inputs {
        if paths_overlap(journal_path, input).map_err(CliError::from)? {
            return Err(CliError::usage(
                "journal-path-overlap",
                format!(
                    "{label} path \"{}\" must not overlap with input document \"{}\"",
                    journal_path.display(),
                    input.display()
                ),
            ));
        }
    }
    for output in outputs {
        if paths_overlap(journal_path, output).map_err(CliError::from)? {
            return Err(CliError::usage(
                "journal-path-overlap",
                format!(
                    "{label} path \"{}\" must not overlap with output document \"{}\"",
                    journal_path.display(),
                    output.display()
                ),
            ));
        }
    }
    Ok(())
}

fn validate_exec_paths(args: &ExecArgs) -> Result<(), CliError> {
    let mut resolved_outputs: Vec<PathBuf> = Vec::new();
    for input in &args.files {
        if let Some(out_path) = resolve_requested_output(input, args)? {
            if !args.dry_run {
                check_output_path(Some(input), &out_path, args.force).map_err(CliError::from)?;
            }
            resolved_outputs.push(out_path);
        }
    }
    if let Some(ref journal_path) = args.journal {
        validate_journal_path("--journal", journal_path, &args.files, &resolved_outputs)?;
        check_output_path(None, journal_path, args.force).map_err(CliError::from)?;
    }
    if let Some(ref replay_path) = args.replay_journal {
        validate_journal_path(
            "--replay-journal",
            replay_path,
            &args.files,
            &resolved_outputs,
        )?;
    }
    Ok(())
}

fn exec_one(
    engine: &Engine,
    path: &Path,
    args: &ExecArgs,
    preloaded_batch: Option<&Value>,
) -> Result<Value, CliError> {
    let dest = resolve_exec_output(path, args)?;
    if let Some(ref out_path) = dest {
        check_output_path(Some(path), out_path, args.force).map_err(CliError::from)?;
    }

    let format = detect_format(
        engine,
        path,
        args.password.as_deref(),
        args.font_dir.as_deref(),
    )?;
    let (_op_key, wire_op, _max_commands, supports_profile, _allowlist) = format_limits(format)?;

    let (fonts, profile) = match &args.font_dir {
        Some(dir) => load_font_dir(dir).map_err(CliError::from)?,
        None => (Vec::new(), std::collections::BTreeMap::new()),
    };
    let font_fp = font_fingerprint(&fonts);
    let need_source_hash = args.journal.is_some() || args.replay_journal.is_some();
    let source_sha = if need_source_hash {
        sha256_file_hex(path).map_err(CliError::from)?
    } else {
        String::new()
    };

    let raw_batch = if let Some(replay_path) = &args.replay_journal {
        let verified = TransactionJournal::load_and_verify(
            replay_path,
            &source_sha,
            engine.abi_version(),
            engine.sdk_version(),
            &font_fp,
            format.as_str(),
        )
        .map_err(CliError::from)?;
        verified.batch
    } else if let Some(batch_val) = preloaded_batch {
        batch_val.clone()
    } else {
        let src = args.batch.as_ref().ok_or_else(|| {
            CliError::usage(
                "missing-batch",
                "`exec` requires --batch <json-path|-> or --replay-journal <path>",
            )
        })?;
        read_batch_json(src)?
    };

    let spec = validate_batch(format, raw_batch)?;

    let session = engine.open_session(format).map_err(CliError::from)?;
    for font in &fonts {
        session
            .add_font(&font.bytes, &font.identity)
            .map_err(CliError::from)?;
    }
    if !profile.is_empty() {
        session.set_profile(profile.clone()).map_err(CliError::from)?;
    }

    let open_opts = OpenSessionOptions {
        password: args.password.clone(),
        filename: path.file_name().and_then(|s| s.to_str()).map(ToOwned::to_owned),
        profile: session.profile(),
        cancel: None,
    };
    let open_state = session.open_file(path, &open_opts).map_err(CliError::from)?;
    let revision = extract_revision(&open_state);

    let mut req = json!({
        "operation": wire_op,
        "revision": revision,
        "label": spec.label,
        "commands": spec.commands,
        "dryRun": args.dry_run,
    });
    if supports_profile && !profile.is_empty() {
        req["profile"] = serde_json::to_value(&profile).unwrap_or_else(|_| json!({}));
    }
    if format == Format::Docx {
        if let Some(ref author) = spec.tracking_author {
            req["trackingAuthor"] = Value::String(author.clone());
        }
        if let Some(ref date) = spec.tracking_date {
            req["trackingDate"] = Value::String(date.clone());
        }
    }

    let res = session.call_json(&req, &[]).map_err(CliError::from)?;
    if let Some(err_val) = res.get("error").filter(|v| !v.is_null()) {
        return Err(CliError::from(HostError::from_bridge_error(err_val)));
    }
    let committed = res.get("committed").and_then(Value::as_bool).unwrap_or(false);
    let changed = res.get("changed").and_then(Value::as_bool).unwrap_or(false);
    let applied_steps = res.get("appliedSteps").and_then(Value::as_i64).unwrap_or(0);
    let committed_rev = res.get("revision").and_then(Value::as_i64).unwrap_or(revision);
    if !args.dry_run && !committed {
        return Err(CliError::internal(
            "batch-not-committed",
            "Batch execution did not commit",
        ));
    }

    let mut output_path_str: Option<String> = None;
    let mut output_sha: Option<String> = None;
    let mut bytes_written: Option<usize> = None;

    if !args.dry_run {
        if let Some(ref out_path) = dest {
            let saved = session.save_bytes(committed_rev).map_err(CliError::from)?;
            atomic_write_bytes(
                Some(path),
                out_path,
                &saved,
                format.as_str(),
                &WriteOptions { force: args.force },
            )
            .map_err(CliError::from)?;
            output_sha = Some(sha256_hex(&saved));
            bytes_written = Some(saved.len());
            output_path_str = Some(out_path.display().to_string());
        }
    }

    if let Some(ref journal_path) = args.journal {
        let journal = TransactionJournal {
            schema: JOURNAL_SCHEMA.to_string(),
            source_sha256: source_sha,
            abi_version: engine.abi_version(),
            sdk_version: engine.sdk_version().to_string(),
            font_fingerprint: font_fp,
            format: format.as_str().to_string(),
            batch: spec.raw_value,
            status: if args.dry_run {
                "dry-run".to_string()
            } else {
                "committed".to_string()
            },
            committed_revision: Some(committed_rev),
            output_sha256: output_sha.clone(),
        };
        journal
            .write_atomic(journal_path, args.force)
            .map_err(CliError::from)?;
    }

    let mut reply = json!({
        "format": format.as_str(),
        "committed": committed,
        "dryRun": args.dry_run,
        "changed": changed,
        "revision": committed_rev,
        "appliedSteps": applied_steps,
        "summary": res.get("summary").cloned().unwrap_or(Value::Null),
    });
    if let Some(p) = output_path_str {
        reply["output"] = Value::String(p);
    }
    if let Some(n) = bytes_written {
        reply["bytesWritten"] = Value::from(n);
    }
    if let Some(sha) = output_sha {
        reply["outputSha256"] = Value::String(sha);
    }
    if let Some(ref jp) = args.journal {
        reply["journal"] = Value::String(jp.display().to_string());
    }
    Ok(reply)
}

pub fn run(engine: &Engine, args: &ExecArgs) -> Result<(Value, i32), CliError> {
    validate_exec_paths(args)?;
    if args.files.len() == 1 {
        let out = exec_one(engine, &args.files[0], args, None)?;
        return Ok((out, EXIT_OK));
    }

    let shared_batch = if args.replay_journal.is_none() {
        let src = args.batch.as_ref().ok_or_else(|| {
            CliError::usage(
                "missing-batch",
                "`exec` requires --batch <json-path|-> or --replay-journal <path>",
            )
        })?;
        Some(read_batch_json(src)?)
    } else {
        None
    };

    let mut results = Vec::with_capacity(args.files.len());
    let mut first_fail: Option<i32> = None;
    for path in &args.files {
        match exec_one(engine, path, args, shared_batch.as_ref()) {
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
                eprintln!("wasmoffice exec: {}: {err}", path.display());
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

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    static SEQ: AtomicU64 = AtomicU64::new(1);

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(label: &str) -> Self {
            let seq = SEQ.fetch_add(1, Ordering::Relaxed);
            let path = std::env::temp_dir().join(format!(
                "wasmoffice-cli-exec-test-{label}-{}-{seq}",
                std::process::id()
            ));
            fs::create_dir_all(&path).expect("create temp dir");
            Self(path)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    fn base_args(input: PathBuf) -> ExecArgs {
        ExecArgs {
            files: vec![input],
            batch: Some(BatchSource::File(PathBuf::from("batch.json"))),
            dry_run: false,
            out: None,
            out_dir: None,
            force: false,
            journal: None,
            replay_journal: None,
            password: None,
            font_dir: None,
        }
    }

    #[test]
    fn validate_exec_paths_rejects_journal_and_replay_overlap() {
        let dir = TempDir::new("journal-overlap");
        let input = dir.0.join("doc.docx");
        let output = dir.0.join("out.docx");
        let journal = dir.0.join("tx.json");
        fs::write(&input, b"orig").unwrap();

        // journal == input (normal and dry-run)
        let mut a = base_args(input.clone());
        a.journal = Some(input.clone());
        a.force = true;
        assert_eq!(validate_exec_paths(&a).unwrap_err().code, "journal-path-overlap");
        a.dry_run = true;
        assert_eq!(validate_exec_paths(&a).unwrap_err().code, "journal-path-overlap");

        // journal == output (normal and dry-run, --out and --out-dir)
        let mut b = base_args(input.clone());
        b.out = Some(output.clone());
        b.journal = Some(output.clone());
        b.force = true;
        assert_eq!(validate_exec_paths(&b).unwrap_err().code, "journal-path-overlap");
        b.dry_run = true;
        assert_eq!(validate_exec_paths(&b).unwrap_err().code, "journal-path-overlap");

        let out_dir = dir.0.join("out-dir");
        fs::create_dir_all(&out_dir).unwrap();
        let mut c = base_args(input.clone());
        c.out_dir = Some(out_dir.clone());
        c.journal = Some(out_dir.join("doc.docx"));
        assert_eq!(validate_exec_paths(&c).unwrap_err().code, "journal-path-overlap");

        // replay-journal == input and replay-journal == output
        let mut d = base_args(input.clone());
        d.replay_journal = Some(input.clone());
        assert_eq!(validate_exec_paths(&d).unwrap_err().code, "journal-path-overlap");

        let mut e = base_args(input.clone());
        e.out = Some(output.clone());
        e.replay_journal = Some(output.clone());
        assert_eq!(validate_exec_paths(&e).unwrap_err().code, "journal-path-overlap");

        // Existing journal rejected without --force, allowed with --force
        fs::write(&journal, b"{}").unwrap();
        let mut f = base_args(input.clone());
        f.out = Some(output.clone());
        f.journal = Some(journal.clone());
        assert!(validate_exec_paths(&f).is_err());
        f.force = true;
        assert!(validate_exec_paths(&f).is_ok());

        // Symlinked journal directory targeting non-existent output is rejected.
        #[cfg(unix)]
        {
            use std::os::unix::fs::symlink;
            let link_dir = dir.0.join("link-out");
            symlink(&out_dir, &link_dir).unwrap();
            let mut g = base_args(input.clone());
            g.out_dir = Some(out_dir.clone());
            g.journal = Some(link_dir.join("doc.docx"));
            g.force = true;
            assert_eq!(validate_exec_paths(&g).unwrap_err().code, "journal-path-overlap");
        }
    }
}
