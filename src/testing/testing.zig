//! Test helpers that `std.testing` does not have.
//!
//! Call these from a test only. `check` and `expectFile` use
//! `std.testing.allocator`, and `GuardAllocator` replaces it.

const std = @import("std");
const Io = std.Io;
const zon = @import("../zon/zon.zig");
const check_file = @import("check.zig");

/// An allocator that stops the program at a use of freed memory.
pub const GuardAllocator = @import("GuardAllocator.zig");
pub const check = check_file.check;
pub const CheckOptions = check_file.CheckOptions;
pub const Gen = check_file.Gen;

/// The corpus of a fuzz test whose first read is `Smith.slice`: each entry reaches
/// the test as you write it.
///
/// `std.testing.Smith` reads the first four bytes of an entry as a length. An entry
/// of plain text loses those bytes, and the test still passes. This adds the
/// length.
///
/// ```
/// try std.testing.fuzz({}, fuzzParser, .{ .corpus = stdx.testing.corpus(&.{ "a=1", "b=" }) });
///
/// fn fuzzParser(_: void, smith: *std.testing.Smith) !void {
///     var buffer: [64]u8 = undefined;
///     const text = buffer[0..smith.slice(&buffer)]; // "a=1", then "b="
/// }
/// ```
///
/// An entry that is longer than the buffer of `slice` reaches the test empty.
pub fn corpus(
    /// The bytes that the test is to read, one item for each run.
    comptime entries: []const []const u8,
) []const []const u8 {
    return comptime blk: {
        var result: [entries.len][]const u8 = undefined;
        for (entries, &result) |entry, *prefixed| {
            const len = std.mem.toBytes(std.mem.nativeToLittle(u32, @intCast(entry.len)));
            prefixed.* = &(len ++ entry[0..entry.len].*);
        }
        const final = result;
        break :blk &final;
    };
}

/// A larger snapshot file is `error.StreamTooLong`.
pub const snapshot_size_max = 16 * 1024 * 1024;

pub const SnapshotError = error{TestExpectedEqual} || Io.Dir.ReadFileAllocError || zon.WriteError;

const snapshot_update = @import("build_options").snapshot_update;

/// Compares `actual` with the text of a file. With `-Dsnapshot_update`, it writes
/// the file, and makes its directories, and the test passes.
///
/// A file that does not exist is `error.FileNotFound`. A difference is
/// `error.TestExpectedEqual`, and both texts are printed.
///
/// ```
/// try stdx.testing.expectFile(std.testing.io, .cwd(), "src/snapshots/help.txt", text);
/// ```
pub fn expectFile(io: Io, dir: Io.Dir, path: []const u8, actual: []const u8) SnapshotError!void {
    if (snapshot_update) return zon.writeBytes(io, dir, path, actual);

    const expected = readSnapshot(io, dir, path) catch |err| {
        // lint:allow debug_print: a test helper has no other place for a hint
        if (err == error.FileNotFound) std.debug.print(
            "no snapshot '{s}': run the test with -Dsnapshot_update\n",
            .{path},
        );

        return err;
    };
    defer std.testing.allocator.free(expected);

    try std.testing.expectEqualStrings(expected, actual);
}

fn readSnapshot(io: Io, dir: Io.Dir, path: []const u8) Io.Dir.ReadFileAllocError![]u8 {
    return dir.readFileAlloc(io, path, std.testing.allocator, .limited(snapshot_size_max));
}
