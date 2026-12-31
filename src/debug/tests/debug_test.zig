const debugx = @import("../debug.zig");

test "a check that holds does nothing" {
    debugx.assert(true, "unused", .{});
    debugx.internalAssert(true, "unused", .{});
    debugx.guard(true, @src());
    debugx.assertComptime(true, "unused", .{});
}
