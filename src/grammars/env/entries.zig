//! The variables of a `.env` text, one at a time.

const std = @import("std");
const Allocator = std.mem.Allocator;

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

/// The lines of a `.env` text, one variable at a time.
///
/// ```zig
/// var entries: stdx.grammars.env.Entries = .init(text);
/// defer entries.deinit(gpa);
/// while (try entries.next(gpa)) |entry| try names.append(gpa, entry.name);
/// ```
pub const Entries = struct {
    /// The whole text. The caller keeps it.
    text: []const u8,
    /// The next byte to read.
    index: usize,
    /// The line of the last variable, or of the last error.
    line: usize = 0,
    /// The number of line ends before `index`.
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
        const has_mark = std.mem.startsWith(u8, text, byte_order_mark);
        return .{ .text = text, .index = if (has_mark) byte_order_mark.len else 0 };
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
    /// Errors: those of `SyntaxError`. Do not call it again after an error.
    pub fn next(
        /// The iterator.
        entries: *Entries,
        /// Holds a value with quotes.
        gpa: Allocator,
    ) SyntaxError!?Entry {
        // Each turn reads one line or more.
        while (entries.index < entries.text.len) {
            entries.line = entries.line_ends + 1;
            var rest = std.mem.trimStart(u8, entries.peekLine(), " \t");
            if (rest.len == 0 or rest[0] == '#') {
                entries.skipLine();
                continue;
            }
            if (std.mem.startsWith(u8, rest, "export ")) {
                rest = std.mem.trimStart(u8, rest["export ".len..], " \t");
            }
            const equals = std.mem.findScalar(u8, rest, '=') orelse return error.MissingEquals;
            const name = std.mem.trimEnd(u8, rest[0..equals], " \t");
            if (!isName(name)) return error.InvalidName;

            const after = std.mem.trimStart(u8, rest[equals + 1 ..], " \t");
            const value = try entries.readValue(gpa, after);
            return .{ .name = name, .value = value, .line = entries.line };
        }
        return null;
    }

    /// Reads the value that starts at `after`, and moves to the next line.
    fn readValue(
        /// The iterator.
        entries: *Entries,
        /// Holds a value with quotes.
        gpa: Allocator,
        /// The rest of the line after `=`, with no space at its start. It is a
        /// part of `text`.
        after: []const u8,
    ) SyntaxError![]const u8 {
        if (after.len == 0 or (after[0] != '"' and after[0] != '\'')) {
            entries.skipLine();
            return plainValue(after);
        }
        // A value with quotes can have more than one line.
        entries.index = @intFromPtr(after.ptr) - @intFromPtr(entries.text.ptr) + 1;
        try entries.readQuoted(gpa, after[0]);

        const tail = std.mem.trimStart(u8, entries.peekLine(), " \t");
        if (tail.len > 0 and tail[0] != '#') return error.TrailingText;
        entries.skipLine();
        return entries.value.items;
    }

    /// Reads to the closing quote into `value`.
    fn readQuoted(
        /// The iterator. Its `index` is after the opening quote.
        entries: *Entries,
        /// Holds the value.
        gpa: Allocator,
        /// The quote that ends the value: `"` or `'`.
        quote: u8,
    ) SyntaxError!void {
        entries.value.clearRetainingCapacity();
        while (entries.index < entries.text.len) {
            var byte = entries.text[entries.index];
            entries.index += 1;
            if (byte == quote) return;
            if (byte == '\n') entries.line_ends += 1;
            // The `\r` of `\r\n` is not part of the value.
            if (byte == '\r' and std.mem.startsWith(u8, entries.text[entries.index..], "\n")) continue;
            if (byte == '\\' and quote == '"') byte = try entries.readEscape();
            try entries.value.append(gpa, byte);
        }
        return error.UnterminatedQuote;
    }

    /// Reads the byte after a `\` in double quotes. An escape that is not known
    /// keeps its `\`.
    fn readEscape(
        /// The iterator. Its `index` is after the `\`.
        entries: *Entries,
    ) error{
        /// The text ends after a `\` between quotes.
        UnterminatedQuote,
    }!u8 {
        if (entries.index == entries.text.len) return error.UnterminatedQuote;
        const byte = entries.text[entries.index];
        switch (byte) {
            'n', 'r', 't', '"', '\\', '$' => entries.index += 1,
            // lint:allow switch_else: each other byte stays for the next turn.
            else => return '\\',
        }
        return switch (byte) {
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            // lint:allow switch_else: the other known escapes stand for themselves.
            else => byte,
        };
    }

    /// Gives the rest of the line at `index`, without its end.
    fn peekLine(
        /// The iterator.
        entries: *const Entries,
    ) []const u8 {
        const rest = entries.text[entries.index..];
        const end = std.mem.findScalar(u8, rest, '\n') orelse rest.len;
        return std.mem.trimEnd(u8, rest[0..end], "\r");
    }

    /// Moves past the next line end.
    fn skipLine(
        /// The iterator.
        entries: *Entries,
    ) void {
        const end = std.mem.findScalarPos(u8, entries.text, entries.index, '\n') orelse {
            entries.index = entries.text.len;
            return;
        };
        entries.index = end + 1;
        entries.line_ends += 1;
    }
};

/// Cuts a comment and the space before it from a value with no quotes. A `#`
/// with no space before it is part of the value. A `#` that is the first byte
/// starts a comment, so the value is empty.
fn plainValue(
    /// The value and the rest of its line.
    line: []const u8,
) []const u8 {
    var end = line.len;
    for (line, 0..) |byte, index| {
        if (byte != '#') continue;
        if (index == 0 or line[index - 1] == ' ' or line[index - 1] == '\t') {
            end = index;
            break;
        }
    }
    return std.mem.trimEnd(u8, line[0..end], " \t");
}

/// Tells if a shell accepts `name` as the name of a variable.
fn isName(
    /// The text to test.
    name: []const u8,
) bool {
    if (name.len == 0 or std.ascii.isDigit(name[0])) return false;
    for (name) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '_') return false;
    }
    return true;
}
