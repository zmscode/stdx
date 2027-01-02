//! Text from outside the program: safe to show, and cut to a width.

const std = @import("std");
const Io = std.Io;
const Canvas = @import("../canvas.zig").Canvas;
const terminal_module = @import("../../terminal.zig");
const glyph_module = @import("../../screen/glyph.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context const name: []const u8 = "report.zig";
// docs:context const path: []const u8 = "src/report.zig";
// docs:context const Canvas = @import("../canvas.zig").Canvas;
// docs:context var canvas: Canvas = undefined;

/// The longest text that a widget shows on one line, in bytes.
pub const line_len_max = 1024;

/// Which part of a text that is too long goes away.
///
/// ```zig
/// const cut: draw.Cut = .start; // …src/report.zig
/// ```
pub const Cut = enum {
    /// The start goes, and the end stays.
    start,
    /// The middle goes, and both ends stay.
    middle,
    /// The end goes, and the start stays.
    end,
};

/// How `truncate` cuts.
///
/// ```zig
/// const options: draw.TruncateOptions = .{ .cut = .middle, .mark = ".." };
/// ```
pub const TruncateOptions = struct {
    /// The part that goes.
    cut: Cut = .end,
    /// What shows where text went. Use `..` for ASCII only.
    mark: []const u8 = "…",
};

/// One character of a text, as it is safe to show.
const Piece = struct {
    /// What to write.
    bytes: []const u8,
    /// The bytes of the text that it replaces.
    len: usize,
    /// The number of cells.
    width: usize,
};

/// Reads the character at the start of `text`, which is not empty. A control
/// character and a byte that is not UTF-8 become `?`.
fn nextPiece(
    /// UTF-8, which is not empty.
    text: []const u8,
) Piece {
    const unsafe: Piece = .{ .bytes = "?", .len = 1, .width = 1 };
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return unsafe;
    if (len > text.len) return unsafe;
    const code = std.unicode.utf8Decode(text[0..len]) catch return unsafe;
    // The controls of ASCII and of Latin-1.
    if (code < 0x20 or (code >= 0x7f and code < 0xa0)) return .{ .bytes = "?", .len = len, .width = 1 };
    const glyph = glyph_module.next(text);

    return .{ .bytes = glyph.bytes, .len = glyph.len, .width = glyph.width };
}

/// Writes `text` with each control character as `?`, so that a name from a file
/// cannot move the cursor or send a code. A byte that is not UTF-8 is also `?`.
///
/// ```zig
/// try stdx.Io.Terminal.writeSafe(writer, name);
/// ```
///
/// Errors: those of the writer.
pub fn writeSafe(
    /// Gets the text.
    writer: *Io.Writer,
    /// Any bytes.
    text: []const u8,
) Io.Writer.Error!void {
    var index: usize = 0;
    while (index < text.len) {
        const piece = nextPiece(text[index..]);
        try writer.writeAll(piece.bytes);
        index += piece.len;
    }
}

/// Gives the number of cells of `text` as `writeSafe` shows it.
///
/// ```zig
/// const cells = safeWidth("report.zig"); // 10
/// ```
pub fn safeWidth(
    /// Any bytes.
    text: []const u8,
) usize {
    var index: usize = 0;
    var width: usize = 0;
    while (index < text.len) {
        const piece = nextPiece(text[index..]);
        width += piece.width;
        index += piece.len;
    }

    return width;
}

/// A buffer that takes whole characters, and stops at the first one with no room.
const Output = struct {
    /// Where the characters go.
    buffer: []u8,
    /// The bytes in use.
    len: usize = 0,
    /// `true` after a character had no room.
    is_full: bool = false,

    /// Takes one character.
    fn add(
        /// The output.
        output: *Output,
        /// A whole character.
        bytes: []const u8,
    ) void {
        if (output.is_full or bytes.len > output.buffer.len - output.len) {
            output.is_full = true;
            return;
        }
        @memcpy(output.buffer[output.len..][0..bytes.len], bytes);
        output.len += bytes.len;
    }
};

/// Takes the characters of `text` that start in the cells from `from` and end at
/// or before `to`.
fn addCells(
    /// Gets the characters.
    output: *Output,
    /// Any bytes.
    text: []const u8,
    /// The first cell.
    from: usize,
    /// The cell after the last one.
    to: usize,
) void {
    var index: usize = 0;
    var cell: usize = 0;
    while (index < text.len) {
        const piece = nextPiece(text[index..]);
        index += piece.len;
        if (cell >= from and cell + piece.width <= to) output.add(piece.bytes);
        cell += piece.width;
        if (cell > to) break;
    }
}

/// Cuts `text` to `width` cells, and marks the cut. It never cuts inside a wide or
/// a joined character, and the result is as safe to show as that of `writeSafe`.
///
/// ```zig
/// var buffer: [256]u8 = undefined;
/// const short = stdx.Io.Terminal.draw.truncate(&buffer, path, 40, .{ .cut = .start });
/// ```
///
/// Returns the text, in `buffer`. A buffer that is too small cuts it more. With a
/// `width` smaller than the mark, it has no mark.
pub fn truncate(
    /// Holds the result. It must not share memory with `text`.
    buffer: []u8,
    /// Any bytes, on one line.
    text: []const u8,
    /// The most cells.
    width: usize,
    /// The part that goes, and the mark.
    options: TruncateOptions,
) []const u8 {
    var output: Output = .{ .buffer = buffer };
    const total = safeWidth(text);
    const mark_width = safeWidth(options.mark);
    if (total <= width or mark_width > width) {
        addCells(&output, text, 0, width);
        return buffer[0..output.len];
    }
    const room = width - mark_width;
    const head = switch (options.cut) {
        .start => 0,
        .middle => room / 2,
        .end => room,
    };
    addCells(&output, text, 0, head);
    output.add(options.mark);
    addCells(&output, text, total - (room - head), total);

    return buffer[0..output.len];
}

/// Writes `text` on a canvas, safe and cut to `width` cells.
///
/// Returns the cells that it used.
///
/// Errors: those of `writeStyled`.
///
/// ```zig
/// // Keep the end of a long path, in 20 cells.
/// const used = try writeCut(&canvas, path, 20, .{ .dim = true }, .{ .cut = .start });
/// ```
pub fn writeCut(
    /// Gets the text.
    canvas: *Canvas,
    /// Any bytes, on one line.
    text: []const u8,
    /// The most cells.
    width: usize,
    /// How it looks.
    style: Style,
    /// The part that goes, and the mark.
    options: TruncateOptions,
) Error!usize {
    var buffer: [line_len_max]u8 = undefined;
    const short = truncate(&buffer, text, width, options);
    if (short.len > 0) try canvas.text(short, style);

    return safeWidth(short);
}
