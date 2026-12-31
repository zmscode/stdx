//! Civil dates and times, and their text. See time.md.
//!
//! `std.Io` reads the clocks. This module does not.

const rfc3339 = @import("rfc3339.zig");

pub const Date = @import("Date.zig");
pub const Time = @import("Time.zig");

pub const Precision = rfc3339.Precision;
pub const WriteError = rfc3339.WriteError;
pub const timestamp_min = rfc3339.timestamp_min;
pub const timestamp_max = rfc3339.timestamp_max;
pub const writeRfc3339 = rfc3339.writeRfc3339;
