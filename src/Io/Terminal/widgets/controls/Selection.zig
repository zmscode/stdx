//! Text that the user selects with the mouse, in any part of a screen. A program
//! that reads the mouse stops the selection of the terminal, so this gives it
//! back. It works over every widget, because it reads the cells of the screen.
//!
//! ```zig
//! var selection: stdx.Io.Terminal.Selection = .{};
//! // In each frame, after the widgets:
//! selection.reset();
//! selection.allow(body.rect());
//! selection.draw(&session.screen);
//! // For each event:
//! if (selection.handle(event) == .selected) {
//!     try session.copyToClipboard(selection.read(&session.screen, &buffer));
//! }
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const Screen = @import("../../screen/Screen.zig");
const Cell = @import("../../screen/cell.zig").Cell;

const Style = terminal_module.Style;
const Position = terminal_module.Position;
const Mouse = input_parser.Mouse;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context const body: stdx.Io.Terminal.Region = undefined;
// docs:context var session: *stdx.Io.Terminal.Session = undefined;
// docs:context var code: stdx.Io.Terminal.CodeBlock = undefined;
// docs:context var buffer: [4096]u8 = undefined;
// docs:context var selection: stdx.Io.Terminal.Selection = undefined;
// docs:context const draw = stdx.Io.Terminal.draw;

/// The type of this file.
const Selection = @This();

/// The most parts of one frame that the user can select in.
pub const regions_max = 16;

/// The parts that the user can select in, in cells of the screen.
regions: [regions_max]Region.Rect = undefined,
/// The number of parts.
count: usize = 0,
/// The part of the selection. The selection does not go outside it.
bounds: ?Region.Rect = null,
/// The cell where the button went down.
anchor: Position = .{},
/// The cell where the mouse was last.
head: Position = .{},
/// `true` while the button is down.
is_down: bool = false,
/// `true` when some text shows as selected.
is_selected: bool = false,
/// How the selected cells look.
style: Style = .{
    .foreground = .{ .rgb = .{ .r = 255, .g = 255, .b = 255 } },
    .background = .{ .rgb = .{ .r = 38, .g = 79, .b = 140 } },
},

/// What an event did.
///
/// ```zig
/// if (selection.handle(event) != .ignored) continue;
/// ```
pub const Result = enum {
    /// The event is not for the selection. Give it to the widgets.
    ignored,
    /// The selection changed, so draw again.
    changed,
    /// The user ended a selection: read it with `read`.
    selected,
};

/// Forgets the parts of the last frame, and keeps the selection.
///
/// ```zig
/// selection.reset();
/// ```
pub fn reset(
    /// The selection.
    selection: *Selection,
) void {
    selection.count = 0;
}

/// Lets the user select the text of a part of the screen, such as the inside of a
/// panel. Give the part without its border and line numbers, so that a copy holds
/// only the text. It keeps at most `regions_max` parts.
///
/// ```zig
/// selection.allow(draw.panel(area, .{ .title = "Log" }).rect());
/// if (code.text_place) |place| selection.allow(place);
/// ```
pub fn allow(
    /// The selection.
    selection: *Selection,
    /// The part, in cells of the screen.
    place: Region.Rect,
) void {
    if (selection.count == regions_max) return;
    selection.regions[selection.count] = place;
    selection.count += 1;
}

/// Starts, extends and ends a selection with the left button. A click selects
/// nothing and goes to the widgets.
///
/// ```zig
/// _ = selection.handle(event);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The selection.
    selection: *Selection,
    /// The event.
    event: input_parser.Event,
) Result {
    const mouse = switch (event) {
        .mouse => |mouse| mouse,
        .key, .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    };
    switch (mouse.action) {
        .press => return selection.press(mouse),
        .drag => {
            if (!selection.is_down) return .ignored;
            selection.head = selection.clamp(mouse.position);
            if (!std.meta.eql(selection.head, selection.anchor)) selection.is_selected = true;

            return if (selection.is_selected) .changed else .ignored;
        },
        .release => {
            if (!selection.is_down) return .ignored;
            selection.is_down = false;

            return if (selection.is_selected) .selected else .ignored;
        },
        .move, .scroll_up, .scroll_down => return .ignored,
    }
}

/// Starts a selection when the mouse is in a part, and removes the old one.
fn press(
    /// The selection.
    selection: *Selection,
    /// The mouse.
    mouse: Mouse,
) Result {
    if (mouse.button != .left) return .ignored;
    const had_one = selection.is_selected;
    selection.clear();
    const at = mouse.position;
    for (selection.regions[0..selection.count]) |rect| {
        if (!rect.contains(.{ .x = at.column, .y = at.row })) continue;
        selection.bounds = rect;
        selection.anchor = at;
        selection.head = at;
        selection.is_down = true;
        break;
    }

    return if (had_one) .changed else .ignored;
}

/// Removes the selection.
///
/// ```zig
/// if (key.is(.escape)) selection.clear();
/// ```
pub fn clear(
    /// The selection.
    selection: *Selection,
) void {
    selection.is_down = false;
    selection.is_selected = false;
    selection.bounds = null;
}

/// Gives the nearest cell inside the bounds.
fn clamp(
    /// The selection, which has bounds.
    selection: *const Selection,
    /// A cell of the screen.
    at: Position,
) Position {
    const rect = selection.bounds orelse return at;
    const right = rect.origin.x + @max(rect.size.width, 1) - 1;
    const bottom = rect.origin.y + @max(rect.size.height, 1) - 1;

    return .{
        .column = @intCast(std.math.clamp(at.column, rect.origin.x, right)),
        .row = @intCast(std.math.clamp(at.row, rect.origin.y, bottom)),
    };
}

/// The selected columns of one row of the screen.
const Span = struct {
    /// The row.
    row: usize,
    /// The first column.
    first: usize,
    /// The column after the last one.
    end: usize,
};

/// Gives the selected columns of the row that is `index` rows below the first
/// selected row, or `null` after the last one. The selection runs as text does:
/// to the end of the first row, and from the start of the last row.
fn span(
    /// The selection.
    selection: *const Selection,
    /// The screen.
    screen: *const Screen,
    /// The number of the selected row.
    index: usize,
) ?Span {
    const rect = selection.bounds orelse return null;
    if (!selection.is_selected) return null;
    const head_is_first = selection.head.row < selection.anchor.row or
        (selection.head.row == selection.anchor.row and selection.head.column < selection.anchor.column);
    const from = if (head_is_first) selection.head else selection.anchor;
    const to = if (head_is_first) selection.anchor else selection.head;
    const row = @as(usize, from.row) + index;
    if (row > to.row or row >= screen.size.rows) return null;
    const left: usize = @intCast(rect.origin.x);
    const right: usize = @intCast(rect.origin.x + rect.size.width);
    const end = if (row == to.row) @as(usize, to.column) + 1 else right;

    return .{
        .row = row,
        .first = if (index == 0) from.column else left,
        .end = @min(end, right, screen.size.columns),
    };
}

/// Marks the selected cells. Call it in each frame, after the widgets.
///
/// ```zig
/// selection.draw(&session.screen);
/// ```
pub fn draw(
    /// The selection.
    selection: *const Selection,
    /// The screen.
    screen: *Screen,
) void {
    const look: Cell = .init(" ", 1, selection.style);
    for (0..screen.size.rows) |index| {
        const part = selection.span(screen, index) orelse break;
        const start = part.row * screen.size.columns;
        if (part.first >= part.end) continue;
        for (screen.cells[start + part.first .. start + part.end]) |*cell| {
            cell.foreground = look.foreground;
            cell.background = look.background;
            // A dim or reversed character is hard to read on the new colour.
            cell.attributes = look.attributes;
        }
    }
}

/// Copies the selected text, with no spaces at the ends of the rows and a new
/// line between two rows. Text that does not fit is lost. Call it after the
/// widgets drew the frame.
///
/// ```zig
/// var buffer: [4096]u8 = undefined;
/// const text = selection.read(&session.screen, &buffer);
/// ```
///
/// Returns the text, which is in `buffer`.
pub fn read(
    /// The selection.
    selection: *const Selection,
    /// The screen.
    screen: *const Screen,
    /// Gets the text.
    buffer: []u8,
) []const u8 {
    var out: std.Io.Writer = .fixed(buffer);
    for (0..screen.size.rows) |index| {
        const part = selection.span(screen, index) orelse break;
        if (index > 0) out.writeByte('\n') catch break;
        writeRow(&out, screen, part) catch break;
    }

    return out.buffered();
}

/// Writes the characters of one selected row.
fn writeRow(
    /// Gets the row.
    out: *std.Io.Writer,
    /// The screen.
    screen: *const Screen,
    /// The columns.
    part: Span,
) std.Io.Writer.Error!void {
    const start = part.row * screen.size.columns;
    var end = part.end;
    while (end > part.first and screen.cells[start + end - 1].isSpace()) end -= 1;
    var column = part.first;
    while (column < end) : (column += 1) {
        const cell = &screen.cells[start + column];
        // The second cell of a wide character has no text of its own.
        if (cell.shape.width == 0) continue;
        try out.writeAll(cell.bytes());
    }
}
