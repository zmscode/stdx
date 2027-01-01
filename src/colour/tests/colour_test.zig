const std = @import("std");
const colour = @import("../colour.zig");
const Rgb = colour.Rgb;
const Rgba = colour.Rgba;
const Oklab = colour.Oklab;
const testing = std.testing;

const orange: Rgb = .{ .r = 255, .g = 136, .b = 0 };

test "parse reads the short and the long form" {
    try testing.expectEqual(orange, try Rgb.parse("#ff8800"));
    try testing.expectEqual(orange, try Rgb.parse("#FF8800"));
    try testing.expectEqual(orange, try Rgb.parse("#f80"));
}

test "parse refuses other forms" {
    for ([_][]const u8{ "", "#", "ff8800", "#ff88", "#ff88000", "#gg8800", "#+f8800", " #f80" }) |text| {
        try testing.expectError(error.InvalidColour, Rgb.parse(text));
    }
}

test "format writes six small digits" {
    var buffer: [16]u8 = undefined;
    try testing.expectEqualStrings("#ff8800", try std.fmt.bufPrint(&buffer, "{f}", .{orange}));
    try testing.expectEqualStrings("#000000", try std.fmt.bufPrint(&buffer, "{f}", .{Rgb.black}));
}

test "Rgba reads each form and writes eight digits" {
    try testing.expectEqual(Rgba{ .r = 255, .g = 136, .b = 0 }, try Rgba.parse("#f80"));
    try testing.expectEqual(Rgba{ .r = 255, .g = 136, .b = 0 }, try Rgba.parse("#ff8800"));
    try testing.expectEqual(Rgba{ .r = 255, .g = 136, .b = 0, .a = 136 }, try Rgba.parse("#f808"));
    try testing.expectEqual(Rgba{ .r = 255, .g = 136, .b = 0, .a = 128 }, try Rgba.parse("#ff880080"));

    var buffer: [16]u8 = undefined;
    const half: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 128 };
    try testing.expectEqualStrings("#00000080", try std.fmt.bufPrint(&buffer, "{f}", .{half}));
}

test "Rgba refuses other forms" {
    for ([_][]const u8{ "", "#ff", "#ff88g", "#ff88000", "#ff8800g0", "#ff8800000", "ff880080" }) |text| {
        try testing.expectError(error.InvalidColour, Rgba.parse(text));
    }
}

test "over covers the background by the alpha part" {
    var shade: Rgba = .{ .r = 255, .g = 136, .b = 0, .a = 0 };
    try testing.expectEqual(Rgb.white, shade.over(.white));
    shade.a = 255;
    try testing.expectEqual(orange, shade.over(.white));
    shade.a = 128;
    try testing.expectEqual(Rgb{ .r = 255, .g = 195, .b = 127 }, shade.over(.white));
}

test "OKLab keeps each colour of a sample" {
    var r: u32 = 0;
    while (r < 256) : (r += 15) {
        var g: u32 = 0;
        while (g < 256) : (g += 15) {
            var b: u32 = 0;
            while (b < 256) : (b += 15) {
                const start: Rgb = .{ .r = @intCast(r), .g = @intCast(g), .b = @intCast(b) };
                try testing.expectEqual(start, Oklab.fromRgb(start).toRgb());
            }
        }
    }
}

test "mix keeps its ends and gives even lightness" {
    try testing.expectEqual(Rgb.black, Rgb.mix(.black, orange, 0));
    try testing.expectEqual(orange, Rgb.mix(.black, orange, 1));
    try testing.expectEqual(Rgb{ .r = 99, .g = 99, .b = 99 }, Rgb.mix(.black, .white, 0.5));
}

test "contrast is from 1 to 21, in each order" {
    try testing.expectApproxEqAbs(21, Rgb.contrast(.black, .white), 0.001);
    try testing.expectApproxEqAbs(21, Rgb.contrast(.white, .black), 0.001);
    try testing.expectApproxEqAbs(1, orange.contrast(orange), 0.001);
}

test "toIndexed gives the same colour for each number from 16" {
    for (16..256) |index| {
        const parts = Rgb.fromIndexed(@intCast(index));
        try testing.expectEqual(parts, Rgb.fromIndexed(parts.toIndexed()));
    }
}

test "toIndexed selects a near colour" {
    try testing.expectEqual(208, orange.toIndexed());
    try testing.expectEqual(16, Rgb.black.toIndexed());
    try testing.expectEqual(231, Rgb.white.toIndexed());
    try testing.expectEqual(244, (Rgb{ .r = 128, .g = 128, .b = 128 }).toIndexed());
}

test "toBasic gives each basic colour back" {
    for (std.enums.values(colour.BasicColour)) |basic| {
        try testing.expectEqual(basic, basic.rgb().toBasic());
    }
}

test "fuzz: parse accepts only what format can write again" {
    try testing.fuzz({}, fuzzParse, .{});
}

fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var buffer: [8]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    const parsed = Rgb.parse(text) catch return;

    var written: [7]u8 = undefined;
    const again = try std.fmt.bufPrint(&written, "{f}", .{parsed});
    try testing.expectEqual(parsed, try Rgb.parse(again));
}
