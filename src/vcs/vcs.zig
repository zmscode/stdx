//! Reads the commits of a git or jj repository, and copies the files of one
//! commit. The overview is in `docs/vcs.md`, beside this file.
//!
//! It runs the `git` and `jj` programs, and it prints nothing.
//!
//! ```zig
//! var arena: std.heap.ArenaAllocator = .init(gpa);
//! defer arena.deinit();
//! const repository = try stdx.vcs.Repository.open(arena.allocator(), io, ".");
//! for (try repository.log(arena.allocator(), io, 20)) |commit| {
//!     std.log.info("{s} {s}", .{ commit.short_id, commit.subject });
//! }
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const os = @import("../os/os.zig");

// docs:context var args: []const []const u8 = undefined;
// docs:context var repository: Repository = undefined;

/// The program that manages a repository.
///
/// ```zig
/// const parent = switch (repository.kind) {
///     .git => "HEAD~1",
///     .jj => "@-",
/// };
/// ```
pub const Kind = enum {
    /// git: the repository has `.git` and no `.jj`.
    git,
    /// jj: the repository has `.jj`.
    jj,
};

/// One commit.
///
/// ```zig
/// for (try repository.log(arena, io, 10)) |commit| {
///     std.log.info("{s} {s}", .{ commit.change_id orelse commit.short_id, commit.subject });
/// }
/// ```
pub const Commit = struct {
    /// The full id of the git commit, in hexadecimal.
    id: []const u8,
    /// The short form of `id`.
    short_id: []const u8,
    /// The short change id of jj, or null in a git repository. It stays the same
    /// when jj rewrites the commit.
    change_id: ?[]const u8,
    /// When the commit was made (the committer time), on the real clock.
    time: Io.Timestamp,
    /// The title of the message. It can be empty. In git it is the first paragraph
    /// as one line. In jj it is the first line.
    subject: []const u8,
};

/// The errors of the functions of `Repository`.
pub const Error = os.RunError || Io.Dir.RealPathFileAllocError || Io.Dir.CreateDirPathError ||
    Io.Dir.OpenError || Io.Dir.WriteFileError || Io.Dir.Iterator.Error || std.process.Child.WaitError ||
    error{
        /// No folder from the path to the root has `.jj` or `.git`.
        NotARepository,
        /// `git` or `jj` failed.
        ToolFailed,
        /// `git` or `jj` wrote text that has a different form.
        BadOutput,
        /// The text names no commit.
        UnknownRevision,
        /// The text names more than one commit.
        AmbiguousRevision,
        /// The folder for a copy has files already.
        DestinationNotEmpty,
        /// The files of the commit could not be written.
        CopyFailed,
    };

/// The form of the `git log` output: the fields of a commit, each ended by a zero.
const git_format = "--format=%H%x00%h%x00%ct%x00%s";

/// The same fields in the template language of jj, with the change id.
const jj_template =
    \\commit_id ++ "\0" ++ commit_id.short() ++ "\0" ++ committer.timestamp().format("%s")
    \\++ "\0" ++ description.first_line() ++ "\0" ++ change_id.short() ++ "\0"
;

/// A repository on this computer. Its text is in the arena that `open` got.
///
/// ```zig
/// const repository = try stdx.vcs.Repository.open(arena, io, ".");
/// const head = try repository.resolve(arena, io, if (repository.kind == .jj) "@-" else "HEAD");
/// ```
pub const Repository = struct {
    /// A folder `.jj` gives `.jj`, also when `.git` is beside it.
    kind: Kind,
    /// The folder that has `.jj` or `.git`, as an absolute path.
    root: []const u8,
    /// The folder with the git data, as an absolute path.
    git_dir: []const u8,

    /// Finds the repository that has `path`.
    ///
    /// ```zig
    /// const repository = try stdx.vcs.Repository.open(arena, io, ".");
    /// ```
    ///
    /// Returns the repository.
    ///
    /// Errors:
    /// - `error.NotARepository`: no repository has the folder.
    /// - `error.FileNotFound`: the folder, `git` or `jj` does not exist.
    /// - `error.ToolFailed`: `git` or `jj` cannot read the repository.
    pub fn open(
        /// An arena, which keeps the text of the repository.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// A folder in the repository, or its root.
        path: []const u8,
    ) Error!Repository {
        var folder: []const u8 = try Io.Dir.cwd().realPathFileAlloc(io, path, arena);
        // The folder and then each of its parents. The root has no parent.
        var next: ?[]const u8 = folder;
        const kind: Kind = while (next) |current| : (next = std.fs.path.dirname(current)) {
            folder = current;
            if (try has(arena, io, current, ".jj")) break .jj;
            if (try has(arena, io, current, ".git")) break .git;
        } else return error.NotARepository;
        const argv: []const []const u8 = switch (kind) {
            .git => &.{ "git", "-C", folder, "rev-parse", "--absolute-git-dir" },
            .jj => &.{ "jj", "--ignore-working-copy", "-R", folder, "git", "root" },
        };
        const git_dir = std.mem.trimEnd(u8, try output(arena, io, argv), "\r\n");

        return .{ .kind = kind, .root = folder, .git_dir = git_dir };
    }

    /// Lists the newest commits: from `HEAD` in git, and from `@` in jj.
    ///
    /// In jj, the first commit is the working copy. jj takes a snapshot of the
    /// working copy first, as for each jj command.
    ///
    /// ```zig
    /// const commits = try repository.log(arena, io, 50);
    /// ```
    ///
    /// Returns at most `limit` commits. The list is empty for a git repository
    /// with no commit. The arena keeps the list and its text.
    ///
    /// Errors:
    /// - `error.ToolFailed` and `error.BadOutput`: `git` or `jj` failed.
    pub fn log(
        /// The repository.
        repository: Repository,
        /// An arena.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// The most commits.
        limit: u32,
    ) Error![]Commit {
        const count = try std.fmt.allocPrint(arena, "{d}", .{limit});
        switch (repository.kind) {
            .git => {
                const head = try repository.gitCommitId(arena, io, "HEAD") orelse return &.{};

                return repository.gitLog(arena, io, count, head);
            },
            .jj => return repository.jjLog(arena, io, count, "::@ ~ root()"),
        }
    }

    /// Finds the one commit that a user names.
    ///
    /// The text is a revision of git, such as `HEAD~2`, a branch or a short id. In
    /// a jj repository it is a revset, such as `@-`, a change id or a bookmark.
    ///
    /// ```zig
    /// const commit = try repository.resolve(arena, io, args[1]);
    /// ```
    ///
    /// Returns the commit. The arena keeps its text.
    ///
    /// Errors:
    /// - `error.UnknownRevision`: the text names no commit, or is not correct.
    /// - `error.AmbiguousRevision`: a jj revset names more than one commit.
    pub fn resolve(
        /// The repository.
        repository: Repository,
        /// An arena.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// The text of the user. All values are permitted.
        revision: []const u8,
    ) Error!Commit {
        // A program argument cannot hold a zero.
        if (revision.len == 0 or std.mem.findScalar(u8, revision, 0) != null) {
            return error.UnknownRevision;
        }
        const found = switch (repository.kind) {
            .git => found: {
                const id = try repository.gitCommitId(arena, io, revision) orelse
                    return error.UnknownRevision;
                break :found try repository.gitLog(arena, io, "1", id);
            },
            .jj => found: {
                // The parentheses also keep a "-" at the start from being a flag.
                const revset = try std.fmt.allocPrint(arena, "({s}) ~ root()", .{revision});
                break :found repository.jjLog(arena, io, "2", revset) catch |err| switch (err) {
                    error.ToolFailed => return error.UnknownRevision,
                    // lint:allow switch_else: every other error goes to the caller
                    else => |other| return other,
                };
            },
        };
        if (found.len == 0) return error.UnknownRevision;
        if (found.len > 1) return error.AmbiguousRevision;

        return found[0];
    }

    /// Writes the files of one commit into a folder. It changes no branch, worktree
    /// or jj workspace.
    ///
    /// It uses `git archive`, but it ignores the `export-ignore` and `export-subst`
    /// attributes, so that no file is missing. Submodules are empty folders. Line
    /// end attributes still apply, such as `eol=crlf`. During the copy, a
    /// temporary folder is beside `destination`. When the copy fails, the folder
    /// can have a part of the files.
    ///
    /// ```zig
    /// const old = try repository.resolve(arena, io, "HEAD~1");
    /// try repository.copyFiles(arena, io, old.id, ".zig-cache/bench/old");
    /// ```
    ///
    /// Errors:
    /// - `error.UnknownRevision`: `id` is not the id of a commit.
    /// - `error.DestinationNotEmpty`: the folder has files.
    /// - `error.ToolFailed`: `git` failed.
    /// - `error.CopyFailed`: a file could not be written.
    pub fn copyFiles(
        /// The repository.
        repository: Repository,
        /// An arena.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// A `Commit.id`.
        id: []const u8,
        /// The folder to write. It is made when it does not exist.
        destination: []const u8,
    ) Error!void {
        for (id) |character| {
            if (!std.ascii.isHex(character)) return error.UnknownRevision;
        }
        if (id.len < 4 or try repository.gitCommitId(arena, io, id) == null) {
            return error.UnknownRevision;
        }

        var folder = try Io.Dir.cwd().createDirPathOpen(io, destination, .{
            .open_options = .{ .iterate = true },
        });
        defer folder.close(io);
        var entries = folder.iterate();
        if (try entries.next(io) != null) return error.DestinationNotEmpty;

        var random: u64 = undefined;
        io.random(std.mem.asBytes(&random));
        const path = std.mem.trimEnd(u8, destination, "/");
        const borrower = try std.fmt.allocPrint(arena, "{s}.stdx-{x}", .{ path, random });
        defer Io.Dir.cwd().deleteTree(io, borrower) catch {}; // A leftover does no harm.
        try repository.makeBorrower(arena, io, borrower);
        try extractArchive(arena, io, borrower, id, folder);
    }

    /// Makes an empty git repository that reads the objects of this one. Its
    /// attributes come before those of the files, and this repository stays as
    /// it is.
    fn makeBorrower(
        /// The repository to borrow from.
        repository: Repository,
        /// An arena.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// The folder of the new git repository.
        path: []const u8,
    ) Error!void {
        const format = try repository.gitOutput(arena, io, &.{ "rev-parse", "--show-object-format" });
        const objects = try repository.gitOutput(arena, io, &.{
            "rev-parse", "--path-format=absolute", "--git-path", "objects",
        });
        const object_format = try std.fmt.allocPrint(arena, "--object-format={s}", .{
            std.mem.trimEnd(u8, format, "\r\n"),
        });
        _ = try output(arena, io, &.{ "git", "init", "--quiet", "--bare", "--template=", object_format, path });

        var folder = try Io.Dir.cwd().openDir(io, path, .{});
        defer folder.close(io);
        try folder.createDirPath(io, "info");
        try folder.createDirPath(io, "objects/info");
        try folder.writeFile(io, .{ .sub_path = "objects/info/alternates", .data = objects });
        try folder.writeFile(io, .{
            .sub_path = "info/attributes",
            .data = "* !export-ignore !export-subst\n",
        });
    }

    /// Returns the full id of the commit that git finds for a text, or null.
    fn gitCommitId(
        /// The repository.
        repository: Repository,
        /// An arena, which keeps the id.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// A revision of git. It holds no zero byte.
        revision: []const u8,
    ) Error!?[]const u8 {
        const commit = try std.fmt.allocPrint(arena, "{s}^{{commit}}", .{revision});
        const text = repository.gitOutput(arena, io, &.{
            "rev-parse", "--verify", "--quiet", "--end-of-options", commit,
        }) catch |err| switch (err) {
            error.ToolFailed => return null,
            // lint:allow switch_else: every other error goes to the caller
            else => |other| return other,
        };

        return std.mem.trimEnd(u8, text, "\r\n");
    }

    /// Runs git on the git data of the repository, and returns its standard output.
    fn gitOutput(
        /// The repository.
        repository: Repository,
        /// An arena, which keeps the output.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// The arguments after `--git-dir`.
        rest: []const []const u8,
    ) Error![]u8 {
        const start: []const []const u8 = &.{ "git", "--git-dir", repository.git_dir };

        return output(arena, io, try std.mem.concat(arena, []const u8, &.{ start, rest }));
    }

    /// Lists commits with `git log`.
    fn gitLog(
        /// The repository.
        repository: Repository,
        /// An arena, which keeps the commits.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// The most commits, as decimal text.
        count: []const u8,
        /// The full id of the commit to start from.
        from: []const u8,
    ) Error![]Commit {
        const text = try repository.gitOutput(arena, io, &.{
            "log", "-z", "--no-show-signature", "--max-count", count, git_format, from, "--",
        });

        return parse(arena, text, .git);
    }

    /// Lists commits with `jj log`.
    fn jjLog(
        /// The repository.
        repository: Repository,
        /// An arena, which keeps the commits.
        arena: Allocator,
        /// The system interface.
        io: Io,
        /// The most commits, as decimal text.
        count: []const u8,
        /// The commits to list, as a revset of jj.
        revset: []const u8,
    ) Error![]Commit {
        const text = try output(arena, io, &.{
            "jj",        "--no-pager",  "--color=never", "-R",  repository.root,
            "log",       "--no-graph",  "--limit",       count, "--template",
            jj_template, "--revisions", revset,
        });

        return parse(arena, text, .jj);
    }
};

/// Whether `folder` has an entry with this name.
fn has(
    /// Holds the path.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// The folder to look in.
    folder: []const u8,
    /// The name of the entry.
    name: []const u8,
) Error!bool {
    const path = try std.fs.path.join(arena, &.{ folder, name });
    Io.Dir.cwd().access(io, path, .{}) catch return false;

    return true;
}

/// Runs a program, and returns its standard output.
fn output(
    /// Keeps the output.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// The program and its arguments.
    argv: []const []const u8,
) Error![]u8 {
    const result = try os.run(arena, io, argv, .{});
    if (!result.ok()) return error.ToolFailed;

    return result.stdout;
}

/// Reads the fields of each commit, each ended by a zero. git also puts a zero
/// after each commit with `-z`, which its format does not have.
fn parse(
    /// Keeps the list.
    arena: Allocator,
    /// The output of git or jj. The commits point into it.
    text: []const u8,
    /// jj has one more field for each commit, the change id.
    kind: Kind,
) Error![]Commit {
    var commits: std.ArrayList(Commit) = .empty;
    var fields = std.mem.splitScalar(u8, text, 0);
    // Each turn takes at least one field of the text.
    while (fields.next()) |id| {
        if (id.len == 0 and fields.peek() == null) break;
        const short_id = fields.next() orelse return error.BadOutput;
        const seconds_text = fields.next() orelse return error.BadOutput;
        const seconds = std.fmt.parseInt(i64, seconds_text, 10) catch return error.BadOutput;
        const subject = fields.next() orelse return error.BadOutput;
        try commits.append(arena, .{
            .id = id,
            .short_id = short_id,
            .change_id = switch (kind) {
                .git => null,
                .jj => fields.next() orelse return error.BadOutput,
            },
            .time = .fromNanoseconds(@as(i96, seconds) * std.time.ns_per_s),
            .subject = subject,
        });
    }

    return commits.toOwnedSlice(arena);
}

/// Unpacks the output of `git archive` into a folder, as it comes, so that a
/// large repository needs no large memory.
fn extractArchive(
    /// An arena.
    arena: Allocator,
    /// The system interface.
    io: Io,
    /// The git data that has the commit.
    git_dir: []const u8,
    /// The id of the commit, in hexadecimal.
    id: []const u8,
    /// Gets the files.
    folder: Io.Dir,
) Error!void {
    var child = try std.process.spawn(io, .{
        .argv = try arena.dupe([]const u8, &.{
            "git",                 "--git-dir", git_dir,       "-c",
            "core.autocrlf=false", "-c",        "core.eol=lf", "archive",
            "--format=tar",        id,
        }),
        .stdin = .ignore,
        .stdout = .pipe,
        .stderr = .ignore,
    });
    defer child.kill(io);

    var buffer: [16 * 1024]u8 = undefined;
    var reader = child.stdout.?.readerStreaming(io, &buffer);
    std.tar.extract(io, folder, &reader.interface, .{}) catch return error.CopyFailed;
    // The archive ends with blocks that the extraction does not read.
    _ = reader.interface.discardRemaining() catch return error.CopyFailed;
    const term = try child.wait(io);
    if (!term.success()) return error.ToolFailed;
}
