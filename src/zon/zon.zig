//! Reads, writes and edits `.zon` files.
//!
//! The overview of the module is in `docs/zon.md`, beside this file.
//!
//! ```zig
//! // Change one setting in a file that a person wrote. The comments stay.
//! try stdx.zon.writeBytes(io, .cwd(), "app.zon", ".{\n    // The port.\n    .port = 80,\n}\n");
//! var document: stdx.zon.Document = try .open(gpa, io, .cwd(), "app.zon");
//! defer document.deinit();
//! try document.set("port", 8080);
//! try document.save(io, .cwd(), "app.zon");
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fast = @import("fast.zig");

pub const Document = @import("Document.zig");
pub const ListFile = @import("ListFile.zig");

/// The settings of `parse` and `read`.
///
/// ```zig
/// // Read a config that can have settings of a newer version, and limit its size.
/// const options: stdx.zon.ReadOptions = .{
///     .ignore_unknown_fields = true,
///     .size_max = 64 * 1024,
/// };
/// std.debug.assert(options.errors == null);
/// ```
pub const ReadOptions = struct {
    /// Skip a field that the type does not have. When false, such a field is an error.
    ignore_unknown_fields: bool = false,
    /// The size limit of `read`, in bytes. A file of this size or larger is
    /// `error.StreamTooLong`. `parse` does not use it.
    size_max: usize = 16 * 1024 * 1024,
    /// Receives one line for each parse error, as `name:line:column: error: ..`.
    /// The caller owns the writer and flushes it.
    errors: ?*Io.Writer = null,
    /// The file name in those lines. When null, `read` uses the path, and
    /// `parse` uses `input.zon`.
    name: ?[]const u8 = null,
};

/// The errors of `parse`.
///
/// ```zig
/// // Tell bad text apart from other failures.
/// const result = stdx.zon.parse(u16, gpa, "not zon (", .{});
/// try std.testing.expectError(error.ParseZon, result);
/// ```
///
/// `error.OutOfMemory` means that an allocation failed. `error.WriteFailed`
/// means that `ReadOptions.errors` refused a line.
pub const ParseError = error{
    /// The text is not ZON, or it does not fit the type.
    ParseZon,
} || Allocator.Error || Io.Writer.Error;

/// The errors of `read`: those of `parse`, and those of reading a file, such as
/// `error.FileNotFound` and `error.StreamTooLong`.
///
/// ```zig
/// // A file that a program needs is not there.
/// const result = stdx.zon.read(u16, gpa, io, .cwd(), "absent.zon", .{});
/// try std.testing.expectError(error.FileNotFound, result);
/// ```
pub const ReadError = ParseError || Io.Dir.ReadFileAllocError;

/// The errors of replacing a file, such as `error.AccessDenied` and
/// `error.NoSpaceLeft`.
///
/// ```zig
/// // Report a save that failed. The old file is still complete.
/// stdx.zon.writeBytes(io, .cwd(), "app.zon", ".{}\n") catch |err| {
///     const cause: stdx.zon.WriteError = err;
///     std.log.err("cannot save app.zon: {t}", .{cause});
/// };
/// ```
pub const WriteError = Io.Dir.StatFileError || Io.Dir.CreateFileAtomicError ||
    Io.File.Writer.Error || Io.File.SyncError || Io.File.Atomic.ReplaceError;

/// The errors of making a new file, such as `error.PathAlreadyExists`.
///
/// ```zig
/// // Make a default file once. A second run keeps the file of the user.
/// stdx.zon.writeTemplate(io, .cwd(), "once.zon", ".{}\n") catch |err| switch (err) {
///     error.PathAlreadyExists => {},
///     else => |other| return other,
/// };
/// ```
pub const CreateError = Io.Dir.CreateFileAtomicError || Io.File.Writer.Error ||
    Io.File.SyncError || Io.File.Atomic.LinkError;

/// A parsed value and the memory that it points into. `parse` and `read` make it.
///
/// ```zig
/// // The name points into the arena, so use it before `deinit`.
/// const Config = struct { name: []const u8 };
/// const parsed: stdx.zon.Parsed(Config) =
///     try stdx.zon.parse(Config, gpa, ".{ .name = \"api\" }", .{});
/// defer parsed.deinit();
/// std.debug.assert(std.mem.eql(u8, parsed.value.name, "api"));
/// ```
pub fn Parsed(
    /// The type of the value.
    comptime T: type,
) type {
    return struct {
        /// The value. It is valid until `deinit`.
        value: T,
        /// Owns the memory of the slices and pointers in `value`.
        arena: *std.heap.ArenaAllocator,

        /// Frees the value and all the memory that it points into.
        ///
        /// ```zig
        /// const parsed = try stdx.zon.parse([]const u16, gpa, ".{ 80, 443 }", .{});
        /// // One call frees the list and the arena.
        /// defer parsed.deinit();
        /// ```
        pub fn deinit(
            /// The result to free. Do not use it after this call.
            parsed: @This(),
        ) void {
            const gpa = parsed.arena.child_allocator;
            parsed.arena.deinit();
            gpa.destroy(parsed.arena);
        }
    };
}

/// Parses ZON text into a value of type `T`. A field that the text leaves out
/// gets its default value.
///
/// ```zig
/// // A setting that the user does not give keeps its default.
/// const Config = struct { port: u16 = 80, workers: u8 = 4 };
/// const parsed = try stdx.zon.parse(Config, gpa, ".{ .port = 8080 }", .{});
/// defer parsed.deinit();
/// std.debug.assert(parsed.value.port == 8080 and parsed.value.workers == 4);
/// ```
///
/// Returns the value with its memory. The caller calls `deinit` on it.
///
/// Errors:
/// - `error.ParseZon`: the text is not ZON, or it does not fit `T`.
/// - `error.OutOfMemory`: an allocation failed.
/// - `error.WriteFailed`: `options.errors` refused a line.
pub fn parse(
    /// The type to make.
    comptime T: type,
    /// Allocates the arena of the result.
    gpa: Allocator,
    /// The ZON text. The function copies it, so the caller can free it after.
    source: []const u8,
    /// The settings.
    options: ReadOptions,
) ParseError!Parsed(T) {
    const arena = try gpa.create(std.heap.ArenaAllocator);
    errdefer gpa.destroy(arena);
    arena.* = .init(gpa);
    errdefer arena.deinit();

    var terminated = try arena.allocator().dupeSentinel(u8, source, 0);
    // A parser with no syntax tree reads most texts. `std.zon` reads the rest,
    // and makes each error.
    if (comptime fast.supports(T)) {
        if (fast.parse(T, arena.allocator(), terminated)) |value| {
            return .{ .value = value, .arena = arena };
        } else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.Fallback => {
                // Frees the part of a value that the parser made.
                _ = arena.reset(.free_all);
                terminated = try arena.allocator().dupeSentinel(u8, source, 0);
            },
        }
    }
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

/// Reads a file and parses it into a value of type `T`, as `parse` does.
///
/// ```zig
/// // Load the settings of a server.
/// const Config = struct { port: u16 = 80 };
/// try stdx.zon.writeBytes(io, .cwd(), "server.zon", ".{ .port = 8080 }\n");
/// const parsed = try stdx.zon.read(Config, gpa, io, .cwd(), "server.zon", .{});
/// defer parsed.deinit();
/// std.debug.assert(parsed.value.port == 8080);
/// ```
///
/// Returns the value with its memory. The caller calls `deinit` on it. The
/// call blocks while it reads the file.
///
/// Errors:
/// - `error.FileNotFound`: there is no file at `path`.
/// - `error.StreamTooLong`: the file has `options.size_max` bytes or more.
/// - `error.ParseZon`: the text is not ZON, or it does not fit `T`.
/// - The other errors of `ReadError`.
pub fn read(
    /// The type to make.
    comptime T: type,
    /// Allocates the arena of the result, and a temporary copy of the file.
    gpa: Allocator,
    /// Reads the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
    /// The settings.
    options: ReadOptions,
) ReadError!Parsed(T) {
    const source = try dir.readFileAlloc(io, path, gpa, .limited(options.size_max));
    defer gpa.free(source);

    var named = options;
    named.name = options.name orelse path;

    return parse(T, gpa, source, named);
}

/// Reads a file that is optional, as `read` does.
///
/// ```zig
/// // A user config is optional. Without one, use the default port.
/// const Config = struct { port: u16 = 80 };
/// const found = try stdx.zon.readIfExists(Config, gpa, io, .cwd(), "absent.zon", .{});
/// defer if (found) |parsed| parsed.deinit();
/// const port = if (found) |parsed| parsed.value.port else 80;
/// std.debug.assert(port == 80);
/// ```
///
/// Returns the value, or `null` when there is no file at `path`. The caller
/// calls `deinit` on a value.
///
/// Errors: those of `read`, but not `error.FileNotFound`.
pub fn readIfExists(
    /// The type to make.
    comptime T: type,
    /// Allocates the arena of the result, and a temporary copy of the file.
    gpa: Allocator,
    /// Reads the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
    /// The settings.
    options: ReadOptions,
) ReadError!?Parsed(T) {
    return read(T, gpa, io, dir, path, options) catch |err| switch (err) {
        error.FileNotFound => null,
        // lint:allow switch_else: every other error goes to the caller
        else => |other| return other,
    };
}

/// Makes the text of a `.zon` file from a value, with a final newline.
///
/// ```zig
/// // Show a config, for example in the answer to a status request.
/// const text = try stdx.zon.stringifyAlloc(gpa, .{ .port = 8080 });
/// defer gpa.free(text);
/// std.debug.assert(std.mem.endsWith(u8, text, "}\n"));
/// ```
///
/// Returns the text. The caller frees it with `gpa`.
///
/// Errors:
/// - `error.OutOfMemory`: an allocation failed.
pub fn stringifyAlloc(
    /// Allocates the text.
    gpa: Allocator,
    /// The value. Its type must be one that `std.zon.stringify` accepts.
    value: anytype,
) Allocator.Error![]u8 {
    var out: Io.Writer.Allocating = .init(gpa);
    defer out.deinit();

    std.zon.stringify.serialize(value, .{}, &out.writer) catch return error.OutOfMemory;
    out.writer.writeByte('\n') catch return error.OutOfMemory;

    return out.toOwnedSlice();
}

/// Saves a value to a file. It replaces the file in one step, so a reader never
/// sees half of the new text.
///
/// ```zig
/// // Save the state of a program. The directory does not have to exist.
/// const state = .{ .last_id = 41 };
/// try stdx.zon.write(gpa, io, .cwd(), "data/state.zon", state);
/// ```
///
/// The call makes the directories of `path`, and it waits until the data is on
/// the disk. An old file keeps its permissions and loses its comments. To keep
/// the comments, edit a `Document`.
///
/// Errors:
/// - `error.OutOfMemory`: an allocation failed.
/// - The errors of `WriteError`. The old file is then complete.
pub fn write(
    /// Allocates the text for the time of the call.
    gpa: Allocator,
    /// Writes the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
    /// The value. Its type must be one that `std.zon.stringify` accepts.
    value: anytype,
) (WriteError || Allocator.Error)!void {
    const text = try stringifyAlloc(gpa, value);
    defer gpa.free(text);

    try writeBytes(io, dir, path, text);
}

/// Replaces a file with `bytes` in one step, as `write` does with a value.
///
/// ```zig
/// // Save text that the program made. A power failure does not leave half a file.
/// try stdx.zon.writeBytes(io, .cwd(), "cache/list.zon", ".{ 1, 2, 3 }\n");
/// ```
///
/// The call makes the directories of `path`, and it waits until the data is on
/// the disk. An old file keeps its permissions.
///
/// Errors: those of `WriteError`. The old file is then complete.
pub fn writeBytes(
    /// Writes the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
    /// The full content of the new file. The function does not parse it.
    bytes: []const u8,
) WriteError!void {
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

/// Makes a new file from `text`. It never replaces a file. Use it for a default
/// config that the user then edits.
///
/// ```zig
/// // Each setting is a comment, so the user sees it and its default.
/// const text = ".{\n    // .port = 80,\n}\n";
/// try stdx.zon.writeTemplate(io, .cwd(), "new.zon", text);
/// // The second call keeps the file.
/// const again = stdx.zon.writeTemplate(io, .cwd(), "new.zon", text);
/// try std.testing.expectError(error.PathAlreadyExists, again);
/// ```
///
/// The call makes the directories of `path`.
///
/// Errors:
/// - `error.PathAlreadyExists`: there is a file at `path`.
/// - The other errors of `CreateError`.
pub fn writeTemplate(
    /// Writes the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the new file.
    path: []const u8,
    /// The full content of the file. The function does not parse it.
    text: []const u8,
) CreateError!void {
    var atomic = try dir.createFileAtomic(io, path, .{ .make_path = true });
    defer atomic.deinit(io);

    try atomic.file.writeStreamingAll(io, text);
    try atomic.file.sync(io);
    try atomic.link(io);
}

/// Finds the permissions for a new version of a file, so that a replaced file
/// keeps them. Returns the default permissions when there is no file.
fn permissionsOf(
    /// Reads the data of the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
) !Io.File.Permissions {
    const stat = dir.statFile(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return .default_file,
        // lint:allow switch_else: every other error goes to the caller
        else => |other| return other,
    };

    return stat.permissions;
}
