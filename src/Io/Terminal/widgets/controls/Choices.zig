//! Check boxes and radio buttons: a list where some items are chosen. The program
//! owns the set of chosen items.
//!
//! ```zig
//! var chosen: [3]bool = @splat(false);
//! var choices: stdx.Io.Terminal.Choices = .{ .kind = .many, .chosen = &chosen };
//! // For each event:
//! if (choices.handle(key, &items) == .accept) break;
//! // In each frame:
//! choices.draw(area, &items, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const ListState = @import("ListState.zig");
const safe = @import("../text/safe.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const items = [_]stdx.Io.Terminal.Choices.Item{ .{ .label = "minmax" }, .{ .label = "sort" }, .{ .label = "uuid" } };
// docs:context const Canvas = @import("../canvas.zig").Canvas;
// docs:context var canvas: Canvas = undefined;

/// The type of this file.
const Choices = @This();

/// How many items can be chosen.
kind: Kind,
/// `true` for each chosen item. It has one element for each item, and the program
/// owns it. With `.one`, at most one is `true`.
chosen: []bool,
/// The selected row and the view.
list: ListState = .{},

/// How many items can be chosen.
///
/// ```zig
/// const kind: stdx.Io.Terminal.Choices.Kind = .one;
/// ```
pub const Kind = enum {
    /// Any number, with check boxes.
    many,
    /// One, with radio buttons.
    one,
};

/// One item.
///
/// ```zig
/// const item: stdx.Io.Terminal.Choices.Item = .{ .label = "minmax", .disabled = "needs Zig 0.18" };
/// ```
pub const Item = struct {
    /// The text, on one line.
    label: []const u8,
    /// Why the item cannot change, or `null`. It shows after the label.
    disabled: ?[]const u8 = null,
};

/// What a key did.
///
/// ```zig
/// if (choices.handle(key, &items) == .accept) break;
/// ```
pub const Result = enum {
    /// The key is not for a list of choices.
    ignored,
    /// The selection or a choice changed, or could not.
    handled,
    /// Enter: the user is done.
    accept,
};

/// The marks before each item. Each set shows with no colour.
///
/// ```zig
/// choices.draw(area, &items, .{ .marks = .ascii });
/// ```
pub const Marks = struct {
    /// A chosen check box.
    checked: []const u8 = "[x] ",
    /// A check box that is not chosen.
    unchecked: []const u8 = "[ ] ",
    /// The chosen radio button.
    picked: []const u8 = "(•) ",
    /// A radio button that is not chosen.
    unpicked: []const u8 = "( ) ",
    /// An item that is disabled.
    disabled: []const u8 = "[-] ",
    /// Before the selected row.
    cursor: []const u8 = "> ",

    /// ASCII only.
    pub const ascii: Marks = .{ .picked = "(*) " };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Choices.Options = .{ .selected_style = .{ .bold = true } };
/// ```
pub const Options = struct {
    /// The marks.
    marks: Marks = .{},
    /// How the selected row looks.
    selected_style: Style = .{ .bold = true },
    /// How a disabled item looks.
    disabled_style: Style = .{ .dim = true },
};

/// Moves with the keys of a list, chooses with Space, and accepts with Enter. For
/// `.one`, Space chooses the selected item only.
///
/// ```zig
/// _ = choices.handle(.char(' '), &items);
/// ```
///
/// Returns what the key did.
pub fn handle(
    /// The choices.
    choices: *Choices,
    /// The key of the event.
    key: input_parser.Key,
    /// The items.
    items: []const Item,
) Result {
    if (choices.list.handle(key, items.len)) return .handled;
    if (key.is(.enter)) return .accept;
    if (!key.is(.char(' '))) return .ignored;
    choices.toggle(choices.list.selected, items);

    return .handled;
}

/// Chooses an item, or removes the choice. A disabled item does not change.
///
/// ```zig
/// choices.toggle(0, &items);
/// ```
pub fn toggle(
    /// The choices.
    choices: *Choices,
    /// The item.
    index: usize,
    /// The items.
    items: []const Item,
) void {
    const count = @min(items.len, choices.chosen.len);
    if (index >= count or items[index].disabled != null) return;
    switch (choices.kind) {
        .many => choices.chosen[index] = !choices.chosen[index],
        .one => {
            @memset(choices.chosen, false);
            choices.chosen[index] = true;
        },
    }
}

/// Writes the items that fit the region, and moves the view to the selected one.
///
/// ```zig
/// choices.draw(area, &items, .{});
/// ```
pub fn draw(
    /// The choices.
    choices: *Choices,
    /// Where they go.
    area: Region,
    /// The items.
    items: []const Item,
    /// How they look.
    options: Options,
) void {
    const count = @min(items.len, choices.chosen.len);
    const range = choices.list.view(count, area.rows);
    for (range.start..range.end, 0..) |index, row| {
        var canvas: Canvas = .of(area.row(@intCast(row)));
        // A region has no errors.
        choices.writeItem(&canvas, index, items[index], options) catch unreachable;
    }
}

/// Writes one item, with no new line.
///
/// Errors: those of `writeStyled`.
///
/// ```zig
/// // One item on its own line, such as in a summary.
/// var canvas: Canvas = .of(area.row(0));
/// try choices.writeItem(&canvas, 0, items[0], .{});
/// ```
pub fn writeItem(
    /// The choices.
    choices: *const Choices,
    /// Gets the item.
    canvas: *Canvas,
    /// Which item.
    index: usize,
    /// Its text.
    item: Item,
    /// How it looks.
    options: Options,
) Error!void {
    const marks = options.marks;
    const is_selected = index == choices.list.selected;
    var style: Style = if (is_selected) options.selected_style else .{};
    if (item.disabled != null) style = options.disabled_style;
    const is_chosen = choices.chosen[index];
    const mark = if (item.disabled != null) marks.disabled else switch (choices.kind) {
        .many => if (is_chosen) marks.checked else marks.unchecked,
        .one => if (is_chosen) marks.picked else marks.unpicked,
    };

    if (is_selected) {
        try canvas.text(marks.cursor, style);
    } else {
        try canvas.repeat(" ", safe.safeWidth(marks.cursor), .{});
    }
    try canvas.text(mark, style);
    _ = try safe.writeCut(canvas, item.label, safe.line_len_max, style, .{});
    const reason = item.disabled orelse return;
    try canvas.text("  ", .{});
    _ = try safe.writeCut(canvas, reason, safe.line_len_max, options.disabled_style, .{});
}
