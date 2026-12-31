//! A path that a person wrote, such as `~/notes/todo.txt`, made ready for this
//! system.
//!
//! `std` opens a path with `/` on each system. It does not know `~`, and it reads
//! `\` as a separator only on Windows. This type does both.
//!
//! ```zig
//! const path: stdx.Io.Path = try .init(gpa, init.environ_map, "~/notes/todo.txt");
//! defer path.deinit(gpa);
//!
//! const file = try std.Io.Dir.cwd().openFile(io, path.bytes, .{});
//! ```
//!
//! For the parts of a path, such as its extension, give `bytes` to `std.fs.path`.

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;

const Path = @This();

/// The errors of `init`.
pub const InitError = Allocator.Error || error{
    /// The path is empty, or has a zero byte.
    InvalidPath,
    /// The path starts with `~` and the name of a user, such as `~ana`.
    UnsupportedUser,
    /// The path starts with `~`, and `HOME` is not set, or `USERPROFILE` on
    /// Windows.
    NoHomeFolder,
    /// The path has a drive letter, such as `C:\`, and this system has no drives.
    OtherSystem,
};

/// The path, with the separators of the system.
bytes: []u8,
/// The system whose rules made it.
system: std.Target.Os.Tag,

/// Makes a path for this system. A first `~` becomes the home folder, and each
/// `/` and `\` becomes the separator of the system. It does not read the file
/// system, and it keeps `.` and `..`.
///
/// ```zig
/// const path: stdx.Io.Path = try .init(gpa, environ, "~/.config\\app.zon");
/// defer path.deinit(gpa);
/// ```
///
/// Returns the path, which the caller frees with `deinit`.
///
/// Errors:
/// - `error.InvalidPath`: `text` is empty, or has a zero byte.
/// - `error.UnsupportedUser`: `text` names the home folder of a user.
/// - `error.NoHomeFolder`: the environment does not give the home folder.
/// - `error.OtherSystem`: `text` has a drive letter, and this is not Windows.
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn init(
    /// Owns the result.
    gpa: Allocator,
    /// The environment, such as `init.environ_map`.
    environ: *const Environ.Map,
    /// The path as a person wrote it.
    text: []const u8,
) InitError!Path {
    return initFor(gpa, builtin.os.tag, environ, text);
}

/// As `init`, for a system that you give. Use it in tests.
///
/// ```zig
/// const path: stdx.Io.Path = try .initFor(gpa, .windows, &environ, "~/a");
/// ```
///
/// Returns the path, which the caller frees with `deinit`.
///
/// Errors: the same as `init`.
pub fn initFor(
    /// Owns the result.
    gpa: Allocator,
    /// The system whose rules to follow.
    system: std.Target.Os.Tag,
    /// The environment to read.
    environ: *const Environ.Map,
    /// The path as a person wrote it.
    text: []const u8,
) InitError!Path {
    if (text.len == 0 or std.mem.findScalar(u8, text, 0) != null) return error.InvalidPath;
    if (system != .windows and hasDrive(text)) return error.OtherSystem;

    var start: []const u8 = "";
    var rest = text;
    if (text[0] == '~') {
        if (text.len > 1 and !isSeparator(text[1])) return error.UnsupportedUser;
        start = std.mem.trimEnd(u8, homeFolder(system, environ) orelse return error.NoHomeFolder, "/\\");
        rest = text[1..];
        // The home folder is the root.
        if (start.len == 0 and rest.len == 0) rest = "/";
    }

    const bytes = try std.mem.concat(gpa, u8, &.{ start, rest });
    useSeparator(bytes, system);

    return .{ .bytes = bytes, .system = system };
}

/// Frees the path.
///
/// ```zig
/// defer path.deinit(gpa);
/// ```
pub fn deinit(
    /// The path.
    path: Path,
    /// The allocator that made it.
    gpa: Allocator,
) void {
    gpa.free(path.bytes);
}

/// Makes a new path with `parts` after this one. It puts one separator between two
/// parts. A part that starts with a separator does not replace the path.
///
/// ```zig
/// const file = try folder.join(gpa, &.{ "logs", "today.txt" });
/// defer file.deinit(gpa);
/// ```
///
/// Returns the new path, which the caller frees with `deinit`. This path does not
/// change.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn join(
    /// The first part.
    path: Path,
    /// Owns the result.
    gpa: Allocator,
    /// The names to add. Each can have separators. An empty one adds nothing.
    parts: []const []const u8,
) Allocator.Error!Path {
    var list: std.ArrayList(u8) = .empty;
    errdefer list.deinit(gpa);
    try list.appendSlice(gpa, path.bytes);

    for (parts) |part| {
        const name = std.mem.trimStart(u8, part, "/\\");
        if (name.len == 0) continue;
        if (!isSeparator(list.items[list.items.len - 1])) try list.append(gpa, '/');
        try list.appendSlice(gpa, name);
    }
    const bytes = try list.toOwnedSlice(gpa);
    useSeparator(bytes, path.system);

    return .{ .bytes = bytes, .system = path.system };
}

/// Writes the path in the form to save in a file that goes to other computers:
/// with `/`, and with `~` in place of the home folder. `init` reads it back.
///
/// ```zig
/// try path.writePortable(writer, init.environ_map); // ~/notes/todo.txt
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writePortable(
    /// The path.
    path: Path,
    /// Gets the text.
    out: *Io.Writer,
    /// The environment, which gives the home folder.
    environ: *const Environ.Map,
) Io.Writer.Error!void {
    var rest: []const u8 = path.bytes;
    if (homeFolder(path.system, environ)) |folder| {
        const home = std.mem.trimEnd(u8, folder, "/\\");
        if (isInside(path.system, path.bytes, home)) {
            try out.writeByte('~');
            rest = path.bytes[home.len..];
        }
    }
    for (rest) |byte| {
        try out.writeByte(if (path.system == .windows and byte == '\\') '/' else byte);
    }
}

fn isSeparator(byte: u8) bool {
    return byte == '/' or byte == '\\';
}

/// Tells if `text` starts as `C:\` or `C:/` does.
fn hasDrive(text: []const u8) bool {
    return text.len >= 3 and std.ascii.isAlphabetic(text[0]) and text[1] == ':' and isSeparator(text[2]);
}

fn useSeparator(bytes: []u8, system: std.Target.Os.Tag) void {
    const separator: u8 = if (system == .windows) '\\' else '/';
    for (bytes) |*byte| {
        if (isSeparator(byte.*)) byte.* = separator;
    }
}

fn homeFolder(system: std.Target.Os.Tag, environ: *const Environ.Map) ?[]const u8 {
    const name = if (system == .windows) "USERPROFILE" else "HOME";
    const value = environ.get(name) orelse return null;

    return if (value.len == 0) null else value;
}

/// Tells if `bytes` is `home` or a path below it.
fn isInside(system: std.Target.Os.Tag, bytes: []const u8, home: []const u8) bool {
    if (home.len == 0 or bytes.len < home.len) return false;
    if (bytes.len > home.len and !isSeparator(bytes[home.len])) return false;
    // Windows does not tell capital letters from small ones in a path.
    if (system != .windows) return std.mem.eql(u8, bytes[0..home.len], home);

    for (bytes[0..home.len], home) |left, right| {
        const is_same = std.ascii.toLower(left) == std.ascii.toLower(right) or
            (isSeparator(left) and isSeparator(right));
        if (!is_same) return false;
    }

    return true;
}
