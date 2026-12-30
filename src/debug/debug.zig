//! Assertions with a message. Unlike `std.debug.assert`, they are checked in
//! every build mode, ReleaseFast and ReleaseSmall included.
//!
//! The checks are `noinline`, so that a stack trace starts at the line that
//! failed. That costs a call on each check: measure before use in a hot loop.

const std = @import("std");

/// Panics with the message. At compile time, the message is a compile error.
pub noinline fn assert(ok: bool, comptime message: []const u8, args: anytype) void {
    if (!ok) {
        @branchHint(.cold);
        fail(@returnAddress(), message, args);
    }
}

/// For a failure that only a bug in this library can cause.
pub noinline fn internalAssert(ok: bool, comptime message: []const u8, args: anytype) void {
    if (!ok) {
        @branchHint(.cold);
        fail(@returnAddress(), "internal error: " ++ message, args);
    }
}

/// A check of the caller's input with no message to write. Pass `@src()`: the
/// location is then in the message, also in a build without debug info.
pub noinline fn guard(ok: bool, src: std.builtin.SourceLocation) void {
    if (!ok) {
        @branchHint(.cold);
        fail(@returnAddress(), "invalid input at {s}:{d} in {s}", .{ src.file, src.line, src.fn_name });
    }
}

/// For a fact that must be known when the program is built.
pub fn assertComptime(
    comptime ok: bool,
    comptime message: []const u8,
    comptime args: anytype,
) void {
    if (!ok) @compileError(std.fmt.comptimePrint(message, args));
}

pub const panic = std.debug.panic;

/// For a failure that is not a bug, such as a bad config: prints the message
/// and exits with status 1, without a stack trace.
pub const fatal = std.process.fatal;

fn fail(return_address: usize, comptime message: []const u8, args: anytype) noreturn {
    if (@inComptime()) @compileError(std.fmt.comptimePrint(message, args));
    std.debug.panicExtra(return_address, message, args);
}
