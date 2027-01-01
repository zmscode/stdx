const std = @import("std");
const fmt = @import("../fmt.zig");

const testing = std.testing;
const parseBool = fmt.parseBool;
const parseByteSize = fmt.parseByteSize;
const ByteSize = @import("../../mem/mem.zig").ByteSize;
const parseDecimal = fmt.parseDecimal;
const parseDuration = fmt.parseDuration;
const parseFloat = fmt.parseFloat;
const Duration = std.Io.Duration;
const parseIpAddress = fmt.parseIpAddress;
const IpAddress = std.Io.net.IpAddress;

test parseIpAddress {
    const ip4 = try parseIpAddress("127.0.0.1:8080");
    try testing.expect(ip4.eql(&try IpAddress.parseIp4("127.0.0.1", 8080)));

    const loopback = try IpAddress.parseIp6("::1", 0);
    try testing.expect((try parseIpAddress("::1")).eql(&loopback));
    try testing.expect((try parseIpAddress("[::1]")).eql(&loopback));
    try testing.expectEqual(443, (try parseIpAddress("[::1]:443")).getPort());
    try testing.expectEqual(0, (try parseIpAddress("10.0.0.1")).getPort());
}

test "parseIpAddress refuses other text" {
    for ([_][]const u8{ "", "localhost", "256.0.0.1", "::g", "[::1", "fe80::1%en0" }) |text| {
        try testing.expectError(error.InvalidAddress, parseIpAddress(text));
    }
    try testing.expectError(error.InvalidPort, parseIpAddress("127.0.0.1:65536"));
    try testing.expectError(error.InvalidPort, parseIpAddress("[::1]:http"));
}

test "parseValue reads an IP address" {
    const address = try fmt.parseValue(IpAddress, "127.0.0.1:80");
    try testing.expectEqual(80, address.getPort());
}

test "parseValue selects the parser of the type" {
    const parseValue = fmt.parseValue;
    const Colour = @import("../../colour/colour.zig").Rgb;
    const Mode = enum { fast, slow };

    try testing.expectEqual(8080, try parseValue(u16, "8080"));
    try testing.expectEqual(1.5, try parseValue(f32, "1.5"));
    try testing.expectEqual(true, try parseValue(bool, "true"));
    try testing.expectEqual(Mode.slow, try parseValue(Mode, "slow"));
    try testing.expectEqualStrings("a b", try parseValue([]const u8, "a b"));
    try testing.expectEqual(Duration.fromSeconds(30), try parseValue(Duration, "30s"));
    try testing.expectEqual(1024, (try parseValue(ByteSize, "1KiB")).bytes);
    try testing.expectEqual(Colour.white, try parseValue(Colour, "#fff"));
    try testing.expectError(error.UnknownName, parseValue(Mode, "medium"));
    try testing.expectError(error.Overflow, parseValue(u8, "256"));
}

test parseBool {
    try testing.expectEqual(true, try parseBool("True", .{}));
    try testing.expectEqual(false, try parseBool("0", .{}));
    try testing.expectError(error.InvalidCharacter, parseBool("yes", .{}));
}

test "each spelling of a boolean" {
    for ([_][]const u8{ "true", "True", "t", "1" }) |text| {
        try testing.expectEqual(true, try parseBool(text, .{}));
    }
    for ([_][]const u8{ "false", "False", "f", "0" }) |text| {
        try testing.expectEqual(false, try parseBool(text, .{}));
    }
}

test "text that is not a boolean" {
    const bad = [_][]const u8{ "", "tRue", "TRue", "fALSE", "tru", "truee", " true", "true ", "01", "2", "yes" };

    for (bad) |text| {
        try testing.expectError(error.InvalidCharacter, parseBool(text, .{}));
    }
}

test "fuzz: parseBool accepts only its spellings" {
    try testing.fuzz({}, fuzzBool, .{});
}

fn fuzzBool(_: void, smith: *testing.Smith) !void {
    var buffer: [8]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const value = parseBool(text, .{}) catch return;
    // Each accepted text is a spelling of the value that came back.
    const spellings: [6][]const u8 = if (value) .{ "1", "t", "T", "TRUE", "true", "True" } else .{ "0", "f", "F", "FALSE", "false", "False" };

    for (spellings) |spelling| {
        if (std.mem.eql(u8, text, spelling)) return;
    }
    return error.UnexpectedSpelling;
}

test parseDecimal {
    try std.testing.expectEqual(8080, try parseDecimal(u16, "8080"));
    try std.testing.expectEqual(-5, try parseDecimal(i8, "-5"));
    try std.testing.expectError(error.InvalidCharacter, parseDecimal(u32, "1_000"));
    try std.testing.expectError(error.InvalidCharacter, parseDecimal(u32, "+5"));
}

test "the limits of the type" {
    try testing.expectEqual(255, try parseDecimal(u8, "255"));
    try testing.expectEqual(-128, try parseDecimal(i8, "-128"));
    try testing.expectEqual(7, try parseDecimal(u8, "007"));
    try testing.expectError(error.Overflow, parseDecimal(u8, "256"));
    try testing.expectError(error.Overflow, parseDecimal(i8, "128"));
    try testing.expectError(error.Overflow, parseDecimal(i8, "-129"));
}

test "text that is not a number" {
    const bad = [_][]const u8{ "", "-", "--1", "1-", " 1", "1 ", "0x10", "1.0", "_1" };

    for (bad) |text| {
        try testing.expectError(error.InvalidCharacter, parseDecimal(i32, text));
    }

    // An unsigned type has no sign.
    try testing.expectError(error.InvalidCharacter, parseDecimal(u32, "-0"));
}

test "fuzz: as std.fmt.parseInt, for text without '+' and '_'" {
    try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [24]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const actual = parseDecimal(i32, text);

    if (std.mem.findAny(u8, text, "+_") != null) {
        return testing.expectError(error.InvalidCharacter, actual);
    }

    try testing.expectEqual(std.fmt.parseInt(i32, text, 10), actual);
}

test parseFloat {
    try testing.expectEqual(-12500, try parseFloat(f64, "-12.5e3"));
    try testing.expectError(error.InvalidCharacter, parseFloat(f64, "nan"));
    try testing.expectError(error.Overflow, parseFloat(f64, "1e999"));
}

test "the forms of a float" {
    try testing.expectEqual(7, try parseFloat(f32, "007"));
    try testing.expectEqual(0.25, try parseFloat(f32, "25E-2"));
    try testing.expectEqual(100, try parseFloat(f32, "1e+2"));
    try testing.expectEqual(0, try parseFloat(f64, "1e-999"));
    try testing.expectError(error.Overflow, parseFloat(f32, "1e39"));
    try testing.expectError(error.Overflow, parseFloat(f64, "-1e999"));
}

test "text that std.fmt.parseFloat accepts, and parseFloat does not" {
    const bad = [_][]const u8{ "nan", "inf", "-Infinity", "0x1p4", "1_000.5", "+1.5", ".5", "5.", "" };
    const more = [_][]const u8{ "-", "1e", "1e+", "1.e2", "1.5.5", " 1", "1 ", "--1" };

    for (bad ++ more) |text| {
        try testing.expectError(error.InvalidCharacter, parseFloat(f64, text));
    }
}

test "fuzz: parseFloat as std.fmt.parseFloat, or an error" {
    try testing.fuzz({}, fuzzFloat, .{});
}

fn fuzzFloat(_: void, smith: *testing.Smith) !void {
    var buffer: [32]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const value = parseFloat(f64, text) catch return;

    try testing.expect(std.math.isFinite(value));
    try testing.expectEqual(try std.fmt.parseFloat(f64, text), value);
}

fn expectNanoseconds(expected: i96, text: []const u8) !void {
    try testing.expectEqual(expected, (try parseDuration(text)).nanoseconds);
}

test parseDuration {
    try testing.expectEqual(Duration.fromSeconds(90), try parseDuration("1m30s"));
    try testing.expectEqual(Duration.fromMilliseconds(-1500), try parseDuration("-1.5s"));
    try testing.expectError(error.InvalidCharacter, parseDuration("30"));
}

test "each unit of a duration" {
    try expectNanoseconds(1, "1ns");
    try expectNanoseconds(2_000, "2us");
    try expectNanoseconds(2_000, "2\u{b5}s");
    try expectNanoseconds(2_000, "2\u{3bc}s");
    try expectNanoseconds(3 * std.time.ns_per_ms, "3ms");
    try expectNanoseconds(4 * std.time.ns_per_s, "4s");
    try expectNanoseconds(5 * std.time.ns_per_min, "5m");
    try expectNanoseconds(6 * std.time.ns_per_hour, "6h");
    try expectNanoseconds(2 * std.time.ns_per_day, "2d");
    try expectNanoseconds(std.time.ns_per_week, "1w");
    try expectNanoseconds(365 * std.time.ns_per_day, "1y");
    try expectNanoseconds(0, "0");
    try expectNanoseconds(0, "-0");
}

test "a fraction of a duration is exact, and rounds down" {
    try expectNanoseconds(1, "1.9999999999999999999ns");
    try expectNanoseconds(20 * std.time.ns_per_min - 1, "0.3333333333333333333h");
    try expectNanoseconds(5400 * std.time.ns_per_s, "1.5h");
}

test "text that is not a duration" {
    const bad = [_][]const u8{ "", "-", "s", "1", "00", "1x", "+1s", ".5s", "5.s", "1s ", " 1s", "1h30", "1S", "--1s" };

    for (bad) |text| {
        try testing.expectError(error.InvalidCharacter, parseDuration(text));
    }
}

test "a duration that is too large" {
    try testing.expectError(error.Overflow, parseDuration("999999999999999999999999999999ns"));
    try testing.expectError(error.Overflow, parseDuration("9999999999999999999y"));
    // Each part fits, and the sum does not.
    try testing.expectError(error.Overflow, parseDuration("39614081257132168796771975167ns1ns"));
}

test "parseDuration reads what std.Io.Duration writes" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();

    for (0..1000) |_| {
        // `std` writes three decimals at most. From 1 s, it loses what is less
        // than 1 ms, so use whole milliseconds.
        const milliseconds = random.int(i64) >> random.int(u6);
        const duration: Duration = .{ .nanoseconds = @as(i96, milliseconds) * std.time.ns_per_ms };
        var buffer: [64]u8 = undefined;
        const text = try std.mem.print(&buffer, "{f}", .{duration});

        try testing.expectEqual(duration, try parseDuration(text));
    }
}

test "fuzz: parseDuration gives a duration or an error" {
    try testing.fuzz({}, fuzzDuration, .{});
}

fn fuzzDuration(_: void, smith: *testing.Smith) !void {
    var buffer: [48]u8 = undefined;
    _ = parseDuration(buffer[0..smith.slice(&buffer)]) catch return;
}

test "parseBool with ignore_case" {
    const options: fmt.ParseBoolOptions = .{ .ignore_case = true };

    for ([_][]const u8{ "tRuE", "TRUE", "T", "1" }) |text| {
        try testing.expectEqual(true, try parseBool(text, options));
    }
    for ([_][]const u8{ "fAlSe", "FALSE", "F", "0" }) |text| {
        try testing.expectEqual(false, try parseBool(text, options));
    }
    for ([_][]const u8{ "", "yes", "on", "tru", " true", "01" }) |text| {
        try testing.expectError(error.InvalidCharacter, parseBool(text, options));
    }
}

fn expectBytes(expected: u64, text: []const u8) !void {
    try testing.expectEqual(expected, (try parseByteSize(text)).bytes);
}

test parseByteSize {
    try expectBytes(65_536, "64KiB");
    try expectBytes(1_500_000, "1.5MB");
    try testing.expectError(error.InvalidCharacter, parseByteSize("64K"));
}

test "each unit of a byte size" {
    try expectBytes(0, "0");
    try expectBytes(7, "7B");
    try expectBytes(1000, "1kB");
    try expectBytes(1000, "1KB");
    try expectBytes(1024, "1KiB");

    var decimal: u64 = 1000;
    var binary: u64 = 1024;
    for ([_][]const u8{ "1MB", "1GB", "1TB", "1PB", "1EB" }, [_][]const u8{ "1MiB", "1GiB", "1TiB", "1PiB", "1EiB" }) |si, iec| {
        decimal *= 1000;
        binary *= 1024;
        try expectBytes(decimal, si);
        try expectBytes(binary, iec);
    }
}

test "a fraction of a byte is removed" {
    try expectBytes(1, "1.9B");
    try expectBytes(1536, "1.5KiB");
    try expectBytes(1023, "0.9999999999999999999KiB");
}

test "text that is not a byte size" {
    const bad = [_][]const u8{ "", "B", "1", "00", "-1B", "+1B", "1 kB", "1kb", "1Kib", "1k", "1_000B", ".5kB", "5.kB", "1.B", "1BB", "0x1B" };

    for (bad) |text| {
        try testing.expectError(error.InvalidCharacter, parseByteSize(text));
    }
}

test "a byte size that is too large" {
    try expectBytes(std.math.maxInt(u64), "18446744073709551615B");
    try testing.expectError(error.Overflow, parseByteSize("18446744073709551616B"));
    try testing.expectError(error.Overflow, parseByteSize("19EB"));
    // The whole part fits, and the fraction goes over the limit.
    try testing.expectError(error.Overflow, parseByteSize("18.5EB"));
}

test "parseByteSize reads what ByteSize writes, with no loss" {
    var prng: std.Random.DefaultPrng = .init(testing.random_seed);
    const random = prng.random();

    for (0..1000) |index| {
        // Every second size is a whole number of some unit.
        var size: ByteSize = .{ .bytes = random.int(u64) >> random.int(u6) };
        if (index % 2 == 0) size.bytes -= size.bytes % @backingInt(random.enumValue(ByteSize.Unit));
        var buffer: [32]u8 = undefined;
        const text = try std.mem.print(&buffer, "{f}", .{size});

        try testing.expectEqual(size, try parseByteSize(text));
    }
}

test "fuzz: parseByteSize gives a size or an error" {
    try testing.fuzz({}, fuzzByteSize, .{});
}

fn fuzzByteSize(_: void, smith: *testing.Smith) !void {
    var buffer: [32]u8 = undefined;
    _ = parseByteSize(buffer[0..smith.slice(&buffer)]) catch return;
}

test "parseColour reads the short and the long form" {
    const short = try fmt.parseColour("#F80");
    try testing.expectEqual(0xff, short.r);
    try testing.expectEqual(0x88, short.g);
    try testing.expectEqual(0, short.b);
    try testing.expectEqualDeep(short, try fmt.parseColour("#ff8800"));
    for ([_][]const u8{ "", "ff8800", "#ff88", "#gg8800", "#ff880000" }) |text| {
        try testing.expectError(error.InvalidColour, fmt.parseColour(text));
    }
}
