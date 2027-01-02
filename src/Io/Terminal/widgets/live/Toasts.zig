//! Short messages in a corner of the screen, which go away after some time. The
//! program gives the time, so the queue reads no clock.
//!
//! ```zig
//! var slots: [8]stdx.Io.Terminal.Toasts.Slot = undefined;
//! var toasts: stdx.Io.Terminal.Toasts = .{ .slots = &slots };
//! _ = toasts.push(now_ms, .success, "All 214 tests passed", .{ .title = "Build" });
//! // For each event:
//! if (toasts.handle(event)) continue;
//! // In each frame, after all other parts:
//! toasts.draw(screen.area(), now_ms, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const Lines = @import("../../screen/wrap.zig").Lines;
const safe = @import("../text/safe.zig");
const copy = @import("store.zig").copy;

const Style = terminal_module.Style;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var now_ms: u64 = 0;
// docs:context var id: u32 = 1;

/// The type of this file.
const Toasts = @This();

/// The most bytes of a title.
pub const title_len_max = 64;
/// The most bytes of a message.
pub const text_len_max = 256;
/// The most lines that one message takes.
const lines_max = 4;
/// The narrowest toast that shows.
const width_min = 8;

/// Holds the messages. The number of items is the size of the queue.
slots: []Slot,
/// The number of messages. The oldest one is first.
len: usize = 0,
/// The number of the next message.
next_id: u32 = 1,

/// What a message is about.
///
/// ```zig
/// _ = toasts.push(now_ms, .err, "Connection lost", .{});
/// ```
pub const Level = enum {
    /// A fact.
    info,
    /// Work that ended well.
    success,
    /// Something that needs care.
    warn,
    /// Something that failed.
    err,
};

/// One message. The queue fills it.
///
/// ```zig
/// var slots: [8]stdx.Io.Terminal.Toasts.Slot = undefined;
/// ```
pub const Slot = struct {
    /// The number that `push` gave.
    id: u32,
    /// What the message is about.
    level: Level,
    /// When it came, in milliseconds.
    created_ms: u64,
    /// How long it stays, in milliseconds. 0 keeps it until a dismiss.
    duration_ms: u64,
    /// The bytes of the title.
    title: [title_len_max]u8,
    /// The number of bytes of the title.
    title_len: u16,
    /// The bytes of the message.
    text: [text_len_max]u8,
    /// The number of bytes of the message.
    text_len: u16,
    /// Where the last `draw` put it, or `null` when it did not show.
    bounds: ?Region.Rect,
};

/// The parts of a message that you do not always give.
///
/// ```zig
/// _ = toasts.push(now_ms, .warn, "Disk is 91% full", .{ .title = "Storage", .duration_ms = 0 });
/// ```
pub const PushOptions = struct {
    /// A bold first line, or `""`.
    title: []const u8 = "",
    /// How long it stays, in milliseconds. 0 keeps it until a dismiss.
    duration_ms: u64 = 4000,
};

/// The corner of the area where the messages stack. The newest one is at the
/// corner.
///
/// ```zig
/// toasts.draw(area, now_ms, .{ .corner = .bottom_right });
/// ```
pub const Corner = enum {
    /// The top, at the left.
    top_left,
    /// The top, at the right.
    top_right,
    /// The bottom, at the left.
    bottom_left,
    /// The bottom, at the right.
    bottom_right,
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Toasts.DrawOptions = .{ .width = 48, .ascii = true };
/// ```
pub const DrawOptions = struct {
    /// Where the messages stack.
    corner: Corner = .top_right,
    /// The cells of a message, with its border.
    width: u16 = 36,
    /// The most messages on the screen.
    shown_max: usize = 4,
    /// Shows the time that is left in the bottom line of the border.
    timer: bool = true,
    /// Uses ASCII characters only for the border and the marks.
    ascii: bool = false,
    /// How the text looks, and the space inside the border.
    text_style: Style = .{},
    /// The border and mark of `.info`.
    info_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// The border and mark of `.success`.
    success_style: Style = .{ .foreground = .{ .basic = .green } },
    /// The border and mark of `.warn`.
    warn_style: Style = .{ .foreground = .{ .basic = .yellow } },
    /// The border and mark of `.err`.
    err_style: Style = .{ .foreground = .{ .basic = .red } },
};

/// The characters of a border.
const Border = struct {
    /// The corners: top left, top right, bottom left, bottom right.
    corners: [4][]const u8,
    /// The line across.
    across: []const u8,
    /// The line down.
    down: []const u8,
    /// The part of the bottom line that shows the time that is left.
    left: []const u8,
    /// The mark that shows that a click closes it.
    close: []const u8,
};

/// Adds a message. It copies the texts, so they can change after the call. A full
/// queue drops its oldest message.
///
/// ```zig
/// const id = toasts.push(now_ms, .info, "Saved", .{});
/// ```
///
/// Returns the number of the message, for `dismiss`. It is 0 when the queue has
/// no slots.
pub fn push(
    /// The queue.
    toasts: *Toasts,
    /// The time now, in milliseconds, from any start.
    now_ms: u64,
    /// What it is about.
    level: Level,
    /// The message. A new line starts a new line.
    text: []const u8,
    /// The title and the time.
    options: PushOptions,
) u32 {
    toasts.update(now_ms);
    if (toasts.slots.len == 0) return 0;
    if (toasts.len == toasts.slots.len) toasts.remove(0);
    const slot = &toasts.slots[toasts.len];
    slot.id = toasts.next_id;
    slot.level = level;
    slot.created_ms = now_ms;
    slot.duration_ms = options.duration_ms;
    slot.title_len = copy(&slot.title, options.title);
    slot.text_len = copy(&slot.text, text);
    slot.bounds = null;
    toasts.len += 1;
    toasts.next_id +%= 1;
    if (toasts.next_id == 0) toasts.next_id = 1;

    return slot.id;
}

/// Removes the messages whose time is over. `draw` also does this.
///
/// ```zig
/// toasts.update(now_ms);
/// ```
pub fn update(
    /// The queue.
    toasts: *Toasts,
    /// The time now, on the scale of `push`.
    now_ms: u64,
) void {
    var index = toasts.len;
    while (index > 0) {
        index -= 1;
        const slot = &toasts.slots[index];
        if (slot.duration_ms > 0 and now_ms -| slot.created_ms >= slot.duration_ms) toasts.remove(index);
    }
}

/// Removes one message.
///
/// ```zig
/// _ = toasts.dismiss(id);
/// ```
///
/// Returns `true` when the queue had it.
pub fn dismiss(
    /// The queue.
    toasts: *Toasts,
    /// The number from `push`.
    id: u32,
) bool {
    for (toasts.slots[0..toasts.len], 0..) |slot, index| {
        if (slot.id != id) continue;
        toasts.remove(index);
        return true;
    }

    return false;
}

/// Removes all messages.
///
/// ```zig
/// toasts.clear();
/// ```
pub fn clear(
    /// The queue.
    toasts: *Toasts,
) void {
    toasts.len = 0;
}

/// Gives the time until the next message goes away, so that the program can wake
/// then. With `DrawOptions.timer`, wake more often to move the line.
///
/// ```zig
/// const wait_ms = toasts.nextExpiry(now_ms) orelse 60_000;
/// ```
///
/// Returns the milliseconds, or `null` when no message has a time.
pub fn nextExpiry(
    /// The queue.
    toasts: *const Toasts,
    /// The time now, on the scale of `push`.
    now_ms: u64,
) ?u64 {
    var soonest: ?u64 = null;
    for (toasts.slots[0..toasts.len]) |slot| {
        if (slot.duration_ms == 0) continue;
        const rest = slot.duration_ms -| (now_ms -| slot.created_ms);
        soonest = @min(rest, soonest orelse rest);
    }

    return soonest;
}

/// Closes the message that the user clicks with the left button.
///
/// ```zig
/// if (toasts.handle(event)) continue;
/// ```
///
/// Returns `true` when it closed a message.
pub fn handle(
    /// The queue.
    toasts: *Toasts,
    /// The event.
    event: input_parser.Event,
) bool {
    if (event != .mouse) return false;
    const mouse = event.mouse;
    if (mouse.action != .press or mouse.button != .left) return false;
    const point: Region.Point = .{ .x = mouse.position.column, .y = mouse.position.row };
    for (toasts.slots[0..toasts.len]) |slot| {
        const bounds = slot.bounds orelse continue;
        if (bounds.contains(point)) return toasts.dismiss(slot.id);
    }

    return false;
}

/// Removes the messages whose time is over, and writes the others over the area.
/// When more messages wait than show, a last line gives their number.
///
/// ```zig
/// toasts.draw(screen.area(), now_ms, .{ .corner = .bottom_right });
/// ```
pub fn draw(
    /// The queue.
    toasts: *Toasts,
    /// The whole space, usually the screen.
    area: Region,
    /// The time now, on the scale of `push`.
    now_ms: u64,
    /// How it looks.
    options: DrawOptions,
) void {
    toasts.update(now_ms);
    for (toasts.slots[0..toasts.len]) |*slot| slot.bounds = null;
    const width = @min(options.width, area.columns);
    if (width < width_min) return;
    const is_right = options.corner == .top_right or options.corner == .bottom_right;
    const is_bottom = options.corner == .bottom_left or options.corner == .bottom_right;
    const column: u16 = if (is_right) area.columns - width else 0;
    var used: u16 = 0;
    var shown: usize = 0;
    var index = toasts.len;
    while (index > 0 and shown < options.shown_max) {
        index -= 1;
        const slot = &toasts.slots[index];
        const height = heightOf(slot, width);
        if (height > area.rows - used) break;
        const row = if (is_bottom) area.rows - used - height else used;
        const box = area.sub(.{ .row = row, .column = column }, .{ .rows = height, .columns = width });
        slot.bounds = box.rect();
        drawOne(box, slot, now_ms, options);
        used += height;
        shown += 1;
    }
    const hidden = toasts.len - shown;
    if (hidden == 0 or used >= area.rows) return;
    var buffer: [32]u8 = undefined;
    // A number of a `usize` fits.
    const label = std.fmt.bufPrint(&buffer, " +{d} more ", .{hidden}) catch unreachable;
    const len: u16 = @intCast(@min(label.len, width));
    const row = if (is_bottom) area.rows - used - 1 else used;
    _ = area.printAt(.{ .row = row, .column = column + if (is_right) width - len else 0 }, label, .{ .dim = true });
}

/// Takes one message out, and keeps the order of the others.
fn remove(
    /// The queue.
    toasts: *Toasts,
    /// Less than `len`.
    index: usize,
) void {
    std.mem.copyForwards(Slot, toasts.slots[index .. toasts.len - 1], toasts.slots[index + 1 .. toasts.len]);
    toasts.len -= 1;
}

/// Gives the lines of the message at a width, without the title.
fn bodyLines(
    /// The message.
    slot: *const Slot,
    /// The cells of the toast.
    width: u16,
) Lines {
    // Two sides, two spaces, and the mark with its space.
    return .{ .text = slot.text[0..slot.text_len], .width = width - 6 };
}

/// Gives the rows of one toast.
fn heightOf(
    /// The message.
    slot: *const Slot,
    /// The cells of the toast, at least `width_min`.
    width: u16,
) u16 {
    var lines = bodyLines(slot, width);
    var count: u16 = @intFromBool(slot.title_len > 0);
    for (0..lines_max) |_| {
        if (lines.next() == null) break;
        count += 1;
    }

    return @max(count, 1) + 2;
}

/// Writes one toast, which fills its box.
fn drawOne(
    /// The box.
    box: Region,
    /// The message.
    slot: *const Slot,
    /// The time now.
    now_ms: u64,
    /// How it looks.
    options: DrawOptions,
) void {
    const style = switch (slot.level) {
        .info => options.info_style,
        .success => options.success_style,
        .warn => options.warn_style,
        .err => options.err_style,
    };
    const mark: []const u8 = switch (slot.level) {
        .info => if (options.ascii) "i" else "●",
        .success => if (options.ascii) "+" else "✓",
        .warn => if (options.ascii) "!" else "▲",
        .err => if (options.ascii) "x" else "✗",
    };
    box.fill(" ", options.text_style);
    drawBorder(box, slot, now_ms, style, options);
    _ = box.printAt(.{ .row = 1, .column = 2 }, mark, style);
    const inner = box.sub(.{ .row = 1, .column = 4 }, .{ .rows = box.rows - 2, .columns = box.columns - 6 });
    var row: u16 = 0;
    if (slot.title_len > 0) {
        var bold = options.text_style;
        bold.bold = true;
        writeLine(inner.row(0), slot.title[0..slot.title_len], bold);
        row = 1;
    }
    var lines = bodyLines(slot, box.columns);
    for (row..inner.rows) |at| {
        const line = lines.next() orelse break;
        writeLine(inner.row(@intCast(at)), line, options.text_style);
    }
}

/// Writes one line of text from the caller, safe and cut.
fn writeLine(
    /// The line.
    line: Region,
    /// Any bytes.
    text: []const u8,
    /// How it looks.
    style: Style,
) void {
    var canvas: Canvas = .of(line);
    // A region has no errors.
    _ = safe.writeCut(&canvas, text, line.columns, style, .{}) catch unreachable;
}

/// Writes the border, with the close mark and the time that is left.
fn drawBorder(
    /// The box.
    box: Region,
    /// The message.
    slot: *const Slot,
    /// The time now.
    now_ms: u64,
    /// The style of the level.
    style: Style,
    /// Gives the characters.
    options: DrawOptions,
) void {
    const border: Border = if (options.ascii) .{
        .corners = .{ "+", "+", "+", "+" },
        .across = "-",
        .down = "|",
        .left = "=",
        .close = "x",
    } else .{
        .corners = .{ "╭", "╮", "╰", "╯" },
        .across = "─",
        .down = "│",
        .left = "━",
        .close = "×",
    };
    const right = box.columns - 1;
    const bottom = box.rows - 1;
    var left: u64 = 0;
    if (options.timer and slot.duration_ms > 0) {
        const rest = slot.duration_ms -| (now_ms -| slot.created_ms);
        left = @intCast(std.math.divCeil(u128, @as(u128, rest) * (right - 1), slot.duration_ms) catch 0);
    }
    for (1..right) |column| {
        _ = box.printAt(.{ .column = @intCast(column) }, border.across, style);
        const glyph = if (column <= left) border.left else border.across;
        _ = box.printAt(.{ .row = bottom, .column = @intCast(column) }, glyph, style);
    }
    for (1..bottom) |row| {
        _ = box.printAt(.{ .row = @intCast(row) }, border.down, style);
        _ = box.printAt(.{ .row = @intCast(row), .column = right }, border.down, style);
    }
    _ = box.printAt(.{}, border.corners[0], style);
    _ = box.printAt(.{ .column = right }, border.corners[1], style);
    _ = box.printAt(.{ .row = bottom }, border.corners[2], style);
    _ = box.printAt(.{ .row = bottom, .column = right }, border.corners[3], style);
    _ = box.printAt(.{ .column = right - 2 }, border.close, style);
}
