//! The variables of a `.env` text, one at a time.

const std = @import("std");
const Allocator = std.mem.Allocator;
const syntax = @import("../../syntax/syntax.zig");

// docs:context const text: []const u8 = "PORT=80";
// docs:context var entries: stdx.grammars.env.Entries = undefined;
// docs:context var names: std.ArrayList([]const u8) = .empty;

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

/// The escapes of a value in double quotes. The writer and the reader use them.
pub const escapes = [_]syntax.Escape{
    .{ .byte = '"', .text = "\\\"" },
    .{ .byte = '\\', .text = "\\\\" },
    .{ .byte = '$', .text = "\\$" },
    .{ .byte = '\n', .text = "\\n" },
    .{ .byte = '\r', .text = "\\r" },
    .{ .byte = '\t', .text = "\\t" },
};

/// The bytes that can be around a name and a value.
const blanks: syntax.ByteSet = .init(" \t");

/// Each byte of a line.
const in_line: syntax.ByteSet = .complement(.init("\n"));

/// The bytes of a name, before it is checked.
const in_name: syntax.ByteSet = .complement(.init("=\n"));

/// The kinds of token of a `.env` file.
const Kind = enum { comment, line_end, export_word, name, equals, double, single, plain, other };

/// Where in a line the reader is.
const Mode = enum { line, name, value, after };

/// The tokens of a `.env` file.
const Tokens = syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .line, .match = .{ .run = .{ .first = blanks, .rest = blanks } }, .kind = null },
    .{ .mode = .line, .match = .{ .run = .{ .first = .init("#"), .rest = in_line } }, .kind = .comment },
    .{ .mode = .line, .match = .{ .scan = lineEndLength }, .kind = .line_end },
    // `export` is a word of its own only before a blank.
    .{ .mode = .line, .match = .{ .literal = "export " }, .kind = .export_word },
    .{ .mode = .line, .match = .{ .literal = "export\t" }, .kind = .export_word },
    .{ .mode = .line, .match = .{ .literal = "=" }, .kind = .equals },
    .{ .mode = .line, .match = .{ .run = .{ .first = in_name, .rest = in_name } }, .kind = .name },

    .{ .mode = .name, .match = .{ .run = .{ .first = blanks, .rest = blanks } }, .kind = null },
    .{ .mode = .name, .match = .{ .literal = "\n" }, .kind = .line_end },
    .{ .mode = .name, .match = .{ .literal = "=" }, .kind = .equals },
    .{ .mode = .name, .match = .{ .run = .{ .first = in_name, .rest = in_name } }, .kind = .name },

    .{ .mode = .value, .match = .{ .literal = "\n" }, .kind = .line_end },
    // A value with quotes can have more than one line. Only `"` has escapes.
    .{ .mode = .value, .match = .{ .delimited = .{ .open = "\"", .close = "\"", .escape = '\\' } }, .kind = .double },
    .{ .mode = .value, .match = .{ .delimited = .{ .open = "'", .close = "'" } }, .kind = .single },
    .{ .mode = .value, .match = .{ .run = .{ .first = in_line, .rest = in_line } }, .kind = .plain },

    .{ .mode = .after, .match = .{ .run = .{ .first = blanks, .rest = blanks } }, .kind = null },
    .{ .mode = .after, .match = .{ .run = .{ .first = .init("#"), .rest = in_line } }, .kind = .comment },
    .{ .mode = .after, .match = .{ .scan = lineEndLength }, .kind = .line_end },
    .{ .mode = .after, .match = .{ .run = .{ .first = in_line, .rest = in_line } }, .kind = .other },
});

/// Takes the end of a line: any `\r` and then a `\n` or the end of the text.
fn lineEndLength(
    /// The text that is not read.
    text: []const u8,
) ?usize {
    for (text, 0..) |byte, index| {
        if (byte == '\n') return index + 1;
        if (byte != '\r') return null;
    }
    return text.len;
}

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
    /// Counts the lines as the cursor moves.
    lines: syntax.Lines,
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
        cursor.skipByteOrderMark();

        return .{ .cursor = cursor, .lines = .{ .text = text } };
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
        // Each turn takes a token, and the end of the text stops it.
        while (!cursor.isAtEnd()) {
            entries.line = entries.lines.at(cursor.index);
            // Each byte starts a token of a line, so there is no error.
            var token = (Tokens.take(cursor, .line) catch unreachable) orelse return null;
            switch (token.kind) {
                .comment, .line_end => continue,
                .export_word => {
                    _ = cursor.takeWhile(blanks);
                    token = (Tokens.take(cursor, .name) catch unreachable) orelse {
                        return entries.fail(error.MissingEquals, cursor.index, "a `=`");
                    };
                },
                .name, .equals => {},
                // The other kinds belong to the value.
                .double, .single, .plain, .other => unreachable,
            }
            const name = try entries.readName(token);
            const value = try entries.readValue(gpa);

            return .{ .name = name, .value = value, .line = entries.line };
        }
        return null;
    }

    /// Reads the `=` after a name, and checks the name.
    fn readName(
        /// The iterator, after `first`.
        entries: *Entries,
        /// The name, or the `=` of a line with no name, or the end of the line.
        first: Tokens.Lexeme,
    ) error{
        /// A line has a name and no `=`.
        MissingEquals,
        /// The name has a byte that a shell does not accept.
        InvalidName,
    }![]const u8 {
        const head = if (first.kind == .name) first.text else "";
        if (first.kind != .equals) {
            const end = first.start + std.mem.trimEnd(u8, head, "\r").len;
            // Only a name can have its `=` next: a line end cannot.
            if (first.kind != .name or !entries.cursor.eat('=')) {
                return entries.fail(error.MissingEquals, end, "a `=`");
            }
        }
        const name = std.mem.trimEnd(u8, head, " \t");
        if (badByte(name)) |at| {
            const offset = first.start + at;
            return entries.fail(error.InvalidName, offset, "a letter, a digit or `_`");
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
        const token = (Tokens.take(cursor, .value) catch {
            // Only a quote with no end is not a token here.
            return entries.fail(error.UnterminatedQuote, cursor.index, "a closing quote");
        }) orelse return "";

        switch (token.kind) {
            .line_end => return "",
            .plain => {
                _ = cursor.eat('\n');
                return plainValue(std.mem.trimEnd(u8, token.text, "\r"), has_blank);
            },
            .double, .single => try entries.unquote(gpa, token),
            // The other kinds belong to other places of a line.
            .comment, .export_word, .name, .equals, .other => unreachable,
        }
        try entries.readTail();

        return entries.value.items;
    }

    /// Puts the value of a token in quotes into `value`.
    fn unquote(
        /// The iterator.
        entries: *Entries,
        /// Holds the value.
        gpa: Allocator,
        /// A token with its quotes.
        token: Tokens.Lexeme,
    ) Allocator.Error!void {
        const body = token.text[1 .. token.text.len - 1];
        entries.value.clearRetainingCapacity();

        var index: usize = 0;
        // Each turn takes one byte or more.
        while (index < body.len) {
            var byte = body[index];
            var len: usize = 1;
            // The `\r` of `\r\n` is not part of the value.
            const is_line_end = byte == '\r' and index + 1 < body.len and body[index + 1] == '\n';
            if (byte == '\\' and token.kind == .double) {
                // An escape that is not known keeps its `\`.
                if (syntax.matchEscape(body[index..], &escapes)) |found| {
                    byte = found.byte;
                    len = found.len;
                }
            }
            index += len;
            if (!is_line_end) try entries.value.append(gpa, byte);
        }
    }

    /// Reads what is after the last quote: blanks, a comment and the line end.
    fn readTail(
        /// The iterator, after the last quote.
        entries: *Entries,
    ) error{
        /// Text that is not a comment follows the quote.
        TrailingText,
    }!void {
        // Each byte starts a token here, so there is no error.
        const token = (Tokens.take(&entries.cursor, .after) catch unreachable) orelse return;
        switch (token.kind) {
            .line_end => {},
            .comment => _ = entries.cursor.eat('\n'),
            .other => return entries.fail(error.TrailingText, token.start, "a comment or a line end"),
            // The other kinds belong to the start of a line and to a value.
            .export_word, .name, .equals, .double, .single, .plain => unreachable,
        }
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
        return syntax.Diagnostic.failAt(entries.diagnostic, err, entries.cursor.text, offset, expected);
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
