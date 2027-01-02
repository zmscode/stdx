//! The tokens of an INI text.

const syntax = @import("../../syntax/syntax.zig");
const ByteSet = syntax.ByteSet;

/// The kinds of token.
///
/// ```zig
/// // A token that the reader can skip is the end of a line.
/// const kind: Kind = .line_end;
/// const is_end = kind == .line_end;
/// ```
pub const Kind = enum {
    /// `[`.
    section_open,
    /// The text between `[` and `]`.
    section_name,
    /// `]`.
    section_close,
    /// A key, with the blanks after it.
    key,
    /// `=`.
    equals,
    /// A value with no quotes, with the blanks after it.
    value,
    /// A value in quotes, with the quotes.
    quoted,
    /// The end of a line that has no value.
    line_end,
};

/// What the lexer reads next.
///
/// ```zig
/// // A file starts in the mode that reads the start of a line.
/// const mode: Mode = .line;
/// const is_at_start = mode == .line;
/// ```
pub const Mode = enum {
    /// The start of a line.
    line,
    /// The name of a section.
    section,
    /// The `=` after a key.
    after_key,
    /// A value.
    value,
    /// The rest of a line, which has only blanks.
    after_value,
};

/// The escapes of a value in quotes. The writer and the reader use them.
pub const escapes = [_]syntax.Escape{
    .{ .byte = '"', .text = "\\\"" },
    .{ .byte = '\\', .text = "\\\\" },
    .{ .byte = '\n', .text = "\\n" },
    .{ .byte = '\r', .text = "\\r" },
    .{ .byte = '\t', .text = "\\t" },
};

/// A set of each byte but these.
fn without(
    /// The bytes to leave out.
    comptime bytes: []const u8,
) ByteSet {
    return .complement(.init(bytes));
}

/// A run of the bytes of one set.
fn run(
    /// The bytes.
    comptime set: ByteSet,
) syntax.Match {
    return .{ .run = .{ .first = set, .rest = set } };
}

/// The blanks inside a line.
const blanks: ByteSet = .init(" \t\r");

/// The lexer of an INI text.
pub const Lexer = syntax.Lexer(Kind, Mode, &.{
    .{ .mode = .line, .match = run(.init(" \t\r\n")), .kind = null },
    .{ .mode = .line, .match = .{ .run = .{ .first = .init(";#"), .rest = without("\n") } }, .kind = null },
    .{ .mode = .line, .match = .{ .literal = "[" }, .kind = .section_open, .then = .section },
    .{ .mode = .line, .match = .{ .run = .{ .first = without(" \t\r\n=[;#"), .rest = without("=\n") } }, .kind = .key, .then = .after_key },
    .{ .mode = .section, .match = .{ .literal = "]" }, .kind = .section_close, .then = .after_value },
    .{ .mode = .section, .match = run(without("]\n")), .kind = .section_name },
    .{ .mode = .after_key, .match = .{ .literal = "=" }, .kind = .equals, .then = .value },
    .{ .mode = .after_key, .match = .{ .literal = "\n" }, .kind = .line_end, .then = .line },
    .{ .mode = .value, .match = run(blanks), .kind = null },
    .{ .mode = .value, .match = .{ .literal = "\n" }, .kind = .line_end, .then = .line },
    .{ .mode = .value, .match = .{ .delimited = .{ .open = "\"", .close = "\"", .escape = '\\' } }, .kind = .quoted, .then = .after_value },
    .{ .mode = .value, .match = .{ .run = .{ .first = without(" \t\r\n\""), .rest = without("\n") } }, .kind = .value, .then = .after_value },
    .{ .mode = .after_value, .match = run(blanks), .kind = null },
    .{ .mode = .after_value, .match = .{ .literal = "\n" }, .kind = null, .then = .line },
});
