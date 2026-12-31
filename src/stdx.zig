//! Things that could be in `std`, but are not.

const std = @import("std");

pub const debug = @import("debug/debug.zig");
pub const flags = @import("flags/flags.zig");
pub const fmt = @import("fmt/fmt.zig");
pub const log = @import("log/log.zig");
pub const math = @import("math/math.zig");
pub const simd = @import("simd/simd.zig");
pub const Uuid = @import("uuid/Uuid.zig");
pub const zon = @import("zon/zon.zig");

test {
    std.testing.refAllDecls(@This());

    _ = @import("debug/debug_test.zig");
    _ = @import("flags/flags_test.zig");
    _ = @import("log/log_test.zig");
    _ = @import("math/math_test.zig");
    _ = @import("simd/simd_test.zig");
    _ = @import("uuid/uuid_test.zig");
    _ = @import("zon/zon_test.zig");
}
