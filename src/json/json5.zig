//! Makes JSON from JSON5 text.
//!
//! Each token of JSON5 becomes a token of JSON, and comments become spaces. A
//! wrong token is an error here. The JSON parser checks the order of the tokens.

const std = @import("std");
const Allocator = std.mem.Allocator;
const jsonc = @import("jsonc.zig");

// docs:context const json5 = @import("json5.zig");

/// Why a JSON5 text cannot be made into JSON.
pub const Json5Error = jsonc.SyntaxError || Allocator.Error || error{
    /// A token is not JSON5, such as a string with no end or a word.
    SyntaxError,
    /// `Infinity` or `NaN`, which JSON cannot hold.
    NonFiniteNumber,
};

/// Translates JSON5 text into JSON text.
///
/// ```zig
/// const text = try stdx.json.fromJson5(arena, "{port: 0x50,}", null); // {"port": 80 }
/// ```
///
/// Returns JSON in `arena`. On an error, the function does not free the memory
/// that it used, so use an arena. A wrong order of tokens stays wrong, and a
/// JSON parser then refuses it. A JSON text does not change.
///
/// Errors:
/// - `error.SyntaxError`: a token is not JSON5.
/// - `error.NonFiniteNumber`: a value is `Infinity` or `NaN`.
/// - `error.UnterminatedComment`: a block comment has no end.
/// - `error.OutOfMemory`: `arena` has no memory.
pub fn fromJson5(
    /// Holds the result.
    arena: Allocator,
    /// The JSON5 text.
    text: []const u8,
    /// When it is not `null`, gets the place of the wrong token. For a block
    /// comment with no end, this can be the place of the token before it.
    diagnostic: ?*jsonc.Diagnostic,
) Json5Error![]u8 {
    var translator: Translator = .{ .arena = arena, .text = text };
    // Each step moves `index` forward.
    while (translator.index < text.len) {
        translator.step() catch |err| {
            if (diagnostic) |place| place.* = jsonc.placeOf(text, translator.start);
            return err;
        };
    }

    return translator.out.toOwnedSlice(arena);
}

/// Finds the token of the JSON5 text that made one byte of the JSON. `parse` uses
/// it to give the place of an error.
///
/// Returns the index in `text` of that token, or the length of `text` when the
/// JSON has no byte at `offset`.
///
/// Errors: as for `fromJson5`.
///
/// ```zig
/// // The JSON is `{ "a": 1 }`. Byte 2 is the quote that the key `a` got.
/// const index = try json5.sourceIndex(arena, "{ a: 1 }", 2); // 2
/// ```
pub fn sourceIndex(
    /// Holds the JSON that the function makes again. The function does not free
    /// it, so use an arena.
    arena: Allocator,
    /// The JSON5 text. It must be a text that `fromJson5` accepts.
    text: []const u8,
    /// The index of the byte in the JSON.
    offset: u64,
) Json5Error!usize {
    var translator: Translator = .{ .arena = arena, .text = text };
    // Each step moves `index` forward.
    while (translator.index < text.len) {
        try translator.step();
        if (translator.out.items.len > offset) return translator.start;
    }

    return text.len;
}

/// The state of one translation of JSON5 text.
const Translator = struct {
    arena: Allocator,
    text: []const u8,
    /// The next byte to read.
    index: usize = 0,
    /// The first byte of the token.
    start: usize = 0,
    /// The last byte of JSON that is not a space.
    previous: u8 = 0,
    out: std.ArrayList(u8) = .empty,

    /// Reads one token, space or comment.
    fn step(
        /// The state of the translation. `index` must be less than the length of
        /// the text.
        self: *Translator,
    ) Json5Error!void {
        self.start = self.index;
        const byte = self.text[self.index];
        const space = spaceLen(self.text, self.index);
        if (space > 0) {
            // The four spaces of JSON stay. Each other space becomes one of them.
            const in_json = std.mem.findScalar(u8, " \t\r\n", byte) != null;
            try self.emit(if (in_json) self.text[self.index..][0..1] else " ");
            self.index += space;
            return;
        }
        switch (byte) {
            '/' => return self.comment(),
            ',' => return self.comma(),
            '"', '\'' => try self.string(byte),
            '{', '}', '[', ']', ':' => try self.punctuation(),
            '+', '-', '.', '0'...'9' => try self.number(),
            // lint:allow switch_else: each other byte can only start a name.
            else => try self.name(),
        }
        self.previous = self.out.items[self.out.items.len - 1];
    }

    /// Adds bytes to the JSON.
    fn emit(
        /// The state of the translation.
        self: *Translator,
        /// The bytes to add.
        bytes: []const u8,
    ) Allocator.Error!void {
        try self.out.appendSlice(self.arena, bytes);
    }

    /// Copies the bracket or colon at `index`.
    fn punctuation(
        /// The state of the translation.
        self: *Translator,
    ) Allocator.Error!void {
        try self.emit(self.text[self.index..][0..1]);
        self.index += 1;
    }

    /// Writes spaces over a comment, and keeps its line breaks.
    fn comment(
        /// The state of the translation. `index` is at a `/`.
        self: *Translator,
    ) Json5Error!void {
        const found = commentEnd(self.text, self.index) orelse return error.SyntaxError;
        const end = try found;
        // A space keeps the tokens on the two sides apart.
        try self.emit(" ");
        for (self.text[self.index..end]) |byte| {
            if (byte == '\n' or byte == '\r') try self.emit(&.{byte});
        }
        self.index = end;
    }

    /// Leaves out a comma after a value and before the end of a list.
    fn comma(
        /// The state of the translation. `index` is at the comma.
        self: *Translator,
    ) Json5Error!void {
        const next = try significant(self.text, self.index + 1);
        const closes = next < self.text.len and (self.text[next] == ']' or self.text[next] == '}');
        const trailing = closes and jsonc.endsValue(self.previous);
        try self.emit(if (trailing) " " else ",");
        self.previous = ',';
        self.index += 1;
    }

    /// Writes a string with double quotes.
    ///
    /// Errors:
    /// - `error.SyntaxError`: the string has no end, a line break or a wrong
    ///   escape.
    /// - `error.OutOfMemory`: the arena has no memory.
    fn string(
        /// The state of the translation. `index` is at the opening quote.
        self: *Translator,
        /// The quote that opens the string, `"` or `'`.
        quote: u8,
    ) Json5Error!void {
        try self.emit("\"");
        self.index += 1;
        // Each turn moves `index` forward.
        while (self.index < self.text.len) {
            const byte = self.text[self.index];
            self.index += 1;
            if (byte == quote) return self.emit("\"");
            switch (byte) {
                '\\' => try self.escape(),
                '"' => try self.emit("\\\""),
                '\n', '\r' => return error.SyntaxError,
                0...9, 11, 12, 14...31 => try self.codeEscape(byte),
                // lint:allow switch_else: each other byte stands for itself.
                else => try self.emit(&.{byte}),
            }
        }

        return error.SyntaxError;
    }

    /// Reads the part of an escape after its backslash.
    fn escape(
        /// The state of the translation. `index` is after the backslash.
        self: *Translator,
    ) Json5Error!void {
        if (self.index >= self.text.len) return error.SyntaxError;
        const rest = self.text[self.index..];
        const byte = rest[0];
        self.index += 1;
        switch (byte) {
            '"', '\\', '/', 'b', 'f', 'n', 'r', 't' => try self.emit(&.{ '\\', byte }),
            'u' => try self.hexEscape(4),
            'x' => try self.hexEscape(2),
            'v' => try self.codeEscape(11),
            '0' => {
                if (rest.len > 1 and std.ascii.isDigit(rest[1])) return error.SyntaxError;
                try self.codeEscape(0);
            },
            '1'...'9' => return error.SyntaxError,
            // A backslash before a line break joins the two lines.
            '\n' => {},
            '\r' => {
                if (rest.len > 1 and rest[1] == '\n') self.index += 1;
            },
            // lint:allow switch_else: each other character stands for itself.
            else => try self.plainEscape(rest),
        }
    }

    /// Reads an escape of a character that has no special meaning.
    fn plainEscape(
        /// The state of the translation. `index` is one byte after the start of
        /// `rest`.
        self: *Translator,
        /// The text from the character after the backslash.
        rest: []const u8,
    ) Allocator.Error!void {
        // U+2028 and U+2029 are line breaks too.
        if (isLineSeparator(rest)) {
            self.index += 2;
        } else if (rest[0] < 0x20) {
            try self.codeEscape(rest[0]);
        } else {
            try self.emit(rest[0..1]);
        }
    }

    /// Writes a byte as a `\u` escape.
    fn codeEscape(
        /// The state of the translation.
        self: *Translator,
        /// The byte to write.
        byte: u8,
    ) Allocator.Error!void {
        try self.out.print(self.arena, "\\u{x:0>4}", .{byte});
    }

    /// Writes the digits of a `\u` or `\x` escape as a `\u` escape.
    ///
    /// Errors:
    /// - `error.SyntaxError`: the text has too few hexadecimal digits.
    /// - `error.OutOfMemory`: the arena has no memory.
    fn hexEscape(
        /// The state of the translation. `index` is at the first digit.
        self: *Translator,
        /// The number of digits: 2 for `\x`, 4 for `\u`.
        count: usize,
    ) Json5Error!void {
        if (self.text.len - self.index < count) return error.SyntaxError;
        const digits = self.text[self.index..][0..count];
        for (digits) |digit| {
            if (!std.ascii.isHex(digit)) return error.SyntaxError;
        }
        try self.emit("\\u");
        try self.emit(("00")[0 .. 4 - count]);
        try self.emit(digits);
        self.index += count;
    }

    /// Reads all bytes that can be a part of a number or a name.
    ///
    /// Returns the bytes from `start`, which point into the text.
    fn word(
        /// The state of the translation.
        self: *Translator,
    ) []const u8 {
        // Each turn moves `index` forward.
        while (self.index < self.text.len) : (self.index += 1) {
            const byte = self.text[self.index];
            const part = std.ascii.isAlphanumeric(byte) or
                std.mem.findScalar(u8, "_$+-.\\", byte) != null or
                (byte >= 0x80 and spaceLen(self.text, self.index) == 0);
            if (!part) break;
        }

        return self.text[self.start..self.index];
    }

    /// Reads a number and writes it as JSON. It removes a `+`, adds a 0 before a
    /// first point, removes a last point and writes a hexadecimal number as a
    /// decimal number.
    ///
    /// Errors:
    /// - `error.SyntaxError`: the word is not a number of JSON5.
    /// - `error.NonFiniteNumber`: the number is `Infinity` or `NaN`.
    /// - `error.OutOfMemory`: the arena has no memory.
    fn number(
        /// The state of the translation. `index` is at the first byte of the
        /// number.
        self: *Translator,
    ) Json5Error!void {
        var digits = self.word();
        if (digits[0] == '+' or digits[0] == '-') {
            if (digits[0] == '-') try self.emit("-");
            digits = digits[1..];
        }
        if (isNonFinite(digits)) return error.NonFiniteNumber;
        if (std.mem.startsWith(u8, digits, "0x") or std.mem.startsWith(u8, digits, "0X")) {
            return self.hexNumber(digits[2..]);
        }

        const mantissa = digits[0 .. std.mem.findAny(u8, digits, "eE") orelse digits.len];
        const dot = std.mem.findScalar(u8, mantissa, '.') orelse mantissa.len;
        const whole = mantissa[0..dot];
        const fraction = mantissa[@min(dot + 1, mantissa.len)..];
        if (whole.len == 0 and fraction.len == 0) return error.SyntaxError;
        if (whole.len > 1 and whole[0] == '0') return error.SyntaxError;
        if (!allDigits(whole) or !allDigits(fraction)) return error.SyntaxError;
        const exponent = digits[mantissa.len..];
        if (exponent.len > 0 and !isExponent(exponent[1..])) return error.SyntaxError;

        try self.emit(if (whole.len == 0) "0" else whole);
        if (fraction.len > 0) {
            try self.emit(".");
            try self.emit(fraction);
        }
        try self.emit(exponent);
    }

    /// Writes a hexadecimal number as a decimal number.
    ///
    /// Errors:
    /// - `error.SyntaxError`: there is no digit, a byte is not a digit or the
    ///   number has more than 128 bits.
    /// - `error.OutOfMemory`: the arena has no memory.
    fn hexNumber(
        /// The state of the translation.
        self: *Translator,
        /// The digits after `0x`.
        digits: []const u8,
    ) Json5Error!void {
        if (digits.len == 0) return error.SyntaxError;
        for (digits) |digit| {
            if (!std.ascii.isHex(digit)) return error.SyntaxError;
        }
        // A number of more than 128 bits has no type that can hold it.
        const value = std.fmt.parseInt(u128, digits, 16) catch return error.SyntaxError;
        try self.out.print(self.arena, "{d}", .{value});
    }

    /// Reads a word. It is `true`, `false`, `null` or the key of an object.
    fn name(
        /// The state of the translation. `index` is at the first byte of the word.
        self: *Translator,
    ) Json5Error!void {
        const found = self.word();
        if (found.len == 0) return error.SyntaxError;
        const next = try significant(self.text, self.index);
        if (next < self.text.len and self.text[next] == ':') return self.key(found);

        if (isNonFinite(found)) return error.NonFiniteNumber;
        for ([_][]const u8{ "true", "false", "null" }) |literal| {
            if (std.mem.eql(u8, found, literal)) return self.emit(found);
        }

        return error.SyntaxError;
    }

    /// Writes a name with quotes. It can have `\u` escapes.
    fn key(
        /// The state of the translation.
        self: *Translator,
        /// The bytes of the name.
        found: []const u8,
    ) Json5Error!void {
        try self.emit("\"");
        var index: usize = 0;
        // Each turn moves `index` forward.
        while (index < found.len) {
            if (found[index] == '\\') {
                if (!isUnicodeEscape(found[index..])) return error.SyntaxError;
                try self.emit(found[index..][0..6]);
                index += 6;
                continue;
            }
            const byte = found[index];
            if (std.mem.findScalar(u8, "+-.", byte) != null) return error.SyntaxError;
            try self.emit(&.{byte});
            index += 1;
        }
        try self.emit("\"");
    }
};

/// Returns the length of the space character at `index`, or 0.
fn spaceLen(
    /// The text.
    text: []const u8,
    /// The byte to examine. It must be less than the length of the text.
    index: usize,
) usize {
    const rest = text[index..];
    switch (rest[0]) {
        '\t', '\n', 11, 12, '\r', ' ' => return 1,
        // lint:allow switch_else: a longer space starts with a byte of 0xC0 or more.
        else => if (rest[0] < 0xc0) return 0,
    }
    const size = std.unicode.utf8ByteSequenceLength(rest[0]) catch return 0;
    if (size > rest.len) return 0;
    const code = std.unicode.utf8Decode(rest[0..size]) catch return 0;

    return switch (code) {
        0xa0, 0x1680, 0x2000...0x200a, 0x2028, 0x2029, 0x202f, 0x205f, 0x3000, 0xfeff => size,
        // lint:allow switch_else: each other character is not a space.
        else => 0,
    };
}

/// Returns the index of the next byte that is not a space or in a comment.
fn significant(
    /// The text.
    text: []const u8,
    /// The byte where the search starts.
    from: usize,
) jsonc.SyntaxError!usize {
    var index = from;
    // Each turn moves `index` forward.
    while (index < text.len) {
        const space = spaceLen(text, index);
        if (space > 0) {
            index += space;
        } else if (commentEnd(text, index)) |end| {
            index = try end;
        } else break;
    }

    return index;
}

/// Finds the end of a comment, as `jsonc.commentEnd` does. In JSON5, U+2028 and
/// U+2029 also end a line comment.
///
/// Returns the index after the comment, or `null` when no comment starts there.
fn commentEnd(
    /// The text.
    text: []const u8,
    /// The byte where the comment can start.
    start: usize,
) ?jsonc.SyntaxError!usize {
    const found = jsonc.commentEnd(text, start) orelse return null;
    const end = found catch |err| return err;
    if (text[start + 1] != '/') return end;

    // Both separators start with the same byte, so look for that byte.
    var index = start;
    // Each turn moves `index` forward.
    while (std.mem.findScalarPos(u8, text[0..end], index, 0xe2)) |at| {
        if (isLineSeparator(text[at..])) return at;
        index = at + 1;
    }

    return end;
}

/// Tells if `rest` starts with U+2028 or U+2029.
fn isLineSeparator(
    /// The text from the character to examine.
    rest: []const u8,
) bool {
    return std.mem.startsWith(u8, rest, "\u{2028}") or std.mem.startsWith(u8, rest, "\u{2029}");
}

/// Tells if a word is `Infinity` or `NaN`.
fn isNonFinite(
    /// The word, without its sign.
    found: []const u8,
) bool {
    return std.mem.eql(u8, found, "Infinity") or std.mem.eql(u8, found, "NaN");
}

/// Tells if `found` starts with a `\u` escape of four hexadecimal digits.
fn isUnicodeEscape(
    /// The bytes from a backslash.
    found: []const u8,
) bool {
    if (found.len < 6 or found[1] != 'u') return false;
    for (found[2..6]) |digit| {
        if (!std.ascii.isHex(digit)) return false;
    }

    return true;
}

/// Tells if each byte is a decimal digit. It returns `true` for no bytes.
fn allDigits(
    /// The bytes to examine.
    bytes: []const u8,
) bool {
    for (bytes) |byte| {
        if (!std.ascii.isDigit(byte)) return false;
    }

    return true;
}

/// Tells if `bytes` is the part of an exponent after its `e`.
fn isExponent(
    /// The bytes after the `e` or `E`.
    bytes: []const u8,
) bool {
    const signed = bytes.len > 0 and (bytes[0] == '+' or bytes[0] == '-');
    const digits = bytes[@intFromBool(signed)..];

    return digits.len > 0 and allDigits(digits);
}
