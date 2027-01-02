//! Settings from environment variables and `.env` files, into a struct, and a
//! struct into a `.env` file.
//!
//! The overview of the module is in `docs/env.md`, beside this file.
//!
//! ```zig
//! const Settings = struct { database_url: []const u8, port: u16 = 8080 };
//!
//! // Reads DATABASE_URL and PORT from the environment, and then from `.env`.
//! const settings = try stdx.grammars.env.load(Settings, arena, io, init.environ_map, .{ .file = ".env" });
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Environ = std.process.Environ;
const fmt = @import("../../fmt/fmt.zig");
const syntax = @import("../../syntax/syntax.zig");
const entries_module = @import("entries.zig");
const value_text = @import("../value.zig");

/// The lines of a `.env` text, one variable at a time.
pub const Entries = entries_module.Entries;
/// One variable of a `.env` text.
pub const Entry = entries_module.Entry;
/// Why a `.env` text cannot be read.
pub const SyntaxError = entries_module.SyntaxError;

/// The errors of `read`.
pub const ReadError = error{
    /// A field has no default, is not optional, and its variable is not set.
    MissingVariable,
    /// A variable does not hold a value of the type of its field.
    InvalidValue,
};

/// The errors of `load`.
pub const LoadError = ReadError || SyntaxError || Io.Dir.ReadFileAllocError;

/// The errors of `write`.
pub const WriteError = Io.Writer.Error || error{
    /// The text of a number or of a value with `format` is longer than
    /// `value_len_max`.
    ValueTooLong,
    /// A float that is not finite, or an enum value with no name.
    InvalidValue,
};

/// The longest text of one value that `write` formats, in bytes. Text fields have
/// no limit.
pub const value_len_max = value_text.len_max;

/// The options of `load`.
///
/// ```zig
/// // Read `.env.local`, and accept a file of 4 KiB at most.
/// const options: stdx.grammars.env.LoadOptions = .{ .file = ".env.local", .size_max = 4096 };
/// ```
pub const LoadOptions = struct {
    /// The `.env` file, or `null` to read the environment only. A file that does
    /// not exist is not an error, because a server often has none.
    file: ?[]const u8 = null,
    /// The directory of a relative `file`. `null` is the current directory.
    dir: ?Io.Dir = null,
    /// The largest file that `load` accepts, in bytes.
    size_max: usize = 64 * 1024,
    /// Gets the place of an error, and the name of its variable. It never holds a
    /// value, so you can log it.
    diagnostic: ?*syntax.Diagnostic = null,
};

/// Reads a struct from the environment and a `.env` file. A variable of the
/// environment wins over the same name in the file, even when it is empty. The
/// environment of the process does not change.
///
/// Each field takes the variable with its name in capital letters: `database_url`
/// takes `DATABASE_URL`. The types are those of `stdx.fmt.parseValue`, and an
/// optional of these. A variable that is not set gives the default of the field,
/// or `null`. An empty variable does the same, unless the field type is
/// `[]const u8`. Then the value is the empty text. If a field has no default and
/// is not optional, the function reads the empty text as its value.
///
/// ```zig
/// var diagnostic: stdx.syntax.Diagnostic = .{};
/// const settings = stdx.grammars.env.load(Settings, arena, io, init.environ_map, .{
///     .file = ".env",
///     .diagnostic = &diagnostic,
/// }) catch |err| {
///     std.log.err("{t}: {s} on line {d}", .{ err, diagnostic.name, diagnostic.place.line });
///     return err;
/// };
/// ```
///
/// Returns the struct. Its text lives in `arena` or in `environ`.
///
/// Errors:
/// - `error.MissingVariable` and `error.InvalidValue`: as `read`.
/// - `error.InvalidName`, `error.MissingEquals`, `error.UnterminatedQuote` and
///   `error.TrailingText`: the file has a wrong line.
/// - `error.StreamTooLong`: the file is larger than `size_max`.
/// - `error.OutOfMemory`, and the other errors of `std.Io.Dir.readFileAlloc`.
pub fn load(
    /// A struct.
    comptime T: type,
    /// Holds the file and the text of the result. The function does not free it
    /// piece by piece, so use an arena.
    arena: Allocator,
    /// Reads the file.
    io: Io,
    /// The variables of the process, such as `init.environ_map`.
    environ: *const Environ.Map,
    /// The file and the limits.
    options: LoadOptions,
) LoadError!T {
    const path = options.file orelse return read(T, environ, options.diagnostic);

    const dir = options.dir orelse Io.Dir.cwd();
    const text = dir.readFileAlloc(io, path, arena, .limited(options.size_max +| 1)) catch |err| switch (err) {
        error.FileNotFound => return read(T, environ, options.diagnostic),
        // lint:allow switch_else: each other error goes to the caller.
        else => return err,
    };

    var map: Environ.Map = .init(arena);
    try parse(arena, text, &map, options.diagnostic);
    // The environment comes second, so that it wins.
    var variables = environ.iterator();
    while (variables.next()) |variable| try map.put(variable.key_ptr.*, variable.value_ptr.*);

    var found: syntax.Diagnostic = .{};
    return read(T, &map, &found) catch |err| {
        // The error is about the whole value, so it has a line and no column.
        if (!environ.contains(found.name)) found.place.line = lineOf(arena, text, found.name);
        if (options.diagnostic) |diagnostic| diagnostic.* = found;
        return err;
    };
}

/// Puts the variables of a `.env` text into a map. A later line wins over an
/// earlier one, and over the value that the map had.
///
/// ```zig
/// var map: std.process.Environ.Map = .init(gpa);
/// defer map.deinit();
/// try stdx.grammars.env.parse(gpa, "PORT=80\n", &map, null);
/// ```
///
/// Errors:
/// - `error.InvalidName`, `error.MissingEquals`, `error.UnterminatedQuote` and
///   `error.TrailingText`: a line is wrong. The map has the lines before it.
/// - `error.OutOfMemory`.
pub fn parse(
    /// Holds a value while the function reads it.
    gpa: Allocator,
    /// The text of the file.
    text: []const u8,
    /// Gets the variables. It makes its own copy of each one.
    map: *Environ.Map,
    /// Gets the line and the column of an error.
    diagnostic: ?*syntax.Diagnostic,
) SyntaxError!void {
    var entries: Entries = .init(text);
    defer entries.deinit(gpa);
    entries.diagnostic = diagnostic;
    while (try entries.next(gpa)) |entry| try map.put(entry.name, entry.value);
}

/// Reads a struct from a map of variables, with the rules of `load`.
///
/// ```zig
/// const settings = try stdx.grammars.env.read(Settings, init.environ_map, null);
/// ```
///
/// Returns the struct. Its text points into `map`.
///
/// Errors:
/// - `error.MissingVariable`: a necessary variable is not set.
/// - `error.InvalidValue`: a value does not fit the type of its field.
pub fn read(
    /// A struct.
    comptime T: type,
    /// The variables.
    map: *const Environ.Map,
    /// Gets the name of the variable with an error.
    diagnostic: ?*syntax.Diagnostic,
) ReadError!T {
    const info = @typeInfo(T).@"struct";

    var result: T = undefined;
    inline for (info.field_names, info.field_types, info.field_attrs) |field, Field, attributes| {
        const name = comptime variableName(field);
        const default: ?Field = attributes.defaultValue(Field);
        @field(result, field) = readField(Field, map.get(&name), default) catch |err| {
            return fail(diagnostic, &name, err);
        };
    }
    return result;
}

/// Writes a struct as a `.env` text, one line for each field, in the order of
/// their declaration. `parse` and `read` can read it.
///
/// A field can be text, a `bool`, a number, an enum, a type with `format`,
/// `std.Io.Duration`, `stdx.mem.ByteSize`, or an optional of these. A `null` field
/// gives no line, so `read` gives the default of the field. The empty text of an
/// optional reads back as `null`.
///
/// A value with a space or another byte that a shell treats as special gets quotes.
///
/// ```zig
/// try stdx.grammars.env.write(out, .{ .port = 8080, .name = "Ada Lovelace" });
/// // PORT=8080
/// // NAME='Ada Lovelace'
/// ```
///
/// Errors:
/// - `error.ValueTooLong` and `error.InvalidValue`: a value has no text that
///   `read` accepts. Then `out` gets nothing.
/// - `error.WriteFailed`: `out` refused.
pub fn write(
    /// Gets the text. The function does not flush it.
    out: *Io.Writer,
    /// A struct. The name of a field in capital letters must be a name that a
    /// shell accepts, or the build fails.
    settings: anytype,
) WriteError!void {
    const names = comptime std.meta.fieldNames(@TypeOf(settings));
    var buffer: [value_len_max]u8 = undefined;
    // Checks each value first, so that a wrong one leaves `out` as it was.
    inline for (names) |field| _ = try value_text.format(&buffer, @field(settings, field));
    inline for (names) |field| try writeLine(out, field, @field(settings, field));
}

/// Writes the line of one field, or nothing for `null`.
fn writeLine(
    /// Gets the line.
    out: *Io.Writer,
    /// The name of the struct field.
    comptime field: []const u8,
    /// The value of the field.
    value: anytype,
) WriteError!void {
    const name = comptime variableName(field);
    if (comptime entries_module.badByte(&name) != null) {
        @compileError("env: a variable cannot have the name " ++ field);
    }
    switch (@typeInfo(@TypeOf(value))) {
        .null => return,
        .optional => if (value == null) return,
        // lint:allow switch_else: each other type has a value.
        else => {},
    }

    var buffer: [value_len_max]u8 = undefined;
    const text = try value_text.format(&buffer, value);
    try out.writeAll(&name);
    try out.writeByte('=');
    try writeValue(out, text);
    try out.writeByte('\n');
}

/// Writes a value, with the quotes that it needs.
fn writeValue(
    /// Gets the value.
    out: *Io.Writer,
    /// The text, which can hold any bytes.
    text: []const u8,
) Io.Writer.Error!void {
    // The bytes that the reader and a shell both take as they are.
    const plain = comptime syntax.ByteSet.init("_-.,/:@%+=")
        .join(.range('a', 'z'))
        .join(.range('A', 'Z'))
        .join(.range('0', '9'));
    for (text) |byte| {
        if (!plain.has(byte)) break;
    } else return out.writeAll(text);

    // Single quotes keep each byte as it is, but cannot hold these.
    if (std.mem.findAny(u8, text, "'\r\n") == null) {
        try out.writeByte('\'');
        try out.writeAll(text);
        return out.writeByte('\'');
    }

    try out.writeByte('"');
    try syntax.writeEscaped(out, text, &.{
        .{ .byte = '"', .text = "\\\"" },
        .{ .byte = '\\', .text = "\\\\" },
        .{ .byte = '$', .text = "\\$" },
        .{ .byte = '\n', .text = "\\n" },
        .{ .byte = '\r', .text = "\\r" },
        .{ .byte = '\t', .text = "\\t" },
    });
    try out.writeByte('"');
}

/// Gives the value of one field from the text of its variable.
fn readField(
    /// The type of the field.
    comptime Field: type,
    /// The text of the variable, or `null` when it is not set.
    found: ?[]const u8,
    /// The default of the field, or `null` when it has none.
    default: ?Field,
) ReadError!Field {
    const Value, const optional = switch (@typeInfo(Field)) {
        .optional => |wrapped| .{ wrapped.child, true },
        // lint:allow switch_else: each other type is not optional.
        else => .{ Field, false },
    };
    const text = found orelse "";
    // An empty variable of a text field is a value: the empty text.
    if (found == null or (text.len == 0 and Field != []const u8)) {
        if (default) |value| return value;
        if (optional) return null;
        if (found == null) return error.MissingVariable;
    }
    return fmt.parseValue(Value, text) catch error.InvalidValue;
}

/// Gives the name of the variable of a field: the same in capital letters.
fn variableName(
    /// The name of the struct field.
    comptime field: []const u8,
) [field.len]u8 {
    var name: [field.len]u8 = undefined;
    _ = std.ascii.upperString(&name, field);
    return name;
}

/// Records the name and gives the error.
fn fail(
    /// Gets the name, when it is not `null`.
    diagnostic: ?*syntax.Diagnostic,
    /// The name of the variable.
    comptime name: []const u8,
    /// The error to give back.
    err: ReadError,
) ReadError {
    // The name is in static memory, so it stays valid.
    const static = struct {
        /// A copy of `name` in static memory.
        const text = name[0..name.len].*;
    };
    const found = diagnostic orelse return err;
    found.* = switch (err) {
        error.MissingVariable => .init(.{}, "a value", &static.text),
        error.InvalidValue => .init(.{}, "a value of the type of its field", &static.text),
    };
    return err;
}

/// Gives the last line that sets `name`, or 0.
fn lineOf(
    /// Holds a value while the function reads it.
    gpa: Allocator,
    /// The text of the `.env` file.
    text: []const u8,
    /// The name of the variable.
    name: []const u8,
) usize {
    var entries: Entries = .init(text);
    defer entries.deinit(gpa);
    var line: usize = 0;
    // `parse` already read the text, so only memory can fail. The line is then 0.
    while (entries.next(gpa) catch return 0) |entry| {
        if (std.mem.eql(u8, entry.name, name)) line = entry.line;
    }
    return line;
}
