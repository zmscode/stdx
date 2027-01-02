//! A UUID (RFC 9562) of version 4 or 7, and the text of a UUID of any version.
//!
//! The overview of the module is in `docs/uuid.md`, beside this file.
//!
//! ```zig
//! // Give a new record an ID that sorts by its creation time.
//! const id = try stdx.Uuid.generateV7(io);
//! var buffer: [64]u8 = undefined;
//! const line = try std.fmt.bufPrint(&buffer, "order {f}", .{id});
//! std.debug.assert(line.len == "order ".len + stdx.Uuid.text_len);
//! ```

const std = @import("std");

/// The type of this file: one UUID.
const Uuid = @This();

/// The number of bytes of a UUID.
pub const byte_len = 16;
/// The number of characters of the text form, such as
/// `017f22e2-79b0-7cc3-98c4-dc0c0c07398f`.
pub const text_len = 36;

/// The value of the two bits that mark the layout of RFC 9562 (§4.1).
pub const rfc_variant: u2 = 0b10;

/// The UUID, with the most significant byte first. Thus the order of the bytes is
/// the order of the UUIDs.
bytes: [byte_len]u8,

/// The UUID with all bits zero (RFC 9562 §5.9). It can stand for "no ID".
pub const nil: Uuid = .{ .bytes = @splat(0) };

/// Why `parse` and `parseLowercase` refuse a text.
///
/// ```zig
/// // Tell a user what is wrong with the ID that they gave.
/// const result = stdx.Uuid.parse("017f22e2");
/// try std.testing.expectError(error.InvalidLength, result);
/// ```
pub const ParseError = error{
    /// The text does not have `text_len` characters.
    InvalidLength,
    /// A position that needs a hyphen has another character.
    InvalidSeparator,
    /// A position that needs a hexadecimal digit has another character.
    InvalidDigit,
};

/// The version of a UUID, which tells how its bits were made.
///
/// ```zig
/// // Accept only IDs that sort by time.
/// const id = try stdx.Uuid.parse("017f22e2-79b0-7cc3-98c4-dc0c0c07398f");
/// std.debug.assert(id.version() == .v7);
/// ```
///
/// A UUID of another version has its number, without a name.
pub const Version = enum(u4) {
    /// Random bits.
    v4 = 4,
    /// The creation time, then random bits.
    v7 = 7,
    /// Any other number.
    _,
};

/// The bits of a UUID as fields. The first field is the least significant one. The
/// compiler checks that the widths add up to 128 bits.
///
/// ```zig
/// // Read the two parts that a version 7 UUID keeps its time in.
/// const layout = stdx.Uuid.v7(1_000_000, @splat(0)).toLayout();
/// std.debug.assert(layout.high == 1 and layout.middle == 0);
/// ```
pub const Layout = packed struct(u128) {
    /// The last 62 bits. They are random in versions 4 and 7.
    low: u62,
    /// Equals `rfc_variant` in a UUID of RFC 9562.
    variant: u2,
    /// Random in version 4. The fraction of a millisecond in version 7.
    middle: u12,
    /// The version number.
    version: Version,
    /// Random in version 4. The Unix time in milliseconds in version 7.
    high: u48,
};

/// Makes a version 4 UUID from random bytes. The same bytes give the same UUID.
///
/// ```zig
/// // A test needs the same ID in each run, so it gives the bytes.
/// const id: stdx.Uuid = .v4(@splat(0xab));
/// std.debug.assert(id.version() == .v4);
/// ```
///
/// Returns the UUID. It replaces 6 bits of `random` with the version and variant.
pub fn v4(
    /// Random bytes. For an ID that no person can guess, they must come from a secure source.
    random: [byte_len]u8,
) Uuid {
    var layout: Layout = @bitCast(std.mem.readInt(u128, &random, .big));

    layout.version = .v4;
    layout.variant = rfc_variant;

    return fromInt(@bitCast(layout));
}

/// Makes a version 7 UUID from a time and random bytes.
///
/// ```zig
/// // Two orders, 1 ms apart. The later one sorts after, whatever its random bytes.
/// const first: stdx.Uuid = .v7(1_000_000_000, @splat(0xff));
/// const second: stdx.Uuid = .v7(1_001_000_000, @splat(0));
/// std.debug.assert(first.order(second) == .lt);
/// ```
///
/// Returns the UUID. It keeps the milliseconds, then the fraction of a millisecond
/// in 4096 parts (§6.2, method 3). Thus UUIDs that are 245 ns or more apart sort by
/// time, unless the clock goes back. It replaces 2 bits of `random` with the variant.
pub fn v7(
    /// The creation time, in nanoseconds since the Unix epoch. All values are permitted.
    unix_ns: u64,
    /// Random bytes. For an ID that no person can guess, they must come from a secure source.
    random: [8]u8,
) Uuid {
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

/// Makes a new random UUID.
///
/// ```zig
/// // Name a session so that no person can guess the next name.
/// const session = stdx.Uuid.generateV4(io);
/// std.debug.assert(session.version() == .v4);
/// ```
///
/// Returns the UUID. The bytes come from `io.random`, which `std` seeds from a
/// secure source. If that source fails, `std` uses a weaker one.
pub fn generateV4(
    /// Gets the random bytes from the system.
    io: std.Io,
) Uuid {
    var random: [byte_len]u8 = undefined;
    io.random(&random);

    return v4(random);
}

/// Makes a new UUID that sorts by its creation time, for example a database key.
///
/// ```zig
/// // Keys that you make later sort after keys that you make now.
/// const key = try stdx.Uuid.generateV7(io);
/// std.debug.assert(key.unixMs() != null);
/// ```
///
/// Returns the UUID.
///
/// Errors:
/// - `error.ClockOutOfRange`: the clock of the system is before 1970, or after the
///   year 2554.
pub fn generateV7(
    /// Gets the time and the random bytes from the system.
    io: std.Io,
) error{
    /// The clock of the system is before 1970, or after the year 2554.
    ClockOutOfRange,
}!Uuid {
    const now_ns = std.Io.Clock.real.now(io).nanoseconds;
    const unix_ns = std.math.cast(u64, now_ns) orelse return error.ClockOutOfRange;

    var random: [8]u8 = undefined;
    io.random(&random);

    return v7(unix_ns, random);
}

/// Reads the text form of a UUID of any version.
///
/// ```zig
/// // An ID from a request can have uppercase digits.
/// const id = try stdx.Uuid.parse("017F22E2-79B0-7CC3-98C4-DC0C0C07398F");
/// std.debug.assert(id.version() == .v7);
/// ```
///
/// Returns the UUID.
///
/// Errors:
/// - `error.InvalidLength`: the text does not have 36 characters.
/// - `error.InvalidSeparator`: a hyphen is missing.
/// - `error.InvalidDigit`: a character is not a hexadecimal digit.
pub fn parse(
    /// The text form. It can have digits of either case.
    text: []const u8,
) ParseError!Uuid {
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

/// Reads a UUID as `parse` does, but refuses uppercase digits. Thus each UUID has
/// exactly one text that this function accepts.
///
/// ```zig
/// // A cache uses the text as its key, so one ID must have one spelling.
/// const result = stdx.Uuid.parseLowercase("017F22E2-79B0-7CC3-98C4-DC0C0C07398F");
/// try std.testing.expectError(error.InvalidDigit, result);
/// ```
///
/// Returns the UUID.
///
/// Errors: those of `parse`. An uppercase digit gives `error.InvalidDigit`.
pub fn parseLowercase(
    /// The text form, with lowercase digits.
    text: []const u8,
) ParseError!Uuid {
    const uuid = try parse(text);

    for (text) |byte| {
        if (std.ascii.isUpper(byte)) return error.InvalidDigit;
    }

    return uuid;
}

/// Makes a UUID from a number.
///
/// ```zig
/// // A database column holds the ID as a 128 bit number.
/// const id: stdx.Uuid = .fromInt(1);
/// std.debug.assert(id.toInt() == 1 and id.bytes[15] == 1);
/// ```
///
/// Returns the UUID. It does not set or check the version.
pub fn fromInt(
    /// The UUID as a number. All values are permitted.
    value: u128,
) Uuid {
    var uuid: Uuid = undefined;

    std.mem.writeInt(u128, &uuid.bytes, value, .big);

    return uuid;
}

/// Converts a UUID to a number.
///
/// ```zig
/// // Use the low bits to select one of 8 shards.
/// const id = try stdx.Uuid.parse("017f22e2-79b0-7cc3-98c4-dc0c0c07398f");
/// std.debug.assert(id.toInt() % 8 == 7);
/// ```
///
/// Returns the 16 bytes as one number, with the first byte most significant.
pub fn toInt(
    /// The UUID.
    id: Uuid,
) u128 {
    return std.mem.readInt(u128, &id.bytes, .big);
}

/// Makes the text form, with hyphens. It does not allocate.
///
/// ```zig
/// // Another system needs uppercase digits.
/// const text = stdx.Uuid.nil.toText(.upper);
/// std.debug.assert(std.mem.eql(u8, &text, "00000000-0000-0000-0000-000000000000"));
/// ```
///
/// Returns the 36 characters as a value, so the caller owns them.
pub fn toText(
    /// The UUID.
    uuid: Uuid,
    /// The case of the letters in the digits.
    case: std.fmt.Case,
) [text_len]u8 {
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

/// Reads the version of a UUID.
///
/// ```zig
/// // `nil` has no version.
/// std.debug.assert(stdx.Uuid.nil.version() == null);
/// ```
///
/// Returns the version, or `null` when the variant is not the one of RFC 9562.
pub fn version(
    /// The UUID.
    id: Uuid,
) ?Version {
    const layout = id.toLayout();

    return if (layout.variant == rfc_variant) layout.version else null;
}

/// Reads the creation time of a version 7 UUID.
///
/// ```zig
/// // Show the age of a record from its ID. 1.5 s after the Unix epoch:
/// const id: stdx.Uuid = .v7(1_500_000_000, @splat(0));
/// std.debug.assert(id.unixMs().? == 1500);
/// ```
///
/// Returns the Unix time in milliseconds, or `null` for each other version. The
/// maker of the UUID chose the time, so it proves nothing.
pub fn unixMs(
    /// The UUID.
    id: Uuid,
) ?u48 {
    return if (id.version() == .v7) id.toLayout().high else null;
}

/// Compares two UUIDs, for a sort or a search.
///
/// ```zig
/// // Put IDs in order. For version 7, this is the order of their creation.
/// const low: stdx.Uuid = .fromInt(1);
/// const high: stdx.Uuid = .fromInt(2);
/// std.debug.assert(low.order(high) == .lt);
/// ```
///
/// Returns `.lt`, `.eq` or `.gt`, as the order of the numbers.
pub fn order(
    /// The left UUID.
    a: Uuid,
    /// The right UUID.
    b: Uuid,
) std.math.Order {
    return std.math.order(a.toInt(), b.toInt());
}

/// Compares two UUIDs.
///
/// ```zig
/// // The case of the text does not change the ID.
/// const lower = try stdx.Uuid.parse("017f22e2-79b0-7cc3-98c4-dc0c0c07398f");
/// const upper = try stdx.Uuid.parse("017F22E2-79B0-7CC3-98C4-DC0C0C07398F");
/// std.debug.assert(lower.eql(upper));
/// ```
///
/// Returns `true` when all the bits are equal, and `false` when they are not.
pub fn eql(
    /// The first UUID.
    a: Uuid,
    /// The second UUID.
    b: Uuid,
) bool {
    return a.toInt() == b.toInt();
}

/// Writes the lowercase text form. `{f}` in a format string calls it.
///
/// ```zig
/// // Put an ID in a message.
/// var buffer: [64]u8 = undefined;
/// const line = try std.fmt.bufPrint(&buffer, "id={f}", .{stdx.Uuid.nil});
/// std.debug.assert(std.mem.startsWith(u8, line, "id=00000000-"));
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer refused the text.
pub fn format(
    /// The UUID.
    uuid: Uuid,
    /// Receives the text.
    out: *std.Io.Writer,
) std.Io.Writer.Error!void {
    try out.writeAll(&uuid.toText(.lower));
}

/// Writes a UUID as a JSON string. `std.json` calls it.
///
/// ```zig
/// // A field of type `Uuid` becomes a string in the output.
/// const json = try std.json.Stringify.valueAlloc(gpa, .{ .id = stdx.Uuid.nil }, .{});
/// defer gpa.free(json);
/// std.debug.assert(std.mem.startsWith(u8, json, "{\"id\":\"00000000-"));
/// ```
///
/// Errors: those of the writer, such as `error.WriteFailed`.
///
/// The error set is inferred, because `json` is `anytype` and `std.json` calls
/// this function.
pub fn jsonStringify(
    /// The UUID.
    uuid: Uuid,
    /// The JSON writer of `std.json.Stringify`.
    json: anytype,
) !void {
    try json.write(&uuid.toText(.lower));
}

/// Reads a UUID from a JSON string. `std.json` calls it.
///
/// ```zig
/// // A request body has the ID as a string.
/// const Body = struct { id: stdx.Uuid };
/// const text = "{\"id\":\"017f22e2-79b0-7cc3-98c4-dc0c0c07398f\"}";
/// const body = try stdx.json.parse(Body, arena, text, .{});
/// std.debug.assert(body.id.version() == .v7);
/// ```
///
/// Returns the UUID. It accepts digits of either case.
///
/// Errors:
/// - `error.UnexpectedToken`: the value is not the text form of a UUID.
/// - The errors of `std.json` for bad JSON or a failed allocation.
///
/// The error set is inferred, because `source` is `anytype`. Its errors depend on
/// the type of the scanner or reader that `std.json` gives.
pub fn jsonParse(
    /// Holds the string while it is parsed, when necessary. `std.json` gives an arena.
    allocator: std.mem.Allocator,
    /// The JSON scanner or reader.
    source: anytype,
    /// The settings of the parse.
    options: std.json.ParseOptions,
) !Uuid {
    const text = try std.json.innerParse([]const u8, allocator, source, options);

    return parse(text) catch error.UnexpectedToken;
}

/// Splits a UUID into its fields.
///
/// ```zig
/// // Check the variant of an ID from another system.
/// const id = try stdx.Uuid.parse("017f22e2-79b0-7cc3-98c4-dc0c0c07398f");
/// std.debug.assert(id.toLayout().variant == stdx.Uuid.rfc_variant);
/// ```
///
/// Returns the fields. They have a defined meaning only for RFC 9562 UUIDs.
pub fn toLayout(
    /// The UUID.
    id: Uuid,
) Layout {
    return @bitCast(id.toInt());
}

/// Tells if the text form has a hyphen at a position.
///
/// ```zig
/// // Count the digits of the text form.
/// var digits: usize = 0;
/// for (0..stdx.Uuid.text_len) |index| {
///     if (!stdx.Uuid.isHyphenIndex(index)) digits += 1;
/// }
/// std.debug.assert(digits == 32);
/// ```
///
/// Returns `true` for the positions 8, 13, 18 and 23, and `false` for each other one.
pub fn isHyphenIndex(
    /// A position in the text form, from 0. All values are permitted.
    index: usize,
) bool {
    return switch (index) {
        8, 13, 18, 23 => true,
        else => false,
    };
}
