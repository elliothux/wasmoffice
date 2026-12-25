//! `wasmoffice` native CLI entrypoint (P37.3 & P38.3).
//!
//! Stdout carries only contracted JSON output; all diagnostics go strictly to stderr.

mod args;
mod convert;
mod exec;
mod exit;
mod extract;
mod inspect;
mod render;

use std::io::{self, Write};
use std::process::ExitCode;

use serde_json::{json, Value};
use wasmoffice_host::Engine;

use crate::args::{parse_args, Command, USAGE};
use crate::exit::{CliError, EXIT_OK};

fn write_json_stdout(value: &Value) -> Result<(), CliError> {
    let encoded = serde_json::to_string(value).map_err(|e| {
        CliError::internal("json-encode", format!("Failed to serialize stdout JSON: {e}"))
    })?;
    let mut stdout = io::stdout().lock();
    stdout
        .write_all(encoded.as_bytes())
        .and_then(|()| stdout.write_all(b"\n"))
        .and_then(|()| stdout.flush())
        .map_err(|e| CliError::output("stdout-write", format!("Failed to write stdout: {e}")))
}

fn dispatch() -> Result<(Option<Value>, i32), CliError> {
    let raw_args: Vec<String> = std::env::args().skip(1).collect();
    let command = parse_args(&raw_args)?;

    match command {
        Command::Help => {
            eprint!("{USAGE}");
            Ok((None, EXIT_OK))
        }
        Command::Version => {
            let engine = Engine::init().map_err(CliError::from)?;
            let value = json!({
                "abiVersion": engine.abi_version(),
                "sdkVersion": engine.sdk_version(),
                "backend": "native-c",
                "rasterBackend": "tiny-skia",
            });
            Ok((Some(value), EXIT_OK))
        }
        Command::Inspect(ref args) => {
            let engine = Engine::init().map_err(CliError::from)?;
            let (value, code) = inspect::run(&engine, args)?;
            Ok((Some(value), code))
        }
        Command::Extract(ref args) => {
            let engine = Engine::init().map_err(CliError::from)?;
            let (value, code) = extract::run(&engine, args)?;
            Ok((Some(value), code))
        }
        Command::Exec(ref args) => {
            let engine = Engine::init().map_err(CliError::from)?;
            let (value, code) = exec::run(&engine, args)?;
            Ok((Some(value), code))
        }
        Command::Convert(ref args) => {
            let engine = Engine::init().map_err(CliError::from)?;
            let (value, code) = convert::run(&engine, args)?;
            Ok((Some(value), code))
        }
        Command::Render(ref args) => {
            let engine = Engine::init().map_err(CliError::from)?;
            let (value, code) = render::run(&engine, args)?;
            Ok((Some(value), code))
        }
    }
}

fn main() -> ExitCode {
    match dispatch() {
        Ok((Some(value), code)) => {
            if let Err(err) = write_json_stdout(&value) {
                eprintln!("wasmoffice: {err}");
                return ExitCode::from(err.exit_code as u8);
            }
            ExitCode::from(code as u8)
        }
        Ok((None, code)) => ExitCode::from(code as u8),
        Err(err) => {
            eprintln!("wasmoffice: {err}");
            ExitCode::from(err.exit_code as u8)
        }
    }
}
