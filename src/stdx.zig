//! Things that could be in `std`, but are not.

const std = @import("std");

pub const config = @import("config/config.zig");
pub const debug = @import("debug/debug.zig");
pub const flags = @import("flags/flags.zig");
pub const fmt = @import("fmt/fmt.zig");
pub const log = @import("log/log.zig");
pub const math = @import("math/math.zig");
pub const shell = @import("shell/shell.zig");
pub const simd = @import("simd/simd.zig");
pub const sort = @import("sort/sort.zig");
pub const mem = @import("mem/mem.zig");
pub const testing = @import("testing/testing.zig");
pub const time = @import("time/time.zig");
pub const Uuid = @import("uuid/Uuid.zig");
pub const zon = @import("zon/zon.zig");

test {
    std.testing.refAllDecls(@This());

    _ = @import("config/config_test.zig");
    _ = @import("debug/debug_test.zig");
    _ = @import("flags/flags_test.zig");
    _ = @import("fmt/fmt_test.zig");
    _ = @import("log/log_test.zig");
    _ = @import("math/math_test.zig");
    _ = @import("simd/simd_test.zig");
    _ = @import("log/throttle_test.zig");
    _ = @import("mem/mem_test.zig");
    _ = @import("shell/shell_test.zig");
    _ = @import("sort/sort_test.zig");
    _ = @import("testing/testing_test.zig");
    _ = @import("time/time_test.zig");
    _ = @import("uuid/uuid_test.zig");
    _ = @import("zon/zon_test.zig");
}
