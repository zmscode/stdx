//! A UUID (RFC 9562) of version 4 or 7, and the text of a UUID of any version.
//!
//! `v4` and `v7` take the time and the random bytes, so the same input gives the
//! same UUID. Only `generateV4` and `generateV7` ask the system for them.

const std = @import("std");

const Uuid = @This();

pub const byte_len = 16;
pub const text_len = 36;

/// The two bits that mark the layout of RFC 9562 (§4.1).
pub const rfc_variant: u2 = 0b10;

/// Most significant byte first, so the order of the bytes is the order of the UUIDs.
bytes: [byte_len]u8,

/// All bits zero (RFC 9562 §5.9).
pub const nil: Uuid = .{ .bytes = @splat(0) };

pub const ParseError = error{
    InvalidLength,
    InvalidSeparator,
    InvalidDigit,
};

pub const Version = enum(u4) {
    v4 = 4,
    v7 = 7,
    _,
};

/// The fields by their place, the least significant one first. The compiler
/// checks that the widths add up to 128 bits.
pub const Layout = packed struct(u128) {
    low: u62,
    variant: u2,
    middle: u12,
    version: Version,
    high: u48,
};

pub fn v4(random: [byte_len]u8) Uuid {
    var layout: Layout = @bitCast(std.mem.readInt(u128, &random, .big));

    layout.version = .v4;
    layout.variant = rfc_variant;

    return fromInt(@bitCast(layout));
}

/// Takes every `u64`, so it cannot fail. The time is stored as milliseconds and
/// then the fraction of a millisecond in 4096 parts (§6.2, method 3). UUIDs made
/// 245 ns or more apart sort by time, unless the clock steps back.
pub fn v7(unix_ns: u64, random: [8]u8) Uuid {
    const unix_ms = unix_ns / std.time.ns_per_ms;
    const rest_ns = unix_ns % std.time.ns_per_ms;

    const layout: Layout = .{
        .high = @intCast(unix_ms),
        .version = .v7,
        .middle = @intCast(rest_ns * 4096 / std.time.ns_per_ms),
        .variant = rfc_variant,
        .low = @truncate(std.mem.readInt(u64, &random, .big)),
    };

    return fromInt(@bitCast(layout));
}

pub fn generateV4(io: std.Io) Uuid {
    var random: [byte_len]u8 = undefined;
    io.random(&random);

    return v4(random);
}

pub fn generateV7(io: std.Io) error{ClockOutOfRange}!Uuid {
    const now_ns = std.Io.Clock.real.now(io).nanoseconds;
    const unix_ns = std.math.cast(u64, now_ns) orelse return error.ClockOutOfRange;

    var random: [8]u8 = undefined;
    io.random(&random);

    return v7(unix_ns, random);
}

/// Accepts the 36 character form, with digits in either case.
pub fn parse(text: []const u8) ParseError!Uuid {
    if (text.len != text_len) return error.InvalidLength;

    var value: u128 = 0;

    for (text, 0..) |byte, index| {
        if (isHyphenIndex(index)) {
            if (byte != '-') return error.InvalidSeparator;

            continue;
        }

        const digit = std.fmt.charToDigit(byte, 16) catch return error.InvalidDigit;

        value = value * 16 + digit;
    }

    return fromInt(value);
}

/// As `parse`, but refuses uppercase digits, so each UUID has exactly one text.
pub fn parseLowercase(text: []const u8) ParseError!Uuid {
    const uuid = try parse(text);

    for (text) |byte| {
        if (std.ascii.isUpper(byte)) return error.InvalidDigit;
    }

    return uuid;
}

pub fn fromInt(value: u128) Uuid {
    var uuid: Uuid = undefined;

    std.mem.writeInt(u128, &uuid.bytes, value, .big);

    return uuid;
}

pub fn toInt(id: Uuid) u128 {
    return std.mem.readInt(u128, &id.bytes, .big);
}

pub fn toText(uuid: Uuid, case: std.fmt.Case) [text_len]u8 {
    var text: [text_len]u8 = undefined;
    var rest = uuid.toInt();
    var index: usize = text_len;

    while (index > 0) {
        index -= 1;

        if (isHyphenIndex(index)) {
            text[index] = '-';

            continue;
        }

        text[index] = std.fmt.digitToChar(@intCast(rest % 16), case);
        rest /= 16;
    }

    return text;
}

/// Null when the variant is not the one of RFC 9562, as in `nil`.
pub fn version(id: Uuid) ?Version {
    const layout = id.toLayout();

    return if (layout.variant == rfc_variant) layout.version else null;
}

/// The creation time of a version 7 UUID, or null for any other. Whoever made
/// the UUID chose it, so it proves nothing.
pub fn unixMs(id: Uuid) ?u48 {
    return if (id.version() == .v7) id.toLayout().high else null;
}

pub fn order(a: Uuid, b: Uuid) std.math.Order {
    return std.math.order(a.toInt(), b.toInt());
}

pub fn eql(a: Uuid, b: Uuid) bool {
    return a.toInt() == b.toInt();
}

/// Used by `{f}`.
pub fn format(uuid: Uuid, out: *std.Io.Writer) std.Io.Writer.Error!void {
    try out.writeAll(&uuid.toText(.lower));
}

pub fn jsonStringify(uuid: Uuid, json: anytype) !void {
    try json.write(&uuid.toText(.lower));
}

pub fn jsonParse(
    allocator: std.mem.Allocator,
    source: anytype,
    options: std.json.ParseOptions,
) !Uuid {
    const text = try std.json.innerParse([]const u8, allocator, source, options);

    return parse(text) catch error.UnexpectedToken;
}

pub fn toLayout(id: Uuid) Layout {
    return @bitCast(id.toInt());
}

pub fn isHyphenIndex(index: usize) bool {
    return switch (index) {
        8, 13, 18, 23 => true,
        else => false,
    };
}
