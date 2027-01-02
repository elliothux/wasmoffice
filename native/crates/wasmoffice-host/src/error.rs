use std::fmt;
use wasmoffice_sys::wo_status_t;

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct NativeError {
    pub code: String,
    pub message: String,
}

impl NativeError {
    pub fn new(code: impl Into<String>, message: impl Into<String>) -> Self {
        Self {
            code: code.into(),
            message: message.into(),
        }
    }

    pub fn from_status(status: wo_status_t) -> Self {
        let (code, msg) = match status {
            wo_status_t::WO_OK => ("Ok", "unexpected OK status"),
            wo_status_t::WO_ERR_INVALID_ARG => ("InvalidTarget", "invalid native FFI argument"),
            wo_status_t::WO_ERR_INVALID_UTF8 => ("InvalidTarget", "request JSON is not valid UTF-8"),
            wo_status_t::WO_ERR_BUDGET_EXCEEDED => ("ResourceLimit", "input byte budget exceeded"),
            wo_status_t::WO_ERR_CLOSED_CONTEXT => ("ClosedSession", "native context is closed"),
            wo_status_t::WO_ERR_NOT_FOUND => ("ClosedSession", "native context handle not found"),
            wo_status_t::WO_ERR_INTERNAL => ("IoError", "internal native runtime error"),
            wo_status_t::WO_ERR_NOT_INITIALIZED => {
                ("IoError", "native runtime failed to initialize")
            }
        };
        Self::new(code, msg)
    }

    pub fn from_wire(err: &serde_json::Value) -> Self {
        let code = err
            .get("code")
            .and_then(|v| v.as_str())
            .unwrap_or("IoError");
        let message = err
            .get("message")
            .and_then(|v| v.as_str())
            .unwrap_or("unknown native engine error");
        Self::new(code, message)
    }
}

impl fmt::Display for NativeError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(f, "{}: {}", self.code, self.message)
    }
}

impl std::error::Error for NativeError {}
