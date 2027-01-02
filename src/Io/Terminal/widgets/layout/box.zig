//! Boxes around text, one line at a time or as a whole.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Style = terminal_module.Style;
const Position = terminal_module.Position;
const Error = terminal_module.StyleError;
const glyph_module = @import("../../screen/glyph.zig");
const textWidth = glyph_module.textWidth;
const Line = @import("rule.zig").Line;
const Alignment = @import("rule.zig").Alignment;
const writeClipped = @import("rule.zig").writeClipped;
const writeEdge = @import("rule.zig").writeEdge;
const Lines = @import("../../screen/wrap.zig").Lines;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var files: []const []const u8 = undefined;

/// A box that you write one line at a time: `top`, then `row` and `divider`, and
/// then `bottom`. Use it when you do not have all the rows at the start. Use
/// `writeBox` when you do.
///
/// ```zig
/// const box: stdx.Io.Terminal.draw.Box = .{ .width = 30, .line = .double };
/// try box.top(terminal, "Jobs");
/// try box.row(terminal, "compile");
/// try box.divider(terminal);
/// try box.row(terminal, "test");
/// try box.bottom(terminal);
/// ```
pub const Box = struct {
    /// The number of cells, with the two sides. Less than 2 writes nothing.
    width: u16,
    /// The kind of line.
    line: Line = .rounded,
    /// The empty cells between each side and the text.
    padding: u16 = 1,
    /// Where the text of a row goes.
    alignment: Alignment = .left,
    /// Where the title goes.
    title_alignment: Alignment = .left,
    /// How the lines look.
    style: Style = .{},
    /// How the title looks.
    title_style: Style = .{},
    /// How the text of a row looks.
    text_style: Style = .{},
    /// Continues a long row on the next line, and does not cut it.
    wrap: bool = false,
    /// Writes a new line after each part. Set it to `false` when you move the
    /// cursor yourself.
    newline: bool = true,

    /// Writes the top line.
    ///
    /// ```zig
    /// try box.top(terminal, "Jobs");
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn top(
        /// The box.
        box: Box,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// Text in the line, or `""`.
        title: []const u8,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.edge(&canvas, box.line.top_left, box.line.top_right, title);
    }

    /// Writes one line of text between the sides. A text that is too long is cut.
    ///
    /// ```zig
    /// try box.row(terminal, "compile");
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn row(
        /// The box.
        box: Box,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// One line of UTF-8. A control character, such as `\n`, shows as a space.
        text: []const u8,
    ) Error!void {
        var canvas: Canvas = .of(target);
        if (!box.wrap) return box.writeRow(&canvas, text);
        var lines = box.wrapping(text);
        var line: []const u8 = lines.next() orelse "";
        // Each turn takes a line of the text, so it ends.
        for (0..text.len + 1) |_| {
            try box.writeRow(&canvas, line);
            line = lines.next() orelse break;
        }
    }

    /// Cuts the text of a row into lines.
    fn wrapping(
        /// The box.
        box: Box,
        /// The text of the row.
        text: []const u8,
    ) Lines {
        const inner: usize = box.width -| 2;

        return .{ .text = text, .width = inner - @min(box.padding, inner / 2) * 2 };
    }

    /// Writes a row on a canvas.
    ///
    /// Errors: those of `writeStyled`.
    fn writeRow(
        /// The box.
        box: Box,
        /// Gets the row.
        canvas: *Canvas,
        /// One line of UTF-8.
        text: []const u8,
    ) Error!void {
        if (box.width < 2) return;
        const inner: usize = box.width - 2;
        const padding = @min(box.padding, inner / 2);
        const room = inner - padding * 2;
        const spare = room - @min(textWidth(text), room);
        const before: usize = switch (box.alignment) {
            .left => 0,
            .centre => spare / 2,
            .right => spare,
        };

        try canvas.repeat(box.line.vertical, 1, box.style);
        try canvas.repeat(" ", padding + before, .{});
        const written = try writeClipped(canvas, text, room - before, box.text_style);
        try canvas.repeat(" ", room - before - written + padding, .{});
        try canvas.repeat(box.line.vertical, 1, box.style);
        if (box.newline) try canvas.newline();
    }

    /// Writes a line across the box, between two rows.
    ///
    /// ```zig
    /// try box.divider(terminal);
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn divider(
        /// The box.
        box: Box,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.edge(&canvas, box.line.tee_right, box.line.tee_left, "");
    }

    /// Writes the bottom line.
    ///
    /// ```zig
    /// try box.bottom(terminal);
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn bottom(
        /// The box.
        box: Box,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
    ) Error!void {
        var canvas: Canvas = .of(target);
        try box.edge(&canvas, box.line.bottom_left, box.line.bottom_right, "");
    }

    /// Gives the lines that the rows take.
    fn lineCount(
        /// The box.
        box: Box,
        /// The rows of the box.
        rows: []const []const u8,
    ) usize {
        if (!box.wrap) return rows.len;
        var count: usize = 0;
        for (rows) |text| {
            var wrapped = box.wrapping(text);
            var taken: usize = 0;
            while (wrapped.next()) |_| taken += 1;
            count += @max(1, taken);
        }

        return count;
    }

    /// Writes a horizontal line of the box.
    ///
    /// Errors: those of `writeStyled`.
    fn edge(
        /// The box.
        box: Box,
        /// Gets the line.
        canvas: *Canvas,
        /// The character at the left end.
        left: []const u8,
        /// The character at the right end.
        right: []const u8,
        /// Text in the line, or `""`.
        title: []const u8,
    ) Error!void {
        if (box.width < 2) return;
        try writeEdge(canvas, box.width, .{
            .left = left,
            .fill = box.line.horizontal,
            .right = right,
            .title = title,
            .alignment = box.title_alignment,
            .style = box.style,
            .title_style = box.title_style,
        });
        if (box.newline) try canvas.newline();
    }
};

/// How `writeBox` draws. The fields with the names of `Box` mean the same.
///
/// ```zig
/// const options: draw.BoxOptions = .{ .title = "Result", .width = 30 };
/// ```
pub const BoxOptions = struct {
    /// Text in the top line.
    title: []const u8 = "",
    /// The number of cells, with the sides. `null` fits the box to its text.
    width: ?u16 = null,
    /// The number of lines, with the top and the bottom. Empty rows fill it, and
    /// rows that do not fit are lost. `null` fits the box to its rows.
    height: ?u16 = null,
    /// The kind of line.
    line: Line = .rounded,
    /// The empty cells between each side and the text.
    padding: u16 = 1,
    /// Where each row goes.
    alignment: Alignment = .left,
    /// Where the title goes.
    title_alignment: Alignment = .left,
    /// How the lines look.
    style: Style = .{},
    /// How the title looks.
    title_style: Style = .{},
    /// How the rows look.
    text_style: Style = .{},
    /// Continues a long row on the next line. Set `width` too.
    wrap: bool = false,
    /// The cell of the top left corner: of the screen for a terminal, and of the
    /// region for a region. `null` starts at the cursor. A terminal without escape
    /// codes cannot move, so it gets the box at the cursor.
    at: ?Position = null,
};

/// Writes a box around some rows of text. `target` is a `std.Io.Terminal` or a
/// `Region`. A `height` below 2 or a width below 2 writes nothing.
///
/// ```zig
/// // ╭─ Result ───────╮
/// // │ 3 tests passed │
/// // │ 0 failed       │
/// // ╰────────────────╯
/// try stdx.Io.Terminal.draw.writeBox(terminal, &.{ "3 tests passed", "0 failed" }, .{ .title = "Result" });
///
/// // A panel that fills a region of a screen.
/// try stdx.Io.Terminal.draw.writeBox(area, files, .{ .width = area.columns, .height = area.rows });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeBox(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// One entry for each row. It can be empty.
    rows: []const []const u8,
    /// How it looks.
    options: BoxOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    try writeBoxOn(&canvas, rows, options);
}

/// Writes a box on a canvas.
///
/// Errors: those of `writeStyled`.
fn writeBoxOn(
    /// Gets the box.
    canvas: *Canvas,
    /// One entry for each row.
    rows: []const []const u8,
    /// How it looks.
    options: BoxOptions,
) Error!void {
    if (options.height) |height| {
        if (height < 2) return;
    }
    const at: ?Position = if (canvas.canMove()) options.at else null;
    const box: Box = .{
        .width = options.width orelse fitWidth(rows, options),
        .line = options.line,
        .padding = options.padding,
        .alignment = options.alignment,
        .title_alignment = options.title_alignment,
        .style = options.style,
        .title_style = options.title_style,
        .text_style = options.text_style,
        .wrap = options.wrap,
        .newline = at == null,
    };
    const count: usize = if (options.height) |height| height - 2 else box.lineCount(rows);

    var position = at orelse Position{};
    if (at != null) try canvas.moveTo(position);
    try box.edge(canvas, box.line.top_left, box.line.top_right, options.title);
    var index: usize = 0;
    var wrapped: Lines = .{ .text = "", .width = 0 };
    for (0..count) |_| {
        var text: []const u8 = "";
        if (wrapped.next()) |line| {
            text = line;
        } else if (index < rows.len) {
            text = rows[index];
            if (box.wrap) {
                wrapped = box.wrapping(text);
                text = wrapped.next() orelse "";
            }
            index += 1;
        }
        position.row +|= 1;
        if (at != null) try canvas.moveTo(position);
        try box.writeRow(canvas, text);
    }
    position.row +|= 1;
    if (at != null) try canvas.moveTo(position);
    try box.edge(canvas, box.line.bottom_left, box.line.bottom_right, "");
}

/// Gives the width of a box that cuts no row and no title, at most the largest
/// `u16`.
fn fitWidth(
    /// The rows of the box.
    rows: []const []const u8,
    /// The title and the padding.
    options: BoxOptions,
) u16 {
    var content: usize = 0;
    for (rows) |text| content = @max(content, textWidth(text));
    var width = content + @as(usize, options.padding) * 2 + 2;
    // The sides, and the line and the space on each side of the title.
    if (options.title.len > 0) width = @max(width, textWidth(options.title) + 6);

    return std.math.cast(u16, width) orelse std.math.maxInt(u16);
}
