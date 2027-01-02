//! Works with a path as a person writes it, the same way on each system.
//!
//! ```zig
//! const paths: stdx.Io.Path = .init(io, init.environ_map);
//!
//! try paths.writeFile("~/Library/Application Support/notes/today.txt", "hello");
//! const text = try paths.readFileAlloc(gpa, "~\\notes\\today.txt", .mib(1));
//! defer gpa.free(text);
//! ```
//!
//! In each path:
//!
//! - Spaces need no quotes and no escapes.
//! - `/` and `\` are both separators.
//! - `~` at the start is the home folder. So are `$HOME` and `%USERPROFILE%`.
//! - `$NAME`, `${NAME}` and `%NAME%` give the value of an environment variable.
//!   When the variable is not set, `$NAME` and `%NAME%` stay as text, and
//!   `${NAME}` is an error.
//! - A path from a paste can have quotes around it, or `\ ` for a space.
//!
//! These rules are for text that a person wrote. A name that the system gave you,
//! such as from a directory listing, can have `\` or `$` in it. Give that to
//! `std.Io.Dir` as it is.

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const ByteSize = @import("../mem/mem.zig").ByteSize;
const folders = @import("../os/folders.zig");
const zon = @import("../zon/zon.zig");
const assert = @import("../debug/debug.zig").assert;
const files = @import("files.zig");
const Watcher = @import("Watcher.zig");

// docs:context var init: std.process.Init = undefined;
// docs:context var paths: stdx.Io.Path = undefined;
// docs:context var file: []const u8 = undefined;

/// The type of this file.
const Path = @This();

/// Why a path cannot be read.
pub const ResolveError = error{
    /// The path is empty, before or after the variables, or has a zero byte.
    InvalidPath,
    /// The path starts with `~` and the name of a user, such as `~ana`.
    UnsupportedUser,
    /// The path needs the home folder, and `HOME` is not set or is empty. On
    /// Windows, the variable is `USERPROFILE`.
    NoHomeFolder,
    /// The path has a `${NAME}` that the environment does not have.
    UnknownVariable,
    /// The path has a drive letter, such as `C:\`, and this system has no drives.
    OtherSystem,
    /// The path is longer than the buffer, or than the system allows.
    NameTooLong,
};

/// Does the file operations.
io: Io,
/// Gives the home folder and the variables. It must live as long as this.
environ: *const Environ.Map,
/// The system whose rules to follow.
system: std.Target.Os.Tag,
/// Where a path that is not a full one starts.
dir: Io.Dir,

/// Makes the handler. It allocates nothing, so there is nothing to free.
///
/// ```zig
/// const paths: stdx.Io.Path = .init(io, init.environ_map);
/// ```
pub fn init(
    /// Does the file operations.
    io: Io,
    /// The environment, such as `init.environ_map`.
    environ: *const Environ.Map,
) Path {
    return .{ .io = io, .environ = environ, .system = builtin.os.tag, .dir = .cwd() };
}

/// The nearest folder that has one of `names`: `start` itself, or a folder
/// above it. Use it to find the top of a project from a folder inside it.
///
/// ```zig
/// var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
/// const root = try paths.findUp(&buffer, ".", &.{ "build.zig", ".git", ".jj" }) orelse
///     return error.NotInProject;
/// ```
///
/// Returns the full path of the folder, in `buffer`, with no links in it. Returns
/// null when no folder up to the root has one of the names. When `start` is a
/// file, the search starts with its folder.
///
/// Errors:
/// - those of `resolve`, for `start`.
/// - `error.NameTooLong`: `buffer` is too short, or a path to look at is too long.
/// - those of `std.Io.Dir.realPathFile`, such as `error.FileNotFound` when
///   `start` does not exist.
/// - those of `std.Io.Dir.access`, except that a name is not there.
pub fn findUp(
    /// The handler.
    paths: Path,
    /// Receives the path. Make it `std.Io.Dir.max_path_bytes` long.
    buffer: []u8,
    /// A folder or a file, as a person wrote it. `.` is the current folder.
    start: []const u8,
    /// Names of files or folders. One is enough.
    names: []const []const u8,
) FindUpError!?[]const u8 {
    var start_buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const resolved = try paths.resolve(&start_buffer, start);
    const len = try paths.dir.realPathFile(paths.io, resolved, buffer);

    var folder: []const u8 = buffer[0..len];
    // Each turn makes the path shorter.
    for (0..len) |_| {
        if (try paths.hasOne(folder, names)) return folder;
        folder = std.fs.path.dirname(folder) orelse break;
    }
    return null;
}

/// Why `findUp` failed.
pub const FindUpError = ResolveError || Io.Dir.RealPathFileError || Io.Dir.AccessError;

/// Tells if `folder` has a file or a folder with one of `names`.
fn hasOne(
    /// The handler.
    paths: Path,
    /// A full path.
    folder: []const u8,
    /// The names to look for.
    names: []const []const u8,
) FindUpError!bool {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    for (names) |name| {
        const path = std.fmt.bufPrint(&buffer, "{s}{c}{s}", .{
            folder,
            std.fs.path.sep,
            name,
        }) catch return error.NameTooLong;
        paths.dir.access(paths.io, path, .{}) catch |err| switch (err) {
            error.FileNotFound => continue,
            // lint:allow switch_else: every other error goes to the caller
            else => return err,
        };
        return true;
    }
    return false;
}

/// Reads a path into your buffer, with the separators of the system. Each
/// function here does this first. It keeps `.` and `..`.
///
/// ```zig
/// var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
/// const path = try paths.resolve(&buffer, "~/a b");
/// ```
///
/// Returns the part of `buffer` that holds the path.
///
/// Errors: see `ResolveError`.
pub fn resolve(
    /// The handler.
    paths: Path,
    /// Receives the path.
    buffer: []u8,
    /// The path as a person wrote it.
    text: []const u8,
) ResolveError![]u8 {
    const input = clean(text);
    if (input.len == 0 or std.mem.findScalar(u8, input, 0) != null) return error.InvalidPath;

    var out: Io.Writer = .fixed(buffer);
    var at: usize = 0;
    if (input[0] == '~') {
        if (input.len > 1 and !isSeparator(input[1])) return error.UnsupportedUser;
        const home = paths.homeFolder() orelse return error.NoHomeFolder;
        try put(&out, home, input[1..]);
        at = 1;
    }
    // Each turn moves `at` forward.
    for (0..input.len) |_| {
        if (at >= input.len) break;
        at += try paths.step(&out, input[at..]);
    }
    const path = out.buffered();
    if (path.len == 0) return error.InvalidPath;
    if (paths.system != .windows and hasDrive(path)) return error.OtherSystem;
    paths.useSeparator(path);

    return path;
}

/// As `resolve`, with new memory. Use it to give a path to other code.
///
/// ```zig
/// const path = try paths.expand(gpa, "$HOME/My Notes");
/// defer gpa.free(path);
/// ```
///
/// Returns the path, which the caller frees with `gpa`.
///
/// Errors:
/// - The errors of `resolve`.
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn expand(
    /// The handler.
    paths: Path,
    /// Owns the result.
    gpa: Allocator,
    /// The path as a person wrote it.
    text: []const u8,
) (Allocator.Error || ResolveError)![]u8 {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return gpa.dupe(u8, try paths.resolve(&buffer, text));
}

/// Puts parts together with one separator between two of them, and then reads the
/// result as `resolve` does. A part that starts with a separator does not replace
/// the parts before it. An empty part adds nothing.
///
/// ```zig
/// const file = try paths.join(gpa, &.{ "~/Library", "Application Support", "a.txt" });
/// defer gpa.free(file);
/// ```
///
/// Returns the path, which the caller frees with `gpa`.
///
/// Errors: the same as `expand`.
pub fn join(
    /// The handler.
    paths: Path,
    /// Owns the result.
    gpa: Allocator,
    /// The parts.
    parts: []const []const u8,
) (Allocator.Error || ResolveError)![]u8 {
    var joined: std.ArrayList(u8) = .empty;
    defer joined.deinit(gpa);

    for (parts) |part| {
        const name = if (joined.items.len == 0) part else std.mem.trimStart(u8, part, "/\\");
        if (name.len == 0) continue;
        if (joined.items.len > 0 and !isSeparator(joined.items[joined.items.len - 1])) {
            try joined.append(gpa, '/');
        }
        try joined.appendSlice(gpa, name);
    }

    return paths.expand(gpa, joined.items);
}

/// Gives a path in the folder where this system keeps the files of a program. Thus
/// your code names no folder of one system. It does not make the folder.
///
/// ```zig
/// // macOS: ~/Library/Application Support/notes/settings.zon
/// // Linux: ~/.config/notes/settings.zon
/// const file = try paths.appPath(gpa, .config, "notes", "settings.zon");
/// defer gpa.free(file);
/// ```
///
/// Returns the path, which the caller frees with `gpa`.
///
/// Errors:
/// - `error.NoHomeFolder`: the environment does not give the home folder, or
///   `APPDATA` on Windows.
/// - `error.InvalidName`: `app_name` is empty, is `.` or `..`, or has a slash or
///   a zero byte.
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn appPath(
    /// The handler.
    paths: Path,
    /// Owns the result.
    gpa: Allocator,
    /// What the folder holds.
    folder: folders.Folder,
    /// The name of your program.
    app_name: []const u8,
    /// The path inside the folder, or `""` for the folder.
    sub_path: []const u8,
) folders.FolderPathError![]u8 {
    const root = try folders.folderPathFor(gpa, paths.system, paths.environ, folder, app_name);
    defer gpa.free(root);
    const rest = std.mem.trimStart(u8, sub_path, "/\\");
    const between = if (rest.len == 0) "" else "/";

    const path = try std.mem.concat(gpa, u8, &.{ root, between, rest });
    paths.useSeparator(path);

    return path;
}

/// Gives the form of a path to show, or to save in a file that goes to other
/// computers: with `/`, and with `~` in place of the home folder. Each function
/// here reads it back.
///
/// ```zig
/// const short = try paths.shorten(gpa, file); // ~/notes/today.txt
/// defer gpa.free(short);
/// ```
///
/// Returns the text, which the caller frees with `gpa`.
///
/// Errors: the same as `expand`.
pub fn shorten(
    /// The handler.
    paths: Path,
    /// Owns the result.
    gpa: Allocator,
    /// The path.
    text: []const u8,
) (Allocator.Error || ResolveError)![]u8 {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = try paths.resolve(&buffer, text);
    var mark: []const u8 = "";
    var rest: []const u8 = path;
    if (paths.homeFolder()) |folder| {
        const home = std.mem.trimEnd(u8, folder, "/\\");
        if (paths.isInside(path, home)) {
            mark = "~";
            rest = path[home.len..];
        }
    }
    const short = try std.mem.concat(gpa, u8, &.{ mark, rest });
    if (paths.system == .windows) std.mem.replaceScalar(u8, short, '\\', '/');

    return short;
}

/// Opens a file to read it.
///
/// ```zig
/// const file = try paths.openFile("~/a.txt");
/// defer file.close(io);
/// ```
///
/// Errors: see `ResolveError` and `std.Io.Dir.openFile`.
pub fn openFile(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.File.OpenError)!Io.File {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return paths.dir.openFile(paths.io, try paths.resolve(&buffer, text), .{});
}

/// Makes a file to write to, and the folders that it needs. A file that is there
/// loses its contents.
///
/// ```zig
/// const file = try paths.createFile("~/logs/today.txt");
/// defer file.close(io);
/// ```
///
/// Errors: see `ResolveError`, `std.Io.Dir.createDirPath` and
/// `std.Io.Dir.createFile`.
pub fn createFile(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.Dir.CreateDirPathError || Io.File.OpenError)!Io.File {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = try paths.resolve(&buffer, text);
    if (std.fs.path.dirname(path)) |parent| try paths.dir.createDirPath(paths.io, parent);

    return paths.dir.createFile(paths.io, path, .{});
}

/// Reads a whole file into new memory.
///
/// ```zig
/// const text = try paths.readFileAlloc(gpa, "~/a.txt", .mib(1));
/// defer gpa.free(text);
/// ```
///
/// Returns the contents, which the caller frees with `gpa`.
///
/// Errors:
/// - `error.StreamTooLong`: the file is longer than `size_max`.
/// - See `ResolveError` and `std.Io.Dir.readFileAlloc`.
pub fn readFileAlloc(
    /// The handler.
    paths: Path,
    /// Owns the result.
    gpa: Allocator,
    /// The path as a person wrote it.
    text: []const u8,
    /// The most bytes to read.
    size_max: ByteSize,
) (ResolveError || Io.Dir.ReadFileAllocError)![]u8 {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = try paths.resolve(&buffer, text);
    // `std` fails when the file reaches the limit, so the limit is one more.
    const limit: Io.Limit = .limited64(size_max.bytes +| 1);

    return paths.dir.readFileAlloc(paths.io, path, gpa, limit);
}

/// Writes a whole file, and makes the folders that it needs. The change is one
/// step: after a crash or a full disk, the file has the old contents or the new
/// ones, and never a part. An old file keeps its permissions, and a link stays a
/// link.
///
/// ```zig
/// try paths.writeFile("~/notes/today.txt", "hello");
/// ```
///
/// It blocks until the data is on the disk.
///
/// Errors:
/// - `error.FileNotFound`: the path is a link to a file that is not there.
/// - See `ResolveError` and `stdx.zon.writeBytes`.
pub fn writeFile(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
    /// The new contents.
    data: []const u8,
) WriteFileError!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    var target: [Io.Dir.max_path_bytes]u8 = undefined;
    var path: []const u8 = try paths.resolve(&buffer, text);
    const found = paths.dir.statFile(paths.io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => null,
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| return other,
    };
    // A new file in place of a link would leave the file that it names as it was.
    if (found != null and found.?.kind == .sym_link) {
        path = target[0..try paths.dir.realPathFile(paths.io, path, &target)];
    }

    try zon.writeBytes(paths.io, paths.dir, path, data);
}

/// Why `writeFile` failed.
pub const WriteFileError = ResolveError || zon.WriteError || Io.Dir.StatFileError ||
    Io.Dir.RealPathFileError;

/// Adds to the end of a file. It makes the file and its folders if they are not
/// there. Two programs that add at the same time can lose text.
///
/// ```zig
/// try paths.appendFile("~/notes/log.txt", "one more line\n");
/// ```
///
/// Errors: see `ResolveError`, `std.Io.Dir.createFile` and
/// `std.Io.File.writePositionalAll`.
pub fn appendFile(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
    /// The bytes to add.
    data: []const u8,
) AppendError!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = try paths.resolve(&buffer, text);
    if (std.fs.path.dirname(path)) |parent| try paths.dir.createDirPath(paths.io, parent);
    const file = try paths.dir.createFile(paths.io, path, .{ .truncate = false });
    defer file.close(paths.io);

    const end = (try file.stat(paths.io)).size;
    try file.writePositionalAll(paths.io, data, end);
}

/// Why `appendFile` failed.
pub const AppendError = ResolveError || Io.Dir.CreateDirPathError || Io.File.OpenError ||
    Io.File.StatError || Io.File.WritePositionalError;

/// Replaces each `old` text in a file with `new`. It writes as `writeFile` does,
/// and does not write when `old` is not there.
///
/// ```zig
/// const count = try paths.replaceInFile(gpa, "app.zon", "8080", "9090", .mib(1));
/// ```
///
/// Returns the number of places that changed.
///
/// It stops the program in each build mode when `old` is empty.
///
/// Errors:
/// - `error.StreamTooLong`: the file is longer than `size_max`.
/// - The errors of `readFileAlloc` and `writeFile`.
pub fn replaceInFile(
    /// The handler.
    paths: Path,
    /// For the old and the new contents.
    gpa: Allocator,
    /// The path as a person wrote it.
    text: []const u8,
    /// The text to find. It must not be empty.
    old: []const u8,
    /// The text to put in its place.
    new: []const u8,
    /// The most bytes of the file before the change.
    size_max: ByteSize,
) (Io.Dir.ReadFileAllocError || WriteFileError)!usize {
    assert(old.len > 0, "replaceInFile needs a text to find", .{});
    const before = try paths.readFileAlloc(gpa, text, size_max);
    defer gpa.free(before);
    const count = std.mem.count(u8, before, old);
    if (count == 0) return 0;

    const after = try std.mem.replaceOwned(u8, gpa, before, old, new);
    defer gpa.free(after);
    try paths.writeFile(text, after);

    return count;
}

/// Lists what is in a folder, in the order of the paths.
///
/// ```zig
/// var listing = try paths.list(gpa, "~/notes", .{ .recursive = true });
/// defer listing.deinit();
/// for (listing.entries) |entry| try stdx.Io.print(io, "{s}\n", .{entry.path});
/// ```
///
/// Returns the listing. Call `deinit` on it.
///
/// Errors: see `ResolveError` and `ListError`.
pub fn list(
    /// The handler.
    paths: Path,
    /// Owns the listing.
    gpa: Allocator,
    /// The folder, as a person wrote it.
    text: []const u8,
    /// What to list.
    options: files.ListOptions,
) (ResolveError || files.ListError)!files.Listing {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return files.list(gpa, paths.io, paths.dir, try paths.resolve(&buffer, text), options);
}

/// Copies a file, or a folder with all that is in it. `to` is the new path, and
/// not the folder to put the copy in. A file that is there is replaced, and a
/// folder that is there also keeps its own files.
///
/// ```zig
/// try paths.copy(gpa, "~/notes", "~/backup/notes");
/// ```
///
/// Errors: see `ResolveError` and `CopyError`.
pub fn copy(
    /// The handler.
    paths: Path,
    /// For the list of the files.
    gpa: Allocator,
    /// The source, as a person wrote it.
    from: []const u8,
    /// The new path, as a person wrote it.
    to: []const u8,
) (ResolveError || files.CopyError)!void {
    var from_buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    var to_buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const source = try paths.resolve(&from_buffer, from);
    const target = try paths.resolve(&to_buffer, to);

    try files.copyTree(gpa, paths.io, paths.dir, source, target);
}

/// Gives a file or a folder a new path, and makes the folders that it needs. A
/// file at the new path is replaced. To a different drive, it copies and then
/// removes the source.
///
/// ```zig
/// try paths.move(gpa, "draft.txt", "~/notes/done.txt");
/// ```
///
/// Errors: see `ResolveError`, `std.Io.Dir.rename` and `copy`.
pub fn move(
    /// The handler.
    paths: Path,
    /// For the list of the files, when a copy is necessary.
    gpa: Allocator,
    /// The source, as a person wrote it.
    from: []const u8,
    /// The new path, as a person wrote it.
    to: []const u8,
) MoveError!void {
    var from_buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    var to_buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const source = try paths.resolve(&from_buffer, from);
    const target = try paths.resolve(&to_buffer, to);
    // Without this, a source that is not there would still make folders.
    _ = try paths.dir.statFile(paths.io, source, .{ .follow_symlinks = false });
    if (std.fs.path.dirname(target)) |parent| try paths.dir.createDirPath(paths.io, parent);

    paths.dir.rename(source, paths.dir, target, paths.io) catch |err| switch (err) {
        error.CrossDevice => {
            try files.copyTree(gpa, paths.io, paths.dir, source, target);
            try paths.dir.deleteTree(paths.io, source);
        },
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| return other,
    };
}

/// Why `move` failed.
pub const MoveError = ResolveError || Io.Dir.RenameError || files.CopyError ||
    Io.Dir.DeleteTreeError;

/// Makes a folder, and the folders before it. A folder that is there is not an
/// error.
///
/// ```zig
/// try paths.createDirPath("~/notes/old");
/// ```
///
/// Errors: see `ResolveError` and `std.Io.Dir.createDirPath`.
pub fn createDirPath(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.Dir.CreateDirPathError)!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return paths.dir.createDirPath(paths.io, try paths.resolve(&buffer, text));
}

/// Tells if a file or a folder is there.
///
/// ```zig
/// if (!try paths.exists("~/notes")) try paths.createDirPath("~/notes");
/// ```
///
/// Errors: see `ResolveError` and `std.Io.Dir.access`.
pub fn exists(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.Dir.AccessError)!bool {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    paths.dir.access(paths.io, try paths.resolve(&buffer, text), .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| return other,
    };

    return true;
}

/// Gives the metadata of a file or a folder: its size, kind, permissions and times.
/// It follows a link, so the result is for the target.
///
/// ```zig
/// const stat = try paths.stat("~/notes/today.txt");
/// if (stat.size > 1024 * 1024) return error.TooLong;
/// ```
///
/// Returns the metadata. Use `exists` when you only must know that the path is
/// there.
///
/// Errors: see `ResolveError` and `std.Io.Dir.statFile`, such as
/// `error.FileNotFound`.
pub fn stat(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.Dir.StatFileError)!Io.File.Stat {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return paths.dir.statFile(paths.io, try paths.resolve(&buffer, text), .{});
}

/// Removes a folder that is empty.
///
/// ```zig
/// try paths.deleteDir("~/notes/old");
/// ```
///
/// Errors: see `ResolveError` and `std.Io.Dir.deleteDir`, such as
/// `error.DirNotEmpty`.
pub fn deleteDir(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.Dir.DeleteDirError)!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return paths.dir.deleteDir(paths.io, try paths.resolve(&buffer, text));
}

/// Removes a folder with all that is in it, or a file. A path that is not there
/// is not an error. It removes a link, and not what the link names.
///
/// To prevent a large mistake, it refuses the root, the home folder, the current
/// folder, and each folder that holds one of these. The current folder is `dir`.
/// A file or a link has no such check.
///
/// ```zig
/// try paths.deleteTree(gpa, "~/notes/old");
/// ```
///
/// Errors:
/// - `error.ProtectedPath`: the path is one that it refuses.
/// - See `ResolveError` and `std.Io.Dir.deleteTree`.
pub fn deleteTree(
    /// The handler.
    paths: Path,
    /// For the full paths that it compares.
    gpa: Allocator,
    /// The path as a person wrote it.
    text: []const u8,
) DeleteTreeError!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const path = try paths.resolve(&buffer, text);
    const found = paths.dir.statFile(paths.io, path, .{ .follow_symlinks = false }) catch |err| switch (err) {
        error.FileNotFound => return,
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| return other,
    };
    if (found.kind != .directory) return paths.dir.deleteFile(paths.io, path);
    if (try paths.isProtected(gpa, path)) return error.ProtectedPath;

    try paths.dir.deleteTree(paths.io, path);
}

/// Why `deleteTree` failed.
pub const DeleteTreeError = ResolveError || Io.Dir.DeleteTreeError || Io.Dir.DeleteFileError ||
    Io.Dir.StatFileError || Io.Dir.RealPathFileAllocError || error{
    /// The path is the root, the home folder, the current folder, or holds one of these.
    ProtectedPath,
};

/// Tells if `deleteTree` must refuse `path`. It compares full paths with no
/// links in them.
fn isProtected(
    /// The handler.
    paths: Path,
    /// For the full paths.
    gpa: Allocator,
    /// A folder that is there.
    path: []const u8,
) DeleteTreeError!bool {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const full = try paths.dir.realPathFileAlloc(paths.io, path, arena);
    var kept: std.ArrayList([]const u8) = .empty;
    for ([_]?[]const u8{ ".", paths.homeFolder() }) |name| {
        const other = paths.dir.realPathFileAlloc(paths.io, name orelse continue, arena) catch |err| switch (err) {
            error.FileNotFound => continue,
            // lint:allow switch_else: each other error goes to the caller.
            else => |failure| return failure,
        };
        try kept.append(arena, other);
    }

    return files.isProtected(full, kept.items);
}

/// Watches files and folders for changes. See `stdx.Io.Watcher`.
///
/// ```zig
/// var watcher = try paths.watch(gpa, &.{ "src", "config.zon" }, .{});
/// defer watcher.deinit();
/// ```
///
/// Returns the watcher. Call `deinit` on it.
///
/// Errors: see `Watcher.init`.
pub fn watch(
    /// The handler.
    paths: Path,
    /// Owns the memory of the watcher.
    gpa: Allocator,
    /// Files and folders, as a person wrote them.
    texts: []const []const u8,
    /// How to watch.
    options: Watcher.Options,
) Watcher.InitError!Watcher {
    return .init(gpa, paths, texts, options);
}

/// Removes a file. It does not remove a folder.
///
/// ```zig
/// try paths.deleteFile("~/notes/old.txt");
/// ```
///
/// Errors: see `ResolveError` and `std.Io.Dir.deleteFile`.
pub fn deleteFile(
    /// The handler.
    paths: Path,
    /// The path as a person wrote it.
    text: []const u8,
) (ResolveError || Io.Dir.DeleteFileError)!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;

    return paths.dir.deleteFile(paths.io, try paths.resolve(&buffer, text));
}

/// Removes what a paste adds around a path: spaces, line ends and quotes.
fn clean(
    /// The path as a person wrote it.
    text: []const u8,
) []const u8 {
    var input = std.mem.trimStart(u8, text, " \t\r\n");
    input = std.mem.trimEnd(u8, input, "\t\r\n");
    // A space after `\` belongs to the name.
    for (0..input.len) |_| {
        if (!std.mem.endsWith(u8, input, " ") or std.mem.endsWith(u8, input, "\\ ")) break;
        input = input[0 .. input.len - 1];
    }
    if (input.len >= 2 and (input[0] == '"' or input[0] == '\'')) {
        if (input[input.len - 1] == input[0]) input = input[1 .. input.len - 1];
    }

    return input;
}

/// Writes what the start of `rest` stands for, and returns how much it used.
fn step(
    /// The handler.
    paths: Path,
    /// Gets the path.
    out: *Io.Writer,
    /// The text that is not read yet. It is not empty.
    rest: []const u8,
) ResolveError!usize {
    if (std.mem.startsWith(u8, rest, "\\ ")) {
        try put(out, " ", "");
        return 2;
    }
    if (variableAt(rest)) |variable| {
        const is_home = std.mem.eql(u8, variable.name, "HOME") or
            std.mem.eql(u8, variable.name, "USERPROFILE");
        const value = if (is_home) paths.homeFolder() else paths.environ.get(variable.name);
        if (value) |found| {
            try put(out, found, rest[variable.len..]);
            return variable.len;
        }
        if (is_home) return error.NoHomeFolder;
        // Only the braces show for certain that a variable was meant.
        if (variable.is_braced) return error.UnknownVariable;
        try put(out, rest[0..variable.len], "");
        return variable.len;
    }
    try put(out, rest[0..1], "");

    return 1;
}

/// A mark of a variable in a path.
const Variable = struct {
    name: []const u8,
    /// The bytes of the whole mark, such as `${NAME}`.
    len: usize,
    is_braced: bool,
};

/// Finds `$NAME`, `${NAME}` or `%NAME%` at the start of `rest`.
fn variableAt(
    /// The text to look at.
    rest: []const u8,
) ?Variable {
    if (rest.len < 2) return null;
    if (rest[0] == '%') {
        const end = std.mem.findScalarPos(u8, rest, 1, '%') orelse return null;
        const name = rest[1..end];
        if (name.len == 0 or std.mem.findAny(u8, name, "/\\") != null) return null;
        return .{ .name = name, .len = end + 1, .is_braced = false };
    }
    if (rest[0] != '$') return null;
    if (rest[1] == '{') {
        const end = std.mem.findScalarPos(u8, rest, 2, '}') orelse return null;
        if (end == 2) return null;
        return .{ .name = rest[2..end], .len = end + 1, .is_braced = true };
    }
    var end: usize = 1;
    for (rest[1..]) |byte| {
        const is_name = std.ascii.isAlphabetic(byte) or byte == '_' or
            (end > 1 and std.ascii.isDigit(byte));
        if (!is_name) break;
        end += 1;
    }

    return if (end == 1) null else .{ .name = rest[1..end], .len = end, .is_braced = false };
}

/// Writes `value`. `after` is the text that follows it, so that a folder such as
/// `/` does not give two separators.
fn put(
    /// Gets the path.
    out: *Io.Writer,
    /// The text to write.
    value: []const u8,
    /// The text that comes after it in the path.
    after: []const u8,
) error{
    /// The expanded path does not fit in the buffer.
    NameTooLong,
}!void {
    const has_separator = after.len > 0 and isSeparator(after[0]);
    const part = if (has_separator) std.mem.trimEnd(u8, value, "/\\") else value;
    out.writeAll(part) catch return error.NameTooLong;
}

/// Tells if `byte` is `/` or `\`.
fn isSeparator(
    /// The byte to look at.
    byte: u8,
) bool {
    return byte == '/' or byte == '\\';
}

/// Tells if `text` starts as `C:\` or `C:/` does.
fn hasDrive(
    /// The path.
    text: []const u8,
) bool {
    return text.len >= 3 and std.ascii.isAlphabetic(text[0]) and text[1] == ':' and isSeparator(text[2]);
}

/// Changes each `/` and `\` to the separator of `system`.
fn useSeparator(
    /// The handler.
    paths: Path,
    /// The path, which changes in place.
    bytes: []u8,
) void {
    const separator: u8 = if (paths.system == .windows) '\\' else '/';
    for (bytes) |*byte| {
        if (isSeparator(byte.*)) byte.* = separator;
    }
}

/// Gets the home folder from the environment, or `null` when it is not set or
/// is empty.
fn homeFolder(
    /// The handler.
    paths: Path,
) ?[]const u8 {
    const name = if (paths.system == .windows) "USERPROFILE" else "HOME";
    const value = paths.environ.get(name) orelse return null;

    return if (value.len == 0) null else value;
}

/// Tells if `path` is `home` or a path below it.
fn isInside(
    /// The handler.
    paths: Path,
    /// The path to look at.
    path: []const u8,
    /// The folder, with no separator at its end.
    home: []const u8,
) bool {
    if (home.len == 0 or path.len < home.len) return false;
    if (path.len > home.len and !isSeparator(path[home.len])) return false;
    // Windows does not tell capital letters from small ones in a path.
    if (paths.system != .windows) return std.mem.eql(u8, path[0..home.len], home);

    for (path[0..home.len], home) |left, right| {
        const is_same = std.ascii.toLower(left) == std.ascii.toLower(right) or
            (isSeparator(left) and isSeparator(right));
        if (!is_same) return false;
    }

    return true;
}
