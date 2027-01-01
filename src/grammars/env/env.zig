//! Settings from environment variables and `.env` files, into a struct.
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
const entries_module = @import("entries.zig");

/// The lines of a `.env` text, one variable at a time.
pub const Entries = entries_module.Entries;
/// One variable of a `.env` text.
pub const Entry = entries_module.Entry;
/// Why a `.env` text cannot be read.
pub const SyntaxError = entries_module.SyntaxError;

/// Where an error is. It never holds a value, so you can log it.
///
/// ```zig
/// var diagnostic: stdx.grammars.env.Diagnostic = .{};
/// _ = stdx.grammars.env.read(Settings, init.environ_map, &diagnostic) catch |err| {
///     std.log.err("{t}: {s}", .{ err, diagnostic.name });
///     return err;
/// };
/// ```
pub const Diagnostic = struct {
    /// The line of the `.env` file, or 0 when the error is not in the file.
    line: usize = 0,
    /// The name of the variable, or empty for a syntax error. The name is in
    /// static memory, so it stays valid.
    name: []const u8 = "",
};

/// The errors of `read`.
pub const ReadError = error{
    /// A field has no default, is not optional, and its variable is not set.
    MissingVariable,
    /// A variable does not hold a value of the type of its field.
    InvalidValue,
};

/// The errors of `load`.
pub const LoadError = ReadError || SyntaxError || Io.Dir.ReadFileAllocError;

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
    /// Gets the place of an error.
    diagnostic: ?*Diagnostic = null,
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
/// var diagnostic: stdx.grammars.env.Diagnostic = .{};
/// const settings = stdx.grammars.env.load(Settings, arena, io, init.environ_map, .{
///     .file = ".env",
///     .diagnostic = &diagnostic,
/// }) catch |err| {
///     std.log.err("{t}: {s} on line {d}", .{ err, diagnostic.name, diagnostic.line });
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
    const text = dir.readFileAlloc(io, path, arena, .limited(options.size_max)) catch |err| switch (err) {
        error.FileNotFound => return read(T, environ, options.diagnostic),
        // lint:allow switch_else: each other error goes to the caller.
        else => return err,
    };

    var map: Environ.Map = .init(arena);
    try parse(arena, text, &map, options.diagnostic);
    // The environment comes second, so that it wins.
    var variables = environ.iterator();
    while (variables.next()) |variable| try map.put(variable.key_ptr.*, variable.value_ptr.*);

    var found: Diagnostic = .{};
    return read(T, &map, &found) catch |err| {
        if (!environ.contains(found.name)) found.line = lineOf(arena, text, found.name);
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
    /// Gets the line of an error.
    diagnostic: ?*Diagnostic,
) SyntaxError!void {
    var entries: Entries = .init(text);
    defer entries.deinit(gpa);
    while (entries.next(gpa) catch |err| {
        if (diagnostic) |found| found.* = .{ .line = entries.line };
        return err;
    }) |entry| try map.put(entry.name, entry.value);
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
    diagnostic: ?*Diagnostic,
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
    diagnostic: ?*Diagnostic,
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
    if (diagnostic) |found| found.* = .{ .name = &static.text };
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
