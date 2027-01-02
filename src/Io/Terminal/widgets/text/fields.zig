//! Pairs of a name and a value, with the values in one column.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Lines = @import("../../screen/wrap.zig").Lines;
const safe = @import("safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;

/// One pair of `writeFields`.
///
/// ```zig
/// const field: draw.Field = .{ .name = "elapsed", .value = "158.7 ms" };
/// ```
pub const Field = struct {
    /// The name, on one line.
    name: []const u8,
    /// The value. It can have more than one line.
    value: []const u8,
};

/// How `writeFields` draws.
///
/// ```zig
/// const options: draw.FieldsOptions = .{ .indent = 2, .width = 72 };
/// ```
pub const FieldsOptions = struct {
    /// The empty cells before each name.
    indent: u16 = 0,
    /// The empty cells between the longest name and its value.
    gap: u16 = 2,
    /// The cells of a whole line. A long value wraps under itself. `null` does
    /// not wrap.
    width: ?u16 = null,
    /// How the names look.
    name_style: Style = .{ .dim = true },
    /// How the values look.
    value_style: Style = .{},
};

/// Writes one line for each pair, or more for a long value. All values start in
/// the same column, after the longest name.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeFields(terminal, &.{
///     .{ .name = "elapsed", .value = "158.7 ms" },
///     .{ .name = "threads", .value = "4" },
/// }, .{ .indent = 2 });
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeFields(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The pairs.
    fields: []const Field,
    /// How they look.
    options: FieldsOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    var name_width: usize = 0;
    for (fields) |field| name_width = @max(name_width, safe.safeWidth(field.name));
    const column = @as(usize, options.indent) + name_width + options.gap;
    // At least one cell, so that a narrow window loses no value.
    const room = if (options.width) |width| @max(1, width -| column) else std.math.maxInt(usize);

    for (fields) |field| {
        try canvas.repeat(" ", options.indent, .{});
        const used = try safe.writeCut(&canvas, field.name, name_width, options.name_style, .{});
        var lines: Lines = .{ .text = field.value, .width = room };
        if (lines.next()) |first| {
            try canvas.repeat(" ", name_width - used + options.gap, .{});
            _ = try safe.writeCut(&canvas, first, room, options.value_style, .{});
        }
        try canvas.newline();
        while (lines.next()) |line| {
            try canvas.repeat(" ", column, .{});
            _ = try safe.writeCut(&canvas, line, room, options.value_style, .{});
            try canvas.newline();
        }
    }
}
