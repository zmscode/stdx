//! The memory that a process uses now, for the limit of `run`.
//!
//! The resident size does not count compressed or swapped pages. Thus this uses
//! the physical footprint on macOS, and `VmRSS` plus `VmSwap` on Linux.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

// docs:context var pid: std.posix.pid_t = undefined;

/// `struct rusage_info_v2` of macOS. This file reads only `phys_footprint`.
const RusageInfo = extern struct {
    uuid: [16]u8,
    user_time: u64,
    system_time: u64,
    pkg_idle_wkups: u64,
    interrupt_wkups: u64,
    pageins: u64,
    wired_size: u64,
    resident_size: u64,
    phys_footprint: u64,
    rest: [10]u64,
};

/// The number that tells `proc_pid_rusage` to fill a `RusageInfo`.
const rusage_info_v2 = 2;
/// The call of macOS that gives the resource use of a process.
///
/// Returns 0 on success.
extern "c" fn proc_pid_rusage(
    /// The process to look at.
    pid: std.posix.pid_t,
    /// The version of the structure, `rusage_info_v2`.
    flavor: c_int,
    /// Gets the numbers.
    buffer: *RusageInfo,
) c_int;

/// The memory of process `pid` in bytes, or 0 when the system gives no number,
/// for example after the process ended.
///
/// ```zig
/// // Compare the memory of a program that runs with a limit.
/// const is_too_large = footprint(io, pid) > 256 * 1024 * 1024;
/// ```
///
/// It counts only this process, and not its children.
pub fn footprint(
    /// Reads the file in `/proc` on Linux. macOS does not use it.
    io: Io,
    /// The process to look at.
    pid: std.posix.pid_t,
) u64 {
    if (comptime builtin.os.tag.isDarwin()) {
        var info: RusageInfo = undefined;
        if (proc_pid_rusage(pid, rusage_info_v2, &info) != 0) return 0;

        return info.phys_footprint;
    }

    var path_buffer: [32]u8 = undefined;
    // The buffer holds the longest process number.
    const path = std.fmt.bufPrint(&path_buffer, "/proc/{d}/status", .{pid}) catch unreachable;
    var status_buffer: [4096]u8 = undefined;
    // A process that ended has no file.
    const status = Io.Dir.cwd().readFile(io, path, &status_buffer) catch return 0;

    return (kibibytes(status, "VmRSS:") + kibibytes(status, "VmSwap:")) * 1024;
}

/// The number of the line of `/proc/<pid>/status` that starts with `name`.
///
/// Returns the number in KiB, or 0 when there is no such line or no number.
fn kibibytes(
    /// The text of the file.
    status: []const u8,
    /// The label of the line, with its colon.
    name: []const u8,
) u64 {
    const at = std.mem.find(u8, status, name) orelse return 0;
    var words = std.mem.tokenizeAny(u8, status[at + name.len ..], " \t\n");
    const number = words.next() orelse return 0;

    return std.fmt.parseInt(u64, number, 10) catch 0;
}
