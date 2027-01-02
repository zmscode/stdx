//! Test helpers that `std.testing` does not have.
//!
//! The overview of the module is in `docs/testing.md`, beside this file.
//!
//! Call these from a test only. `check` and `expectFile` use
//! `std.testing.allocator`, and `GuardAllocator` replaces it.
//!
//! ```zig
//! // A test on random inputs: a list, reversed twice, is the same list.
//! test "reverse twice" {
//!     try stdx.testing.check({}, struct {
//!         fn run(_: void, gen: *stdx.testing.Gen) !void {
//!             var buffer: [16]u8 = undefined;
//!             const items = gen.slice(u8, &buffer);
//!             var copy = buffer;
//!             std.mem.reverse(u8, copy[0..items.len]);
//!             std.mem.reverse(u8, copy[0..items.len]);
//!             try std.testing.expectEqualSlices(u8, items, copy[0..items.len]);
//!         }
//!     }.run, .{});
//! }
//! ```

const std = @import("std");
const Io = std.Io;
const zon = @import("../zon/zon.zig");
const check_file = @import("check.zig");

/// An allocator that stops the program at a use of freed memory.
pub const GuardAllocator = @import("GuardAllocator.zig");

// docs:context var text: []const u8 = undefined;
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
/// ```zig
/// fn fuzzParser(_: void, smith: *std.testing.Smith) !void {
///     var buffer: [64]u8 = undefined;
///     const text = buffer[0..smith.slice(&buffer)]; // "a=1", then "b="
///     try std.testing.expect(text.len <= buffer.len); // run the code under test here
/// }
///
/// test "fuzz the parser" {
///     try std.testing.fuzz({}, fuzzParser, .{ .corpus = stdx.testing.corpus(&.{ "a=1", "b=" }) });
/// }
/// ```
///
/// An entry that is longer than the buffer of `slice` reaches the test empty.
///
/// Returns the entries with their lengths. They are made at compile time, so the
/// program does not free them.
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

/// The limit of a snapshot file, in bytes. `expectFile` gives
/// `error.StreamTooLong` for a file of this size or larger.
pub const snapshot_size_max = 16 * 1024 * 1024;

/// The errors of `expectFile`. A caller can handle `error.FileNotFound`,
/// `error.StreamTooLong` and `error.OutOfMemory` from the read of the file. With
/// `-Dsnapshot_update`, the errors are those of `stdx.zon.WriteError`.
///
/// ```zig
/// const result: stdx.testing.SnapshotError!void =
///     stdx.testing.expectFile(std.testing.io, .cwd(), "src/snapshots/help.txt", text);
/// result catch |err| std.log.warn("the snapshot check failed: {t}", .{err});
/// ```
pub const SnapshotError = error{
    /// The file does not have the expected text.
    TestExpectedEqual,
} || Io.Dir.ReadFileAllocError || zon.WriteError;

/// True with the build option `-Dsnapshot_update`.
const snapshot_update = @import("build_options").snapshot_update;

/// Compares `actual` with the text of a file. With `-Dsnapshot_update`, it writes
/// the file, and makes its directories, and the test passes.
///
/// The call blocks while it reads or writes the file.
///
/// ```zig
/// // The help text of a program must not change by accident.
/// try stdx.testing.expectFile(std.testing.io, .cwd(), "src/snapshots/help.txt", text);
/// ```
///
/// Errors:
/// - `error.FileNotFound`: the file does not exist.
/// - `error.TestExpectedEqual`: the texts differ. Both texts are printed.
/// - `error.StreamTooLong`: the file has `snapshot_size_max` bytes or more.
/// - `error.OutOfMemory`: no memory to read the file.
/// - The other errors of `SnapshotError`, from the read or the write.
pub fn expectFile(
    /// Reads and writes the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the snapshot file.
    path: []const u8,
    /// The text that the code made.
    actual: []const u8,
) SnapshotError!void {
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

/// Returns the text of the file. The caller frees it with `std.testing.allocator`.
fn readSnapshot(
    /// Reads the file.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The path of the file.
    path: []const u8,
) Io.Dir.ReadFileAllocError![]u8 {
    return dir.readFileAlloc(io, path, std.testing.allocator, .limited(snapshot_size_max));
}
