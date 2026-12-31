//! The root of the tests of `mutate`. It is in this directory, because a file in
//! `tests` can only import files of the directory of the root or below it.

test {
    _ = @import("tests/config_test.zig");
    _ = @import("tests/inputs_test.zig");
    _ = @import("tests/memory_test.zig");
    _ = @import("tests/select_test.zig");
    _ = @import("tests/sites_test.zig");
}
