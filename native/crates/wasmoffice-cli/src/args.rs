//! Strict hand-rolled CLI argument parser with zero unknown-flag tolerance.

use std::path::PathBuf;

use crate::exit::CliError;

pub const USAGE: &str = "\
wasmoffice — native headless Office/PDF processor

USAGE:
  wasmoffice version
  wasmoffice inspect <files...> [--mode quick|full] [--password <pw>] [--font-pack <dir>] [--max-read-bytes N] [--max-range-requests N]
  wasmoffice extract <files...> [--mode blocks|text|rows|outline] [--sheet <id>] [--range <A1>] [--from N] [--to N] [--password <pw>] [--font-pack <dir>] [--max-bytes N]
  wasmoffice exec <files...> --batch <json-path|-> [--dry-run] [--out <path> | --out-dir <dir>] [--force] [--journal <path>] [--replay-journal <path>] [--password <pw>] [--font-pack <dir>]
  wasmoffice convert <files...> --to <pdf|html|md|markdown|csv|docx|xlsx|pptx|txt> [--out <path> | --out-dir <dir>] [--sheet <id>] [--force] [--password <pw>] [--font-pack <dir>]
  wasmoffice render <file> --out <path> [--page N | --slide N | --sheet <id> [--range A1] [--sheet-page N]] [--rect x,y,w,h] [--scale S] [--max-edge N] [--format png|rgba] [--background white|transparent] [--strict-fonts] [--allow-hidden] [--max-edge-limit N] [--max-pixels N] [--max-working-set N] [--tile-size N] [--force] [--password <pw>] [--font-pack <dir>]
";

#[derive(Debug)]
pub enum Command {
    Version,
    Help,
    Inspect(InspectArgs),
    Extract(ExtractArgs),
    Exec(ExecArgs),
    Convert(ConvertArgs),
    Render(RenderArgs),
}

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
pub enum InspectMode {
    Quick,
    Full,
}

#[derive(Debug)]
pub struct InspectArgs {
    pub files: Vec<PathBuf>,
    pub mode: InspectMode,
    pub password: Option<String>,
    pub font_pack: Option<PathBuf>,
    pub max_read_bytes: Option<u64>,
    pub max_range_requests: Option<u64>,
}

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
pub enum ExtractMode {
    Blocks,
    Text,
    Rows,
    Outline,
}

#[derive(Debug)]
pub struct ExtractArgs {
    pub files: Vec<PathBuf>,
    pub mode: ExtractMode,
    pub sheet: Option<String>,
    pub range: Option<String>,
    pub from: Option<i64>,
    pub to: Option<i64>,
    pub password: Option<String>,
    pub font_pack: Option<PathBuf>,
    pub max_bytes: Option<u64>,
}

#[derive(Clone, Debug)]
pub enum BatchSource {
    File(PathBuf),
    Stdin,
}

#[derive(Debug)]
pub struct ExecArgs {
    pub files: Vec<PathBuf>,
    pub batch: Option<BatchSource>,
    pub dry_run: bool,
    pub out: Option<PathBuf>,
    pub out_dir: Option<PathBuf>,
    pub force: bool,
    pub journal: Option<PathBuf>,
    pub replay_journal: Option<PathBuf>,
    pub password: Option<String>,
    pub font_pack: Option<PathBuf>,
}

#[derive(Debug)]
pub struct ConvertArgs {
    pub files: Vec<PathBuf>,
    pub to: String,
    pub out: Option<PathBuf>,
    pub out_dir: Option<PathBuf>,
    pub sheet: Option<String>,
    pub force: bool,
    pub password: Option<String>,
    pub font_pack: Option<PathBuf>,
}

#[derive(Copy, Clone, Debug)]
pub struct RenderRectArg {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
pub enum RenderFormatArg {
    Png,
    Rgba,
}

#[derive(Copy, Clone, Debug, Eq, PartialEq)]
pub enum RenderBackgroundArg {
    White,
    Transparent,
}

#[derive(Debug)]
pub struct RenderArgs {
    pub file: PathBuf,
    pub out: PathBuf,
    pub page: Option<u32>,
    pub slide: Option<u32>,
    pub sheet: Option<String>,
    pub range: Option<String>,
    pub sheet_page: Option<u32>,
    pub rect: Option<RenderRectArg>,
    pub scale: Option<f64>,
    pub max_edge: Option<f64>,
    pub format: RenderFormatArg,
    pub background: RenderBackgroundArg,
    pub strict_fonts: bool,
    pub allow_hidden: bool,
    pub max_edge_limit: Option<u32>,
    pub max_pixels: Option<u64>,
    pub max_working_set: Option<u64>,
    pub tile_size: Option<u32>,
    pub force: bool,
    pub password: Option<String>,
    pub font_pack: Option<PathBuf>,
}

/// Split `--flag=value` into `("--flag", Some("value"))` without losing embedded `=`.
fn split_flag(arg: &str) -> (&str, Option<&str>) {
    if arg.starts_with("--") {
        if let Some((k, v)) = arg.split_once('=') {
            return (k, Some(v));
        }
    }
    (arg, None)
}

fn take_value(
    args: &[String],
    idx: &mut usize,
    flag: &str,
    inline: Option<&str>,
) -> Result<String, CliError> {
    if let Some(v) = inline {
        return Ok(v.to_string());
    }
    *idx += 1;
    args.get(*idx).cloned().ok_or_else(|| {
        CliError::usage("missing-arg-value", format!("Flag {flag} requires a value"))
    })
}

fn reject_inline(flag: &str, inline: Option<&str>) -> Result<(), CliError> {
    if inline.is_some() {
        return Err(CliError::usage(
            "unexpected-flag-value",
            format!("Flag {flag} does not accept a value"),
        ));
    }
    Ok(())
}

fn parse_pos_u32(flag: &str, raw: &str) -> Result<u32, CliError> {
    let value: u32 = raw.parse().map_err(|_| {
        CliError::usage(
            "invalid-number",
            format!("Flag {flag} expects a positive integer (got \"{raw}\")"),
        )
    })?;
    if value == 0 {
        return Err(CliError::usage(
            "invalid-number",
            format!("Flag {flag} must be >= 1 (got 0)"),
        ));
    }
    Ok(value)
}

fn parse_pos_u64(flag: &str, raw: &str) -> Result<u64, CliError> {
    let value: u64 = raw.parse().map_err(|_| {
        CliError::usage(
            "invalid-number",
            format!("Flag {flag} expects a positive integer (got \"{raw}\")"),
        )
    })?;
    if value == 0 {
        return Err(CliError::usage(
            "invalid-number",
            format!("Flag {flag} must be >= 1 (got 0)"),
        ));
    }
    Ok(value)
}

fn parse_pos_i64(flag: &str, raw: &str) -> Result<i64, CliError> {
    let value: i64 = raw.parse().map_err(|_| {
        CliError::usage(
            "invalid-number",
            format!("Flag {flag} expects a positive integer (got \"{raw}\")"),
        )
    })?;
    if value <= 0 {
        return Err(CliError::usage(
            "invalid-number",
            format!("Flag {flag} must be >= 1 (got {value})"),
        ));
    }
    Ok(value)
}

fn parse_pos_f64(flag: &str, raw: &str) -> Result<f64, CliError> {
    let value: f64 = raw.parse().map_err(|_| {
        CliError::usage(
            "invalid-number",
            format!("Flag {flag} expects a positive finite number (got \"{raw}\")"),
        )
    })?;
    if !value.is_finite() || value <= 0.0 {
        return Err(CliError::usage(
            "invalid-number",
            format!("Flag {flag} must be a positive finite number (got \"{raw}\")"),
        ));
    }
    Ok(value)
}

fn parse_rect(raw: &str) -> Result<RenderRectArg, CliError> {
    let parts: Vec<&str> = raw.split(',').collect();
    if parts.len() != 4 {
        return Err(CliError::usage(
            "invalid-rect",
            format!("--rect expects 4 comma-separated numbers x,y,w,h (got \"{raw}\")"),
        ));
    }
    let mut vals = [0.0f64; 4];
    for (i, part) in parts.iter().enumerate() {
        let trimmed = part.trim();
        let v: f64 = trimmed.parse().map_err(|_| {
            CliError::usage(
                "invalid-rect",
                format!("--rect component {i} is not a valid number (got \"{trimmed}\")"),
            )
        })?;
        if !v.is_finite() {
            return Err(CliError::usage(
                "invalid-rect",
                format!("--rect component {i} must be finite (got \"{trimmed}\")"),
            ));
        }
        vals[i] = v;
    }
    if vals[2] <= 0.0 || vals[3] <= 0.0 {
        return Err(CliError::usage(
            "invalid-rect",
            format!(
                "--rect width and height must be positive (got w={}, h={})",
                vals[2], vals[3]
            ),
        ));
    }
    Ok(RenderRectArg {
        x: vals[0],
        y: vals[1],
        width: vals[2],
        height: vals[3],
    })
}

fn set_once<T>(slot: &mut Option<T>, flag: &str, value: T) -> Result<(), CliError> {
    if slot.is_some() {
        return Err(CliError::usage(
            "duplicate-flag",
            format!("Flag {flag} may only be specified once"),
        ));
    }
    *slot = Some(value);
    Ok(())
}

pub fn parse_args(raw: &[String]) -> Result<Command, CliError> {
    let Some(first) = raw.first() else {
        return Err(CliError::usage(
            "missing-command",
            "Missing subcommand (expected version, inspect, extract, exec, convert, or render)",
        ));
    };
    let rest = &raw[1..];
    match first.as_str() {
        "help" | "--help" | "-h" => Ok(Command::Help),
        "version" | "--version" | "-V" => {
            if !rest.is_empty() {
                return Err(CliError::usage(
                    "unexpected-arg",
                    format!("`version` does not accept arguments (got \"{}\")", rest[0]),
                ));
            }
            Ok(Command::Version)
        }
        "inspect" => Ok(Command::Inspect(parse_inspect(rest)?)),
        "extract" => Ok(Command::Extract(parse_extract(rest)?)),
        "exec" => Ok(Command::Exec(parse_exec(rest)?)),
        "convert" => Ok(Command::Convert(parse_convert(rest)?)),
        "render" => Ok(Command::Render(parse_render(rest)?)),
        other => Err(CliError::usage(
            "unknown-command",
            format!("Unknown subcommand \"{other}\""),
        )),
    }
}

fn parse_inspect(args: &[String]) -> Result<InspectArgs, CliError> {
    let mut files = Vec::new();
    let mut mode: Option<InspectMode> = None;
    let mut password = None;
    let mut font_pack = None;
    let mut max_read_bytes = None;
    let mut max_range_requests = None;
    let mut end_opts = false;
    let mut i = 0;
    while i < args.len() {
        let token = &args[i];
        if !end_opts && token == "--" {
            end_opts = true;
            i += 1;
            continue;
        }
        if !end_opts && token.starts_with('-') && token != "-" {
            let (flag, inline) = split_flag(token);
            match flag {
                "--mode" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    let parsed = match v.to_ascii_lowercase().as_str() {
                        "quick" => InspectMode::Quick,
                        "full" => InspectMode::Full,
                        _ => {
                            return Err(CliError::usage(
                                "invalid-mode",
                                format!("--mode expects \"quick\" or \"full\" (got \"{v}\")"),
                            ));
                        }
                    };
                    set_once(&mut mode, flag, parsed)?;
                }
                "--password" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut password, flag, v)?;
                }
                "--font-pack" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut font_pack, flag, PathBuf::from(v))?;
                }
                "--max-read-bytes" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_read_bytes, flag, parse_pos_u64(flag, &v)?)?;
                }
                "--max-range-requests" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_range_requests, flag, parse_pos_u64(flag, &v)?)?;
                }
                other => {
                    return Err(CliError::usage(
                        "unknown-flag",
                        format!("Unknown flag for `inspect`: \"{other}\""),
                    ));
                }
            }
        } else {
            files.push(PathBuf::from(token));
        }
        i += 1;
    }
    if files.is_empty() {
        return Err(CliError::usage(
            "missing-input",
            "`inspect` requires at least one input file",
        ));
    }
    Ok(InspectArgs {
        files,
        mode: mode.unwrap_or(InspectMode::Quick),
        password,
        font_pack,
        max_read_bytes,
        max_range_requests,
    })
}

fn parse_extract(args: &[String]) -> Result<ExtractArgs, CliError> {
    let mut files = Vec::new();
    let mut mode: Option<ExtractMode> = None;
    let mut sheet = None;
    let mut range = None;
    let mut from = None;
    let mut to = None;
    let mut password = None;
    let mut font_pack = None;
    let mut max_bytes = None;
    let mut end_opts = false;
    let mut i = 0;
    while i < args.len() {
        let token = &args[i];
        if !end_opts && token == "--" {
            end_opts = true;
            i += 1;
            continue;
        }
        if !end_opts && token.starts_with('-') && token != "-" {
            let (flag, inline) = split_flag(token);
            match flag {
                "--mode" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    let parsed = match v.to_ascii_lowercase().as_str() {
                        "blocks" => ExtractMode::Blocks,
                        "text" => ExtractMode::Text,
                        "rows" => ExtractMode::Rows,
                        "outline" => ExtractMode::Outline,
                        _ => {
                            return Err(CliError::usage(
                                "invalid-mode",
                                format!(
                                    "--mode expects \"blocks\", \"text\", \"rows\", or \"outline\" (got \"{v}\")"
                                ),
                            ));
                        }
                    };
                    set_once(&mut mode, flag, parsed)?;
                }
                "--sheet" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut sheet, flag, v)?;
                }
                "--range" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut range, flag, v)?;
                }
                "--from" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut from, flag, parse_pos_i64(flag, &v)?)?;
                }
                "--to" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut to, flag, parse_pos_i64(flag, &v)?)?;
                }
                "--password" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut password, flag, v)?;
                }
                "--font-pack" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut font_pack, flag, PathBuf::from(v))?;
                }
                "--max-bytes" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_bytes, flag, parse_pos_u64(flag, &v)?)?;
                }
                other => {
                    return Err(CliError::usage(
                        "unknown-flag",
                        format!("Unknown flag for `extract`: \"{other}\""),
                    ));
                }
            }
        } else {
            files.push(PathBuf::from(token));
        }
        i += 1;
    }
    if files.is_empty() {
        return Err(CliError::usage(
            "missing-input",
            "`extract` requires at least one input file",
        ));
    }
    if let (Some(f), Some(t)) = (from, to) {
        if f > t {
            return Err(CliError::usage(
                "invalid-range",
                format!("--from ({f}) must not exceed --to ({t})"),
            ));
        }
    }
    Ok(ExtractArgs {
        files,
        mode: mode.unwrap_or(ExtractMode::Blocks),
        sheet,
        range,
        from,
        to,
        password,
        font_pack,
        max_bytes,
    })
}

fn parse_exec(args: &[String]) -> Result<ExecArgs, CliError> {
    let mut files = Vec::new();
    let mut batch: Option<BatchSource> = None;
    let mut dry_run = false;
    let mut out = None;
    let mut out_dir = None;
    let mut force = false;
    let mut journal = None;
    let mut replay_journal = None;
    let mut password = None;
    let mut font_pack = None;
    let mut end_opts = false;
    let mut i = 0;
    while i < args.len() {
        let token = &args[i];
        if !end_opts && token == "--" {
            end_opts = true;
            i += 1;
            continue;
        }
        if !end_opts && token.starts_with('-') && token != "-" {
            let (flag, inline) = split_flag(token);
            match flag {
                "--batch" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    let src = if v == "-" {
                        BatchSource::Stdin
                    } else {
                        BatchSource::File(PathBuf::from(v))
                    };
                    set_once(&mut batch, flag, src)?;
                }
                "--dry-run" => {
                    reject_inline(flag, inline)?;
                    dry_run = true;
                }
                "--out" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut out, flag, PathBuf::from(v))?;
                }
                "--out-dir" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut out_dir, flag, PathBuf::from(v))?;
                }
                "--force" => {
                    reject_inline(flag, inline)?;
                    force = true;
                }
                "--journal" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut journal, flag, PathBuf::from(v))?;
                }
                "--replay-journal" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut replay_journal, flag, PathBuf::from(v))?;
                }
                "--password" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut password, flag, v)?;
                }
                "--font-pack" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut font_pack, flag, PathBuf::from(v))?;
                }
                other => {
                    return Err(CliError::usage(
                        "unknown-flag",
                        format!("Unknown flag for `exec`: \"{other}\""),
                    ));
                }
            }
        } else {
            files.push(PathBuf::from(token));
        }
        i += 1;
    }
    if files.is_empty() {
        return Err(CliError::usage(
            "missing-input",
            "`exec` requires at least one input file",
        ));
    }
    if batch.is_none() && replay_journal.is_none() {
        return Err(CliError::usage(
            "missing-batch",
            "`exec` requires --batch <json-path|-> or --replay-journal <path>",
        ));
    }
    if out.is_some() && out_dir.is_some() {
        return Err(CliError::usage(
            "conflicting-flags",
            "--out and --out-dir cannot be used together",
        ));
    }
    if out.is_some() && files.len() > 1 {
        return Err(CliError::usage(
            "conflicting-flags",
            "--out can only be used with a single input file (use --out-dir for multiple files)",
        ));
    }
    if (journal.is_some() || replay_journal.is_some()) && files.len() > 1 {
        return Err(CliError::usage(
            "conflicting-flags",
            "--journal / --replay-journal can only be used with a single input file",
        ));
    }
    Ok(ExecArgs {
        files,
        batch,
        dry_run,
        out,
        out_dir,
        force,
        journal,
        replay_journal,
        password,
        font_pack,
    })
}

fn parse_convert(args: &[String]) -> Result<ConvertArgs, CliError> {
    let mut files = Vec::new();
    let mut to = None;
    let mut out = None;
    let mut out_dir = None;
    let mut sheet = None;
    let mut force = false;
    let mut password = None;
    let mut font_pack = None;
    let mut end_opts = false;
    let mut i = 0;
    while i < args.len() {
        let token = &args[i];
        if !end_opts && token == "--" {
            end_opts = true;
            i += 1;
            continue;
        }
        if !end_opts && token.starts_with('-') && token != "-" {
            let (flag, inline) = split_flag(token);
            match flag {
                "--to" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    let normalized = v.trim().trim_start_matches('.').to_ascii_lowercase();
                    if !matches!(
                        normalized.as_str(),
                        "pdf" | "html" | "md" | "markdown" | "csv" | "docx" | "xlsx" | "pptx" | "txt"
                    ) {
                        return Err(CliError::usage(
                            "unsupported-conversion",
                            format!("Unsupported --to target format: \"{v}\""),
                        ));
                    }
                    set_once(&mut to, flag, normalized)?;
                }
                "--out" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut out, flag, PathBuf::from(v))?;
                }
                "--out-dir" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut out_dir, flag, PathBuf::from(v))?;
                }
                "--sheet" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut sheet, flag, v)?;
                }
                "--force" => {
                    reject_inline(flag, inline)?;
                    force = true;
                }
                "--password" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut password, flag, v)?;
                }
                "--font-pack" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut font_pack, flag, PathBuf::from(v))?;
                }
                other => {
                    return Err(CliError::usage(
                        "unknown-flag",
                        format!("Unknown flag for `convert`: \"{other}\""),
                    ));
                }
            }
        } else {
            files.push(PathBuf::from(token));
        }
        i += 1;
    }
    if files.is_empty() {
        return Err(CliError::usage(
            "missing-input",
            "`convert` requires at least one input file",
        ));
    }
    let to = to.ok_or_else(|| {
        CliError::usage("missing-to", "`convert` requires --to <format>")
    })?;
    if out.is_some() && out_dir.is_some() {
        return Err(CliError::usage(
            "conflicting-flags",
            "--out and --out-dir cannot be used together",
        ));
    }
    if out.is_some() && files.len() > 1 {
        return Err(CliError::usage(
            "conflicting-flags",
            "--out can only be used with a single input file (use --out-dir for multiple files)",
        ));
    }
    if files.len() > 1 && out_dir.is_none() {
        return Err(CliError::usage(
            "missing-out-dir",
            "`convert` with multiple input files requires --out-dir <dir>",
        ));
    }
    if files.len() == 1 && out.is_none() && out_dir.is_none() {
        return Err(CliError::usage(
            "missing-output",
            "`convert` requires --out <path> or --out-dir <dir>",
        ));
    }
    Ok(ConvertArgs {
        files,
        to,
        out,
        out_dir,
        sheet,
        force,
        password,
        font_pack,
    })
}

fn parse_render(args: &[String]) -> Result<RenderArgs, CliError> {
    let mut files = Vec::new();
    let mut out = None;
    let mut page = None;
    let mut slide = None;
    let mut sheet = None;
    let mut range = None;
    let mut sheet_page = None;
    let mut rect = None;
    let mut scale = None;
    let mut max_edge = None;
    let mut format: Option<RenderFormatArg> = None;
    let mut background: Option<RenderBackgroundArg> = None;
    let mut strict_fonts = false;
    let mut allow_hidden = false;
    let mut max_edge_limit = None;
    let mut max_pixels = None;
    let mut max_working_set = None;
    let mut tile_size = None;
    let mut force = false;
    let mut password = None;
    let mut font_pack = None;
    let mut end_opts = false;
    let mut i = 0;
    while i < args.len() {
        let token = &args[i];
        if !end_opts && token == "--" {
            end_opts = true;
            i += 1;
            continue;
        }
        if !end_opts && token.starts_with('-') && token != "-" {
            let (flag, inline) = split_flag(token);
            match flag {
                "--out" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut out, flag, PathBuf::from(v))?;
                }
                "--page" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut page, flag, parse_pos_u32(flag, &v)?)?;
                }
                "--slide" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut slide, flag, parse_pos_u32(flag, &v)?)?;
                }
                "--sheet" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut sheet, flag, v)?;
                }
                "--range" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut range, flag, v)?;
                }
                "--sheet-page" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut sheet_page, flag, parse_pos_u32(flag, &v)?)?;
                }
                "--rect" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut rect, flag, parse_rect(&v)?)?;
                }
                "--scale" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut scale, flag, parse_pos_f64(flag, &v)?)?;
                }
                "--max-edge" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_edge, flag, parse_pos_f64(flag, &v)?)?;
                }
                "--format" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    let parsed = match v.to_ascii_lowercase().as_str() {
                        "png" => RenderFormatArg::Png,
                        "rgba" => RenderFormatArg::Rgba,
                        _ => {
                            return Err(CliError::usage(
                                "invalid-format",
                                format!("--format expects \"png\" or \"rgba\" (got \"{v}\")"),
                            ));
                        }
                    };
                    set_once(&mut format, flag, parsed)?;
                }
                "--background" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    let parsed = match v.to_ascii_lowercase().as_str() {
                        "white" => RenderBackgroundArg::White,
                        "transparent" => RenderBackgroundArg::Transparent,
                        _ => {
                            return Err(CliError::usage(
                                "invalid-background",
                                format!(
                                    "--background expects \"white\" or \"transparent\" (got \"{v}\")"
                                ),
                            ));
                        }
                    };
                    set_once(&mut background, flag, parsed)?;
                }
                "--strict-fonts" => {
                    reject_inline(flag, inline)?;
                    strict_fonts = true;
                }
                "--allow-hidden" => {
                    reject_inline(flag, inline)?;
                    allow_hidden = true;
                }
                "--max-edge-limit" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_edge_limit, flag, parse_pos_u32(flag, &v)?)?;
                }
                "--max-pixels" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_pixels, flag, parse_pos_u64(flag, &v)?)?;
                }
                "--max-working-set" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut max_working_set, flag, parse_pos_u64(flag, &v)?)?;
                }
                "--tile-size" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut tile_size, flag, parse_pos_u32(flag, &v)?)?;
                }
                "--force" => {
                    reject_inline(flag, inline)?;
                    force = true;
                }
                "--password" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut password, flag, v)?;
                }
                "--font-pack" => {
                    let v = take_value(args, &mut i, flag, inline)?;
                    set_once(&mut font_pack, flag, PathBuf::from(v))?;
                }
                other => {
                    return Err(CliError::usage(
                        "unknown-flag",
                        format!("Unknown flag for `render`: \"{other}\""),
                    ));
                }
            }
        } else {
            files.push(PathBuf::from(token));
        }
        i += 1;
    }
    if files.len() != 1 {
        return Err(CliError::usage(
            "invalid-input-count",
            format!("`render` expects exactly one input file (got {})", files.len()),
        ));
    }
    let out = out.ok_or_else(|| {
        CliError::usage("missing-out", "`render` requires --out <path>")
    })?;
    let target_modes = u8::from(page.is_some()) + u8::from(slide.is_some()) + u8::from(sheet.is_some());
    if target_modes > 1 {
        return Err(CliError::usage(
            "conflicting-targets",
            "--page, --slide, and --sheet are mutually exclusive",
        ));
    }
    if sheet.is_none() && (range.is_some() || sheet_page.is_some()) {
        return Err(CliError::usage(
            "missing-sheet",
            "--range and --sheet-page require --sheet <id>",
        ));
    }
    Ok(RenderArgs {
        file: files.remove(0),
        out,
        page,
        slide,
        sheet,
        range,
        sheet_page,
        rect,
        scale,
        max_edge,
        format: format.unwrap_or(RenderFormatArg::Png),
        background: background.unwrap_or(RenderBackgroundArg::White),
        strict_fonts,
        allow_hidden,
        max_edge_limit,
        max_pixels,
        max_working_set,
        tile_size,
        force,
        password,
        font_pack,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_args_uses_font_pack_and_rejects_legacy_flags() {
        let ok = parse_args(&[
            "render".into(),
            "in.docx".into(),
            "--out".into(),
            "out.png".into(),
            "--font-pack".into(),
            "./fonts".into(),
        ])
        .unwrap();
        match ok {
            Command::Render(args) => assert_eq!(args.font_pack, Some(PathBuf::from("./fonts"))),
            other => panic!("Unexpected command: {other:?}"),
        }

        for legacy in ["--font-dir", "--profile"] {
            let err = parse_args(&[
                "render".into(),
                "in.docx".into(),
                "--out".into(),
                "out.png".into(),
                legacy.into(),
                "./fonts".into(),
            ])
            .unwrap_err();
            assert_eq!(err.code, "unknown-flag");
        }
    }
}
