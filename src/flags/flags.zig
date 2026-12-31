//! Command line flags from a type. See flags.md.
//!
//! The fields of a struct are the flags, and a union of structs is a set of
//! commands. The parser makes the `--help` text from the same type.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fmt = @import("../fmt/fmt.zig");
const ByteSize = @import("../mem/mem.zig").ByteSize;

pub const Options = struct {
    /// The name in the help text. `parse` uses the name of the executable.
    program: []const u8 = "program",
    /// The byte between a name and its value, as in `--port=8080`.
    assignment_separator: u8 = '=',
    /// Gets the help text, or the message for bad input. `parse` ignores it.
    output: ?*Io.Writer = null,
};

/// `error.Help` means that the user asked for the help text.
pub const ParseError = error{ Help, InvalidArguments } || Allocator.Error || Io.Writer.Error;

/// Returns the arguments of this process. The result lives in `init.arena`.
///
/// Does not return for `--help` (exit code 0) or for bad input (exit code 2).
///
/// ```
/// const args = stdx.flags.parse(struct {
///     port: u16 = 8080,
///     verbose: bool = false,
/// }, init, .{});
/// ```
pub fn parse(comptime Args: type, init: std.process.Init, options: Options) Args {
    const arena = init.arena.allocator();
    const argv = init.minimal.args.toSlice(arena) catch |err| exit(init.io, .stderr(), @errorName(err), 2);

    var output: Io.Writer.Allocating = .init(arena);
    var named = options;
    named.output = &output.writer;
    if (argv.len > 0) named.program = std.fs.path.basename(argv[0]);

    return parseSlice(Args, arena, argv[@min(argv.len, 1)..], named) catch |err| switch (err) {
        error.Help => exit(init.io, .stdout(), output.written(), 0),
        error.InvalidArguments => exit(init.io, .stderr(), output.written(), 2),
        error.OutOfMemory, error.WriteFailed => exit(init.io, .stderr(), "error: out of memory\n", 2),
    };
}

fn exit(io: Io, file: Io.File, text: []const u8, code: u8) noreturn {
    // The process ends now, so there is no better place to report a failed write.
    file.writeStreamingAll(io, text) catch {};
    std.process.exit(code);
}

/// Parses `argv`, which does not contain the name of the program.
///
/// Strings in the result point into `argv`. Lists are allocated in `arena`, and
/// the parser does not free them one by one.
pub fn parseSlice(
    comptime Args: type,
    arena: Allocator,
    argv: []const [:0]const u8,
    options: Options,
) ParseError!Args {
    var parser: Parser = .{ .arena = arena, .argv = argv, .options = options };

    return parser.command(Args, "");
}

const Parser = struct {
    arena: Allocator,
    argv: []const [:0]const u8,
    options: Options,
    index: usize = 0,
    /// The commands that led here, each one after a space.
    path: []const u8 = "",

    fn next(parser: *Parser) ?[:0]const u8 {
        if (parser.index == parser.argv.len) return null;
        defer parser.index += 1;

        return parser.argv[parser.index];
    }

    /// Writes what is wrong. The caller can then add a hint with `hint`.
    fn fail(parser: *Parser, comptime format: []const u8, args: anytype) ParseError {
        if (parser.options.output) |output| {
            try output.print("error: " ++ format ++ "\n", args);
        }

        return error.InvalidArguments;
    }

    /// Writes how to correct the mistake.
    fn hint(parser: *Parser, comptime format: []const u8, args: anytype) Io.Writer.Error!void {
        if (parser.options.output) |output| {
            try output.print("hint: " ++ format ++ "\n", args);
        }
    }

    /// Ends a message with the command that shows the help text.
    fn more(parser: *Parser) Io.Writer.Error!void {
        if (parser.options.output) |output| {
            try output.print("Use '{s}{s} --help' for more.\n", .{ parser.options.program, parser.path });
        }
    }

    fn help(parser: *Parser, comptime T: type, comptime path: []const u8) ParseError {
        if (parser.options.output) |output| {
            try writeCommandHelp(T, path, output, parser.options);
        }

        return error.Help;
    }

    /// `path` is the commands that led here, each one after a space.
    fn command(parser: *Parser, comptime T: type, comptime path: []const u8) ParseError!T {
        parser.path = path;

        switch (@typeInfo(T)) {
            .@"union" => |info| {
                const name = parser.next() orelse return parser.noCommand(T);
                if (isHelp(name)) return parser.help(T, path);

                inline for (info.field_names, info.field_types) |field_name, Payload| {
                    const command_name = comptime dashed(field_name);

                    if (std.mem.eql(u8, name, command_name)) {
                        const child = path ++ " " ++ command_name;
                        const payload = if (Payload == void)
                            try parser.noFlags(child)
                        else
                            try parser.command(Payload, child);

                        return @unionInit(T, field_name, payload);
                    }
                }

                return parser.unknownCommand(T, name);
            },
            .@"struct" => return parser.flags(T, path),
            // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
            else => @compileError("flags: expected a struct or a union, found " ++ @typeName(T)),
        }
    }

    fn noCommand(parser: *Parser, comptime T: type) ParseError {
        const failure = parser.fail("a command is necessary", .{});
        try parser.hint("use one of: {s}", .{comptime joined(commandNames(T), ", ")});
        try parser.more();

        return failure;
    }

    fn unknownCommand(parser: *Parser, comptime T: type, name: []const u8) ParseError {
        const failure = parser.fail("unknown command '{s}'", .{name});
        const names = comptime commandNames(T);
        if (closest(name, names)) |near| {
            try parser.hint("did you mean '{s}'?", .{near});
        } else {
            try parser.hint("use one of: {s}", .{comptime joined(names, ", ")});
        }
        try parser.more();

        return failure;
    }

    fn noFlags(parser: *Parser, comptime path: []const u8) ParseError!void {
        parser.path = path;
        _ = try parser.flags(struct {}, path);
    }

    fn flags(parser: *Parser, comptime T: type, comptime path: []const u8) ParseError!T {
        comptime check(T);
        const names = comptime flagNames(T);

        var values: [names.len]std.ArrayList([:0]const u8) = @splat(.empty);
        var positionals: std.ArrayList([:0]const u8) = .empty;
        var only_positionals = false;

        while (parser.next()) |arg| {
            if (only_positionals or !isFlag(arg)) {
                try positionals.append(parser.arena, arg);
                continue;
            }
            if (isHelp(arg)) return parser.help(T, path);
            if (std.mem.eql(u8, arg, "--")) {
                only_positionals = true;
                continue;
            }
            try parser.flag(T, arg, &values);
        }

        // A stray word often explains why a flag is missing, so report it first.
        if (!@hasField(T, "positional") and positionals.items.len > 0) {
            return parser.unexpected(T, positionals.items[0]);
        }

        var result: T = undefined;
        inline for (names, 0..) |name, value_index| {
            @field(result, name) = try parser.resolve(T, name, values[value_index].items);
        }

        if (@hasField(T, "positional")) {
            result.positional = try parser.positional(@FieldType(T, "positional"), positionals.items);
        }

        return result;
    }

    /// Adds the text of one flag to the list of its field.
    fn flag(
        parser: *Parser,
        comptime T: type,
        arg: [:0]const u8,
        values: []std.ArrayList([:0]const u8),
    ) ParseError!void {
        const separator = std.mem.findScalar(u8, arg, parser.options.assignment_separator);
        const written = arg[0 .. separator orelse arg.len];

        inline for (comptime flagNames(T), 0..) |name, value_index| {
            const long = "--" ++ comptime dashed(name);
            const is_short = if (comptime shortName(T, name)) |byte|
                written.len == 2 and written[0] == '-' and written[1] == byte
            else
                false;

            if (is_short or std.mem.eql(u8, written, long)) {
                const Value = Scalar(@FieldType(T, name));
                const text: [:0]const u8 = if (separator) |at|
                    arg[at + 1 ..]
                else if (Value == bool)
                    "true"
                else
                    "";
                if (text.len == 0) return parser.noValue(written, comptime example(Value));

                return values[value_index].append(parser.arena, text);
            }
        }

        return parser.unknownFlag(T, written);
    }

    /// The hint repeats the next argument if it can be the value, as in `--port 80`.
    fn noValue(parser: *Parser, written: []const u8, shape: []const u8) ParseError {
        const failure = parser.fail("{s} needs a value", .{written});
        const rest = parser.argv[parser.index..];
        const given = if (rest.len > 0 and !isFlag(rest[0])) rest[0] else shape;

        try parser.hint("write {s}{c}{s}", .{ written, parser.options.assignment_separator, given });
        try parser.more();

        return failure;
    }

    fn unknownFlag(parser: *Parser, comptime T: type, written: []const u8) ParseError {
        const failure = parser.fail("unknown flag '{s}'", .{written});
        const names = comptime longNames(T);

        if (closest(std.mem.trimStart(u8, written, "-"), names)) |near| {
            try parser.hint("did you mean '--{s}'?", .{near});
        } else if (areShortNames(T, written)) {
            try parser.hint("write each short name alone, as in -{c} -{c}", .{ written[1], written[2] });
        }
        try parser.more();

        return failure;
    }

    fn unexpected(parser: *Parser, comptime T: type, argument: []const u8) ParseError {
        const failure = parser.fail("unexpected argument '{s}'", .{argument});

        for (comptime longNames(T)) |name| {
            if (std.mem.eql(u8, argument, name)) {
                try parser.hint("did you mean '--{s}'?", .{name});
            }
        }
        try parser.more();

        return failure;
    }

    /// Makes the value of one field from all the text that the user gave for it.
    fn resolve(
        parser: *Parser,
        comptime T: type,
        comptime name: []const u8,
        texts: []const [:0]const u8,
    ) ParseError!@FieldType(T, name) {
        const Field = @FieldType(T, name);
        const long = "--" ++ comptime dashed(name);

        if (texts.len == 0) {
            return defaultOf(T, name) orelse parser.missingFlag(long, comptime example(Scalar(Field)));
        }

        if (comptime isList(Field)) {
            return parser.list(Field, long, texts);
        }

        if (texts.len > 1) return parser.repeated(long);

        return parser.value(Field, long, texts[0]);
    }

    fn positional(parser: *Parser, comptime T: type, texts: []const [:0]const u8) ParseError!T {
        var result: T = undefined;
        var used: usize = 0;
        const info = @typeInfo(T).@"struct";

        inline for (info.field_names, info.field_types) |name, Field| {
            const label = "<" ++ comptime dashed(name) ++ ">";

            if (used == texts.len) {
                @field(result, name) = defaultOf(T, name) orelse
                    return parser.missingArgument(label);
            } else if (comptime isList(Field)) {
                @field(result, name) = try parser.list(Field, label, texts[used..]);
                used = texts.len;
            } else {
                @field(result, name) = try parser.value(Field, label, texts[used]);
                used += 1;
            }
        }

        if (used < texts.len) return parser.unexpected(struct {}, texts[used]);

        return result;
    }

    fn list(
        parser: *Parser,
        comptime T: type,
        label: []const u8,
        texts: []const [:0]const u8,
    ) ParseError!T {
        const Item = @typeInfo(T).pointer.child;
        const items = try parser.arena.alloc(Item, texts.len);

        for (items, texts) |*item, text| item.* = try parser.value(Item, label, text);

        return items;
    }

    fn value(parser: *Parser, comptime T: type, label: []const u8, text: [:0]const u8) ParseError!T {
        const Value = Scalar(T);

        return convert(Value, text) catch |err| parser.badValue(Value, label, text, err);
    }

    fn badValue(
        parser: *Parser,
        comptime T: type,
        label: []const u8,
        text: []const u8,
        err: anyerror,
    ) ParseError {
        const failure = parser.fail("bad value '{s}' for {s}", .{ text, label });

        try parser.valueHint(T, text, err);
        try parser.more();

        return failure;
    }

    /// Says which values are correct for `T`.
    fn valueHint(parser: *Parser, comptime T: type, text: []const u8, err: anyerror) Io.Writer.Error!void {
        if (T == Io.Duration) return parser.hint("use a duration, such as 30s or 1h30m", .{});
        if (T == ByteSize) return parser.hint("use a size, such as 512B or 64KiB", .{});
        if (comptime hasParse(T)) {
            return parser.hint("the value is not correct ({s})", .{@errorName(err)});
        }

        switch (@typeInfo(T)) {
            .int => try parser.hint("use a whole number from {d} to {d}", .{
                std.math.minInt(T), std.math.maxInt(T),
            }),
            .float => try parser.hint("use a number, such as 0.5", .{}),
            .bool => try parser.hint("use true or false", .{}),
            .@"enum" => try parser.badName(T, text),
            // lint:allow switch_else: `convert` cannot fail for a string.
            else => {},
        }
    }

    fn badName(parser: *Parser, comptime T: type, text: []const u8) Io.Writer.Error!void {
        const names: []const []const u8 = comptime std.meta.fieldNames(T);
        if (closest(text, names)) |near| return parser.hint("did you mean '{s}'?", .{near});

        return parser.hint("use one of: {s}", .{comptime joined(names, ", ")});
    }

    fn missingFlag(parser: *Parser, long: []const u8, shape: []const u8) ParseError {
        const failure = parser.fail("{s} is necessary", .{long});
        try parser.hint("add {s}{c}{s}", .{ long, parser.options.assignment_separator, shape });
        try parser.more();

        return failure;
    }

    fn missingArgument(parser: *Parser, label: []const u8) ParseError {
        const failure = parser.fail("{s} is necessary", .{label});
        try parser.hint("add a value for {s}", .{label});
        try parser.more();

        return failure;
    }

    fn repeated(parser: *Parser, long: []const u8) ParseError {
        const failure = parser.fail("{s} occurs more than one time", .{long});
        try parser.hint("keep only one {s}", .{long});
        try parser.more();

        return failure;
    }
};

fn convert(comptime T: type, text: [:0]const u8) !T {
    if (T == []const u8 or T == [:0]const u8) return text;
    if (T == bool) return fmt.parseBool(text, .{});
    if (T == Io.Duration) return fmt.parseDuration(text);
    if (T == ByteSize) return fmt.parseByteSize(text);
    if (comptime hasParse(T)) return T.parse(text);

    return switch (@typeInfo(T)) {
        .int => fmt.parseDecimal(T, text),
        .float => fmt.parseFloat(T, text),
        .@"enum" => std.meta.stringToEnum(T, text) orelse error.UnknownName,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => @compileError("flags: unsupported type " ++ @typeName(T)),
    };
}

fn hasParse(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union", .@"enum" => @hasDecl(T, "parse"),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// A slice of anything but bytes collects one item for each time it occurs.
fn isList(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |info| info.size == .slice and info.child != u8,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// The type of one value: `T` in `?T`.
fn Scalar(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => T,
    };
}

fn isHelp(arg: []const u8) bool {
    return std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h");
}

/// `-` alone and a negative number are positional arguments.
fn isFlag(arg: []const u8) bool {
    return arg.len > 1 and arg[0] == '-' and !std.ascii.isDigit(arg[1]);
}

/// A longer word than this gets no suggestion.
const suggestion_len_max = 64;

/// Returns the name that is nearest to `word`, or null if none is near.
pub fn closest(word: []const u8, names: []const []const u8) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_distance: usize = 3;

    for (names) |name| {
        if (word.len > suggestion_len_max or name.len > suggestion_len_max) continue;

        const found = distance(word, name);
        // A short word needs a closer match: `x` is not a typo of `to`.
        if (found < best_distance and found * 2 < name.len) {
            best = name;
            best_distance = found;
        }
    }

    return best;
}

/// The number of bytes to add, remove, change or swap to get `b` from `a`.
fn distance(a: []const u8, b: []const u8) usize {
    var rows: [3][suggestion_len_max + 1]usize = undefined;
    for (rows[1][0 .. b.len + 1], 0..) |*cell, column| cell.* = column;

    for (1..a.len + 1) |i| {
        const current = &rows[(i + 1) % 3];
        const previous = &rows[i % 3];
        const before = &rows[(i + 2) % 3];
        current[0] = i;

        for (1..b.len + 1) |j| {
            const change = previous[j - 1] + @intFromBool(a[i - 1] != b[j - 1]);
            current[j] = @min(change, previous[j] + 1, current[j - 1] + 1);

            const swapped = i > 1 and j > 1 and a[i - 1] == b[j - 2] and a[i - 2] == b[j - 1];
            if (swapped) current[j] = @min(current[j], before[j - 2] + 1);
        }
    }

    return rows[(a.len + 1) % 3][b.len];
}

/// What a hint shows for a value that the user did not give.
fn example(comptime T: type) []const u8 {
    return placeholder(if (isList(T)) @typeInfo(T).pointer.child else T);
}

fn joined(comptime names: []const []const u8, comptime separator: []const u8) []const u8 {
    comptime {
        var result: []const u8 = names[0];
        for (names[1..]) |name| result = result ++ separator ++ name;

        return result;
    }
}

fn commandNames(comptime T: type) []const []const u8 {
    comptime {
        var names: []const []const u8 = &.{};
        for (@typeInfo(T).@"union".field_names) |name| names = names ++ .{dashed(name)};

        return names;
    }
}

/// The long names that a user can type, without the two dashes.
fn longNames(comptime T: type) []const []const u8 {
    comptime {
        var names: []const []const u8 = &.{"help"};
        for (flagNames(T)) |name| names = names ++ .{dashed(name)};

        return names;
    }
}

/// True for short names in one group, such as `-pv`.
fn areShortNames(comptime T: type, written: []const u8) bool {
    if (written.len < 3 or written[1] == '-') return false;

    for (written[1..]) |byte| {
        var found = byte == 'h';
        inline for (comptime flagNames(T)) |name| {
            if (shortName(T, name) == byte) found = true;
        }
        if (!found) return false;
    }

    return true;
}

fn dashed(comptime name: []const u8) []const u8 {
    comptime {
        var result = name[0..name.len].*;
        std.mem.replaceScalar(u8, &result, '_', '-');
        const final = result;

        return &final;
    }
}

/// The names of the fields that are flags.
fn flagNames(comptime T: type) []const []const u8 {
    comptime {
        var names: []const []const u8 = &.{};
        for (@typeInfo(T).@"struct".field_names) |name| {
            if (!std.mem.eql(u8, name, "positional")) names = names ++ .{name};
        }

        return names;
    }
}

fn defaultOf(comptime T: type, comptime name: []const u8) ?@FieldType(T, name) {
    const info = @typeInfo(T).@"struct";
    const index = std.meta.fieldIndex(T, name).?;

    return info.field_attrs[index].defaultValue(@FieldType(T, name));
}

fn shortName(comptime T: type, comptime name: []const u8) ?u8 {
    if (!@hasDecl(T, "short")) return null;
    if (!@hasField(@TypeOf(T.short), name)) return null;

    return @field(T.short, name);
}

fn description(comptime T: type, comptime name: []const u8) []const u8 {
    if (!@hasDecl(T, "help")) return "";
    if (!@hasField(@TypeOf(T.help), name)) return "";

    return @field(T.help, name);
}

/// Stops the build for a mistake in the type, such as a name in `help` that is
/// not a field.
fn check(comptime T: type) void {
    comptime {
        if (@hasField(T, "help")) @compileError("flags: 'help' is reserved");

        for (.{ "help", "short" }) |decl| {
            if (!@hasDecl(T, decl)) continue;
            for (@typeInfo(@TypeOf(@field(T, decl))).@"struct".field_names) |name| {
                if (!@hasField(T, name) and !isPositionalName(T, name)) {
                    @compileError("flags: '" ++ decl ++ "' names no field: " ++ name);
                }
            }
        }

        for (flagNames(T)) |name| {
            if (shortName(T, name) == 'h') @compileError("flags: -h is reserved");
        }

        if (@hasField(T, "positional")) checkPositional(@FieldType(T, "positional"));
    }
}

fn isPositionalName(comptime T: type, comptime name: []const u8) bool {
    return @hasField(T, "positional") and @hasField(@FieldType(T, "positional"), name);
}

fn checkPositional(comptime T: type) void {
    comptime {
        const info = @typeInfo(T).@"struct";
        var optional_seen = false;

        for (info.field_names, info.field_types, 0..) |name, Field, index| {
            if (defaultOf(T, name) != null) {
                optional_seen = true;
            } else if (optional_seen) {
                @compileError("flags: a necessary argument follows an optional one: " ++ name);
            }
            if (isList(Field) and index + 1 != info.field_names.len) {
                @compileError("flags: a list must be the last argument: " ++ name);
            }
        }
    }
}

/// Writes the text that `--help` shows for the top level of `Args`.
///
/// ```
/// try stdx.flags.writeHelp(Args, writer, .{ .program = "serve" });
/// ```
pub fn writeHelp(comptime Args: type, writer: *Io.Writer, options: Options) Io.Writer.Error!void {
    return writeCommandHelp(Args, "", writer, options);
}

fn writeCommandHelp(
    comptime T: type,
    comptime path: []const u8,
    writer: *Io.Writer,
    options: Options,
) Io.Writer.Error!void {
    try writer.print("Usage: {s}{s}", .{ options.program, path });
    switch (@typeInfo(T)) {
        .@"union" => try writer.writeAll(" <command>\n"),
        .@"struct" => try writeUsage(T, writer),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => comptime unreachable,
    }
    if (@hasDecl(T, "about")) try writer.print("\n{s}\n", .{T.about});

    switch (@typeInfo(T)) {
        .@"union" => |info| {
            try writer.writeAll("\nCommands:\n");
            inline for (info.field_names) |name| {
                try writeRow(writer, "  " ++ comptime dashed(name), description(T, name));
                try writer.writeByte('\n');
            }
        },
        .@"struct" => try writeRows(T, writer, options.assignment_separator),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => comptime unreachable,
    }
}

fn writeUsage(comptime T: type, writer: *Io.Writer) Io.Writer.Error!void {
    try writer.writeAll(" [flags]");
    if (@hasField(T, "positional")) {
        const Positional = @FieldType(T, "positional");
        const info = @typeInfo(Positional).@"struct";

        inline for (info.field_names, info.field_types) |name, Field| {
            const label = comptime dashed(name) ++ if (isList(Field)) "..." else "";
            const is_optional = defaultOf(Positional, name) != null;

            try writer.writeAll(if (is_optional) " [" ++ label ++ "]" else " <" ++ label ++ ">");
        }
    }
    try writer.writeByte('\n');
}

fn writeRows(comptime T: type, writer: *Io.Writer, separator: u8) Io.Writer.Error!void {
    if (@hasField(T, "positional")) {
        const Positional = @FieldType(T, "positional");

        try writer.writeAll("\nArguments:\n");
        inline for (@typeInfo(Positional).@"struct".field_names) |name| {
            try writeRow(writer, "  " ++ comptime dashed(name), description(T, name));
            try writeDefault(Positional, name, writer);
        }
    }

    try writer.writeAll("\nFlags:\n");
    inline for (comptime flagNames(T)) |name| {
        const Value = Scalar(@FieldType(T, name));
        const short = if (comptime shortName(T, name)) |byte|
            "  -" ++ .{byte} ++ ", "
        else
            "      ";

        var buffer: [128]u8 = undefined;
        var label: Io.Writer = .fixed(&buffer);
        try label.writeAll(short ++ "--" ++ comptime dashed(name));
        if (Value != bool) {
            const Item = if (comptime isList(Value)) @typeInfo(Value).pointer.child else Value;
            try label.print("{c}{s}", .{ separator, comptime placeholder(Item) });
        }

        try writeRow(writer, label.buffered(), description(T, name));
        try writeDefault(T, name, writer);
    }
    try writeRow(writer, "  -h, --help", "Show this text");
    try writer.writeByte('\n');
}

fn writeRow(writer: *Io.Writer, label: []const u8, text: []const u8) Io.Writer.Error!void {
    const column = 30;

    try writer.writeAll(label);
    if (text.len == 0) return;
    try writer.splatByteAll(' ', column -| label.len);
    try writer.print(" {s}", .{text});
}

/// Ends a row with the default, or with a mark that the value is necessary.
fn writeDefault(comptime T: type, comptime name: []const u8, writer: *Io.Writer) Io.Writer.Error!void {
    const Field = @FieldType(T, name);

    if (defaultOf(T, name)) |default| {
        if (comptime !isList(Field) and Field != bool) {
            const known = if (@typeInfo(Field) == .optional) default else @as(?Field, default);
            if (known) |shown| try writeValue(writer, shown);
        }
    } else {
        try writer.writeAll(" (necessary)");
    }
    try writer.writeByte('\n');
}

fn writeValue(writer: *Io.Writer, shown: anytype) Io.Writer.Error!void {
    const T = @TypeOf(shown);

    if (T == []const u8 or T == [:0]const u8) return writer.print(" (default: {s})", .{shown});
    if (T == Io.Duration or T == ByteSize) return writer.print(" (default: {f})", .{shown});

    switch (@typeInfo(T)) {
        .int, .float => try writer.print(" (default: {d})", .{shown}),
        .@"enum" => try writer.print(" (default: {s})", .{@tagName(shown)}),
        // A type with its own `parse` has no text form that the parser knows.
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => {},
    }
}

/// What the help text and the messages show in the place of a value.
fn placeholder(comptime T: type) []const u8 {
    comptime {
        if (T == []const u8 or T == [:0]const u8) return "<text>";
        if (T == Io.Duration) return "<duration>";
        if (T == ByteSize) return "<size>";
        if (hasParse(T)) return "<value>";

        return switch (@typeInfo(T)) {
            .@"enum" => joined(std.meta.fieldNames(T), "|"),
            // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
            else => "<" ++ @typeName(T) ++ ">",
        };
    }
}
