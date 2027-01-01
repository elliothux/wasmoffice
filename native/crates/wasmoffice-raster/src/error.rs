//! Error types for WOSC decoding, asset parsing, and atomic rendering.

use std::fmt;

use crate::wosc::ResourceRef;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RasterError {
    InvalidHeader(String),
    InvalidCrc { expected: u32, actual: u32 },
    InvalidOpcode(u8),
    InvalidDeltaOp(u8),
    InvalidEnum { field: &'static str, value: u8 },
    InvalidFloat(&'static str),
    InvalidLength(String),
    Truncated { need: usize, remaining: usize },
    TrailingBytes(usize),
    LimitExceeded(String),
    BudgetExceeded(String),
    ResourceConflict(String),
    MissingResource(Vec<ResourceRef>),
    DanglingRef(String),
    DuplicateNode(u64),
    MissingNode(u64),
    MissingEntry { kind: &'static str, id: u32 },
    NeedResync { expected_base: u64, got_base: u64 },
    StaleGeneration { current: u64, got: u64 },
    FontParse(String),
    InvalidImage(String),
    StateError(String),
    InjectedFault(String),
    Io(String),
}

impl fmt::Display for RasterError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidHeader(msg) => write!(f, "invalid WOSC header: {msg}"),
            Self::InvalidCrc { expected, actual } => {
                write!(f, "CRC32 mismatch: expected 0x{expected:08x}, got 0x{actual:08x}")
            }
            Self::InvalidOpcode(op) => write!(f, "illegal WOSC draw opcode: {op}"),
            Self::InvalidDeltaOp(op) => write!(f, "illegal WOSC delta op tag: {op}"),
            Self::InvalidEnum { field, value } => write!(f, "invalid {field} tag: {value}"),
            Self::InvalidFloat(field) => write!(f, "non-finite float in {field}"),
            Self::InvalidLength(msg) => write!(f, "invalid length: {msg}"),
            Self::Truncated { need, remaining } => {
                write!(f, "truncated input: need {need} bytes, have {remaining}")
            }
            Self::TrailingBytes(n) => write!(f, "unexpected {n} trailing payload bytes"),
            Self::LimitExceeded(msg) => write!(f, "resource limit exceeded: {msg}"),
            Self::BudgetExceeded(msg) => write!(f, "resource budget exceeded: {msg}"),
            Self::ResourceConflict(msg) => write!(f, "resource conflict: {msg}"),
            Self::MissingResource(refs) => {
                write!(f, "waiting for {} missing resource(s)", refs.len())
            }
            Self::DanglingRef(msg) => write!(f, "dangling scene reference: {msg}"),
            Self::DuplicateNode(id) => write!(f, "duplicate InsertNode id={id}"),
            Self::MissingNode(id) => write!(f, "missing node id={id}"),
            Self::MissingEntry { kind, id } => write!(f, "missing {kind} id={id}"),
            Self::NeedResync {
                expected_base,
                got_base,
            } => write!(
                f,
                "need resync: expected base_generation={expected_base}, got {got_base}"
            ),
            Self::StaleGeneration { current, got } => {
                write!(f, "stale generation: current={current}, got={got}")
            }
            Self::FontParse(msg) => write!(f, "font parse error: {msg}"),
            Self::InvalidImage(msg) => write!(f, "invalid image: {msg}"),
            Self::StateError(msg) => write!(f, "render state error: {msg}"),
            Self::InjectedFault(msg) => write!(f, "injected fault: {msg}"),
            Self::Io(msg) => write!(f, "io error: {msg}"),
        }
    }
}

impl std::error::Error for RasterError {}
