//! A `.zon` file that holds one list and grows by one item at a time.
//!
//! The file parses after each append, and an append costs the same however long
//! the file is. One process writes a file at a time.
//!
//! ```zig
//! // Keep a record of events. A later run adds to the same file.
//! var list: stdx.zon.ListFile = try .open(io, .cwd(), "events.zon");
//! defer list.close(io);
//! try list.append(io, .{ .id = 7, .what = "started" });
//! ```

const std = @import("std");
const Io = std.Io;

/// The type of this file: one open list.
const ListFile = @This();

/// The first bytes of each file of this type.
const header = ".{\n";
/// The last bytes of each file of this type.
const footer = "}\n";
/// The white space before each item.
const indent = "    ";

/// The errors of `open`.
///
/// ```zig
/// // Refuse a file that a person wrote in another layout.
/// try stdx.zon.writeBytes(io, .cwd(), "other.zon", ".{}");
/// const result = stdx.zon.ListFile.open(io, .cwd(), "other.zon");
/// try std.testing.expectError(error.NotAListFile, result);
/// ```
pub const OpenError = error{
    /// The file does not start and end as this type writes it.
    NotAListFile,
} || Io.File.OpenError || Io.File.LengthError ||
    Io.File.ReadPositionalError || Io.File.WritePositionalError;

/// The errors of `append` and `appendWith`: those of a seek and of a write.
///
/// ```zig
/// // A log must not stop the program. Count the item as lost.
/// var list: stdx.zon.ListFile = try .open(io, .cwd(), "lossy.zon");
/// defer list.close(io);
/// var lost: u32 = 0;
/// list.append(io, 1) catch |err| {
///     const cause: stdx.zon.ListFile.AppendError = err;
///     std.log.warn("lost an item: {t}", .{cause});
///     lost += 1;
/// };
/// ```
pub const AppendError = Io.File.Writer.SeekError || Io.Writer.Error;

/// The open file. It has an exclusive lock.
file: Io.File,
/// The position in the file, in bytes, where the next item starts.
end: u64,

/// Opens a list file, and makes it if there is none.
///
/// ```zig
/// // The first run makes the file. Each later run adds to it.
/// var list: stdx.zon.ListFile = try .open(io, .cwd(), "runs.zon");
/// defer list.close(io);
/// ```
///
/// Returns the open list. The caller calls `close` on it. The call blocks while
/// another `ListFile` holds the lock, also one in this process. Thus a second
/// `open` of one file on one thread never returns.
///
/// Errors:
/// - `error.NotAListFile`: the file has another layout. The function does not
///   change it.
/// - The other errors of `OpenError`.
pub fn open(
    /// Opens and reads the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file. Its directory must exist.
    path: []const u8,
) OpenError!ListFile {
    const file = try dir.createFile(io, path, .{
        .read = true,
        .truncate = false,
        .lock = .exclusive,
    });
    errdefer file.close(io);

    return .{ .file = file, .end = try findEnd(io, file) };
}

/// Returns the position of the next item. It writes an empty list to an empty
/// file. It checks only the first and last bytes, so its cost does not grow.
fn findEnd(
    /// Reads and writes the file.
    io: Io,
    /// The open file.
    file: Io.File,
) !u64 {
    const length = try file.length(io);
    if (length == 0) {
        try file.writePositionalAll(io, header ++ footer, 0);

        return header.len;
    }
    if (length < header.len + footer.len) return error.NotAListFile;

    var head: [header.len]u8 = undefined;
    var tail: [footer.len]u8 = undefined;
    _ = try file.readPositionalAll(io, &head, 0);
    _ = try file.readPositionalAll(io, &tail, length - tail.len);
    if (!std.mem.eql(u8, &head, header)) return error.NotAListFile;
    if (!std.mem.eql(u8, &tail, footer)) return error.NotAListFile;

    return length - footer.len;
}

/// Closes the file and releases its lock.
///
/// ```zig
/// var list: stdx.zon.ListFile = try .open(io, .cwd(), "close.zon");
/// // Close it, so that another process can write.
/// defer list.close(io);
/// ```
pub fn close(
    /// The list. Do not use it after this call.
    list: *ListFile,
    /// Closes the file.
    io: Io,
) void {
    list.file.close(io);
}

/// Adds a value to the list, on a line of its own. It does not allocate.
///
/// ```zig
/// // Record one request. The file parses after each call.
/// var list: stdx.zon.ListFile = try .open(io, .cwd(), "requests.zon");
/// defer list.close(io);
/// try list.append(io, .{ .path = "/health", .status = 200 });
/// ```
///
/// The call returns after the bytes are with the system. It does not wait for
/// the disk.
///
/// Errors: those of `AppendError`. The file can then be unparseable.
pub fn append(
    /// The open list.
    list: *ListFile,
    /// Writes the file.
    io: Io,
    /// The item. Its type must be one that `std.zon.stringify` accepts.
    value: anytype,
) AppendError!void {
    const Value = @TypeOf(value);
    const Item = struct {
        /// Writes the item on one line.
        fn write(
            /// The value to add.
            item: Value,
            /// Writes to the file.
            out: *Io.Writer,
        ) Io.Writer.Error!void {
            try std.zon.stringify.serialize(item, .{ .whitespace = false }, out);
        }
    };

    try list.appendWith(io, value, Item.write);
}

/// Adds an item that `writeItem` writes piece by piece. Use it for an item that
/// you do not want to build in memory first.
///
/// ```zig
/// // Write the numbers 1 to 3 as one item, without a list in memory.
/// const Item = struct {
///     fn write(last: u32, out: *std.Io.Writer) std.Io.Writer.Error!void {
///         try out.writeAll(".{");
///         for (1..last + 1) |number| try out.print(" {d},", .{number});
///         try out.writeAll(" }");
///     }
/// };
/// var list: stdx.zon.ListFile = try .open(io, .cwd(), "streamed.zon");
/// defer list.close(io);
/// try list.appendWith(io, @as(u32, 3), Item.write);
/// ```
///
/// Errors: those of `AppendError`. The file can then be unparseable.
pub fn appendWith(
    /// The open list.
    list: *ListFile,
    /// Writes the file.
    io: Io,
    /// A value that goes to `writeItem`.
    context: anytype,
    /// Writes the item. It must write one ZON value. Nothing checks this.
    comptime writeItem: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// Receives the ZON value.
        *Io.Writer,
    ) Io.Writer.Error!void,
) AppendError!void {
    var buffer: [256]u8 = undefined;
    var file_writer = list.file.writer(io, &buffer);
    try file_writer.seekTo(list.end);
    const out = &file_writer.interface;

    try out.writeAll(indent);
    try writeItem(context, out);
    try out.writeAll(",\n");
    const end = file_writer.logicalPos();

    // Over the old closing brace, so that the file parses after each item.
    try out.writeAll(footer);
    try out.flush();
    list.end = end;
}
