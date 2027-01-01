//! Reads a command line back into its words, by the quoting rules of a shell.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Dialect = @import("shell.zig").Dialect;

/// Why a text cannot be split.
pub const SplitError = Allocator.Error || error{
    /// A quote has no end, or a `\` is the last byte.
    Unterminated,
};

/// The words of a command line. Free them with `deinit`.
///
/// ```zig
/// var words: stdx.shell.Words = try stdx.shell.split(gpa, .posix, "cp a.txt 'b c.txt'");
/// defer words.deinit(gpa);
/// const target = words.items[words.items.len - 1]; // b c.txt
/// ```
pub const Words = struct {
    /// The words, in order, without their quotes.
    items: []const []const u8,
    /// The bytes of all words.
    bytes: []u8,

    /// Frees the words.
    ///
    /// ```zig
    /// defer words.deinit(gpa);
    /// ```
    pub fn deinit(
        /// The words.
        words: *Words,
        /// The allocator that `split` got.
        gpa: Allocator,
    ) void {
        gpa.free(words.items);
        gpa.free(words.bytes);
        words.* = undefined;
    }
};

/// Splits `text` into words at spaces, tabs and newlines that are not quoted. It
/// is the opposite of `quote`. Use it to run a command that a person wrote,
/// without a shell.
///
/// It reads quotes and escapes only. A variable, a pattern such as `*`, a pipe
/// and a comment stay as they are.
///
/// - `.posix`: `'...'`, `"..."` and `\`.
/// - `.bash`: as `.posix`, and `$'...'`.
/// - `.fish`: the quotes and escapes of fish.
///
/// ```zig
/// var words = try stdx.shell.split(gpa, .posix, "grep -n 'two words' notes.txt");
/// defer words.deinit(gpa);
/// var result = try stdx.os.run(gpa, io, words.items, .{});
/// ```
///
/// The caller owns the words, and frees them with `deinit`.
///
/// Errors:
/// - `error.Unterminated`: a quote or an escape has no end.
/// - `error.OutOfMemory`: `gpa` had no memory for the words.
pub fn split(
    /// Holds the words.
    gpa: Allocator,
    /// The rules of the quotes.
    dialect: Dialect,
    /// The command line.
    text: []const u8,
) SplitError!Words {
    // No word is longer than its text.
    const bytes = try gpa.alloc(u8, text.len);
    errdefer gpa.free(bytes);
    var items: std.ArrayList([]const u8) = .empty;
    errdefer items.deinit(gpa);

    var reader: Reader = .{ .dialect = dialect, .text = text, .out = .initBuffer(bytes) };
    // Each turn reads at least one byte.
    while (reader.skipSpaces()) {
        const start = reader.out.items.len;
        try reader.word();
        try items.append(gpa, reader.out.items[start..]);
    }

    return .{ .items = try items.toOwnedSlice(gpa), .bytes = bytes };
}

/// The position in a text, and the bytes of the words that it gave.
const Reader = struct {
    dialect: Dialect,
    text: []const u8,
    index: usize = 0,
    /// The bytes of the words. It never grows past the length of `text`.
    out: std.ArrayList(u8),

    /// Goes to the start of the next word. False at the end.
    fn skipSpaces(
        /// The reader.
        reader: *Reader,
    ) bool {
        while (reader.index < reader.text.len and isSpace(reader.text[reader.index])) {
            reader.index += 1;
        }
        return reader.index < reader.text.len;
    }

    /// The next byte, which it reads. Null at the end.
    fn next(
        /// The reader.
        reader: *Reader,
    ) ?u8 {
        if (reader.index == reader.text.len) return null;
        defer reader.index += 1;
        return reader.text[reader.index];
    }

    /// The next byte, which it does not read. Null at the end.
    fn peek(
        /// The reader.
        reader: *const Reader,
    ) ?u8 {
        return if (reader.index == reader.text.len) null else reader.text[reader.index];
    }

    /// Adds one byte to the current word.
    fn put(
        /// The reader.
        reader: *Reader,
        /// The byte of the word.
        byte: u8,
    ) void {
        reader.out.appendAssumeCapacity(byte);
    }

    /// Reads one word. It stops before a space that is not quoted, and at the end.
    /// Returns `error.Unterminated` when a quote or an escape has no end.
    fn word(
        /// The reader.
        reader: *Reader,
    ) SplitError!void {
        while (reader.peek()) |byte| {
            if (isSpace(byte)) return;
            reader.index += 1;

            switch (byte) {
                '\'' => try reader.singleQuoted(),
                '"' => try reader.doubleQuoted(),
                '\\' => try reader.bare(),
                '$' => try reader.dollar(),
                else => reader.put(byte),
            }
        }
    }

    /// `$'...'` in bash. Each other `$` stays as it is.
    fn dollar(
        /// The reader.
        reader: *Reader,
    ) SplitError!void {
        if (reader.dialect != .bash or reader.peek() != '\'') return reader.put('$');
        reader.index += 1;
        return reader.ansiQuoted();
    }

    /// The byte after a `\` that is not in quotes.
    fn bare(
        /// The reader.
        reader: *Reader,
    ) SplitError!void {
        const byte = reader.next() orelse return error.Unterminated;
        // A `\` at the end of a line joins it to the next line.
        if (byte == '\n') return;
        if (reader.dialect == .fish) return reader.escape(byte);
        reader.put(byte);
    }

    /// Reads up to the closing `'`. Returns `error.Unterminated` when there is none.
    fn singleQuoted(
        /// The reader.
        reader: *Reader,
    ) SplitError!void {
        while (reader.next()) |byte| {
            if (byte == '\'') return;

            // Only fish has escapes here, for `'` and `\`.
            const following = reader.peek();
            const is_escape = byte == '\\' and reader.dialect == .fish and
                (following == '\'' or following == '\\');
            reader.put(if (is_escape) reader.next().? else byte);
        }
        return error.Unterminated;
    }

    /// Reads up to the closing `"`. Returns `error.Unterminated` when there is none.
    fn doubleQuoted(
        /// The reader.
        reader: *Reader,
    ) SplitError!void {
        const escaped = if (reader.dialect == .fish) "\"\\$\n" else "\"\\$`\n";
        while (reader.next()) |byte| {
            if (byte == '"') return;

            if (byte == '\\') {
                const following = reader.peek() orelse return error.Unterminated;
                if (std.mem.findScalar(u8, escaped, following) != null) {
                    reader.index += 1;
                    if (following != '\n') reader.put(following);
                    continue;
                }
            }
            reader.put(byte);
        }
        return error.Unterminated;
    }

    /// The text of `$'...'`.
    fn ansiQuoted(
        /// The reader.
        reader: *Reader,
    ) SplitError!void {
        while (reader.next()) |byte| {
            if (byte == '\'') return;

            if (byte == '\\') {
                try reader.escape(reader.next() orelse return error.Unterminated);
            } else {
                reader.put(byte);
            }
        }
        return error.Unterminated;
    }

    /// The bytes that `\` and `letter` stand for, in `$'...'` and in fish.
    fn escape(
        /// The reader.
        reader: *Reader,
        /// The byte after the `\`.
        letter: u8,
    ) SplitError!void {
        if (reader.numberEscape(letter)) return;

        const byte: u8 = switch (letter) {
            'a' => 7,
            'b' => 8,
            'e', 'E' => 27,
            'f' => 12,
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            'v' => 11,
            // lint:allow switch_else: the other bytes stand for themselves
            else => letter,
        };
        // An unknown escape keeps its `\` in `$'...'`.
        const is_known = byte != letter or letter == '\\' or letter == '\'' or letter == '"';
        if (!is_known and reader.dialect == .bash) reader.put('\\');
        reader.put(byte);
    }

    /// Reads an escape that gives a number or a control byte: `x` or `X` with up
    /// to 2 hexadecimal digits, up to 3 octal digits, `u` with up to 4 or `U`
    /// with up to 8 hexadecimal digits of a character, and `c` with a letter.
    /// False for another escape, or one with no correct value, and then nothing
    /// is read.
    fn numberEscape(
        /// The reader.
        reader: *Reader,
        /// The byte after the `\`.
        letter: u8,
    ) bool {
        switch (letter) {
            'x', 'X' => {
                const value = reader.number(16, 2, 0xff) orelse return false;
                reader.put(@intCast(value));
            },
            '0'...'7' => {
                // The letter is the first digit.
                reader.index -= 1;
                reader.put(@intCast(reader.number(8, 3, 0xff).?));
            },
            'u' => return reader.codePoint(4),
            'U' => return reader.codePoint(8),
            'c' => {
                const key = reader.peek() orelse return false;
                if (!std.ascii.isAlphabetic(key)) return false;
                reader.index += 1;
                // Control with a letter is its place in the alphabet.
                reader.put(key & 0x1f);
            },
            // lint:allow switch_else: the other letters are not numbers
            else => return false,
        }
        return true;
    }

    /// Writes a Unicode character as UTF-8. It is never longer than its escape.
    /// False when there is no digit, or the digits give a surrogate. Then nothing is
    /// read.
    fn codePoint(
        /// The reader.
        reader: *Reader,
        /// The most hexadecimal digits of the escape.
        digits_max: usize,
    ) bool {
        const start = reader.index;
        const value = reader.number(16, digits_max, 0x10ffff) orelse return false;
        var encoded: [4]u8 = undefined;
        const len = std.unicode.utf8Encode(@intCast(value), &encoded) catch {
            // Half of a surrogate pair is not a character.
            reader.index = start;
            return false;
        };
        for (encoded[0..len]) |byte| reader.put(byte);
        return true;
    }

    /// Up to `digits_max` digits, as long as the number is not above
    /// `value_max`. Null when there is no digit.
    fn number(
        /// The reader.
        reader: *Reader,
        /// The base of the digits, such as 16.
        base: u8,
        /// The most digits to read.
        digits_max: usize,
        /// The largest permitted number.
        value_max: u32,
    ) ?u32 {
        var value: u32 = 0;
        var digits_count: usize = 0;
        while (digits_count < digits_max) : (digits_count += 1) {
            const digit = std.fmt.charToDigit(reader.peek() orelse break, base) catch break;
            if (value * base + digit > value_max) break;
            value = value * base + digit;
            reader.index += 1;
        }
        return if (digits_count == 0) null else value;
    }
};

/// Whether `byte` divides words: a space, a tab or a newline.
fn isSpace(
    /// A byte of the text.
    byte: u8,
) bool {
    return byte == ' ' or byte == '\t' or byte == '\n';
}
