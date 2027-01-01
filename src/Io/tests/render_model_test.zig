//! Draws random frames, and gives the bytes of `render` to a small model of a
//! terminal. The model must then show what the screen holds. It follows the rules
//! of kitty for large characters.

const std = @import("std");
const terminal = @import("../Terminal/terminal.zig");

const testing = std.testing;

const rows = 5;
const columns = 9;
const factor_max = 3;

/// One cell of the model.
const Place = struct {
    /// The character, `' '` for a space, and 0 for a cell that another covers.
    code: u21 = ' ',
    /// The place of the first cell of a large character.
    head: ?usize = null,
    /// The columns and rows of the character that starts here.
    width: u4 = 1,
    factor: u4 = 1,
    /// The first cell of a wide character, for its second cell.
    is_tail: bool = false,
};

const Model = struct {
    places: [rows * columns]Place = @splat(.{}),
    row: usize = 0,
    column: usize = 0,

    /// Makes each cell of the character at `index` a space.
    fn remove(model: *Model, index: usize) void {
        const head = model.places[index].head orelse index;
        const first = model.places[head];
        for (0..first.factor) |down| {
            for (0..@as(usize, first.width) * first.factor) |part| {
                model.places[head + down * columns + part] = .{};
            }
        }
    }

    fn put(model: *Model, code: u21, width: u4, factor: u4) !void {
        var index = model.row * columns + model.column;
        // A write into a lower row of a large character goes past it. `render`
        // must erase such a character first, so this must not happen.
        if (model.places[index].head) |head| {
            try testing.expect(model.places[head].factor == 1 or head / columns == model.row);
        }
        const wide = @as(usize, width) * factor;
        try testing.expect(model.column + wide <= columns and model.row + factor <= rows);
        for (0..factor) |down| {
            for (0..wide) |part| model.remove(index + down * columns + part);
        }
        index = model.row * columns + model.column;
        for (0..factor) |down| {
            for (0..wide) |part| {
                const at = index + down * columns + part;
                model.places[at] = .{ .code = 0, .head = if (at == index) null else index };
            }
        }
        model.places[index] = .{ .code = code, .width = width, .factor = factor };
        model.column += wide;
    }

    /// Reads the codes that `render` writes.
    fn read(model: *Model, bytes: []const u8) !void {
        var index: usize = 0;
        while (index < bytes.len) {
            if (std.mem.startsWith(u8, bytes[index..], "\x1b[")) {
                var end = index + 2;
                while (bytes[end] < 0x40) end += 1;
                const body = bytes[index + 2 .. end];
                if (bytes[end] == 'H') {
                    var parts = std.mem.splitScalar(u8, body, ';');
                    model.row = try std.fmt.parseInt(usize, parts.next().?, 10) - 1;
                    model.column = try std.fmt.parseInt(usize, parts.next().?, 10) - 1;
                }
                if (bytes[end] == 'J') model.places = @splat(.{});
                index = end + 1;
            } else if (std.mem.startsWith(u8, bytes[index..], "\x1b]66;s=")) {
                const factor = try std.fmt.charToDigit(bytes[index + 7], 10);
                const width = try std.fmt.charToDigit(bytes[index + 11], 10);
                const end = std.mem.findScalarPos(u8, bytes, index + 13, 0x07).?;
                try model.put(try std.unicode.utf8Decode(bytes[index + 13 .. end]), @intCast(width), @intCast(factor));
                index = end + 1;
            } else {
                const len = try std.unicode.utf8ByteSequenceLength(bytes[index]);
                const code = try std.unicode.utf8Decode(bytes[index..][0..len]);
                try model.put(code, if (code >= 0x4e00) 2 else 1, 1);
                index += len;
            }
        }
    }

    fn expect(model: *const Model, screen: *const terminal.Screen) !void {
        for (screen.cells, model.places) |*cell, place| {
            const text = cell.bytes();
            const code: u21 = if (text.len == 0) 0 else try std.unicode.utf8Decode(text);
            try testing.expectEqual(code, place.code);
            if (code != 0) try testing.expectEqual(@max(cell.scale.factor, 1), place.factor);
        }
    }
};

test "random frames reach the terminal as the screen holds them" {
    const texts = [_][]const u8{ "a", "b", "世", "ab", "a世b", " ", "│" };
    var screen: terminal.Screen = try .init(testing.allocator, .{ .rows = rows, .columns = columns });
    defer screen.deinit(testing.allocator);
    screen.text_scaling = true;
    var buffer: [8192]u8 = undefined;

    for (0..400) |seed| {
        var prng: std.Random.DefaultPrng = .init(seed);
        const random = prng.random();
        var model: Model = .{};
        screen.clear();
        screen.invalidate();
        for (0..40) |frame| {
            // Some frames start again, and some draw over the frame before.
            if (random.boolean()) screen.clear();
            for (0..random.uintLessThan(usize, 5)) |_| {
                const area = screen.area().sub(.{
                    .row = random.uintLessThan(u16, rows),
                    .column = random.uintLessThan(u16, columns),
                }, .{ .rows = rows, .columns = 1 + random.uintLessThan(u16, columns) });
                const text = texts[random.uintLessThan(usize, texts.len)];
                if (random.boolean()) {
                    _ = area.printScaled(text, random.intRangeAtMost(u3, 2, factor_max), .{});
                } else if (random.uintLessThan(u8, 5) == 0) {
                    area.row(0).fill(text, .{ .bold = true });
                } else area.print(text, .{ .italic = random.boolean() });
            }
            var out: std.Io.Writer = .fixed(&buffer);
            try screen.render(.{ .writer = &out, .mode = .escape_codes });
            model.read(out.buffered()) catch |err| {
                std.debug.print("seed {d}, frame {d}\n", .{ seed, frame });
                return err;
            };
            model.expect(&screen) catch |err| {
                std.debug.print("seed {d}, frame {d}\n", .{ seed, frame });
                return err;
            };
        }
    }
}
