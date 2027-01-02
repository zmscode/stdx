//! Large block letters of 3 rows, such as the title of a program or a splash.
//!
//! ```zig
//! const draw = stdx.Io.Terminal.draw;
//! draw.writeBanner(area, "stdx", .{ .style = .{ .bold = true } });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const Gradient = @import("gradient.zig").Gradient;
const digits = @import("../live/digits.zig");

const Style = terminal_module.Style;
const Glyph = digits.Glyph;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const header: stdx.Io.Terminal.Region = undefined;
// docs:context const draw = stdx.Io.Terminal.draw;

/// The rows of a banner.
pub const banner_height = digits.height;

/// The most characters of a banner.
const text_len_max = 64;

/// The cells of a space.
const space_width = 2;

/// The letters. A lowercase letter uses the picture of its capital.
const letters = [_]Glyph{
    .{ .char = 'A', .width = 3, .rows = .{ "█▀█", "█▀█", "▀ ▀" } },
    .{ .char = 'B', .width = 3, .rows = .{ "█▀▄", "█▀▄", "▀▀ " } },
    .{ .char = 'C', .width = 3, .rows = .{ "█▀▀", "█  ", "▀▀▀" } },
    .{ .char = 'D', .width = 3, .rows = .{ "█▀▄", "█ █", "▀▀ " } },
    .{ .char = 'E', .width = 3, .rows = .{ "█▀▀", "█▀▀", "▀▀▀" } },
    .{ .char = 'F', .width = 3, .rows = .{ "█▀▀", "█▀▀", "▀  " } },
    .{ .char = 'G', .width = 4, .rows = .{ "█▀▀▀", "█ ▀█", "▀▀▀▀" } },
    .{ .char = 'H', .width = 3, .rows = .{ "█ █", "█▀█", "▀ ▀" } },
    .{ .char = 'I', .width = 3, .rows = .{ "▀█▀", " █ ", "▀▀▀" } },
    .{ .char = 'J', .width = 3, .rows = .{ "  █", "▄ █", "▀▀▀" } },
    .{ .char = 'K', .width = 3, .rows = .{ "█ █", "█▀▄", "▀ ▀" } },
    .{ .char = 'L', .width = 3, .rows = .{ "█  ", "█  ", "▀▀▀" } },
    .{ .char = 'M', .width = 5, .rows = .{ "█▄ ▄█", "█ ▀ █", "▀   ▀" } },
    .{ .char = 'N', .width = 4, .rows = .{ "█▄ █", "█ ▀█", "▀  ▀" } },
    .{ .char = 'O', .width = 3, .rows = .{ "█▀█", "█ █", "▀▀▀" } },
    .{ .char = 'P', .width = 3, .rows = .{ "█▀█", "█▀▀", "▀  " } },
    .{ .char = 'Q', .width = 3, .rows = .{ "█▀█", "█▄█", "  ▀" } },
    .{ .char = 'R', .width = 3, .rows = .{ "█▀█", "█▀▄", "▀ ▀" } },
    .{ .char = 'S', .width = 3, .rows = .{ "█▀▀", "▀▀█", "▀▀▀" } },
    .{ .char = 'T', .width = 3, .rows = .{ "▀█▀", " █ ", " ▀ " } },
    .{ .char = 'U', .width = 3, .rows = .{ "█ █", "█ █", "▀▀▀" } },
    .{ .char = 'V', .width = 3, .rows = .{ "█ █", "█ █", " ▀ " } },
    .{ .char = 'W', .width = 5, .rows = .{ "█   █", "█ ▄ █", "▀▀ ▀▀" } },
    .{ .char = 'X', .width = 3, .rows = .{ "▀▄▀", " █ ", "▀ ▀" } },
    .{ .char = 'Y', .width = 3, .rows = .{ "█ █", "▀█▀", " ▀ " } },
    .{ .char = 'Z', .width = 3, .rows = .{ "▀▀█", "▄▀ ", "▀▀▀" } },
};

/// How `writeBanner` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.draw.BannerOptions = .{ .ascii = true };
/// ```
pub const BannerOptions = struct {
    /// How the letters look.
    style: Style = .{},
    /// A colour for each column, from the left to the right. It replaces the
    /// foreground of `style`.
    gradient: ?Gradient = null,
    /// Uses `#` for each block, for a terminal without Unicode.
    ascii: bool = false,
};

/// Finds the picture of a character.
fn find(
    /// One byte of the text.
    char: u8,
) ?Glyph {
    for (letters) |glyph| {
        if (glyph.char == std.ascii.toUpper(char)) return glyph;
    }

    return digits.find(char);
}

/// Gives the cells that a banner needs.
///
/// ```zig
/// if (stdx.Io.Terminal.draw.bannerWidth("stdx") <= area.columns) {}
/// ```
///
/// Returns the width. A character without a large form takes no cells.
pub fn bannerWidth(
    /// The text. Only the first 64 bytes count.
    text: []const u8,
) u16 {
    var width: u16 = 0;
    for (text[0..@min(text.len, text_len_max)]) |char| {
        const cells: u16 = if (char == ' ') space_width else if (find(char)) |glyph| glyph.width else continue;
        width += cells + 1;
    }

    return width -| 1;
}

/// Writes text in large letters at the top left of a region. It has letters,
/// digits, spaces and some marks. Other characters do not show, and cells that do
/// not fit are lost.
///
/// ```zig
/// stdx.Io.Terminal.draw.writeBanner(header, "stdx", .{});
/// ```
pub fn writeBanner(
    /// Where it goes. It needs `banner_height` rows.
    area: Region,
    /// The text. Only the first 64 bytes show.
    text: []const u8,
    /// How it looks.
    options: BannerOptions,
) void {
    const total = bannerWidth(text);
    var column: u16 = 0;
    for (text[0..@min(text.len, text_len_max)]) |char| {
        if (char == ' ') column +|= space_width + 1;
        const glyph = find(char) orelse continue;
        for (glyph.rows, 0..) |row, at| {
            writeRow(area, .{ .row = @intCast(at), .column = column }, row, total, options);
        }
        column +|= glyph.width + 1;
    }
}

/// Writes one row of one letter, cell by cell.
fn writeRow(
    /// The region of the banner.
    area: Region,
    /// The first cell of the row.
    start: terminal_module.Position,
    /// The cells: spaces and half blocks of 3 bytes.
    row: []const u8,
    /// The width of the banner, for the gradient.
    total: u16,
    /// How it looks.
    options: BannerOptions,
) void {
    var column = start.column;
    var index: usize = 0;
    var style = options.style;
    while (index < row.len) : (column +|= 1) {
        const len: usize = if (row[index] == ' ') 1 else 3;
        defer index += len;
        if (len == 1) continue;
        if (options.gradient) |gradient| style.foreground = .{ .rgb = gradient.at(column, total) };
        const glyph = if (options.ascii) "#" else row[index..][0..len];
        _ = area.printAt(.{ .row = start.row, .column = column }, glyph, style);
    }
}
