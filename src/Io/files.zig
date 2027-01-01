//! Lists, copies and removes files and folders. `Path` gives these functions a
//! path as a person writes it.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

/// The most entries of one folder tree that `copyTree` copies.
const copy_entries_max = 1_000_000;

/// A file or a folder in a listing.
pub const Entry = struct {
    /// The path from the listed folder, such as `logs/today.txt`, with the
    /// separator of the system.
    path: []const u8,
    /// A file, a folder, a link or a different kind.
    kind: Io.File.Kind,
};

/// The entries of a folder, in the order of their paths.
pub const Listing = struct {
    /// Owns `entries` and their paths.
    arena: std.heap.ArenaAllocator,
    /// The files and folders.
    entries: []const Entry,

    /// Frees the listing.
    ///
    /// ```zig
    /// defer listing.deinit();
    /// ```
    pub fn deinit(
        /// The listing.
        listing: *Listing,
    ) void {
        listing.arena.deinit();
        listing.* = undefined;
    }
};

/// How `list` reads a folder.
pub const ListOptions = struct {
    /// Also list what is in the folders, to all depths. A link is not followed.
    recursive: bool = false,
    /// Names to leave out, together with what is in them.
    skip: []const []const u8 = &.{},
    /// The most entries. More give `error.TooManyEntries`.
    entries_max: usize = 10_000,
    /// Leave out a folder that this user cannot read, and do not fail.
    skip_unreadable: bool = false,
};

/// Why a folder cannot be listed.
pub const ListError = Allocator.Error || Io.Dir.OpenError || Io.Dir.Iterator.Error || error{
    /// There are more entries than `entries_max`.
    TooManyEntries,
};

/// Adds the entries of the folder at `root` to `out`. `arena` owns the paths.
pub fn scan(
    /// Owns the paths and the list.
    arena: Allocator,
    /// Does the reads.
    io: Io,
    /// Where `root` starts.
    dir: Io.Dir,
    /// The folder to read.
    root: []const u8,
    /// What to list.
    options: ListOptions,
    /// Gets the entries, in no fixed order, but each folder before its contents.
    out: *std.ArrayList(Entry),
) ListError!void {
    var folders: std.ArrayList([]const u8) = .empty;
    try folders.append(arena, "");

    // Each folder is an entry, so `entries_max` also limits this list.
    var index: usize = 0;
    while (index < folders.items.len) : (index += 1) {
        const folder = folders.items[index];
        const path = try join(arena, root, folder);
        var open = dir.openDir(io, path, .{ .iterate = true }) catch |err| switch (err) {
            error.AccessDenied, error.PermissionDenied, error.FileNotFound => |other| {
                if (folder.len > 0 and options.skip_unreadable) continue;
                return other;
            },
            // lint:allow switch_else: each other error goes to the caller.
            else => |other| return other,
        };
        defer open.close(io);

        var entries = open.iterate();
        while (try entries.next(io)) |entry| {
            if (isOneOf(entry.name, options.skip)) continue;
            if (out.items.len >= options.entries_max) return error.TooManyEntries;
            const name = try join(arena, folder, try arena.dupe(u8, entry.name));
            try out.append(arena, .{ .path = name, .kind = entry.kind });
            if (options.recursive and entry.kind == .directory) try folders.append(arena, name);
        }
    }
}

/// Reads a folder into a new listing.
pub fn list(
    /// Owns the listing.
    gpa: Allocator,
    /// Does the reads.
    io: Io,
    /// Where `root` starts.
    dir: Io.Dir,
    /// The folder to read.
    root: []const u8,
    /// What to list.
    options: ListOptions,
) ListError!Listing {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    errdefer arena.deinit();
    var entries: std.ArrayList(Entry) = .empty;
    try scan(arena.allocator(), io, dir, root, options, &entries);
    std.mem.sort(Entry, entries.items, {}, isBefore);

    return .{ .arena = arena, .entries = entries.items };
}

/// Why a file or a folder cannot be copied.
pub const CopyError = ListError || Io.Dir.CopyFileError || Io.Dir.CreateDirPathError ||
    Io.Dir.StatFileError || Io.Dir.ReadLinkError || Io.Dir.SymLinkError ||
    Io.Dir.DeleteFileError || Io.Dir.RealPathFileAllocError || error{
    /// The destination is the source, or is in it.
    CopyIntoSelf,
};

/// Copies a file, or a folder with all that is in it. A file at the destination
/// is replaced, and a folder there gets the new files beside its own.
pub fn copyTree(
    /// For the list of the files.
    gpa: Allocator,
    /// Does the copies.
    io: Io,
    /// Where the paths start.
    dir: Io.Dir,
    /// The source.
    from: []const u8,
    /// The new path.
    to: []const u8,
) CopyError!void {
    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const base = try dir.realPathFileAlloc(io, ".", arena);
    const source = try std.fs.path.resolve(arena, &.{ base, from });
    const target = try std.fs.path.resolve(arena, &.{ base, to });
    if (isWithin(source, target)) return error.CopyIntoSelf;

    const stat = try dir.statFile(io, from, .{});
    if (stat.kind != .directory) return dir.copyFile(from, dir, to, io, .{ .make_path = true });

    try dir.createDirPath(io, to);
    var entries: std.ArrayList(Entry) = .empty;
    const options: ListOptions = .{ .recursive = true, .entries_max = copy_entries_max };
    try scan(arena, io, dir, from, options, &entries);
    for (entries.items) |entry| {
        const old = try join(arena, from, entry.path);
        const new = try join(arena, to, entry.path);
        switch (entry.kind) {
            .directory => try dir.createDirPath(io, new),
            .sym_link => try copyLink(io, dir, old, new),
            // lint:allow switch_else: each other kind is copied as a file.
            else => try dir.copyFile(old, dir, new, io, .{}),
        }
    }
}

fn copyLink(io: Io, dir: Io.Dir, from: []const u8, to: []const u8) CopyError!void {
    var buffer: [Io.Dir.max_path_bytes]u8 = undefined;
    const len = try dir.readLink(io, from, &buffer);
    dir.deleteFile(io, to) catch |err| switch (err) {
        error.FileNotFound => {},
        // lint:allow switch_else: each other error goes to the caller.
        else => |other| return other,
    };
    try dir.symLink(io, buffer[0..len], to, .{});
}

/// Tells if `path` is `folder` or a path in it. Both must be in the same form.
pub fn isWithin(
    /// The folder.
    folder: []const u8,
    /// The path to look for.
    path: []const u8,
) bool {
    if (!std.mem.startsWith(u8, path, folder)) return false;
    if (path.len == folder.len) return true;

    // The root ends with a separator.
    return std.fs.path.isSep(path[folder.len]) or
        (folder.len > 0 and std.fs.path.isSep(folder[folder.len - 1]));
}

/// Tells if `folder` must not be removed: it is a root, or it holds one of
/// `kept`. It reads no file, so a test can give it any path.
pub fn isProtected(
    /// A full path, with no links in it.
    folder: []const u8,
    /// Full paths that must stay.
    kept: []const []const u8,
) bool {
    // A root has no parent.
    if (std.fs.path.dirname(folder) == null) return true;
    for (kept) |path| {
        if (isWithin(folder, path)) return true;
    }

    return false;
}

/// Puts two parts together. An empty part adds nothing.
pub fn join(
    /// Owns the result, when there are two parts.
    arena: Allocator,
    /// The first part.
    first: []const u8,
    /// The second part.
    second: []const u8,
) Allocator.Error![]const u8 {
    if (first.len == 0) return second;
    if (second.len == 0) return first;
    const between = if (std.fs.path.isSep(first[first.len - 1])) "" else std.fs.path.sep_str;

    return std.mem.concat(arena, u8, &.{ first, between, second });
}

fn isOneOf(name: []const u8, names: []const []const u8) bool {
    for (names) |other| {
        if (std.mem.eql(u8, name, other)) return true;
    }

    return false;
}

fn isBefore(_: void, left: Entry, right: Entry) bool {
    return std.mem.lessThan(u8, left.path, right.path);
}
