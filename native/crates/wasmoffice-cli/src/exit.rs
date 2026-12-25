//! Unified CLI exit codes and structured error mapping.

use std::fmt;

use serde_json::{json, Value};
use wasmoffice_host::{ErrorKind, HostError};
use wasmoffice_raster::RasterError;

/// Successful completion.
pub const EXIT_OK: i32 = 0;
/// Invalid arguments, unsupported conversion pair, overwrite blocked, same-path alias, or disallowed batch op.
pub const EXIT_USAGE: i32 = 2;
/// Missing, unreadable, corrupt, or unsupported input file.
pub const EXIT_INPUT: i32 = 3;
/// Encrypted, password-required, wrong-password, or protected input.
pub const EXIT_PROTECTION: i32 = 4;
/// Resource, memory, pixel, output, or range budget exceeded.
pub const EXIT_BUDGET: i32 = 5;
/// Output write, format verification, or transaction journal failure.
pub const EXIT_OUTPUT: i32 = 6;
/// Internal host, ABI, or unexpected runtime error.
pub const EXIT_INTERNAL: i32 = 7;

/// Map a `HostError` to the contracted CLI exit code.
pub fn exit_code_for_error(err: &HostError) -> i32 {
    match err.kind {
        ErrorKind::InvalidArg => EXIT_USAGE,
        ErrorKind::InvalidUtf8 | ErrorKind::Input | ErrorKind::NotFound => EXIT_INPUT,
        ErrorKind::Protection => EXIT_PROTECTION,
        ErrorKind::Budget => EXIT_BUDGET,
        ErrorKind::Output => {
            if matches!(
                err.code.as_str(),
                "output-exists" | "output-same-path" | "output-alias"
            ) {
                EXIT_USAGE
            } else {
                EXIT_OUTPUT
            }
        }
        ErrorKind::Cancelled | ErrorKind::Closed | ErrorKind::Internal => EXIT_INTERNAL,
    }
}

/// Map a `RasterError` to the contracted CLI exit code.
pub fn exit_code_for_raster(err: &RasterError) -> i32 {
    match err {
        RasterError::LimitExceeded(_) => EXIT_BUDGET,
        RasterError::InvalidBudget(_) | RasterError::InvalidOperation(_) => EXIT_USAGE,
        RasterError::InvalidScene { .. }
        | RasterError::UnsupportedOpcode { .. }
        | RasterError::MissingResource(_) => EXIT_INPUT,
        RasterError::EncodingError(_) => EXIT_OUTPUT,
        RasterError::Aborted => EXIT_INTERNAL,
    }
}

/// Structured CLI error carrying an exact exit code and machine-readable code.
#[derive(Clone, Debug)]
pub struct CliError {
    pub exit_code: i32,
    pub code: String,
    pub message: String,
    pub part: String,
    pub offset: i64,
}

impl CliError {
    pub fn usage(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            exit_code: EXIT_USAGE,
            code: code.into(),
            message: message.into(),
            part: String::new(),
            offset: -1,
        }
    }

    pub fn input(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            exit_code: EXIT_INPUT,
            code: code.into(),
            message: message.into(),
            part: String::new(),
            offset: -1,
        }
    }

    pub fn output(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            exit_code: EXIT_OUTPUT,
            code: code.into(),
            message: message.into(),
            part: String::new(),
            offset: -1,
        }
    }

    pub fn internal(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            exit_code: EXIT_INTERNAL,
            code: code.into(),
            message: message.into(),
            part: String::new(),
            offset: -1,
        }
    }

    pub fn to_json(&self) -> Value {
        let mut obj = json!({
            "code": self.code,
            "message": self.message,
        });
        if !self.part.is_empty() {
            obj["part"] = Value::String(self.part.clone());
        }
        if self.offset >= 0 {
            obj["offset"] = Value::from(self.offset);
        }
        obj
    }
}

impl fmt::Display for CliError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "[{}] {}", self.code, self.message)?;
        if !self.part.is_empty() {
            write!(f, " (part={})", self.part)?;
        }
        if self.offset >= 0 {
            write!(f, " (offset={})", self.offset)?;
        }
        Ok(())
    }
}

impl From<HostError> for CliError {
    fn from(err: HostError) -> Self {
        let exit_code = exit_code_for_error(&err);
        Self {
            exit_code,
            code: err.code,
            message: err.message,
            part: err.part,
            offset: err.offset,
        }
    }
}

impl From<RasterError> for CliError {
    fn from(err: RasterError) -> Self {
        let exit_code = exit_code_for_raster(&err);
        let code = match &err {
            RasterError::InvalidScene { .. } => "invalid-scene",
            RasterError::UnsupportedOpcode { .. } => "unsupported-opcode",
            RasterError::LimitExceeded(_) => "limit-exceeded",
            RasterError::InvalidBudget(_) => "invalid-budget",
            RasterError::InvalidOperation(_) => "invalid-operation",
            RasterError::MissingResource(_) => "missing-resource",
            RasterError::Aborted => "aborted",
            RasterError::EncodingError(_) => "encoding-error",
        };
        Self {
            exit_code,
            code: code.to_string(),
            message: err.to_string(),
            part: String::new(),
            offset: -1,
        }
    }
}
