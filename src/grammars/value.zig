//! The text of one value, for the writers of the grammars. It is the other
//! direction of `stdx.fmt.parseValue`.

const std = @import("std");
const Io = std.Io;
const mem = @import("../mem/mem.zig");

/// The longest text of one value with a `format` function, and of one number, in
/// bytes.
pub const len_max = 512;

/// Why a value has no text that a reader accepts.
pub const Error = error{
    /// The text does not fit in the buffer.
    ValueTooLong,
    /// A float that is not finite, an enum value with no name, or an IPv6 address
    /// with a flow or an interface.
    InvalidValue,
};

/// Gives the text of a value. Text is the result itself. An optional that is
/// `null` gives empty text.
///
/// ```zig
/// var buffer: [len_max]u8 = undefined;
/// const text = try format(&buffer, @as(u16, 8080)); // "8080"
/// ```
///
/// Returns the text, which is `value` itself or is in `buffer`.
///
/// Errors: those of `Error`.
pub fn format(
    /// Holds the text, when `value` is not text.
    buffer: *[len_max]u8,
    /// Text, a `bool`, a number, an enum, a type with `format`,
    /// `std.Io.Duration`, `stdx.mem.ByteSize`, or an optional of these.
    value: anytype,
) Error![]const u8 {
    const T = @TypeOf(value);
    if (T == []const u8 or T == []u8 or T == [:0]const u8) return value;
    if (T == bool) return if (value) "true" else "false";
    if (T == Io.Duration) return formatDuration(buffer, value);
    if (T == mem.ByteSize) return print(buffer, "{f}", .{value});
    // The text does not keep these two parts, so a reader would lose them.
    if (T == Io.net.IpAddress and value == .ip6) {
        if (value.ip6.flow != 0 or value.ip6.interface.index != 0) return error.InvalidValue;
    }

    switch (@typeInfo(T)) {
        .null => return "",
        .optional => return if (value) |present| format(buffer, present) else "",
        .int, .comptime_int => return print(buffer, "{d}", .{value}),
        .float, .comptime_float => {
            if (!std.math.isFinite(value)) return error.InvalidValue;
            return print(buffer, "{d}", .{value});
        },
        .@"enum" => {
            if (@hasDecl(T, "format")) return print(buffer, "{f}", .{value});
            return std.enums.tagName(T, value) orelse error.InvalidValue;
        },
        .@"struct", .@"union" => return print(buffer, "{f}", .{value}),
        // A string literal is a pointer to an array.
        .pointer => return value,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => @compileError("unsupported type of a value: " ++ @typeName(T)),
    }
}

/// The units that `formatDuration` uses, the largest first. A smaller unit than
/// the last is a nanosecond.
const duration_units = [_]struct { name: []const u8, ns: i96 }{
    .{ .name = "d", .ns = std.time.ns_per_day },
    .{ .name = "h", .ns = std.time.ns_per_hour },
    .{ .name = "m", .ns = std.time.ns_per_min },
    .{ .name = "s", .ns = std.time.ns_per_s },
    .{ .name = "ms", .ns = std.time.ns_per_ms },
    .{ .name = "us", .ns = std.time.ns_per_us },
};

/// Gives a duration with the largest unit that keeps each nanosecond, such as
/// `90s`. The format of `std` rounds a long duration.
fn formatDuration(
    /// Gets the text.
    buffer: *[len_max]u8,
    /// The duration.
    duration: Io.Duration,
) Error![]const u8 {
    const total = duration.nanoseconds;
    // `parseValue` cannot read the smallest number of all.
    if (total == std.math.minInt(i96)) return error.InvalidValue;
    if (total != 0) {
        for (duration_units) |unit| {
            if (@rem(total, unit.ns) != 0) continue;
            return print(buffer, "{d}{s}", .{ @divExact(total, unit.ns), unit.name });
        }
    }
    return print(buffer, "{d}ns", .{total});
}

/// Prints a value into `buffer`.
fn print(
    /// Gets the text.
    buffer: *[len_max]u8,
    /// The format string.
    comptime layout: []const u8,
    /// The values of the format string.
    args: anytype,
) Error![]const u8 {
    return std.fmt.bufPrint(buffer, layout, args) catch error.ValueTooLong;
}
