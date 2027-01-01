//! How many colours a terminal shows, and the nearest colour that it can show.
//!
//! ```zig
//! const depth: stdx.Io.Terminal.ColourDepth = .detect(init.environ_map);
//! const style: stdx.Io.Terminal.Style = .{ .foreground = depth.reduce(.{ .rgb = orange }) };
//! ```

const std = @import("std");
const terminal_module = @import("../terminal.zig");

const Colour = terminal_module.Colour;
const Rgb = terminal_module.Rgb;

/// The colours that a terminal shows.
pub const ColourDepth = enum {
    /// All 24-bit colours.
    full,
    /// The table of 256 colours.
    indexed,
    /// The 16 basic colours.
    basic,

    /// Reads `COLORTERM`, `TERM_PROGRAM` and `TERM`. A terminal that is reached
    /// over SSH often does not send `COLORTERM`, and then gets 256 colours.
    ///
    /// ```zig
    /// const depth: stdx.Io.Terminal.ColourDepth = .detect(init.environ_map);
    /// ```
    ///
    /// Returns `full` when no variable tells, such as on Windows.
    pub fn detect(
        /// The environment of the program.
        environ: *const std.process.Environ.Map,
    ) ColourDepth {
        const colour_term = environ.get("COLORTERM") orelse "";
        if (std.mem.eql(u8, colour_term, "truecolor") or std.mem.eql(u8, colour_term, "24bit")) return .full;
        // The terminal of macOS showed 256 colours only, for many years.
        if (std.mem.eql(u8, environ.get("TERM_PROGRAM") orelse "", "Apple_Terminal")) return .indexed;
        const term = environ.get("TERM") orelse return .full;
        for ([_][]const u8{ "direct", "ghostty", "kitty", "wezterm", "alacritty" }) |name| {
            if (std.mem.find(u8, term, name) != null) return .full;
        }

        return if (std.mem.find(u8, term, "256color") != null) .indexed else .basic;
    }

    /// Gives the nearest colour that the terminal shows.
    ///
    /// ```zig
    /// const shown = depth.reduce(.{ .rgb = .{ .r = 255, .g = 136, .b = 0 } });
    /// ```
    ///
    /// Returns `colour` when the terminal can show it.
    pub fn reduce(
        /// The colours of the terminal.
        depth: ColourDepth,
        /// The colour that the program wants.
        colour: Colour,
    ) Colour {
        return switch (colour) {
            .default, .basic => colour,
            .indexed => |index| if (depth == .basic) .{ .basic = Rgb.fromIndexed(index).toBasic() } else colour,
            .rgb => |rgb| switch (depth) {
                .full => colour,
                .indexed => .{ .indexed = rgb.toIndexed() },
                .basic => .{ .basic = rgb.toBasic() },
            },
        };
    }
};
