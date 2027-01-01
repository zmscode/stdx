//! Reads an INI text into a struct.

const std = @import("std");
const Allocator = std.mem.Allocator;
const fmt = @import("../../fmt/fmt.zig");
const syntax = @import("../../syntax/syntax.zig");
const lexer_module = @import("lexer.zig");
const SectionOf = @import("shape.zig").SectionOf;
const Lexer = lexer_module.Lexer;
const Parser = syntax.Parser(Lexer);

/// The options of `parse`.
///
/// ```zig
/// var diagnostic: stdx.syntax.Diagnostic = .{};
/// const options: stdx.grammars.ini.Options = .{ .diagnostic = &diagnostic, .allow_unknown = true };
/// ```
pub const Options = struct {
    /// Gets the place of an error. It never holds text of the input.
    diagnostic: ?*syntax.Diagnostic = null,
    /// Skips a key or a section that the struct does not have.
    allow_unknown: bool = false,
};

/// Why `parse` refused a text.
pub const ParseError = Allocator.Error || error{
    /// A line has a byte that cannot be there.
    UnknownByte,
    /// The text ends inside quotes.
    Unterminated,
    /// A line lacks a part, such as the `=` or the `]`.
    UnexpectedToken,
    /// A value in quotes has a `\` before a byte with no meaning, or a line end.
    InvalidEscape,
    /// The text is not UTF-8.
    InvalidUtf8,
    /// The text has 4 GiB or more.
    TooLong,
    /// The struct does not have the section.
    UnknownSection,
    /// The struct does not have the key.
    UnknownKey,
    /// A section is in the text two times.
    DuplicateSection,
    /// A key is in its section two times.
    DuplicateKey,
    /// A field with no default, which is not optional, has no key.
    MissingKey,
    /// A value does not fit the type of its field.
    InvalidValue,
};

/// The mark that some programs put at the start of a UTF-8 file.
const byte_order_mark = "\xEF\xBB\xBF";

/// Reads an INI text into a struct.
///
/// A field with a struct type is a section, but a type with `parse`,
/// `std.Io.Duration` and `stdx.mem.ByteSize` are values. Each other field is a key,
/// with the types of `stdx.fmt.parseValue` and optionals of these. Keys before the
/// first section set the fields of `T`. A key with no value gives `null` to an
/// optional field, the empty text to a `[]const u8` field, and the default to
/// another field.
///
/// ```zig
/// const settings = try stdx.grammars.ini.parse(Settings, arena, text, .{});
/// ```
///
/// Returns the struct. Its text points into `text` or into `arena`.
///
/// Errors: those of `ParseError`.
pub fn parse(
    /// A struct.
    comptime T: type,
    /// Holds a value that has escapes. The function does not free it, so use an
    /// arena.
    arena: Allocator,
    /// The text of the file. Keep it while you use the result.
    text: []const u8,
    /// The diagnostic, and what to do with an unknown name.
    options: Options,
) ParseError!T {
    try checkUtf8(text, options.diagnostic);
    var found: [1]syntax.Diagnostic = .{.{}};
    var lexer: Lexer = try .init(text, .line);
    if (std.mem.startsWith(u8, text, byte_order_mark)) lexer.index = byte_order_mark.len;
    var reader: Reader(T) = .{
        .parser = .init(lexer, &found),
        .arena = arena,
        .allow_unknown = options.allow_unknown,
    };
    errdefer if (options.diagnostic) |diagnostic| {
        diagnostic.* = found[0];
    };

    return reader.read();
}

/// Refuses a text that is not UTF-8, at its first wrong byte.
fn checkUtf8(
    /// The text.
    text: []const u8,
    /// Gets the place.
    diagnostic: ?*syntax.Diagnostic,
) error{
    /// The text is not UTF-8.
    InvalidUtf8,
}!void {
    if (std.unicode.utf8ValidateSlice(text)) return;
    var index: usize = 0;
    // Each turn moves past one character.
    while (index < text.len) {
        const length = std.unicode.utf8ByteSequenceLength(text[index]) catch break;
        if (length > text.len - index) break;
        if (!std.unicode.utf8ValidateSlice(text[index..][0..length])) break;
        index += length;
    }
    if (diagnostic) |found| found.* = .init(.of(text, index), "UTF-8", "");

    return error.InvalidUtf8;
}

/// The value of one key line.
const Value = struct {
    /// The text, without quotes and escapes.
    text: []const u8,
    /// `true` when it was in quotes, so that empty text is a value.
    is_quoted: bool,
    /// The index of its first byte in the input.
    offset: usize,
};

/// The state of one call of `parse`.
fn Reader(
    /// The struct of the result.
    comptime T: type,
) type {
    const info = @typeInfo(T).@"struct";
    const field_count = info.field_names.len;
    // The largest number of fields of a section.
    const section_len = comptime len: {
        var largest: usize = 0;
        for (info.field_types) |Field| {
            const Section = SectionOf(Field) orelse continue;
            largest = @max(largest, @typeInfo(Section).@"struct".field_names.len);
        }
        break :len largest;
    };

    return struct {
        /// Gives the tokens.
        parser: Parser,
        /// Holds a value that has escapes.
        arena: Allocator,
        /// Skips an unknown name.
        allow_unknown: bool,
        /// The result. A field is set when `seen` says so.
        result: T = undefined,
        /// The keys and the sections of `T` that the text has.
        seen: [field_count]bool = @splat(false),
        /// The keys of each section that the text has.
        seen_keys: [field_count][section_len]bool = @splat(@splat(false)),
        /// The field of the current section, `null` before the first one, or
        /// `field_count` for a section that the reader skips.
        section: ?usize = null,

        const Self = @This();

        /// Reads the whole text.
        fn read(
            /// The state.
            self: *Self,
        ) ParseError!T {
            // Each turn takes one line or more.
            while (try self.peek()) |token| {
                switch (token.kind) {
                    .section_open => try self.readSection(),
                    .key => try self.readKey(),
                    // The lexer gives no other kind at the start of a line.
                    .section_name, .section_close, .equals, .value, .quoted, .line_end => unreachable,
                }
            }
            inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
                if (SectionOf(Field)) |Section| {
                    if (self.seen[index]) {
                        const target: *Section = if (@typeInfo(Field) == .optional)
                            &@field(self.result, name).?
                        else
                            &@field(self.result, name);
                        try self.fill(Section, target, &self.seen_keys[index], false);
                    } else {
                        try self.fillSection(Section, Field, name, index);
                    }
                }
            }
            try self.fill(T, &self.result, &self.seen, true);

            return self.result;
        }

        /// Gives the next token. A wrong byte gets a text that fits its place.
        fn peek(
            /// The state.
            self: *Self,
        ) Lexer.Error!?Lexer.Token {
            return self.parser.peek() catch |err| {
                self.parser.diagnostics[0].expected = switch (self.parser.lexer.mode) {
                    .line => "a key, a section or a comment",
                    .section => "a `]`",
                    .after_key => "a `=`",
                    .value => "a closing quote",
                    .after_value => "a line end",
                };
                return err;
            };
        }

        /// Takes the next token, which must have this kind.
        fn expect(
            /// The state.
            self: *Self,
            /// The kind.
            kind: lexer_module.Kind,
            /// What the diagnostic says.
            comptime expected: []const u8,
        ) ParseError!Lexer.Token {
            _ = try self.peek();

            return self.parser.expect(kind, expected);
        }

        /// Reads a section header, and makes its section the current one.
        fn readSection(
            /// The state.
            self: *Self,
        ) ParseError!void {
            const open = try self.expect(.section_open, "a `[`");
            const token = try self.expect(.section_name, "the name of a section");
            _ = try self.expect(.section_close, "a `]`");
            const title = std.mem.trim(u8, self.parser.lexer.slice(token), " \t\r");

            inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
                if (SectionOf(Field)) |Section| {
                    if (std.mem.eql(u8, title, name)) {
                        if (self.seen[index]) return self.fail(error.DuplicateSection, open.start, "one section with this name", name);
                        self.seen[index] = true;
                        self.section = index;
                        if (@typeInfo(Field) == .optional) @field(self.result, name) = @as(Section, undefined);
                        return;
                    }
                }
            }
            if (!self.allow_unknown) return self.fail(error.UnknownSection, token.start, "a section of the program", "");
            self.section = field_count;
        }

        /// Reads a key line, and sets its field.
        fn readKey(
            /// The state.
            self: *Self,
        ) ParseError!void {
            const token = try self.expect(.key, "a key");
            const key = std.mem.trimEnd(u8, self.parser.lexer.slice(token), " \t\r");
            _ = try self.expect(.equals, "a `=`");
            const value = try self.readValue();

            const section = self.section orelse {
                return self.setKey(T, &self.result, &self.seen, key, token.start, value);
            };
            inline for (info.field_names, info.field_types, 0..) |name, Field, index| {
                if (SectionOf(Field)) |Section| {
                    if (section == index) {
                        const target: *Section = if (@typeInfo(Field) == .optional)
                            &@field(self.result, name).?
                        else
                            &@field(self.result, name);
                        return self.setKey(Section, target, &self.seen_keys[index], key, token.start, value);
                    }
                }
            }
        }

        /// Reads what follows a `=`.
        fn readValue(
            /// The state.
            self: *Self,
        ) ParseError!Value {
            const empty: Value = .{ .text = "", .is_quoted = false, .offset = self.parser.lexer.index };
            const token = try self.peek() orelse return empty;
            _ = try self.parser.next();
            const text = self.parser.lexer.slice(token);
            switch (token.kind) {
                .line_end => return .{ .text = "", .is_quoted = false, .offset = token.start },
                .value => return .{ .text = std.mem.trimEnd(u8, text, " \t\r"), .is_quoted = false, .offset = token.start },
                .quoted => return .{ .text = try self.unescape(text, token.start), .is_quoted = true, .offset = token.start },
                // The lexer gives no other kind after a `=`.
                .section_open, .section_name, .section_close, .key, .equals => unreachable,
            }
        }

        /// Gives the text between the quotes, with its escapes changed.
        fn unescape(
            /// The state.
            self: *Self,
            /// The token, with the quotes.
            token: []const u8,
            /// The index of the token in the input.
            start: usize,
        ) ParseError![]const u8 {
            const body = token[1 .. token.len - 1];
            if (std.mem.findScalar(u8, body, '\n')) |at| {
                return self.fail(error.InvalidEscape, start + 1 + at, "a closing quote on this line", "");
            }
            if (std.mem.findScalar(u8, body, '\\') == null) return body;

            const out = try self.arena.alloc(u8, body.len);
            var len: usize = 0;
            var index: usize = 0;
            // Each turn takes one byte or two.
            while (index < body.len) : (index += 1) {
                var byte = body[index];
                if (byte == '\\') {
                    index += 1;
                    byte = switch (body[index]) {
                        'n' => '\n',
                        'r' => '\r',
                        't' => '\t',
                        '"', '\\' => body[index],
                        // lint:allow switch_else: each other byte has no meaning.
                        else => return self.fail(error.InvalidEscape, start + index, "a known escape", ""),
                    };
                }
                out[len] = byte;
                len += 1;
            }
            return out[0..len];
        }

        /// Sets the field of a key.
        fn setKey(
            /// The state.
            self: *Self,
            /// The struct of the section.
            comptime Section: type,
            /// Gets the value.
            target: *Section,
            /// The keys of the section that the text has.
            seen: []bool,
            /// The key.
            key: []const u8,
            /// The index of the key in the input.
            offset: usize,
            /// The value.
            value: Value,
        ) ParseError!void {
            const fields = @typeInfo(Section).@"struct";
            inline for (fields.field_names, fields.field_types, fields.field_attrs, 0..) |name, Field, attributes, index| {
                if (SectionOf(Field) == null) {
                    if (std.mem.eql(u8, key, name)) {
                        if (seen[index]) return self.fail(error.DuplicateKey, offset, "one key with this name", name);
                        seen[index] = true;
                        @field(target, name) = convert(Field, value, attributes.defaultValue(Field)) catch {
                            return self.fail(error.InvalidValue, value.offset, "a value of the type of the field", name);
                        };
                        return;
                    }
                }
            }
            if (!self.allow_unknown) return self.fail(error.UnknownKey, offset, "a key of the program", "");
        }

        /// Fills a section that the text does not have.
        fn fillSection(
            /// The state.
            self: *Self,
            /// The struct of the section.
            comptime Section: type,
            /// The type of the field.
            comptime Field: type,
            /// The name of the field.
            comptime name: []const u8,
            /// The index of the field.
            index: usize,
        ) ParseError!void {
            const attributes = info.field_attrs[std.meta.fieldIndex(T, name).?];
            if (attributes.defaultValue(Field)) |default| {
                @field(self.result, name) = default;
            } else if (@typeInfo(Field) == .optional) {
                @field(self.result, name) = null;
            } else {
                var section: Section = undefined;
                try self.fill(Section, &section, &self.seen_keys[index], false);
                @field(self.result, name) = section;
            }
            self.seen[index] = true;
        }

        /// Gives each key that the text does not have its default, or `null`.
        fn fill(
            /// The state.
            self: *Self,
            /// The struct.
            comptime Section: type,
            /// Gets the values.
            target: *Section,
            /// The keys that the text has.
            seen: []const bool,
            /// `true` for `T`, whose section fields are already set.
            comptime is_top: bool,
        ) ParseError!void {
            const fields = @typeInfo(Section).@"struct";
            inline for (fields.field_names, fields.field_types, fields.field_attrs, 0..) |name, Field, attributes, index| {
                if (SectionOf(Field) != null and !is_top) {
                    @compileError("ini: a section cannot hold the section " ++ name);
                }
                if (SectionOf(Field) == null and !seen[index]) {
                    if (attributes.defaultValue(Field)) |default| {
                        @field(target, name) = default;
                    } else if (@typeInfo(Field) == .optional) {
                        @field(target, name) = null;
                    } else {
                        return self.fail(error.MissingKey, self.parser.lexer.text.len, "this key", name);
                    }
                }
            }
        }

        /// Records an error, and gives it.
        fn fail(
            /// The state.
            self: *Self,
            /// The error.
            comptime err: ParseError,
            /// The index of the wrong byte.
            offset: usize,
            /// What the reader expected.
            comptime expected: []const u8,
            /// The field, or empty.
            comptime name: []const u8,
        ) ParseError {
            self.parser.report(offset, expected, name);

            return err;
        }
    };
}

/// Reads the value of one key into the type of its field.
fn convert(
    /// The type of the field.
    comptime Field: type,
    /// The value.
    value: Value,
    /// The default of the field, or `null` when it has none.
    default: ?Field,
) !Field {
    const Child, const optional = switch (@typeInfo(Field)) {
        .optional => |wrapped| .{ wrapped.child, true },
        // lint:allow switch_else: each other type is not optional.
        else => .{ Field, false },
    };
    // A key with no value is `null`. The text `""` is a value.
    if (value.text.len == 0 and !value.is_quoted) {
        if (optional) return null;
        if (Field != []const u8) {
            if (default) |found| return found;
        }
    }

    return try fmt.parseValue(Child, value.text);
}
