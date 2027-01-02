use serde_json::{Value, json};
use std::fs;
use std::process::ExitCode;
use wasmoffice_host::{NativeCancelToken, NativeError, NativeFormat, NativeSession, OpenOptions};

struct CliArgs {
    read_only: bool,
    cancel: bool,
    positional: Vec<String>,
}

fn parse_args(raw: impl IntoIterator<Item = String>) -> Result<CliArgs, CliFailure> {
    let mut read_only = false;
    let mut cancel = false;
    let mut positional = Vec::new();
    let mut stop_flags = false;
    for arg in raw {
        if !stop_flags {
            match arg.as_str() {
                "--" => {
                    stop_flags = true;
                    continue;
                }
                "--read-only" => {
                    read_only = true;
                    continue;
                }
                "--cancel" => {
                    cancel = true;
                    continue;
                }
                "-h" | "--help" => {
                    return Err(CliFailure::help());
                }
                _ => {}
            }
        }
        positional.push(arg);
    }
    Ok(CliArgs {
        read_only,
        cancel,
        positional,
    })
}

struct CliFailure {
    exit_code: u8,
    code: String,
    message: String,
}

impl CliFailure {
    fn usage(message: impl Into<String>) -> Self {
        Self {
            exit_code: 2,
            code: "InvalidTarget".into(),
            message: message.into(),
        }
    }

    fn help() -> Self {
        Self {
            exit_code: 0,
            code: "Help".into(),
            message: "Usage: wasmoffice-cli [--read-only] [--cancel] <subcommand> <args...>\n\
Subcommands:\n\
  docx-replace <in.docx> <out.docx> <para_index> <new_text>\n\
  xlsx-set-num <in.xlsx> <out.xlsx> <sheet_index> <coord> <value>\n\
  pptx-set-text <in.pptx> <out.pptx> <slide_index> <shape_id> <new_text>\n\
  pdf-rotate <in.pdf> <out.pdf> <page_index> <degrees>"
                .into(),
        }
    }

    fn io(message: impl Into<String>) -> Self {
        Self {
            exit_code: 6,
            code: "IoError".into(),
            message: message.into(),
        }
    }

    fn from_engine(err: NativeError) -> Self {
        let exit_code = match err.code.as_str() {
            "PermissionDenied" => 3,
            "Cancelled" => 4,
            "VersionMismatch" | "StaleSnapshot" => 5,
            "IoError" => 6,
            _ => 1,
        };
        Self {
            exit_code,
            code: err.code,
            message: err.message,
        }
    }
}

fn parse_u64_id(val: &Value, field: &str) -> Result<u64, CliFailure> {
    if let Some(s) = val.get(field).and_then(|v| v.as_str()) {
        return s
            .parse::<u64>()
            .map_err(|e| CliFailure::io(format!("invalid {field} '{s}': {e}")));
    }
    if let Some(n) = val.get(field).and_then(|v| v.as_u64()) {
        return Ok(n);
    }
    Err(CliFailure::io(format!("missing '{field}' in engine response")))
}

fn make_cancel_token(enabled: bool) -> Result<Option<NativeCancelToken>, CliFailure> {
    if !enabled {
        return Ok(None);
    }
    let tok = NativeCancelToken::new().map_err(CliFailure::from_engine)?;
    tok.trigger("cli --cancel requested")
        .map_err(CliFailure::from_engine)?;
    Ok(Some(tok))
}

fn open_opts<'a>(
    input_path: &'a str,
    read_only: bool,
    cancel: Option<&'a NativeCancelToken>,
) -> OpenOptions<'a> {
    OpenOptions {
        source_id: Some(input_path),
        permissions: if read_only { Some(&["Read"]) } else { None },
        cancel,
        ..OpenOptions::default()
    }
}

fn read_input(path: &str) -> Result<Vec<u8>, CliFailure> {
    fs::read(path).map_err(|e| CliFailure::io(format!("failed to read '{path}': {e}")))
}

fn write_output(path: &str, bytes: &[u8]) -> Result<(), CliFailure> {
    fs::write(path, bytes).map_err(|e| CliFailure::io(format!("failed to write '{path}': {e}")))
}

fn receipt(cmd: &str, input: &str, output: &str, byte_len: usize, meta: &Value) -> Value {
    json!({
        "ok": true,
        "command": cmd,
        "input": input,
        "output": output,
        "bytes": byte_len,
        "sourceVersion": meta.get("sourceVersion").cloned().unwrap_or(Value::Null),
        "versionId": meta.get("versionId").cloned().unwrap_or(Value::Null),
        "contentHash": meta.get("contentHash").cloned().unwrap_or(Value::Null),
    })
}

fn run_docx_replace(args: &[String], read_only: bool, cancel_flag: bool) -> Result<Value, CliFailure> {
    if args.len() != 4 {
        return Err(CliFailure::usage(
            "docx-replace expects <in.docx> <out.docx> <para_index> <new_text>",
        ));
    }
    let (in_path, out_path, new_text) = (&args[0], &args[1], &args[3]);
    let para_index: usize = args[2]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid para_index '{}': {e}", args[2])))?;
    let bytes = read_input(in_path)?;
    let cancel = make_cancel_token(cancel_flag)?;
    let session = NativeSession::new(NativeFormat::Docx).map_err(CliFailure::from_engine)?;
    session
        .open_bytes(&bytes, open_opts(in_path, read_only, cancel.as_ref()))
        .map_err(CliFailure::from_engine)?;
    let ids = session.paragraph_ids().map_err(CliFailure::from_engine)?;
    let para_id = *ids
        .get(para_index)
        .ok_or_else(|| CliFailure::usage(format!("para_index {para_index} out of bounds ({})", ids.len())))?;
    session
        .replace_paragraph_text(para_id, new_text, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    let saved = session
        .save(None, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    write_output(out_path, &saved.bytes)?;
    let _ = session.close();
    Ok(receipt("docx-replace", in_path, out_path, saved.bytes.len(), &saved.meta))
}

fn run_xlsx_set_num(args: &[String], read_only: bool, cancel_flag: bool) -> Result<Value, CliFailure> {
    if args.len() != 5 {
        return Err(CliFailure::usage(
            "xlsx-set-num expects <in.xlsx> <out.xlsx> <sheet_index> <coord> <value>",
        ));
    }
    let (in_path, out_path, coord) = (&args[0], &args[1], &args[3]);
    let sheet_index: usize = args[2]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid sheet_index '{}': {e}", args[2])))?;
    let value: f64 = args[4]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid numeric value '{}': {e}", args[4])))?;
    if !value.is_finite() {
        return Err(CliFailure::usage("value must be finite"));
    }
    let bytes = read_input(in_path)?;
    let cancel = make_cancel_token(cancel_flag)?;
    let session = NativeSession::new(NativeFormat::Xlsx).map_err(CliFailure::from_engine)?;
    let mut opts = open_opts(in_path, read_only, cancel.as_ref());
    opts.calc_mode = Some("automatic");
    session
        .open_bytes(&bytes, opts)
        .map_err(CliFailure::from_engine)?;
    let names = session.sheet_names().map_err(CliFailure::from_engine)?;
    let sheet_name = names
        .get(sheet_index)
        .ok_or_else(|| CliFailure::usage(format!("sheet_index {sheet_index} out of bounds ({})", names.len())))?;
    session
        .set_cell_number(sheet_name, coord, value, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    session.recalculate().map_err(CliFailure::from_engine)?;
    let saved = session
        .save(None, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    write_output(out_path, &saved.bytes)?;
    let _ = session.close();
    Ok(receipt("xlsx-set-num", in_path, out_path, saved.bytes.len(), &saved.meta))
}

fn run_pptx_set_text(args: &[String], read_only: bool, cancel_flag: bool) -> Result<Value, CliFailure> {
    if args.len() != 5 {
        return Err(CliFailure::usage(
            "pptx-set-text expects <in.pptx> <out.pptx> <slide_index> <shape_id> <new_text>",
        ));
    }
    let (in_path, out_path, new_text) = (&args[0], &args[1], &args[4]);
    let slide_index: i32 = args[2]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid slide_index '{}': {e}", args[2])))?;
    let shape_id: u32 = args[3]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid shape_id '{}': {e}", args[3])))?;
    let bytes = read_input(in_path)?;
    let cancel = make_cancel_token(cancel_flag)?;
    let session = NativeSession::new(NativeFormat::Pptx).map_err(CliFailure::from_engine)?;
    session
        .open_bytes(&bytes, open_opts(in_path, read_only, cancel.as_ref()))
        .map_err(CliFailure::from_engine)?;
    let slide_info = session
        .slide_shapes(slide_index)
        .map_err(CliFailure::from_engine)?;
    let slide_id = parse_u64_id(&slide_info, "slideId")?;
    session
        .set_shape_text(slide_id, shape_id, &[new_text.as_str()], cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    let saved = session
        .save(None, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    write_output(out_path, &saved.bytes)?;
    let _ = session.close();
    Ok(receipt("pptx-set-text", in_path, out_path, saved.bytes.len(), &saved.meta))
}

fn run_pdf_rotate(args: &[String], read_only: bool, cancel_flag: bool) -> Result<Value, CliFailure> {
    if args.len() != 4 {
        return Err(CliFailure::usage(
            "pdf-rotate expects <in.pdf> <out.pdf> <page_index> <degrees>",
        ));
    }
    let (in_path, out_path) = (&args[0], &args[1]);
    let page_index: i32 = args[2]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid page_index '{}': {e}", args[2])))?;
    let degrees: i32 = args[3]
        .parse()
        .map_err(|e| CliFailure::usage(format!("invalid degrees '{}': {e}", args[3])))?;
    let bytes = read_input(in_path)?;
    let cancel = make_cancel_token(cancel_flag)?;
    let session = NativeSession::new(NativeFormat::Pdf).map_err(CliFailure::from_engine)?;
    session
        .open_bytes(&bytes, open_opts(in_path, read_only, cancel.as_ref()))
        .map_err(CliFailure::from_engine)?;
    let meta = session
        .page_meta(page_index)
        .map_err(CliFailure::from_engine)?;
    let page_id = parse_u64_id(&meta, "pageId")?;
    session
        .rotate_page(page_id, degrees, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    let saved = session
        .save_pdf(None, false, cancel.as_ref())
        .map_err(CliFailure::from_engine)?;
    write_output(out_path, &saved.bytes)?;
    let _ = session.close();
    Ok(receipt("pdf-rotate", in_path, out_path, saved.bytes.len(), &saved.meta))
}

fn run() -> Result<Value, CliFailure> {
    let args = parse_args(std::env::args().skip(1))?;
    let (sub, rest) = args
        .positional
        .split_first()
        .ok_or_else(|| CliFailure::usage("missing subcommand"))?;
    match sub.as_str() {
        "docx-replace" => run_docx_replace(rest, args.read_only, args.cancel),
        "xlsx-set-num" => run_xlsx_set_num(rest, args.read_only, args.cancel),
        "pptx-set-text" => run_pptx_set_text(rest, args.read_only, args.cancel),
        "pdf-rotate" => run_pdf_rotate(rest, args.read_only, args.cancel),
        other => Err(CliFailure::usage(format!("unknown subcommand: {other}"))),
    }
}

fn main() -> ExitCode {
    match run() {
        Ok(value) => {
            println!("{value}");
            ExitCode::SUCCESS
        }
        Err(err) if err.exit_code == 0 => {
            println!("{}", err.message);
            ExitCode::SUCCESS
        }
        Err(err) => {
            let payload = json!({
                "ok": false,
                "error": {
                    "code": err.code,
                    "message": err.message,
                }
            });
            eprintln!("{payload}");
            ExitCode::from(err.exit_code)
        }
    }
}
