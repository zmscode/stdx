//! The rows of a file as a struct, with the names of the columns.

const std = @import("std");
const Io = std.Io;
const fmt = @import("../fmt/fmt.zig");
const mem = @import("../mem/mem.zig");
const Reader = @import("Reader.zig");

/// The errors of `Reader.records` and of `Records.next`.
pub const RecordError = Reader.Error || error{
    /// The file has no column for a field that has no default.
    MissingColumn,
    /// Two columns have the name of one field.
    DuplicateColumn,
    /// A row does not have as many fields as the first row.
    WrongFieldCount,
    /// A cell does not hold a value of the type of its field.
    InvalidValue,
};

/// The rows of a file, each as a `T`. Make it with `Reader.records`.
///
/// ```zig
/// var users: stdx.csv.Records(User) = try reader.records(User);
/// const first = try users.next();
/// ```
pub fn Records(
    /// A struct. Its field names are the column names.
    comptime T: type,
) type {
    const info = @typeInfo(T).@"struct";

    return struct {
        /// Gives the rows. Its `line` is the line of the last row.
        reader: *Reader,
        /// The column of each field of `T`, or `null` when the file has none.
        columns: [info.field_names.len]?usize,
        /// The number of fields of the first row.
        width: usize,
        /// The column that caused the last `error.InvalidValue`,
        /// `error.MissingColumn` or `error.DuplicateColumn`.
        column: []const u8 = "",

        const Self = @This();

        /// Reads the first row. `Reader.records` calls it.
        ///
        /// ```zig
        /// var users: stdx.csv.Records(User) = try .init(&reader);
        /// ```
        ///
        /// Returns the rows.
        ///
        /// Errors: those of `Reader.records`.
        pub fn init(
            /// The reader. It must not have read a row.
            reader: *Reader,
        ) RecordError!Self {
            const header = try reader.next() orelse return error.MissingColumn;
            var self: Self = .{ .reader = reader, .columns = @splat(null), .width = header.len };

            inline for (info.field_names, info.field_attrs, 0..) |name, attributes, field| {
                for (header, 0..) |title, index| {
                    if (!std.mem.eql(u8, title, name)) continue;
                    if (self.columns[field] != null) return error.DuplicateColumn;
                    self.columns[field] = index;
                }
                if (self.columns[field] == null and attributes.default_value_ptr == null) {
                    return error.MissingColumn;
                }
            }
            return self;
        }

        /// Reads the next row.
        ///
        /// ```zig
        /// while (try users.next()) |user| total += user.age;
        /// ```
        ///
        /// Returns the row, or `null` at the end. Its text is valid until the next
        /// call. When it fails, `column` and `reader.line` tell where.
        ///
        /// Errors:
        /// - `error.WrongFieldCount`: the row is shorter or longer than the first.
        /// - `error.InvalidValue`: a cell does not fit the type of its field.
        /// - Each error of `Reader.next`.
        pub fn next(
            /// The rows.
            self: *Self,
        ) RecordError!?T {
            const row = try self.reader.next() orelse return null;
            if (row.len != self.width) return error.WrongFieldCount;

            var result: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attributes, field| {
                const text = if (self.columns[field]) |index| row[index] else "";
                const default: ?Field = attributes.defaultValue(Field);
                // An empty cell of a text column is a value: the empty text.
                const absent = self.columns[field] == null or (text.len == 0 and Field != []const u8);

                @field(result, name) = if (absent and default != null)
                    default.?
                else
                    convert(Field, text) catch {
                        self.column = name;
                        return error.InvalidValue;
                    };
            }
            return result;
        }
    };
}

/// Reads one cell.
fn convert(comptime T: type, text: []const u8) !T {
    if (T == []const u8) return text;
    if (T == bool) return fmt.parseBool(text, .{});
    if (T == Io.Duration) return fmt.parseDuration(text);
    if (T == mem.ByteSize) return fmt.parseByteSize(text);

    switch (@typeInfo(T)) {
        .optional => |optional| {
            if (text.len == 0) return null;
            return try convert(optional.child, text);
        },
        .int => return fmt.parseDecimal(T, text),
        .float => return fmt.parseFloat(T, text),
        .@"enum" => {
            if (@hasDecl(T, "parse")) return T.parse(text);
            return std.meta.stringToEnum(T, text) orelse error.UnknownName;
        },
        .@"struct", .@"union" => return T.parse(text),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => @compileError("csv: unsupported type " ++ @typeName(T)),
    }
}
