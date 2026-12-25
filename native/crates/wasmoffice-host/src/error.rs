//! Structured host errors and cooperative cancellation tokens.

use std::fmt;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use wasmoffice_sys::wasmoffice_status_t;

/// High-level error classification for host and CLI reporting.
#[derive(Copy, Clone, Debug, Eq, PartialEq, Hash, Serialize, Deserialize)]
pub enum ErrorKind {
    InvalidArg,
    InvalidUtf8,
    Input,
    Protection,
    Budget,
    Output,
    Cancelled,
    Closed,
    NotFound,
    Internal,
}

impl ErrorKind {
    /// Stable lowercase identifier for diagnostics and structured logs.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::InvalidArg => "invalid-arg",
            Self::InvalidUtf8 => "invalid-utf8",
            Self::Input => "input",
            Self::Protection => "protection",
            Self::Budget => "budget",
            Self::Output => "output",
            Self::Cancelled => "cancelled",
            Self::Closed => "closed",
            Self::NotFound => "not-found",
            Self::Internal => "internal",
        }
    }
}

/// Structured error returned by `wasmoffice-host` operations.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct HostError {
    pub kind: ErrorKind,
    pub code: String,
    pub message: String,
    pub part: String,
    pub offset: i64,
}

impl HostError {
    pub fn new(
        kind: ErrorKind,
        code: impl Into<String>,
        message: impl Into<String>,
        part: impl Into<String>,
        offset: i64,
    ) -> Self {
        Self {
            kind,
            code: code.into(),
            message: message.into(),
            part: part.into(),
            offset,
        }
    }

    pub fn invalid_arg(message: impl Into<String>) -> Self {
        Self::new(ErrorKind::InvalidArg, "invalid-arg", message, "", -1)
    }

    pub fn invalid_utf8(message: impl Into<String>) -> Self {
        Self::new(ErrorKind::InvalidUtf8, "invalid-utf8", message, "", -1)
    }

    pub fn input(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Input, code, message, "", -1)
    }

    pub fn protection(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Protection, code, message, "", -1)
    }

    pub fn budget(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Budget, code, message, "", -1)
    }

    pub fn output(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Output, code, message, "", -1)
    }

    pub fn cancelled(message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Cancelled, "cancelled", message, "", -1)
    }

    pub fn closed(message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Closed, "closed-session", message, "", -1)
    }

    pub fn not_found(message: impl Into<String>) -> Self {
        Self::new(ErrorKind::NotFound, "not-found", message, "", -1)
    }

    pub fn internal(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self::new(ErrorKind::Internal, code, message, "", -1)
    }

    /// Map a raw C ABI status code into a `HostError`.
    pub fn from_status(status: wasmoffice_status_t, fallback: impl Into<String>) -> Self {
        let msg = fallback.into();
        match status {
            wasmoffice_status_t::WASMOFFICE_OK => {
                Self::internal("unexpected-ok", "Expected error status")
            }
            wasmoffice_status_t::WASMOFFICE_ERR_INVALID_ARG => Self::invalid_arg(msg),
            wasmoffice_status_t::WASMOFFICE_ERR_INVALID_UTF8 => Self::invalid_utf8(msg),
            wasmoffice_status_t::WASMOFFICE_ERR_BUDGET_EXCEEDED => {
                Self::budget("limit-exceeded", msg)
            }
            wasmoffice_status_t::WASMOFFICE_ERR_CLOSED_CONTEXT => Self::closed(msg),
            wasmoffice_status_t::WASMOFFICE_ERR_NOT_FOUND => Self::not_found(msg),
            wasmoffice_status_t::WASMOFFICE_ERR_NOT_INITIALIZED => {
                Self::internal("not-initialized", msg)
            }
            wasmoffice_status_t::WASMOFFICE_ERR_INTERNAL => Self::internal("internal", msg),
        }
    }

    /// Map a JSON error object returned inside a bridge `{"ok":false,"error":...}` envelope.
    pub fn from_bridge_error(err: &Value) -> Self {
        let code = err
            .get("code")
            .and_then(Value::as_str)
            .unwrap_or("internal")
            .to_string();
        let message = err
            .get("message")
            .and_then(Value::as_str)
            .unwrap_or("Bridge operation failed")
            .to_string();
        let part = err
            .get("part")
            .and_then(Value::as_str)
            .unwrap_or("")
            .to_string();
        let offset = err.get("offset").and_then(Value::as_i64).unwrap_or(-1);
        let kind = classify_bridge_code(&code);
        Self {
            kind,
            code,
            message,
            part,
            offset,
        }
    }
}

fn classify_bridge_code(code: &str) -> ErrorKind {
    if code == "encrypted"
        || code == "password-required"
        || code == "wrong-password"
        || code.ends_with("-password-required")
        || code.ends_with("-wrong-password")
        || code.ends_with("-encrypted")
        || code.starts_with("protected")
    {
        return ErrorKind::Protection;
    }
    if matches!(code, "limit-exceeded" | "invalid-budget")
        || code.starts_with("source-range-budget")
    {
        return ErrorKind::Budget;
    }
    if code == "closed-session" {
        return ErrorKind::Closed;
    }
    if matches!(code, "aborted" | "cancelled") {
        return ErrorKind::Cancelled;
    }
    if matches!(code, "invalid-operation" | "forbidden-operation") {
        return ErrorKind::InvalidArg;
    }
    if matches!(
        code,
        "invalid-zip"
            | "invalid-xml"
            | "invalid-pdf"
            | "invalid-source"
            | "invalid-image"
            | "invalid-scene"
            | "empty-target"
            | "no-visible-target"
            | "strict-font-missing"
            | "conversion-failed"
    ) || code.starts_with("corrupt")
        || code.starts_with("malformed")
        || code.starts_with("truncated")
        || code.starts_with("unsupported")
    {
        return ErrorKind::Input;
    }
    if code == "not-found" {
        return ErrorKind::NotFound;
    }
    ErrorKind::Internal
}

impl fmt::Display for HostError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "[{}:{}] {}", self.kind.as_str(), self.code, self.message)?;
        if !self.part.is_empty() {
            write!(f, " (part={})", self.part)?;
        }
        if self.offset >= 0 {
            write!(f, " (offset={})", self.offset)?;
        }
        Ok(())
    }
}

impl std::error::Error for HostError {}

/// Cloneable cooperative cancellation flag shared across host and raster calls.
#[derive(Clone, Debug, Default)]
pub struct CancelToken(Arc<AtomicBool>);

impl CancelToken {
    pub fn new() -> Self {
        Self(Arc::new(AtomicBool::new(false)))
    }

    pub fn cancel(&self) {
        self.0.store(true, Ordering::Release);
    }

    pub fn is_cancelled(&self) -> bool {
        self.0.load(Ordering::Acquire)
    }

    pub fn atomic_flag(&self) -> &AtomicBool {
        &self.0
    }

    pub(crate) fn check(&self) -> Result<(), HostError> {
        if self.is_cancelled() {
            Err(HostError::cancelled("Operation was cancelled"))
        } else {
            Ok(())
        }
    }
}
