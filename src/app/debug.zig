//! Switches for watching the runtime work, off by default.
//!
//! ```zig
//! zer0.debug.rebuilds = true; // print which scope rebuilt and why
//! ```

/// Print a line for every rebuild: the root or which scope, and the read
/// that changed or the request that caused it.
pub var rebuilds: bool = false;
