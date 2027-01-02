//! The settings of a program, in a `config.zon` file that a person can edit.
//! See docs/config.md.
//!
//! ```zig
//! // The settings of your program, and the text of a new file.
//! const Settings = struct { port: u16 = 8080, log: stdx.log.Settings = .{} };
//! const App = stdx.config.File(Settings,
//!     \\.{
//!     \\    // .port = 8080,
//!     \\}
//!     \\
//! );
//!
//! // Defaults first, then the file, if there is one.
//! var parsed = try App.load(gpa, io, .cwd(), "config.zon", .{});
//! defer parsed.deinit();
//!
//! // A flag that the user gave wins over the file.
//! stdx.config.override(&parsed.value, args);
//!
//! // Give the `log` section to `stdx.log`.
//! try stdx.config.apply(io, .cwd(), parsed.value);
//! defer stdx.log.closeExport();
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const log = @import("../log/log.zig");
const zon = @import("../zon/zon.zig");
const terminal = @import("../Io/Terminal/terminal.zig");

// docs:context const Settings = struct { port: u16 = 8080, log: stdx.log.Settings = .{} };
// docs:context const App = stdx.config.File(Settings, ".{\n}\n");
// docs:context var parsed: stdx.zon.Parsed(Settings) = undefined;
// docs:context var args: struct { log_level: ?std.log.Level } = undefined;
// docs:context var init: std.process.Init = undefined;
// docs:context var stdout: *std.Io.Writer = undefined;

/// The `interface` section of `config.zon`: how the program looks to the person
/// who runs it. Put it in your settings type, and `File` adds its text at the top
/// of a new file.
///
/// ```zig
/// const Settings = struct { interface: stdx.config.Interface = .{} };
/// ```
///
/// A program cannot change these defaults. To force a value, call the function of
/// its module after `apply`, such as `stdx.Io.Terminal.setColourMode`.
pub const Interface = struct {
    /// If the output has colour.
    colour: terminal.ColourMode = .auto,

    /// The lines of this section in a new config file.
    pub const template =
        \\// Colour in the output: .auto, .always or .never.
        \\// .colour = .auto,
        \\
    ;

    /// `File` puts this section before the settings of the program.
    pub const at_top = true;
};

/// What `File.expectTemplate` can return.
pub const TemplateError = zon.ParseError || zon.Document.Error || error{
    /// The text gives a setting a value that is not its default.
    TestExpectedEqual,
    /// The text does not show a setting.
    SettingNotShown,
};

/// The config file of a settings type.
///
/// ```zig
/// const App = stdx.config.File(Settings, ".{\n    // .port = 8080,\n}\n");
/// try App.writeDefault(io, .cwd(), "config.zon");
/// ```
///
/// Returns a namespace with the functions that need the type and the text.
pub fn File(
    /// A struct in which each field has a default.
    comptime T: type,
    /// The text of a new file. It shows each setting with its default, one to a
    /// line, as in `// .port = 8080,`. Leave out the chunks: `File` adds them.
    /// With a chunk, `.{` and the last `}` must each be on their own line.
    comptime text: []const u8,
) type {
    return struct {
        /// The settings type.
        pub const Value = T;

        /// The text that `writeDefault` puts in a new file.
        pub const default_text = withChunks(T, text);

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
            try zon.writeTemplate(io, dir, path, default_text);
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
            try expectDefaults(T, gpa, default_text);

            const full = try uncomment(gpa, default_text);
            defer gpa.free(full);
            try expectDefaults(T, gpa, full);

            var document: zon.Document = try .init(gpa, full);
            defer document.deinit();
            try expectShown(T, "", &document);
        }
    };
}

/// A chunk is a struct with a `template`: the lines of its section in a new file.
fn isChunk(
    /// The type of a setting.
    comptime Field: type,
) bool {
    return @typeInfo(Field) == .@"struct" and @hasDecl(Field, "template");
}

/// Returns `true` when the two values are equal. It reads slices, unlike `==`.
fn isSame(
    /// A comptime value.
    comptime a: anytype,
    /// A value of the same type.
    comptime b: @TypeOf(a),
) bool {
    switch (@typeInfo(@TypeOf(a))) {
        .@"struct" => |info| for (info.field_names) |name| {
            if (!isSame(@field(a, name), @field(b, name))) return false;
        },
        .optional => {
            if (a == null or b == null) return a == null and b == null;

            return isSame(a.?, b.?);
        },
        .array => for (a, b) |x, y| {
            if (!isSame(x, y)) return false;
        },
        .pointer => |info| {
            if (info.size != .slice) return a == b;
            if (a.len != b.len) return false;
            for (a, b) |x, y| {
                if (!isSame(x, y)) return false;
            }
        },
        // lint:allow switch_else: the tags are those of `std`, and `==` does the rest.
        else => return a == b,
    }

    return true;
}

/// Returns `text` with a section for each chunk of `T`. A chunk with `at_top`
/// goes after the first `.{`, and each other one before the last `}`.
/// Stops the build when `T` changes the default of a chunk.
fn withChunks(
    /// The settings type.
    comptime T: type,
    /// The text of the settings of the program.
    comptime text: []const u8,
) []const u8 {
    comptime {
        @setEvalBranchQuota(100_000);
        const info = @typeInfo(T).@"struct";
        var top: []const u8 = "";
        var bottom: []const u8 = "";

        for (info.field_names, info.field_types) |name, Field| {
            if (!isChunk(Field)) continue;

            const value = @field(@as(T, .{}), name);
            if (!isSame(value, @as(Field, .{}))) {
                @compileError("config: '" ++ name ++ "' changes a default of " ++ @typeName(Field));
            }

            const section = sectionText(name, Field.template);
            if (@hasDecl(Field, "at_top")) top = top ++ section else bottom = bottom ++ section;
        }
        if (top.len + bottom.len == 0) return text;

        const open = std.mem.find(u8, "\n" ++ text, "\n.{\n") orelse
            @compileError("config: start the text with '.{' on its own line");
        const end = std.mem.findLast(u8, text, "\n}") orelse
            @compileError("config: end the text with '}' on its own line");
        const body = open + ".{\n".len;

        return text[0..body] ++ top ++ text[body .. end + 1] ++ bottom ++ text[end + 1 ..];
    }
}

/// Returns one section of a new file.
fn sectionText(
    /// The name of the field.
    comptime name: []const u8,
    /// The `template` of the chunk.
    comptime template: []const u8,
) []const u8 {
    comptime {
        var section: []const u8 = "    ." ++ name ++ " = .{\n";
        var lines = std.mem.splitScalar(u8, std.mem.trimEnd(u8, template, "\n"), '\n');
        while (lines.next()) |line| section = section ++ "        " ++ line ++ "\n";

        return section ++ "    },\n";
    }
}

/// Fails when `source` does not give each setting of `T` its default.
fn expectDefaults(
    /// The settings type.
    comptime T: type,
    /// Owns the parsed value while the check runs.
    gpa: Allocator,
    /// The text of a config file.
    source: []const u8,
) (zon.ParseError || error{
    /// A setting in the file differs from the default in `T`.
    TestExpectedEqual,
})!void {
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
) error{
    /// The file does not show one setting of `T`.
    SettingNotShown,
}!void {
    const info = @typeInfo(T).@"struct";

    inline for (info.field_names, info.field_types) |name, Field| {
        if (!document.has(prefix ++ name)) return error.SettingNotShown;
        if (@typeInfo(Field) == .@"struct") try expectShown(Field, prefix ++ name ++ ".", document);
    }
}

/// Gives the `stdx.log.Settings` chunk and the `Interface` chunk to their modules.
///
/// ```zig
/// try stdx.config.apply(io, .cwd(), parsed.value);
/// defer stdx.log.closeExport();
/// ```
///
/// It finds a chunk by its type, not its name. A type with neither chunk, or with
/// two of one type, stops the build. It does not apply the other chunks, such as
/// `stdx.flags.Settings`. For the effects, see
/// `stdx.log.Settings.apply` and `stdx.Io.Terminal.setColourMode`. An error
/// changes nothing.
///
/// Errors: see `stdx.log.Settings.ApplyError`.
pub fn apply(
    /// Does the file operations. It must live as long as the export.
    io: Io,
    /// The directory that the paths of the settings start from.
    dir: Io.Dir,
    /// The settings struct.
    settings: anytype,
) log.Settings.ApplyError!void {
    const log_name = comptime chunkName(@TypeOf(settings), log.Settings);
    const interface_name = comptime chunkName(@TypeOf(settings), Interface);
    if (log_name == null and interface_name == null) {
        @compileError("config: there is no chunk to apply");
    }

    // The log first, because only it can fail.
    if (log_name) |name| try @field(settings, name).apply(io, dir);
    if (interface_name) |name| terminal.setColourMode(@field(settings, name).colour);
}

/// Returns the name of the field of `T` with the type `Chunk`, or `null`. Stops
/// the build when there are two.
fn chunkName(
    /// The settings type.
    comptime T: type,
    /// The type of a chunk.
    comptime Chunk: type,
) ?[]const u8 {
    comptime {
        const info = @typeInfo(T).@"struct";
        var found: ?[]const u8 = null;

        for (info.field_names, info.field_types) |name, Field| {
            if (Field != Chunk) continue;
            if (found != null) @compileError("config: there are two " ++ @typeName(Chunk));
            found = name;
        }

        return found;
    }
}

/// Puts the flags that the user gave on top of the settings.
///
/// ```zig
/// const args = stdx.flags.parse(struct { log_level: ?std.log.Level = null }, init, .{});
/// // `--log-level=warn` changes `log.level`.
/// stdx.config.override(&parsed.value, args);
/// ```
///
/// A flag changes the setting of the same name when its value is not null. A flag
/// `<section>_<field>` changes that field of that section. The flag `colour` also
/// changes the colour of an `Interface`. Other flags have no effect here. A flag for a setting must be optional, or the build stops: a
/// default would hide the value of the file. A name that fits two settings also
/// stops the build. Strings are not copied, so the flags must live as long as the
/// settings.
pub fn override(
    /// A pointer to the settings struct.
    settings: anytype,
    /// The result of `stdx.flags.parse`.
    flags: anytype,
) void {
    const Flags = @TypeOf(flags);
    const Settings = @TypeOf(settings.*);

    inline for (@typeInfo(Flags).@"struct".field_names) |name| {
        const target = comptime targetOf(Settings, name);
        if (target) |path| {
            if (@typeInfo(@FieldType(Flags, name)) != .optional) {
                @compileError("config: make the flag '" ++ name ++ "' optional");
            }
            if (@field(flags, name)) |given| {
                if (path.section) |section| {
                    @field(@field(settings, section), path.field) = given;
                } else {
                    @field(settings, path.field) = given;
                }
            }
        }
    }
}

/// The setting that a flag changes.
const Target = struct {
    /// The section of the setting, or `null` at the top level.
    section: ?[]const u8,
    /// The name of the field.
    field: []const u8,
};

/// Returns the setting of the flag `name`, or `null` when there is none. Stops
/// the build when two settings fit.
fn targetOf(
    /// The settings type.
    comptime Settings: type,
    /// The name of a flag.
    comptime name: []const u8,
) ?Target {
    comptime {
        @setEvalBranchQuota(100_000);
        const info = @typeInfo(Settings).@"struct";
        var found: ?Target = if (@hasField(Settings, name)) .{ .section = null, .field = name } else null;

        for (info.field_names, info.field_types) |section, Section| {
            if (@typeInfo(Section) != .@"struct") continue;

            for (@typeInfo(Section).@"struct".field_names) |field| {
                const is_colour = Section == Interface and std.mem.eql(u8, name, "colour") and
                    std.mem.eql(u8, field, "colour");
                if (!is_colour and !std.mem.eql(u8, name, section ++ "_" ++ field)) continue;
                if (found != null) @compileError("config: the flag '" ++ name ++ "' fits two settings");
                found = .{ .section = section, .field = field };
            }
        }

        return found;
    }
}

/// Writes the settings in use as ZON, one to a line.
///
/// ```zig
/// try stdx.config.show(stdout, parsed.value);
/// ```
///
/// A `u8` that is printable is written as a character, such as `'a'`. A list is
/// on one line.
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
