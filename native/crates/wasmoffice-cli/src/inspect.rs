//! `wasmoffice inspect` subcommand backed by P26 quick/full host inspection.

use std::path::Path;

use serde_json::{json, Value};
use wasmoffice_host::{inspect_path, Engine, Format, InspectOptions};

use crate::args::{InspectArgs, InspectMode};
use crate::exit::{exit_code_for_error, CliError, EXIT_OK};

/// Detect document format from path extension first, falling back to quick inspection.
pub fn detect_format(
    engine: &Engine,
    path: &Path,
    password: Option<&str>,
    font_pack: Option<&Path>,
) -> Result<Format, CliError> {
    if let Some(ext) = path.extension().and_then(|s| s.to_str()) {
        if let Some(fmt) = Format::from_extension(ext) {
            return Ok(fmt);
        }
    }
    let opts = InspectOptions {
        mode: "quick".to_string(),
        password: password.map(ToOwned::to_owned),
        font_pack: font_pack.map(ToOwned::to_owned),
        max_read_bytes: None,
        max_range_requests: None,
        cancel: None,
    };
    let report = inspect_path(engine, path, opts).map_err(CliError::from)?;
    let raw_fmt = report
        .get("format")
        .and_then(Value::as_str)
        .unwrap_or("unknown");
    Format::from_str_name(raw_fmt)
        .filter(|f| !matches!(f, Format::Inspect | Format::Importer))
        .ok_or_else(|| {
            CliError::input(
                "unsupported-format",
                format!("Unsupported or unrecognized document format \"{raw_fmt}\" for {}", path.display()),
            )
        })
}

pub fn run(engine: &Engine, args: &InspectArgs) -> Result<(Value, i32), CliError> {
    let max_range_requests = match args.max_range_requests {
        Some(v) => Some(u32::try_from(v).map_err(|_| {
            CliError::usage(
                "invalid-number",
                format!("--max-range-requests exceeds u32 maximum (got {v})"),
            )
        })?),
        None => None,
    };
    let mode_str = match args.mode {
        InspectMode::Quick => "quick",
        InspectMode::Full => "full",
    };

    if args.files.len() == 1 {
        let path = &args.files[0];
        let opts = InspectOptions {
            mode: mode_str.to_string(),
            password: args.password.clone(),
            font_pack: args.font_pack.clone(),
            max_read_bytes: args.max_read_bytes,
            max_range_requests,
            cancel: None,
        };
        let report = inspect_path(engine, path, opts).map_err(CliError::from)?;
        return Ok((report, EXIT_OK));
    }

    let mut results = Vec::with_capacity(args.files.len());
    let mut first_fail: Option<i32> = None;
    for path in &args.files {
        let opts = InspectOptions {
            mode: mode_str.to_string(),
            password: args.password.clone(),
            font_pack: args.font_pack.clone(),
            max_read_bytes: args.max_read_bytes,
            max_range_requests,
            cancel: None,
        };
        match inspect_path(engine, path, opts) {
            Ok(report) => {
                results.push(json!({
                    "input": path.display().to_string(),
                    "ok": true,
                    "exitCode": EXIT_OK,
                    "result": report,
                }));
            }
            Err(err) => {
                let code = exit_code_for_error(&err);
                eprintln!("wasmoffice inspect: {}: {err}", path.display());
                if first_fail.is_none() {
                    first_fail = Some(code);
                }
                let cli_err = CliError::from(err);
                results.push(json!({
                    "input": path.display().to_string(),
                    "ok": false,
                    "exitCode": code,
                    "error": cli_err.to_json(),
                }));
            }
        }
    }

    let ok = first_fail.is_none();
    let exit_code = first_fail.unwrap_or(EXIT_OK);
    Ok((json!({ "ok": ok, "results": results }), exit_code))
}
