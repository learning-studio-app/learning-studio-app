//! The vendored core's rule vectors and edge cases, run as part of the app's
//! tests so the app's build is held to them too.

// The core formats itself, with its own edition.
#[rustfmt::skip]
#[path = "../core/crates/core/tests/rules.rs"]
mod rules;
