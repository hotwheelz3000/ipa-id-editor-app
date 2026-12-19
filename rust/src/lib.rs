//! App logic written in Rust and called from Swift (iOS) and Kotlin (Android).
//!
//! Mark a function with `#[uniffi::export]` and it shows up in the app:
//! - Swift:  `import AppCore` then `coreVersion()`
//! - Kotlin: `import com.hotwheelz3000.core.coreVersion` then `coreVersion()`
//!
//! Supported types include numbers, bool, String, Vec, Option, HashMap,
//! records (`#[derive(uniffi::Record)]`), enums (`#[derive(uniffi::Enum)]`)
//! and errors (`#[derive(uniffi::Error)]`, returned as `Result`).

uniffi::setup_scaffolding!();

/// Version of this Rust core. Logged at app launch to prove the bridge works.
#[uniffi::export]
pub fn core_version() -> String {
    format!("app_core {}", env!("CARGO_PKG_VERSION"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_names_the_crate() {
        assert!(core_version().starts_with("app_core "));
    }
}
