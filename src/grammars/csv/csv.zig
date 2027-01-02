//! CSV and other delimited text: read and write rows, or a struct for each row.
//!
//! The overview of the module is in `docs/csv.md`, beside this file.
//!
//! ```zig
//! const User = struct { name: []const u8, age: u8 = 0 };
//!
//! var record: [4096]u8 = undefined;
//! var fields: [16][]const u8 = undefined;
//! var reader: stdx.grammars.csv.Reader = .init(input, .{ .record = &record, .fields = &fields }, .{});
//!
//! // The first row holds the names of the columns.
//! var users = try reader.records(User);
//! while (try users.next()) |user| try out.print("{s} is {d}\n", .{ user.name, user.age });
//! ```

// docs:context var input: *std.Io.Reader = undefined;
// docs:context var out: *std.Io.Writer = undefined;

/// Reads rows from a `std.Io.Reader`.
pub const Reader = @import("Reader.zig");
/// Writes rows to a `std.Io.Writer`.
pub const Writer = @import("Writer.zig");
/// The errors of `Reader.columns`.
pub const ColumnsError = @import("records.zig").ColumnsError;
/// The options of `Reader.columns`.
pub const ColumnsOptions = @import("records.zig").ColumnsOptions;
/// The errors of `Reader.records` and of `next` of its result.
pub const RecordError = @import("records.zig").RecordError;
/// The rows of a file, each as a `T`.
pub const Records = @import("records.zig").Records;
