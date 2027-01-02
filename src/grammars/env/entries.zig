//! The variables of a `.env` text, one at a time.

const std = @import("std");
const Allocator = std.mem.Allocator;
const syntax = @import("../../syntax/syntax.zig");

/// Why a `.env` text cannot be read.
pub const SyntaxError = Allocator.Error || error{
    /// A name does not start with a letter or `_`, or has another byte than a
    /// letter, a digit or `_`.
    InvalidName,
    /// A line has a name and no `=`.
    MissingEquals,
    /// The text ends inside quotes.
    UnterminatedQuote,
    /// Text that is not a comment follows the last quote of a value.
    TrailingText,
};

/// One variable of a `.env` text.
///
/// ```zig
/// while (try entries.next(gpa)) |entry| {
///     std.log.info("line {d}: {s}", .{ entry.line, entry.name });
/// }
/// ```
pub const Entry = struct {
    /// The name. It is a part of the text of the file.
    name: []const u8,
    /// The value, without quotes and escapes. It is valid until the next call of
    /// `Entries.next`.
    value: []const u8,
    /// The line on which the variable starts. The first line is 1.
    line: usize,
};

/// The mark that some programs put at the start of a UTF-8 file.
const byte_order_mark = "\xEF\xBB\xBF";

/// The bytes that can be around a name and a value.
const blanks: syntax.ByteSet = .init(" \t");

/// The lines of a `.env` text, one variable at a time.
///
/// ```zig
/// var entries: stdx.grammars.env.Entries = .init(text);
/// defer entries.deinit(gpa);
/// while (try entries.next(gpa)) |entry| try names.append(gpa, entry.name);
/// ```
pub const Entries = struct {
    /// The place of the next byte in the text. The caller keeps the text.
    cursor: syntax.Cursor,
    /// Gets the place of an error, when it is not `null`.
    diagnostic: ?*syntax.Diagnostic = null,
    /// The line on which the last variable starts. A diagnostic gives the line of
    /// an error.
    line: usize = 0,
    /// The number of line ends that the cursor passed.
    line_ends: usize = 0,
    /// Holds a value with quotes.
    value: std.ArrayList(u8) = .empty,

    /// Starts at the first line.
    ///
    /// ```zig
    /// var entries: stdx.grammars.env.Entries = .init("PORT=80");
    /// ```
    ///
    /// Returns the iterator.
    pub fn init(
        /// The text of the file. The caller keeps it.
        text: []const u8,
    ) Entries {
        var cursor: syntax.Cursor = .{ .text = text };
        _ = cursor.eatText(byte_order_mark);

        return .{ .cursor = cursor };
    }

    /// Frees the memory of the last value.
    ///
    /// ```zig
    /// defer entries.deinit(gpa);
    /// ```
    pub fn deinit(
        /// The iterator.
        entries: *Entries,
        /// The allocator of `next`.
        gpa: Allocator,
    ) void {
        entries.value.deinit(gpa);
    }

    /// Reads the next variable. It skips empty lines and comments.
    ///
    /// ```zig
    /// const first = try entries.next(gpa);
    /// ```
    ///
    /// Returns the variable, or `null` at the end.
    ///
    /// Errors: those of `SyntaxError`. They also fill `diagnostic`, with a line and a
    /// column. Do not call it again after an error.
    pub fn next(
        /// The iterator.
        entries: *Entries,
        /// Holds a value with quotes.
        gpa: Allocator,
    ) SyntaxError!?Entry {
        const cursor = &entries.cursor;
        // Each turn reads one line or more.
        while (!cursor.isAtEnd()) {
            entries.line = entries.line_ends + 1;
            _ = cursor.takeWhile(blanks);
            if (cursor.peek() == '#' or entries.isAtLineEnd()) {
                entries.skipLine();
                continue;
            }
            const name = try entries.readName();
            const value = try entries.readValue(gpa);
            return .{ .name = name, .value = value, .line = entries.line };
        }
        return null;
    }

    /// Tells if the line has no more bytes but the `\r` of its end.
    fn isAtLineEnd(
        /// The iterator.
        entries: *const Entries,
    ) bool {
        const rest = entries.cursor.rest();
        for (rest) |byte| {
            if (byte == '\n') return true;
            if (byte != '\r') return false;
        }
        return true;
    }

    /// Reads the name of a variable, and the `=` after it.
    fn readName(
        /// The iterator, at the first byte of the line that is not blank.
        entries: *Entries,
    ) error{
        /// A line has a name and no `=`.
        MissingEquals,
        /// The name has a byte that a shell does not accept.
        InvalidName,
    }![]const u8 {
        const cursor = &entries.cursor;
        // `export` is a word of its own only before a blank.
        if (std.mem.startsWith(u8, cursor.rest(), "export ") or std.mem.startsWith(u8, cursor.rest(), "export\t")) {
            cursor.index += "export".len;
            _ = cursor.takeWhile(blanks);
        }

        const start = cursor.index;
        const head = cursor.takeUntil("=\n");
        const name = std.mem.trimEnd(u8, head, " \t");
        if (!cursor.eat('=')) {
            const end = start + std.mem.trimEnd(u8, head, "\r").len;
            return entries.fail(error.MissingEquals, end, "a `=`");
        }
        if (badByte(name)) |at| {
            return entries.fail(error.InvalidName, start + at, "a letter, a digit or `_`");
        }

        return name;
    }

    /// Reads the value that starts at the cursor, and moves to the next line.
    fn readValue(
        /// The iterator, after the `=`.
        entries: *Entries,
        /// Holds a value with quotes.
        gpa: Allocator,
    ) SyntaxError![]const u8 {
        const cursor = &entries.cursor;
        const has_blank = cursor.takeWhile(blanks).len > 0;
        const first = cursor.peek();
        if (first != '"' and first != '\'') {
            const line = cursor.takeUntil("\n");
            entries.skipLine();
            return plainValue(std.mem.trimEnd(u8, line, "\r"), has_blank);
        }

        // A value with quotes can have more than one line.
        if (first == '"') try entries.readQuoted(gpa, '"') else try entries.readQuoted(gpa, '\'');

        _ = cursor.takeWhile(blanks);
        const at = cursor.index;
        const tail = std.mem.trimEnd(u8, cursor.takeUntil("\n"), "\r");
        if (tail.len > 0 and tail[0] != '#') {
            return entries.fail(error.TrailingText, at, "a comment or a line end");
        }
        entries.skipLine();
        return entries.value.items;
    }

    /// Reads a value in quotes into `value`.
    fn readQuoted(
        /// The iterator, at the opening quote.
        entries: *Entries,
        /// Holds the value.
        gpa: Allocator,
        /// The quote that ends the value: `"` or `'`.
        comptime quote: u8,
    ) SyntaxError!void {
        // Only double quotes have escapes.
        const stops = if (quote == '"') "\"\\\r\n" else "'\r\n";
        const cursor = &entries.cursor;
        const opening = cursor.index;
        cursor.index += 1;
        entries.value.clearRetainingCapacity();

        // Each turn takes one byte or more.
        while (!cursor.isAtEnd()) {
            try entries.value.appendSlice(gpa, cursor.takeUntil(stops));
            var byte = cursor.next() orelse break;
            if (byte == quote) return;
            if (byte == '\n') entries.line_ends += 1;
            // The `\r` of `\r\n` is not part of the value.
            if (byte == '\r' and cursor.peek() == '\n') continue;
            if (byte == '\\') byte = entries.readEscape() orelse break;
            try entries.value.append(gpa, byte);
        }

        return entries.fail(error.UnterminatedQuote, opening, "a closing quote");
    }

    /// Reads the byte after a `\` in double quotes. An escape that is not known
    /// keeps its `\`.
    ///
    /// Returns the byte of the value, or `null` when the text ends.
    fn readEscape(
        /// The iterator, after the `\`.
        entries: *Entries,
    ) ?u8 {
        const byte = entries.cursor.peek() orelse return null;
        const value: u8 = switch (byte) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            '"', '\\', '$' => byte,
            // lint:allow switch_else: each other byte stays for the next turn.
            else => return '\\',
        };
        entries.cursor.index += 1;

        return value;
    }

    /// Moves past the next line end.
    fn skipLine(
        /// The iterator.
        entries: *Entries,
    ) void {
        _ = entries.cursor.takeUntil("\n");
        if (entries.cursor.eat('\n')) entries.line_ends += 1;
    }

    /// Fills the diagnostic of the caller, and gives the error.
    fn fail(
        /// The iterator.
        entries: *const Entries,
        /// The error to give.
        comptime err: anytype,
        /// The offset of the byte that is wrong.
        offset: usize,
        /// What the reader expected there.
        comptime expected: []const u8,
    ) @TypeOf(err) {
        const diagnostic = entries.diagnostic orelse return err;
        diagnostic.* = .init(.of(entries.cursor.text, offset), expected, "");

        return err;
    }
};

/// Cuts a comment and the space before it from a value with no quotes. A `#`
/// with no space before it is part of the value.
fn plainValue(
    /// The value and the rest of its line.
    line: []const u8,
    /// `true` when a space is between the `=` and the value.
    has_blank: bool,
) []const u8 {
    var end = line.len;
    for (line, 0..) |byte, index| {
        if (byte != '#') continue;
        const after_blank = if (index == 0) has_blank else line[index - 1] == ' ' or line[index - 1] == '\t';
        if (after_blank) {
            end = index;
            break;
        }
    }
    return std.mem.trimEnd(u8, line[0..end], " \t");
}

/// Finds the first byte that stops a shell from the use of `name` as the name of
/// a variable.
///
/// ```zig
/// const at = badByte("A B"); // 1
/// ```
///
/// Returns its index, or `null` when the name is good. An empty name is not.
pub fn badByte(
    /// The text to test.
    name: []const u8,
) ?usize {
    if (name.len == 0 or std.ascii.isDigit(name[0])) return 0;
    for (name, 0..) |byte, index| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return index;
    }
    return null;
}
