//! A canvas of dots: 2 by 4 dots in each cell, with Braille characters.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;

// docs:context var cells: [80 * 24]stdx.Io.Terminal.draw.Dots.Cell = undefined;
// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var theme: stdx.Io.Terminal.Theme = undefined;

/// The characters of a dot canvas and of a chart.
///
/// ```zig
/// const marks: draw.Marks = .ascii;
/// ```
pub const Marks = enum {
    /// Braille characters, with 2 dots across and 4 dots down in each cell.
    braille,
    /// ASCII only, with 1 dot in each cell.
    ascii,

    /// Gives the number of dots across one cell.
    ///
    /// ```zig
    /// // A chart of 40 cells has this many dots across.
    /// const dots_across = 40 * marks.across(); // 80 with Braille
    /// ```
    ///
    /// Returns 2 or 1.
    pub fn across(
        /// The characters.
        marks: Marks,
    ) u16 {
        return switch (marks) {
            .braille => 2,
            .ascii => 1,
        };
    }

    /// Gives the number of dots down one cell.
    ///
    /// ```zig
    /// // A chart of 10 cells has this many dots down.
    /// const dots_down = 10 * marks.down(); // 40 with Braille
    /// ```
    ///
    /// Returns 4 or 1.
    pub fn down(
        /// The characters.
        marks: Marks,
    ) u16 {
        return switch (marks) {
            .braille => 4,
            .ascii => 1,
        };
    }
};

/// A grid of dots that draws into a `Region`. Dot (0, 0) is at the top left. Each
/// dot has an ink, which is a number for its style. One cell has one ink: that
/// of its last dot.
///
/// ```zig
/// var cells: [40 * 10]draw.Dots.Cell = undefined;
/// var dots: draw.Dots = .init(&cells, 40, 10, .braille);
/// dots.line(.{ .x = 0, .y = dots.height() - 1 }, .{ .x = dots.width() - 1, .y = 0 }, 0);
/// dots.draw(area, .{});
/// ```
pub const Dots = struct {
    /// The cells, line by line, in the buffer of the caller.
    cells: []Cell,
    /// The cells across.
    columns: u16,
    /// The cells down.
    rows: u16,
    /// The characters.
    marks: Marks,

    /// The most cells across and down. A larger size is cut to it.
    pub const side_max = 8192;

    /// The dots of one cell.
    ///
    /// ```zig
    /// var cells: [80 * 24]draw.Dots.Cell = undefined;
    /// ```
    pub const Cell = struct {
        /// One bit for each dot, in the order of the Braille characters.
        mask: u8 = 0,
        /// The ink of the last dot.
        ink: u8 = 0,
    };

    /// The place of a dot.
    ///
    /// ```zig
    /// const point: draw.Dots.Point = .{ .x = 3, .y = 7 };
    /// ```
    pub const Point = struct {
        /// Dots from the left.
        x: u16,
        /// Dots from the top.
        y: u16,
    };

    /// Which dots of a line show. It tells lines apart without colour.
    ///
    /// ```zig
    /// const pattern: draw.Dots.Pattern = .dashed;
    /// ```
    pub const Pattern = enum {
        /// All dots.
        solid,
        /// One dot in 2.
        dotted,
        /// 4 dots in 6.
        dashed,

        /// Tells if a dot shows, from its place along the longer side of its line.
        fn has(pattern: Pattern, place: i32) bool {
            return switch (pattern) {
                .solid => true,
                .dotted => @mod(place, 2) == 0,
                .dashed => @mod(place, 6) < 4,
            };
        }
    };

    /// How `draw` writes the dots.
    ///
    /// ```zig
    /// const options: draw.Dots.DrawOptions = .{ .styles = &.{.{ .bold = true }} };
    /// ```
    pub const DrawOptions = struct {
        /// The style of each ink. An ink with no style is plain.
        styles: []const Style = &.{},
        /// The character of each ink with `.ascii`. They repeat.
        glyphs: []const []const u8 = &.{ "*", "+", "x", "o", "#", "@" },
    };

    /// Makes an empty grid in `buffer`. When the buffer is too small, the grid has
    /// fewer rows.
    ///
    /// ```zig
    /// var dots: draw.Dots = .init(&cells, area.columns, area.rows, .braille);
    /// ```
    ///
    /// Returns the grid.
    pub fn init(
        /// Holds the cells. It must stay valid while you use the grid.
        buffer: []Cell,
        /// The cells across.
        columns: u16,
        /// The cells down.
        rows: u16,
        /// The characters.
        marks: Marks,
    ) Dots {
        const wide: u16 = @min(columns, side_max);
        const high: u16 = if (wide == 0) 0 else @intCast(@min(rows, side_max, buffer.len / wide));
        const cells = buffer[0 .. @as(usize, wide) * high];
        @memset(cells, .{});

        return .{ .cells = cells, .columns = wide, .rows = high, .marks = marks };
    }

    /// Gives the number of dots across.
    ///
    /// ```zig
    /// // The last dot at the right.
    /// const right = dots.width() - 1;
    /// ```
    ///
    /// Returns the number.
    pub fn width(
        /// The grid.
        dots: Dots,
    ) u16 {
        return dots.columns * dots.marks.across();
    }

    /// Gives the number of dots down.
    ///
    /// ```zig
    /// // The last dot at the bottom.
    /// const bottom = dots.height() - 1;
    /// ```
    ///
    /// Returns the number.
    pub fn height(
        /// The grid.
        dots: Dots,
    ) u16 {
        return dots.rows * dots.marks.down();
    }

    /// Sets one dot. A dot outside the grid does nothing.
    ///
    /// ```zig
    /// dots.set(.{ .x = 3, .y = 7 }, 1);
    /// ```
    pub fn set(
        /// The grid.
        dots: *Dots,
        /// The dot.
        point: Point,
        /// The number of its style.
        ink: u8,
    ) void {
        if (point.x >= dots.width() or point.y >= dots.height()) return;
        const across = dots.marks.across();
        const down = dots.marks.down();
        const index = @as(usize, point.y / down) * dots.columns + point.x / across;
        const left = [4]u8{ 0x01, 0x02, 0x04, 0x40 };
        const right = [4]u8{ 0x08, 0x10, 0x20, 0x80 };
        const column = if (point.x % across == 0) left else right;
        dots.cells[index].mask |= column[point.y % down];
        dots.cells[index].ink = ink;
    }

    /// Sets the dots of a straight line, with both ends.
    ///
    /// ```zig
    /// dots.line(.{ .x = 0, .y = 0 }, .{ .x = 20, .y = 7 }, 0);
    /// ```
    pub fn line(
        /// The grid.
        dots: *Dots,
        /// One end.
        from: Point,
        /// The other end.
        to: Point,
        /// The number of the style.
        ink: u8,
    ) void {
        dots.patternLine(from, to, ink, .solid);
    }

    /// Sets the dots of a straight line that `pattern` keeps. A line that goes up
    /// or down more than one dot keeps both ends, so that spikes stay.
    ///
    /// ```zig
    /// dots.patternLine(.{ .x = 0, .y = 3 }, .{ .x = 39, .y = 3 }, 1, .dashed);
    /// ```
    pub fn patternLine(
        /// The grid.
        dots: *Dots,
        /// One end.
        from: Point,
        /// The other end.
        to: Point,
        /// The number of the style.
        ink: u8,
        /// Which dots show.
        pattern: Pattern,
    ) void {
        const end_x: i32 = to.x;
        const end_y: i32 = to.y;
        var x: i32 = from.x;
        var y: i32 = from.y;
        const span_x: i32 = @intCast(@abs(end_x - x));
        const span_y: i32 = @intCast(@abs(end_y - y));
        const step_x: i32 = if (x < end_x) 1 else -1;
        const step_y: i32 = if (y < end_y) 1 else -1;
        var rest = span_x - span_y;
        const is_steep = span_y > 1;
        // A line has at most one dot for each step of its longer side.
        for (0..@intCast(@max(span_x, span_y) + 1)) |_| {
            const is_end = (x == from.x and y == from.y) or (x == end_x and y == end_y);
            if (pattern.has(if (span_x >= span_y) x else y) or (is_steep and is_end)) {
                dots.set(.{ .x = @intCast(x), .y = @intCast(y) }, ink);
            }
            const twice = rest * 2;
            if (twice > -span_y) {
                rest -= span_y;
                x += step_x;
            }
            if (twice < span_x) {
                rest += span_x;
                y += step_y;
            }
        }
    }

    /// Writes the cells that have a dot into `area`, from its top left cell. The
    /// other cells of `area` do not change.
    ///
    /// ```zig
    /// dots.draw(area, .{ .styles = &.{ theme.accent, theme.muted } });
    /// ```
    pub fn draw(
        /// The grid.
        dots: Dots,
        /// Where to draw.
        area: Region,
        /// The styles.
        options: DrawOptions,
    ) void {
        for (dots.cells, 0..) |cell, index| {
            if (cell.mask == 0) continue;
            const style: Style = if (cell.ink < options.styles.len) options.styles[cell.ink] else .{};
            var buffer: [4]u8 = undefined;
            const text: []const u8 = switch (dots.marks) {
                .braille => brailleOf(&buffer, cell.mask),
                .ascii => if (options.glyphs.len == 0) "*" else options.glyphs[cell.ink % options.glyphs.len],
            };
            _ = area.printAt(.{
                .row = @intCast(index / dots.columns),
                .column = @intCast(index % dots.columns),
            }, text, style);
        }
    }
};

/// Gives the UTF-8 of the Braille character of a mask. It is U+2800 plus the mask.
fn brailleOf(
    /// Holds the character.
    buffer: *[4]u8,
    /// One bit for each dot.
    mask: u8,
) []const u8 {
    buffer[0] = 0xe2;
    buffer[1] = 0xa0 | (mask >> 6);
    buffer[2] = 0x80 | (mask & 0x3f);

    return buffer[0..3];
}
