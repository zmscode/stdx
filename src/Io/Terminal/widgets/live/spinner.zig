//! Spinners, which show that work goes on.

const std = @import("std");

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var step: usize = 0;

/// The frames of an animation that shows that work continues. Each frame is one
/// cell wide.
///
/// ```zig
/// const clock: draw.Spinner = .{ .frames = &.{ "◐", "◓", "◑", "◒" } };
/// ```
pub const Spinner = struct {
    /// The frames, in order. It is not empty: `frame` stops the program in a safe
    /// build when it is.
    frames: []const []const u8,

    /// Dots of a Braille cell that turn.
    pub const dots: Spinner = .{ .frames = &.{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" } };

    /// A quarter of a circle that turns.
    pub const arc: Spinner = .{ .frames = &.{ "◜", "◠", "◝", "◞", "◡", "◟" } };

    /// ASCII only: a bar that turns.
    pub const ascii: Spinner = .{ .frames = &.{ "|", "/", "-", "\\" } };

    /// Gives the frame for a count of steps. The animation starts again after the
    /// last frame.
    ///
    /// ```zig
    /// try terminal.writer.print("\r{s} loading", .{draw.Spinner.dots.frame(step)});
    /// ```
    ///
    /// Returns the characters of the frame.
    pub fn frame(
        /// The animation.
        spinner: Spinner,
        /// The number of steps since the start.
        step: usize,
    ) []const u8 {
        return spinner.frames[step % spinner.frames.len];
    }
};
