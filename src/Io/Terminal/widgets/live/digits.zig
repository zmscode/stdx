//! Large digits of 3 rows, made of half blocks, for the value of a tile.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;

/// The rows of a large character.
pub const height = 3;

/// The most characters of a large text.
const text_len_max = 64;

/// One large character.
///
/// ```zig
/// // A minus sign of 2 cells, with its 3 rows from the top.
/// const dash: Glyph = .{ .char = '-', .width = 2, .rows = .{ "  ", "▀▀", "  " } };
/// ```
pub const Glyph = struct {
    /// The character that it shows.
    char: u8,
    /// The cells of each row.
    width: u8,
    /// The rows, from the top.
    rows: [height][]const u8,
};

/// The characters that have a large form.
const glyphs = [_]Glyph{
    .{ .char = '0', .width = 3, .rows = .{ "█▀█", "█ █", "▀▀▀" } },
    .{ .char = '1', .width = 3, .rows = .{ "▄█ ", " █ ", "▀▀▀" } },
    .{ .char = '2', .width = 3, .rows = .{ "▀▀█", "█▀▀", "▀▀▀" } },
    .{ .char = '3', .width = 3, .rows = .{ "▀▀█", " ▀█", "▀▀▀" } },
    .{ .char = '4', .width = 3, .rows = .{ "█ █", "▀▀█", "  ▀" } },
    .{ .char = '5', .width = 3, .rows = .{ "█▀▀", "▀▀█", "▀▀▀" } },
    .{ .char = '6', .width = 3, .rows = .{ "█▀▀", "█▀█", "▀▀▀" } },
    .{ .char = '7', .width = 3, .rows = .{ "▀▀█", "  █", "  ▀" } },
    .{ .char = '8', .width = 3, .rows = .{ "█▀█", "█▀█", "▀▀▀" } },
    .{ .char = '9', .width = 3, .rows = .{ "█▀█", "▀▀█", "▀▀▀" } },
    .{ .char = '.', .width = 1, .rows = .{ " ", " ", "▀" } },
    .{ .char = ',', .width = 1, .rows = .{ " ", " ", "█" } },
    .{ .char = ':', .width = 1, .rows = .{ "▄", "▄", " " } },
    .{ .char = '-', .width = 3, .rows = .{ "   ", "▀▀▀", "   " } },
    .{ .char = '+', .width = 3, .rows = .{ " ▄ ", "▀█▀", "   " } },
    .{ .char = '/', .width = 3, .rows = .{ "  █", " █ ", "▀  " } },
    .{ .char = '%', .width = 3, .rows = .{ "▀ █", " █ ", "▀ ▀" } },
    .{ .char = 'k', .width = 3, .rows = .{ "█  ", "█▄▀", "▀ ▀" } },
    .{ .char = 'M', .width = 5, .rows = .{ "█▄ ▄█", "█ ▀ █", "▀   ▀" } },
    .{ .char = 'G', .width = 4, .rows = .{ "█▀▀▀", "█ ▀█", "▀▀▀▀" } },
};

/// Finds the large form of a character, or `null`.
///
/// ```zig
/// const glyph = find('7') orelse return; // A letter such as 'x' gives `null`.
/// const cells = glyph.width; // 3
/// ```
pub fn find(
    /// One byte of the text.
    char: u8,
) ?Glyph {
    for (glyphs) |glyph| {
        if (glyph.char == char) return glyph;
    }

    return null;
}

/// Gives the cells of `text` in large characters, with one cell between two of
/// them.
///
/// ```zig
/// const cells = width("12.4k") orelse return;
/// ```
///
/// Returns the number of cells, or `null` when the text is empty, has more than 64
/// bytes or has a character with no large form.
pub fn width(
    /// Digits and the marks `. , : - + / % k M G`.
    text: []const u8,
) ?usize {
    if (text.len == 0 or text.len > text_len_max) return null;
    var cells: usize = text.len - 1;
    for (text) |char| cells += (find(char) orelse return null).width;

    return cells;
}

/// Writes `text` in large characters at the top left of the region. A character
/// with no large form takes no space.
///
/// ```zig
/// write(area, "98%", .{ .bold = true });
/// ```
pub fn write(
    /// Where it goes, with `height` rows.
    area: Region,
    /// The text, of which at most 64 bytes show.
    text: []const u8,
    /// How it looks.
    style: Style,
) void {
    var column: u16 = 0;
    for (text[0..@min(text.len, text_len_max)]) |char| {
        const glyph = find(char) orelse continue;
        for (glyph.rows, 0..) |row, at| {
            _ = area.printAt(.{ .row = @intCast(at), .column = column }, row, style);
        }
        column +|= glyph.width + 1;
    }
}
