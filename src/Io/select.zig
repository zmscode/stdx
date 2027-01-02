//! Questions that the person answers with the arrow keys. The list shows below the
//! cursor on stderr, and one line with the answer stays.
//!
//! ```zig
//! const index = try stdx.Io.select(io, "Compare with", commits, .{});
//! ```

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("Terminal/terminal.zig");
const Input = @import("Terminal/input/Input.zig");
const RawMode = @import("Terminal/input/RawMode.zig");
const parser = @import("Terminal/input/input_parser.zig");
const Canvas = @import("Terminal/widgets/canvas.zig").Canvas;
const ListState = @import("Terminal/widgets/controls/ListState.zig");
const Choices = @import("Terminal/widgets/controls/Choices.zig");
const safe = @import("Terminal/widgets/text/safe.zig");
const prompt = @import("prompt.zig");

// docs:context var commits: []const []const u8 = undefined;

/// Why `select` and `selectMany` have no answer.
pub const SelectError = prompt.PromptError || RawMode.EnableError || error{
    /// The user pressed Escape or Ctrl-C.
    Interrupted,
};

/// How `select` and `selectMany` look.
///
/// ```zig
/// const options: stdx.Io.SelectOptions = .{ .rows = 5 };
/// ```
pub const SelectOptions = struct {
    /// The most items that show at a time.
    rows: u16 = 10,
    /// The marks of `selectMany`, and the mark of the selected row.
    marks: Choices.Marks = .{},
};

/// The state of a question. `select` runs one with the keyboard. Use it in your
/// own loop, or in a test.
///
/// ```zig
/// var picker: stdx.Io.Picker = .{ .question = "Level", .items = &.{ .{ .label = "reject" } } };
/// try picker.write(terminal, .{ .rows = 24, .columns = 80 });
/// const is_done = try picker.take(.{ .key = .enter });
/// ```
pub const Picker = struct {
    /// The question, on one line.
    question: []const u8,
    /// The items.
    items: []const Choices.Item,
    /// One element for each item, for more than one answer. `null` takes one.
    chosen: ?[]bool = null,
    /// The look.
    options: SelectOptions = .{},
    /// The selected row.
    list: ListState = .{},
    /// The lines that `write` wrote last.
    lines: usize = 0,

    /// Applies one event.
    ///
    /// ```zig
    /// // The user moves down, and then accepts.
    /// _ = try picker.take(.{ .key = .{ .code = .down } });
    /// const is_done = try picker.take(.{ .key = .{ .code = .enter } });
    /// ```
    ///
    /// Returns `true` when the user accepts. With one answer, it is the selected
    /// item, which is not disabled.
    ///
    /// Errors:
    /// - `error.Interrupted`: Escape or Ctrl-C.
    /// - `error.EndOfInput`: Ctrl-D.
    pub fn take(
        /// The question.
        picker: *Picker,
        /// An event of the keyboard.
        event: parser.Event,
    ) error{ Interrupted, EndOfInput }!bool {
        const key = switch (event) {
            .key => |key| key,
            .text, .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => return false,
        };
        if (key.is(.escape) or key.is(.ctrl('c'))) return error.Interrupted;
        if (key.is(.ctrl('d'))) return error.EndOfInput;
        if (picker.list.handle(key, picker.items.len)) return false;
        if (picker.items.len == 0) return false;
        const selected = @min(picker.list.selected, picker.items.len - 1);
        if (key.is(.enter)) return picker.chosen != null or picker.items[selected].disabled == null;
        if (key.is(.char(' '))) {
            if (picker.chosen) |chosen| {
                var choices: Choices = .{ .kind = .many, .chosen = chosen };
                choices.toggle(selected, picker.items);
            }
        }

        return false;
    }

    /// Writes the question, the items and the keys, over the lines of the last
    /// call.
    ///
    /// ```zig
    /// // Show the question again after each key.
    /// try picker.write(terminal, .{ .rows = 24, .columns = 80 });
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn write(
        /// The question.
        picker: *Picker,
        /// A terminal with escape codes.
        terminal: Io.Terminal,
        /// The size of the window. The list must be shorter than it, because
        /// the cursor cannot go back above the top of the window.
        window: terminal_module.Size,
    ) terminal_module.StyleError!void {
        try picker.erase(terminal);
        var canvas: Canvas = .of(terminal);
        const max: usize = window.columns -| 1;
        // The question, the keys and the line of the cursor.
        const rows = @max(1, @min(picker.options.rows, window.rows -| 3));
        try canvas.text("? ", .{ .bold = true });
        _ = try safe.writeCut(&canvas, picker.question, max -| 2, .{ .bold = true }, .{});
        try canvas.newline();
        const range = picker.list.view(picker.items.len, rows);
        for (range.start..range.end) |index| {
            try picker.writeItem(&canvas, index, max);
            try canvas.newline();
        }
        const keys = if (picker.chosen == null)
            "  ↑↓ move   enter choose   esc cancel"
        else
            "  ↑↓ move   space toggle   enter accept   esc cancel";
        _ = try safe.writeCut(&canvas, keys, max, .{ .dim = true }, .{});
        try canvas.newline();
        picker.lines = range.end - range.start + 2;
        try terminal.writer.flush();
    }

    /// Replaces the lines of the question with one line: the question and the
    /// answer.
    ///
    /// ```zig
    /// // After `take` returns true, keep only the answer.
    /// try picker.finish(terminal, 80);
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn finish(
        /// The question.
        picker: *Picker,
        /// A terminal with escape codes.
        terminal: Io.Terminal,
        /// The cells of the window.
        width: u16,
    ) terminal_module.StyleError!void {
        try picker.erase(terminal);
        var canvas: Canvas = .of(terminal);
        var room: usize = width -| 1;
        try canvas.text("✓ ", .{ .bold = true });
        room -|= 2;
        room -|= try safe.writeCut(&canvas, picker.question, room, .{}, .{});
        var separator: []const u8 = "  ";
        for (picker.items, 0..) |item, index| {
            const is_answer = if (picker.chosen) |chosen| chosen[index] else index == picker.list.selected;
            if (!is_answer or room <= separator.len) continue;
            try canvas.text(separator, .{});
            room -= separator.len;
            room -= try safe.writeCut(&canvas, item.label, room, .{ .bold = true }, .{});
            separator = ", ";
        }
        try canvas.newline();
        try terminal.writer.flush();
    }

    /// Removes the lines of the last `write`.
    ///
    /// ```zig
    /// // The user cancelled, so leave no half list.
    /// try picker.erase(terminal);
    /// ```
    ///
    /// Errors: those of the writer.
    pub fn erase(
        /// The question.
        picker: *Picker,
        /// A terminal with escape codes.
        terminal: Io.Terminal,
    ) Io.Writer.Error!void {
        if (picker.lines == 0) return;
        try terminal.writer.print("\x1b[{d}F\x1b[J", .{picker.lines});
        picker.lines = 0;
    }

    /// Writes one item, with no new line.
    ///
    /// Errors: those of `writeStyled`.
    fn writeItem(
        /// The question.
        picker: *const Picker,
        /// Gets the item.
        canvas: *Canvas,
        /// Which item.
        index: usize,
        /// The most cells of the line.
        width: usize,
    ) terminal_module.StyleError!void {
        const marks = picker.options.marks;
        const item = picker.items[index];
        const is_selected = index == picker.list.selected;
        var style: terminal_module.Style = .{ .bold = is_selected };
        if (item.disabled != null) style = .{ .dim = true };
        var room = width;
        const cursor = if (is_selected) marks.cursor else "  ";
        room -|= try safe.writeCut(canvas, cursor, room, style, .{});
        if (picker.chosen) |chosen| {
            const mark = if (item.disabled != null)
                marks.disabled
            else if (chosen[index])
                marks.checked
            else
                marks.unchecked;
            room -|= try safe.writeCut(canvas, mark, room, style, .{});
        }
        room -|= try safe.writeCut(canvas, item.label, room, style, .{});
        const reason = item.disabled orelse return;
        if (room <= 2) return;
        try canvas.text("  ", .{});
        _ = try safe.writeCut(canvas, reason, room - 2, style, .{});
    }
};

/// Asks for one item of a list. The user moves with the arrow keys, takes an item
/// with Enter, and cancels with Escape.
///
/// ```zig
/// const index = try stdx.Io.select(io, "Compare with", &.{ "main", "last release" }, .{});
/// ```
///
/// Returns the index of the item. At most `items_max` items show.
///
/// Errors: see `SelectError`. `error.NotATerminal` when stdin or stderr is not a
/// terminal, so a pipe never waits. `error.EndOfInput` for no items.
pub fn select(
    /// Does the reads and writes.
    io: Io,
    /// The question, on one line.
    question: []const u8,
    /// The names of the items.
    items: []const []const u8,
    /// The look.
    options: SelectOptions,
) SelectError!usize {
    if (items.len == 0) return error.EndOfInput;
    var list: [items_max]Choices.Item = undefined;
    const count = @min(items.len, items_max);
    for (items[0..count], list[0..count]) |label, *item| item.* = .{ .label = label };
    var picker: Picker = .{ .question = question, .items = list[0..count], .options = options };
    try run(io, &picker);

    return picker.list.selected;
}

/// Asks for any number of items of a list. Space changes an item, and Enter
/// accepts.
///
/// ```zig
/// var chosen: [2]bool = .{ true, false };
/// try stdx.Io.selectMany(io, "Rules", &.{ .{ .label = "fmt" }, .{ .label = "names" } }, &chosen, .{});
/// ```
///
/// Errors: as `select`.
pub fn selectMany(
    /// Does the reads and writes.
    io: Io,
    /// The question, on one line.
    question: []const u8,
    /// The items.
    items: []const Choices.Item,
    /// One element for each item: the choices at the start, and the answer.
    chosen: []bool,
    /// The look.
    options: SelectOptions,
) SelectError!void {
    std.debug.assert(chosen.len >= items.len);
    var picker: Picker = .{ .question = question, .items = items, .chosen = chosen, .options = options };
    try run(io, &picker);
}

/// The most items of `select`.
pub const items_max = 1024;

/// Runs a question with the keyboard, and leaves its answer on one line.
fn run(
    /// Does the reads and writes.
    io: Io,
    /// The question.
    picker: *Picker,
) SelectError!void {
    const stdin: Io.File = .stdin();
    const stderr: Io.File = .stderr();
    if (!try stdin.isTty(io) or !try stderr.isTty(io)) return error.NotATerminal;

    var writer = stderr.writerStreaming(io, &.{});
    const terminal: Io.Terminal = .{ .writer = &writer.interface, .mode = .escape_codes };
    const raw = try RawMode.enable(io, stdin, .{});
    defer raw.disable(io);
    // A cancel or a failure leaves no half list.
    errdefer picker.erase(terminal) catch {};

    var buffer: [256]u8 = undefined;
    var input: Input = .init(stdin, &buffer);
    var is_done = false;
    var window = windowSize(io);
    while (!is_done) {
        picker.write(terminal, window) catch return error.WriteFailed;
        const event = input.next(io) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            // lint:allow switch_else: each other read error has one cause here.
            else => return error.ReadFailed,
        };
        is_done = try picker.take(event orelse return error.EndOfInput);
        window = windowSize(io);
    }
    picker.finish(terminal, window.columns) catch return error.WriteFailed;
}

/// The size of the window, or a usual one.
fn windowSize(
    /// Does the requests.
    io: Io,
) terminal_module.Size {
    return terminal_module.windowSizeOr(io, .stderr(), .standard) catch .standard;
}
