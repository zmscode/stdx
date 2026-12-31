const std = @import("std");
const Uuid = @import("../Uuid.zig");
const testingx = @import("../../testing/testing.zig");

// The types already rule out wrong lengths and field widths. The tests cover
// what they cannot: the values, the order and the text that is refused.

/// The example of RFC 9562 §A.6.
const example_text = "017f22e2-79b0-7cc3-98c4-dc0c0c07398f";

test "v7 gives the example of RFC 9562" {
    // The first nanosecond of the fraction 0xcc3.
    const rest_ns = (0xcc3 * std.time.ns_per_ms + 4095) / 4096;
    const unix_ns = 1_645_557_742_000 * std.time.ns_per_ms + rest_ns;
    var random: [8]u8 = undefined;
    std.mem.writeInt(u64, &random, 0x18c4dc0c0c07398f, .big);

    const id: Uuid = .v7(unix_ns, random);

    try std.testing.expectEqualStrings(example_text, &id.toText(.lower));
    try std.testing.expectEqual(1_645_557_742_000, id.unixMs());
}

test "v4 and v7 overwrite only the version and variant bits" {
    const ones: [Uuid.byte_len]u8 = @splat(0xff);

    try std.testing.expectEqualStrings(
        "ffffffff-ffff-4fff-bfff-ffffffffffff",
        &Uuid.v4(ones).toText(.lower),
    );
    try std.testing.expectEqualStrings(
        "00000000-0000-7000-bfff-ffffffffffff",
        &Uuid.v7(0, ones[0..8].*).toText(.lower),
    );
}

test "a later v7 is greater, whatever the random bits" {
    const earlier: Uuid = .v7(1_000, @splat(0xff));
    const later: Uuid = .v7(1_245, @splat(0));

    try std.testing.expectEqual(.lt, earlier.order(later));
}

test "parse reads back what toText writes" {
    try testingx.check({}, checkRoundTrip, .{});
}

fn checkRoundTrip(_: void, gen: *testingx.Gen) !void {
    const id = Uuid.fromInt(gen.value(u64) | @as(u128, gen.value(u64)) << 64);

    for ([_]std.fmt.Case{ .lower, .upper }) |case| {
        try std.testing.expect(id.eql(try Uuid.parse(&id.toText(case))));
    }
}

test "parse refuses other text" {
    const cases = [_]struct { text: []const u8, expected: Uuid.ParseError }{
        .{ .text = example_text[1..], .expected = error.InvalidLength },
        .{ .text = example_text ++ "0", .expected = error.InvalidLength },
        .{ .text = "017f22e2_79b0-7cc3-98c4-dc0c0c07398f", .expected = error.InvalidSeparator },
        .{ .text = "g17f22e2-79b0-7cc3-98c4-dc0c0c07398f", .expected = error.InvalidDigit },
        .{ .text = "+17f22e2-79b0-7cc3-98c4-dc0c0c07398f", .expected = error.InvalidDigit },
    };

    for (cases) |case| {
        errdefer std.debug.print("text \"{s}\"\n", .{case.text});

        try std.testing.expectError(case.expected, Uuid.parse(case.text));
    }

    try std.testing.expectError(
        error.InvalidDigit,
        Uuid.parseLowercase("017F22E2-79b0-7cc3-98c4-dc0c0c07398f"),
    );
}

test "version needs the variant of the RFC" {
    try std.testing.expectEqual(null, Uuid.nil.version());
    try std.testing.expectEqual(.v7, (try Uuid.parse(example_text)).version());
    try std.testing.expectEqual(null, Uuid.v4(@splat(0)).unixMs());
}

test "generated UUIDs have their version" {
    try std.testing.expectEqual(.v4, Uuid.generateV4(std.testing.io).version());
    try std.testing.expectEqual(.v7, (try Uuid.generateV7(std.testing.io)).version());
}

test "{f} writes lowercase text" {
    try std.testing.expectFmt(example_text, "{f}", .{try Uuid.parse(example_text)});
}

test "JSON round trip" {
    const id = try Uuid.parse(example_text);

    const json = try std.json.Stringify.valueAlloc(std.testing.allocator, id, .{});
    defer std.testing.allocator.free(json);

    try std.testing.expectEqualStrings("\"" ++ example_text ++ "\"", json);

    const parsed = try std.json.parseFromSlice(Uuid, std.testing.allocator, json, .{});
    defer parsed.deinit();

    try std.testing.expect(id.eql(parsed.value));
}

test "toInt, fromInt and toLayout agree with the text" {
    const id = try Uuid.parse(example_text);

    try std.testing.expect(id.eql(.fromInt(id.toInt())));
    try std.testing.expectEqual(0x017f22e279b0, id.toLayout().high);
    try std.testing.expectEqual(0xcc3, id.toLayout().middle);
    try std.testing.expectEqual(Uuid.rfc_variant, id.toLayout().variant);
}

test "isHyphenIndex marks the four hyphens" {
    for (example_text, 0..) |byte, index| {
        try std.testing.expectEqual(byte == '-', Uuid.isHyphenIndex(index));
    }
}
