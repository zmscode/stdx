//! Keys as data, so that what a key does and what the help says cannot differ.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;
const Key = input_parser.Key;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context const Action = enum { up, quit };
// docs:context const bindings = [_]stdx.Io.Terminal.Binding(Action){.{ .action = .up, .show = "k", .label = "move", .keys = &.{.up} }};
// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context const popup: stdx.Io.Terminal.Region = undefined;

/// The keys of one action, and how the help shows it. `Action` is a type of the
/// program, such as an enum.
///
/// ```zig
/// const bindings = [_]stdx.Io.Terminal.Binding(Action){
///     .{ .action = .up, .keys = &.{ .up, .char('k') }, .show = "↑ k", .label = "move" },
///     .{ .action = .quit, .keys = &.{.char('q')}, .show = "q", .label = "quit" },
/// };
/// ```
pub fn Binding(
    /// What a key does.
    comptime Action: type,
) type {
    return struct {
        /// The action.
        action: Action,
        /// The keys that do it.
        keys: []const Key,
        /// The names of the keys, as the help shows them.
        show: []const u8,
        /// What the action does.
        label: []const u8,
        /// `false` switches the binding off: it does nothing and shows nowhere.
        is_enabled: bool = true,
    };
}

/// Gives the action of a key. The first enabled binding with the key wins. The
/// modifiers must be equal too.
///
/// ```zig
/// const action = stdx.Io.Terminal.findAction(Action, &bindings, key) orelse continue;
/// ```
///
/// Returns the action, or `null` for a key of no binding.
pub fn findAction(
    /// What a key does.
    comptime Action: type,
    /// The bindings.
    bindings: []const Binding(Action),
    /// The key of the event.
    key: Key,
) ?Action {
    for (bindings) |binding| {
        if (!binding.is_enabled) continue;
        for (binding.keys) |bound| {
            if (key.is(bound)) return binding.action;
        }
    }

    return null;
}

/// How `writeHints` and `writeKeyHelp` draw.
///
/// ```zig
/// const options: draw.HintsOptions = .{ .width = 80 };
/// ```
pub const HintsOptions = struct {
    /// The most cells of the line. `null` takes the width of a region, and no
    /// limit on a terminal.
    width: ?u16 = null,
    /// The cells between two hints.
    gap: u16 = 3,
    /// How the names of the keys look.
    key_style: Style = .{ .bold = true },
    /// How the labels look.
    label_style: Style = .{ .dim = true },
};

/// The cells of one hint: the keys, a space and the label.
fn hintWidth(
    /// A binding.
    binding: anytype,
) usize {
    return safe.safeWidth(binding.show) + 1 + safe.safeWidth(binding.label);
}

/// Writes the enabled bindings in one line, with no new line. When the space runs
/// out, hints go away from the end, but the last one stays: it is usually "quit"
/// or "help".
///
/// ```zig
/// // ↑ k move   enter open   q quit
/// try stdx.Io.Terminal.draw.writeHints(area, &bindings, .{});
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeHints(
    /// A `std.Io.Terminal`, or a `Region` of one line.
    target: anytype,
    /// A slice or an array pointer of `Binding`.
    bindings: anytype,
    /// How it looks.
    options: HintsOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    const width: usize = options.width orelse switch (canvas) {
        .region => |pane| pane.region.columns,
        .terminal => std.math.maxInt(u16),
    };
    var last: ?usize = null;
    for (bindings, 0..) |binding, index| {
        if (binding.is_enabled) last = index;
    }
    const end = last orelse return;
    const last_width = hintWidth(bindings[end]);

    var used: usize = 0;
    for (bindings[0..end]) |binding| {
        if (!binding.is_enabled) continue;
        const gap: usize = if (used > 0) options.gap else 0;
        // Room must stay for the last hint.
        if (used + gap + hintWidth(binding) + options.gap + last_width > width) break;
        try canvas.repeat(" ", gap, .{});
        try writeHint(&canvas, binding.show, binding.label, width, options);
        used += gap + hintWidth(binding);
    }
    if (used > 0) try canvas.repeat(" ", options.gap, .{});
    try writeHint(&canvas, bindings[end].show, bindings[end].label, width, options);
}

/// Writes the keys and the label of one hint.
///
/// Errors: those of `writeStyled`.
fn writeHint(
    /// Gets the hint.
    canvas: *Canvas,
    /// The names of the keys.
    show: []const u8,
    /// What they do.
    label: []const u8,
    /// The most cells.
    width: usize,
    /// The styles.
    options: HintsOptions,
) Error!void {
    const used = try safe.writeCut(canvas, show, width, options.key_style, .{});
    if (used + 1 >= width) return;
    try canvas.text(" ", .{});
    _ = try safe.writeCut(canvas, label, width - used - 1, options.label_style, .{});
}

/// Writes each enabled binding on its own line, with the labels in one column,
/// for a help that `?` opens.
///
/// ```zig
/// try stdx.Io.Terminal.draw.writeKeyHelp(popup, &bindings, .{});
/// ```
///
/// Errors: those of `writeStyled`.
pub fn writeKeyHelp(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// A slice or an array pointer of `Binding`.
    bindings: anytype,
    /// How it looks. `width` cuts the labels.
    options: HintsOptions,
) Error!void {
    var canvas: Canvas = .of(target);
    var keys_width: usize = 0;
    for (bindings) |binding| {
        if (binding.is_enabled) keys_width = @max(keys_width, safe.safeWidth(binding.show));
    }
    const width: usize = options.width orelse std.math.maxInt(u16);
    for (bindings) |binding| {
        if (!binding.is_enabled) continue;
        const used = try safe.writeCut(&canvas, binding.show, width, options.key_style, .{});
        const pad = keys_width - used + options.gap;
        try canvas.repeat(" ", pad, .{});
        _ = try safe.writeCut(&canvas, binding.label, width -| (used + pad), options.label_style, .{});
        try canvas.newline();
    }
}
