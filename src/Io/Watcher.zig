//! Tells when files are made, changed or removed.
//!
//! ```zig
//! const paths: stdx.Io.Path = .init(io, init.environ_map);
//! var watcher = try paths.watch(gpa, &.{ "src", "~/.config/notes" }, .{});
//! defer watcher.deinit();
//!
//! var is_open = true;
//! while (is_open) {
//!     const change = try watcher.next(null) orelse continue;
//!     try stdx.Io.print(io, "{t} {s}\n", .{ change.kind, change.path });
//!     is_open = change.kind != .removed;
//! }
//! ```
//!
//! It reads the folders again and again, and compares. Thus it works the same way
//! on each system and on network drives.
//!
//! `Settings` is the `watch` section of `config.zon`, so that the person who
//! runs the program can change how it watches.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const files = @import("files.zig");
const Path = @import("Path.zig");

// docs:context var init: std.process.Init = undefined;
// docs:context var paths: stdx.Io.Path = undefined;
// docs:context var parsed: struct { value: struct { watch: stdx.Io.Watcher.Settings } } = undefined;
// docs:context var reload: *const fn ([]const u8) anyerror!void = undefined;
// docs:context var forget: *const fn ([]const u8) void = undefined;
// docs:context var settings: stdx.Io.Watcher.Settings = undefined;

/// The type of this file.
const Watcher = @This();

/// The folders that a project has, and that change with no help from a person.
pub const skip_default = [_][]const u8{ ".git", ".jj", ".zig-cache", "zig-out", "node_modules" };

/// How to watch.
///
/// ```zig
/// // Look one time each second, in the top folder only.
/// var watcher = try paths.watch(gpa, &.{"src"}, .{
///     .interval = .fromSeconds(1),
///     .recursive = false,
/// });
/// ```
pub const Options = struct {
    /// The time between two looks.
    interval: Io.Duration = .fromMilliseconds(250),
    /// Also watch the folders in a folder, to all depths.
    recursive: bool = true,
    /// Names to leave out of a watched folder. The watcher does not copy them, so
    /// they must live as long as it.
    skip: []const []const u8 = &skip_default,
    /// The most files and folders of one watched folder.
    entries_max: usize = 10_000,
};

/// The shortest time between two looks that `Settings` gives, in milliseconds. A
/// shorter one would keep a processor busy.
pub const interval_ms_min = 10;

/// The section of `config.zon` for a watcher. Put it in your settings type, and
/// `stdx.config.File` adds its text to a new file.
///
/// ```zig
/// const Settings = struct { watch: stdx.Io.Watcher.Settings = .{} };
/// // After `load`:
/// var watcher = try paths.watch(gpa, &.{"src"}, parsed.value.watch.options());
/// ```
///
/// A program cannot change these defaults. `stdx.config.File` stops the build.
pub const Settings = struct {
    /// The time between two looks, in milliseconds. At least `interval_ms_min`.
    interval_ms: u32 = 250,
    /// Also watch the folders in a folder, to all depths.
    recursive: bool = true,
    /// Names to leave out. A list in the file takes the place of this one.
    skip: []const []const u8 = &skip_default,
    /// The most files and folders of one watched folder.
    entries_max: usize = 10_000,

    /// The lines of this section in a new config file.
    pub const template =
        \\// The time between two looks at the files, in milliseconds. At least 10.
        \\// .interval_ms = 250,
        \\// Whether to watch the folders in a folder too.
        \\// .recursive = true,
        \\// Names to leave out. This list takes the place of the default one.
        \\// .skip = .{ ".git", ".jj", ".zig-cache", "zig-out", "node_modules" },
        \\// The most files and folders of one watched folder.
        \\// .entries_max = 10000,
        \\
    ;

    /// Gives the options of a watcher. A time that is too short becomes
    /// `interval_ms_min`.
    ///
    /// ```zig
    /// var watcher = try paths.watch(gpa, &.{"src"}, settings.options());
    /// ```
    ///
    /// Returns the options. Their `skip` is the list of these settings, so the
    /// loaded file must live as long as the watcher.
    pub fn options(
        /// The settings.
        settings: Settings,
    ) Options {
        return .{
            .interval = .fromMilliseconds(@max(settings.interval_ms, interval_ms_min)),
            .recursive = settings.recursive,
            .skip = settings.skip,
            .entries_max = settings.entries_max,
        };
    }
};

/// One change.
///
/// ```zig
/// const change = try watcher.next(null) orelse return;
/// if (change.kind != .removed) try reload(change.path);
/// ```
pub const Change = struct {
    /// What occurred.
    kind: Kind,
    /// The full watched path after `Path.resolve`, and the path in it. It stays
    /// valid until the next call of `next`.
    path: []const u8,

    /// The kinds of a change. A file with a new name is `.removed` with the old
    /// name, and `.created` with the new one.
    ///
    /// ```zig
    /// if (change.kind == .removed) forget(change.path);
    /// ```
    pub const Kind = enum {
        /// The file or folder is new.
        created,
        /// The size, the time of change, the kind or the file identity is
        /// different. A folder does not change when its contents change.
        modified,
        /// The file or folder is not there now.
        removed,
    };
};

/// Why a look at the files failed.
pub const Error = files.ListError || Io.Dir.StatFileError || Io.Cancelable;

/// Why `init` failed.
pub const InitError = Error || Path.ResolveError;

/// What the watcher compares.
const Mark = struct {
    kind: Io.File.Kind,
    size: u64,
    modified_ns: i96,
    inode: Io.File.INode,
};

/// The marks of all files at one look.
const Snapshot = struct {
    arena: std.heap.ArenaAllocator,
    marks: std.StringArrayHashMapUnmanaged(Mark) = .empty,

    /// Makes an empty snapshot.
    fn init(
        /// Owns the memory of the arena.
        gpa: Allocator,
    ) Snapshot {
        return .{ .arena = .init(gpa) };
    }
};

/// Owns the memory of the watcher.
gpa: Allocator,
/// Reads the files and waits.
io: Io,
/// Where a path that is not a full one starts.
dir: Io.Dir,
/// How to watch.
options: Options,
/// Owns `roots`.
roots_arena: std.heap.ArenaAllocator,
/// The watched paths, after `Path.resolve`.
roots: []const []const u8,
/// The files at the last look.
current: Snapshot,
/// The look before. The path of a removed file is in it.
previous: Snapshot,
/// The changes that `next` did not give yet start at `at`.
changes: std.ArrayList(Change) = .empty,
/// The index of the next change in `changes`.
at: usize = 0,

/// Starts to watch. A path that does not exist is permitted. A file then gives
/// `.created` when it appears. A folder gives `.created` for each entry in it,
/// but not for itself. An empty folder gives nothing.
///
/// A watched link is followed. A link in a watched folder is not.
///
/// ```zig
/// var watcher: stdx.Io.Watcher = try .init(gpa, paths, &.{"config.zon"}, .{});
/// defer watcher.deinit();
/// ```
///
/// Returns the watcher. Call `deinit` on it. `paths.watch` is the short form.
///
/// Errors:
/// - The errors of `Path.resolve`.
/// - `error.OutOfMemory`: the allocator had no memory.
/// - The errors of `next`.
pub fn init(
    /// Owns the memory of the watcher.
    gpa: Allocator,
    /// Reads the paths.
    paths: Path,
    /// Files and folders, as a person wrote them.
    texts: []const []const u8,
    /// How to watch.
    options: Options,
) InitError!Watcher {
    var roots_arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer roots_arena.deinit();
    const roots = try roots_arena.allocator().alloc([]const u8, texts.len);
    for (texts, roots) |text, *root| root.* = try paths.expand(roots_arena.allocator(), text);

    var watcher: Watcher = .{
        .gpa = gpa,
        .io = paths.io,
        .dir = paths.dir,
        .options = options,
        .roots_arena = roots_arena,
        .roots = roots,
        .current = .init(gpa),
        .previous = .init(gpa),
    };
    errdefer watcher.current.arena.deinit();
    try watcher.read(&watcher.current);

    return watcher;
}

/// Frees the watcher.
///
/// ```zig
/// defer watcher.deinit();
/// ```
pub fn deinit(
    /// The watcher.
    watcher: *Watcher,
) void {
    watcher.changes.deinit(watcher.gpa);
    watcher.current.arena.deinit();
    watcher.previous.arena.deinit();
    watcher.roots_arena.deinit();
    watcher.* = undefined;
}

/// Gives the next change, and waits for it.
///
/// ```zig
/// // Wait at most one second.
/// if (try watcher.next(.fromSeconds(1))) |change| try reload(change.path);
/// ```
///
/// The changes of one look come in the order of their paths. The call blocks.
///
/// Returns `null` when no change came in `limit`. With `null` as the limit, it
/// waits until there is a change, so it does not return `null`. With a limit of
/// 0, it looks one time.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
/// - `error.TooManyEntries`: a folder has more than `entries_max` entries.
/// - `error.OutOfMemory`: the allocator had no memory.
/// - The errors of a folder read, such as `error.AccessDenied`.
pub fn next(
    /// The watcher.
    watcher: *Watcher,
    /// The most time to wait.
    limit: ?Io.Duration,
) Error!?Change {
    const start: Io.Timestamp = .now(watcher.io, .awake);

    while (watcher.at == watcher.changes.items.len) {
        try watcher.look();
        if (watcher.at < watcher.changes.items.len) break;
        var wait = watcher.options.interval;
        if (limit) |most| {
            const left = most.nanoseconds - start.untilNow(watcher.io, .awake).nanoseconds;
            if (left <= 0) return null;
            wait = .fromNanoseconds(@min(left, wait.nanoseconds));
        }
        try watcher.io.sleep(wait, .awake);
    }
    defer watcher.at += 1;

    return watcher.changes.items[watcher.at];
}

/// Reads the files again, and lists what is different.
fn look(
    /// The watcher.
    watcher: *Watcher,
) Error!void {
    var fresh: Snapshot = .init(watcher.gpa);
    errdefer fresh.arena.deinit();
    try watcher.read(&fresh);

    watcher.changes.clearRetainingCapacity();
    watcher.at = 0;
    errdefer watcher.changes.clearRetainingCapacity();
    for (fresh.marks.keys(), fresh.marks.values()) |path, mark| {
        const old = watcher.current.marks.get(path) orelse {
            try watcher.changes.append(watcher.gpa, .{ .kind = .created, .path = path });
            continue;
        };
        if (!std.meta.eql(old, mark)) {
            try watcher.changes.append(watcher.gpa, .{ .kind = .modified, .path = path });
        }
    }
    for (watcher.current.marks.keys()) |path| {
        if (fresh.marks.contains(path)) continue;
        try watcher.changes.append(watcher.gpa, .{ .kind = .removed, .path = path });
    }
    std.mem.sort(Change, watcher.changes.items, {}, isBefore);

    watcher.previous.arena.deinit();
    watcher.previous = watcher.current;
    watcher.current = fresh;
}

/// Puts a mark for each watched file in `snapshot`.
fn read(
    /// The watcher.
    watcher: *Watcher,
    /// An empty snapshot.
    snapshot: *Snapshot,
) Error!void {
    const arena = snapshot.arena.allocator();
    for (watcher.roots) |root| {
        const stat = try watcher.statOf(root, true) orelse continue;
        if (stat.kind != .directory) {
            try snapshot.marks.put(arena, try arena.dupe(u8, root), markOf(stat));
            continue;
        }
        var entries: std.ArrayList(files.Entry) = .empty;
        files.scan(arena, watcher.io, watcher.dir, root, .{
            .recursive = watcher.options.recursive,
            .skip = watcher.options.skip,
            .entries_max = watcher.options.entries_max,
            .skip_unreadable = true,
        }, &entries) catch |err| switch (err) {
            // It went away after the look at it.
            error.FileNotFound => continue,
            // lint:allow switch_else: each other error goes to the caller.
            else => |other| return other,
        };
        for (entries.items) |entry| {
            const path = try files.join(arena, root, entry.path);
            const found = try watcher.statOf(path, false) orelse continue;
            try snapshot.marks.put(arena, path, markOf(found));
        }
    }
}

/// Returns `null` for a file that is not there, or that this user cannot see.
fn statOf(
    /// The watcher.
    watcher: *Watcher,
    /// The file.
    path: []const u8,
    /// Whether a link gives the data of its target.
    is_link_followed: bool,
) Error!?Io.File.Stat {
    const options: Io.Dir.StatFileOptions = .{ .follow_symlinks = is_link_followed };

    return watcher.dir.statFile(watcher.io, path, options) catch |err| switch (err) {
        error.FileNotFound, error.NotDir, error.AccessDenied, error.PermissionDenied => null,
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| other,
    };
}

/// Makes the mark of a file from its metadata.
fn markOf(
    /// The metadata.
    stat: Io.File.Stat,
) Mark {
    // The time of a folder changes with its contents, which have their own changes.
    if (stat.kind == .directory) return .{ .kind = .directory, .size = 0, .modified_ns = 0, .inode = stat.inode };

    return .{
        .kind = stat.kind,
        .size = stat.size,
        .modified_ns = stat.mtime.nanoseconds,
        .inode = stat.inode,
    };
}

/// Orders two changes by the bytes of their paths, for `std.mem.sort`.
fn isBefore(
    /// The sort needs no context.
    _: void,
    /// The first change.
    left: Change,
    /// The second change.
    right: Change,
) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}
