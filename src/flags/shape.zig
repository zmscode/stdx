//! What a field of an argument type means. The parser and the completion
//! writer share it, so that they agree.

const std = @import("std");

/// A slice of anything but bytes collects one item for each time it occurs.
pub fn isList(
    /// The type of a field.
    comptime T: type,
) bool {
    return switch (@typeInfo(T)) {
        .pointer => |info| info.size == .slice and info.child != u8,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// The type of one value: `T` in `?T`.
pub fn Scalar(
    /// The type of a field.
    comptime T: type,
) type {
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => T,
    };
}

/// The name of a field as a user types it, with `-` for `_`.
pub fn dashed(
    /// The name of a field.
    comptime name: []const u8,
) []const u8 {
    comptime {
        var result = name[0..name.len].*;
        std.mem.replaceScalar(u8, &result, '_', '-');
        const final = result;

        return &final;
    }
}

/// The names of the fields that are flags.
pub fn flagNames(
    /// The struct of flags.
    comptime T: type,
) []const []const u8 {
    comptime {
        var names: []const []const u8 = &.{};
        for (@typeInfo(T).@"struct".field_names) |name| {
            if (!std.mem.eql(u8, name, "positional")) names = names ++ .{name};
        }

        return names;
    }
}

/// The short name of a field, from the `short` declaration.
pub fn shortName(
    /// The struct of flags.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) ?u8 {
    if (!@hasDecl(T, "short")) return null;
    if (!@hasField(@TypeOf(T.short), name)) return null;

    return @field(T.short, name);
}

/// The help text of a field or a command, or nothing.
pub fn description(
    /// The struct or union of the field.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) []const u8 {
    if (!@hasDecl(T, "help")) return "";
    if (!@hasField(@TypeOf(T.help), name)) return "";

    return @field(T.help, name);
}
