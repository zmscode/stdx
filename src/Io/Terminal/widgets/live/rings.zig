//! Large spinners: a ring of Braille dots with an arc that turns. The ring is a
//! rectangle or a circle, and fills its region. Each frame comes from a count of
//! ticks only.
//!
//! ```zig
//! const ring: stdx.Io.Terminal.draw.Ring = .{ .shape = .circle };
//! ring.draw(area.sub(.{}, .{ .rows = 4, .columns = 8 }), tick);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;
const Size = terminal_module.Size;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var tick: u64 = 0;

/// The most rows of a ring.
const rows_max = 64;
/// The most columns of a ring.
const columns_max = 128;

/// A ring of dots. A Braille character has 2 dots across and 4 dots down.
///
/// ```zig
/// const slow: stdx.Io.Terminal.draw.Ring = .{ .arc_percent = 60, .direction = .anticlockwise };
/// ```
pub const Ring = struct {
    /// The shape of the ring.
    shape: Shape = .rectangle,
    /// The way the arc turns.
    direction: Direction = .clockwise,
    /// The part of the ring that the arc covers, from 1 to 100.
    arc_percent: u8 = 35,
    /// The width of the line of the ring, in dots, from 1 to 4.
    thickness: u8 = 2,
    /// Fills the middle with dim dots.
    centre: bool = false,
    /// Also shows the dots of the ring that are not in the arc.
    track: bool = false,
    /// Shows `#` for the arc and `.` for the track, in the place of dots.
    ascii: bool = false,
    /// How the arc looks.
    style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How the track looks.
    track_style: Style = .{ .dim = true },

    /// The shape of a ring.
    ///
    /// ```zig
    /// const ring: stdx.Io.Terminal.draw.Ring = .{ .shape = .circle };
    /// ```
    pub const Shape = enum {
        /// The sides of the region, with round corners.
        rectangle,
        /// A circle, or an oval in a region that is not square.
        circle,
    };

    /// The way that an arc turns.
    ///
    /// ```zig
    /// const ring: stdx.Io.Terminal.draw.Ring = .{ .direction = .anticlockwise };
    /// ```
    pub const Direction = enum {
        /// As the hands of a clock.
        clockwise,
        /// Against the hands of a clock.
        anticlockwise,
    };

    /// Gives the size of a ring that looks square: 2 columns for each row.
    ///
    /// ```zig
    /// ring.draw(area.centred(stdx.Io.Terminal.draw.Ring.squareSize(4)), tick);
    /// ```
    ///
    /// Returns the size.
    pub fn squareSize(
        /// The rows of the ring.
        rows: u16,
    ) Size {
        return .{ .rows = rows, .columns = rows *| 2 };
    }

    /// Writes one frame into the whole region. One tick moves the arc by about one
    /// dot. It uses at most 64 rows and 128 columns.
    ///
    /// ```zig
    /// ring.draw(area, tick);
    /// ```
    pub fn draw(
        /// The ring.
        ring: Ring,
        /// Where the ring goes.
        area: Region,
        /// A count that grows, such as 12 each second.
        tick: u64,
    ) void {
        const rows = @min(area.rows, rows_max);
        const columns = @min(area.columns, columns_max);
        if (rows == 0 or columns == 0) return;
        const dots: Dots = .{
            .width = @as(u32, columns) * 2,
            .height = @as(u32, rows) * 4,
            .thickness = std.math.clamp(ring.thickness, 1, 4),
        };
        const steps = dots.steps(ring.shape);
        const step: f32 = @floatFromInt(tick % steps);
        const head = step / @as(f32, @floatFromInt(steps));
        for (0..rows) |row| {
            for (0..columns) |column| {
                ring.drawCell(area, .{ .row = @intCast(row), .column = @intCast(column) }, dots, head);
            }
        }
    }

    /// Writes one character of the ring. A cell with no dot does not change.
    fn drawCell(
        /// The ring.
        ring: Ring,
        /// The region of the ring.
        area: Region,
        /// The cell.
        cell: terminal_module.Position,
        /// The size of the ring in dots.
        dots: Dots,
        /// The place of the head of the arc, from 0 to 1.
        head: f32,
    ) void {
        // The bit of each dot of a Braille character, row by row.
        const bits = [4][2]u8{ .{ 0x01, 0x08 }, .{ 0x02, 0x10 }, .{ 0x04, 0x20 }, .{ 0x40, 0x80 } };
        const arc = @as(f32, @floatFromInt(std.math.clamp(ring.arc_percent, 1, 100))) / 100;
        var lit: u8 = 0;
        var all: u8 = 0;
        var middle: u8 = 0;
        for (bits, 0..) |pair, down| {
            for (pair, 0..) |bit, across| {
                const x = @as(u32, cell.column) * 2 + @as(u32, @intCast(across));
                const y = @as(u32, cell.row) * 4 + @as(u32, @intCast(down));
                if (dots.isMiddle(x, y)) middle |= bit;
                const place = dots.place(ring.shape, x, y) orelse continue;
                all |= bit;
                const at = if (ring.direction == .clockwise) place else 1 - place;
                if (@mod(head - at, 1) < arc) lit |= bit;
            }
        }
        var pattern = if (lit != 0) lit else if (ring.track) all else 0;
        if (pattern == 0 and ring.centre) pattern = middle;
        if (pattern == 0) return;
        const style = if (lit != 0) ring.style else ring.track_style;
        var buffer: [4]u8 = undefined;
        // Each code point of the Braille block has a UTF-8 form.
        const len = std.unicode.utf8Encode(0x2800 + @as(u21, pattern), &buffer) catch unreachable;
        const plain: []const u8 = if (lit != 0) "#" else ".";
        _ = area.printAt(cell, if (ring.ascii) plain else buffer[0..len], style);
    }
};

/// The dots of a ring, and where each one is on it.
const Dots = struct {
    /// The number of dots across, at least 2.
    width: u32,
    /// The number of dots down, at least 4.
    height: u32,
    /// The width of the line of the ring.
    thickness: u8,

    /// Tells if a dot is in the middle, with a space to the ring.
    fn isMiddle(
        /// The dots.
        dots: Dots,
        /// The dot from the left.
        x: u32,
        /// The dot from the top.
        y: u32,
    ) bool {
        const space = @as(u32, dots.thickness) + 1;

        return x >= space and y >= space and x + space < dots.width and y + space < dots.height;
    }

    /// Gives the number of ticks of one turn.
    fn steps(
        /// The dots.
        dots: Dots,
        /// The shape of the ring.
        shape: Ring.Shape,
    ) u32 {
        const across = dots.width - 1;
        const down = dots.height - 1;

        return switch (shape) {
            .rectangle => 2 * (across + down),
            // A circle is near 3 times its diameter.
            .circle => @max(8, (3 * (across + down)) / 2),
        };
    }

    /// Gives the place of a dot on the ring, from 0 to 1, clockwise from the top
    /// left of a rectangle or the top of a circle. Returns `null` for a dot that is
    /// not on the ring.
    fn place(
        /// The dots.
        dots: Dots,
        /// The shape of the ring.
        shape: Ring.Shape,
        /// The dot from the left.
        x: u32,
        /// The dot from the top.
        y: u32,
    ) ?f32 {
        return switch (shape) {
            .rectangle => dots.onRectangle(x, y),
            .circle => dots.onCircle(x, y),
        };
    }

    /// Does `place` for a rectangle.
    fn onRectangle(
        /// The dots.
        dots: Dots,
        /// The dot from the left.
        x: u32,
        /// The dot from the top.
        y: u32,
    ) ?f32 {
        const right = dots.width - 1;
        const bottom = dots.height - 1;
        // The distance to the nearest side.
        const across = @min(x, right - x);
        const down = @min(y, bottom - y);
        // No corner dot, so that the corners look round.
        if (@min(across, down) >= dots.thickness or (across == 0 and down == 0)) return null;
        var at: u32 = 2 * right + bottom + (bottom - y);
        if (down < across) {
            at = if (y < dots.height / 2) x else right + bottom + (right - x);
        } else if (x >= dots.width / 2) at = right + y;

        return @as(f32, @floatFromInt(at)) / @as(f32, @floatFromInt(2 * (right + bottom)));
    }

    /// Does `place` for a circle.
    fn onCircle(
        /// The dots.
        dots: Dots,
        /// The dot from the left.
        x: u32,
        /// The dot from the top.
        y: u32,
    ) ?f32 {
        const radius_x = @as(f32, @floatFromInt(dots.width - 1)) / 2;
        const radius_y = @as(f32, @floatFromInt(dots.height - 1)) / 2;
        const across = @as(f32, @floatFromInt(x)) - radius_x;
        const down = @as(f32, @floatFromInt(y)) - radius_y;
        const unit_x = across / radius_x;
        const unit_y = down / radius_y;
        const far = @sqrt(unit_x * unit_x + unit_y * unit_y);
        // The line goes inwards from the circle.
        const inside = (1 - far) * @min(radius_x, radius_y);
        const line: f32 = @floatFromInt(dots.thickness - 1);
        if (inside < -0.5 or inside > line + 0.5) return null;

        return @mod(std.math.atan2(unit_x, -unit_y) / std.math.tau, 1);
    }
};
