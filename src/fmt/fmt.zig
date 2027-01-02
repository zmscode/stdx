//! Text parsing with a fixed set of accepted forms.
//!
//! The overview of the module is in `docs/fmt.md`, beside this file. Each parser
//! reads the full text, and refuses some forms that `std.fmt` accepts.
//!
//! ```zig
//! // Read three settings that arrive as text, for example from a command line.
//! const port = try stdx.fmt.parseDecimal(u16, "8080");
//! const timeout = try stdx.fmt.parseDuration("1m30s");
//! const limit = try stdx.fmt.parseByteSize("64KiB");
//! std.debug.assert(port == 8080 and timeout.nanoseconds == 90 * std.time.ns_per_s);
//! std.debug.assert(limit.bytes == 65_536);
//! // `std.fmt.parseInt` accepts `_`. `parseDecimal` does not.
//! std.debug.assert(stdx.fmt.parseDecimal(u16, "8_080") == error.InvalidCharacter);
//! ```

const std = @import("std");
const mem = @import("../mem/mem.zig");
const colour = @import("../colour/colour.zig");

/// The errors of `parseBool`.
pub const ParseBoolError = error{
    /// The text is not one of the accepted spellings.
    InvalidCharacter,
};

/// The options of `parseBool`.
///
/// ```zig
/// // Accept the answer that a person typed, with any capital letters.
/// const agreed = try stdx.fmt.parseBool("TrUe", .{ .ignore_case = true }); // true
/// ```
pub const ParseBoolOptions = struct {
    /// Accepts each spelling with any mix of capital and small letters.
    ignore_case: bool = false,
};

/// The errors of `parseColour`.
pub const ParseColourError = error{
    /// The text is not `#` and then 3 or 6 hexadecimal digits.
    InvalidColour,
};

/// The errors of `parseDecimal`, which have the names of `std.fmt.parseInt`:
/// `error.InvalidCharacter` and `error.Overflow`.
pub const ParseDecimalError = std.fmt.ParseIntError;

/// The errors of `parseIpAddress`: `error.InvalidAddress` and `error.InvalidPort`.
pub const ParseIpAddressError = std.Io.net.IpAddress.ParseLiteralError;

/// The errors of `parseByteSize`.
pub const ParseByteSizeError = error{
    /// The text is not a byte size. A number with no unit, other than 0, is
    /// also this error.
    InvalidCharacter,
    /// The number of bytes does not fit in a `u64`.
    Overflow,
};

/// The errors of `parseFloat`.
pub const ParseFloatError = error{
    /// The text is not a decimal number.
    InvalidCharacter,
    /// The number is too large for the type.
    Overflow,
};

/// The errors of `parseDuration`.
pub const ParseDurationError = error{
    /// The text is not a duration. A number with no unit, other than 0, is
    /// also this error.
    InvalidCharacter,
    /// The duration is too large for `std.Io.Duration`.
    Overflow,
};

/// The spellings that `parseBool` reads as `true`.
const true_texts = [_][]const u8{ "1", "t", "T", "TRUE", "true", "True" };
/// The spellings that `parseBool` reads as `false`.
const false_texts = [_][]const u8{ "0", "f", "F", "FALSE", "false", "False" };

/// The units of `parseDuration`. A unit that starts another unit comes after it.
const duration_units = [_]struct { name: []const u8, ns: u96 }{
    .{ .name = "ns", .ns = 1 },
    .{ .name = "us", .ns = std.time.ns_per_us },
    // The micro sign and the Greek letter mu.
    .{ .name = "\u{b5}s", .ns = std.time.ns_per_us },
    .{ .name = "\u{3bc}s", .ns = std.time.ns_per_us },
    .{ .name = "ms", .ns = std.time.ns_per_ms },
    .{ .name = "s", .ns = std.time.ns_per_s },
    .{ .name = "m", .ns = std.time.ns_per_min },
    .{ .name = "h", .ns = std.time.ns_per_hour },
    .{ .name = "d", .ns = std.time.ns_per_day },
    .{ .name = "w", .ns = std.time.ns_per_week },
    .{ .name = "y", .ns = 365 * std.time.ns_per_day },
};

/// Parses a boolean.
///
/// ```zig
/// const verbose = try stdx.fmt.parseBool("True", .{}); // true
/// const loose = try stdx.fmt.parseBool("tRuE", .{ .ignore_case = true }); // true
/// ```
///
/// `1`, `t`, `T`, `TRUE`, `true` and `True` are true. `0`, `f`, `F`, `FALSE`,
/// `false` and `False` are false.
///
/// Errors:
/// - `error.InvalidCharacter`: any other text, and empty text.
pub fn parseBool(
    /// The full text, with no spaces around it.
    text: []const u8,
    /// The permitted use of capital letters. `.{}` accepts the listed spellings only.
    options: ParseBoolOptions,
) ParseBoolError!bool {
    if (isOneOf(text, &true_texts, options)) return true;
    if (isOneOf(text, &false_texts, options)) return false;

    return error.InvalidCharacter;
}

/// Tells if `text` is one of the spellings.
///
/// Returns `true` when one spelling is equal to `text`.
fn isOneOf(
    /// The text of the caller.
    text: []const u8,
    /// The accepted spellings.
    spellings: []const []const u8,
    /// Gives the permitted use of capital letters.
    options: ParseBoolOptions,
) bool {
    for (spellings) |spelling| {
        const is_same = if (options.ignore_case)
            std.ascii.eqlIgnoreCase(text, spelling)
        else
            std.mem.eql(u8, text, spelling);
        if (is_same) return true;
    }

    return false;
}

/// Reads a colour in the form `#rgb` or `#rrggbb`. Each letter can be small or
/// capital. `stdx.colour.Rgb.parse` does the same.
///
/// ```zig
/// const orange = try stdx.fmt.parseColour("#f80"); // as #ff8800
/// ```
///
/// Errors:
/// - `error.InvalidColour`: the text has a different form.
pub fn parseColour(
    /// The full text, with no spaces.
    text: []const u8,
) ParseColourError!colour.Rgb {
    if (text.len != 4 and text.len != 7) return error.InvalidColour;
    if (text[0] != '#') return error.InvalidColour;

    var digits: [6]u8 = undefined;
    for (text[1..], 0..) |byte, index| {
        digits[index] = std.fmt.charToDigit(byte, 16) catch return error.InvalidColour;
    }
    // In the short form, each digit occurs two times: `#f80` is `#ff8800`.
    if (text.len == 4) return .{ .r = digits[0] * 17, .g = digits[1] * 17, .b = digits[2] * 17 };

    return .{
        .r = digits[0] * 16 + digits[1],
        .g = digits[2] * 16 + digits[3],
        .b = digits[4] * 16 + digits[5],
    };
}

/// Reads an IPv4 or IPv6 address, with or without a port. It reads text only, and
/// does not look up a host name.
///
/// ```zig
/// const local = try stdx.fmt.parseIpAddress("127.0.0.1:8080");
/// const loopback = try stdx.fmt.parseIpAddress("::1"); // The port is 0.
/// const server = try stdx.fmt.parseIpAddress("[::1]:443");
/// ```
///
/// An IPv6 address with a port needs the brackets. `std.Io.net.IpAddress.parseLiteral`
/// does not accept an IPv6 address without brackets, and this function does.
///
/// Returns the address. The port is 0 when the text has none.
///
/// Errors:
/// - `error.InvalidAddress`: the text is not an address. A host name and an IPv6
///   zone, such as `%en0`, are also this error.
/// - `error.InvalidPort`: the port is not a number from 0 to 65535.
pub fn parseIpAddress(
    /// The full text, with no spaces around it.
    text: []const u8,
) ParseIpAddressError!std.Io.net.IpAddress {
    // Two colons show a bare IPv6 address. IPv4 with a port has only one.
    const is_bare_ip6 = !std.mem.startsWith(u8, text, "[") and std.mem.count(u8, text, ":") > 1;
    if (is_bare_ip6) return std.Io.net.IpAddress.parseIp6(text, 0) catch error.InvalidAddress;

    return std.Io.net.IpAddress.parseLiteral(text);
}

/// Reads text into a value of `T`. `stdx.flags`, `stdx.grammars.csv` and `stdx.grammars.env` read
/// their fields with it.
///
/// ```zig
/// const port = try stdx.fmt.parseValue(u16, "8080");
/// const wait = try stdx.fmt.parseValue(std.Io.Duration, "30s");
/// ```
///
/// `T` can be `[]const u8`, which gives `text` itself, a `bool`, a whole number,
/// a float, an enum, `std.Io.Duration`, `std.Io.net.IpAddress`,
/// `stdx.mem.ByteSize`, or a type with `pub fn parse([]const u8)`. An optional is not permitted: the caller decides
/// what an absent value is.
///
/// Returns the value. Text in the result points into `text`.
///
/// Errors:
/// - `error.UnknownName`: no tag of the enum has this name.
/// - The errors of the parser of `T`, such as `error.InvalidCharacter` and
///   `error.Overflow`.
///
/// The error set is inferred, because `T` can have its own `parse` function.
/// One named set cannot hold the errors of each such function.
pub fn parseValue(
    /// The type of the value.
    comptime T: type,
    /// The full text.
    text: []const u8,
) !T {
    if (T == []const u8) return text;
    if (T == bool) return parseBool(text, .{});
    if (T == std.Io.Duration) return parseDuration(text);
    if (T == mem.ByteSize) return parseByteSize(text);
    // Before the switch: the `parse` of this type also needs a port.
    if (T == std.Io.net.IpAddress) return parseIpAddress(text);

    switch (@typeInfo(T)) {
        .int => return parseDecimal(T, text),
        .float => return parseFloat(T, text),
        .@"enum" => {
            if (@hasDecl(T, "parse")) return T.parse(text);
            return std.meta.stringToEnum(T, text) orelse error.UnknownName;
        },
        .@"struct", .@"union" => {
            if (@hasDecl(T, "parse")) return T.parse(text);
            @compileError("parseValue: " ++ @typeName(T) ++ " has no parse function");
        },
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => @compileError("parseValue: unsupported type " ++ @typeName(T)),
    }
}

/// Parses a base 10 integer. The text is digits, with one `-` in front for a
/// signed `T`. Unlike `std.fmt.parseInt`, it refuses `+` and `_`. It accepts
/// leading zeros.
///
/// ```zig
/// const port = try stdx.fmt.parseDecimal(u16, "8080");
/// ```
///
/// Returns the number. The build fails if `T` is not an integer type.
///
/// Errors, with the names of `std.fmt.parseInt`:
/// - `error.InvalidCharacter`: any other text, and empty text.
/// - `error.Overflow`: a number that `T` cannot hold.
pub fn parseDecimal(
    /// An integer type, signed or unsigned.
    comptime T: type,
    /// The full text, with no spaces around it.
    text: []const u8,
) ParseDecimalError!T {
    const is_signed = @typeInfo(T).int.signedness == .signed;
    const has_minus = is_signed and text.len > 0 and text[0] == '-';
    const digits = text[@intFromBool(has_minus)..];

    if (digits.len == 0) return error.InvalidCharacter;

    for (digits) |byte| {
        if (!std.ascii.isDigit(byte)) return error.InvalidCharacter;
    }

    return std.fmt.parseInt(T, text, 10);
}

/// Parses a decimal number, such as `-12.5e3`. The text is digits with one
/// optional `-` in front, then an optional fraction and an optional exponent. A
/// number that is too near zero for `T` gives zero.
///
/// ```zig
/// const ratio = try stdx.fmt.parseFloat(f64, "0.5");
/// ```
///
/// Returns the number, which is always finite. The build fails if `T` is not a
/// float type.
///
/// Errors:
/// - `error.InvalidCharacter`: any other text, such as `nan`, `+1` or `.5`.
/// - `error.Overflow`: a number that is too large for `T`.
pub fn parseFloat(
    /// A float type.
    comptime T: type,
    /// The full text, with no spaces around it.
    text: []const u8,
) ParseFloatError!T {
    if (!isDecimalNumber(text)) return error.InvalidCharacter;

    // `std` rounds many `f80` numbers wrongly, and reads `f128` correctly.
    const Read = if (T == f80) f128 else T;
    const value: T = @floatCast(std.fmt.parseFloat(Read, text) catch return error.InvalidCharacter);
    if (!std.math.isFinite(value)) return error.Overflow;

    return value;
}

/// Tells if `text` has the form that `parseFloat` accepts.
///
/// Returns `true` for a correct form, also when the number is too large.
fn isDecimalNumber(
    /// The full text.
    text: []const u8,
) bool {
    var rest = if (std.mem.startsWith(u8, text, "-")) text[1..] else text;

    rest = skipDigits(rest) orelse return false;
    if (std.mem.startsWith(u8, rest, ".")) rest = skipDigits(rest[1..]) orelse return false;
    if (rest.len > 0 and (rest[0] == 'e' or rest[0] == 'E')) {
        rest = rest[1..];
        if (rest.len > 0 and (rest[0] == '+' or rest[0] == '-')) rest = rest[1..];
        rest = skipDigits(rest) orelse return false;
    }

    return rest.len == 0;
}

/// The text after the digits at the start, or null if it starts with no digit.
fn skipDigits(
    /// The text to look at.
    text: []const u8,
) ?[]const u8 {
    const count = digitCount(text);

    return if (count == 0) null else text[count..];
}

/// Returns the number of digits at the start of `text`.
fn digitCount(
    /// The text to look at.
    text: []const u8,
) usize {
    for (text, 0..) |byte, index| {
        if (!std.ascii.isDigit(byte)) return index;
    }

    return text.len;
}

/// Parses a duration, such as `300ms`, `1.5h` or `2h45m`.
///
/// ```zig
/// const timeout = try stdx.fmt.parseDuration("1m30s");
/// ```
///
/// The text is one optional `-`, then one or more parts. A part is a number and
/// a unit. The units are `ns`, `us`, `µs`, `ms`, `s`, `m`, `h`, `d` (24 hours),
/// `w` (7 days) and `y` (365 days). The text `0` needs no unit. A fraction of a
/// nanosecond is removed.
///
/// Returns the duration. A `-` in front makes it negative.
///
/// Errors:
/// - `error.InvalidCharacter`: any other text, and a number with no unit.
/// - `error.Overflow`: the duration is too large.
pub fn parseDuration(
    /// The full text, with no spaces around it.
    text: []const u8,
) ParseDurationError!std.Io.Duration {
    const is_negative = std.mem.startsWith(u8, text, "-");
    var rest = text[@intFromBool(is_negative)..];

    if (std.mem.eql(u8, rest, "0")) return .zero;
    if (rest.len == 0) return error.InvalidCharacter;

    var total: u96 = 0;
    // Each part removes at least two bytes, so the loop ends.
    while (rest.len > 0) total = std.math.add(u96, total, try takePart(&rest)) catch return error.Overflow;

    const magnitude = std.math.cast(i96, total) orelse return error.Overflow;

    return .{ .nanoseconds = if (is_negative) -magnitude else magnitude };
}

/// Removes one number and its unit from the start of `rest`, and returns the
/// nanoseconds.
///
/// Errors:
/// - `error.InvalidCharacter`: `rest` does not start with a number and a unit.
/// - `error.Overflow`: the nanoseconds do not fit in a `u96`.
fn takePart(
    /// The text that is not read yet. It changes.
    rest: *[]const u8,
) ParseDurationError!u96 {
    const whole = rest.*[0..digitCount(rest.*)];
    if (whole.len == 0) return error.InvalidCharacter;

    var tail = rest.*[whole.len..];
    var fraction: []const u8 = "";
    if (std.mem.startsWith(u8, tail, ".")) {
        fraction = tail[1..][0..digitCount(tail[1..])];
        if (fraction.len == 0) return error.InvalidCharacter;
        tail = tail[1 + fraction.len ..];
    }

    const unit = for (duration_units) |unit| {
        if (std.mem.startsWith(u8, tail, unit.name)) break unit;
    } else return error.InvalidCharacter;
    rest.* = tail[unit.name.len..];

    const count = std.fmt.parseInt(u96, whole, 10) catch return error.Overflow;
    const whole_ns = std.math.mul(u96, count, unit.ns) catch return error.Overflow;

    return std.math.add(u96, whole_ns, fractionOf(unit.ns, fraction)) catch error.Overflow;
}

/// `unit_size` times `0.<digits>`, rounded down. It is exact for any number of
/// digits, because it divides by 10 one digit at a time, from the last.
///
/// Returns the part of the unit.
fn fractionOf(
    /// The size of one unit, such as its nanoseconds or bytes.
    unit_size: u96,
    /// The digits after the point. They can be empty.
    digits: []const u8,
) u96 {
    var result: u96 = 0;
    var index = digits.len;
    while (index > 0) {
        index -= 1;
        result = (@as(u96, digits[index] - '0') * unit_size + result) / 10;
    }

    return result;
}

/// The names of the units of `parseByteSize`.
const byte_units = [_]struct { name: []const u8, unit: mem.ByteSize.Unit }{
    .{ .name = "B", .unit = .b },
    // `std` writes `kB`, and `KB` is also common.
    .{ .name = "kB", .unit = .kb },
    .{ .name = "KB", .unit = .kb },
    .{ .name = "MB", .unit = .mb },
    .{ .name = "GB", .unit = .gb },
    .{ .name = "TB", .unit = .tb },
    .{ .name = "PB", .unit = .pb },
    .{ .name = "EB", .unit = .eb },
    .{ .name = "KiB", .unit = .kib },
    .{ .name = "MiB", .unit = .mib },
    .{ .name = "GiB", .unit = .gib },
    .{ .name = "TiB", .unit = .tib },
    .{ .name = "PiB", .unit = .pib },
    .{ .name = "EiB", .unit = .eib },
};

/// Parses a byte size, such as `512B`, `10MB` or `1.5GiB`.
///
/// ```zig
/// const limit = try stdx.fmt.parseByteSize("64KiB"); // limit.bytes == 65_536
/// ```
///
/// The text is a number and then a unit, with no space. `kB`, `MB`, `GB`, `TB`,
/// `PB` and `EB` are powers of 1000. `KiB`, `MiB`, `GiB`, `TiB`, `PiB` and `EiB`
/// are powers of 1024. `KB` is the same as `kB`. The text `0` needs no unit. A
/// fraction of a byte is removed.
///
/// Returns the size.
///
/// Errors:
/// - `error.InvalidCharacter`: any other text, such as `64K`, `1kb` or `-1B`.
/// - `error.Overflow`: the number of bytes does not fit in a `u64`.
pub fn parseByteSize(
    /// The full text, with no spaces.
    text: []const u8,
) ParseByteSizeError!mem.ByteSize {
    if (std.mem.eql(u8, text, "0")) return .{ .bytes = 0 };

    const whole = text[0..digitCount(text)];
    if (whole.len == 0) return error.InvalidCharacter;

    var tail = text[whole.len..];
    var fraction: []const u8 = "";
    if (std.mem.startsWith(u8, tail, ".")) {
        fraction = tail[1..][0..digitCount(tail[1..])];
        if (fraction.len == 0) return error.InvalidCharacter;
        tail = tail[1 + fraction.len ..];
    }

    const unit = for (byte_units) |entry| {
        if (std.mem.eql(u8, tail, entry.name)) break entry.unit;
    } else return error.InvalidCharacter;

    const count = std.fmt.parseInt(u64, whole, 10) catch return error.Overflow;
    const size = mem.ByteSize.of(count, unit) catch return error.Overflow;
    const part: u64 = @intCast(fractionOf(@backingInt(unit), fraction));

    return .{ .bytes = std.math.add(u64, size.bytes, part) catch return error.Overflow };
}
