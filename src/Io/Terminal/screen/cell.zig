//! One cell of a `Screen`. A cell is one place of the grid of a terminal: one
//! line high and one character wide. A wide character takes two cells.

const std = @import("std");
const terminal_module = @import("../terminal.zig");

const Style = terminal_module.Style;
const Colour = terminal_module.Colour;

// docs:context var out: *std.Io.Writer = undefined;
// docs:context var next: Cell = undefined;
// docs:context var shown: Cell = undefined;

/// The most bytes of the text of one cell.
pub const text_len_max = 14;

/// The parts of a style that are on or off.
///
/// ```zig
/// const attributes: Attributes = .{ .bold = true };
/// ```
pub const Attributes = packed struct(u8) {
    /// Heavy letters.
    bold: bool = false,
    /// Faint letters.
    dim: bool = false,
    /// Slanted letters.
    italic: bool = false,
    /// A line below the text.
    underline: bool = false,
    /// A line through the text.
    strikethrough: bool = false,
    /// The shape of the underline, as the number of an `UnderlineStyle`. It is 0
    /// for `.single` and when there is no underline.
    underline_style: u3 = 0,
};

/// The number of cells of a character, and the length of its text.
///
/// ```zig
/// const shape: Shape = .{ .len = 3, .width = 2 };
/// ```
pub const Shape = packed struct(u8) {
    /// The number of bytes of the text.
    len: u4,
    /// 2 for a wide character, and 0 for its second cell.
    width: u4,
};

/// The part of a large character that a cell holds. All 0 for usual text.
///
/// ```zig
/// const scale: Scale = .{ .factor = 2 }; // The first cell of double size text.
/// ```
pub const Scale = packed struct(u16) {
    /// How many times larger, from 2 to 7. 0 for usual text.
    factor: u3 = 0,
    /// The column of the cell in the large character, from 0.
    column: u4 = 0,
    /// The row of the cell in the large character, from 0.
    row: u3 = 0,
    /// 0 in each cell of a frame. `render` uses it for a cell that it erased.
    erased: u1 = 0,
    /// Swaps the colour of the text and the colour behind it. It is here because
    /// `Attributes` is full.
    reverse: bool = false,
    /// Always 0.
    unused: u4 = 0,
};

/// A character with its style, in 32 bytes. Bytes of `text` that it does not use
/// are 0, so that two equal cells have equal bits.
///
/// ```zig
/// const cell: Cell = .init("世", 2, .{ .bold = true });
/// try out.writeAll(cell.bytes()); // "世"
/// ```
pub const Cell = extern struct {
    /// UTF-8 of one character, with its combining marks.
    text: [text_len_max]u8,
    /// The length of the text, and the number of cells.
    shape: Shape,
    /// Bold, dim and the other parts.
    attributes: Attributes,
    /// The colour of the text, from `packColour`.
    foreground: u32,
    /// The colour behind the text.
    background: u32,
    /// The colour of the underline. 0 without one.
    underline_colour: u32,
    /// The link, as a number of the `LinkTable` of the screen. 0 for none.
    link: u16,
    /// The part of a large character, from `Region.printScaled`.
    scale: Scale,

    /// A space with no style.
    pub const empty: Cell = .init(" ", 1, .{});

    /// Makes a cell.
    ///
    /// ```zig
    /// const cell: Cell = .init("a", 1, .{ .bold = true });
    /// ```
    ///
    /// Returns the cell. Its link is 0: `Region` sets the link. A `text` of more
    /// than `text_len_max` bytes stops the program in a safe build.
    pub fn init(
        /// At most `text_len_max` bytes of UTF-8.
        text: []const u8,
        /// The number of cells: 1, 2 for a wide character, or 0 for its second cell.
        width: u4,
        /// How it looks.
        style: Style,
    ) Cell {
        var cell: Cell = .{
            .text = @splat(0),
            .shape = .{ .len = @intCast(text.len), .width = width },
            .attributes = .{
                .bold = style.bold,
                .dim = style.dim,
                .italic = style.italic,
                .underline = style.underline,
                .strikethrough = style.strikethrough,
                .underline_style = if (style.underline) @backingInt(style.underline_style) else 0,
            },
            .foreground = packColour(style.foreground),
            .background = packColour(style.background),
            // A line that does not show must not make two cells differ.
            .underline_colour = if (style.underline) packColour(style.underline_colour) else 0,
            // The region sets it, because the screen holds the links.
            .link = 0,
            .scale = .{ .reverse = style.reverse },
        };
        @memcpy(cell.text[0..text.len], text);

        return cell;
    }

    /// Gives the text of the cell.
    ///
    /// ```zig
    /// try out.writeAll(cell.bytes());
    /// ```
    ///
    /// Returns the bytes, which are part of the cell.
    pub fn bytes(
        /// The cell.
        cell: *const Cell,
    ) []const u8 {
        return cell.text[0..cell.shape.len];
    }

    /// Tells if the text is one space.
    ///
    /// ```zig
    /// if (cell.isSpace()) continue;
    /// ```
    ///
    /// Returns `true` for a space with any style.
    pub fn isSpace(
        /// The cell.
        cell: *const Cell,
    ) bool {
        return cell.shape.len == 1 and cell.text[0] == ' ';
    }

    /// Compares the text and the style.
    ///
    /// ```zig
    /// if (next.eql(&shown)) continue;
    /// ```
    ///
    /// Returns `true` when all bits are equal.
    pub fn eql(
        /// One cell.
        cell: *const Cell,
        /// The other cell.
        other: *const Cell,
    ) bool {
        const a: *align(4) const [4]u64 = @ptrCast(cell);
        const b: *align(4) const [4]u64 = @ptrCast(other);

        return ((a[0] ^ b[0]) | (a[1] ^ b[1]) | (a[2] ^ b[2]) | (a[3] ^ b[3])) == 0;
    }
};

comptime {
    std.debug.assert(@sizeOf(Cell) == 32);
}

/// Puts a colour into 32 bits: the kind in the top byte, and the value below.
///
/// ```zig
/// const bits = packColour(.{ .indexed = 208 });
/// ```
///
/// Returns 0 for the default colour.
pub fn packColour(
    /// The colour.
    colour: Colour,
) u32 {
    return switch (colour) {
        .default => 0,
        .basic => |basic| 1 << 24 | @as(u32, @backingInt(basic)),
        .indexed => |index| 2 << 24 | @as(u32, index),
        .rgb => |rgb| 3 << 24 | @as(u32, rgb.r) << 16 | @as(u32, rgb.g) << 8 | rgb.b,
    };
}
