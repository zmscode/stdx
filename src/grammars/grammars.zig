//! Readers and writers of text formats, each one in its own namespace.
//!
//! The overview of the module is in `docs/grammars.md`.
//!
//! ```zig
//! // Read the rows of a CSV file.
//! var record: [4096]u8 = undefined;
//! var fields: [16][]const u8 = undefined;
//! var reader: stdx.grammars.csv.Reader = .init(input, .{ .record = &record, .fields = &fields }, .{});
//! while (try reader.next()) |row| try out.print("{s}\n", .{row[0]});
//! ```

// docs:context var input: *std.Io.Reader = undefined;
// docs:context var out: *std.Io.Writer = undefined;

/// CSV and other delimited text.
pub const csv = @import("csv/csv.zig");
/// Settings from environment variables and `.env` files.
pub const env = @import("env/env.zig");
/// INI files.
pub const ini = @import("ini/ini.zig");
/// SVG drawings.
pub const svg = @import("svg/svg.zig");
/// XML documents.
pub const xml = @import("xml/xml.zig");
