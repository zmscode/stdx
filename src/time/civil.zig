//! Civil dates and times, and their text.
//!
//! The overview of the module is in `docs/time.md`, beside this file.
//!
//! ```zig
//! // Put the time of an event in a log line, as other tools expect it.
//! var buffer: [64]u8 = undefined;
//! var out: std.Io.Writer = .fixed(&buffer);
//! try stdx.time.writeRfc3339(&out, .zero, .seconds);
//! std.debug.assert(std.mem.eql(u8, out.buffered(), "1970-01-01T00:00:00Z"));
//! ```

const rfc3339 = @import("rfc3339.zig");

pub const Date = @import("Date.zig");
pub const Time = @import("Time.zig");
pub const Weekday = Date.Weekday;

pub const Precision = rfc3339.Precision;
pub const WriteError = rfc3339.WriteError;
pub const timestamp_min = rfc3339.timestamp_min;
pub const timestamp_max = rfc3339.timestamp_max;
pub const writeRfc3339 = rfc3339.writeRfc3339;
