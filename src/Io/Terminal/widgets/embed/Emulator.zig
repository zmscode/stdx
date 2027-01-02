//! A terminal in memory. It takes the bytes that a program writes, and keeps the
//! characters, colours and cursor that a terminal would show. No byte of the
//! program goes to the real terminal: only text and styles come out.
//!
//! ```zig
//! var emulator: stdx.Io.Terminal.Emulator = try .init(gpa, .{ .rows = 24, .columns = 80 }, .{});
//! defer emulator.deinit();
//!
//! emulator.feed("\x1b[32mpassed\x1b[0m\r\n");
//! try emulator.writeText(&out.writer); // "passed"
//! ```
//!
//! It knows the codes of `xterm-256color` that shells, editors and pagers use:
//! colours, cursor moves, erase, insert and delete, scroll regions, the alternate
//! screen and the mouse modes. It does not change the lines that it has when the
//! width changes.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;
const terminal_module = @import("../../terminal.zig");
const Screen = @import("../../screen/Screen.zig");
const cell_module = @import("../../screen/cell.zig");
const glyph_module = @import("../../screen/glyph.zig");
const input_parser = @import("../../input/input_parser.zig");
const Parser = @import("parser.zig");
const Grid = @import("Grid.zig");
const History = @import("History.zig");
const commands = @import("commands.zig");
const encode = @import("encode.zig");

// docs:context var out: std.Io.Writer.Allocating = undefined;
// docs:context var input: std.Io.Writer = undefined;
// docs:context var child: std.Io.Writer = undefined;
// docs:context var chunk: []const u8 = undefined;
// docs:context var grid: @import("Grid.zig") = undefined;
// docs:context var columns: u16 = undefined;
// docs:context var area: @import("../../screen/Region.zig") = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;

const Cell = cell_module.Cell;
const Style = terminal_module.Style;
const Size = terminal_module.Size;
const Position = terminal_module.Position;

/// This file is the type itself.
const Emulator = @This();

/// The most rows and columns of a side.
pub const side_max = 1024;

/// What `init` sets up.
///
/// ```zig
/// const options: stdx.Io.Terminal.Emulator.Options = .{ .scrollback_max = 500, .input = .piped };
/// ```
pub const Options = struct {
    /// The most rows that stay after they leave the top of the screen.
    scrollback_max: u32 = 2000,
    /// Where the bytes come from.
    input: Source = .terminal,
};

/// Where the bytes of `feed` come from.
///
/// ```zig
/// const source: stdx.Io.Terminal.Emulator.Source = .piped;
/// ```
pub const Source = enum {
    /// A pseudo-terminal, which ends each line with CR LF.
    terminal,
    /// A pipe or a file, where LF alone ends a line. Use it for the output of a
    /// command.
    piped,
};

/// The modes that the program can turn on and off.
///
/// ```zig
/// // A program that asks for drag events in the SGR form.
/// const modes: stdx.Io.Terminal.Emulator.Modes = .{ .mouse = .drags, .sgr_mouse = true };
/// ```
pub const Modes = struct {
    /// The arrow keys send `ESC O` codes.
    application_cursor: bool = false,
    /// The cursor moves in the scroll region only.
    origin: bool = false,
    /// A character past the last column goes to the next line.
    wrap: bool = true,
    /// The cursor shows.
    cursor_visible: bool = true,
    /// A character moves the rest of the line to the right.
    insert: bool = false,
    /// A line feed also goes to the first column.
    new_line: bool = false,
    /// Pasted text gets marks around it.
    bracketed_paste: bool = false,
    /// The program wants to know when it gets or loses the focus.
    focus_events: bool = false,
    /// Which mouse events the program wants.
    mouse: Mouse = .off,
    /// Mouse events use the SGR form, which has no limit of size.
    sgr_mouse: bool = false,

    /// Which mouse events the program wants.
    ///
    /// ```zig
    /// const wants_clicks = emulator.modes.mouse != .off;
    /// ```
    pub const Mouse = enum {
        /// None.
        off,
        /// Buttons and the wheel.
        buttons,
        /// Also moves with a button down.
        drags,
        /// Also moves with no button down.
        moves,
    };
};

/// The set of characters of the bytes below `0x80`.
///
/// ```zig
/// // After `ESC ( 0`, the byte `q` shows as a horizontal line.
/// const draws_boxes = emulator.charsets[emulator.shift] == .graphics;
/// ```
pub const Charset = enum {
    /// ASCII.
    ascii,
    /// The line-drawing set of DEC, which `less` and `vim` use for boxes.
    graphics,
};

/// The cursor that `ESC 7` keeps.
///
/// ```zig
/// // The kept cursor of the usual screen, which `ESC 8` puts back.
/// const kept = emulator.saved[0];
/// emulator.row = kept.row;
/// emulator.column = kept.column;
/// ```
pub const Saved = struct {
    /// The row.
    row: u16 = 0,
    /// The column.
    column: u16 = 0,
    /// The style of new text.
    pen: Style = .{},
    /// The two character sets.
    charsets: [2]Charset = .{ .ascii, .ascii },
    /// The set that is in use.
    shift: u1 = 0,
    /// The origin mode.
    origin: bool = false,
};

/// Owns the grids, the history and the title.
gpa: Allocator,
/// What `init` got.
options: Options,
/// The usual screen, and the alternate one of full screen programs.
grids: [2]Grid,
/// `0` for the usual screen and `1` for the alternate one.
active: u1,
/// The rows that left the usual screen.
history: History,
/// The number of rows that ever went into the history.
pushed: u64,
/// Cuts the bytes into codes.
parser: Parser,
/// The row of the cursor.
row: u16,
/// The column of the cursor.
column: u16,
/// `true` when the next character goes to the next line first.
wrap_pending: bool,
/// The style of new text.
pen: Style,
/// The first row of the scroll region.
top: u16,
/// The last row of the scroll region.
bottom: u16,
/// The modes.
modes: Modes,
/// The two character sets.
charsets: [2]Charset,
/// The set that is in use.
shift: u1,
/// The kept cursor of each screen.
saved: [2]Saved,
/// The columns where Tab stops.
tabs: std.StaticBitSet(side_max),
/// The last character that showed, for the code that repeats it. 0 for none.
last: u21,
/// The answers to the program, which `takeReplies` gives.
replies: [256]u8,
/// The bytes of the answers.
replies_len: u16,
/// The title that the program set.
title_buffer: [Parser.text_len_max]u8,
/// The bytes of the title.
title_len: u16,
/// `true` after a bell, until the caller sets it to `false`.
bell: bool,

/// The errors of `init` and `resize`.
pub const ResizeError = Screen.ResizeError;

/// Makes a terminal with an empty screen.
///
/// ```zig
/// var emulator: stdx.Io.Terminal.Emulator = try .init(gpa, .standard, .{});
/// defer emulator.deinit();
/// ```
///
/// Returns the terminal. A side of 0 becomes 1, and a side above `side_max`
/// becomes `side_max`.
///
/// Errors:
/// - `error.OutOfMemory`: no memory for the screen or the history.
/// - `error.TooLarge`: the screen has more than `Screen.cells_max` cells.
pub fn init(
    /// Owns the memory until `deinit`.
    gpa: Allocator,
    /// The rows and columns.
    initial: Size,
    /// What to set up.
    options: Options,
) ResizeError!Emulator {
    const clamped = clampSize(initial);
    if (@as(usize, clamped.rows) * clamped.columns > Screen.cells_max) return error.TooLarge;
    var history: History = try .init(gpa, options.scrollback_max);
    errdefer history.deinit(gpa);
    var primary: Grid = try .init(gpa, clamped);
    errdefer primary.deinit(gpa);
    var emulator: Emulator = undefined;
    emulator.grids = .{ primary, try .init(gpa, clamped) };
    emulator.gpa = gpa;
    emulator.options = options;
    emulator.history = history;
    emulator.pushed = 0;
    emulator.replies_len = 0;
    emulator.title_len = 0;
    emulator.bell = false;
    emulator.reset();

    return emulator;
}

/// Puts all settings back to their start values and empties the screens. The
/// history stays.
///
/// ```zig
/// emulator.reset();
/// ```
pub fn reset(
    /// The terminal.
    emulator: *Emulator,
) void {
    for (&emulator.grids) |*grid| @memset(grid.cells, .empty);
    emulator.active = 0;
    emulator.parser = .{};
    emulator.row = 0;
    emulator.column = 0;
    emulator.wrap_pending = false;
    emulator.pen = .{};
    emulator.top = 0;
    emulator.bottom = emulator.size().rows - 1;
    emulator.modes = .{ .new_line = emulator.options.input == .piped };
    emulator.charsets = .{ .ascii, .ascii };
    emulator.shift = 0;
    emulator.saved = .{ .{}, .{} };
    emulator.tabs = .empty;
    for (0..side_max / 8) |index| emulator.tabs.set(index * 8);
    emulator.last = 0;
}

/// Frees the memory.
///
/// ```zig
/// defer emulator.deinit();
/// ```
pub fn deinit(
    /// The terminal. Do not use it after this call.
    emulator: *Emulator,
) void {
    for (&emulator.grids) |*grid| grid.deinit(emulator.gpa);
    emulator.history.deinit(emulator.gpa);
    emulator.* = undefined;
}

/// Keeps a side of a size in its limits.
fn clampSize(
    /// The wanted size.
    size_wanted: Size,
) Size {
    return .{
        .rows = std.math.clamp(size_wanted.rows, 1, side_max),
        .columns = std.math.clamp(size_wanted.columns, 1, side_max),
    };
}

/// Gives the rows and columns.
///
/// ```zig
/// const columns = emulator.size().columns;
/// ```
///
/// Returns the size of the screen.
pub fn size(
    /// The terminal.
    emulator: *const Emulator,
) Size {
    return emulator.grids[0].size;
}

/// Reads the bytes of a program. It takes any bytes, also a code in parts, and
/// cannot fail. A bad byte shows as `U+FFFD` or does nothing.
///
/// ```zig
/// emulator.feed(chunk);
/// try child.writeAll(emulator.takeReplies());
/// ```
pub fn feed(
    /// The terminal.
    emulator: *Emulator,
    /// Any bytes.
    bytes: []const u8,
) void {
    for (bytes) |byte| {
        const action = emulator.parser.next(byte) orelse continue;
        switch (action) {
            .print => |code| emulator.print(code),
            .control => |control| commands.control(emulator, control),
            .escape => |code| commands.escape(emulator, code.intermediate, code.final),
            .csi => |csi| commands.csi(emulator, &csi),
            .osc => |text| commands.osc(emulator, text),
        }
    }
}

/// Changes the size. Rows that no longer fit above the cursor go into the history,
/// and rows come back from it when the screen gets taller. Lines keep their
/// width. After an error, nothing changed.
///
/// ```zig
/// try emulator.resize(.{ .rows = 30, .columns = 100 });
/// ```
///
/// Errors: those of `init`.
pub fn resize(
    /// The terminal.
    emulator: *Emulator,
    /// The new rows and columns.
    new_size: Size,
) ResizeError!void {
    const target = clampSize(new_size);
    if (std.meta.eql(target, emulator.size())) return;
    if (@as(usize, target.rows) * target.columns > Screen.cells_max) return error.TooLarge;
    var primary: Grid = try .init(emulator.gpa, target);
    errdefer primary.deinit(emulator.gpa);
    var alternate: Grid = try .init(emulator.gpa, target);

    emulator.movePrimary(&primary);
    emulator.copyRows(&alternate, 1, 0, 0);
    for (&emulator.grids) |*grid| grid.deinit(emulator.gpa);
    emulator.grids = .{ primary, alternate };
    emulator.row = @min(emulator.row, target.rows - 1);
    emulator.column = @min(emulator.column, target.columns - 1);
    for (&emulator.saved) |*saved| {
        saved.row = @min(saved.row, target.rows - 1);
        saved.column = @min(saved.column, target.columns - 1);
    }
    emulator.top = 0;
    emulator.bottom = target.rows - 1;
    emulator.wrap_pending = false;
}

/// Copies the usual screen to a grid of a new size, and moves rows to and from the
/// history.
fn movePrimary(
    /// The terminal, with its old grids.
    emulator: *Emulator,
    /// The empty grid of the new size.
    target: *Grid,
) void {
    const old_rows = emulator.grids[0].size.rows;
    const new_rows = target.size.rows;
    const old_row = if (emulator.active == 0) emulator.row else emulator.saved[0].row;
    var shift: i32 = 0;
    if (old_row >= new_rows) {
        const drop = old_row - new_rows + 1;
        for (0..drop) |index| emulator.history.push(emulator.gpa, emulator.grids[0].row(index));
        emulator.pushed +|= drop;
        emulator.copyRows(target, 0, drop, 0);
        shift = -@as(i32, drop);
    } else {
        const taken = @min(new_rows -| old_rows, emulator.history.len);
        for (0..taken) |index| {
            const saved_row = emulator.history.pop().?; // `taken` is at most the length.
            defer emulator.gpa.free(saved_row);
            const into = target.row(taken - 1 - index);
            const len = @min(saved_row.len, into.len);
            @memcpy(into[0..len], saved_row[0..len]);
            // A wide character that the edge cut goes away.
            if (len > 0 and len < saved_row.len and saved_row[len].shape.width == 0) into[len - 1] = .empty;
        }
        emulator.copyRows(target, 0, 0, taken);
        shift = @intCast(taken);
    }
    const moved: u16 = @intCast(std.math.clamp(@as(i32, old_row) + shift, 0, new_rows - 1));
    if (emulator.active == 0) emulator.row = moved else emulator.saved[0].row = moved;
}

/// Copies the rows of one grid to a grid of another size.
fn copyRows(
    /// The terminal, with its old grids.
    emulator: *Emulator,
    /// The new grid.
    target: *Grid,
    /// The old grid.
    source: u1,
    /// The first old row.
    from: usize,
    /// The first new row.
    to: usize,
) void {
    const old = &emulator.grids[source];
    const rows = @min(old.size.rows - from, target.size.rows - to);
    for (0..rows) |index| {
        const source_row = old.row(from + index);
        const into = target.row(to + index);
        const len = @min(source_row.len, into.len);
        @memcpy(into[0..len], source_row[0..len]);
        // A wide character that the edge cut goes away.
        if (len < source_row.len and source_row[len].shape.width == 0) into[len - 1] = .empty;
    }
}

/// Puts one character at the cursor.
fn print(
    /// The terminal.
    emulator: *Emulator,
    /// A code point that is not a control character.
    code: u21,
) void {
    const shown = emulator.mapCharset(code);
    var buffer: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(shown, &buffer) catch return;
    const bytes = buffer[0..len];
    if (shown >= 0x80 and emulator.joinPrevious(bytes)) return;

    const width: u16 = @min(glyph_module.next(bytes).width, emulator.size().columns);
    // A mark with no character before it has no place.
    if (width == 0) return;
    emulator.makeRoom(width);
    const grid = &emulator.grids[emulator.active];
    if (emulator.modes.insert) grid.insertCells(emulator.row, emulator.column, width, emulator.blank());
    const cells = grid.row(emulator.row);
    Grid.splitWide(cells, emulator.column);
    Grid.splitWide(cells, emulator.column + width);
    cells[emulator.column] = .init(bytes, @intCast(width), emulator.pen);
    if (width == 2) cells[emulator.column + 1] = .init("", 0, emulator.pen);
    emulator.last = code;
    const end = emulator.column + width;
    emulator.wrap_pending = end >= emulator.size().columns;
    emulator.column = @min(end, emulator.size().columns - 1);
}

/// Goes to the next line when a character of `width` cells does not fit.
fn makeRoom(
    /// The terminal.
    emulator: *Emulator,
    /// 1 or 2, and not more than the columns.
    width: u16,
) void {
    const columns = emulator.size().columns;
    const is_full = emulator.wrap_pending or emulator.column + width > columns;
    emulator.wrap_pending = false;
    if (!is_full) return;
    if (emulator.modes.wrap) {
        emulator.column = 0;
        emulator.lineFeed();
    } else {
        emulator.column = columns - width;
    }
}

/// Adds a code point to the character before the cursor, when the two are one
/// character, such as a letter and its accent.
///
/// Returns `true` when it did.
fn joinPrevious(
    /// The terminal.
    emulator: *Emulator,
    /// The UTF-8 of the code point.
    bytes: []const u8,
) bool {
    const cells = emulator.grids[emulator.active].row(emulator.row);
    var column: usize = if (emulator.wrap_pending) emulator.column + 1 else emulator.column;
    if (column == 0) return false;
    column -= 1;
    if (cells[column].shape.width == 0 and column > 0) column -= 1;

    const cell = &cells[column];
    const old_len: usize = cell.shape.len;
    var joined: [cell_module.text_len_max + 4]u8 = undefined;
    @memcpy(joined[0..old_len], cell.bytes());
    @memcpy(joined[old_len..][0..bytes.len], bytes);
    const total = old_len + bytes.len;
    const glyph = glyph_module.next(joined[0..total]);
    if (glyph.len != total or cell.isSpace()) return false;
    // A character that grew past the room keeps its first code points.
    if (total > cell_module.text_len_max) return true;
    @memcpy(cell.text[0..total], joined[0..total]);
    cell.shape.len = @intCast(total);
    if (glyph.width == 2 and cell.shape.width == 1 and column + 1 < cells.len) {
        cell.shape.width = 2;
        Grid.splitWide(cells, column + 2);
        cells[column + 1] = .init("", 0, emulator.pen);
        const end = column + 2;
        emulator.wrap_pending = end >= cells.len;
        emulator.column = @intCast(@min(end, cells.len - 1));
    }

    return true;
}

/// Gives the character that a byte means in the set that is in use.
fn mapCharset(
    /// The terminal.
    emulator: *const Emulator,
    /// The code point of the byte.
    code: u21,
) u21 {
    if (emulator.charsets[emulator.shift] == .ascii or code < 0x60 or code > 0x7e) return code;
    const graphics = [_]u21{
        0x25c6, 0x2592, 0x2409, 0x240c, 0x240d, 0x240a, 0x00b0, 0x00b1, 0x2424, 0x240b, 0x2518,
        0x2510, 0x250c, 0x2514, 0x253c, 0x23ba, 0x23bb, 0x2500, 0x23bc, 0x23bd, 0x251c, 0x2524,
        0x2534, 0x252c, 0x2502, 0x2264, 0x2265, 0x03c0, 0x2260, 0x00a3, 0x00b7,
    };

    return graphics[code - 0x60];
}

/// Gives the cell that an erase puts down: a space with the background of the pen.
///
/// ```zig
/// grid.erase(0, 0, columns, emulator.blank());
/// ```
///
/// Returns the cell.
pub fn blank(
    /// The terminal.
    emulator: *const Emulator,
) Cell {
    return .init(" ", 1, .{ .background = emulator.pen.background });
}

/// Moves the cursor down one row, and scrolls at the bottom of the region.
///
/// ```zig
/// emulator.lineFeed();
/// ```
pub fn lineFeed(
    /// The terminal.
    emulator: *Emulator,
) void {
    emulator.wrap_pending = false;
    if (emulator.row == emulator.bottom) return emulator.scrollUp(1);
    if (emulator.row + 1 < emulator.size().rows) emulator.row += 1;
}

/// Moves the rows of the scroll region up. Rows that leave the top of the usual
/// screen go into the history.
///
/// ```zig
/// emulator.scrollUp(1);
/// ```
pub fn scrollUp(
    /// The terminal.
    emulator: *Emulator,
    /// The number of rows. It is cut to the region.
    count: usize,
) void {
    const grid = &emulator.grids[emulator.active];
    const moved = @min(count, emulator.bottom - emulator.top + 1);
    if (emulator.active == 0 and emulator.top == 0) {
        for (0..moved) |index| emulator.history.push(emulator.gpa, grid.row(index));
        emulator.pushed +|= moved;
    }
    grid.scrollUp(emulator.top, emulator.bottom, moved, emulator.blank());
}

/// Gives the number of rows above the screen that can show. The alternate screen
/// has none.
///
/// ```zig
/// const most = emulator.historyLen();
/// ```
///
/// Returns the number of rows.
pub fn historyLen(
    /// The terminal.
    emulator: *const Emulator,
) usize {
    return if (emulator.active == 0) emulator.history.len else 0;
}

/// Gives the cells of a row that a view shows.
///
/// ```zig
/// // The top row of a view that is 3 rows above the screen.
/// const cells = emulator.line(3, 0);
/// ```
///
/// Returns the row. A row of the history can be shorter or longer than the
/// screen. It stays valid until the next `feed` or `resize`.
pub fn line(
    /// The terminal.
    emulator: *const Emulator,
    /// The number of rows that the view is above the screen. It is cut to
    /// `historyLen`.
    back: usize,
    /// The row of the view, from 0. It must be below the rows of the screen.
    row: usize,
) []const Cell {
    const len = emulator.historyLen();
    const first = len - @min(back, len);
    const index = first + row;
    if (index < len) return emulator.history.get(index);

    return emulator.grids[emulator.active].row(index - len);
}

/// Gives the place of the cursor.
///
/// ```zig
/// if (emulator.cursor()) |position| screen.cursor = position;
/// ```
///
/// Returns `null` when the program hides the cursor.
pub fn cursor(
    /// The terminal.
    emulator: *const Emulator,
) ?Position {
    if (!emulator.modes.cursor_visible) return null;

    return .{ .row = emulator.row, .column = emulator.column };
}

/// Gives the title that the program set, such as the folder of a shell.
///
/// ```zig
/// area.print(emulator.title(), .{ .bold = true });
/// ```
///
/// Returns text with no control characters, or `""`.
pub fn title(
    /// The terminal.
    emulator: *const Emulator,
) []const u8 {
    return emulator.title_buffer[0..emulator.title_len];
}

/// Gives the answers to the questions of the program, such as the place of the
/// cursor. Write them to its input after each `feed`.
///
/// ```zig
/// emulator.feed("\x1b[6n");
/// try input.writeAll(emulator.takeReplies()); // "\x1b[1;1R"
/// ```
///
/// Returns the bytes, which stay valid until the next `feed`. The emulator then
/// has none.
pub fn takeReplies(
    /// The terminal.
    emulator: *Emulator,
) []const u8 {
    const len = emulator.replies_len;
    emulator.replies_len = 0;

    return emulator.replies[0..len];
}

/// Writes the screen as plain lines, with no spaces at the end of a line. Use it
/// for tests and logs.
///
/// ```zig
/// try emulator.writeText(&out.writer);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeText(
    /// The terminal.
    emulator: *const Emulator,
    /// Gets the lines. Each one ends in a new line.
    out: *Io.Writer,
) Io.Writer.Error!void {
    for (0..emulator.size().rows) |row| {
        const cells = emulator.grids[emulator.active].row(row);
        var end = cells.len;
        while (end > 0 and cells[end - 1].isSpace()) end -= 1;
        for (cells[0..end]) |*cell| try out.writeAll(cell.bytes());
        try out.writeByte('\n');
    }
}

/// Writes the bytes that a key sends to the program, with the modes that the
/// program set.
///
/// ```zig
/// try emulator.writeKey(&input, .up); // "\x1b[A"
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeKey(
    /// The terminal.
    emulator: *const Emulator,
    /// Gets the bytes.
    out: *Io.Writer,
    /// The key.
    key: input_parser.Key,
) Io.Writer.Error!void {
    try encode.key(out, emulator.modes, key);
}

/// Writes pasted text, with marks when the program asks for them. It removes the
/// `ESC` bytes, so that text cannot end the paste.
///
/// ```zig
/// try emulator.writePaste(&input, "ls -l\n");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writePaste(
    /// The terminal.
    emulator: *const Emulator,
    /// Gets the bytes.
    out: *Io.Writer,
    /// Any bytes.
    text: []const u8,
) Io.Writer.Error!void {
    try encode.paste(out, emulator.modes, text);
}

/// Writes what a mouse did, if the program asks for it.
///
/// ```zig
/// const sent = try emulator.writeMouse(&input, mouse);
/// ```
///
/// Returns `false` when the program does not want this event.
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeMouse(
    /// The terminal.
    emulator: *const Emulator,
    /// Gets the bytes.
    out: *Io.Writer,
    /// The event, with a position from the top left of the screen of the program.
    mouse: input_parser.Mouse,
) Io.Writer.Error!bool {
    return encode.mouse(out, emulator.modes, mouse);
}

/// Writes the news that the panel got or lost the focus, if the program asks for
/// it.
///
/// ```zig
/// try emulator.writeFocus(&input, true);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeFocus(
    /// The terminal.
    emulator: *const Emulator,
    /// Gets the bytes.
    out: *Io.Writer,
    /// `true` when the panel has the focus.
    has_focus: bool,
) Io.Writer.Error!void {
    if (emulator.modes.focus_events) try out.writeAll(if (has_focus) "\x1b[I" else "\x1b[O");
}
