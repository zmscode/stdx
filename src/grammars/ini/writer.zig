//! Writes a struct as an INI text.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const value_text = @import("../value.zig");
const SectionOf = @import("shape.zig").SectionOf;

/// The longest text of one value that `write` formats, in bytes. Text fields have
/// no limit.
pub const value_len_max = value_text.len_max;

/// Why `write` refused a struct.
pub const WriteError = Io.Writer.Error || error{
    /// The text of a number or of a value with `format` is longer than
    /// `value_len_max`.
    ValueTooLong,
    /// A float that is not finite, or an enum value with no name.
    InvalidValue,
    /// A text is not UTF-8.
    InvalidUtf8,
};

/// Writes a struct as an INI text. First come the keys of the struct, and then one
/// section for each struct field. `parse` reads it into the same values.
///
/// A `null` key gives `key =`, and the empty text of an optional gives `key = ""`.
/// A `null` section gives no lines, so `parse` gives its default. A value gets
/// quotes when it has a blank at an end, a line end or a quote at its start.
///
/// ```zig
/// try stdx.grammars.ini.write(out, .{ .name = "demo", .server = .{ .port = 81 } });
/// ```
///
/// Errors: those of `WriteError`. For each but `error.WriteFailed`, `out` gets
/// nothing.
pub fn write(
    /// Gets the text. The function does not flush it.
    out: *Io.Writer,
    /// A struct.
    settings: anytype,
) WriteError!void {
    const info = @typeInfo(@TypeOf(settings)).@"struct";
    // Checks each value first, so that a wrong one leaves `out` as it was.
    try check(settings);

    var has_text = false;
    inline for (info.field_names, info.field_types) |name, Field| {
        if (SectionOf(Field) == null) {
            try writeKey(out, name, @field(settings, name));
            has_text = true;
        }
    }
    inline for (info.field_names, info.field_types) |name, Field| {
        if (SectionOf(Field) != null) {
            const section: ?SectionOf(Field).? = @field(settings, name);
            if (section) |present| {
                if (has_text) try out.writeByte('\n');
                try writeSection(out, name, present);
                has_text = true;
            }
        }
    }
}

/// Fails for the first value that has no text which `parse` accepts.
fn check(
    /// A struct of keys and sections.
    settings: anytype,
) WriteError!void {
    const info = @typeInfo(@TypeOf(settings)).@"struct";
    inline for (info.field_names, info.field_types) |name, Field| {
        if (SectionOf(Field)) |Section| {
            const section: ?Section = @field(settings, name);
            if (section) |present| try check(present);
        } else {
            var buffer: [value_len_max]u8 = undefined;
            const text = try value_text.format(&buffer, @field(settings, name));
            if (!std.unicode.utf8ValidateSlice(text)) return error.InvalidUtf8;
        }
    }
}

/// Writes a section header and its keys.
fn writeSection(
    /// Gets the lines.
    out: *Io.Writer,
    /// The name of the section.
    comptime title: []const u8,
    /// A struct of keys.
    section: anytype,
) WriteError!void {
    comptime checkName(title, "]\n");
    try out.writeAll("[" ++ title ++ "]\n");
    const info = @typeInfo(@TypeOf(section)).@"struct";
    inline for (info.field_names, info.field_types) |name, Field| {
        if (SectionOf(Field) != null) @compileError("ini: a section cannot hold the section " ++ name);
        try writeKey(out, name, @field(section, name));
    }
}

/// Writes one `key = value` line.
fn writeKey(
    /// Gets the line.
    out: *Io.Writer,
    /// The key.
    comptime key: []const u8,
    /// Its value.
    value: anytype,
) WriteError!void {
    comptime checkName(key, "=\n");
    if (comptime (key[0] == '[' or key[0] == ';' or key[0] == '#')) {
        @compileError("ini: a key cannot start with " ++ key[0..1]);
    }
    const Field = @TypeOf(value);
    const is_null = switch (@typeInfo(Field)) {
        .null => true,
        .optional => value == null,
        // lint:allow switch_else: each other type has a value.
        else => false,
    };
    try out.writeAll(key ++ " =");
    if (is_null) return out.writeByte('\n');

    var buffer: [value_len_max]u8 = undefined;
    const text = try value_text.format(&buffer, value);
    // No value is `null` or a default, so empty text of another type has quotes.
    const is_plain_text = Field == []const u8 or Field == []u8 or Field == [:0]const u8;
    if (text.len == 0) {
        if (!is_plain_text) try out.writeAll(" \"\"");
        return out.writeByte('\n');
    }
    try out.writeByte(' ');
    try writeValue(out, text);
    try out.writeByte('\n');
}

/// Writes a value that is not empty, with quotes when it needs them.
fn writeValue(
    /// Gets the value.
    out: *Io.Writer,
    /// The text.
    text: []const u8,
) Io.Writer.Error!void {
    const needs_quotes = std.mem.findScalar(u8, " \t\"", text[0]) != null or
        std.mem.findScalar(u8, " \t", text[text.len - 1]) != null or
        std.mem.findAny(u8, text, "\r\n") != null;
    if (!needs_quotes) return out.writeAll(text);

    try out.writeByte('"');
    try syntax.writeEscaped(out, text, &.{
        .{ .byte = '"', .text = "\\\"" },
        .{ .byte = '\\', .text = "\\\\" },
        .{ .byte = '\n', .text = "\\n" },
        .{ .byte = '\r', .text = "\\r" },
        .{ .byte = '\t', .text = "\\t" },
    });
    try out.writeByte('"');
}

/// Stops the build for a name that the reader cannot read.
fn checkName(
    /// The name of a field.
    comptime name: []const u8,
    /// The bytes that the name cannot have.
    comptime refused: []const u8,
) void {
    @setEvalBranchQuota(10_000);
    const blanks = " \t\r";
    if (name.len == 0 or std.mem.findAny(u8, name, refused) != null or
        std.mem.findScalar(u8, blanks, name[0]) != null or
        std.mem.findScalar(u8, blanks, name[name.len - 1]) != null)
    {
        @compileError("ini: a file cannot hold the name " ++ name);
    }
}
