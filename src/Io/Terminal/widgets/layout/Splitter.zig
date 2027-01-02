//! A region in two parts, with a border that the user drags with the mouse.
//!
//! ```zig
//! var split: stdx.Io.Terminal.Splitter = .{ .percent = 30, .min = 12 };
//! // In each frame:
//! const side, const main = split.areas(body);
//! side.print("files", .{});
//! main.print("text", .{});
//! // For each mouse event:
//! if (split.handle(mouse)) continue;
//! ```

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");
const Pointer = @import("../../escape/pointer.zig").Pointer;

const Position = terminal_module.Position;
// docs:context var split: stdx.Io.Terminal.Splitter = undefined;
// docs:context var body: stdx.Io.Terminal.Region = undefined;
// docs:context var main: stdx.Io.Terminal.Region = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context var mouse_position: stdx.Io.Terminal.Position = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var mark: *const fn () void = undefined;

/// The type of this file.
const Splitter = @This();

/// How the two parts lie.
///
/// ```zig
/// // A log below the main part.
/// var split: stdx.Io.Terminal.Splitter = .{ .direction = .rows, .percent = 70 };
/// ```
pub const Direction = enum {
    /// Side by side. The border moves to the left and right.
    columns,
    /// One above the other. The border moves up and down.
    rows,
};

/// How the two parts lie.
direction: Direction = .columns,
/// The cells of the first part, after the user moves the border. `null` uses
/// `percent`. The program can set it, and save it for the next run. `areas`
/// applies `min` and `rest_min` to it.
size: ?u16 = null,
/// The percentage of the whole that the first part gets while `size` is `null`.
/// A value above 100 is the same as 100.
percent: u8 = 50,
/// The fewest cells of the first part.
min: u16 = 3,
/// The fewest cells of the second part. When both minimums do not fit, the first
/// part gets `min` cells, or all of the area when it is smaller.
rest_min: u16 = 3,
/// `true` while the user drags the border.
dragging: bool = false,
/// Where the last `areas` was, in cells of the screen.
bounds: ?Region.Rect = null,
/// The cells of the first part at the last `areas`.
first: u16 = 0,

/// Divides `area` into the two parts. Call it in each frame. `over`, `handle`,
/// `highlight` and `pointer` use the result of the last call.
///
/// ```zig
/// const top, const bottom = split.areas(main);
/// top.print("log", .{});
/// bottom.print("status", .{});
/// ```
///
/// Returns the first part and the second part.
pub fn areas(
    /// The splitter.
    splitter: *Splitter,
    /// The region to divide.
    area: Region,
) [2]Region {
    const total = switch (splitter.direction) {
        .columns => area.columns,
        .rows => area.rows,
    };
    const wanted = splitter.size orelse @as(u16, @intCast(@as(u32, total) * @min(splitter.percent, 100) / 100));
    const most = @max(total -| splitter.rest_min, splitter.min);
    splitter.first = @min(std.math.clamp(wanted, splitter.min, most), total);
    splitter.bounds = area.rect();

    return switch (splitter.direction) {
        .columns => area.splitColumns(.{ .{ .fixed = splitter.first }, .fill }),
        .rows => area.splitRows(.{ .{ .fixed = splitter.first }, .fill }),
    };
}

/// Tells if a cell is on the border: the last cell of the first part, or the first
/// cell of the second. Two boxes side by side have their lines there.
///
/// ```zig
/// if (split.over(mouse.position)) mark();
/// ```
///
/// Returns `true` on the border of the last `areas`.
pub fn over(
    /// The splitter.
    splitter: Splitter,
    /// A cell of the screen.
    position: Position,
) bool {
    const bounds = splitter.bounds orelse return false;
    if (!bounds.contains(.{ .x = position.column, .y = position.row })) return false;
    const cells = splitter.offset(position);

    return cells == splitter.first or cells + 1 == splitter.first;
}

/// Moves the border with the mouse. A press of the left button on the border
/// starts a drag, and a release ends it. A move with no button down also ends it.
///
/// ```zig
/// if (split.handle(mouse)) return;
/// ```
///
/// Returns `true` when the event was for the border, so nothing else must use it.
pub fn handle(
    /// The splitter.
    splitter: *Splitter,
    /// The mouse event.
    mouse: input_parser.Mouse,
) bool {
    switch (mouse.action) {
        .press => {
            splitter.dragging = mouse.button == .left and splitter.over(mouse.position);

            return splitter.dragging;
        },
        .drag => {
            if (!splitter.dragging) return false;
            const cells = splitter.offset(mouse.position) + 1;
            splitter.size = @intCast(std.math.clamp(cells, splitter.min, std.math.maxInt(u16)));

            return true;
        },
        // A pointer with no button down means that we missed the release.
        .release, .move => {
            const was = splitter.dragging;
            splitter.dragging = false;

            return was;
        },
        .scroll_up, .scroll_down => return false,
    }
}

/// Gives the lines on both sides of the border a new style, to show that the mouse
/// can move it. It changes only box drawing characters, from U+2500 to U+257F.
/// The characters stay, so the corners of a box keep their shape. Call it after
/// you draw both parts.
///
/// ```zig
/// if (split.pointer(mouse_position) != null) {
///     split.highlight(screen.area(), .{ .foreground = .{ .basic = .cyan } });
/// }
/// ```
pub fn highlight(
    /// The splitter.
    splitter: Splitter,
    /// A region of the same screen as the last `areas`.
    area: Region,
    /// The new style of the lines.
    style: terminal_module.Style,
) void {
    const bounds = splitter.bounds orelse return;
    const row: u16 = @intCast(bounds.origin.y);
    const column: u16 = @intCast(bounds.origin.x);
    // The last line of the first part, and the first line of the second.
    const start = splitter.first -| 1;
    const total = switch (splitter.direction) {
        .columns => bounds.size.width,
        .rows => bounds.size.height,
    };
    // An empty part has no line.
    const count: u16 = if (splitter.first == 0 or splitter.first >= total) 1 else 2;
    const whole = area.screen.area();
    const border = switch (splitter.direction) {
        .columns => whole.sub(
            .{ .row = row, .column = column +| start },
            .{ .rows = @intCast(bounds.size.height), .columns = count },
        ),
        .rows => whole.sub(
            .{ .row = row +| start, .column = column },
            .{ .rows = count, .columns = @intCast(bounds.size.width) },
        ),
    };
    border.restyleLines(style);
}

/// Gives the shape of the pointer for this border, for `Screen.pointer`.
///
/// ```zig
/// if (split.pointer(mouse_position)) |shape| screen.pointer = shape;
/// ```
///
/// Returns the shape on the border or during a drag, and `null` elsewhere.
pub fn pointer(
    /// The splitter.
    splitter: Splitter,
    /// Where the mouse is.
    position: Position,
) ?Pointer {
    if (!splitter.dragging and !splitter.over(position)) return null;

    return switch (splitter.direction) {
        .columns => .col_resize,
        .rows => .row_resize,
    };
}

/// Gives the cells from the start of the bounds to `position`, along the split.
/// The result is negative before the bounds, and 0 before the first `areas`.
fn offset(
    /// The splitter.
    splitter: Splitter,
    /// A cell of the screen.
    position: Position,
) i32 {
    const bounds = splitter.bounds orelse return 0;

    return switch (splitter.direction) {
        .columns => position.column - bounds.origin.x,
        .rows => position.row - bounds.origin.y,
    };
}
