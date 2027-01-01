const std = @import("std");
const builtin = @import("builtin");
const vcs = @import("../vcs.zig");
const os = @import("../../os/os.zig");

const testing = std.testing;
const io = testing.io;
const is_supported = builtin.os.tag == .linux or builtin.os.tag.isDarwin();

/// A new folder with a repository, and an arena for its results.
const Fixture = struct {
    folder: testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    path: []const u8,

    fn init() !Fixture {
        if (comptime !is_supported) return error.SkipZigTest;

        var fixture: Fixture = .{
            .folder = testing.tmpDir(.{}),
            .arena = .init(testing.allocator),
            .path = "",
        };
        fixture.path = try std.fmt.allocPrint(
            fixture.arena.allocator(),
            ".zig-cache/tmp/{s}/repository",
            .{fixture.folder.sub_path},
        );
        try fixture.folder.dir.createDirPath(io, "repository");

        return fixture;
    }

    fn deinit(fixture: *Fixture) void {
        fixture.arena.deinit();
        fixture.folder.cleanup();
    }

    /// Runs a script in the repository. Skips the test without the programs.
    fn shell(fixture: *Fixture, script: []const u8) !void {
        const result = try os.run(fixture.arena.allocator(), io, &.{ "sh", "-ec", script }, .{
            .cwd = fixture.path,
        });
        // The shell gives 127 for a program that it cannot find.
        if (result.status == .exited and result.status.exited == 127) return error.SkipZigTest;
        if (!result.ok()) {
            std.log.warn("{s}", .{result.stderr});

            return error.ScriptFailed;
        }
    }

    fn read(fixture: *Fixture, name: []const u8) ![]u8 {
        const path = try std.fmt.allocPrint(fixture.arena.allocator(), "out/{s}", .{name});

        return fixture.folder.dir.readFileAlloc(io, path, fixture.arena.allocator(), .limited(1024));
    }

    fn destination(fixture: *Fixture) ![]const u8 {
        return std.fmt.allocPrint(fixture.arena.allocator(), ".zig-cache/tmp/{s}/out", .{
            fixture.folder.sub_path,
        });
    }
};

const git_setup =
    \\git init -q -b main
    \\git config user.name tester
    \\git config user.email tester@example.invalid
    \\git config commit.gpgsign false
    \\
;

test "git: the log, a revision and a copy" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.shell(git_setup);

    const empty = try vcs.Repository.open(arena, io, fixture.path);
    try testing.expectEqual(.git, empty.kind);
    try testing.expectEqual(0, (try empty.log(arena, io, 5)).len);

    try fixture.shell(
        \\mkdir tests
        \\echo one > file; echo hidden > tests/case; printf '#!/bin/sh\n' > run; chmod +x run
        \\ln -s file link; echo 'tests export-ignore' > .gitattributes
        \\git add . && git commit -q -m 'First: "quoted" subject' -m 'A body.'
        \\echo two > file; git commit -q -a -m second; echo dirty > file
    );
    const repository = try vcs.Repository.open(arena, io, fixture.path);
    const commits = try repository.log(arena, io, 5);
    try testing.expectEqual(2, commits.len);
    try testing.expectEqualStrings("second", commits[0].subject);
    try testing.expectEqualStrings("First: \"quoted\" subject", commits[1].subject);
    try testing.expectEqual(null, commits[0].change_id);
    try testing.expect(std.mem.startsWith(u8, commits[0].id, commits[0].short_id));
    try testing.expect(commits[0].time.nanoseconds > 0);
    try testing.expectEqual(1, (try repository.log(arena, io, 1)).len);

    const old = try repository.resolve(arena, io, "HEAD~1");
    try testing.expectEqualStrings(commits[1].id, old.id);
    for ([_][]const u8{ "nope", "--all", "", "HEAD~9", "HEAD:file" }) |text| {
        try testing.expectError(error.UnknownRevision, repository.resolve(arena, io, text));
    }

    const out = try fixture.destination();
    try repository.copyFiles(arena, io, old.id, out);
    try testing.expectEqualStrings("one\n", try fixture.read("file"));
    try testing.expectEqualStrings("one\n", try fixture.read("link"));
    try testing.expectEqualStrings("hidden\n", try fixture.read("tests/case"));
    const run = try fixture.folder.dir.statFile(io, "out/run", .{});
    try testing.expect(run.permissions.toMode() & 0o100 != 0);

    const again = repository.copyFiles(arena, io, old.id, out);
    try testing.expectError(error.DestinationNotEmpty, again);
    const option = repository.copyFiles(arena, io, "--all", out);
    try testing.expectError(error.UnknownRevision, option);
    // The working copy and the branch are as before, and no folder stays.
    try fixture.shell("[ \"$(cat file)\" = dirty ]; [ \"$(git branch --show-current)\" = main ]");
    try fixture.shell("[ \"$(ls .. | tr '\\n' ' ')\" = 'out repository ' ]");
}

test "jj: the log, a revision and a copy" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.shell(
        \\jj git init --colocate . 2>/dev/null
        \\jj config set --repo user.name tester
        \\jj config set --repo user.email tester@example.invalid
        \\jj config set --repo signing.behavior drop
        \\echo one > file; jj commit -m first 2>/dev/null
        \\echo two > file
    );

    // A folder in the repository is enough, and `.jj` wins over `.git`.
    try fixture.shell("mkdir -p below");
    const below = try std.fmt.allocPrint(arena, "{s}/below", .{fixture.path});
    const repository = try vcs.Repository.open(arena, io, below);
    try testing.expectEqual(.jj, repository.kind);
    const commits = try repository.log(arena, io, 5);
    try testing.expectEqual(2, commits.len);
    try testing.expectEqualStrings("", commits[0].subject);
    try testing.expectEqualStrings("first", commits[1].subject);
    try testing.expect(commits[1].change_id.?.len > 0);

    const first = try repository.resolve(arena, io, commits[1].change_id.?);
    try testing.expectEqualStrings(commits[1].id, first.id);
    try testing.expectError(error.AmbiguousRevision, repository.resolve(arena, io, "@ | @-"));
    for ([_][]const u8{ "nope", "root()", "((", "--help" }) |text| {
        try testing.expectError(error.UnknownRevision, repository.resolve(arena, io, text));
    }

    try repository.copyFiles(arena, io, first.id, try fixture.destination());
    try testing.expectEqualStrings("one\n", try fixture.read("file"));
    try fixture.shell("[ \"$(cat file)\" = two ]");
}

test "a folder that is in no repository" {
    if (comptime !is_supported) return error.SkipZigTest;

    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const result = vcs.Repository.open(arena.allocator(), io, "/");
    try testing.expectError(error.NotARepository, result);
}

test "jj without .git beside it" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const arena = fixture.arena.allocator();
    try fixture.shell("jj git init --no-colocate . 2>/dev/null; echo one > file");

    const repository = try vcs.Repository.open(arena, io, fixture.path);
    try testing.expectEqual(.jj, repository.kind);
    // The working copy is a commit, which jj makes at the next command.
    const working = try repository.resolve(arena, io, "@");
    try repository.copyFiles(arena, io, working.id, try fixture.destination());
    try testing.expectEqualStrings("one\n", try fixture.read("file"));
}
