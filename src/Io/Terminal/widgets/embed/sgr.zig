//! The codes that change the colours and shapes of new text.
//!
//! ```zig
//! var pen: stdx.Io.Terminal.Style = .{};
//! apply(&pen, &csi.params);
//! ```

const terminal_module = @import("../../terminal.zig");
const Parser = @import("parser.zig");

const Style = terminal_module.Style;
const Colour = terminal_module.Colour;

// docs:context var pen: stdx.Io.Terminal.Style = undefined;
// docs:context var params: @import("parser.zig").Params = undefined;
// docs:context var csi: @import("parser.zig").Csi = undefined;

/// Changes a style with the numbers of an `SGR` code, which ends in `m`. A number
/// that it does not know does nothing.
///
/// ```zig
/// apply(&pen, &params); // "1;31" gives bold red text.
/// ```
pub fn apply(
    /// The style.
    pen: *Style,
    /// The numbers. No number resets the style.
    params: *const Parser.Params,
) void {
    if (params.len == 0) pen.* = .{};
    var index: usize = 0;
    // Each turn uses at least one number.
    while (index < params.len) {
        const number = params.values[index];
        index += 1;
        switch (number) {
            38 => pen.foreground = extended(params, &index) orelse pen.foreground,
            48 => pen.background = extended(params, &index) orelse pen.background,
            58 => pen.underline_colour = extended(params, &index) orelse pen.underline_colour,
            4 => underline(pen, params, &index),
            else => basic(pen, number),
        }
        // Parts that no code used, such as a wrong shape.
        while (index < params.len and params.isSub(index)) index += 1;
    }
}

/// Applies `4`, with its shape after a `:`.
fn underline(
    /// The style.
    pen: *Style,
    /// The numbers.
    params: *const Parser.Params,
    /// The place after the `4`, which moves past the shape.
    index: *usize,
) void {
    pen.underline = true;
    pen.underline_style = .single;
    if (index.* >= params.len or !params.isSub(index.*)) return;
    const shape = params.values[index.*];
    index.* += 1;
    switch (shape) {
        0 => pen.underline = false,
        2 => pen.underline_style = .double,
        3 => pen.underline_style = .curly,
        4 => pen.underline_style = .dotted,
        5 => pen.underline_style = .dashed,
        else => {},
    }
}

/// Reads a colour after `38`, `48` or `58`: `5;n` or `2;r;g;b`, also with `:`.
///
/// Returns `null` for a wrong form.
fn extended(
    /// The numbers.
    params: *const Parser.Params,
    /// The place after the first number, which moves past the colour.
    index: *usize,
) ?Colour {
    const start = index.*;
    if (start >= params.len) return null;
    const kind = params.values[start];
    const has_subs = params.isSub(start);
    var end = start + 1;
    while (has_subs and end < params.len and params.isSub(end)) end += 1;

    if (kind == 5 and start + 1 < params.len) {
        index.* = start + 2;
        return .{ .indexed = byte(params.values[start + 1]) };
    }
    // With `:`, a name of a colour space can come before the three parts.
    const first = if (has_subs and end - start >= 5) start + 2 else start + 1;
    if (kind == 2 and first + 2 < params.len) {
        index.* = first + 3;
        const parts = params.values[first..][0..3];
        return .{ .rgb = .{ .r = byte(parts[0]), .g = byte(parts[1]), .b = byte(parts[2]) } };
    }
    index.* = params.len;

    return null;
}

/// Keeps a number in the range of a byte.
fn byte(
    /// The number.
    value: u16,
) u8 {
    return @intCast(@min(value, 255));
}

/// Applies a code of one number.
fn basic(
    /// The style.
    pen: *Style,
    /// The number.
    number: u16,
) void {
    switch (number) {
        0 => pen.* = .{},
        1 => pen.bold = true,
        2 => pen.dim = true,
        3 => pen.italic = true,
        7 => pen.reverse = true,
        9 => pen.strikethrough = true,
        21 => {
            pen.underline = true;
            pen.underline_style = .double;
        },
        22 => {
            pen.bold = false;
            pen.dim = false;
        },
        23 => pen.italic = false,
        24 => pen.underline = false,
        27 => pen.reverse = false,
        29 => pen.strikethrough = false,
        39 => pen.foreground = .default,
        49 => pen.background = .default,
        59 => pen.underline_colour = .default,
        30...37 => pen.foreground = named(number - 30),
        40...47 => pen.background = named(number - 40),
        90...97 => pen.foreground = named(number - 90 + 8),
        100...107 => pen.background = named(number - 100 + 8),
        else => {},
    }
}

/// Gives one of the 16 colours.
fn named(
    /// 0 to 15.
    index: u16,
) Colour {
    return .{ .basic = @fromBackingInt(@intCast(index)) };
}
