//! What fills a shape or draws its line: `fill` and `stroke`.

const std = @import("std");
const Io = std.Io;
const colour_module = @import("../../colour/colour.zig");
const syntax = @import("../../syntax/syntax.zig");
const number = @import("number.zig");
const colour_names = @import("colour_names.zig").colour_names;
const Rgba = colour_module.Rgba;

/// Why a text is not a paint.
pub const PaintError = error{
    /// The text is not `none`, `currentColor`, a colour or `url(…)`.
    InvalidPaint,
};

/// The value of `fill` or `stroke`.
///
/// ```zig
/// const fill: stdx.grammars.svg.Paint = try .parse("url(#sky)");
/// ```
pub const Paint = union(enum) {
    /// Nothing is painted.
    none,
    /// The `color` property of the element.
    current_colour,
    /// One colour.
    colour: Rgba,
    /// A reference to a gradient or a pattern, such as `#sky`.
    url: []const u8,

    /// Reads a paint. The keywords and the colour names can have capital letters.
    ///
    /// ```zig
    /// const red: stdx.grammars.svg.Paint = try .parse("rgb(100% 0% 0%)");
    /// ```
    ///
    /// Returns the paint. A `url` points into `text`.
    ///
    /// Errors: those of `PaintError`.
    pub fn parse(
        /// The text. It can have blanks at its ends.
        text: []const u8,
    ) PaintError!Paint {
        const value = std.mem.trim(u8, text, " \t\r\n\x0c");
        if (std.ascii.eqlIgnoreCase(value, "none")) return .none;
        if (std.ascii.eqlIgnoreCase(value, "currentColor")) return .current_colour;
        if (std.ascii.startsWithIgnoreCase(value, "url(")) return .{ .url = try parseUrl(value) };

        return .{ .colour = parseColour(value) catch return error.InvalidPaint };
    }

    /// Writes the paint as SVG reads it. A colour that does not cover all is
    /// `rgba(…)`.
    ///
    /// ```zig
    /// try out.print("{f}", .{fill}); // #ff0000
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The paint. A `url` has no blank, quote or parenthesis.
        paint: Paint,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        switch (paint) {
            .none => try writer.writeAll("none"),
            .current_colour => try writer.writeAll("currentColor"),
            .url => |reference| try writer.print("url({s})", .{reference}),
            .colour => |found| {
                if (found.a == 255) {
                    return writer.print("#{x:0>2}{x:0>2}{x:0>2}", .{ found.r, found.g, found.b });
                }
                // Three places give each of the 256 values back.
                const alpha = @as(f32, @floatFromInt(found.a)) / 255;
                try writer.print("rgba({d},{d},{d},{d:.3})", .{ found.r, found.g, found.b, alpha });
            },
        }
    }
};

/// Reads the reference of `url(…)`, with quotes or with none.
fn parseUrl(
    /// The text, which starts with `url(`.
    value: []const u8,
) PaintError![]const u8 {
    if (!std.mem.endsWith(u8, value, ")")) return error.InvalidPaint;
    var reference = std.mem.trim(u8, value["url(".len .. value.len - 1], " \t\r\n\x0c");
    if (reference.len >= 2 and (reference[0] == '"' or reference[0] == '\'') and reference[reference.len - 1] == reference[0]) {
        reference = reference[1 .. reference.len - 1];
    }
    if (reference.len == 0 or std.mem.findAny(u8, reference, " \t\r\n\x0c\"'()") != null) {
        return error.InvalidPaint;
    }
    return reference;
}

/// Why a text is not a colour.
pub const ColourError = error{
    /// The text is not a colour of SVG.
    InvalidColour,
};

/// Reads a colour of SVG: `#rgb` and the other hexadecimal forms, `rgb()`,
/// `rgba()`, `hsl()`, `hsla()`, a name, or `transparent`.
///
/// ```zig
/// const teal = try stdx.grammars.svg.parseColour("Teal");
/// ```
///
/// Returns the colour.
///
/// Errors: those of `ColourError`.
pub fn parseColour(
    /// The text, with no blanks at its ends.
    text: []const u8,
) ColourError!Rgba {
    if (std.mem.startsWith(u8, text, "#")) return Rgba.parse(text);

    var buffer: [24]u8 = undefined;
    if (text.len <= buffer.len) {
        const name = std.ascii.lowerString(&buffer, text);
        if (colour_names.get(name)) |found| {
            return .{ .r = @truncate(found >> 16), .g = @truncate(found >> 8), .b = @truncate(found) };
        }
        if (std.mem.eql(u8, name, "transparent")) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    }

    const open = std.mem.findScalar(u8, text, '(') orelse return error.InvalidColour;
    const kind = text[0..open];
    const is_rgb = std.ascii.eqlIgnoreCase(kind, "rgb") or std.ascii.eqlIgnoreCase(kind, "rgba");
    const is_hsl = std.ascii.eqlIgnoreCase(kind, "hsl") or std.ascii.eqlIgnoreCase(kind, "hsla");
    if ((!is_rgb and !is_hsl) or !std.mem.endsWith(u8, text, ")")) return error.InvalidColour;

    const parts = try Arguments.read(text[open + 1 .. text.len - 1]);

    return if (is_rgb) fromRgb(parts) else fromHsl(parts);
}

/// The kind of an argument of a colour function.
const Unit = enum {
    /// A plain number.
    number,
    /// A number with `%`.
    percent,
    /// A number with `deg`, `grad`, `rad` or `turn`, now in degrees.
    angle,
    /// The word `none`, which counts as 0.
    none,
};

/// The three or four arguments of a colour function.
const Arguments = struct {
    /// The numbers.
    values: [4]f32 = @splat(0),
    /// The kind of each one.
    units: [4]Unit = @splat(.number),
    /// The number of arguments.
    count: usize = 0,
    /// `true` for the old syntax, with a comma between each two.
    is_legacy: bool = false,

    /// Reads the arguments. The old syntax has a comma between each two. The new
    /// one has blanks, and a `/` before the fourth.
    fn read(
        /// The text between the parentheses.
        text: []const u8,
    ) ColourError!Arguments {
        var parts: Arguments = .{};
        var cursor: syntax.Cursor = .{ .text = text };
        number.skipBlanks(&cursor);
        // Each turn takes one argument.
        while (!cursor.isAtEnd()) {
            if (parts.count == parts.values.len) return error.InvalidColour;
            if (parts.count > 0) try parts.readSeparator(&cursor);
            try parts.readArgument(&cursor);
            number.skipBlanks(&cursor);
        }
        if (parts.count < 3) return error.InvalidColour;
        const has_none = std.mem.findScalar(Unit, parts.units[0..parts.count], .none) != null;
        if (parts.is_legacy and has_none) return error.InvalidColour;

        return parts;
    }

    /// Reads what is between two arguments.
    fn readSeparator(
        /// The arguments before it.
        parts: *Arguments,
        /// At the separator, after its first blanks.
        cursor: *syntax.Cursor,
    ) ColourError!void {
        const has_comma = cursor.eat(',');
        if (parts.count == 1) parts.is_legacy = has_comma;
        if (has_comma != parts.is_legacy) return error.InvalidColour;
        number.skipBlanks(cursor);
        if (parts.count == 3 and !parts.is_legacy) {
            if (!cursor.eat('/')) return error.InvalidColour;
            number.skipBlanks(cursor);
        }
    }

    /// Reads one argument.
    fn readArgument(
        /// The arguments before it.
        parts: *Arguments,
        /// At the argument.
        cursor: *syntax.Cursor,
    ) ColourError!void {
        const index = parts.count;
        parts.count += 1;
        if (takeWord(cursor, "none")) {
            parts.units[index] = .none;
            return;
        }
        parts.values[index] = number.take(cursor) catch return error.InvalidColour;
        if (cursor.eat('%')) {
            parts.units[index] = .percent;
            return;
        }
        const angles = [_]struct { []const u8, f32 }{
            .{ "deg", 1 }, .{ "grad", 0.9 }, .{ "rad", std.math.deg_per_rad }, .{ "turn", 360 },
        };
        for (angles) |angle| {
            if (!takeWord(cursor, angle[0])) continue;
            parts.values[index] *= angle[1];
            if (!std.math.isFinite(parts.values[index])) return error.InvalidColour;
            parts.units[index] = .angle;
            return;
        }
    }

    /// Gives the alpha, which covers all when there is none.
    fn alpha(
        /// The arguments.
        parts: Arguments,
    ) ColourError!u8 {
        if (parts.count < 4) return 255;
        return switch (parts.units[3]) {
            .number => toByte(parts.values[3] * 255),
            .percent => toByte(parts.values[3] * 255 / 100),
            .none => 0,
            .angle => error.InvalidColour,
        };
    }
};

/// Moves past a word, in capital or small letters. Returns `true` when it did.
fn takeWord(
    /// The cursor.
    cursor: *syntax.Cursor,
    /// The word.
    word: []const u8,
) bool {
    if (!std.ascii.startsWithIgnoreCase(cursor.rest(), word)) return false;
    cursor.index += word.len;

    return true;
}

/// Rounds a number to a byte, and keeps it in the range of one.
fn toByte(
    /// A finite number.
    value: f32,
) u8 {
    return @intFromFloat(@round(std.math.clamp(value, 0, 255)));
}

/// Makes the colour of `rgb()`.
fn fromRgb(
    /// The arguments.
    parts: Arguments,
) ColourError!Rgba {
    var bytes: [3]u8 = undefined;
    for (&bytes, parts.values[0..3], parts.units[0..3]) |*byte, value, unit| {
        if (unit == .angle) return error.InvalidColour;
        // The old syntax does not mix numbers and parts of 100.
        if (parts.is_legacy and unit != parts.units[0]) return error.InvalidColour;
        // Divides last, so that 50 % is exactly 127.5 and rounds up.
        byte.* = toByte(if (unit == .percent) value * 255 / 100 else value);
    }
    return .{ .r = bytes[0], .g = bytes[1], .b = bytes[2], .a = try parts.alpha() };
}

/// Makes the colour of `hsl()`, by the formula of CSS.
fn fromHsl(
    /// The arguments: a hue, then two parts of 100.
    parts: Arguments,
) ColourError!Rgba {
    if (parts.units[0] == .percent) return error.InvalidColour;
    for (parts.units[1..3]) |unit| {
        if (unit == .angle) return error.InvalidColour;
        if (parts.is_legacy and unit != .percent) return error.InvalidColour;
    }
    const hue = @mod(parts.values[0], 360);
    const saturation = std.math.clamp(parts.values[1] / 100, 0, 1);
    const lightness = std.math.clamp(parts.values[2] / 100, 0, 1);
    const range = saturation * @min(lightness, 1 - lightness);

    var bytes: [3]u8 = undefined;
    for (&bytes, [3]f32{ 0, 8, 4 }) |*byte, offset| {
        const k = @mod(offset + hue / 30, 12);
        byte.* = toByte(255 * (lightness - range * std.math.clamp(@min(k - 3, 9 - k), -1, 1)));
    }
    return .{ .r = bytes[0], .g = bytes[1], .b = bytes[2], .a = try parts.alpha() };
}
