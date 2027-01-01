//! The memory that a process uses now, for the limit of `run`.
//!
//! The resident size does not count compressed or swapped pages. Thus this uses
//! the physical footprint on macOS, and `VmRSS` plus `VmSwap` on Linux.

const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;

/// `struct rusage_info_v2` of macOS.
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

const rusage_info_v2 = 2;
extern "c" fn proc_pid_rusage(pid: std.posix.pid_t, flavor: c_int, buffer: *RusageInfo) c_int;

/// The memory of process `pid` in bytes, or 0 when the system gives no number,
/// for example after the process ended.
pub fn footprint(io: Io, pid: std.posix.pid_t) u64 {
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
fn kibibytes(status: []const u8, name: []const u8) u64 {
    const at = std.mem.find(u8, status, name) orelse return 0;
    var words = std.mem.tokenizeAny(u8, status[at + name.len ..], " \t\n");
    const number = words.next() orelse return 0;

    return std.fmt.parseInt(u64, number, 10) catch 0;
}
