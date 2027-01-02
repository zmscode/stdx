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

// docs:context var tick: u64 = 0;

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

/// A Braille cell with one hole, turning the other way.
pub const braille: Spinner = .{ .frames = &.{ "⣷", "⣯", "⣟", "⡿", "⢿", "⣻", "⣽", "⣾" } };

/// The usual Braille frames of a command line tool.
pub const dots: Spinner = .{ .frames = &.{ "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" } };

/// A line that turns.
pub const line: Spinner = .{ .frames = &.{ "│", "╱", "─", "╲" } };

/// A quarter block that goes around a cell.
pub const blocks: Spinner = .{ .frames = &.{ "▘", "▝", "▗", "▖" } };

/// A small arc that turns.
pub const arcs: Spinner = .{ .frames = &.{ "◜", "◝", "◞", "◟" } };

/// A corner that turns.
pub const corners: Spinner = .{ .frames = &.{ "┌", "┐", "┘", "└" } };

/// A circle with a hand that turns.
pub const clock: Spinner = .{ .frames = &.{ "◴", "◷", "◶", "◵" } };

/// A circle with a dark half that turns.
pub const moon: Spinner = .{ .frames = &.{ "◑", "◒", "◐", "◓" } };

/// A dot that jumps.
pub const bounce: Spinner = .{ .frames = &.{ "⠁", "⠂", "⠄", "⠂" } };

/// A half block that goes around a cell.
pub const half_block: Spinner = .{ .frames = &.{ "▌", "▀", "▐", "▄" } };

/// A square with one part filled.
pub const squares: Spinner = .{ .frames = &.{ "◰", "◳", "◲", "◱" } };

/// The faces of a die.
pub const dice: Spinner = .{ .frames = &.{ "⚀", "⚁", "⚂", "⚃", "⚄", "⚅" } };

/// A bar that rises and falls.
pub const bar: Spinner = .{ .frames = &.{ "▁", "▃", "▅", "▇", "█", "▇", "▅", "▃" } };

/// A circle that fills.
pub const circle_fill: Spinner = .{ .frames = &.{ "○", "◔", "◑", "◕", "●" } };

/// A block that moves as a piston.
pub const piston: Spinner = .{ .frames = &.{ "▏", "▎", "▍", "▌", "▋", "▊", "▉", "▊", "▋", "▌", "▍", "▎" } };

/// Two dots that move down.
pub const pair: Spinner = .{ .frames = &.{ "⠉", "⠒", "⠤", "⣀", "⠤", "⠒" } };

/// A diamond that opens and closes.
pub const diamonds: Spinner = .{ .frames = &.{ "◇", "◈", "◆", "◈" } };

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
