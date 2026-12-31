//! Writers and terminals that `std.Io` does not have. See io.md.
//!
//! ```zig
//! // Keep at most 4 KiB of a message in memory.
//! var out: stdx.Io.BoundedWriter = .init(gpa, 4096);
//! defer out.deinit();
//! try out.writer.writeAll("ready");
//! ```

pub const BoundedWriter = @import("BoundedWriter.zig");
pub const Terminal = @import("Terminal/terminal.zig");
