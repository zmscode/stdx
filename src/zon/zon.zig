//! Reading, writing and editing .zon files. `std.zon` does the parsing and the
//! printing; this adds files, ownership, messages and edits that keep comments.
//! See zon.md.
//!
//! ```
//! var config = try stdx.zon.read(Config, gpa, io, .cwd(), "app.zon", .{});
//! defer config.deinit();
//!
//! try stdx.zon.write(gpa, io, .cwd(), "app.zon", config.value);
//!
//! var document: stdx.zon.Document = try .open(gpa, io, .cwd(), "app.zon");
//! defer document.deinit();
//! try document.set("server.port", 8080);
//! try document.save(io, .cwd(), "app.zon");
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Document = @import("Document.zig");
pub const ListFile = @import("ListFile.zig");

pub const ReadOptions = struct {
    ignore_unknown_fields: bool = false,
    /// A larger file is `error.StreamTooLong`.
    size_max: usize = 16 * 1024 * 1024,
    /// Gets a line for each parse error, as `name:line:column: error: ..`.
    errors: ?*Io.Writer = null,
    /// The name in those lines. `read` uses the path.
    name: ?[]const u8 = null,
};

/// `error.ParseZon` is bad text. `error.WriteFailed` comes from `ReadOptions.errors`.
pub const ParseError = error{ParseZon} || Allocator.Error || Io.Writer.Error;

/// What reading a file and then parsing it can return.
pub const ReadError = ParseError || Io.Dir.ReadFileAllocError;

/// What replacing a file can return.
pub const WriteError = Io.Dir.StatFileError || Io.Dir.CreateFileAtomicError ||
    Io.File.Writer.Error || Io.File.SyncError || Io.File.Atomic.ReplaceError;

/// What making a new file can return.
pub const CreateError = Io.Dir.CreateFileAtomicError || Io.File.Writer.Error ||
    Io.File.SyncError || Io.File.Atomic.LinkError;

/// A value and the memory that it points into.
pub fn Parsed(comptime T: type) type {
    return struct {
        value: T,
        arena: *std.heap.ArenaAllocator,

        pub fn deinit(parsed: @This()) void {
            const gpa = parsed.arena.child_allocator;
            parsed.arena.deinit();
            gpa.destroy(parsed.arena);
        }
    };
}

/// Fields that the text leaves out get their default values.
pub fn parse(
    comptime T: type,
    gpa: Allocator,
    source: []const u8,
    options: ReadOptions,
) ParseError!Parsed(T) {
    const arena = try gpa.create(std.heap.ArenaAllocator);
    errdefer gpa.destroy(arena);
    arena.* = .init(gpa);
    errdefer arena.deinit();

    const terminated = try arena.allocator().dupeSentinel(u8, source, 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const value = std.zon.parse.fromSlice(T, .{
        .gpa = gpa,
        .arena = arena.allocator(),
        .source = terminated,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = options.ignore_unknown_fields,
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => {
            const name = options.name orelse "input.zon";
            if (options.errors) |out| try out.print("{f}\n", .{diagnostics.fmt(name)});

            return error.ParseZon;
        },
    };

    return .{ .value = value, .arena = arena };
}

pub fn read(
    comptime T: type,
    gpa: Allocator,
    io: Io,
    dir: Io.Dir,
    path: []const u8,
    options: ReadOptions,
) ReadError!Parsed(T) {
    const source = try dir.readFileAlloc(io, path, gpa, .limited(options.size_max));
    defer gpa.free(source);

    var named = options;
    named.name = options.name orelse path;

    return parse(T, gpa, source, named);
}

/// As `read`, but null when there is no such file.
pub fn readIfExists(
    comptime T: type,
    gpa: Allocator,
    io: Io,
    dir: Io.Dir,
    path: []const u8,
    options: ReadOptions,
) ReadError!?Parsed(T) {
    return read(T, gpa, io, dir, path, options) catch |err| switch (err) {
        error.FileNotFound => null,
        // lint:allow switch_else: every other error goes to the caller
        else => |other| return other,
    };
}

/// The value as the text of a file, with a final newline. The caller frees it.
pub fn stringifyAlloc(gpa: Allocator, value: anytype) Allocator.Error![]u8 {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();

    std.zon.stringify.serialize(value, .{}, &out.writer) catch return error.OutOfMemory;
    out.writer.writeByte('\n') catch return error.OutOfMemory;

    return out.toOwnedSlice();
}

/// Replaces the file in one step, so that a reader never sees half of it.
/// Makes the directories of `path`. It drops the comments of an old file: to
/// keep them, edit a `Document`.
pub fn write(
    gpa: Allocator,
    io: Io,
    dir: Io.Dir,
    path: []const u8,
    value: anytype,
) (WriteError || Allocator.Error)!void {
    const text = try stringifyAlloc(gpa, value);
    defer gpa.free(text);

    try writeBytes(io, dir, path, text);
}

/// As `write`, with the text ready.
pub fn writeBytes(io: Io, dir: Io.Dir, path: []const u8, bytes: []const u8) WriteError!void {
    var atomic = try dir.createFileAtomic(io, path, .{
        .replace = true,
        .make_path = true,
        .permissions = try permissionsOf(io, dir, path),
    });
    defer atomic.deinit(io);

    try atomic.file.writeStreamingAll(io, bytes);
    // Without this, a power failure can leave the new file empty or incomplete.
    try atomic.file.sync(io);
    try atomic.replace(io);
}

/// As `writeBytes`, but for a new file: `error.PathAlreadyExists` if there is one.
/// For a default config that the user then edits.
///
/// ```
/// try stdx.zon.writeTemplate(io, .cwd(), "app.zon", ".{\n    // .port = 80,\n}\n");
/// ```
pub fn writeTemplate(io: Io, dir: Io.Dir, path: []const u8, text: []const u8) CreateError!void {
    var atomic = try dir.createFileAtomic(io, path, .{ .make_path = true });
    defer atomic.deinit(io);

    try atomic.file.writeStreamingAll(io, text);
    try atomic.file.sync(io);
    try atomic.link(io);
}

/// A file that is replaced keeps its permissions.
fn permissionsOf(io: Io, dir: Io.Dir, path: []const u8) !Io.File.Permissions {
    const stat = dir.statFile(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return .default_file,
        // lint:allow switch_else: every other error goes to the caller
        else => |other| return other,
    };

    return stat.permissions;
}
