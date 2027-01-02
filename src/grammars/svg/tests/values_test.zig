//! Tests of the values of `stdx.grammars.svg`.

const std = @import("std");
const testing = std.testing;
const svg = @import("../svg.zig");

/// Writes each step of path data, and then `!` for an error.
fn render(text: []const u8, buffer: []u8) ![]const u8 {
    var out: std.Io.Writer = .fixed(buffer);
    var path: svg.PathData = .init(text);
    // Each command takes a byte or more.
    for (0..text.len + 1) |_| {
        const step = path.next() catch {
            try out.writeAll("!");
            return out.buffered();
        } orelse return out.buffered();
        try out.print("{f};", .{step});
    }
    return error.NoEnd;
}

fn expectPath(text: []const u8, expected: []const u8) !void {
    var buffer: [1024]u8 = undefined;
    try testing.expectEqualStrings(expected, try render(text, &buffer));
}

test "PathData reads each command" {
    try expectPath("M1 2L3 4H5V6C1 2 3 4 5 6S1 2 3 4Q1 2 3 4T1 2A1 2 30 0 1 4 5Z", "M 1 2;L 3 4;H 5;V 6;C 1 2 3 4 5 6;S 1 2 3 4;Q 1 2 3 4;T 1 2;A 1 2 30 0 1 4 5;Z;");
    try expectPath("m1 2l3 4z m1 1", "m 1 2;l 3 4;z;m 1 1;");
    try expectPath("", "");
    try expectPath("  \n ", "");
}

test "PathData repeats commands, and reads numbers that touch" {
    try expectPath("M1 2 3 4 5 6", "M 1 2;L 3 4;L 5 6;");
    try expectPath("m1,2 3,4", "m 1 2;l 3 4;");
    try expectPath("M1.5.5-1-2+3e1.5", "M 1.5 0.5;L -1 -2;L 30 0.5;");
    try expectPath("M0 0H1 2 3", "M 0 0;H 1;H 2;H 3;");
    // The flags of an arc need no space.
    try expectPath("M0 0a25,25 0 0110,20", "M 0 0;a 25 25 0 0 1 10 20;");
}

test "PathData keeps the commands before an error" {
    try expectPath("L1 2", "!");
    try expectPath("1 2", "!");
    try expectPath("M1", "!");
    try expectPath("M1 2 3", "M 1 2;!");
    try expectPath("M1 2,", "M 1 2;!");
    try expectPath("M1 2,L3 4", "M 1 2;!");
    try expectPath("M,1 2", "!");
    try expectPath("M1,,2", "!");
    try expectPath("M1 2 X 3", "M 1 2;!");
    try expectPath("M1 2Z3 4", "M 1 2;Z;!");
    try expectPath("M0 0A1 1 0 2 0 1 1", "M 0 0;!");
    try expectPath("M1e99 0", "!");
}

test "Transform reads and writes each function" {
    const cases = [_][2][]const u8{
        .{ "matrix(1,2,3,4,5,6)", "matrix(1 2 3 4 5 6)" },
        .{ " translate ( 1 ) ", "translate(1 0)" },
        .{ "scale(2)", "scale(2 2)" },
        .{ "rotate(45 1 2)", "rotate(45 1 2)" },
        .{ "skewX(.5)", "skewX(0.5)" },
        .{ "skewY(-1e1)", "skewY(-10)" },
    };
    for (cases) |case| {
        var buffer: [64]u8 = undefined;
        const found: svg.Transform = try .parse(case[0]);
        try testing.expectEqualStrings(case[1], try std.fmt.bufPrint(&buffer, "{f}", .{found}));
    }
    for ([_][]const u8{ "", "scale()", "scale(1 2 3)", "rotate(1 2)", "matrix(1)", "turn(1)", "scale(1", "scale 1", "scale(1),", "scale(1) x" }) |text| {
        try testing.expectError(error.InvalidTransform, svg.Transform.parse(text));
    }
}

test "parseTransform applies the functions from the right" {
    const matrix = try svg.parseTransform("translate(10, 20) scale(2), rotate(90)");
    const moved = matrix.apply(.{ 1, 0, 1 });

    try testing.expectApproxEqAbs(10, moved[0], 1e-5);
    try testing.expectApproxEqAbs(22, moved[1], 1e-5);

    // A turn round a point does not move that point.
    const turned = (try svg.parseTransform("rotate(73 5 6)")).apply(.{ 5, 6, 1 });
    try testing.expectApproxEqAbs(5, turned[0], 1e-5);
    try testing.expectApproxEqAbs(6, turned[1], 1e-5);
}

test "ViewBox, Length, Points and Style read their forms" {
    const box: svg.ViewBox = try .parse(" -1,0 10 5.5 ");
    try testing.expectEqual(svg.ViewBox{ .x = -1, .width = 10, .height = 5.5 }, box);
    try testing.expectEqual(9, box.rect().right());
    for ([_][]const u8{ "0 0 1", "0 0 -1 1", "0 0 1 1 1", "" }) |text| {
        try testing.expectError(error.InvalidViewBox, svg.ViewBox.parse(text));
    }

    try testing.expectEqual(svg.Length{ .value = 2, .unit = .em }, try svg.Length.parse("2em"));
    try testing.expectEqual(svg.Length{ .value = 100 }, try svg.Length.parse("1e2"));
    try testing.expectEqual(96, (try svg.Length.parse("1in")).pixels().?);
    try testing.expectEqual(null, (try svg.Length.parse("50%")).pixels());
    for ([_][]const u8{ "", "px", "1 px", "1q", "1percent", "1none" }) |text| {
        try testing.expectError(error.InvalidLength, svg.Length.parse(text));
    }

    var points: svg.Points = .init(" 0,0 1-2, 3 4 5");
    try testing.expectEqual(svg.Point{ .x = 0, .y = 0 }, (try points.next()).?);
    try testing.expectEqual(svg.Point{ .x = 1, .y = -2 }, (try points.next()).?);
    try testing.expectEqual(svg.Point{ .x = 3, .y = 4 }, (try points.next()).?);
    try testing.expectError(error.InvalidPoints, points.next());

    var style: svg.Style = .init(" fill : red ;; bad ; font-family: 'a;b'; stroke:url(data:x;y)");
    const expected = [_][2][]const u8{ .{ "fill", "red" }, .{ "font-family", "'a;b'" }, .{ "stroke", "url(data:x;y)" } };
    for (expected) |pair| {
        const found = style.next().?;
        try testing.expectEqualStrings(pair[0], found.name);
        try testing.expectEqualStrings(pair[1], found.value);
    }
    try testing.expectEqual(null, style.next());
}

test "Paint reads each form of colour" {
    const cases = [_]struct { []const u8, [4]u8 }{
        .{ "#f80", .{ 255, 136, 0, 255 } },
        .{ "#ff880080", .{ 255, 136, 0, 128 } },
        .{ "RebeccaPurple", .{ 102, 51, 153, 255 } },
        .{ "lightgoldenrodyellow", .{ 250, 250, 210, 255 } },
        .{ "transparent", .{ 0, 0, 0, 0 } },
        .{ "rgb(1,2,3)", .{ 1, 2, 3, 255 } },
        .{ "rgba( 300 , -1, 0, 0.5)", .{ 255, 0, 0, 128 } },
        .{ "rgb(100% 50% 0% / 20%)", .{ 255, 128, 0, 51 } },
        .{ "hsl(0, 100%, 50%)", .{ 255, 0, 0, 255 } },
        .{ "hsl(120 100% 25%)", .{ 0, 128, 0, 255 } },
        .{ "HSLA(240,100%,50%,1)", .{ 0, 0, 255, 255 } },
        .{ "hsl(-120, 0%, 100%)", .{ 255, 255, 255, 255 } },
    };
    for (cases) |case| {
        const found = (try svg.Paint.parse(case[0])).colour;
        errdefer std.debug.print("text: {s}\n", .{case[0]});
        try testing.expectEqual(case[1], .{ found.r, found.g, found.b, found.a });
    }
    try testing.expectEqual(.none, try svg.Paint.parse(" None "));
    try testing.expectEqual(.current_colour, try svg.Paint.parse("currentcolor"));
    try testing.expectEqualStrings("#a", (try svg.Paint.parse("url( '#a' )")).url);
    for ([_][]const u8{ "", "reddish", "#12", "rgb(1,2)", "rgb(1,2,3,4,5)", "lab(1 2 3)", "url()", "url(#a) red", "url(a b)" }) |text| {
        try testing.expectError(error.InvalidPaint, svg.Paint.parse(text));
    }
}

test "Paint reads back what it writes" {
    var buffer: [64]u8 = undefined;
    for (0..256) |alpha| {
        const paint: svg.Paint = .{ .colour = .{ .r = 1, .g = 2, .b = 3, .a = @intCast(alpha) } };
        const written = try std.fmt.bufPrint(&buffer, "{f}", .{paint});
        try testing.expectEqual(paint, try svg.Paint.parse(written));
    }
    for ([_]svg.Paint{ .none, .current_colour }) |paint| {
        const written = try std.fmt.bufPrint(&buffer, "{f}", .{paint});
        try testing.expectEqual(paint, try svg.Paint.parse(written));
    }
}

test "Style reads CSS comments, escapes and importance" {
    var style: svg.Style = .init("fill:red;/* it's; a: b */stroke/**/:/* c */ blue /* d */;x:;font-family:'It\\'s';y: 1 ! Important ");
    const expected = [_]svg.Declaration{
        .{ .name = "fill", .value = "red" },
        .{ .name = "stroke", .value = "blue" },
        .{ .name = "font-family", .value = "'It\\'s'" },
        .{ .name = "y", .value = "1", .is_important = true },
    };
    for (expected) |declaration| try testing.expectEqualDeep(declaration, style.next().?);
    try testing.expectEqual(null, style.next());

    var open: svg.Style = .init("a:1;b:2 /* no end; c:3");
    try testing.expectEqualStrings("1", open.next().?.value);
    try testing.expectEqualStrings("2", open.next().?.value);
    try testing.expectEqual(null, open.next());
}

test "Paint reads the units of CSS and refuses mixed forms" {
    const cases = [_]struct { []const u8, [4]u8 }{
        .{ "hsl(120deg, 100%, 50%)", .{ 0, 255, 0, 255 } },
        .{ "hsl(0.5turn 100% 50%)", .{ 0, 255, 255, 255 } },
        .{ "rgb(none 0 0 / none)", .{ 0, 0, 0, 0 } },
        .{ "rgb(1 50% 3)", .{ 1, 128, 3, 255 } },
    };
    for (cases) |case| {
        const found = (try svg.Paint.parse(case[0])).colour;
        try testing.expectEqual(case[1], .{ found.r, found.g, found.b, found.a });
    }
    try testing.expectEqualStrings("#a", (try svg.Paint.parse("URL(#a)")).url);
    for ([_][]const u8{ "hsl(50%, 100%, 50%)", "rgb(1,2 3)", "rgb(1,2,3%)", "rgb(1 2 3 0.5)", "rgb(1,2,3/1)", "rgb(none,0,0)", "hsl(0,1,2)", "rgb(1deg 2 3)" }) |text| {
        errdefer std.debug.print("text: {s}\n", .{text});
        try testing.expectError(error.InvalidPaint, svg.Paint.parse(text));
    }
}

test "an error leaves the cursor at what is wrong" {
    var path: svg.PathData = .init("M0 0 X 1");
    _ = try path.next();
    try testing.expectError(error.InvalidPath, path.next());
    try testing.expectEqual(5, path.cursor.index);

    var list: svg.Transforms = .init("scale(1) turn(1)");
    _ = try list.next();
    try testing.expectError(error.InvalidTransform, list.next());
    try testing.expectEqual(9, list.cursor.index);

    try testing.expectError(error.InvalidTransform, svg.parseTransform("scale(1e20) scale(1e20) translate(1,1)"));
}

/// Gives a finite number from random bits.
fn randomNumber(random: std.Random) f32 {
    const value: f32 = @bitCast(random.int(u32));

    return if (std.math.isFinite(value)) value else 1;
}

test "PathData reads back what Step writes" {
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    for (0..5_000) |_| {
        const point: svg.Point = .{ .x = randomNumber(random), .y = randomNumber(random) };
        const commands = [_]svg.Command{
            .{ .move_to = point },
            .{ .line_to = point },
            .{ .horizontal_to = point.x },
            .{ .cubic_to = .{ .first = point, .second = point, .to = point } },
            .{ .arc_to = .{ .rx = point.x, .ry = point.y, .large_arc = random.boolean(), .to = point } },
            .close,
        };
        const step: svg.Step = .{ .command = commands[random.uintLessThan(usize, commands.len)], .is_relative = random.boolean() };
        var buffer: [512]u8 = undefined;
        const written = try std.fmt.bufPrint(&buffer, "M0 0{f}", .{step});

        var path: svg.PathData = .init(written);
        _ = (try path.next()).?;
        try testing.expectEqual(step, (try path.next()).?);
        try testing.expectEqual(null, try path.next());
    }
}

test "fuzz: the values of SVG give a result or an error" {
    try testing.fuzz({}, fuzzValues, .{});
}

fn fuzzValues(_: void, smith: *testing.Smith) !void {
    var buffer: [128]u8 = undefined;
    try expectEnd(buffer[0..smith.slice(&buffer)]);
}

/// Reads a text as each value. No read can panic, or go on with no end.
fn expectEnd(text: []const u8) !void {
    var output: [4096]u8 = undefined;
    _ = render(text, &output) catch |err| switch (err) {
        error.WriteFailed => "",
        else => return err,
    };
    _ = svg.parseTransform(text) catch {};
    _ = svg.Paint.parse(text) catch {};
    _ = svg.Length.parse(text) catch {};
    _ = svg.ViewBox.parse(text) catch {};
    var points: svg.Points = .init(text);
    while (points.next() catch null) |_| {}
    var style: svg.Style = .init(text);
    while (style.next()) |_| {}
}

test "the values of SVG end on random texts" {
    const pieces = [_][]const u8{ "M", "L", "A", "z", "0", "1", "9", ".", "-", "+", "e", " ", ",", "(", ")", "%", "#", ":", ";", "'", "rgb", "hsl", "url", "scale", "px", "99999999" };
    var prng: std.Random.DefaultPrng = .init(0x5eed);
    const random = prng.random();
    var buffer: [256]u8 = undefined;
    for (0..50_000) |_| {
        var len: usize = 0;
        for (0..random.uintLessThan(usize, 20)) |_| {
            const piece = pieces[random.uintLessThan(usize, pieces.len)];
            if (piece.len > buffer.len - len) break;
            @memcpy(buffer[len..][0..piece.len], piece);
            len += piece.len;
        }
        try expectEnd(buffer[0..len]);
    }
}
