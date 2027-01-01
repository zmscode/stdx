//! More animations of one cell for `Spinner`, and a wave made of one of them.
//!
//! ```zig
//! const moon = stdx.Io.Terminal.draw.spinners.halves.frame(tick);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Spinner = @import("spinner.zig").Spinner;

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

/// A Braille dot that goes around its cell.
pub const orbit: Spinner = .{ .frames = &.{ "⠁", "⠈", "⠐", "⠠", "⢀", "⡀", "⠄", "⠂" } };

/// A Braille cell with one hole that goes around.
pub const snake: Spinner = .{ .frames = &.{ "⣾", "⣽", "⣻", "⢿", "⡿", "⣟", "⣯", "⣷" } };

/// A block that grows and shrinks.
pub const grow: Spinner = .{ .frames = &.{ "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█", "▇", "▆", "▅", "▄", "▃", "▂" } };

/// A circle with one half that turns.
pub const halves: Spinner = .{ .frames = &.{ "◐", "◓", "◑", "◒" } };

/// A small square that goes around a cell.
pub const quadrants: Spinner = .{ .frames = &.{ "▖", "▘", "▝", "▗" } };

/// A triangle that turns.
pub const triangles: Spinner = .{ .frames = &.{ "◢", "◣", "◤", "◥" } };

/// A dot that grows to a circle and back.
pub const pulse: Spinner = .{ .frames = &.{ "·", "∘", "○", "◎", "●", "◎", "○", "∘" } };

/// A star that changes its points.
pub const star: Spinner = .{ .frames = &.{ "✶", "✸", "✹", "✺", "✹", "✷" } };

/// An arrow that turns.
pub const arrows: Spinner = .{ .frames = &.{ "←", "↖", "↑", "↗", "→", "↘", "↓", "↙" } };

/// A line with a branch that turns.
pub const pipes: Spinner = .{ .frames = &.{ "┤", "┘", "┴", "└", "├", "┌", "┬", "┐" } };

/// Writes a row of frames, each one a step after the one on its left, so that a
/// wave moves. `target` is a `std.Io.Terminal` or a `Region`.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeWave(terminal, stdx.Io.Terminal.draw.spinners.grow, tick, 12, .{});
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeWave(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The animation.
    spinner: Spinner,
    /// A count that grows.
    tick: u64,
    /// The number of cells, at most 512.
    width: u16,
    /// How it looks.
    style: Style,
) Error!void {
    var canvas: Canvas = .of(target);
    const frames: u64 = spinner.frames.len;
    for (0..@min(width, 512)) |cell| {
        const step = tick % frames + cell % frames;
        try canvas.text(spinner.frames[@intCast(step % frames)], style);
    }
}
