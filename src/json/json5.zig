//! Makes JSON from JSON5 text.
//!
//! Each token of JSON5 becomes a token of JSON, and comments become spaces. A
//! wrong token is an error here. The JSON parser checks the order of the tokens.

const std = @import("std");
const Allocator = std.mem.Allocator;
const jsonc = @import("jsonc.zig");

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
/// const text = try stdx.json.fromJson5(arena, "{port: 0x50,}", null); // {"port":80 }
/// ```
///
/// Returns JSON in `arena`. A wrong order of tokens stays wrong, and a JSON
/// parser then refuses it. A JSON text does not change.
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
    /// Gets the place of the wrong token, or `null`.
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

/// Gives the index in `text` of the token that made byte `offset` of the JSON.
/// `text` must be a text that `fromJson5` accepts.
pub fn sourceIndex(arena: Allocator, text: []const u8, offset: u64) Json5Error!usize {
    var translator: Translator = .{ .arena = arena, .text = text };
    // Each step moves `index` forward.
    while (translator.index < text.len) {
        try translator.step();
        if (translator.out.items.len > offset) return translator.start;
    }

    return text.len;
}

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
    fn step(self: *Translator) Json5Error!void {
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

    fn emit(self: *Translator, bytes: []const u8) Allocator.Error!void {
        try self.out.appendSlice(self.arena, bytes);
    }

    fn punctuation(self: *Translator) Allocator.Error!void {
        try self.emit(self.text[self.index..][0..1]);
        self.index += 1;
    }

    /// Writes spaces over a comment, and keeps its line breaks.
    fn comment(self: *Translator) Json5Error!void {
        const found = jsonc.commentEnd(self.text, self.index) orelse return error.SyntaxError;
        const end = try found;
        // A space keeps the tokens on the two sides apart.
        try self.emit(" ");
        for (self.text[self.index..end]) |byte| {
            if (byte == '\n' or byte == '\r') try self.emit(&.{byte});
        }
        self.index = end;
    }

    /// Leaves out a comma after a value and before the end of a list.
    fn comma(self: *Translator) Json5Error!void {
        const next = try significant(self.text, self.index + 1);
        const closes = next < self.text.len and (self.text[next] == ']' or self.text[next] == '}');
        const trailing = closes and jsonc.endsValue(self.previous);
        try self.emit(if (trailing) " " else ",");
        self.previous = ',';
        self.index += 1;
    }

    fn string(self: *Translator, quote: u8) Json5Error!void {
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
    fn escape(self: *Translator) Json5Error!void {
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
    fn plainEscape(self: *Translator, rest: []const u8) Allocator.Error!void {
        // U+2028 and U+2029 are line breaks too.
        if (isLineSeparator(rest)) {
            self.index += 2;
        } else if (rest[0] < 0x20) {
            try self.codeEscape(rest[0]);
        } else {
            try self.emit(rest[0..1]);
        }
    }

    fn codeEscape(self: *Translator, byte: u8) Allocator.Error!void {
        try self.out.print(self.arena, "\\u{x:0>4}", .{byte});
    }

    fn hexEscape(self: *Translator, count: usize) Json5Error!void {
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
    fn word(self: *Translator) []const u8 {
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

    fn number(self: *Translator) Json5Error!void {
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

    fn hexNumber(self: *Translator, digits: []const u8) Json5Error!void {
        if (digits.len == 0) return error.SyntaxError;
        for (digits) |digit| {
            if (!std.ascii.isHex(digit)) return error.SyntaxError;
        }
        // A number of more than 128 bits has no type that can hold it.
        const value = std.fmt.parseInt(u128, digits, 16) catch return error.SyntaxError;
        try self.out.print(self.arena, "{d}", .{value});
    }

    /// Reads a word. It is `true`, `false`, `null` or the key of an object.
    fn name(self: *Translator) Json5Error!void {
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
    fn key(self: *Translator, found: []const u8) Json5Error!void {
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
fn spaceLen(text: []const u8, index: usize) usize {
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
fn significant(text: []const u8, from: usize) jsonc.SyntaxError!usize {
    var index = from;
    // Each turn moves `index` forward.
    while (index < text.len) {
        const space = spaceLen(text, index);
        if (space > 0) {
            index += space;
        } else if (jsonc.commentEnd(text, index)) |end| {
            index = try end;
        } else break;
    }

    return index;
}

/// Tells if `rest` starts with U+2028 or U+2029.
fn isLineSeparator(rest: []const u8) bool {
    return std.mem.startsWith(u8, rest, "\u{2028}") or std.mem.startsWith(u8, rest, "\u{2029}");
}

fn isNonFinite(found: []const u8) bool {
    return std.mem.eql(u8, found, "Infinity") or std.mem.eql(u8, found, "NaN");
}

fn isUnicodeEscape(found: []const u8) bool {
    if (found.len < 6 or found[1] != 'u') return false;
    for (found[2..6]) |digit| {
        if (!std.ascii.isHex(digit)) return false;
    }

    return true;
}

fn allDigits(bytes: []const u8) bool {
    for (bytes) |byte| {
        if (!std.ascii.isDigit(byte)) return false;
    }

    return true;
}

/// Tells if `bytes` is the part of an exponent after its `e`.
fn isExponent(bytes: []const u8) bool {
    const signed = bytes.len > 0 and (bytes[0] == '+' or bytes[0] == '-');
    const digits = bytes[@intFromBool(signed)..];

    return digits.len > 0 and allDigits(digits);
}
