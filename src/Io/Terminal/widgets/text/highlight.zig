//! Syntax highlight of Zig and JSON, one line at a time. Each token of Zig and of
//! JSON is on one line, so a line needs nothing from the lines before it.
//!
//! ```zig
//! const highlight = stdx.Io.Terminal.highlight;
//!
//! // Give the spans of a whole text to a `TextView`.
//! var buffer: [1024]stdx.Io.Terminal.Span = undefined;
//! const spans = highlight.spans(&buffer, source, .zig, .{});
//! view.draw(area, source, .{ .spans = spans, .wrap = false });
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Span = @import("../../screen/StyledText.zig").Span;

const Style = terminal_module.Style;

// docs:context var view: stdx.Io.Terminal.TextView = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const source: []const u8 = "";
// docs:context const path: []const u8 = "src/main.zig";
// docs:context const theme: stdx.Io.Terminal.highlight.Theme = .{};
// docs:context var token: stdx.Io.Terminal.highlight.Token = undefined;
// docs:context const line: []const u8 = "";
// docs:context var count: *const fn (stdx.Io.Terminal.highlight.Token) void = undefined;

/// The longest line that gets a highlight, in bytes. The rest of a longer line
/// has no token.
pub const line_len_max = 2048;

/// The most tokens of one line that the widgets highlight.
pub const line_tokens_max = 512;

/// The language of a text.
///
/// ```zig
/// const language: stdx.Io.Terminal.highlight.Language = .fromPath("build.zig.zon");
/// ```
pub const Language = enum {
    /// No highlight.
    plain,
    /// Zig, and ZON.
    zig,
    /// JSON. It also takes `//` comments.
    json,

    /// Finds the language from the end of a path.
    ///
    /// ```zig
    /// const language: stdx.Io.Terminal.highlight.Language = .fromPath(path);
    /// ```
    ///
    /// Returns `.plain` for a path that it does not know.
    pub fn fromPath(
        /// A file name or a path.
        path: []const u8,
    ) Language {
        if (std.mem.endsWith(u8, path, ".zig") or std.mem.endsWith(u8, path, ".zon")) return .zig;
        if (std.mem.endsWith(u8, path, ".json") or std.mem.endsWith(u8, path, ".jsonc")) return .json;

        return .plain;
    }
};

/// What a token is.
///
/// ```zig
/// const style = theme.of(token.kind);
/// ```
pub const Kind = enum {
    /// A word of the language, such as `const`.
    keyword,
    /// A string or a character.
    string,
    /// A number.
    number,
    /// A `//` comment.
    comment,
    /// A `///` or `//!` comment.
    doc_comment,
    /// A function of the compiler, such as `@min`.
    builtin,
    /// The name of a type.
    type_name,
    /// The name of a function at its declaration or call.
    function,
    /// The name of a member of a JSON object.
    key,
    /// `true`, `false`, `null` and `undefined`.
    literal,
    /// An operator or a bracket.
    punctuation,
    /// Bytes that are not correct in the language.
    invalid,
};

/// One token of a line.
///
/// ```zig
/// const text = line[token.start..token.end];
/// ```
pub const Token = struct {
    /// The first byte.
    start: usize,
    /// The byte after the last one.
    end: usize,
    /// What it is.
    kind: Kind,
};

/// The style of each kind of token. The default uses the 16 basic colours, so it
/// follows the colours of the terminal. Text with no token has no style.
///
/// ```zig
/// const theme: stdx.Io.Terminal.highlight.Theme = .{ .keyword = .{ .bold = true } };
/// ```
pub const Theme = struct {
    /// See `Kind.keyword`.
    keyword: Style = .{ .foreground = .{ .basic = .magenta } },
    /// See `Kind.string`.
    string: Style = .{ .foreground = .{ .basic = .green } },
    /// See `Kind.number`.
    number: Style = .{ .foreground = .{ .basic = .yellow } },
    /// See `Kind.comment`.
    comment: Style = .{ .foreground = .{ .basic = .bright_black }, .italic = true },
    /// See `Kind.doc_comment`.
    doc_comment: Style = .{ .foreground = .{ .basic = .bright_black } },
    /// See `Kind.builtin`.
    builtin: Style = .{ .foreground = .{ .basic = .cyan } },
    /// See `Kind.type_name`.
    type_name: Style = .{ .foreground = .{ .basic = .yellow } },
    /// See `Kind.function`.
    function: Style = .{ .foreground = .{ .basic = .blue } },
    /// See `Kind.key`.
    key: Style = .{ .foreground = .{ .basic = .blue } },
    /// See `Kind.literal`.
    literal: Style = .{ .foreground = .{ .basic = .cyan } },
    /// See `Kind.punctuation`.
    punctuation: Style = .{},
    /// See `Kind.invalid`.
    invalid: Style = .{ .foreground = .{ .basic = .red }, .underline = true },

    /// A theme with no styles.
    pub const none: Theme = .{
        .keyword = .{},
        .string = .{},
        .number = .{},
        .comment = .{},
        .doc_comment = .{},
        .builtin = .{},
        .type_name = .{},
        .function = .{},
        .key = .{},
        .literal = .{},
        .invalid = .{},
    };

    /// Gives the style of a kind.
    ///
    /// ```zig
    /// const style = theme.of(.string);
    /// ```
    ///
    /// Returns the field with the name of the kind.
    pub fn of(
        /// The theme.
        theme: Theme,
        /// The kind of a token.
        kind: Kind,
    ) Style {
        return switch (kind) {
            inline .keyword, .string, .number, .comment, .doc_comment, .builtin, .type_name, .function, .key, .literal, .punctuation, .invalid => |tag| @field(theme, @tagName(tag)),
        };
    }
};

/// The tokens of one line that fit the buffer of the caller.
const List = struct {
    /// Where the tokens go.
    buffer: []Token,
    /// The number of tokens.
    len: usize = 0,

    /// Adds a token. It is lost when the buffer is full or the token is empty.
    fn add(
        /// The list.
        list: *List,
        /// The first byte.
        start: usize,
        /// The byte after the last one.
        end: usize,
        /// What it is.
        kind: Kind,
    ) void {
        if (list.len == list.buffer.len or end <= start) return;
        list.buffer[list.len] = .{ .start = start, .end = end, .kind = kind };
        list.len += 1;
    }
};

/// Finds the tokens of one line.
///
/// ```zig
/// var buffer: [128]stdx.Io.Terminal.highlight.Token = undefined;
/// for (stdx.Io.Terminal.highlight.line(&buffer, "const a = 1;", .zig)) |token| count(token);
/// ```
///
/// Returns the tokens in order, in `buffer`. They do not overlap. A full buffer
/// loses the last tokens.
pub fn line(
    /// Holds the result.
    buffer: []Token,
    /// One line, with no line end. Any bytes are permitted.
    text: []const u8,
    /// The language of the line.
    language: Language,
) []const Token {
    var list: List = .{ .buffer = buffer };
    const part = text[0..@min(text.len, line_len_max)];
    switch (language) {
        .plain => {},
        .zig => zigLine(&list, part),
        .json => jsonLine(&list, part),
    }

    return buffer[0..list.len];
}

/// Finds the styled parts of a whole text, for a `TextView` or a
/// `StyledText`. A token with the default style gets no span.
///
/// ```zig
/// var buffer: [1024]stdx.Io.Terminal.Span = undefined;
/// const styled = stdx.Io.Terminal.highlight.spans(&buffer, source, .zig, .{});
/// ```
///
/// Returns the spans in order, in `buffer`. A full buffer ends the highlight.
pub fn spans(
    /// Holds the result.
    buffer: []Span,
    /// The text, with any number of lines.
    text: []const u8,
    /// The language of the text.
    language: Language,
    /// The styles.
    theme: Theme,
) []const Span {
    var len: usize = 0;
    var start: usize = 0;
    var lines = std.mem.splitScalar(u8, text, '\n');
    while (lines.next()) |part| : (start += part.len + 1) {
        var tokens: [line_tokens_max]Token = undefined;
        for (line(&tokens, part, language)) |token| {
            const style = theme.of(token.kind);
            if (std.meta.eql(style, Style{})) continue;
            if (len == buffer.len) return buffer;
            buffer[len] = .{ .start = start + token.start, .end = start + token.end, .style = style };
            len += 1;
        }
    }

    return buffer[0..len];
}

/// Finds the tokens of a line of Zig.
fn zigLine(
    /// Gets the tokens.
    list: *List,
    /// At most `line_len_max` bytes.
    text: []const u8,
) void {
    var buffer: [line_len_max + 1]u8 = undefined;
    @memcpy(buffer[0..text.len], text);
    buffer[text.len] = 0;
    var tokenizer: std.zig.Tokenizer = .init(buffer[0..text.len :0]);
    var done: usize = 0;
    var previous: std.zig.Token.Tag = .eof;
    // Each token has at least one byte.
    for (0..text.len) |_| {
        const token = tokenizer.next();
        const start = @min(token.loc.start, text.len);
        // The tokenizer skips a `//` comment, so it is in the gap before a token.
        if (std.mem.find(u8, text[done..start], "//")) |at| list.add(done + at, start, .comment);
        if (token.tag == .eof) return;
        done = @min(token.loc.end, text.len);
        const kind = zigKind(token.tag, text[start..done], previous, text[done..]);
        if (kind) |found| list.add(start, done, found);
        previous = token.tag;
    }
}

/// Gives the kind of a token of Zig, or `null` for a plain name.
fn zigKind(
    /// The tag of the tokenizer.
    tag: std.zig.Token.Tag,
    /// The bytes of the token.
    bytes: []const u8,
    /// The tag of the token before it.
    previous: std.zig.Token.Tag,
    /// The text after the token.
    rest: []const u8,
) ?Kind {
    return switch (tag) {
        .identifier => nameKind(bytes, previous, rest),
        .string_literal, .multiline_string_literal_line, .char_literal => .string,
        .number_literal => .number,
        .builtin => .builtin,
        .doc_comment, .container_doc_comment => .doc_comment,
        .invalid => .invalid,
        // lint:allow switch_else: the tags of `std` are keywords or punctuation.
        else => if (std.mem.startsWith(u8, @tagName(tag), "keyword_")) .keyword else .punctuation,
    };
}

/// Gives the kind of a name of Zig, or `null` for a plain one.
fn nameKind(
    /// The name.
    name: []const u8,
    /// The tag of the token before it.
    previous: std.zig.Token.Tag,
    /// The text after it.
    rest: []const u8,
) ?Kind {
    const literals = [_][]const u8{ "true", "false", "null", "undefined" };
    for (literals) |literal| {
        if (std.mem.eql(u8, name, literal)) return .literal;
    }
    if (std.zig.isPrimitive(name)) return .type_name;
    const is_called = std.mem.startsWith(u8, std.mem.trimStart(u8, rest, " "), "(");
    if (previous == .keyword_fn or (is_called and !std.ascii.isUpper(name[0]))) return .function;
    // A name such as `Region` is a type, and `MAX` can be a constant.
    if (std.ascii.isUpper(name[0])) return .type_name;

    return null;
}

/// Finds the tokens of a line of JSON. It accepts text that is not correct JSON.
fn jsonLine(
    /// Gets the tokens.
    list: *List,
    /// The line.
    text: []const u8,
) void {
    var at: usize = 0;
    // Each turn takes at least one byte.
    while (at < text.len) {
        const byte = text[at];
        if (std.mem.startsWith(u8, text[at..], "//")) return list.add(at, text.len, .comment);
        at = switch (byte) {
            '"' => jsonString(list, text, at),
            '0'...'9', '-' => jsonNumber(list, text, at),
            'a'...'z', 'A'...'Z' => jsonWord(list, text, at),
            else => jsonByte(list, at, byte),
        };
    }
}

/// Adds the token of a number. Gives the byte after it.
fn jsonNumber(
    /// Gets the token.
    list: *List,
    /// The line.
    text: []const u8,
    /// The first byte of the number.
    at: usize,
) usize {
    const end = jsonRun(text, at + 1, "0123456789.eE+-");
    list.add(at, end, if (end == at + 1 and text[at] == '-') .invalid else .number);

    return end;
}

/// Adds the token of a byte that starts no string, number or word. Gives the
/// byte after it.
fn jsonByte(
    /// Gets the token.
    list: *List,
    /// Where the byte is.
    at: usize,
    /// The byte.
    byte: u8,
) usize {
    if (std.mem.findScalar(u8, "{}[]:,", byte) != null) {
        list.add(at, at + 1, .punctuation);
    } else if (!std.ascii.isWhitespace(byte)) list.add(at, at + 1, .invalid);

    return at + 1;
}

/// Gives the end of the bytes of `set` that start at `start`.
fn jsonRun(
    /// The line.
    text: []const u8,
    /// The first byte to test.
    start: usize,
    /// The bytes that can go on.
    set: []const u8,
) usize {
    return std.mem.findNonePos(u8, text, start, set) orelse text.len;
}

/// Reads the string that starts at `start`. A string before `:` is a key. Returns
/// the byte after it.
fn jsonString(
    /// Gets the token.
    list: *List,
    /// The line.
    text: []const u8,
    /// The first quote.
    start: usize,
) usize {
    var at = start + 1;
    while (at < text.len and text[at] != '"') at += if (text[at] == '\\') 2 else 1;
    if (at >= text.len) {
        list.add(start, text.len, .invalid);
        return text.len;
    }
    const end = at + 1;
    const rest = std.mem.trimStart(u8, text[end..], " \t\r");
    list.add(start, end, if (std.mem.startsWith(u8, rest, ":")) .key else .string);

    return end;
}

/// Reads the word that starts at `start`. Returns the byte after it.
fn jsonWord(
    /// Gets the token.
    list: *List,
    /// The line.
    text: []const u8,
    /// The first letter.
    start: usize,
) usize {
    var end = start + 1;
    while (end < text.len and std.ascii.isAlphanumeric(text[end])) end += 1;
    const word = text[start..end];
    const is_literal = std.mem.eql(u8, word, "true") or std.mem.eql(u8, word, "false") or std.mem.eql(u8, word, "null");
    list.add(start, end, if (is_literal) .literal else .invalid);

    return end;
}
