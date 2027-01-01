//! Spinners of one line: a dot or a window that moves, and a bar that bounces
//! with a trail. Each frame comes from a count of ticks only.
//!
//! ```zig
//! const bar: stdx.Io.Terminal.draw.BounceBar = .{};
//! bar.draw(area.row(0), tick);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;

/// The most cells of a spinner.
const cells_max = 512;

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

/// A short bar that goes from side to side, with a trail that fades.
///
/// ```zig
/// const bar: stdx.Io.Terminal.draw.BounceBar = .{ .fade = .{ .from = .{ .r = 255, .g = 140, .b = 0 }, .to = .{ .r = 80, .g = 40, .b = 0 } } };
/// bar.draw(area.row(0), tick);
/// ```
pub const BounceBar = struct {
    /// The cells of the head.
    head: u16 = 2,
    /// Uses ASCII characters only.
    ascii: bool = false,
    /// How the bar and its trail look.
    style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// Colours from the head to the end of the trail. They replace the
    /// foreground of `style`.
    fade: ?Fade = null,
    /// How the cells with no bar look.
    track_style: Style = .{ .dim = true },

    /// The colours of a trail.
    ///
    /// ```zig
    /// const fade: stdx.Io.Terminal.draw.BounceBar.Fade = .{ .from = .{ .r = 255, .g = 255, .b = 255 }, .to = .{ .r = 40, .g = 40, .b = 40 } };
    /// ```
    pub const Fade = struct {
        /// The colour of the head.
        from: Rgb,
        /// The colour of the end of the trail.
        to: Rgb,
    };

    /// Writes one frame into the first row of the region, at most 512 cells.
    ///
    /// ```zig
    /// bar.draw(area.row(0), tick);
    /// ```
    pub fn draw(
        /// The bar.
        bar: BounceBar,
        /// Where it goes.
        area: Region,
        /// A count that grows.
        tick: u64,
    ) void {
        const len: u64 = @min(area.columns, cells_max);
        if (len == 0) return;
        const head = std.math.clamp(bar.head, 1, len);
        const places = len - head + 1;
        const glyphs: [5][]const u8 = if (bar.ascii)
            .{ "#", "=", "-", ".", " " }
        else
            .{ "█", "▓", "▒", "░", " " };
        for (0..len) |cell| {
            // The number of ticks since the head was on the cell.
            var age: usize = glyphs.len - 1;
            for (0..glyphs.len - 1) |back| {
                if (back > tick) break;
                const start = bounce(tick - back, places);
                if (cell >= start and cell < start + head) {
                    age = back;
                    break;
                }
            }
            var style = if (age == glyphs.len - 1) bar.track_style else bar.style;
            if (bar.fade) |fade| {
                const part = @as(f32, @floatFromInt(age)) / (glyphs.len - 2);
                if (age < glyphs.len - 1) style.foreground = .{ .rgb = Rgb.mix(fade.from, fade.to, part) };
            }
            _ = area.printAt(.{ .column = @intCast(cell) }, glyphs[age], style);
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
