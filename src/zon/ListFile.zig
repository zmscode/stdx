//! A .zon file that holds one list and grows by items. It parses after each
//! append, and an append costs the same however long the file is.
//!
//! One process writes a file at a time: `open` waits for an exclusive lock.

const std = @import("std");
const Io = std.Io;

const ListFile = @This();

const header = ".{\n";
const footer = "}\n";
const indent = "    ";

pub const OpenError = error{NotAListFile} || Io.File.OpenError || Io.File.LengthError ||
    Io.File.ReadPositionalError || Io.File.WritePositionalError;

pub const AppendError = Io.File.Writer.SeekError || Io.Writer.Error;

file: Io.File,
/// Where the next item starts.
end: u64,

/// Makes the file if there is none. A file that does not start and end as this
/// type writes it is `error.NotAListFile`.
pub fn open(io: Io, dir: Io.Dir, path: []const u8) OpenError!ListFile {
    const file = try dir.createFile(io, path, .{
        .read = true,
        .truncate = false,
        .lock = .exclusive,
    });
    errdefer file.close(io);

    return .{ .file = file, .end = try findEnd(io, file) };
}

fn findEnd(io: Io, file: Io.File) !u64 {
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

pub fn close(list: *ListFile, io: Io) void {
    list.file.close(io);
}

/// Adds a value on a line of its own. It does not allocate.
pub fn append(list: *ListFile, io: Io, value: anytype) AppendError!void {
    const Value = @TypeOf(value);
    const Item = struct {
        fn write(item: Value, out: *Io.Writer) Io.Writer.Error!void {
            try std.zon.stringify.serialize(item, .{ .whitespace = false }, out);
        }
    };

    try list.appendWith(io, value, Item.write);
}

/// As `append`, for an item that `writeItem` streams. It must write one ZON value.
pub fn appendWith(
    list: *ListFile,
    io: Io,
    context: anytype,
    comptime writeItem: fn (@TypeOf(context), *Io.Writer) Io.Writer.Error!void,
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
