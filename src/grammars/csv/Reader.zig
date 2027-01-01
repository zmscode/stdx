//! Rows of delimited text, from a `std.Io.Reader`.
//!
//! The reader does not allocate. One row lives in the buffers of the caller until
//! the next call of `next`.

const std = @import("std");
const Io = std.Io;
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
/// The line on which the last row starts. The first line is 1. After an error,
/// it is the line of the row with the error.
line: usize = 0,
/// The number of line ends that the reader has read.
line_ends: usize = 0,
/// The bytes of `record` that the current row uses.
record_len: usize = 0,
/// The number of fields of the current row.
field_count: usize = 0,
/// Where the current field starts in `record`.
field_start: usize = 0,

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

/// Where the reader is in a field.
const State = enum {
    /// Before the first byte of a field.
    start,
    /// In a field with no quotes.
    plain,
    /// Between the quotes of a field.
    quoted,
    /// After a `"` that ends the field, or starts the text `""`.
    quote,
};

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
pub fn next(
    /// The reader.
    reader: *Reader,
) Error!?[]const []const u8 {
    reader.record_len = 0;
    reader.field_count = 0;
    reader.field_start = 0;
    reader.line = reader.line_ends + 1;

    var state: State = .start;
    // Each turn reads at least one byte, so the input limits the loop.
    while (try reader.takeByte()) |byte| {
        if (state == .quoted) {
            state = try reader.stepQuoted(byte);
            continue;
        }
        if (byte == reader.delimiter) {
            try reader.endField();
            state = .start;
        } else if (try reader.isLineEnd(byte)) {
            reader.line_ends += 1;
            // A line with no bytes is not a row.
            if (state != .start or reader.field_count > 0) return try reader.endRow();
            reader.line = reader.line_ends + 1;
        } else {
            state = try reader.step(state, byte);
        }
    }
    if (state == .quoted) return error.InvalidQuote;
    if (state == .start and reader.field_count == 0) return null;
    return try reader.endRow();
}

/// Reads the first row as the names of the columns, and gives each later row as
/// a `T`. Each field of `T` takes the column with its name. Other columns are
/// ignored.
///
/// A field of `T` can be text (`[]const u8`), a `bool`, a whole number, a float,
/// an enum, a type with `parse`, `std.Io.Duration`, `std.Io.net.IpAddress`,
/// `stdx.mem.ByteSize`, or an optional of these. An empty cell gives the default
/// of the field. If the field has no default, an empty cell of an optional gives
/// `null`. A `[]const u8` field gets the empty text, not its default.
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

/// Gives the next byte, or `null` at the end.
fn takeByte(
    /// The reader.
    reader: *Reader,
) error{
    /// The source reader failed.
    ReadFailed,
}!?u8 {
    return reader.source.takeByte() catch |err| switch (err) {
        error.EndOfStream => null,
        error.ReadFailed => error.ReadFailed,
    };
}

/// Tells if `byte` ends a line. It also reads the `\n` of `\r\n`.
fn isLineEnd(
    /// The reader.
    reader: *Reader,
    /// The byte that the reader took last.
    byte: u8,
) error{
    /// The source reader failed.
    ReadFailed,
}!bool {
    if (byte == '\n') return true;
    if (byte != '\r') return false;

    const following = reader.source.peekByte() catch |err| switch (err) {
        error.EndOfStream => return false,
        error.ReadFailed => return error.ReadFailed,
    };
    if (following != '\n') return false;
    reader.source.toss(1);
    return true;
}

/// Reads a byte between quotes.
fn stepQuoted(
    /// The reader.
    reader: *Reader,
    /// The next byte of the input.
    byte: u8,
) error{
    /// The row does not fit in the record buffer.
    RecordTooLong,
}!State {
    if (byte == '"') return .quote;
    try reader.append(byte);
    if (byte == '\n') reader.line_ends += 1;
    return .quoted;
}

/// Reads a byte that is outside quotes and does not end a field.
fn step(
    /// The reader.
    reader: *Reader,
    /// Where the reader is. It is not `.quoted`.
    state: State,
    /// The next byte of the input.
    byte: u8,
) Error!State {
    switch (state) {
        .start, .plain => {
            if (byte == '"') {
                if (state == .plain) return error.InvalidQuote;
                return .quoted;
            }
            try reader.append(byte);
            // The mark at the start of a file is not part of the first name.
            if (reader.line == 1 and reader.field_count == 0 and
                std.mem.eql(u8, reader.record[0..reader.record_len], byte_order_mark))
            {
                reader.record_len = 0;
                return .start;
            }
            return .plain;
        },
        .quote => {
            // `""` inside quotes is one quote.
            if (byte != '"') return error.InvalidQuote;
            try reader.append(byte);
            return .quoted;
        },
        .quoted => unreachable, // `next` reads these bytes.
    }
}

/// Adds one byte to the current field.
fn append(
    /// The reader.
    reader: *Reader,
    /// The byte to add.
    byte: u8,
) error{
    /// The row does not fit in the record buffer.
    RecordTooLong,
}!void {
    if (reader.record_len == reader.record.len) return error.RecordTooLong;
    reader.record[reader.record_len] = byte;
    reader.record_len += 1;
}

/// Ends the current field.
fn endField(
    /// The reader.
    reader: *Reader,
) error{
    /// The row has more fields than the field buffer holds.
    TooManyFields,
}!void {
    if (reader.field_count == reader.fields.len) return error.TooManyFields;
    reader.fields[reader.field_count] = reader.record[reader.field_start..reader.record_len];
    reader.field_count += 1;
    reader.field_start = reader.record_len;
}

/// Ends the last field and gives the row.
fn endRow(
    /// The reader.
    reader: *Reader,
) error{
    /// The row has more fields than the field buffer holds.
    TooManyFields,
}![]const []const u8 {
    try reader.endField();
    return reader.fields[0..reader.field_count];
}
