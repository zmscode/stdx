const std = @import("std");

pub fn eql(first: []const u8, second: []const u8) bool {
    return std.mem.eql(u8, first, second);
}

pub fn findScalar(slice: []const u8, value: u8) ?usize {
    return std.mem.findScalarPos(u8, slice, 0, value);
}

// pub fn parseBool(raw: []const u8) ?bool {
//     return static_map.String(bool, .{
//         .{ "true", true },
//         .{ "TRUE", true },
//         .{ "True", true },
//         .{ "t", true },
//         .{ "T", true },
//         .{ "1", true },
//         .{ "false", false },
//         .{ "FALSE", false },
//         .{ "False", false },
//         .{ "f", false },
//         .{ "F", false },
//         .{ "0", false },
//     }).get(raw);
// }
