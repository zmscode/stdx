//! Rows of delimited text, from a `std.Io.Reader`.
//!
//! The reader does not allocate. One row lives in the buffers of the caller until
//! the next call of `next`.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const records_module = @import("records.zig");

/// The reader type, which is this file.
const Reader = @This();

/// Gives the text.
source: *Io.Reader,
/// The bytes of one row, without quotes and delimiters.
record: []u8,
/// The fields of one row. Each one is a part of `record`.
fields: [][]const u8,
/// The byte between two fields.
delimiter: u8,
/// Gets the place of an error, when it is not `null`.
diagnostic: ?*syntax.Diagnostic = null,
/// The line on which the last row starts. The first line is 1. After an error,
/// it is the line of the row with the error.
line: usize = 0,
/// The number of line ends that the reader has read.
line_ends: usize = 0,
/// The number of bytes that the reader took from the source.
offset: u64 = 0,
/// The offset of the first byte of the current line, without a byte order mark.
line_start: u64 = 0,
/// The bytes of `record` that the current row uses.
record_len: usize = 0,
/// The number of fields of the current row.
field_count: usize = 0,
/// Where the current field starts in `record`.
field_start: usize = 0,
/// `true` while the current field has quotes.
is_quoted: bool = false,
/// The offset before which `readWholeRow` does not look again, because it found
/// a quote there, or no end of the row.
whole_row_from: u64 = 0,

/// The memory for one row.
///
/// ```zig
/// var record: [4096]u8 = undefined;
/// var fields: [16][]const u8 = undefined;
/// const buffers: stdx.grammars.csv.Reader.Buffers = .{ .record = &record, .fields = &fields };
/// ```
pub const Buffers = struct {
    /// Its length is the longest row that the reader accepts, in bytes.
    record: []u8,
    /// Its length is the largest number of fields in a row.
    fields: [][]const u8,
};

/// The options of `init`.
///
/// ```zig
/// // Read a file whose fields have tabs between them.
/// const options: stdx.grammars.csv.Reader.Options = .{ .delimiter = '\t' };
/// ```
pub const Options = struct {
    /// The byte between two fields, such as `;` or a tab. It is not `"`, `\r` or
    /// `\n`.
    delimiter: u8 = ',',
    /// Gets the line and the column of an error, and for a record also the name
    /// of the column. The caller keeps it. The reader writes it only on an error.
    diagnostic: ?*syntax.Diagnostic = null,
};

/// The errors of `next`.
pub const Error = error{
    /// The source failed.
    ReadFailed,
    /// A `"` is in a field with no quotes, text follows the last `"` of a field,
    /// or the input ends inside quotes.
    InvalidQuote,
    /// A row has more bytes than `Buffers.record` holds.
    RecordTooLong,
    /// A row has more fields than `Buffers.fields` holds.
    TooManyFields,
};

/// What ended a field.
const End = enum {
    /// A delimiter, so the row has one more field.
    delimiter,
    /// A `\n` or a `\r\n`.
    line,
    /// The end of the input.
    input,
};

/// One field that the reader has read into `record`.
const Field = struct {
    /// What ended it.
    end: End,
    /// `true` when it has no bytes and no quotes, so a line of it is not a row.
    is_empty: bool,
};

/// The number of bytes that `splitFields` compares at a time.
const block_len = std.simd.suggestVectorLength(u8) orelse 16;

/// The address of an empty field that is `""` in the file. The byte is not part of
/// the field.
const quoted_empty: [1]u8 = .{'"'};

/// The mark that some programs put at the start of a UTF-8 file.
const byte_order_mark = "\xEF\xBB\xBF";

/// Makes a reader.
///
/// ```zig
/// var reader: stdx.grammars.csv.Reader = .init(input, .{ .record = &record, .fields = &fields }, .{
///     .delimiter = '\t',
/// });
/// ```
///
/// Returns the reader. Asserts that the delimiter is permitted.
pub fn init(
    /// Gives the text. It needs a buffer of 1 byte or more. The caller keeps it.
    source: *Io.Reader,
    /// The memory for one row. The caller keeps it.
    buffers: Buffers,
    /// The delimiter.
    options: Options,
) Reader {
    std.debug.assert(options.delimiter != '"');
    std.debug.assert(options.delimiter != '\r' and options.delimiter != '\n');
    return .{
        .source = source,
        .record = buffers.record,
        .fields = buffers.fields,
        .delimiter = options.delimiter,
        .diagnostic = options.diagnostic,
    };
}

/// Reads the next row. A line with no bytes is not a row. A row can end with
/// `\n` or `\r\n`, and a field in quotes can hold both. The last row needs no
/// line end. A `\r` with no `\n` after it is part of a field. The reader removes a
/// UTF-8 byte order mark at the start of the first line.
///
/// ```zig
/// while (try reader.next()) |row| try std.testing.expect(row.len == 3);
/// ```
///
/// Returns the fields of the row, or `null` at the end. The fields are valid until
/// the next call. Do not call it again after an error.
///
/// Errors:
/// - `error.ReadFailed`: the source failed.
/// - `error.InvalidQuote`: a quote is in a wrong place.
/// - `error.RecordTooLong`: the row does not fit in the `record` buffer.
/// - `error.TooManyFields`: the row does not fit in the `fields` buffer.
///
/// An error also fills `Options.diagnostic`, with its line and column.
pub fn next(
    /// The reader.
    reader: *Reader,
) Error!?[]const []const u8 {
    reader.record_len = 0;
    reader.field_count = 0;
    reader.field_start = 0;
    reader.is_quoted = false;
    reader.line = reader.line_ends + 1;

    var field: Field = .{ .end = .delimiter, .is_empty = false };
    // Each turn reads one field or one empty line, and the end of the input stops it.
    while (field.end != .input) {
        field = try reader.readField();
        if (field.end == .delimiter) {
            try reader.endField();
            continue;
        }
        if (!field.is_empty or reader.field_count > 0) return try reader.endRow();
        // A line with no bytes is not a row.
        reader.line = reader.line_ends + 1;
    }

    return null;
}

/// Tells if an empty field was `""` in the file, and not nothing.
///
/// ```zig
/// const row = (try reader.next()).?;
/// const name: ?[]const u8 = if (row[0].len > 0 or stdx.grammars.csv.Reader.isEmptyInQuotes(row[0])) row[0] else null;
/// ```
///
/// Returns `true` only for a field that `next` gave.
pub fn isEmptyInQuotes(
    /// A field of a row.
    field: []const u8,
) bool {
    return field.len == 0 and field.ptr == @as([*]const u8, &quoted_empty);
}

/// Reads the first row as the names of the columns, and gives each later row as
/// a `T`. Each field of `T` takes the column with its name. Other columns are
/// ignored.
///
/// A field of `T` can be text (`[]const u8`), a `bool`, a whole number, a float,
/// an enum, a type with `parse`, `std.Io.Duration`, `std.Io.net.IpAddress`,
/// `stdx.mem.ByteSize`, or an optional of these. An empty cell of an optional
/// gives `null`, but `""` gives the empty text to a `?[]const u8` field. In a file
/// of one column, `""` also gives `null`. An empty cell of another field gives its
/// default. A `[]const u8` field gets the empty text, not its default.
///
/// ```zig
/// var users = try reader.records(struct { name: []const u8, admin: bool = false });
/// while (try users.next()) |user| std.log.info("{s}", .{user.name});
/// ```
///
/// Returns the rows. The result keeps a pointer to the reader.
///
/// Errors:
/// - `error.MissingColumn`: the file has no row, or no column for a field with no
///   default.
/// - `error.DuplicateColumn`: two columns have the name of one field.
/// - Each error of `next`.
pub fn records(
    /// The reader. It must not have read a row.
    reader: *Reader,
    /// A struct. Its field names are the column names.
    comptime T: type,
) records_module.RecordError!records_module.Records(T) {
    return .init(reader);
}

/// Reads the whole file into a list with one array for each field of `T`, so that
/// you can sum or search one column. It reads the file as `records` does, and
/// copies each text.
///
/// ```zig
/// var table = try reader.columns(Sale, gpa, arena, .{ .rows_max = 10_000 });
/// defer table.deinit(gpa);
/// for (table.items(.price)) |price| total += price;
/// ```
///
/// Returns the list. Free it with `deinit(gpa)`. Its text is in `arena`.
///
/// Errors:
/// - `error.TooManyRows`: the file has more rows than `options.rows_max`.
/// - `error.OutOfMemory`.
/// - Each error of `records` and of `Records.next`.
pub fn columns(
    /// The reader. It must not have read a row.
    reader: *Reader,
    /// A struct. Its field names are the column names.
    comptime T: type,
    /// Holds the list.
    gpa: std.mem.Allocator,
    /// Holds the text. Use an arena: the fields are not freed one at a time.
    arena: std.mem.Allocator,
    /// The limit.
    options: records_module.ColumnsOptions,
) records_module.ColumnsError!std.MultiArrayList(T) {
    return records_module.readColumns(T, reader, gpa, arena, options);
}

/// Reads one field, and what ends it.
fn readField(
    /// The reader.
    reader: *Reader,
) Error!Field {
    if (reader.line == 1 and reader.field_count == 0) try reader.skipMark();

    // A part of a mark is the start of a field with no quotes.
    if (reader.record_len == reader.field_start) {
        if (try reader.readWholeRow()) |field| return field;
        const first = try reader.peekByte() orelse return .{ .end = .input, .is_empty = true };
        if (first == '"') {
            reader.toss();
            return reader.readQuoted();
        }
    }

    return reader.readPlain();
}

/// Reads all that is left of a row in one step, when the source holds it and it has
/// no quote. Most rows are so, and this is much faster than a run for each field.
///
/// Returns the last field of the row, or `null` when the row needs the other steps.
/// Then it took nothing.
fn readWholeRow(
    /// The reader, at the start of a field.
    reader: *Reader,
) Error!?Field {
    if (reader.offset < reader.whole_row_from) return null;

    const source = reader.source;
    const stops = [_]u8{ '\n', '"' };
    var chunk = source.buffered();
    var found = syntax.findAnyOf(chunk, stops.len, stops);
    // The row goes past the buffered bytes, so ask for more one time.
    if (found == null and chunk.len < source.buffer.len) {
        source.fillMore() catch |err| switch (err) {
            error.EndOfStream => {},
            error.ReadFailed => return error.ReadFailed,
        };
        chunk = source.buffered();
        found = syntax.findAnyOf(chunk, stops.len, stops);
    }
    const end = found orelse chunk.len;
    if (found == null or chunk[end] == '"') {
        reader.whole_row_from = reader.offset + end + 1;
        try reader.takeFields(chunk[0..end]);
        return null;
    }

    const line = std.mem.trimEnd(u8, chunk[0..end], "\r");
    // Only the `\r` of `\r\n` ends a line. A second one is part of the field.
    const len = @max(line.len, end -| 1);
    // A row that does not fit takes the other steps, which give the error.
    if (len > reader.record.len - reader.record_len) {
        // Do not scan the row again for each of its fields.
        reader.whole_row_from = reader.offset + end + 1;
        return null;
    }

    @memcpy(reader.record[reader.record_len..][0..len], chunk[0..len]);
    try reader.splitFields(len);
    source.toss(end + 1);
    reader.offset += end + 1;
    reader.countLine();

    return reader.plainField(.line);
}

/// Takes each whole field of a part of a row, for a row that has a quote or does
/// not end in the buffered bytes. The other steps then read the rest.
fn takeFields(
    /// The reader, at the start of a field.
    reader: *Reader,
    /// The buffered bytes before the quote, with no line end.
    part: []const u8,
) Error!void {
    // A part that does not fit takes the other steps, which give the error.
    if (part.len > reader.record.len - reader.record_len) return;

    var start: usize = 0;
    for (part, 0..) |byte, at| {
        if (byte != reader.delimiter) {
            // The copy has no delimiters, so the row has all its room.
            reader.record[reader.record_len] = byte;
            reader.record_len += 1;
            continue;
        }
        try reader.endField();
        start = at + 1;
    }
    // The bytes after the last delimiter belong to a field that is not complete.
    reader.record_len = reader.field_start;
    reader.source.toss(start);
    reader.offset += start;
}

/// Ends each field of a copied row but the last one, and moves `record_len` to the
/// end of the row. The delimiters stay between the fields of `record`.
fn splitFields(
    /// The reader.
    reader: *Reader,
    /// The number of bytes of the row that are at `record_len`.
    len: usize,
) Error!void {
    const Block = @Vector(block_len, u8);
    const start = reader.record_len;
    const row = reader.record[start..][0..len];
    const delimiters: Block = @splat(reader.delimiter);
    var index: usize = 0;

    while (row.len - index >= block_len) : (index += block_len) {
        const block: Block = row[index..][0..block_len].*;
        var found: @Int(.unsigned, block_len) = @bitCast(block == delimiters);
        // Each turn clears one bit.
        while (found != 0) : (found &= found - 1) {
            try reader.endFieldAt(start + index + @ctz(found));
        }
    }
    for (row[index..], start + index..) |byte, at| {
        if (byte == reader.delimiter) try reader.endFieldAt(at);
    }
    reader.record_len = start + len;
}

/// Ends the current field before the delimiter at `at`.
fn endFieldAt(
    /// The reader.
    reader: *Reader,
    /// The index of the delimiter in `record`.
    at: usize,
) Error!void {
    reader.record_len = at;
    try reader.endField();
    reader.field_start = at + 1;
}

/// Reads a field with no quotes.
fn readPlain(
    /// The reader.
    reader: *Reader,
) Error!Field {
    const stops = [_]u8{ reader.delimiter, '\n', '\r', '"' };

    // Each turn takes one byte or more.
    while (try reader.take(stops.len, stops)) |stop| {
        if (stop == reader.delimiter) return reader.plainField(.delimiter);
        if (stop == '\n') {
            reader.countLine();
            return reader.plainField(.line);
        }
        if (stop == '"') return reader.fail(error.InvalidQuote, reader.offset - 1, "no quote in a plain field");
        if (try reader.eat('\n')) {
            reader.countLine();
            return reader.plainField(.line);
        }
        // A `\r` with no `\n` after it is part of the field.
        try reader.append('\r');
    }

    return reader.plainField(.input);
}

/// The field with no quotes that ends now.
fn plainField(
    /// The reader.
    reader: *const Reader,
    /// What ended the field.
    end: End,
) Field {
    return .{ .end = end, .is_empty = reader.record_len == reader.field_start };
}

/// Reads a field after its first quote.
fn readQuoted(
    /// The reader.
    reader: *Reader,
) Error!Field {
    // The place of the quote, for a field with no end.
    const quote: syntax.Place = reader.placeAt(reader.offset - 1);
    reader.is_quoted = true;
    const stops = [_]u8{ '"', '\n' };

    // Each turn takes one byte or more.
    while (try reader.take(stops.len, stops)) |stop| {
        if (stop == '\n') {
            try reader.append('\n');
            reader.countLine();
            continue;
        }
        // `""` inside quotes is one quote.
        if (!try reader.eat('"')) return reader.readClose();
        try reader.append('"');
    }
    if (reader.diagnostic) |diagnostic| diagnostic.* = .init(quote, "a closing quote", "");

    return error.InvalidQuote;
}

/// Reads what is after the last quote of a field.
fn readClose(
    /// The reader.
    reader: *Reader,
) Error!Field {
    const at = reader.offset;
    const byte = try reader.peekByte() orelse return .{ .end = .input, .is_empty = false };
    reader.toss();
    if (byte == reader.delimiter) return .{ .end = .delimiter, .is_empty = false };
    if (byte == '\n' or (byte == '\r' and try reader.eat('\n'))) {
        reader.countLine();
        return .{ .end = .line, .is_empty = false };
    }

    return reader.fail(error.InvalidQuote, at, "a delimiter or a line end");
}

/// Takes the byte order marks at the start of the first field. A part of a mark
/// stays in the field.
fn skipMark(
    /// The reader.
    reader: *Reader,
) Error!void {
    var matched: usize = 0;
    // Each turn takes a byte of the input.
    while (try reader.peekByte()) |byte| {
        if (byte != byte_order_mark[matched] or byte == reader.delimiter) break;
        reader.toss();
        matched += 1;
        if (matched < byte_order_mark.len) continue;
        // The mark is not part of the first name, takes no room and has no column.
        reader.line_start = reader.offset;
        matched = 0;
    }
    for (byte_order_mark[0..matched]) |byte| try reader.append(byte);
}

/// Copies a run of the input into `record`, and takes the byte that stops it.
fn take(
    /// The reader.
    reader: *Reader,
    /// The number of stops.
    comptime count: usize,
    /// The bytes that stop the run.
    stops: [count]u8,
) Error!?u8 {
    const start = reader.record_len;
    const stop = syntax.takeRun(reader.source, count, stops, reader.record, &reader.record_len) catch |err| {
        reader.offset += reader.record_len - start;
        return switch (err) {
            error.ReadFailed => error.ReadFailed,
            error.TooLong => reader.failRow(error.RecordTooLong, "a shorter row"),
        };
    };
    reader.offset += reader.record_len - start + @intFromBool(stop != null);

    return stop;
}

/// Gives the next byte of the input, and does not take it. Returns `null` at the
/// end.
fn peekByte(
    /// The reader.
    reader: *Reader,
) error{
    /// The source reader failed.
    ReadFailed,
}!?u8 {
    return reader.source.peekByte() catch |err| switch (err) {
        error.EndOfStream => null,
        error.ReadFailed => error.ReadFailed,
    };
}

/// Takes the byte that `peekByte` gave.
fn toss(
    /// The reader.
    reader: *Reader,
) void {
    reader.source.toss(1);
    reader.offset += 1;
}

/// Takes the next byte if it is `byte`. Returns `true` when it took it.
fn eat(
    /// The reader.
    reader: *Reader,
    /// The byte that must be next.
    byte: u8,
) error{
    /// The source reader failed.
    ReadFailed,
}!bool {
    if (try reader.peekByte() != byte) return false;
    reader.toss();

    return true;
}

/// Notes that a line ended with the last byte.
fn countLine(
    /// The reader.
    reader: *Reader,
) void {
    reader.line_ends += 1;
    reader.line_start = reader.offset;
}

/// The place of a byte of the current line.
fn placeAt(
    /// The reader.
    reader: *const Reader,
    /// The offset of the byte in the input.
    offset: u64,
) syntax.Place {
    return .{
        .offset = offset,
        .line = reader.line_ends + 1,
        .column = offset -| reader.line_start + 1,
    };
}

/// Fills the diagnostic of the caller, and gives the error.
fn fail(
    /// The reader.
    reader: *const Reader,
    /// The error to give.
    comptime err: Error,
    /// The offset of the byte that is wrong.
    offset: u64,
    /// What the reader expected there.
    comptime expected: []const u8,
) Error {
    if (reader.diagnostic) |diagnostic| diagnostic.* = .init(reader.placeAt(offset), expected, "");

    return err;
}

/// Fills the diagnostic for a row that does not fit, and gives the error. It has
/// no column, because the place where a buffer is full is not a wrong byte.
fn failRow(
    /// The reader.
    reader: *const Reader,
    /// The error to give.
    comptime err: Error,
    /// What the reader expected.
    comptime expected: []const u8,
) Error {
    if (reader.diagnostic) |diagnostic| diagnostic.* = .init(.{ .line = reader.line }, expected, "");

    return err;
}

/// Adds one byte to the current field.
fn append(
    /// The reader.
    reader: *Reader,
    /// The byte to add.
    byte: u8,
) Error!void {
    if (reader.record_len == reader.record.len) {
        return reader.failRow(error.RecordTooLong, "a shorter row");
    }
    reader.record[reader.record_len] = byte;
    reader.record_len += 1;
}

/// Ends the current field.
fn endField(
    /// The reader.
    reader: *Reader,
) Error!void {
    if (reader.field_count == reader.fields.len) {
        return reader.failRow(error.TooManyFields, "fewer fields");
    }
    const field = reader.record[reader.field_start..reader.record_len];
    const is_quoted_empty = reader.is_quoted and field.len == 0;
    reader.fields[reader.field_count] = if (is_quoted_empty) quoted_empty[0..0] else field;
    reader.is_quoted = false;
    reader.field_count += 1;
    reader.field_start = reader.record_len;
}

/// Ends the last field and gives the row.
fn endRow(
    /// The reader.
    reader: *Reader,
) Error![]const []const u8 {
    try reader.endField();

    return reader.fields[0..reader.field_count];
}
