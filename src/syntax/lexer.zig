//! A lexer from a table of rules that is known at `comptime`. A mode selects the
//! rules, for a format that has different tokens in different places.

const std = @import("std");
const Allocator = std.mem.Allocator;
const ByteSet = @import("ByteSet.zig");
const Cursor = @import("Cursor.zig");
const scan = @import("scan.zig");

// docs:context const Kind = enum { number, plus };
// docs:context const Mode = enum { start, sum };
// docs:context const Lexer = stdx.syntax.Lexer(Kind, Mode, &.{.{ .mode = .sum, .match = .{ .literal = "+" }, .kind = .plus }});
// docs:context var lexer: Lexer = undefined;
// docs:context var token: Lexer.Token = undefined;
// docs:context var count: usize = 0;
// docs:context const text: []const u8 = "";

/// One way to make a token, in one mode.
///
/// ```zig
/// const Kind = enum { word };
/// const Mode = enum { text };
/// const rule: stdx.syntax.Rule(Kind, Mode) = .{
///     .mode = .text,
///     .match = .{ .literal = "if" },
///     .kind = .word,
/// };
/// ```
pub fn Rule(
    /// The kinds of token.
    comptime Kind: type,
    /// The modes of the lexer, an enum.
    comptime Mode: type,
) type {
    return struct {
        /// The mode in which the rule applies.
        mode: Mode,
        /// The bytes that the rule takes.
        match: Match,
        /// The kind of the token, or `null` to skip the bytes.
        kind: ?Kind,
        /// The mode after this token, or `null` to stay.
        then: ?Mode = null,
    };
}

/// The bytes that a rule takes.
///
/// ```zig
/// // A comment starts with two slashes and ends with the line.
/// const match: stdx.syntax.Match = .{ .delimited = .{ .open = "//", .close = "\n", .is_open_ended = true } };
/// ```
pub const Match = union(enum) {
    /// This text, which is not empty.
    literal: []const u8,
    /// A byte of `first`, and then each byte of `rest`.
    run: Run,
    /// From `open` to the next `close`, with both.
    delimited: Delimited,
    /// The bytes that a function of yours takes, such as `numberLength`. It gets
    /// the text that is not read, and gives a length of 1 or more, or `null`.
    scan: *const fn (text: []const u8) ?usize,
};

/// A run of bytes of two sets.
///
/// ```zig
/// // A name starts with a letter. Letters and digits can follow.
/// const letters: stdx.syntax.ByteSet = .range('a', 'z');
/// const name: stdx.syntax.Run = .{ .first = letters, .rest = letters.join(.range('0', '9')) };
/// ```
pub const Run = struct {
    /// The bytes that can start the token.
    first: ByteSet,
    /// The bytes that can follow.
    rest: ByteSet,
};

/// A text between two marks, such as a string or a comment.
///
/// ```zig
/// // A string in quotes, where `\"` does not end it.
/// const string: stdx.syntax.Delimited = .{ .open = "\"", .close = "\"", .escape = '\\' };
/// ```
pub const Delimited = struct {
    /// The text that starts the token. It is not empty.
    open: []const u8,
    /// The text that ends it. It is not empty.
    close: []const u8,
    /// A byte that takes the next byte with it, so that it does not end the token.
    /// It is not a closing mark of one byte.
    escape: ?u8 = null,
    /// A missing closing mark takes the rest of the text, and is no error.
    is_open_ended: bool = false,
};

/// Makes a lexer type from a table of rules. In a mode, the first rule that
/// matches wins. The build fails for a rule that can never match, because a
/// literal before it in the same mode is its start.
///
/// Use the type in two ways. A value of it holds its text and its mode, and `next`
/// gives each token. Or keep your own `Cursor`, and call `take` with the mode
/// that your parser is in.
///
/// ```zig
/// const syntax = stdx.syntax;
/// const Kind = enum { number, plus };
/// const Mode = enum { sum };
/// const digits: syntax.ByteSet = comptime .range('0', '9');
/// const Lexer = syntax.Lexer(Kind, Mode, &.{
///     .{ .mode = .sum, .match = .{ .run = .{ .first = .init(" "), .rest = .init(" ") } }, .kind = null },
///     .{ .mode = .sum, .match = .{ .run = .{ .first = digits, .rest = digits } }, .kind = .number },
///     .{ .mode = .sum, .match = .{ .literal = "+" }, .kind = .plus },
/// });
///
/// var lexer: Lexer = try .init("1 + 22", .sum);
/// while (try lexer.next()) |token| std.log.info("{t}: {s}", .{ token.kind, lexer.slice(token) });
/// ```
pub fn Lexer(
    /// The kinds of token.
    comptime Kind: type,
    /// The modes, an enum.
    comptime Mode: type,
    /// The rules of all modes.
    comptime rules: []const Rule(Kind, Mode),
) type {
    comptime checkRules(Kind, Mode, rules);

    return struct {
        /// The whole text. The caller keeps it.
        text: []const u8,
        /// The next byte to read. After an error, the start of the wrong bytes.
        index: u32 = 0,
        /// The mode of the next token.
        mode: Mode,
        /// For each rule, the first index where its closing mark was missing.
        unclosed: [rules.len]u32 = @splat(std.math.maxInt(u32)),

        const Self = @This();

        /// The kinds of token of this lexer.
        pub const TokenKind = Kind;

        /// The modes of this lexer.
        pub const LexerMode = Mode;

        /// One token.
        ///
        /// ```zig
        /// // The bytes of a token are between `start` and `end`.
        /// const length = token.end - token.start;
        /// ```
        pub const Token = struct {
            /// The kind of the rule that matched.
            kind: Kind,
            /// The index of the first byte.
            start: u32,
            /// The index after the last byte.
            end: u32,
        };

        /// Tokens in one array for each field, for a parser that looks back.
        pub const TokenList = std.MultiArrayList(Token);

        /// Why the next bytes are not a token.
        pub const Error = error{
            /// No rule of the mode matches the next byte.
            UnknownByte,
            /// The text ends before the mark that closes a token.
            Unterminated,
        };

        /// What a rule matched at the start of a text.
        ///
        /// ```zig
        /// const found = try Lexer.match(.sum, "+ 1");
        /// if (found.kind == null) std.log.info("skipped {d} bytes", .{found.len});
        /// ```
        pub const Found = struct {
            /// The kind of the rule, or `null` for bytes to skip.
            kind: ?Kind,
            /// The number of bytes, which is 1 or more.
            len: usize,
            /// The mode that the rule asks for next, or `null`.
            then: ?Mode,
        };

        /// A token that `take` read from a cursor.
        ///
        /// ```zig
        /// var cursor: stdx.syntax.Cursor = .{ .text = "+" };
        /// const lexeme: ?Lexer.Lexeme = try Lexer.take(&cursor, .sum);
        /// if (lexeme) |found| std.log.info("{t} at {d}: {s}", .{ found.kind, found.start, found.text });
        /// ```
        pub const Lexeme = struct {
            /// The kind of the rule that matched.
            kind: Kind,
            /// The bytes, which are a part of the text of the cursor.
            text: []const u8,
            /// The index of the first byte in that text.
            start: usize,
        };

        /// Applies the first rule of a mode that matches the start of a text.
        ///
        /// ```zig
        /// const found = try Lexer.match(.sum, "42 + 1"); // a number, 2 long
        /// ```
        ///
        /// Returns the match.
        ///
        /// Errors: those of `Error`.
        pub fn match(
            /// The mode.
            comptime mode: Mode,
            /// The text that is not read. It is not empty.
            rest: []const u8,
        ) Error!Found {
            std.debug.assert(rest.len > 0);
            inline for (rules) |rule| {
                if (rule.mode == mode) {
                    if (try matchLength(rule.match, rest)) |length| {
                        return .{ .kind = rule.kind, .len = length, .then = rule.then };
                    }
                }
            }
            return error.UnknownByte;
        }

        /// Takes the next token from a cursor, and skips the bytes of rules with
        /// no kind. It does not use the `then` of a rule: the caller knows its
        /// mode. A text can have any length.
        ///
        /// ```zig
        /// var cursor: stdx.syntax.Cursor = .{ .text = "1 + 2" };
        /// while (try Lexer.take(&cursor, .sum)) |token| count += token.text.len;
        /// ```
        ///
        /// Returns the token, or `null` at the end.
        ///
        /// Errors: those of `Error`. Then the cursor is at the wrong bytes.
        pub fn take(
            /// The cursor.
            cursor: *Cursor,
            /// The mode.
            comptime mode: Mode,
        ) Error!?Lexeme {
            // Each turn takes one byte or more.
            while (!cursor.isAtEnd()) {
                const found = try match(mode, cursor.rest());
                const start = cursor.index;
                cursor.index += found.len;
                const kind = found.kind orelse continue;

                return .{ .kind = kind, .text = cursor.text[start..cursor.index], .start = start };
            }
            return null;
        }

        /// Starts at the first byte.
        ///
        /// ```zig
        /// var lexer: Lexer = try .init(text, .start);
        /// ```
        ///
        /// Returns the lexer.
        ///
        /// Errors:
        /// - `error.TooLong`: the text has 4 GiB or more, so a token cannot hold
        ///   its place.
        pub fn init(
            /// The text. The caller keeps it.
            text: []const u8,
            /// The mode of the first token.
            mode: Mode,
        ) error{
            /// The text has 4 GiB or more.
            TooLong,
        }!Self {
            if (text.len >= std.math.maxInt(u32)) return error.TooLong;

            return .{ .text = text, .mode = mode };
        }

        /// Reads the next token, and skips the bytes of rules with no kind.
        ///
        /// ```zig
        /// while (try lexer.next()) |_| count += 1;
        /// ```
        ///
        /// Returns the token, or `null` at the end.
        ///
        /// Errors: those of `Error`. Then `index` is at the wrong bytes.
        pub fn next(
            /// The lexer.
            lexer: *Self,
        ) Error!?Token {
            // Each turn takes one byte or more.
            while (lexer.index < lexer.text.len) {
                switch (lexer.mode) {
                    inline else => |mode| {
                        if (try lexer.step(mode)) |token| return token;
                    },
                }
            }
            return null;
        }

        /// Gives the bytes of a token.
        ///
        /// ```zig
        /// const word = lexer.slice(token);
        /// ```
        ///
        /// Returns a part of `text`.
        pub fn slice(
            /// The lexer.
            lexer: *const Self,
            /// A token of this text.
            token: Token,
        ) []const u8 {
            return lexer.text[token.start..token.end];
        }

        /// Reads all the tokens that are left.
        ///
        /// ```zig
        /// var tokens = try lexer.readAll(gpa);
        /// defer tokens.deinit(gpa);
        /// const kinds = tokens.items(.kind);
        /// ```
        ///
        /// Returns the tokens. Free them with `deinit`.
        ///
        /// Errors: those of `Error`, and `error.OutOfMemory`.
        pub fn readAll(
            /// The lexer.
            lexer: *Self,
            /// Holds the list.
            gpa: Allocator,
        ) (Error || Allocator.Error)!TokenList {
            var tokens: TokenList = .empty;
            errdefer tokens.deinit(gpa);
            while (try lexer.next()) |token| try tokens.append(gpa, token);

            return tokens;
        }

        /// Applies the first rule of a mode that matches. Returns `null` when the
        /// rule skips its bytes.
        fn step(
            /// The lexer. Its `index` is not at the end.
            lexer: *Self,
            /// The mode of the lexer.
            comptime mode: Mode,
        ) Error!?Token {
            const rest = lexer.text[lexer.index..];
            inline for (rules, 0..) |rule, number| {
                if (rule.mode == mode) {
                    // A mark that had no close has none later, so do not search again.
                    // Without this, a recovery from many open marks is quadratic.
                    if (comptime remembers(rule.match)) {
                        const open = rule.match.delimited.open;
                        if (lexer.index >= lexer.unclosed[number] and std.mem.startsWith(u8, rest, open)) {
                            return error.Unterminated;
                        }
                    }
                    const matched = matchLength(rule.match, rest) catch |err| {
                        lexer.unclosed[number] = @min(lexer.unclosed[number], lexer.index);
                        return err;
                    };
                    if (matched) |length| {
                        const start = lexer.index;
                        lexer.index += @intCast(length);
                        if (rule.then) |then| lexer.mode = then;
                        const kind = rule.kind orelse return null;

                        return .{ .kind = kind, .start = start, .end = lexer.index };
                    }
                }
            }
            return error.UnknownByte;
        }
    };
}

/// Gives the bytes that are not in a set, when there are 1 to 4 of them.
fn fewStops(
    /// The set.
    comptime set: ByteSet,
) ?[]const u8 {
    comptime {
        @setEvalBranchQuota(10_000);
        var stops: []const u8 = "";
        for (set.table, 0..) |is_member, byte| {
            if (is_member) continue;
            if (stops.len == 4) return null;
            stops = stops ++ [_]u8{byte};
        }
        return if (stops.len == 0) null else stops;
    }
}

/// Tells if a missing close at one index means a missing close at each later one.
/// It does not when an open mark ends with the escape byte, which moves the pairs.
fn remembers(
    /// The bytes that the rule takes.
    match: Match,
) bool {
    if (match != .delimited) return false;
    // An open-ended mark has no such error.
    if (match.delimited.is_open_ended) return false;
    const escape = match.delimited.escape orelse return true;
    const open = match.delimited.open;

    return open[open.len - 1] != escape;
}

/// Gives the number of bytes that a rule takes from the start of `rest`.
///
/// Returns `null` when the rule does not match.
fn matchLength(
    /// The bytes that the rule takes.
    comptime match: Match,
    /// The text that is not read. It is not empty.
    rest: []const u8,
) error{
    /// The text ends before the closing mark.
    Unterminated,
}!?usize {
    switch (match) {
        .literal => |literal| return if (std.mem.startsWith(u8, rest, literal)) literal.len else null,
        .run => |run| {
            if (!run.first.has(rest[0])) return null;
            // A run that few bytes can stop, such as text up to a `<`, is found
            // many bytes at a time.
            if (comptime fewStops(run.rest)) |stops| {
                const at = scan.findAnyOf(rest[1..], stops.len, stops[0..stops.len].*);
                return 1 + (at orelse rest.len - 1);
            }
            var length: usize = 1;
            while (length < rest.len and run.rest.has(rest[length])) length += 1;
            return length;
        },
        .delimited => |delimited| {
            if (!std.mem.startsWith(u8, rest, delimited.open)) return null;
            if (closedLength(delimited, rest)) |length| return length;
            if (delimited.is_open_ended) return rest.len;
            return error.Unterminated;
        },
        .scan => |scanner| return scanner(rest),
    }
}

/// Gives the number of bytes from the opening mark to the end of the closing one,
/// or `null` when no closing mark follows.
fn closedLength(
    /// The marks.
    comptime delimited: Delimited,
    /// The text, which starts with the opening mark.
    rest: []const u8,
) ?usize {
    const body = delimited.open.len;
    const escape = delimited.escape orelse {
        const at = std.mem.findPos(u8, rest, body, delimited.close) orelse return null;
        return at + delimited.close.len;
    };

    var index = body;
    // Each turn moves past an escape or a byte of the closing mark.
    while (index < rest.len) {
        const stops = [_]u8{ escape, delimited.close[0] };
        index += scan.findAnyOf(rest[index..], stops.len, stops) orelse return null;
        if (rest[index] == escape) {
            index += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rest[index..], delimited.close)) {
            return index + delimited.close.len;
        }
        index += 1;
    }
    return null;
}

/// Stops the build for an empty mark, and for a rule that can never match.
fn checkRules(
    /// The kinds of token.
    comptime Kind: type,
    /// The modes.
    comptime Mode: type,
    /// The rules.
    comptime rules: []const Rule(Kind, Mode),
) void {
    // Each rule is compared with each one before it.
    @setEvalBranchQuota(100_000 + rules.len * rules.len * 64);
    for (rules, 0..) |rule, index| {
        const text = switch (rule.match) {
            .literal => |literal| literal,
            .delimited => |delimited| delimited.open,
            .run, .scan => continue,
        };
        if (text.len == 0) @compileError("lexer: a rule has an empty text");
        if (rule.match == .delimited and rule.match.delimited.close.len == 0) {
            @compileError("lexer: a rule has an empty closing mark");
        }
        if (rule.match == .delimited) {
            const marks = rule.match.delimited;
            if (marks.escape) |escape| {
                if (marks.close.len == 1 and marks.close[0] == escape) {
                    @compileError("lexer: the escape byte is the closing mark, so no token can end");
                }
            }
        }
        for (rules[0..index]) |before| {
            if (before.mode != rule.mode or before.match != .literal) continue;
            if (std.mem.startsWith(u8, text, before.match.literal)) {
                @compileError("lexer: \"" ++ text ++ "\" can never match after \"" ++ before.match.literal ++ "\"");
            }
        }
    }
}
