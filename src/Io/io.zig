//! Writers, paths, file types and terminals that `std.Io` does not have. See io.md.
//!
//! ```zig
//! // Keep at most 4 KiB of a message in memory.
//! var out: stdx.Io.BoundedWriter = .init(gpa, .kib(4));
//! defer out.deinit();
//! try out.writeAll("ready");
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const ByteSize = @import("../mem/mem.zig").ByteSize;

pub const Path = @import("Path.zig");
pub const FileType = @import("FileType.zig").FileType;
pub const BoundedWriter = @import("BoundedWriter.zig");
pub const Terminal = @import("Terminal/terminal.zig");

/// Formats text into new memory, as `std.fmt.allocPrint` does, with a limit.
///
/// ```zig
/// const line = try stdx.Io.allocPrint(gpa, .kib(4), "{s}: {d}", .{ name, count });
/// defer gpa.free(line);
/// ```
///
/// Returns the text. The caller frees it with `gpa`.
///
/// Errors:
/// - `error.LimitExceeded`: the text is longer than `size_max`.
/// - `error.OutOfMemory`: the allocator had no memory.
/// - `error.WriteFailed`: a `format` method of an argument failed.
pub fn allocPrint(
    /// Owns the memory of the result.
    gpa: Allocator,
    /// The most bytes of the text.
    size_max: ByteSize,
    /// As for `std.Io.Writer.print`.
    comptime format: []const u8,
    /// The values that `format` names.
    args: anytype,
) BoundedWriter.PrintError![]u8 {
    var out: BoundedWriter = .init(gpa, size_max);
    defer out.deinit();
    try out.print(format, args);

    return out.toOwnedSlice();
}
