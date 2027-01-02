//! The folders where a program keeps its files, by the rules of each system.

const builtin = @import("builtin");
const std = @import("std");
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;

// docs:context var init: std.process.Init = undefined;
// docs:context var environ: std.process.Environ.Map = undefined;

/// What a folder holds.
///
/// ```zig
/// // The folder for files that the program can make again.
/// const folder: stdx.os.Folder = .cache;
/// const path = try stdx.os.folderPath(gpa, init.environ_map, folder, "notes");
/// defer gpa.free(path);
/// ```
pub const Folder = enum {
    /// Settings that the user can edit.
    config,
    /// Files that the program can make again.
    cache,
    /// Files that the program must keep.
    data,
};

/// The errors of `folderPath`.
pub const FolderPathError = Allocator.Error || error{
    /// A variable that gives the folder is not set or is empty.
    NoHomeFolder,
    /// The name is empty, is `.` or `..`, or has `/`, `\` or a zero byte.
    InvalidName,
};

/// Gives the folder of a program on this system. It does not make the folder.
///
/// ```zig
/// const path = try stdx.os.folderPath(gpa, init.environ_map, .cache, "notes");
/// defer gpa.free(path);
/// ```
///
/// Returns the path, which the caller frees with `gpa`.
///
/// Errors:
/// - `error.NoHomeFolder`: a variable that the system's rules need is not set or
///   is empty. This is `HOME`. On Windows it is `APPDATA` for `.config`, and
///   `LOCALAPPDATA` for the other folders. A usable XDG variable replaces `HOME`.
/// - `error.InvalidName`: `app_name` is not one name of a folder.
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn folderPath(
    /// Owns the result.
    gpa: Allocator,
    /// The environment, such as `init.environ_map`.
    environ: *const Environ.Map,
    /// What the folder holds.
    folder: Folder,
    /// The name of your program, such as `notes`.
    app_name: []const u8,
) FolderPathError![]u8 {
    return folderPathFor(gpa, builtin.os.tag, environ, folder, app_name);
}

/// As `folderPath`, for a system that you give. Use it in tests.
///
/// Linux and other systems follow the XDG rules: `XDG_CONFIG_HOME`,
/// `XDG_CACHE_HOME` and `XDG_DATA_HOME` win when they start with `/`. macOS uses
/// `Library`, where `.config` and `.data` give the same folder. Windows uses
/// `APPDATA` for settings, and `LOCALAPPDATA` for the rest.
///
/// ```zig
/// const path = try stdx.os.folderPathFor(gpa, .linux, &environ, .config, "notes");
/// ```
///
/// Returns the path, which the caller frees with `gpa`.
///
/// Errors: the same as `folderPath`.
pub fn folderPathFor(
    /// Owns the result.
    gpa: Allocator,
    /// The system whose rules to follow.
    system: std.Target.Os.Tag,
    /// The environment to read.
    environ: *const Environ.Map,
    /// What the folder holds.
    folder: Folder,
    /// The name of your program.
    app_name: []const u8,
) FolderPathError![]u8 {
    if (!isName(app_name)) return error.InvalidName;

    return switch (system) {
        .windows => windowsPath(gpa, environ, folder, app_name),
        .macos => macosPath(gpa, environ, folder, app_name),
        // lint:allow switch_else: each other system follows XDG.
        else => xdgPath(gpa, environ, folder, app_name),
    };
}

/// Tells if `name` can be the name of one folder.
///
/// Returns `false` for an empty name, `.`, `..`, or a name with `/`, `\` or a zero byte.
fn isName(
    /// The name to check.
    name: []const u8,
) bool {
    if (name.len == 0 or std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "..")) return false;

    return std.mem.findAny(u8, name, "/\\\x00") == null;
}

/// The value of a variable, or `null` when it is not set or is empty.
///
/// The value belongs to the environment map.
fn variable(
    /// The environment to read.
    environ: *const Environ.Map,
    /// The name of the variable.
    name: []const u8,
) ?[]const u8 {
    const value = environ.get(name) orelse return null;

    return if (value.len == 0) null else value;
}

/// The folder by the Windows rules. `.cache` adds `\Cache` to the path.
///
/// Returns the path, which the caller frees with `gpa`. It returns
/// `error.NoHomeFolder` when `APPDATA` or `LOCALAPPDATA` give no folder, and
/// `error.OutOfMemory` when the allocator has no memory. It does not check `app`.
fn windowsPath(
    /// Owns the result.
    gpa: Allocator,
    /// The environment to read.
    environ: *const Environ.Map,
    /// What the folder holds.
    folder: Folder,
    /// The name of the program, which `isName` accepted.
    app: []const u8,
) FolderPathError![]u8 {
    const name = if (folder == .config) "APPDATA" else "LOCALAPPDATA";
    const root = variable(environ, name) orelse return error.NoHomeFolder;
    const end = if (folder == .cache) "\\Cache" else "";

    return std.fmt.allocPrint(gpa, "{s}\\{s}{s}", .{ root, app, end });
}

/// The folder by the macOS rules, in `$HOME/Library`.
///
/// Returns the path, which the caller frees with `gpa`. It returns
/// `error.NoHomeFolder` when `HOME` give no folder, and
/// `error.OutOfMemory` when the allocator has no memory. It does not check `app`.
fn macosPath(
    /// Owns the result.
    gpa: Allocator,
    /// The environment to read.
    environ: *const Environ.Map,
    /// What the folder holds.
    folder: Folder,
    /// The name of the program, which `isName` accepted.
    app: []const u8,
) FolderPathError![]u8 {
    const home = variable(environ, "HOME") orelse return error.NoHomeFolder;
    const part = if (folder == .cache) "Caches" else "Application Support";

    return std.fmt.allocPrint(gpa, "{s}/Library/{s}/{s}", .{ home, part, app });
}

/// The folder by the XDG rules.
///
/// Returns the path, which the caller frees with `gpa`. It returns
/// `error.NoHomeFolder` when the XDG variable and `HOME` give no folder, and
/// `error.OutOfMemory` when the allocator has no memory. It does not check `app`.
fn xdgPath(
    /// Owns the result.
    gpa: Allocator,
    /// The environment to read.
    environ: *const Environ.Map,
    /// What the folder holds.
    folder: Folder,
    /// The name of the program, which `isName` accepted.
    app: []const u8,
) FolderPathError![]u8 {
    const name, const fallback = switch (folder) {
        .config => .{ "XDG_CONFIG_HOME", ".config" },
        .cache => .{ "XDG_CACHE_HOME", ".cache" },
        .data => .{ "XDG_DATA_HOME", ".local/share" },
    };
    if (variable(environ, name)) |root| {
        // The rules say to ignore a path that is not a full one.
        if (root[0] == '/') return std.fmt.allocPrint(gpa, "{s}/{s}", .{ root, app });
    }
    const home = variable(environ, "HOME") orelse return error.NoHomeFolder;

    return std.fmt.allocPrint(gpa, "{s}/{s}/{s}", .{ home, fallback, app });
}
