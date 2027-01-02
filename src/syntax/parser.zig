//! The parts of a parser with one token of lookahead, over a `Lexer`. Your own
//! functions give the grammar.

const std = @import("std");
const Diagnostic = @import("Diagnostic.zig");

// docs:context const Kind = enum { name, minus, close, semicolon };
// docs:context const Mode = enum { start, value };
// docs:context const Lexer = stdx.syntax.Lexer(Kind, Mode, &.{.{ .mode = .start, .match = .{ .literal = "-" }, .kind = .minus }});
// docs:context const Parser = stdx.syntax.Parser(Lexer);
// docs:context var lexer: Lexer = undefined;
// docs:context var parser: Parser = undefined;
// docs:context var token: Lexer.Token = undefined;
// docs:context var diagnostics: [8]stdx.syntax.Diagnostic = undefined;
// docs:context var count: usize = 0;
// docs:context const text: []const u8 = "";

/// Makes a parser type for the tokens of a lexer.
///
/// ```zig
/// const Parser = stdx.syntax.Parser(Lexer);
///
/// var diagnostics: [8]stdx.syntax.Diagnostic = undefined;
/// var parser: Parser = .init(try .init(text, .start), &diagnostics);
/// const name = try parser.expect(.name, "a name");
/// ```
pub fn Parser(
    /// A type that `Lexer` makes.
    comptime Tokens: type,
) type {
    return struct {
        /// Gives the tokens. Do not change its mode after `peek`, because the next
        /// token is then already read.
        lexer: Tokens,
        /// The next token, when `peek` read it.
        lookahead: ?Tokens.Token = null,
        /// The number of calls of `enter` without a call of `leave`.
        depth: u32 = 0,
        /// The largest depth.
        depth_max: u32 = 64,
        /// Gets the errors. The caller keeps it.
        diagnostics: []Diagnostic,
        /// The number of errors in `diagnostics`.
        error_count: usize = 0,

        const Self = @This();

        /// The kinds of token.
        pub const Kind = Tokens.TokenKind;
        /// One token.
        pub const Token = Tokens.Token;
        /// Why a parser cannot continue.
        pub const Error = Tokens.Error || error{
            /// The next token is not the one that the grammar needs.
            UnexpectedToken,
            /// The text is nested more than `depth_max` times.
            TooDeep,
        };

        /// Starts at the first token of a lexer.
        ///
        /// ```zig
        /// var parser: Parser = .init(lexer, &diagnostics);
        /// ```
        ///
        /// Returns the parser.
        pub fn init(
            /// A lexer that has read nothing, or a part of the text.
            lexer: Tokens,
            /// Gets the errors. Its length is the largest number of errors. It can
            /// be empty.
            diagnostics: []Diagnostic,
        ) Self {
            return .{ .lexer = lexer, .diagnostics = diagnostics };
        }

        /// Gives the errors that the parser recorded.
        ///
        /// ```zig
        /// for (parser.errors()) |found| std.log.err("line {d}: {s}", .{ found.place.line, found.expected });
        /// ```
        ///
        /// Returns a part of `diagnostics`.
        pub fn errors(
            /// The parser.
            parser: *const Self,
        ) []const Diagnostic {
            return parser.diagnostics[0..parser.error_count];
        }

        /// Gives the next token, and does not take it.
        ///
        /// ```zig
        /// const token = try parser.peek() orelse return;
        /// ```
        ///
        /// Returns the token, or `null` at the end.
        ///
        /// Errors: those of the lexer. They are also recorded.
        pub fn peek(
            /// The parser.
            parser: *Self,
        ) Tokens.Error!?Token {
            if (parser.lookahead == null) {
                parser.lookahead = parser.lexer.next() catch |err| {
                    switch (err) {
                        error.UnknownByte => parser.report(parser.lexer.index, "a byte that starts a token", ""),
                        error.Unterminated => parser.report(parser.lexer.index, "the end of this token", ""),
                    }
                    return err;
                };
            }

            return parser.lookahead;
        }

        /// Is `peek`, and tells in the diagnostic of a lexer error what could
        /// start a token in the mode of the lexer.
        ///
        /// ```zig
        /// const token = try parser.peekExpecting(.{ .start = "a name", .value = "a closing quote" });
        /// ```
        ///
        /// Returns the token, or `null` at the end.
        ///
        /// Errors: those of `peek`.
        pub fn peekExpecting(
            /// The parser.
            parser: *Self,
            /// One text for each mode.
            comptime expected: std.enums.EnumFieldStruct(Tokens.LexerMode, []const u8, null),
        ) Tokens.Error!?Token {
            const count = parser.error_count;
            return parser.peek() catch |err| {
                // A full `diagnostics` got no new one.
                if (parser.error_count > count) {
                    parser.diagnostics[count].expected = switch (parser.lexer.mode) {
                        inline else => |mode| @field(expected, @tagName(mode)),
                    };
                }
                return err;
            };
        }

        /// Takes the next token.
        ///
        /// ```zig
        /// while (try parser.next()) |_| count += 1;
        /// ```
        ///
        /// Returns the token, or `null` at the end.
        ///
        /// Errors: those of `peek`.
        pub fn next(
            /// The parser.
            parser: *Self,
        ) Tokens.Error!?Token {
            const token = try parser.peek();
            parser.lookahead = null;

            return token;
        }

        /// Takes the next token if it has this kind.
        ///
        /// ```zig
        /// const is_negative = try parser.accept(.minus) != null;
        /// ```
        ///
        /// Returns the token that it took, or `null`.
        ///
        /// Errors: those of `peek`.
        pub fn accept(
            /// The parser.
            parser: *Self,
            /// The kind to take.
            kind: Kind,
        ) Tokens.Error!?Token {
            const token = try parser.peek() orelse return null;
            if (token.kind != kind) return null;
            parser.lookahead = null;

            return token;
        }

        /// Takes the next token, which must have this kind.
        ///
        /// ```zig
        /// _ = try parser.expect(.close, "a `]`");
        /// ```
        ///
        /// Returns the token.
        ///
        /// Errors:
        /// - `error.UnexpectedToken`: another token, or the end. The parser keeps
        ///   the token, and records `expected`.
        /// - Those of `peek`.
        pub fn expect(
            /// The parser.
            parser: *Self,
            /// The kind that the grammar needs.
            kind: Kind,
            /// What the diagnostic says, such as `a name`.
            comptime expected: []const u8,
        ) (Tokens.Error || error{
            /// The next token has another kind.
            UnexpectedToken,
        })!Token {
            if (try parser.accept(kind)) |token| return token;
            const offset = if (parser.lookahead) |token| token.start else parser.lexer.text.len;
            parser.report(offset, expected, "");

            return error.UnexpectedToken;
        }

        /// Counts one level of nesting. Call it before you read a part that can
        /// hold itself, so that a text cannot use all the stack.
        ///
        /// ```zig
        /// try parser.enter();
        /// defer parser.leave();
        /// ```
        ///
        /// Errors:
        /// - `error.TooDeep`: `depth` is `depth_max`.
        pub fn enter(
            /// The parser.
            parser: *Self,
        ) error{
            /// The text is nested too many times.
            TooDeep,
        }!void {
            if (parser.depth >= parser.depth_max) {
                const offset = if (parser.lookahead) |token| token.start else parser.lexer.index;
                parser.report(offset, "less nesting", "");
                return error.TooDeep;
            }
            parser.depth += 1;
        }

        /// Ends the level that the last `enter` counted.
        ///
        /// ```zig
        /// defer parser.leave();
        /// ```
        pub fn leave(
            /// The parser. Its `depth` is not 0.
            parser: *Self,
        ) void {
            std.debug.assert(parser.depth > 0);
            parser.depth -= 1;
        }

        /// Takes tokens up to and with one of these kinds, so that the parser can
        /// continue after an error and find more of them. It records nothing.
        ///
        /// ```zig
        /// // After a wrong token, continue at the next statement.
        /// if (parser.expect(.name, "a name")) |_| {} else |_| parser.skipPast(&.{.semicolon});
        /// ```
        pub fn skipPast(
            /// The parser.
            parser: *Self,
            /// The kinds that end the part with the error.
            comptime kinds: []const Kind,
        ) void {
            // Each turn takes one byte or more.
            while (true) { // lint:allow unbounded_loops: the lexer reaches the end.
                const token = parser.lookahead orelse parser.lexer.next() catch {
                    // The lexer stays at the wrong bytes, so move past one.
                    parser.lexer.index += 1;
                    continue;
                } orelse return;
                parser.lookahead = null;
                for (kinds) |kind| {
                    if (token.kind == kind) return;
                }
            }
        }

        /// Records an error of your grammar, such as a name that is there two times.
        /// A full `diagnostics` gets no more.
        ///
        /// ```zig
        /// parser.report(token.start, "a name that is new", "");
        /// return error.DuplicateName;
        /// ```
        pub fn report(
            /// The parser.
            parser: *Self,
            /// The index of the wrong byte in the text. It can be the length.
            offset: usize,
            /// What the parser expected, or empty.
            comptime expected: []const u8,
            /// A field or a name of the program, or empty.
            comptime name: []const u8,
        ) void {
            if (parser.error_count == parser.diagnostics.len) return;
            parser.diagnostics[parser.error_count] = .init(.of(parser.lexer.text, offset), expected, name);
            parser.error_count += 1;
        }
    };
}
