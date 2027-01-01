//! A type with many flags and commands. The parser reads such a type when the
//! compiler runs, so a large one can pass the limit of backwards branches.

const std = @import("std");
const flags = @import("../flags.zig");
const Flag = flags.Flag;
const testing = std.testing;

const Large = struct {
    option_number_00: ?u32 = null,
    option_number_01: ?u32 = null,
    option_number_02: ?u32 = null,
    option_number_03: ?u32 = null,
    option_number_04: ?u32 = null,
    option_number_05: ?u32 = null,
    option_number_06: ?u32 = null,
    option_number_07: ?u32 = null,
    option_number_08: ?u32 = null,
    option_number_09: ?u32 = null,
    option_number_10: ?u32 = null,
    option_number_11: ?u32 = null,
    option_number_12: ?u32 = null,
    option_number_13: ?u32 = null,
    option_number_14: ?u32 = null,
    option_number_15: ?u32 = null,
    option_number_16: ?u32 = null,
    option_number_17: ?u32 = null,
    option_number_18: ?u32 = null,
    option_number_19: ?u32 = null,
    option_number_20: ?u32 = null,
    option_number_21: ?u32 = null,
    option_number_22: ?u32 = null,
    option_number_23: ?u32 = null,
    option_number_24: ?u32 = null,
    option_number_25: ?u32 = null,
    option_number_26: ?u32 = null,
    option_number_27: ?u32 = null,
    option_number_28: ?u32 = null,
    option_number_29: ?u32 = null,
    option_number_30: ?u32 = null,
    option_number_31: ?u32 = null,
    option_number_32: ?u32 = null,
    option_number_33: ?u32 = null,
    option_number_34: ?u32 = null,
    option_number_35: ?u32 = null,
    option_number_36: ?u32 = null,
    option_number_37: ?u32 = null,
    option_number_38: ?u32 = null,
    option_number_39: ?u32 = null,
    option_number_40: ?u32 = null,
    option_number_41: ?u32 = null,
    option_number_42: ?u32 = null,
    option_number_43: ?u32 = null,
    option_number_44: ?u32 = null,
    option_number_45: ?u32 = null,
    option_number_46: ?u32 = null,
    option_number_47: ?u32 = null,
    command: union(enum) {
        command_number_00,
        command_number_01,
        command_number_02,
        command_number_03,
        command_number_04,
        command_number_05,
        command_number_06,
        command_number_07,
        command_number_08,
        command_number_09,
        command_number_10,
        command_number_11,
        command_number_12,
        command_number_13,
        command_number_14,
        command_number_15,
        command_number_16,
        command_number_17,
        command_number_18,
        command_number_19,
        command_number_20,
        command_number_21,
        command_number_22,
        command_number_23,
    },

    pub const flags = .{
        .option_number_00 = Flag{ .help = "One option of many" },
        .option_number_01 = Flag{ .help = "One option of many" },
        .option_number_02 = Flag{ .help = "One option of many" },
        .option_number_03 = Flag{ .help = "One option of many" },
        .option_number_04 = Flag{ .help = "One option of many" },
        .option_number_05 = Flag{ .help = "One option of many" },
        .option_number_06 = Flag{ .help = "One option of many" },
        .option_number_07 = Flag{ .help = "One option of many" },
        .option_number_08 = Flag{ .help = "One option of many" },
        .option_number_09 = Flag{ .help = "One option of many" },
        .option_number_10 = Flag{ .help = "One option of many" },
        .option_number_11 = Flag{ .help = "One option of many" },
        .option_number_12 = Flag{ .help = "One option of many" },
        .option_number_13 = Flag{ .help = "One option of many" },
        .option_number_14 = Flag{ .help = "One option of many" },
        .option_number_15 = Flag{ .help = "One option of many" },
        .option_number_16 = Flag{ .help = "One option of many" },
        .option_number_17 = Flag{ .help = "One option of many" },
        .option_number_18 = Flag{ .help = "One option of many" },
        .option_number_19 = Flag{ .help = "One option of many" },
        .option_number_20 = Flag{ .help = "One option of many" },
        .option_number_21 = Flag{ .help = "One option of many" },
        .option_number_22 = Flag{ .help = "One option of many" },
        .option_number_23 = Flag{ .help = "One option of many" },
        .option_number_24 = Flag{ .help = "One option of many" },
        .option_number_25 = Flag{ .help = "One option of many" },
        .option_number_26 = Flag{ .help = "One option of many" },
        .option_number_27 = Flag{ .help = "One option of many" },
        .option_number_28 = Flag{ .help = "One option of many" },
        .option_number_29 = Flag{ .help = "One option of many" },
        .option_number_30 = Flag{ .help = "One option of many" },
        .option_number_31 = Flag{ .help = "One option of many" },
        .option_number_32 = Flag{ .help = "One option of many" },
        .option_number_33 = Flag{ .help = "One option of many" },
        .option_number_34 = Flag{ .help = "One option of many" },
        .option_number_35 = Flag{ .help = "One option of many" },
        .option_number_36 = Flag{ .help = "One option of many" },
        .option_number_37 = Flag{ .help = "One option of many" },
        .option_number_38 = Flag{ .help = "One option of many" },
        .option_number_39 = Flag{ .help = "One option of many" },
        .option_number_40 = Flag{ .help = "One option of many" },
        .option_number_41 = Flag{ .help = "One option of many" },
        .option_number_42 = Flag{ .help = "One option of many" },
        .option_number_43 = Flag{ .help = "One option of many" },
        .option_number_44 = Flag{ .help = "One option of many" },
        .option_number_45 = Flag{ .help = "One option of many" },
        .option_number_46 = Flag{ .help = "One option of many" },
        .option_number_47 = Flag{ .help = "One option of many" },
    };
};

test "a type with many flags and commands compiles and parses" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());
    const options: flags.Options = .{ .output = &output.writer };

    const argv: []const [:0]const u8 = &.{ "--option-number-47=7", "command-number-23" };
    const args = try flags.parseSlice(Large, arena.allocator(), argv, options);
    try testing.expectEqual(7, args.option_number_47);
    try testing.expectEqual(.command_number_23, args.command);

    // The help text, the completion file and the guess of a wrong name also read
    // each field when the compiler runs.
    const help = flags.parseSlice(Large, arena.allocator(), &.{"--help"}, options);
    try testing.expectError(error.Help, help);
    const fish = flags.parseSlice(Large, arena.allocator(), &.{"--completions=fish"}, options);
    try testing.expectError(error.Help, fish);
    const wrong = flags.parseSlice(Large, arena.allocator(), &.{"--option-number-4x=1"}, options);
    try testing.expectError(error.InvalidArguments, wrong);
}
