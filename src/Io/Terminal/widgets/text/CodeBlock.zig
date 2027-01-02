//! Source code with colours, line numbers and marked lines. Print it to a
//! terminal, or scroll it in a region.
//!
//! ```zig
//! // Print line 3 of a file as the cause of an error.
//! try stdx.Io.Terminal.CodeBlock.write(terminal, source, .{
//!     .title = "src/main.zig",
//!     .highlighted = .{ .first = 3, .last = 3 },
//! });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const Line = @import("../layout/rule.zig").Line;
const scrollbar = @import("../controls/scrollbar.zig");
const safe = @import("safe.zig");
const highlight = @import("highlight.zig");
const code_line = @import("code_line.zig");
const Scroller = @import("Scroller.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const source: []const u8 = "";
// docs:context const path: []const u8 = "src/main.zig";
// docs:context var block: stdx.Io.Terminal.CodeBlock = undefined;
// docs:context const finding: struct { line: usize } = undefined;

/// The type of this file.
const CodeBlock = @This();

/// The most lines that a block shows.
pub const lines_max = 1_000_000;

/// The position of the view.
scroller: Scroller = .{},
/// The line that `show` asked for. The next `draw` moves to it.
wanted: ?usize = null,
/// Where the last `draw` wrote the code, without the line numbers and the
/// border, in cells of the screen. Give it to `Selection.allow`.
text_place: ?Region.Rect = null,

/// Lines that stand out, by the numbers that show.
///
/// ```zig
/// const range: stdx.Io.Terminal.CodeBlock.LineRange = .{ .first = 4, .last = 6 };
/// ```
pub const LineRange = struct {
    /// The number of the first line.
    first: usize,
    /// The number of the last line.
    last: usize,
};

/// How a block looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.CodeBlock.Options = .{ .language = .json, .border = null };
/// ```
pub const Options = struct {
    /// The language of the text.
    language: highlight.Language = .zig,
    /// The styles of the tokens.
    theme: highlight.Theme = .{},
    /// Shows the number of each line.
    line_numbers: bool = true,
    /// The number of the first line of the text, for a part of a file.
    first_line: usize = 1,
    /// Lines that stand out. They also get a mark at the left side.
    highlighted: ?LineRange = null,
    /// Goes over the styles of a line that stands out.
    highlight_style: Style = .{ .bold = true },
    /// How the mark of such a line looks.
    mark_style: Style = .{ .foreground = .{ .basic = .yellow }, .bold = true },
    /// How the numbers and the line after them look.
    gutter_style: Style = .{ .dim = true },
    /// Goes in the top line of the border. Without a border, it is a line above.
    title: []const u8 = "",
    /// How the title looks.
    title_style: Style = .{ .bold = true },
    /// The characters of a border around the block. `null` shows no border.
    border: ?Line = .rounded,
    /// How the border looks.
    border_style: Style = .{ .dim = true },
    /// Use `.ascii` for an output that cannot show Unicode. It also changes the
    /// border.
    glyphs: Glyphs = .unicode,
    /// The cells between two tab stops.
    tab_width: u8 = 4,
    /// The most cells of the block on a terminal. A region uses its own width.
    width: u16 = 100,
};

/// The characters of the mark, the gutter and a cut line.
///
/// ```zig
/// const options: stdx.Io.Terminal.CodeBlock.Options = .{ .glyphs = .ascii };
/// ```
pub const Glyphs = enum {
    /// Box and mark characters.
    unicode,
    /// ASCII only.
    ascii,
};

/// The sizes of one frame.
const Layout = struct {
    /// All of the cells of the block.
    width: usize,
    /// The digits of the largest line number.
    digits: usize,
    /// The cells before the code, without the border.
    gutter: usize,
    /// The cells for the code.
    body: usize,
    /// The lines of the text.
    count: usize,
    /// The cells of the longest line.
    longest: usize,
    /// The border, or `null`.
    border: ?Line,
};

/// Splits `text` into lines. A new line at the end starts no line.
fn lineIterator(
    /// The text.
    text: []const u8,
) std.mem.SplitIterator(u8, .scalar) {
    const trimmed = if (std.mem.endsWith(u8, text, "\n")) text[0 .. text.len - 1] else text;
    var lines = std.mem.splitScalar(u8, trimmed, '\n');
    if (text.len == 0) _ = lines.next();

    return lines;
}

/// Finds the sizes. `room` is the most cells.
fn measure(
    /// The text.
    text: []const u8,
    /// How it looks.
    options: Options,
    /// The most cells.
    room: usize,
) Layout {
    var count: usize = 0;
    var longest: usize = 0;
    var lines = lineIterator(text);
    for (0..lines_max) |_| {
        const part = lines.next() orelse break;
        count += 1;
        longest = @max(longest, code_line.lineWidth(std.mem.trimEnd(u8, part, "\r"), options.tab_width));
    }
    var digits: usize = 1;
    var rest = options.first_line +| (count -| 1);
    while (rest >= 10) : (rest /= 10) digits += 1;
    var border = options.border;
    if (border != null and options.glyphs == .ascii) border = .ascii;
    // The mark, the number, a space, a line and a space.
    const marks: usize = if (options.highlighted != null) 2 else 0;
    const wanted = marks + if (options.line_numbers) digits + 3 else 0;
    const frame: usize = if (border != null) 4 else 0;
    const title = safe.safeWidth(options.title) + @as(usize, if (border != null) 6 else 0);
    const width = @min(room, @max(wanted + longest + frame, title));
    // A gutter that leaves no cell for the code does not show.
    const gutter = if (wanted < width) wanted else 0;

    return .{ .width = width, .digits = digits, .gutter = gutter, .body = width -| (gutter + frame), .count = count, .longest = longest, .border = if (width >= 4) border else null };
}

/// Writes all of the text, and a new line after each row. On a terminal, the block
/// is as wide as its content, up to `options.width`. In a region, it fills the
/// width and shows the first lines.
///
/// ```zig
/// try stdx.Io.Terminal.CodeBlock.write(terminal, source, .{ .language = .zig });
/// ```
///
/// Errors: those of `writeStyled`. A region has none.
pub fn write(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The source. Any bytes are permitted.
    text: []const u8,
    /// How it looks.
    options: Options,
) Error!void {
    var canvas: Canvas = .of(target);
    const is_region = @TypeOf(target) == Region;
    var layout = measure(text, options, if (is_region) target.columns else options.width);
    if (is_region) {
        layout.body += target.columns - layout.width;
        layout.width = target.columns;
        if (layout.width < 4) layout.border = null;
    }
    var rows: usize = std.math.maxInt(usize);
    if (is_region) rows = target.rows -| headerRows(layout, options) -| @intFromBool(layout.border != null);
    try writeHeader(&canvas, layout, options);
    try writeLines(&canvas, layout, text, .{ .rows = rows }, options);
    if (layout.border) |border| {
        try canvas.text(border.bottom_left, options.border_style);
        try canvas.repeat(border.horizontal, layout.width - 2, options.border_style);
        try canvas.text(border.bottom_right, options.border_style);
        try canvas.newline();
    }
}

/// Gives the rows of the top line.
fn headerRows(
    /// The sizes.
    layout: Layout,
    /// How it looks.
    options: Options,
) usize {
    return @intFromBool(layout.border != null or options.title.len > 0);
}

/// Writes the top border with the title, or the title alone.
///
/// Errors: those of `writeStyled`.
fn writeHeader(
    /// Gets the line.
    canvas: *Canvas,
    /// The sizes.
    layout: Layout,
    /// How it looks.
    options: Options,
) Error!void {
    if (headerRows(layout, options) == 0) return;
    const border = layout.border orelse {
        _ = try safe.writeCut(canvas, options.title, layout.width, options.title_style, .{});
        return canvas.newline();
    };
    var used: usize = 2;
    try canvas.text(border.top_left, options.border_style);
    if (options.title.len > 0 and layout.width > 6) {
        try canvas.text(border.horizontal, options.border_style);
        try canvas.text(" ", .{});
        used += 3 + try safe.writeCut(canvas, options.title, layout.width - 6, options.title_style, .{});
        try canvas.text(" ", .{});
    }
    try canvas.repeat(border.horizontal, layout.width -| used, options.border_style);
    try canvas.text(border.top_right, options.border_style);
    try canvas.newline();
}

/// The lines in view.
const View = struct {
    /// The first line, from 0.
    offset: usize = 0,
    /// The most rows.
    rows: usize,
    /// The cells that are out of sight at the left.
    column: usize = 0,
};

/// Writes the lines in view.
///
/// Errors: those of `writeStyled`.
fn writeLines(
    /// Gets the lines.
    canvas: *Canvas,
    /// The sizes.
    layout: Layout,
    /// The source.
    text: []const u8,
    /// The part in view.
    view: View,
    /// How it looks.
    options: Options,
) Error!void {
    var lines = lineIterator(text);
    var index: usize = 0;
    while (index < layout.count and index -| view.offset < view.rows) : (index += 1) {
        const part = lines.next() orelse break;
        if (index < view.offset) continue;
        try writeRow(canvas, layout, std.mem.trimEnd(u8, part, "\r"), index, view.column, options);
        try canvas.newline();
    }
}

/// Writes one line with its gutter and the border at its sides.
///
/// Errors: those of `writeStyled`.
fn writeRow(
    /// Gets the row.
    canvas: *Canvas,
    /// The sizes.
    layout: Layout,
    /// The line of the text.
    part: []const u8,
    /// Its index, from 0.
    index: usize,
    /// The cells out of sight at the left.
    skip: usize,
    /// How it looks.
    options: Options,
) Error!void {
    const number = options.first_line +| index;
    const is_marked = if (options.highlighted) |range| number >= range.first and number <= range.last else false;
    const is_ascii = options.glyphs == .ascii;
    if (layout.border) |border| {
        try canvas.text(border.vertical, options.border_style);
        try canvas.text(" ", .{});
    }
    if (options.highlighted != null and layout.gutter > 0) {
        const mark: []const u8 = if (!is_marked) "  " else if (is_ascii) "> " else "▌ ";
        try canvas.text(mark, options.mark_style);
    }
    if (options.line_numbers and layout.gutter > 0) {
        var buffer: [24]u8 = undefined;
        // A `usize` fits.
        const digits = std.fmt.bufPrint(&buffer, "{d}", .{number}) catch unreachable;
        try canvas.repeat(" ", layout.digits -| digits.len, .{});
        try canvas.text(digits, if (is_marked) options.mark_style else options.gutter_style);
        try canvas.text(if (is_ascii) " | " else " │ ", options.gutter_style);
    }
    var tokens: [highlight.line_tokens_max]highlight.Token = undefined;
    _ = try code_line.writeCodeLine(canvas, part, .{
        .width = layout.body,
        .style = if (is_marked) options.highlight_style else .{},
        .tokens = highlight.line(&tokens, part, options.language),
        .theme = options.theme,
        .tab_width = options.tab_width,
        .skip = skip,
        .cut_mark = if (is_ascii) ">" else "…",
        .is_padded = layout.border != null,
    });
    if (layout.border) |border| {
        try canvas.text(" ", .{});
        try canvas.text(border.vertical, options.border_style);
    }
}

/// Moves the view to a line at the next `draw`, with some lines above it.
///
/// ```zig
/// block.show(finding.line);
/// ```
pub fn show(
    /// The block.
    block: *CodeBlock,
    /// The number of the line, as it shows.
    number: usize,
) void {
    block.wanted = number;
}

/// Writes the part of the text that the view shows, with a scrollbar when the
/// text is taller. The block does not keep `text`.
///
/// ```zig
/// block.draw(area, source, .{ .title = path });
/// ```
pub fn draw(
    /// The block.
    block: *CodeBlock,
    /// Where to write.
    area: Region,
    /// The source. Any bytes are permitted.
    text: []const u8,
    /// How it looks.
    options: Options,
) void {
    var layout = measure(text, options, area.columns);
    layout.body += area.columns - layout.width;
    layout.width = area.columns;
    if (area.columns < 4) layout.border = null;
    const top = headerRows(layout, options);
    const rows = area.rows -| top -| @intFromBool(layout.border != null);
    // Without a border, the bar takes a column of its own.
    const has_bar = layout.count > rows and area.columns > 1;
    if (has_bar and layout.border == null) {
        layout.width -= 1;
        layout.body -|= 1;
    }
    const left: u16 = @intCast(@min(layout.gutter + @as(usize, if (layout.border != null) 2 else 0), area.columns));
    const code = area.sub(
        .{ .row = @intCast(top), .column = left },
        .{ .rows = @intCast(rows), .columns = @intCast(@min(layout.body, area.columns - left)) },
    );
    block.text_place = code.rect();
    block.scroller.fit(area.rect(), layout.count, rows);
    block.scroller.column_max = layout.longest -| layout.body;
    block.scroller.column = @min(block.scroller.column, block.scroller.column_max);
    if (block.wanted) |number| {
        block.wanted = null;
        block.scroller.offset = @min(number -| options.first_line -| rows / 3, layout.count -| rows);
    }
    var canvas: Canvas = .of(area);
    // A region has no errors.
    writeHeader(&canvas, layout, options) catch unreachable;
    const view: View = .{ .offset = block.scroller.offset, .rows = rows, .column = block.scroller.column };
    writeLines(&canvas, layout, text, view, options) catch unreachable;
    if (layout.border) |border| drawBottom(area, border, options);
    if (!has_bar) return;
    const bar = area.sub(
        .{ .row = @intCast(top), .column = area.columns - 1 },
        .{ .rows = @intCast(rows), .columns = 1 },
    );
    scrollbar.writeScrollbar(bar, block.scroller.scroll(), .{ .track_style = options.border_style });
}

/// Writes the sides of the empty rows and the bottom border of a region.
fn drawBottom(
    /// The region of the block.
    area: Region,
    /// The characters.
    border: Line,
    /// How it looks.
    options: Options,
) void {
    if (area.rows < 2) return;
    const last = area.rows - 1;
    var row: u16 = 1;
    while (row < last) : (row += 1) {
        _ = area.printAt(.{ .row = row }, border.vertical, options.border_style);
        _ = area.printAt(.{ .row = row, .column = area.columns - 1 }, border.vertical, options.border_style);
    }
    var canvas: Canvas = .of(area.row(last));
    // A region has no errors.
    canvas.text(border.bottom_left, options.border_style) catch unreachable;
    canvas.repeat(border.horizontal, area.columns - 2, options.border_style) catch unreachable;
    canvas.text(border.bottom_right, options.border_style) catch unreachable;
}

/// Scrolls with the keys and the wheel. See `Scroller.handle`.
///
/// ```zig
/// if (block.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event.
pub fn handle(
    /// The block.
    block: *CodeBlock,
    /// The event.
    event: input_parser.Event,
) bool {
    return block.scroller.handle(event);
}
