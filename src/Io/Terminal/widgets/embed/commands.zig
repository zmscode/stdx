//! What the escape codes of a program do to an `Emulator`.
//!
//! ```zig
//! commands.control(&emulator, '\n');
//! ```

const std = @import("std");
const Emulator = @import("Emulator.zig");
const Parser = @import("parser.zig");
const sgr = @import("sgr.zig");
const safe_glyph = @import("../../screen/glyph.zig");

// docs:context const commands = @import("commands.zig");
// docs:context var emulator: @import("Emulator.zig") = undefined;
// docs:context var parsed: @import("parser.zig").Csi = undefined;

/// Does a control byte.
///
/// ```zig
/// control(&emulator, '\r');
/// ```
pub fn control(
    /// The terminal.
    emulator: *Emulator,
    /// A byte below `0x20`.
    byte: u8,
) void {
    switch (byte) {
        0x07 => emulator.bell = true,
        0x08 => {
            emulator.column -|= 1;
            emulator.wrap_pending = false;
        },
        '\t' => tab(emulator, 1),
        '\n', 0x0b, 0x0c => {
            if (emulator.modes.new_line) emulator.column = 0;
            emulator.lineFeed();
        },
        '\r' => {
            emulator.column = 0;
            emulator.wrap_pending = false;
        },
        0x0e => emulator.shift = 1,
        0x0f => emulator.shift = 0,
        else => {},
    }
}

/// Does a code of `ESC` and one final byte.
///
/// ```zig
/// escape(&emulator, 0, '7'); // Keeps the cursor.
/// ```
pub fn escape(
    /// The terminal.
    emulator: *Emulator,
    /// The byte between, or 0.
    intermediate: u8,
    /// The byte that names the code.
    final: u8,
) void {
    switch (intermediate) {
        '(' => emulator.charsets[0] = if (final == '0') .graphics else .ascii,
        ')' => emulator.charsets[1] = if (final == '0') .graphics else .ascii,
        '#' => if (final == '8') fillAlignment(emulator),
        0 => switch (final) {
            '7' => save(emulator),
            '8' => restore(emulator),
            'D' => emulator.lineFeed(),
            'E' => {
                emulator.column = 0;
                emulator.lineFeed();
            },
            'H' => emulator.tabs.set(emulator.column),
            'M' => reverseIndex(emulator),
            'c' => emulator.reset(),
            else => {},
        },
        else => {},
    }
}

/// Fills the screen with `E`, as `ESC # 8` asks.
fn fillAlignment(
    /// The terminal.
    emulator: *Emulator,
) void {
    const grid = &emulator.grids[emulator.active];
    @memset(grid.cells, .init("E", 1, .{}));
    moveTo(emulator, 0, 0);
}

/// Moves up one row, and scrolls down at the top of the region.
fn reverseIndex(
    /// The terminal.
    emulator: *Emulator,
) void {
    emulator.wrap_pending = false;
    if (emulator.row != emulator.top) {
        emulator.row -|= 1;
        return;
    }
    const grid = &emulator.grids[emulator.active];
    grid.scrollDown(emulator.top, emulator.bottom, 1, emulator.blank());
}

/// Keeps the cursor, the pen and the character sets.
fn save(
    /// The terminal.
    emulator: *Emulator,
) void {
    emulator.saved[emulator.active] = .{
        .row = emulator.row,
        .column = emulator.column,
        .pen = emulator.pen,
        .charsets = emulator.charsets,
        .shift = emulator.shift,
        .origin = emulator.modes.origin,
    };
}

/// Puts back what `save` kept.
fn restore(
    /// The terminal.
    emulator: *Emulator,
) void {
    const saved = emulator.saved[emulator.active];
    emulator.row = saved.row;
    emulator.column = saved.column;
    emulator.pen = saved.pen;
    emulator.charsets = saved.charsets;
    emulator.shift = saved.shift;
    emulator.modes.origin = saved.origin;
    emulator.wrap_pending = false;
}

/// Puts the cursor at a place, inside the screen. With the origin mode, the place
/// counts from the scroll region.
fn moveTo(
    /// The terminal.
    emulator: *Emulator,
    /// The row, from 0.
    row: u32,
    /// The column, from 0.
    column: u32,
) void {
    const size = emulator.size();
    const first: u32 = if (emulator.modes.origin) emulator.top else 0;
    const last: u32 = if (emulator.modes.origin) emulator.bottom else size.rows - 1;
    emulator.row = @intCast(@min(first +| row, last));
    emulator.column = @intCast(@min(column, size.columns - 1));
    emulator.wrap_pending = false;
}

/// Moves the cursor up or down. A move that starts in the scroll region stays in it.
fn moveVertical(
    /// The terminal.
    emulator: *Emulator,
    /// The number of rows. A negative number goes up.
    rows: i32,
) void {
    const row: i32 = emulator.row;
    const first: i32 = if (row >= emulator.top) emulator.top else 0;
    const last: i32 = if (row <= emulator.bottom) emulator.bottom else emulator.size().rows - 1;
    emulator.row = @intCast(std.math.clamp(row + rows, first, last));
    emulator.wrap_pending = false;
}

/// Goes to a tab stop after the cursor.
fn tab(
    /// The terminal.
    emulator: *Emulator,
    /// The number of stops.
    count: u16,
) void {
    const last = emulator.size().columns - 1;
    for (0..@min(count, last)) |_| {
        var column = emulator.column;
        while (column < last) {
            column += 1;
            if (emulator.tabs.isSet(column)) break;
        }
        emulator.column = column;
    }
    emulator.wrap_pending = false;
}

/// Goes to a tab stop before the cursor.
fn backTab(
    /// The terminal.
    emulator: *Emulator,
    /// The number of stops.
    count: u16,
) void {
    for (0..@min(count, emulator.column)) |_| {
        var column = emulator.column;
        while (column > 0) {
            column -= 1;
            if (emulator.tabs.isSet(column)) break;
        }
        emulator.column = column;
    }
    emulator.wrap_pending = false;
}

/// Does a control sequence.
///
/// ```zig
/// csi(&emulator, &parsed);
/// ```
pub fn csi(
    /// The terminal.
    emulator: *Emulator,
    /// The sequence.
    code: *const Parser.Csi,
) void {
    if (code.private != 0 or code.intermediate != 0) return special(emulator, code);
    const count = code.params.get(0, 1);
    switch (code.final) {
        'A' => moveVertical(emulator, -@as(i32, count)),
        'B', 'e' => moveVertical(emulator, count),
        'C', 'a' => setColumn(emulator, @as(u32, emulator.column) + count),
        'D' => setColumn(emulator, emulator.column -| count),
        'E' => {
            moveVertical(emulator, count);
            emulator.column = 0;
        },
        'F' => {
            moveVertical(emulator, -@as(i32, count));
            emulator.column = 0;
        },
        'G', '`' => setColumn(emulator, count - 1),
        'H', 'f' => moveTo(emulator, count - 1, code.params.get(1, 1) - 1),
        'd' => moveTo(emulator, count - 1, emulator.column),
        'I' => tab(emulator, count),
        'Z' => backTab(emulator, count),
        'm' => sgr.apply(&emulator.pen, &code.params),
        'h', 'l' => setAnsiModes(emulator, code),
        else => edit(emulator, code),
    }
}

/// Puts the cursor in a column, inside the screen.
fn setColumn(
    /// The terminal.
    emulator: *Emulator,
    /// The column, from 0.
    column: u32,
) void {
    emulator.column = @intCast(@min(column, emulator.size().columns - 1));
    emulator.wrap_pending = false;
}

/// Does the sequences that change cells, rows or the settings of the screen.
fn edit(
    /// The terminal.
    emulator: *Emulator,
    /// The sequence, with no private byte.
    code: *const Parser.Csi,
) void {
    const count = code.params.get(0, 1);
    const grid = &emulator.grids[emulator.active];
    switch (code.final) {
        'J' => eraseScreen(emulator, code.params.get(0, 0)),
        'K' => eraseLine(emulator, code.params.get(0, 0)),
        'X' => grid.erase(emulator.row, emulator.column, @as(usize, emulator.column) + count, emulator.blank()),
        '@' => grid.insertCells(emulator.row, emulator.column, count, emulator.blank()),
        'P' => grid.deleteCells(emulator.row, emulator.column, count, emulator.blank()),
        'L', 'M' => editRows(emulator, code.final, count),
        'S' => emulator.scrollUp(count),
        'T' => grid.scrollDown(emulator.top, emulator.bottom, count, emulator.blank()),
        'b' => repeat(emulator, count),
        'g' => {
            if (code.params.get(0, 0) == 3) emulator.tabs = .empty;
            if (code.params.get(0, 0) == 0) emulator.tabs.unset(emulator.column);
        },
        'r' => setRegion(emulator, code.params.get(0, 1), code.params.get(1, emulator.size().rows)),
        's' => save(emulator),
        'u' => restore(emulator),
        'n' => report(emulator, code.params.get(0, 0)),
        'c' => if (code.params.get(0, 0) == 0) reply(emulator, "\x1b[?62;22c", .{}),
        else => {},
    }
}

/// Inserts or deletes rows at the cursor, in the scroll region.
fn editRows(
    /// The terminal.
    emulator: *Emulator,
    /// `L` to insert and `M` to delete.
    final: u8,
    /// The number of rows.
    count: u16,
) void {
    if (emulator.row < emulator.top or emulator.row > emulator.bottom) return;
    const grid = &emulator.grids[emulator.active];
    if (final == 'L') {
        grid.scrollDown(emulator.row, emulator.bottom, count, emulator.blank());
    } else {
        grid.scrollUp(emulator.row, emulator.bottom, count, emulator.blank());
    }
    emulator.column = 0;
    emulator.wrap_pending = false;
}

/// Writes the last character again.
fn repeat(
    /// The terminal.
    emulator: *Emulator,
    /// The number of times. It is cut to the cells of the screen.
    count: u16,
) void {
    if (emulator.last == 0) return;
    var buffer: [4]u8 = undefined;
    const len = std.unicode.utf8Encode(emulator.last, &buffer) catch return;
    const cells = @as(usize, emulator.size().rows) * emulator.size().columns;
    for (0..@min(count, cells)) |_| emulator.feed(buffer[0..len]);
}

/// Erases a part of the screen.
fn eraseScreen(
    /// The terminal.
    emulator: *Emulator,
    /// 0 from the cursor, 1 to the cursor, 2 all, 3 also the history.
    part: u16,
) void {
    const grid = &emulator.grids[emulator.active];
    const rows = grid.size.rows;
    const columns = grid.size.columns;
    const blank = emulator.blank();
    emulator.wrap_pending = false;
    switch (part) {
        0 => {
            grid.erase(emulator.row, emulator.column, columns, blank);
            for (emulator.row + 1..rows) |row| grid.erase(row, 0, columns, blank);
        },
        1 => {
            for (0..emulator.row) |row| grid.erase(row, 0, columns, blank);
            grid.erase(emulator.row, 0, @as(usize, emulator.column) + 1, blank);
        },
        2 => @memset(grid.cells, blank),
        3 => emulator.history.clear(emulator.gpa),
        else => {},
    }
}

/// Erases a part of the row of the cursor.
fn eraseLine(
    /// The terminal.
    emulator: *Emulator,
    /// 0 from the cursor, 1 to the cursor, 2 all.
    part: u16,
) void {
    const grid = &emulator.grids[emulator.active];
    const columns = grid.size.columns;
    const from: usize = if (part == 0) emulator.column else 0;
    const to: usize = if (part == 1) @as(usize, emulator.column) + 1 else columns;
    emulator.wrap_pending = false;
    if (part <= 2) grid.erase(emulator.row, from, to, emulator.blank());
}

/// Sets the scroll region, and moves the cursor to the top.
fn setRegion(
    /// The terminal.
    emulator: *Emulator,
    /// The first row, from 1.
    first: u16,
    /// The last row, from 1.
    last: u16,
) void {
    const bottom = @min(last, emulator.size().rows);
    if (first >= bottom) return;
    emulator.top = first - 1;
    emulator.bottom = bottom - 1;
    moveTo(emulator, 0, 0);
}

/// Answers a question about the state of the terminal.
fn report(
    /// The terminal.
    emulator: *Emulator,
    /// 5 for the health and 6 for the place of the cursor.
    question: u16,
) void {
    if (question == 5) reply(emulator, "\x1b[0n", .{});
    if (question != 6) return;
    const first: u16 = if (emulator.modes.origin) emulator.top else 0;
    reply(emulator, "\x1b[{d};{d}R", .{ emulator.row -| first + 1, emulator.column + 1 });
}

/// Adds an answer to the program. An answer with no room is lost.
fn reply(
    /// The terminal.
    emulator: *Emulator,
    /// The format of the answer.
    comptime format: []const u8,
    /// The values.
    args: anytype,
) void {
    const room = emulator.replies[emulator.replies_len..];
    const text = std.fmt.bufPrint(room, format, args) catch return;
    emulator.replies_len += @intCast(text.len);
}

/// Does a sequence with a private or an intermediate byte.
fn special(
    /// The terminal.
    emulator: *Emulator,
    /// The sequence.
    code: *const Parser.Csi,
) void {
    if (code.private == '?' and code.intermediate == 0) {
        if (code.final != 'h' and code.final != 'l') return;
        for (0..@max(code.params.len, 1)) |index| {
            setPrivateMode(emulator, code.params.get(index, 0), code.final == 'h');
        }
        return;
    }
    // The second answer about the kind of the terminal.
    if (code.private == '>' and code.final == 'c') reply(emulator, "\x1b[>1;10;0c", .{});
    // A soft reset.
    if (code.intermediate == '!' and code.final == 'p') {
        emulator.pen = .{};
        emulator.top = 0;
        emulator.bottom = emulator.size().rows - 1;
        emulator.modes.origin = false;
        emulator.modes.insert = false;
        emulator.modes.cursor_visible = true;
        emulator.modes.application_cursor = false;
    }
}

/// Turns the ANSI modes on or off: insert and new line.
fn setAnsiModes(
    /// The terminal.
    emulator: *Emulator,
    /// A sequence that ends in `h` or `l`.
    code: *const Parser.Csi,
) void {
    for (0..code.params.len) |index| {
        switch (code.params.values[index]) {
            4 => emulator.modes.insert = code.final == 'h',
            20 => emulator.modes.new_line = code.final == 'h',
            else => {},
        }
    }
}

/// Turns one DEC mode on or off.
fn setPrivateMode(
    /// The terminal.
    emulator: *Emulator,
    /// The number of the mode.
    mode: u16,
    /// `true` to turn it on.
    on: bool,
) void {
    const modes = &emulator.modes;
    switch (mode) {
        1 => modes.application_cursor = on,
        6 => {
            modes.origin = on;
            moveTo(emulator, 0, 0);
        },
        7 => modes.wrap = on,
        25 => modes.cursor_visible = on,
        9, 1000 => modes.mouse = if (on) .buttons else .off,
        1002 => modes.mouse = if (on) .drags else .off,
        1003 => modes.mouse = if (on) .moves else .off,
        1004 => modes.focus_events = on,
        1006 => modes.sgr_mouse = on,
        47, 1047 => setAlternate(emulator, on),
        1048 => if (on) save(emulator) else restore(emulator),
        1049 => {
            if (on) save(emulator);
            setAlternate(emulator, on);
            if (!on) restore(emulator);
        },
        2004 => modes.bracketed_paste = on,
        else => {},
    }
}

/// Changes between the usual screen and the alternate one, which starts empty.
fn setAlternate(
    /// The terminal.
    emulator: *Emulator,
    /// `true` for the alternate screen.
    on: bool,
) void {
    const target: u1 = @intFromBool(on);
    if (emulator.active == target) return;
    emulator.active = target;
    if (on) @memset(emulator.grids[1].cells, .empty);
    emulator.top = 0;
    emulator.bottom = emulator.size().rows - 1;
    emulator.wrap_pending = false;
}

/// Does an operating system command. Only the title has an effect: the others,
/// such as the clipboard and links, do nothing.
///
/// ```zig
/// osc(&emulator, "2;build");
/// ```
pub fn osc(
    /// The terminal.
    emulator: *Emulator,
    /// The text of the command.
    text: []const u8,
) void {
    const split = std.mem.findScalar(u8, text, ';') orelse return;
    const kind = text[0..split];
    if (!std.mem.eql(u8, kind, "0") and !std.mem.eql(u8, kind, "2")) return;

    var rest = text[split + 1 ..];
    var len: usize = 0;
    // Each turn reads at least one byte, and writes only safe characters.
    while (rest.len > 0) {
        const glyph = safe_glyph.next(rest);
        rest = rest[glyph.len..];
        if (len + glyph.bytes.len > emulator.title_buffer.len) break;
        @memcpy(emulator.title_buffer[len..][0..glyph.bytes.len], glyph.bytes);
        len += glyph.bytes.len;
    }
    emulator.title_len = @intCast(len);
}
