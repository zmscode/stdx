//! Spinners of a line: a dot or a window that moves, and a wide bar. Each frame comes from a count of ticks only.
//!
//! ```zig
//! const bar: stdx.Io.Terminal.draw.BarSpinner = .{};
//! bar.draw(area.row(0), tick);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var tick: u64 = 0;
// docs:context var spinner: stdx.Io.Terminal.draw.LinearSpinner = .{};
// docs:context var bar: stdx.Io.Terminal.draw.BarSpinner = .{};

/// The most cells of a spinner.
const cells_max = 512;
/// The most rows of a bar.
const rows_max = 16;

/// A window of lit cells that moves along a line of cells.
///
/// ```zig
/// // A dot that goes up and down a column.
/// const dot: stdx.Io.Terminal.draw.LinearSpinner = .{ .axis = .vertical, .motion = .bounce, .window = 1 };
/// dot.draw(area, tick);
/// ```
pub const LinearSpinner = struct {
    /// The way of the line.
    axis: Axis = .horizontal,
    /// What the window does at the end.
    motion: Motion = .scroll,
    /// The number of lit cells.
    window: u16 = 3,
    /// Moves to the start, and not to the end.
    reverse: bool = false,
    /// The characters.
    glyphs: Glyphs = .dots,
    /// How a lit cell looks.
    style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How each other cell looks.
    track_style: Style = .{ .dim = true },

    /// The way of a line.
    ///
    /// ```zig
    /// const spinner: stdx.Io.Terminal.draw.LinearSpinner = .{ .axis = .vertical };
    /// ```
    pub const Axis = enum {
        /// Along the first row of the region.
        horizontal,
        /// Down the first column of the region.
        vertical,
    };

    /// What a window does at the end of its line.
    ///
    /// ```zig
    /// const spinner: stdx.Io.Terminal.draw.LinearSpinner = .{ .motion = .bounce };
    /// ```
    pub const Motion = enum {
        /// It comes back at the start.
        scroll,
        /// It turns around.
        bounce,
    };

    /// The characters of a lit cell and of each other cell. Each one must be one
    /// cell wide.
    ///
    /// ```zig
    /// const glyphs: stdx.Io.Terminal.draw.LinearSpinner.Glyphs = .{ .lit = "*", .unlit = " " };
    /// ```
    pub const Glyphs = struct {
        /// A lit cell.
        lit: []const u8,
        /// Each other cell.
        unlit: []const u8,

        /// Round dots.
        pub const dots: Glyphs = .{ .lit = "●", .unlit = "·" };
        /// Slanted blocks.
        pub const blocks: Glyphs = .{ .lit = "▰", .unlit = "▱" };
        /// Braille cells.
        pub const braille: Glyphs = .{ .lit = "⣿", .unlit = "⣀" };
        /// Squares.
        pub const squares: Glyphs = .{ .lit = "■", .unlit = "□" };
        /// Diamonds.
        pub const diamonds: Glyphs = .{ .lit = "◆", .unlit = "◇" };
        /// Arrow heads that point right.
        pub const arrows: Glyphs = .{ .lit = "▶", .unlit = "▷" };
        /// ASCII only.
        pub const ascii: Glyphs = .{ .lit = "#", .unlit = "." };
    };

    /// Writes one frame. It fills the first row, or the first column, of the
    /// region, at most 512 cells.
    ///
    /// ```zig
    /// spinner.draw(area.row(0), tick);
    /// ```
    pub fn draw(
        /// The spinner.
        spinner: LinearSpinner,
        /// Where it goes.
        area: Region,
        /// A count that grows.
        tick: u64,
    ) void {
        const whole = if (spinner.axis == .horizontal) area.columns else area.rows;
        const len: u64 = @min(whole, cells_max);
        if (len == 0) return;
        const window = std.math.clamp(spinner.window, 1, len);
        const start = switch (spinner.motion) {
            .scroll => tick % len,
            .bounce => bounce(tick, len - window + 1),
        };
        for (0..len) |cell| {
            const seen = if (spinner.reverse) len - 1 - cell else cell;
            const is_lit = (seen + len - start) % len < window;
            const glyph = if (is_lit) spinner.glyphs.lit else spinner.glyphs.unlit;
            const style = if (is_lit) spinner.style else spinner.track_style;
            const at: u16 = @intCast(cell);
            const horizontal = spinner.axis == .horizontal;
            _ = area.printAt(if (horizontal) .{ .column = at } else .{ .row = at }, glyph, style);
        }
    }
};

/// A wide bar that moves across its whole region.
///
/// ```zig
/// const bar: stdx.Io.Terminal.draw.BarSpinner = .{ .glyphs = .stars, .motion = .radiate };
/// bar.draw(area.row(0), tick);
/// ```
pub const BarSpinner = struct {
    /// What the lit part does.
    motion: Motion = .bounce,
    /// The characters.
    glyphs: Glyphs = .block,
    /// The lit cells, in percent of the width, from 1 to 100.
    window_percent: u8 = 30,
    /// Moves to the left first.
    reverse: bool = false,
    /// How a lit cell looks.
    style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// Colours from the left to the right of the region. They replace the
    /// foreground of the lit cells.
    fade: ?Fade = null,
    /// How each other cell looks.
    track_style: Style = .{ .foreground = .{ .basic = .bright_black } },

    /// The colours of the lit cells.
    ///
    /// ```zig
    /// const fade: stdx.Io.Terminal.draw.BarSpinner.Fade = .{ .from = .{ .r = 255, .g = 140, .b = 0 }, .to = .{ .r = 255, .g = 0, .b = 120 } };
    /// ```
    pub const Fade = struct {
        /// The colour at the left.
        from: Rgb,
        /// The colour at the right.
        to: Rgb,
    };

    /// What the lit part does.
    ///
    /// ```zig
    /// const bar: stdx.Io.Terminal.draw.BarSpinner = .{ .motion = .loop };
    /// ```
    pub const Motion = enum {
        /// It goes to one side and back.
        bounce,
        /// It leaves at one side and comes back at the other.
        loop,
        /// Two parts go from the sides to the middle and back.
        squeeze,
        /// Two parts go from the middle to the sides, again and again.
        radiate,
    };

    /// The characters of a lit cell and of each other cell. Each one must be one
    /// cell wide.
    ///
    /// ```zig
    /// const glyphs: stdx.Io.Terminal.draw.BarSpinner.Glyphs = .{ .lit = "=", .unlit = "-" };
    /// ```
    pub const Glyphs = struct {
        /// A lit cell.
        lit: []const u8,
        /// Each other cell.
        unlit: []const u8,

        /// Solid blocks on a light shade.
        pub const block: Glyphs = .{ .lit = "█", .unlit = "░" };
        /// A dark shade on a light shade.
        pub const shade: Glyphs = .{ .lit = "▓", .unlit = "░" };
        /// The upper and the lower dots of Braille.
        pub const braille: Glyphs = .{ .lit = "⠛", .unlit = "⣀" };
        /// Round dots.
        pub const dots: Glyphs = .{ .lit = "●", .unlit = "·" };
        /// Small squares.
        pub const pips: Glyphs = .{ .lit = "▪", .unlit = "·" };
        /// Diamonds.
        pub const diamonds: Glyphs = .{ .lit = "◆", .unlit = "◇" };
        /// Squares.
        pub const squares: Glyphs = .{ .lit = "■", .unlit = "□" };
        /// Stars.
        pub const stars: Glyphs = .{ .lit = "★", .unlit = "☆" };
        /// Hearts.
        pub const hearts: Glyphs = .{ .lit = "♥", .unlit = "♡" };
        /// Arrow heads.
        pub const arrows: Glyphs = .{ .lit = "▶", .unlit = "▷" };
        /// Circles.
        pub const circles: Glyphs = .{ .lit = "◉", .unlit = "○" };
        /// Sparks.
        pub const sparks: Glyphs = .{ .lit = "✦", .unlit = "✧" };
        /// Crosses.
        pub const crosses: Glyphs = .{ .lit = "✚", .unlit = "+" };
        /// Slanted blocks.
        pub const slants: Glyphs = .{ .lit = "▰", .unlit = "▱" };
        /// A thick line on a thin line.
        pub const thick: Glyphs = .{ .lit = "━", .unlit = "─" };
        /// A wave.
        pub const wave: Glyphs = .{ .lit = "≈", .unlit = "˜" };
        /// ASCII only.
        pub const ascii: Glyphs = .{ .lit = "#", .unlit = "-" };
    };

    /// Writes one frame into the whole region, at most 512 columns and 16 rows.
    ///
    /// ```zig
    /// bar.draw(area.row(0), tick);
    /// ```
    pub fn draw(
        /// The bar.
        bar: BarSpinner,
        /// Where it goes.
        area: Region,
        /// A count that grows.
        tick: u64,
    ) void {
        const len: u64 = @min(area.columns, cells_max);
        if (len == 0) return;
        const percent: u64 = std.math.clamp(bar.window_percent, 1, 100);
        const window = @max(1, len * percent / 100);
        for (0..len) |cell| {
            const seen = if (bar.reverse) len - 1 - cell else cell;
            const is_lit = bar.isLit(seen, len, window, tick);
            const glyph = if (is_lit) bar.glyphs.lit else bar.glyphs.unlit;
            var style = if (is_lit) bar.style else bar.track_style;
            if (is_lit) if (bar.fade) |fade| {
                const part = @as(f32, @floatFromInt(cell)) / @as(f32, @floatFromInt(@max(len - 1, 1)));
                style.foreground = .{ .rgb = Rgb.mix(fade.from, fade.to, part) };
            };
            for (0..@min(area.rows, rows_max)) |row| {
                _ = area.printAt(.{ .row = @intCast(row), .column = @intCast(cell) }, glyph, style);
            }
        }
    }

    /// Tells if a cell is lit at a tick.
    fn isLit(
        /// The bar.
        bar: BarSpinner,
        /// The cell, from 0.
        cell: u64,
        /// The number of cells, not 0.
        len: u64,
        /// The number of lit cells, from 1 to `len`.
        window: u64,
        /// A count that grows.
        tick: u64,
    ) bool {
        switch (bar.motion) {
            .bounce => {
                const start = bounce(tick, len - window + 1);

                return cell >= start and cell < start + window;
            },
            .loop => return (cell + len - tick % len) % len < window,
            .squeeze, .radiate => {
                const half = (len + 1) / 2;
                const part = @min(@max(1, window / 2), half);
                const places = half - part + 1;
                // The distance from the nearer side, or from the middle.
                var at = @min(cell, len - 1 - cell);
                if (bar.motion == .radiate) at = half - 1 - at;
                const start = if (bar.motion == .radiate) tick % places else bounce(tick, places);

                return at >= start and at < start + part;
            },
        }
    }
};

/// Gives the place at a tick of a thing that goes from 0 to `places` - 1 and back.
fn bounce(
    /// A count that grows.
    tick: u64,
    /// The number of places, not 0.
    places: u64,
) u64 {
    if (places == 1) return 0;
    const period = 2 * (places - 1);
    const at = tick % period;

    return if (at < places) at else period - at;
}
