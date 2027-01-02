//! The rows of a file as a struct, with the names of the columns.

const std = @import("std");
const Allocator = std.mem.Allocator;
const fmt = @import("../../fmt/fmt.zig");
const Reader = @import("Reader.zig");

// docs:context const User = struct { name: []const u8, age: u8 = 0 };
// docs:context var reader: stdx.grammars.csv.Reader = undefined;
// docs:context var users: stdx.grammars.csv.Records(User) = undefined;
// docs:context var total: u64 = 0;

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

/// The errors of `Reader.columns`.
pub const ColumnsError = RecordError || Allocator.Error || error{
    /// The file has more rows than `ColumnsOptions.rows_max`.
    TooManyRows,
};

/// The options of `Reader.columns`.
///
/// ```zig
/// const options: stdx.grammars.csv.ColumnsOptions = .{ .rows_max = 10_000 };
/// ```
pub const ColumnsOptions = struct {
    /// The largest number of rows after the first one.
    rows_max: usize = 1 << 20,
};

/// Reads each row into a list with one array for each field of `T`.
/// `Reader.columns` calls it.
///
/// ```zig
/// var table = try readColumns(User, &reader, gpa, arena, .{});
/// ```
///
/// Returns the list, in `gpa`.
///
/// Errors: those of `Reader.columns`.
pub fn readColumns(
    /// A struct. Its field names are the column names.
    comptime T: type,
    /// A reader that has not read a row.
    reader: *Reader,
    /// Holds the list.
    gpa: Allocator,
    /// Holds the text of the fields.
    arena: Allocator,
    /// The limit.
    options: ColumnsOptions,
) ColumnsError!std.MultiArrayList(T) {
    var rows: Records(T) = try .init(reader);
    var table: std.MultiArrayList(T) = .empty;
    errdefer table.deinit(gpa);

    // Each turn reads a row of the file.
    while (try rows.read(arena)) |row| {
        if (table.len == options.rows_max) {
            report(reader, "fewer rows", "");
            return error.TooManyRows;
        }
        try table.append(gpa, row);
    }
    return table;
}

/// The rows of a file, each as a `T`. Make it with `Reader.records`.
///
/// ```zig
/// var users: stdx.grammars.csv.Records(User) = try reader.records(User);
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
        /// The name of the field that caused the last `error.InvalidValue`, or
        /// empty. It stays set after later rows.
        column: []const u8 = "",

        const Self = @This();

        /// Reads the first row. `Reader.records` calls it.
        ///
        /// ```zig
        /// var users: stdx.grammars.csv.Records(User) = try .init(&reader);
        /// ```
        ///
        /// Returns the rows.
        ///
        /// Errors: those of `Reader.records`.
        pub fn init(
            /// The reader. It must not have read a row.
            reader: *Reader,
        ) RecordError!Self {
            const header = try reader.next() orelse {
                report(reader, "a first row with the names of the columns", "");
                return error.MissingColumn;
            };
            var self: Self = .{ .reader = reader, .columns = @splat(null), .width = header.len };

            inline for (info.field_names, info.field_attrs, 0..) |name, attributes, field| {
                for (header, 0..) |title, index| {
                    if (!std.mem.eql(u8, title, name)) continue;
                    if (self.columns[field] != null) {
                        report(reader, "one column with this name", name);
                        return error.DuplicateColumn;
                    }
                    self.columns[field] = index;
                }
                if (self.columns[field] == null and attributes.default_value_ptr == null) {
                    report(reader, "a column with this name", name);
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
        /// call. When it fails, `reader.line` tells the row. For
        /// `error.InvalidValue`, `column` also tells the field. After
        /// `error.InvalidValue` or `error.WrongFieldCount`, you can read the next row.
        ///
        /// Errors:
        /// - `error.WrongFieldCount`: the row is shorter or longer than the first.
        /// - `error.InvalidValue`: a cell does not fit the type of its field.
        /// - Each error of `Reader.next`.
        pub fn next(
            /// The rows.
            self: *Self,
        ) RecordError!?T {
            return self.read(null);
        }

        /// Reads the next row. With an allocator, it first copies the text of each
        /// field whose type holds a pointer, so that the row stays valid.
        fn read(
            /// The rows.
            self: *Self,
            /// An `Allocator`, or `null` for a row that points into the reader.
            arena: anytype,
        ) !?T {
            const row = try self.reader.next() orelse return null;
            if (row.len != self.width) {
                report(self.reader, "the fields of the first row", "");
                return error.WrongFieldCount;
            }

            var result: T = undefined;
            inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attributes, field| {
                var text: []const u8 = if (self.columns[field]) |index| row[index] else "";
                const default: ?Field = attributes.defaultValue(Field);
                // An empty cell is a value of a text field and of an optional.
                const empty_is_value = Field == []const u8 or @typeInfo(Field) == .optional;
                const absent = self.columns[field] == null or (text.len == 0 and !empty_is_value);
                // A file of one column writes `null` as `""`.
                const is_text = self.width > 1 and Reader.isEmptyInQuotes(text);
                if (@TypeOf(arena) != @TypeOf(null) and comptime holdsPointer(Field)) {
                    text = try arena.dupe(u8, text);
                }

                @field(result, name) = if (absent and default != null)
                    default.?
                else
                    convert(Field, text, is_text) catch {
                        self.column = name;
                        report(self.reader, "a value of the type of the field", name);
                        return error.InvalidValue;
                    };
            }
            return result;
        }
    };
}

/// Tells if a value of `T` can point to the text that it came from.
fn holdsPointer(
    /// The type.
    comptime T: type,
) bool {
    return switch (@typeInfo(T)) {
        .pointer => true,
        .optional => |optional| holdsPointer(optional.child),
        .array => |array| holdsPointer(array.child),
        inline .@"struct", .@"union" => |info| for (info.field_types) |Field| {
            if (holdsPointer(Field)) break true;
        } else false,
        // lint:allow switch_else: each other type is only its own bytes.
        else => false,
    };
}

/// Fills the diagnostic of the reader, when it has one. It has the line of the row
/// and no column.
fn report(
    /// The reader.
    reader: *const Reader,
    /// What the reader expected.
    comptime expected: []const u8,
    /// The field of the struct, or empty.
    comptime name: []const u8,
) void {
    if (reader.diagnostic) |diagnostic| diagnostic.* = .init(.{ .line = reader.line }, expected, name);
}

/// Reads one cell. An empty cell of an optional is `null`, unless it is the empty
/// text of a `?[]const u8`.
fn convert(
    /// The type of the field.
    comptime T: type,
    /// The text of the cell.
    text: []const u8,
    /// `true` when the cell is `""`, and so is not `null`.
    is_text: bool,
) !T {
    switch (@typeInfo(T)) {
        .optional => |optional| {
            const takes_empty = optional.child == []const u8 and is_text;
            if (text.len == 0 and !takes_empty) return null;
            return try fmt.parseValue(optional.child, text);
        },
        // lint:allow switch_else: `parseValue` reads each other type.
        else => return fmt.parseValue(T, text),
    }
}
