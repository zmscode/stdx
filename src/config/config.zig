//! The settings of a program, in a `config.zon` file that a person can edit.
//! See config.md.
//!
//! ```zig
//! // The settings of your program, and the text of a new file.
//! const App = stdx.config.File(struct { port: u16 = 8080 },
//!     \\\\.{
//!     \\\\    // .port = 8080,
//!     \\\\}
//!     \\\\
//! );
//!
//! // Defaults first, then the file, if there is one.
//! var parsed = try App.load(gpa, io, .cwd(), "config.zon", .{});
//! defer parsed.deinit();
//!
//! // A flag that the user gave wins over the file.
//! stdx.config.override(&parsed.value, args);
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const log = @import("../log/log.zig");
const zon = @import("../zon/zon.zig");

/// The settings that `stdx` itself can use. A setting that the file leaves out
/// keeps its default.
///
/// ```zig
/// const settings: stdx.config.Config = .{ .log_level = .warn };
/// ```
pub const Config = struct {
    /// For `stdx.flags.Options.assignment_separator`.
    assignment_separator: u8 = '=',
    /// For `stdx.log.setLevel`.
    log_level: std.log.Level = .info,
};

/// The text of a new `config.zon` for `Config`. Each setting is a comment with its
/// default.
pub const default_zon =
    \\// Each setting shows its default. To change one, remove its `//` and edit it.
    \\.{
    \\    // The byte between the name of a flag and its value, as in `--port=8080`.
    \\    // .assignment_separator = '=',
    \\
    \\    // The least important level to log: .err, .warn, .info or .debug.
    \\    // .log_level = .info,
    \\}
    \\
;

/// Makes a `config.zon` with `default_zon`. It does not replace a file.
///
/// ```zig
/// try stdx.config.writeDefault(io, .cwd(), "config.zon");
/// ```
///
/// Errors:
/// - `error.PathAlreadyExists`: there is a file at `path`.
/// - The other errors of `stdx.zon.writeTemplate`: the file system refused.
pub fn writeDefault(
    /// Does the file operations.
    io: Io,
    /// The directory that `path` starts from.
    dir: Io.Dir,
    /// The name of the new file.
    path: []const u8,
) zon.CreateError!void {
    try zon.writeTemplate(io, dir, path, default_zon);
}

/// What `File.expectTemplate` can return.
pub const TemplateError = zon.ParseError || zon.Document.Error || error{
    /// The text gives a setting a value that is not its default.
    TestExpectedEqual,
    /// The text does not show a setting.
    SettingNotShown,
};

/// The config file of your own settings type.
///
/// ```zig
/// const App = stdx.config.File(Settings, @embedFile("default.zon"));
/// try App.writeDefault(io, .cwd(), "config.zon");
/// ```
///
/// Returns a namespace with the functions that need the type and the text.
pub fn File(
    /// A struct in which each field has a default.
    comptime T: type,
    /// The text of a new file. It shows each setting with its default, one to a
    /// line, as in `// .port = 8080,`.
    comptime text: []const u8,
) type {
    return struct {
        /// The settings type.
        pub const Value = T;

        /// The text that `writeDefault` puts in a new file.
        pub const default_text = text;

        /// Makes a file with `default_text`. It does not replace a file.
        ///
        /// ```zig
        /// try App.writeDefault(io, .cwd(), "config.zon");
        /// ```
        ///
        /// Errors:
        /// - `error.PathAlreadyExists`: there is a file at `path`.
        /// - The other errors of `stdx.zon.writeTemplate`: the file system refused.
        pub fn writeDefault(
            /// Does the file operations.
            io: Io,
            /// The directory that `path` starts from.
            dir: Io.Dir,
            /// The name of the new file.
            path: []const u8,
        ) zon.CreateError!void {
            try zon.writeTemplate(io, dir, path, text);
        }

        /// Reads the settings. A project with no file gets the defaults.
        ///
        /// ```zig
        /// var parsed = try App.load(gpa, io, .cwd(), "config.zon", .{});
        /// defer parsed.deinit();
        /// ```
        ///
        /// Returns the settings, which the caller frees with `deinit`.
        ///
        /// Errors:
        /// - `error.ParseZon`: the file is not correct for the type.
        /// - The other errors of `stdx.zon.read`, but not `error.FileNotFound`.
        pub fn load(
            /// Owns the memory of the result.
            gpa: Allocator,
            /// Does the file operations.
            io: Io,
            /// The directory that `path` starts from.
            dir: Io.Dir,
            /// The name of the file.
            path: []const u8,
            /// How to read it, such as where the messages go.
            options: zon.ReadOptions,
        ) zon.ReadError!zon.Parsed(T) {
            const found = try zon.readIfExists(T, gpa, io, dir, path, options);

            return found orelse try zon.parse(T, gpa, ".{}", options);
        }

        /// Fails a test when `default_text` and the type do not agree.
        ///
        /// ```zig
        /// test { try App.expectTemplate(std.testing.allocator); }
        /// ```
        ///
        /// The text must change no setting as it is, and also with its settings
        /// no longer comments. It must show each field, also of a nested struct.
        ///
        /// Errors: see `TemplateError`.
        pub fn expectTemplate(
            /// Owns the memory that the check uses, and frees.
            gpa: Allocator,
        ) TemplateError!void {
            try expectDefaults(T, gpa, text);

            const full = try uncomment(gpa, text);
            defer gpa.free(full);
            try expectDefaults(T, gpa, full);

            var document: zon.Document = try .init(gpa, full);
            defer document.deinit();
            try expectShown(T, "", &document);
        }
    };
}

/// Fails when `source` does not give each setting of `T` its default.
fn expectDefaults(
    /// The settings type.
    comptime T: type,
    /// Owns the parsed value while the check runs.
    gpa: Allocator,
    /// The text of a config file.
    source: []const u8,
) (zon.ParseError || error{TestExpectedEqual})!void {
    const parsed = try zon.parse(T, gpa, source, .{});
    defer parsed.deinit();

    try std.testing.expectEqualDeep(T{}, parsed.value);
}

/// Removes the `//` of each line such as `// .port = 8080,`. The caller frees
/// the result.
fn uncomment(
    /// Owns the result.
    gpa: Allocator,
    /// The text of a config file.
    source: []const u8,
) Allocator.Error![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);

    var lines = std.mem.splitScalar(u8, source, '\n');
    while (lines.next()) |line| {
        const body = std.mem.trimStart(u8, line, " ");
        const is_setting = std.mem.startsWith(u8, body, "// .") and std.mem.endsWith(u8, line, ",");

        try out.appendSlice(gpa, if (is_setting) body["// ".len..] else line);
        try out.append(gpa, '\n');
    }

    return out.toOwnedSlice(gpa);
}

/// Fails when `document` lacks a field of `T`.
fn expectShown(
    /// A settings struct.
    comptime T: type,
    /// The path of `T` in the file, which ends in a dot unless it is empty.
    comptime prefix: []const u8,
    /// The text with its settings no longer comments.
    document: *const zon.Document,
) error{SettingNotShown}!void {
    const info = @typeInfo(T).@"struct";

    inline for (info.field_names, info.field_types) |name, Field| {
        if (!document.has(prefix ++ name)) return error.SettingNotShown;
        if (@typeInfo(Field) == .@"struct") try expectShown(Field, prefix ++ name ++ ".", document);
    }
}

/// Gives the settings that `stdx` can use to `stdx`. Now that is the log level.
///
/// ```zig
/// stdx.config.apply(parsed.value);
/// ```
///
/// The level changes only what `stdx.log.logFn` writes. A type with no
/// `log_level` field stops the build.
pub fn apply(
    /// Settings with a `log_level` of type `std.log.Level`.
    settings: anytype,
) void {
    log.setLevel(settings.log_level);
}

/// Puts the flags that the user gave on top of the settings.
///
/// ```zig
/// const args = stdx.flags.parse(struct { port: ?u16 = null }, init, .{});
/// stdx.config.override(&parsed.value, args);
/// ```
///
/// A flag changes the setting of the same name when its value is not null. Other
/// flags have no effect here. A flag with the name of a setting must be optional,
/// or the build stops: a default would hide the value of the file. Strings are
/// not copied, so the flags must live as long as the settings.
pub fn override(
    /// A pointer to the settings struct.
    settings: anytype,
    /// The result of `stdx.flags.parse`.
    flags: anytype,
) void {
    const Flags = @TypeOf(flags);

    inline for (@typeInfo(Flags).@"struct".field_names) |name| {
        if (!@hasField(@TypeOf(settings.*), name)) continue;
        if (@typeInfo(@FieldType(Flags, name)) != .optional) {
            @compileError("config: make the flag '" ++ name ++ "' optional");
        }
        if (@field(flags, name)) |given| @field(settings, name) = given;
    }
}

/// Writes the settings in use as ZON, one to a line.
///
/// ```zig
/// try stdx.config.show(stdout, parsed.value);
/// ```
///
/// A `u8` is written as a character, such as `'='`. A list is on one line.
///
/// Errors:
/// - `error.WriteFailed`: `writer` refused.
pub fn show(
    /// Gets the text. The caller flushes it.
    writer: *Io.Writer,
    /// A settings struct.
    settings: anytype,
) Io.Writer.Error!void {
    try showStruct(writer, settings, 0);
    try writer.writeByte('\n');
}

/// Writes one struct of `show`.
fn showStruct(
    /// Gets the text.
    writer: *Io.Writer,
    /// A settings struct.
    settings: anytype,
    /// The number of structs around this one.
    comptime depth: usize,
) Io.Writer.Error!void {
    const info = @typeInfo(@TypeOf(settings)).@"struct";

    try writer.writeAll(".{\n");
    inline for (info.field_names, info.field_types) |name, Field| {
        try writer.splatByteAll(' ', 4 * (depth + 1));
        try writer.print(".{f} = ", .{std.zig.fmtId(name)});
        if (@typeInfo(Field) == .@"struct") {
            try showStruct(writer, @field(settings, name), depth + 1);
        } else {
            try std.zon.stringify.serialize(@field(settings, name), .{
                .whitespace = false,
                .emit_codepoint_literals = if (Field == u8) .printable_ascii else .never,
            }, writer);
        }
        try writer.writeAll(",\n");
    }
    try writer.splatByteAll(' ', 4 * depth);
    try writer.writeByte('}');
}
