//! Rows of delimited text, to a `std.Io.Writer`.
//!
//! A field gets quotes only when it needs them. A `Reader` with the same
//! delimiter reads each field back with the same bytes.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const value_text = @import("../value.zig");

// docs:context var out: *std.Io.Writer = undefined;
// docs:context const csv: stdx.grammars.csv.Writer = undefined;
// docs:context const User = struct { name: []const u8, age: u8 };
// docs:context const Sale = struct { item: []const u8, price: u32 };
// docs:context var table: std.MultiArrayList(Sale) = undefined;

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
    /// A float that is not finite, an enum value with no name, or an IPv6 address
    /// with a flow or an interface.
    InvalidValue,
    /// A value with `format` gives more than `value_len_max` bytes.
    ValueTooLong,
};

/// The longest text of one value with `format`, and of one number, in bytes.
pub const value_len_max = value_text.len_max;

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
/// `Reader.records` can read the row.
///
/// A field can be text, a `bool`, a number, an enum, a type with `format`,
/// `std.Io.Duration`, `stdx.mem.ByteSize`, or an optional of these. `null` gives
/// an empty cell, and the empty text of an optional gives `""`. In a file of one
/// column, both read back as `null`.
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
/// - `error.InvalidValue`: a float that is not finite, or an enum value with no
///   name, which `Reader.records` does not accept. Then `out` gets nothing.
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
        _ = try value_text.format(&buffer, @field(record, name));
    }
    inline for (names, 0..) |name, index| {
        if (index > 0) try writer.out.writeByte(writer.delimiter);
        var buffer: [value_len_max]u8 = undefined;
        const value = @field(record, name);
        const text = try value_text.format(&buffer, value);
        // `""` is the empty text of an optional, and nothing is `null`.
        const is_empty_text = text.len == 0 and switch (@typeInfo(@TypeOf(value))) {
            .optional => value != null,
            // lint:allow switch_else: each other type has no `null`.
            else => false,
        };
        try writer.writeField(text, is_empty_text or (names.len == 1 and text.len == 0));
    }
    try writer.endRow();
}

/// Writes the names of the fields of `T`, then one row for each item of a list.
/// `Reader.columns` can read the rows.
///
/// ```zig
/// try csv.writeColumns(Sale, table);
/// ```
///
/// Errors: those of `writeRecord`. The rows before the wrong one are written.
pub fn writeColumns(
    /// The writer.
    writer: Writer,
    /// A struct with one field or more.
    comptime T: type,
    /// The list. The function does not change it.
    table: std.MultiArrayList(T),
) RecordError!void {
    try writer.writeHeader(T);
    for (0..table.len) |index| try writer.writeRecord(table.get(index));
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
