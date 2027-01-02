//! Colours: hex text, mixing, contrast and the nearest terminal colour.
//!
//! The overview of the module is in `docs/colour.md`, beside this file.
//!
//! ```zig
//! const accent = try stdx.colour.Rgb.parse("#ff8800");
//! // How well can a person read white text on it?
//! const ratio = accent.contrast(.white);
//! // The nearest of the 256 colours, for an old terminal.
//! const index = accent.toIndexed();
//! ```

const std = @import("std");
const Io = std.Io;
const fmt = @import("../fmt/fmt.zig");

// docs:context var accent: Rgb = undefined;
// docs:context var background: Rgb = undefined;
// docs:context var text: Rgb = undefined;
// docs:context var theme_background: Rgb = undefined;
// docs:context var shadow: Rgba = undefined;

/// One of the 16 colours that each colour terminal has. The user selects how each
/// one looks.
///
/// ```zig
/// const warning: stdx.colour.BasicColour = .yellow;
/// ```
pub const BasicColour = enum(u8) {
    /// Black.
    black,
    /// Red.
    red,
    /// Green.
    green,
    /// Yellow.
    yellow,
    /// Blue.
    blue,
    /// Magenta.
    magenta,
    /// Cyan.
    cyan,
    /// White.
    white,
    /// Grey.
    bright_black,
    /// Light red.
    bright_red,
    /// Light green.
    bright_green,
    /// Light yellow.
    bright_yellow,
    /// Light blue.
    bright_blue,
    /// Light magenta.
    bright_magenta,
    /// Light cyan.
    bright_cyan,
    /// Light white.
    bright_white,

    /// Gives the parts that xterm uses for this colour. A different terminal, or
    /// the theme of the user, can show a different colour.
    ///
    /// ```zig
    /// const red = stdx.colour.BasicColour.red.rgb(); // #cd0000
    /// ```
    ///
    /// Returns the parts of the colour.
    pub fn rgb(
        /// The colour.
        basic: BasicColour,
    ) Rgb {
        return basic_parts[@backingInt(basic)];
    }
};

/// A colour from its parts, in the sRGB colour space. sRGB is the usual colour
/// space of screens and web pages.
///
/// ```zig
/// const orange: stdx.colour.Rgb = .{ .r = 255, .g = 136, .b = 0 };
/// ```
pub const Rgb = struct {
    /// The red part.
    r: u8,
    /// The green part.
    g: u8,
    /// The blue part.
    b: u8,

    /// No light.
    pub const black: Rgb = .{ .r = 0, .g = 0, .b = 0 };
    /// All parts full.
    pub const white: Rgb = .{ .r = 255, .g = 255, .b = 255 };

    /// What `stdx.flags` shows for a wrong value.
    pub const value_hint = "use a colour, such as #f80 or #ff8800";

    /// The errors of `parse`.
    pub const ParseError = error{
        /// The text is not `#` and then 3 or 6 hexadecimal digits.
        InvalidColour,
    };

    /// Reads `#rgb` or `#rrggbb`. Each letter can be small or capital.
    /// `stdx.flags` and `stdx.grammars.csv` use it for a field of this type.
    ///
    /// ```zig
    /// const orange = try stdx.colour.Rgb.parse("#f80"); // as #ff8800
    /// ```
    ///
    /// Returns the colour.
    ///
    /// Errors:
    /// - `error.InvalidColour`: the text has a different form.
    pub fn parse(
        /// The full text, with no spaces.
        text: []const u8,
    ) ParseError!Rgb {
        return fmt.parseColour(text);
    }

    /// Writes the colour as `#rrggbb`. Use it with `{f}`.
    ///
    /// ```zig
    /// std.log.info("accent {f}", .{accent}); // accent #ff8800
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The colour.
        colour: Rgb,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        try writer.print("#{x:0>2}{x:0>2}{x:0>2}", .{ colour.r, colour.g, colour.b });
    }

    /// Gives a colour between two colours. It mixes in OKLab, so equal steps of
    /// `amount` look equal to a person.
    ///
    /// ```zig
    /// const middle = stdx.colour.Rgb.mix(.black, .white, 0.5); // #636363
    /// ```
    ///
    /// Returns `from` for 0 and `to` for 1. Asserts that `amount` is from 0 to 1.
    pub fn mix(
        /// The colour at 0.
        from: Rgb,
        /// The colour at 1.
        to: Rgb,
        /// The part of the way from `from` to `to`.
        amount: f32,
    ) Rgb {
        std.debug.assert(amount >= 0 and amount <= 1);
        // The ends must not change by a rounding error.
        if (amount == 0) return from;
        if (amount == 1) return to;

        const start: Oklab = .fromRgb(from);
        const end: Oklab = .fromRgb(to);
        const between: Oklab = .{
            .lightness = std.math.lerp(start.lightness, end.lightness, amount),
            .a = std.math.lerp(start.a, end.a, amount),
            .b = std.math.lerp(start.b, end.b, amount),
        };
        return between.toRgb();
    }

    /// Gives the relative luminance, as WCAG 2 defines it: how much light a
    /// person sees from the colour.
    ///
    /// ```zig
    /// const is_dark = background.luminance() < 0.18;
    /// ```
    ///
    /// Returns a value from 0 (black) to 1 (white).
    pub fn luminance(
        /// The colour.
        colour: Rgb,
    ) f32 {
        return 0.2126 * toLinear(colour.r) +
            0.7152 * toLinear(colour.g) +
            0.0722 * toLinear(colour.b);
    }

    /// Gives the contrast of two colours, as WCAG 2 defines it. WCAG asks for
    /// 4.5 or more for normal text, and 3 or more for large text.
    ///
    /// ```zig
    /// // A test that a theme is possible to read.
    /// try std.testing.expect(text.contrast(background) >= 4.5);
    /// ```
    ///
    /// Returns a value from 1 (the same light) to 21 (black and white).
    pub fn contrast(
        /// One colour.
        colour: Rgb,
        /// The other colour. The order does not change the result.
        other: Rgb,
    ) f32 {
        const one = colour.luminance();
        const two = other.luminance();
        return (@max(one, two) + 0.05) / (@min(one, two) + 0.05);
    }

    /// Gives the colour of one number of the table of 256 colours. Numbers 0 to
    /// 15 are the `BasicColour` values of xterm.
    ///
    /// ```zig
    /// const orange = stdx.colour.Rgb.fromIndexed(208); // #ff8700
    /// ```
    ///
    /// Returns the parts of the colour.
    pub fn fromIndexed(
        /// The number in the table. All values are permitted.
        index: u8,
    ) Rgb {
        if (index < 16) return basic_parts[index];
        if (index >= grey_first) {
            const grey = 8 + 10 * (index - grey_first);
            return .{ .r = grey, .g = grey, .b = grey };
        }
        // A cube of 6 levels for each part.
        const offset = index - 16;
        return .{
            .r = cube_levels[offset / 36],
            .g = cube_levels[offset / 6 % 6],
            .b = cube_levels[offset % 6],
        };
    }

    /// Gives the nearest number of the table of 256 colours, for a terminal with
    /// no 24-bit colour. Nearest is by distance in sRGB. It does not give 0 to 15, because the user can change
    /// how those look.
    ///
    /// ```zig
    /// const style: stdx.Io.Terminal.Style = .{
    ///     .foreground = .{ .indexed = accent.toIndexed() },
    /// };
    /// ```
    ///
    /// Returns a number from 16 to 255.
    pub fn toIndexed(
        /// The colour.
        colour: Rgb,
    ) u8 {
        const r = nearestLevel(colour.r);
        const g = nearestLevel(colour.g);
        const b = nearestLevel(colour.b);
        const in_cube: u8 = 16 + 36 * r + 6 * g + b;

        // The greys go from 8 to 238 in steps of 10.
        const mean: u32 = (@as(u32, colour.r) + colour.g + colour.b) / 3;
        const step: u8 = @intCast(@min((mean -| 3) / 10, 23));
        const grey = grey_first + step;

        if (distance(colour, fromIndexed(grey)) < distance(colour, fromIndexed(in_cube))) return grey;
        return in_cube;
    }

    /// Gives the nearest of the 16 colours, compared with the colours of xterm.
    /// The theme of the user can make the result look different.
    ///
    /// ```zig
    /// const basic = accent.toBasic();
    /// ```
    ///
    /// Returns the colour with the smallest difference in OKLab.
    pub fn toBasic(
        /// The colour.
        colour: Rgb,
    ) BasicColour {
        const wanted: Oklab = .fromRgb(colour);
        var best: BasicColour = .black;
        var best_distance = std.math.inf(f32);
        for (basic_parts, 0..) |parts, index| {
            const found: Oklab = .fromRgb(parts);
            const lightness = found.lightness - wanted.lightness;
            const a = found.a - wanted.a;
            const b = found.b - wanted.b;
            const squared = lightness * lightness + a * a + b * b;
            if (squared < best_distance) {
                best = @fromBackingInt(@as(u8, @intCast(index)));
                best_distance = squared;
            }
        }
        return best;
    }
};

/// A colour with an alpha part, in the sRGB colour space. Alpha tells how much
/// the colour covers what is behind it. A terminal cell has no transparency, so
/// use `over` to get the `Rgb` to show.
///
/// ```zig
/// const shadow: stdx.colour.Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 128 };
/// ```
pub const Rgba = struct {
    /// The red part.
    r: u8,
    /// The green part.
    g: u8,
    /// The blue part.
    b: u8,
    /// The alpha part, from 0 (not visible) to 255 (covers all).
    a: u8 = 255,

    /// What `stdx.flags` shows for a wrong value.
    pub const value_hint = "use a colour, such as #ff8800 or #ff880080";

    /// Reads `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`. A form with no alpha
    /// digits covers all.
    ///
    /// ```zig
    /// const shadow = try stdx.colour.Rgba.parse("#00000080"); // half of black
    /// ```
    ///
    /// Returns the colour.
    ///
    /// Errors:
    /// - `error.InvalidColour`: the text has a different form.
    pub fn parse(
        /// The full text, with no spaces.
        text: []const u8,
    ) Rgb.ParseError!Rgba {
        switch (text.len) {
            4, 7 => {
                const rgb = try Rgb.parse(text);
                return .{ .r = rgb.r, .g = rgb.g, .b = rgb.b };
            },
            5 => {
                const rgb = try Rgb.parse(text[0..4]);
                const alpha = std.fmt.charToDigit(text[4], 16) catch return error.InvalidColour;
                return .{ .r = rgb.r, .g = rgb.g, .b = rgb.b, .a = alpha * 17 };
            },
            9 => {
                const rgb = try Rgb.parse(text[0..7]);
                const high = std.fmt.charToDigit(text[7], 16) catch return error.InvalidColour;
                const low = std.fmt.charToDigit(text[8], 16) catch return error.InvalidColour;
                return .{ .r = rgb.r, .g = rgb.g, .b = rgb.b, .a = high * 16 + low };
            },
            // lint:allow switch_else: each other length is wrong.
            else => return error.InvalidColour,
        }
    }

    /// Writes the colour as `#rrggbbaa`. Use it with `{f}`.
    ///
    /// ```zig
    /// std.log.info("shadow {f}", .{shadow}); // shadow #00000080
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The colour.
        colour: Rgba,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        try writer.print("#{x:0>2}{x:0>2}{x:0>2}{x:0>2}", .{ colour.r, colour.g, colour.b, colour.a });
    }

    /// Puts the colour on a background. It mixes the sRGB parts, as web
    /// browsers and design tools do.
    ///
    /// ```zig
    /// const shown = shadow.over(theme_background);
    /// const style: stdx.Io.Terminal.Style = .{ .background = .{ .rgb = shown } };
    /// ```
    ///
    /// Returns the colour that a person sees.
    pub fn over(
        /// The colour in front.
        colour: Rgba,
        /// The colour behind.
        background: Rgb,
    ) Rgb {
        return .{
            .r = blend(colour.r, background.r, colour.a),
            .g = blend(colour.g, background.g, colour.a),
            .b = blend(colour.b, background.b, colour.a),
        };
    }

    /// Gives the part that shows when `front` with `alpha` covers `back`.
    fn blend(
        /// The part of the colour in front.
        front: u8,
        /// The part of the colour behind.
        back: u8,
        /// How much the front covers, from 0 to 255.
        alpha: u8,
    ) u8 {
        const sum = @as(u32, front) * alpha + @as(u32, back) * (255 - alpha);
        return @intCast((sum + 127) / 255);
    }
};

/// A colour in the OKLab colour space, in which equal distances look equal. Its
/// formulas are from https://bottosson.github.io/posts/oklab/.
///
/// ```zig
/// const lab: stdx.colour.Oklab = .fromRgb(.{ .r = 255, .g = 136, .b = 0 });
/// ```
pub const Oklab = struct {
    /// From 0 (black) to 1 (white).
    lightness: f32,
    /// From green (negative) to red (positive), about -0.4 to 0.4.
    a: f32,
    /// From blue (negative) to yellow (positive), about -0.4 to 0.4.
    b: f32,

    /// Changes an sRGB colour to OKLab.
    ///
    /// ```zig
    /// const lab: stdx.colour.Oklab = .fromRgb(accent);
    /// ```
    ///
    /// Returns the same colour.
    pub fn fromRgb(
        /// The colour.
        colour: Rgb,
    ) Oklab {
        const r = toLinear(colour.r);
        const g = toLinear(colour.g);
        const b = toLinear(colour.b);

        const long = std.math.cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
        const medium = std.math.cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
        const short = std.math.cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);

        return .{
            .lightness = 0.2104542553 * long + 0.7936177850 * medium - 0.0040720468 * short,
            .a = 1.9779984951 * long - 2.4285922050 * medium + 0.4505937099 * short,
            .b = 0.0259040371 * long + 0.7827717662 * medium - 0.8086757660 * short,
        };
    }

    /// Changes the colour to sRGB. OKLab holds colours that a screen cannot show,
    /// so each part stops at 0 or 255.
    ///
    /// ```zig
    /// var lab: stdx.colour.Oklab = .fromRgb(accent);
    /// lab.lightness *= 0.8; // Darker, with the same hue.
    /// const shade = lab.toRgb();
    /// ```
    ///
    /// Returns the nearest parts.
    pub fn toRgb(
        /// The colour.
        lab: Oklab,
    ) Rgb {
        const long = cube(lab.lightness + 0.3963377774 * lab.a + 0.2158037573 * lab.b);
        const medium = cube(lab.lightness - 0.1055613458 * lab.a - 0.0638541728 * lab.b);
        const short = cube(lab.lightness - 0.0894841775 * lab.a - 1.2914855480 * lab.b);

        return .{
            .r = fromLinear(4.0767416621 * long - 3.3077115913 * medium + 0.2309699292 * short),
            .g = fromLinear(-1.2684380046 * long + 2.6097574011 * medium - 0.3413193965 * short),
            .b = fromLinear(-0.0041960863 * long - 0.7034186147 * medium + 1.7076127649 * short),
        };
    }
};

/// The parts of the 16 basic colours in xterm.
const basic_parts = [16]Rgb{
    .black,
    .{ .r = 205, .g = 0, .b = 0 },
    .{ .r = 0, .g = 205, .b = 0 },
    .{ .r = 205, .g = 205, .b = 0 },
    .{ .r = 0, .g = 0, .b = 238 },
    .{ .r = 205, .g = 0, .b = 205 },
    .{ .r = 0, .g = 205, .b = 205 },
    .{ .r = 229, .g = 229, .b = 229 },
    .{ .r = 127, .g = 127, .b = 127 },
    .{ .r = 255, .g = 0, .b = 0 },
    .{ .r = 0, .g = 255, .b = 0 },
    .{ .r = 255, .g = 255, .b = 0 },
    .{ .r = 92, .g = 92, .b = 255 },
    .{ .r = 255, .g = 0, .b = 255 },
    .{ .r = 0, .g = 255, .b = 255 },
    .white,
};

/// The values of one part in the colour cube of the table of 256 colours.
const cube_levels = [6]u8{ 0, 95, 135, 175, 215, 255 };

/// The number of the first grey in the table of 256 colours.
const grey_first = 232;

/// Gives the index in `cube_levels` that is nearest to one part. A part that is
/// halfway between two levels gets the higher one.
fn nearestLevel(
    /// One part of a colour.
    part: u8,
) u8 {
    if (part < 48) return 0;
    if (part < 115) return 1;
    return (part - 35) / 40;
}

/// Gives the squared distance of two colours in sRGB.
fn distance(
    /// One colour.
    one: Rgb,
    /// The other colour.
    two: Rgb,
) u32 {
    const r = @as(i32, one.r) - two.r;
    const g = @as(i32, one.g) - two.g;
    const b = @as(i32, one.b) - two.b;
    return @intCast(r * r + g * g + b * b);
}

/// Removes the sRGB curve from one part. The result is from 0 to 1.
fn toLinear(
    /// One sRGB part.
    part: u8,
) f32 {
    const value = @as(f32, @floatFromInt(part)) / 255;
    if (value <= 0.04045) return value / 12.92;
    return std.math.pow(f32, (value + 0.055) / 1.055, 2.4);
}

/// Applies the sRGB curve to one part, and keeps it in range.
fn fromLinear(
    /// The light of one part. A value outside 0 to 1 moves to the near end.
    linear: f32,
) u8 {
    const limited = std.math.clamp(linear, 0, 1);
    const value = if (limited <= 0.0031308)
        limited * 12.92
    else
        1.055 * std.math.pow(f32, limited, 1.0 / 2.4) - 0.055;
    return @intFromFloat(@round(value * 255));
}

/// Gives `value` to the power of 3.
fn cube(
    /// The number to multiply.
    value: f32,
) f32 {
    return value * value * value;
}
