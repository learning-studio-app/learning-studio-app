//! Learning Studio core: course loading, gap engine, review scheduling, storage and downloads.
//!
//! `api` is the only module Flutter sees. Everything else is plain Rust and is tested with
//! `cargo test`, without Flutter.

pub mod api;
mod frb_generated;
