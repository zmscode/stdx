//! Assertions with a message, checked in every build mode.
//!
//! The checks stay on in ReleaseFast and ReleaseSmall, unlike
//! `std.debug.assert`. The overview of the module is in `docs/debug.md`, beside this
//! file.
//!
//! ```zig
//! // A program without workers is a bug, so stop with a message that shows it.
//! const worker_count: u32 = 4;
//! stdx.debug.assert(worker_count > 0, "no workers: {d}", .{worker_count});
//! ```

const std = @import("std");

/// Panics with your message when `ok` is `false`.
///
/// ```zig
/// // Check a fact that only a bug can break. It stays on in a release build.
/// const page_count: u32 = 4;
/// stdx.debug.assert(page_count > 0, "expected pages, got {d}", .{page_count});
/// ```
///
/// It checks in every build mode. At compile time, a `false` condition stops the
/// build with the message. `args` is a tuple with the values for `message`. The
/// program computes them also when `ok` is `true`.
pub noinline fn assert(
    /// The fact that must be true.
    ok: bool,
    /// A `std.fmt` format for the message. A panic cuts a message after 4,096
    /// bytes.
    comptime message: []const u8,
    /// The values for `message`, as a tuple such as `.{page_count}`.
    args: anytype,
) void {
    if (!ok) {
        @branchHint(.cold);
        fail(@returnAddress(), message, args);
    }
}

/// Panics when `ok` is `false`, for a fact that only a bug in the library can
/// break.
///
/// ```zig
/// // The index comes from the code, not from the caller.
/// const item_count: usize = 3;
/// const index = item_count - 1;
/// stdx.debug.internalAssert(index < item_count, "index {d} is past the end", .{index});
/// ```
///
/// The message starts with `internal error: `, so a report shows that the library
/// has the bug. In all other ways it is as `assert`.
pub noinline fn internalAssert(
    /// The fact that must be true.
    ok: bool,
    /// A `std.fmt` format for the message, without the prefix.
    comptime message: []const u8,
    /// The values for `message`, as a tuple.
    args: anytype,
) void {
    if (!ok) {
        @branchHint(.cold);
        fail(@returnAddress(), "internal error: " ++ message, args);
    }
}

/// Checks the input of a caller, with the place in the code as the message.
///
/// ```zig
/// // A function of a library rejects an argument that the caller gave.
/// const row_count: usize = 3;
/// stdx.debug.guard(row_count > 0, @src());
/// ```
///
/// When `ok` is `false`, it panics in every build mode. The message is
/// `invalid input at <file>:<line> in <function>`, also in a build without debug
/// info.
pub noinline fn guard(
    /// `false` when the input is wrong.
    ok: bool,
    /// The place of the check. Give `@src()`.
    src: std.builtin.SourceLocation,
) void {
    if (!ok) {
        @branchHint(.cold);
        fail(@returnAddress(), "invalid input at {s}:{d} in {s}", .{ src.file, src.line, src.fn_name });
    }
}

/// Stops the build when a fact that must be known at compile time is false.
///
/// ```zig
/// // A hash table needs a size that is a power of two.
/// const table_size = 64;
/// stdx.debug.assertComptime(std.math.isPowerOfTwo(table_size), "size {d}", .{table_size});
/// ```
///
/// The compile error shows `message`, with the values of the tuple `args` in it.
pub fn assertComptime(
    /// The fact that must be true.
    comptime ok: bool,
    /// A `std.fmt` format for the message.
    comptime message: []const u8,
    /// The values for `message`, as a tuple.
    comptime args: anytype,
) void {
    if (!ok) @compileError(std.fmt.comptimePrint(message, args));
}

/// Stops the program with a message. It is `std.debug.panic`.
///
/// ```zig
/// // A state that the program cannot continue from.
/// const state: u8 = 2;
/// if (state > 3) stdx.debug.panic("unknown state {d}", .{state});
/// ```
///
/// It writes a stack trace when the binary has debug info. A ReleaseSmall build
/// has none by default.
pub const panic = std.debug.panic;

/// Stops the program for a failure that is not a bug, such as a bad config.
///
/// ```zig
/// // Stop a command when its argument is wrong.
/// const port: u32 = 8080;
/// if (port > 65535) stdx.debug.fatal("port {d} is too large", .{port});
/// ```
///
/// It logs the message with `std.log.err` and exits with status 1, without a
/// stack trace. It is `std.process.fatal`.
pub const fatal = std.process.fatal;

/// Panics with `message` and the values of the tuple `args`. At compile time, it
/// stops the build instead.
fn fail(
    /// The address in the caller, where the stack trace starts.
    return_address: usize,
    /// A `std.fmt` format for the message.
    comptime message: []const u8,
    /// The values for `message`.
    args: anytype,
) noreturn {
    if (@inComptime()) @compileError(std.fmt.comptimePrint(message, args));
    std.debug.panicExtra(return_address, message, args);
}
