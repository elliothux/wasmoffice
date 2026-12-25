//! Structured error types for scene decoding, budgeting, execution, and encoding.

use std::fmt;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RasterError {
    InvalidScene {
        message: String,
        target: String,
        offset: isize,
    },
    UnsupportedOpcode {
        target: String,
        opcode: i32,
        offset: isize,
    },
    LimitExceeded(String),
    InvalidBudget(String),
    InvalidOperation(String),
    MissingResource(String),
    Aborted,
    EncodingError(String),
}

impl RasterError {
    pub fn invalid_scene(
        message: impl Into<String>,
        target: impl Into<String>,
        offset: isize,
    ) -> Self {
        Self::InvalidScene {
            message: message.into(),
            target: target.into(),
            offset,
        }
    }

    pub fn unsupported_opcode(target: impl Into<String>, opcode: i32, offset: isize) -> Self {
        Self::UnsupportedOpcode {
            target: target.into(),
            opcode,
            offset,
        }
    }
}

impl fmt::Display for RasterError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidScene {
                message,
                target,
                offset,
            } => {
                if target.is_empty() {
                    write!(f, "invalid scene at offset {offset}: {message}")
                } else {
                    write!(
                        f,
                        "invalid scene for target \"{target}\" at offset {offset}: {message}"
                    )
                }
            }
            Self::UnsupportedOpcode {
                target,
                opcode,
                offset,
            } => write!(
                f,
                "unsupported draw opcode {opcode} for target \"{target}\" at offset {offset}"
            ),
            Self::LimitExceeded(msg) => write!(f, "limit exceeded: {msg}"),
            Self::InvalidBudget(msg) => write!(f, "invalid budget: {msg}"),
            Self::InvalidOperation(msg) => write!(f, "invalid operation: {msg}"),
            Self::MissingResource(msg) => write!(f, "missing resource: {msg}"),
            Self::Aborted => write!(f, "operation was aborted"),
            Self::EncodingError(msg) => write!(f, "encoding error: {msg}"),
        }
    }
}

impl std::error::Error for RasterError {}
