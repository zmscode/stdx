//! Things that could be in `std`, but are not.

const std = @import("std");

/// The build module "bench", which depends only on `std`.
pub const bench = @import("bench");
pub const colour = @import("colour/colour.zig");
pub const config = @import("config/config.zig");
pub const csv = @import("csv/csv.zig");
pub const debug = @import("debug/debug.zig");
pub const env = @import("env/env.zig");
pub const flags = @import("flags/flags.zig");
pub const fmt = @import("fmt/fmt.zig");
pub const heap = @import("heap/heap.zig");
pub const Io = @import("Io/io.zig");
pub const json = @import("json/json.zig");
pub const log = @import("log/log.zig");
pub const math = @import("math/math.zig");
pub const shell = @import("shell/shell.zig");
pub const simd = @import("simd/simd.zig");
pub const sort = @import("sort/sort.zig");
pub const mem = @import("mem/mem.zig");
pub const os = @import("os/os.zig");
pub const testing = @import("testing/testing.zig");
pub const time = @import("time/civil.zig");
pub const trace = @import("trace/trace.zig");
pub const Uuid = @import("uuid/Uuid.zig");
pub const vcs = @import("vcs/vcs.zig");
pub const zon = @import("zon/zon.zig");

test {
    std.testing.refAllDecls(@This());

    _ = @import("bench/tests/bench_test.zig");
    _ = @import("colour/tests/colour_test.zig");
    _ = @import("config/tests/config_test.zig");
    _ = @import("csv/tests/csv_test.zig");
    _ = @import("debug/tests/debug_test.zig");
    _ = @import("env/tests/env_test.zig");
    _ = @import("flags/tests/flags_test.zig");
    _ = @import("fmt/tests/fmt_test.zig");
    _ = @import("heap/tests/bump_arena_test.zig");
    _ = @import("heap/tests/counting_test.zig");
    _ = @import("heap/tests/dict_test.zig");
    _ = @import("heap/tests/scope_arena_test.zig");
    _ = @import("heap/tests/size_class_pool_test.zig");
    _ = @import("heap/tests/startup_test.zig");
    _ = @import("heap/tests/stats_test.zig");
    _ = @import("Io/tests/bounded_writer_test.zig");
    _ = @import("Io/tests/draw_test.zig");
    _ = @import("Io/tests/screen_test.zig");
    _ = @import("Io/tests/feature_test.zig");
    _ = @import("Io/tests/file_type_test.zig");
    _ = @import("Io/tests/widget_test.zig");
    _ = @import("Io/tests/state_test.zig");
    _ = @import("Io/tests/strip_test.zig");
    _ = @import("Io/tests/terminal_test.zig");
    _ = @import("Io/tests/input_test.zig");
    _ = @import("Io/tests/path_test.zig");
    _ = @import("json/tests/json_test.zig");
    _ = @import("log/tests/log_test.zig");
    _ = @import("log/tests/throttle_test.zig");
    _ = @import("math/tests/big_int_test.zig");
    _ = @import("math/tests/bounds_test.zig");
    _ = @import("math/tests/cast_test.zig");
    _ = @import("math/tests/id_test.zig");
    _ = @import("math/tests/interval_test.zig");
    _ = @import("math/tests/layout_test.zig");
    _ = @import("math/tests/math_test.zig");
    _ = @import("math/tests/ratio_test.zig");
    _ = @import("math/tests/samples_test.zig");
    _ = @import("math/tests/units_test.zig");
    _ = @import("mem/tests/mem_test.zig");
    _ = @import("os/tests/os_test.zig");
    _ = @import("os/tests/process_test.zig");
    _ = @import("shell/tests/shell_test.zig");
    _ = @import("shell/tests/split_test.zig");
    _ = @import("simd/tests/simd_test.zig");
    _ = @import("sort/tests/sort_test.zig");
    _ = @import("testing/tests/check_test.zig");
    _ = @import("testing/tests/guard_allocator_test.zig");
    _ = @import("testing/tests/testing_test.zig");
    _ = @import("time/tests/time_test.zig");
    _ = @import("trace/tests/trace_test.zig");
    _ = @import("uuid/tests/uuid_test.zig");
    _ = @import("vcs/tests/vcs_test.zig");
    _ = @import("zon/tests/zon_test.zig");
}
