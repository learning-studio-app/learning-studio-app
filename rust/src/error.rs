//! Constructors for the errors the shell sees.

use crate::api::types::{ErrorKind, StudioError};

pub type Result<T> = std::result::Result<T, StudioError>;

pub fn err(kind: ErrorKind, message: impl Into<String>) -> StudioError {
    StudioError {
        kind,
        message: message.into(),
    }
}

pub fn invalid(message: impl Into<String>) -> StudioError {
    err(ErrorKind::Invalid, message)
}

pub fn corrupt(message: impl Into<String>) -> StudioError {
    err(ErrorKind::CorruptState, message)
}

pub fn io(e: std::io::Error) -> StudioError {
    err(ErrorKind::Io, e.to_string())
}
