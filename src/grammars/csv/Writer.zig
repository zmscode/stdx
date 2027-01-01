//! Rows of delimited text, to a `std.Io.Writer`.
//!
//! A field gets quotes only when it needs them. A `Reader` with the same
//! delimiter reads each field back with the same bytes.

const std = @import("std");
const Io = std.Io;
const mem = @import("../../mem/mem.zig");
const syntax = @import("../../syntax/syntax.zig");

/// The writer type, which is this file.
const Writer = @This();

/// Gets the text. Flush it after the last row.
out: *Io.Writer,
/// The byte between two fields. It is not `"`, `\r` or `\n`.
delimiter: u8 = ',',
/// The bytes at the end of each row.
line_end: LineEnd = .lf,

/// The bytes at the end of a row.
///
/// ```zig
/// const csv: stdx.grammars.csv.Writer = .{ .out = out, .line_end = .crlf };
/// ```
pub const LineEnd = enum {
    /// `\n`.
    lf,
    /// `\r\n`, as RFC 4180 gives it.
    crlf,
};

/// The errors of `writeRecord`.
pub const RecordError = Io.Writer.Error || error{
    /// A value with `format` gives more than `value_len_max` bytes.
    ValueTooLong,
};

/// The longest text of one value with `format`, in bytes.
pub const value_len_max = 512;

/// Writes one row.
///
/// ```zig
/// const csv: stdx.grammars.csv.Writer = .{ .out = out };
/// try csv.writeRow(&.{ "name", "note" });
/// try csv.writeRow(&.{ "Ada", "first, and \"best\"" }); // Ada,"first, and ""best"""
/// ```
///
/// Errors:
/// - `error.WriteFailed`: `out` refused.
pub fn writeRow(
    /// The writer.
    writer: Writer,
    /// The text of each field, which can hold any bytes. There is one field or
    /// more. The function asserts this.
    fields: []const []const u8,
) Io.Writer.Error!void {
    std.debug.assert(fields.len > 0);
    for (fields, 0..) |field, index| {
        if (index > 0) try writer.out.writeByte(writer.delimiter);
        // A line with no bytes is not a row, so one empty field has quotes.
        try writer.writeField(field, fields.len == 1 and field.len == 0);
    }
    try writer.endRow();
}

/// Writes the names of the fields of `T` as the first row, for `writeRecord`.
///
/// ```zig
/// try csv.writeHeader(User); // name,age
/// ```
///
/// Errors:
/// - `error.WriteFailed`: `out` refused.
pub fn writeHeader(
    /// The writer.
    writer: Writer,
    /// A struct with one field or more.
    comptime T: type,
) Io.Writer.Error!void {
    const names: []const []const u8 = comptime std.meta.fieldNames(T);
    try writer.writeRow(names);
}

/// Writes the fields of a struct as one row, in the order of their declaration.
/// `Reader.records` can read the row. Two values can change: `null` and empty
/// text are both an empty cell.
///
/// A field can be text, a `bool`, a number, an enum, a type with `format`,
/// `std.Io.Duration`, `stdx.mem.ByteSize`, or an optional of these. `null` gives
/// an empty cell. An enum value must have a name, or the program stops.
///
/// `record` is a struct with one field or more.
///
/// ```zig
/// try csv.writeRecord(User{ .name = "Ada", .age = 36 }); // Ada,36
/// ```
///
/// Errors:
/// - `error.ValueTooLong`: the text of a number or of a value with `format` is
///   longer than `value_len_max`. Then `out` gets nothing.
/// - `error.WriteFailed`: `out` refused.
pub fn writeRecord(
    /// The writer.
    writer: Writer,
    /// A struct with one field or more.
    record: anytype,
) RecordError!void {
    const names = comptime std.meta.fieldNames(@TypeOf(record));
    // Checks each value first, so that a wrong one leaves no part of a row.
    inline for (names) |name| {
        var buffer: [value_len_max]u8 = undefined;
        _ = try render(&buffer, @field(record, name));
    }
    inline for (names, 0..) |name, index| {
        if (index > 0) try writer.out.writeByte(writer.delimiter);
        var buffer: [value_len_max]u8 = undefined;
        const text = try render(&buffer, @field(record, name));
        try writer.writeField(text, names.len == 1 and text.len == 0);
    }
    try writer.endRow();
}

/// Writes one field, with quotes when it needs them or `quote` is true.
fn writeField(
    /// The writer.
    writer: Writer,
    /// The text of the field.
    field: []const u8,
    /// Puts quotes also when the text does not need them.
    quote: bool,
) Io.Writer.Error!void {
    const special = [_]u8{ writer.delimiter, '"', '\r', '\n' };
    const needs_quotes = quote or
        std.mem.findAny(u8, field, &special) != null or
        // Without quotes, `Reader` removes this mark from the first field.
        std.mem.startsWith(u8, field, "\xEF\xBB\xBF");
    if (!needs_quotes) return writer.out.writeAll(field);

    try writer.out.writeByte('"');
    try syntax.writeEscaped(writer.out, field, &.{.{ .byte = '"', .text = "\"\"" }});
    try writer.out.writeByte('"');
}

/// Writes the end of a row.
fn endRow(
    /// The writer.
    writer: Writer,
) Io.Writer.Error!void {
    try writer.out.writeAll(switch (writer.line_end) {
        .lf => "\n",
        .crlf => "\r\n",
    });
}

/// Gives the text of one value. It is `value` itself, or is in `buffer`.
fn render(
    /// Holds the text, when `value` is not text.
    buffer: *[value_len_max]u8,
    /// The value of one struct field.
    value: anytype,
) error{
    /// The text of a number or a size does not fit in the value buffer.
    ValueTooLong,
}![]const u8 {
    const T = @TypeOf(value);
    if (T == []const u8 or T == []u8 or T == [:0]const u8) return value;
    if (T == bool) return if (value) "true" else "false";
    if (T == Io.Duration or T == mem.ByteSize) return print(buffer, "{f}", .{value});

    switch (@typeInfo(T)) {
        .optional => return if (value) |present| render(buffer, present) else "",
        .int, .float => return print(buffer, "{d}", .{value}),
        .@"enum" => {
            if (@hasDecl(T, "format")) return print(buffer, "{f}", .{value});
            return @tagName(value);
        },
        .@"struct", .@"union" => return print(buffer, "{f}", .{value}),
        // A string literal is a pointer to an array.
        .pointer => return value,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => @compileError("csv: unsupported type " ++ @typeName(T)),
    }
}

/// Prints a value into `buffer`.
fn print(
    /// Gets the text.
    buffer: *[value_len_max]u8,
    /// The format string.
    comptime format: []const u8,
    /// The values of the format string.
    args: anytype,
) error{
    /// The text does not fit in `buffer`.
    ValueTooLong,
}![]const u8 {
    return std.fmt.bufPrint(buffer, format, args) catch error.ValueTooLong;
}
