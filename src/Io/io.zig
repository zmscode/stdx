//! Writers, paths, file watching, prompts, file types and terminals that
//! `std.Io` does not have. See docs/io.md.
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
const prompt = @import("prompt.zig");
const select_module = @import("select.zig");
const files = @import("files.zig");
const Io = std.Io;

pub const Watcher = @import("Watcher.zig");

// docs:context var name: []const u8 = undefined;
// docs:context var count: usize = undefined;
// docs:context var message: []const u8 = undefined;

/// A file or a folder that `Path.list` found.
pub const Entry = files.Entry;
/// The result of `Path.list`.
pub const Listing = files.Listing;
/// The options of `Path.list`.
pub const ListOptions = files.ListOptions;

pub const PromptError = prompt.PromptError;
pub const PasswordError = prompt.PasswordError;
/// Asks for one line of text.
pub const ask = prompt.ask;
/// Asks for yes or no.
pub const confirm = prompt.confirm;
/// Asks for one item of a list.
pub const choose = prompt.choose;
/// Asks for a secret, and does not show it.
pub const password = prompt.password;
pub const Picker = select_module.Picker;
pub const SelectError = select_module.SelectError;
pub const SelectOptions = select_module.SelectOptions;
pub const select = select_module.select;
pub const selectMany = select_module.selectMany;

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
/// Returns the text. The caller frees it with `gpa`. It allocates no more than
/// `size_max` bytes at one time for the text.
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

/// Prints a line or more to stdout, and sends it at once. One call is enough: it
/// needs no buffer, writer or flush of yours.
///
/// ```zig
/// try stdx.Io.print(io, "found {d} files\n", .{count});
/// ```
///
/// Each call is one or more writes to the system. For many lines in a loop, make
/// one writer and flush it at the end. Calls from two tasks at the same time can
/// mix their text.
///
/// It blocks until the system takes the text.
///
/// Errors:
/// - `error.WriteFailed`: stdout cannot take the text, such as a closed pipe.
pub fn print(
    /// Does the write.
    io: Io,
    /// As for `std.Io.Writer.print`. It adds no line end.
    comptime format: []const u8,
    /// The values that `format` names.
    args: anytype,
) Io.Writer.Error!void {
    return printFile(io, .stdout(), format, args);
}

/// As `print`, to a file that you give, such as `.stderr()`.
///
/// ```zig
/// try stdx.Io.printFile(io, .stderr(), "warning: {s}\n", .{message});
/// ```
///
/// It writes at the position of the file, as a stream does.
///
/// Errors:
/// - `error.WriteFailed`: the file cannot take the text.
pub fn printFile(
    /// Does the write.
    io: Io,
    /// Gets the text.
    file: Io.File,
    /// As for `std.Io.Writer.print`.
    comptime format: []const u8,
    /// The values that `format` names.
    args: anytype,
) Io.Writer.Error!void {
    var buffer: [1024]u8 = undefined;
    var out = file.writerStreaming(io, &buffer);
    try out.interface.print(format, args);
    try out.interface.flush();
}
