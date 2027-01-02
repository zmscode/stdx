//! Command line flags from a type. See docs/flags.md.
//!
//! The fields of a struct are the flags, and a union of structs is a set of
//! commands. The parser makes the `--help` text from the same type.
//!
//! ```zig
//! // The type names the flags, their types and their defaults.
//! const Args = struct { port: u16 = 8080, verbose: bool = false };
//!
//! // For bad input or `--help`, `parse` writes a message and ends the process.
//! const args = stdx.flags.parse(Args, init, .{});
//! ```

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const fmt = @import("../fmt/fmt.zig");
const ByteSize = @import("../mem/mem.zig").ByteSize;
const Date = @import("../time/Date.zig");
const field_shape = @import("shape.zig");
const guess = @import("guess.zig");
const completions = @import("completions.zig");

// docs:context var init: std.process.Init = undefined;
const Scalar = field_shape.Scalar;
const dashed = field_shape.dashed;
const description = field_shape.description;
const flagNames = field_shape.flagNames;
const hasCommand = field_shape.hasCommand;
const isBare = field_shape.isBare;
const isCount = field_shape.isCount;
const isList = field_shape.isList;
const shortName = field_shape.shortName;

pub const writeFishCompletions = completions.writeFish;
pub const CompletionError = completions.Error;
pub const Closest = guess.Closest;
pub const Settings = guess.Settings;
pub const Flag = field_shape.Flag;
pub const CommandInfo = field_shape.CommandInfo;

/// How `parse`, `parseSlice` and the writers behave.
///
/// ```zig
/// // Collect the message for bad input, to show it in another place.
/// var output: std.Io.Writer.Allocating = .init(gpa);
/// defer output.deinit();
/// const options: stdx.flags.Options = .{ .program = "serve", .output = &output.writer };
/// ```
pub const Options = struct {
    /// The name in the help text. `parse` uses the name of the executable.
    program: []const u8 = "program",
    /// The byte between a name and its value, as in `--port=8080`.
    assignment_separator: u8 = '=',
    /// Gets the help text, or the message for bad input. Without it, `parseSlice`
    /// writes no text. `parse` ignores it.
    output: ?*Io.Writer = null,
    /// Wrong names and groups of short names, often from `config.zon`.
    settings: Settings = .{},
    /// The answers to a question about a wrong name. Without it, the parser
    /// cannot ask. `parse` sets it to stdin when stdin is a terminal, and to
    /// null when it is not.
    answers: ?*Io.Reader = null,
    /// Gets the questions and the notes about a guess. `parse` uses stderr.
    prompt: ?*Io.Writer = null,
};

/// Why `parseSlice` gave no result. `error.OutOfMemory` means that `arena` is
/// full, and `error.WriteFailed` that a writer failed.
pub const ParseError = error{
    /// The user asked for the help text or the completion file. The parser
    /// wrote it to `Options.output`, if that is set.
    Help,
    /// The command line is wrong. `Options.output` has the message.
    InvalidArguments,
} || Allocator.Error || Io.Writer.Error;

/// Returns the arguments of this process. The result lives in `init.arena`.
///
/// Reads `Args` as `parseSlice` does. Does not return for `--help` or
/// `--completions=fish` (exit code 0), or for bad input (exit code 2). It also
/// ends with exit code 2 when memory or a write fails.
///
/// It blocks while it writes the text. It also blocks for the answer to a
/// question about a wrong name, when stdin is a terminal.
///
/// ```zig
/// // `--port=9000 --verbose` changes both defaults.
/// const args = stdx.flags.parse(struct {
///     port: u16 = 8080,
///     verbose: bool = false,
/// }, init, .{});
/// ```
pub fn parse(
    /// The type of the result: a struct of flags, or a union of commands.
    comptime Args: type,
    /// Gives the arguments, the arena and the `Io` of the process.
    init: std.process.Init,
    /// Only `assignment_separator` and `settings` apply. `parse` sets the other fields.
    options: Options,
) Args {
    const arena = init.arena.allocator();
    const argv = init.minimal.args.toSlice(arena) catch |err| exit(init.io, .stderr(), @errorName(err), 2);

    var output: Io.Writer.Allocating = .init(arena);
    var named = options;
    named.output = &output.writer;
    if (argv.len > 0) named.program = std.fs.path.basename(argv[0]);

    var answer_buffer: [64]u8 = undefined;
    var stdin = Io.File.stdin().readerStreaming(init.io, &answer_buffer);
    var prompt = Io.File.stderr().writerStreaming(init.io, &.{});
    // A script has no person to answer, so the parser must not wait for one.
    const is_terminal = Io.File.stdin().isTty(init.io) catch false;
    named.answers = if (is_terminal) &stdin.interface else null;
    named.prompt = &prompt.interface;

    return parseSlice(Args, arena, argv[@min(argv.len, 1)..], named) catch |err| switch (err) {
        error.Help => exit(init.io, .stdout(), output.written(), 0),
        error.InvalidArguments => exit(init.io, .stderr(), output.written(), 2),
        error.OutOfMemory, error.WriteFailed => exit(init.io, .stderr(), "error: out of memory\n", 2),
    };
}

/// Writes `text` to `file` and ends the process with `code`. A failed write does
/// not change this.
fn exit(
    /// Does the write.
    io: Io,
    /// Gets the text, stdout or stderr.
    file: Io.File,
    /// The help text or the message.
    text: []const u8,
    /// The exit code of the process.
    code: u8,
) noreturn {
    // The process ends now, so there is no better place to report a failed write.
    file.writeStreamingAll(io, text) catch {};
    std.process.exit(code);
}

/// Returns the arguments in `argv`, which does not contain the name of the
/// program.
///
/// Strings in the result point into `argv`. Lists are allocated in `arena`, and
/// the parser does not free them one by one.
///
/// It blocks on `options.answers` when it asks about a wrong name.
///
/// A mistake in `Args` stops the build: a field with the name `help`, the short
/// name `h`, a list that is not the last argument, or a `flags` name that is not
/// a field. The build does not find two flags with one short name. The first
/// field then gets the value.
///
/// ```zig
/// var arena: std.heap.ArenaAllocator = .init(gpa);
/// defer arena.deinit();
///
/// // A test gives the arguments itself.
/// const Args = struct { port: u16 = 8080 };
/// const args = try stdx.flags.parseSlice(Args, arena.allocator(), &.{"--port=9000"}, .{});
/// // args.port is 9000
/// ```
///
/// Errors:
/// - `error.Help`: `--help`, `-h`, the command `help`, or `--completions=fish`.
/// - `error.InvalidArguments`: the command line is wrong.
/// - `error.OutOfMemory`: `arena` cannot give more memory.
/// - `error.WriteFailed`: `output` or `prompt` failed. `--help` also gives it for a
///   flag whose name and values need more than 128 bytes in the help text.
pub fn parseSlice(
    /// The type of the result: a struct of flags, or a union of commands.
    comptime Args: type,
    /// Owns the lists and the temporary memory of the parser.
    arena: Allocator,
    /// The arguments of the command line.
    argv: []const [:0]const u8,
    /// The writers, the separator and the settings.
    options: Options,
) ParseError!Args {
    var parser: Parser = .{ .arena = arena, .argv = argv, .options = options };

    if (!@hasField(Args, "completions") and argv.len == 1) {
        if (std.mem.startsWith(u8, argv[0], "--completions")) return parser.completion(Args, argv[0]);
    }

    return parser.command(Args, "");
}

/// The state of one call of `parseSlice`.
const Parser = struct {
    /// Owns the lists of the result.
    arena: Allocator,
    /// The command line, without the name of the program.
    argv: []const [:0]const u8,
    /// The options of the call.
    options: Options,
    /// The index in `argv` of the next argument.
    index: usize = 0,
    /// The commands that led here, each one after a space.
    path: []const u8 = "",
    /// The long names of the flags that must come before a command.
    outer: []const []const u8 = &.{},

    /// Returns the next argument and moves past it, or returns null at the end.
    fn next(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
    ) ?[:0]const u8 {
        if (parser.index == parser.argv.len) return null;
        defer parser.index += 1;

        return parser.argv[parser.index];
    }

    /// Writes what is wrong. The caller can then add a hint with `hint`. Returns
    /// `error.InvalidArguments`, or `error.WriteFailed` when the write fails.
    /// `args` is a tuple with the values for `format`.
    fn fail(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The format of the message, without "error: ".
        comptime format: []const u8,
        /// The values for `format`.
        args: anytype,
    ) ParseError {
        if (parser.options.output) |output| {
            try output.print("error: " ++ format ++ "\n", args);
        }

        return error.InvalidArguments;
    }

    /// Writes how to correct the mistake. `args` is a tuple with the values for
    /// `format`.
    fn hint(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The format of the hint, without "hint: ".
        comptime format: []const u8,
        /// The values for `format`.
        args: anytype,
    ) Io.Writer.Error!void {
        if (parser.options.output) |output| {
            try output.print("hint: " ++ format ++ "\n", args);
        }
    }

    /// Ends a message with the command that shows the help text.
    fn more(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
    ) Io.Writer.Error!void {
        if (parser.options.output) |output| {
            try output.print("Use '{s}{s} --help' for more.\n", .{ parser.options.program, parser.path });
        }
    }

    /// Writes the help text of one command. Returns `error.Help`, or
    /// `error.WriteFailed` when the write fails.
    fn help(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type whose help text it writes.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) ParseError {
        if (parser.options.output) |output| {
            try writeCommandHelp(T, path, output, parser.options);
        }

        return error.Help;
    }

    /// Reads the rest of the command line as a `T`. A union needs the name of a
    /// command next. Any type other than a struct or a union stops the build.
    fn command(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type of the command: a struct of flags, or a union of commands.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) ParseError!T {
        parser.path = path;

        switch (@typeInfo(T)) {
            .@"union" => {
                const name = parser.next() orelse return parser.noCommand(T);
                return parser.named(T, T, path, name);
            },
            .@"struct" => return parser.flags(T, path),
            // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
            else => @compileError("flags: expected a struct or a union, found " ++ @typeName(T)),
        }
    }

    /// Reads the command with the name `name`, and all that follows it. `Shown`
    /// is the type whose help text belongs to `path`: `T`, or the struct with the
    /// `command` field.
    fn named(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The union of commands.
        comptime T: type,
        /// The type of the help text for `path`.
        comptime Shown: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
        /// The name that the user typed.
        name: []const u8,
    ) ParseError!T {
        @setEvalBranchQuota(field_shape.branch_quota);
        comptime field_shape.checkEntries(T);
        if (isHelp(name)) return parser.help(Shown, path);

        if (try parser.dispatch(T, path, name)) |result| return result;
        // A command of the program with the name `help` comes first.
        if (std.mem.eql(u8, name, "help")) return parser.helpFor(Shown, path);

        const names = comptime commandNames(T);
        if (closest(name, names)) |near| {
            const confirm = guess.needsConfirm(T, near);
            if (try parser.accept("the command", name, near, confirm)) {
                return (try parser.dispatch(T, path, near)).?;
            }
        }

        return parser.unknownCommand(T, name);
    }

    /// `help serve` shows the text of `serve --help`. Reads the command names that
    /// follow `help`. Always returns an error: `error.Help`, or
    /// `error.InvalidArguments` for a name that is not a command.
    fn helpFor(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type that the names so far lead to.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) ParseError {
        @setEvalBranchQuota(field_shape.branch_quota);
        parser.path = path;
        const name = parser.next() orelse return parser.help(T, path);

        const Commands = if (hasCommand(T)) @FieldType(T, "command") else T;
        if (@typeInfo(Commands) != .@"union") return parser.unexpected(struct {}, name);

        const info = @typeInfo(Commands).@"union";
        inline for (info.field_names, info.field_types) |field_name, Payload| {
            const command_name = comptime dashed(field_name);

            if (std.mem.eql(u8, name, command_name)) {
                const Child = if (Payload == void) struct {} else Payload;
                return parser.helpFor(Child, path ++ " " ++ command_name);
            }
        }

        return parser.unknownCommand(Commands, name);
    }

    /// Runs the command with this name, or returns null when there is none.
    fn dispatch(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The union of commands.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
        /// The name of the command, as the user types it.
        name: []const u8,
    ) ParseError!?T {
        @setEvalBranchQuota(field_shape.branch_quota);
        const info = @typeInfo(T).@"union";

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

        return null;
    }

    /// Whether to use `near` for a wrong name, as the settings say. It can write a
    /// note or a question to `prompt`, and then blocks for the answer.
    fn accept(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// What the name is, for the message.
        comptime kind: []const u8,
        /// The name that the user typed.
        written: []const u8,
        /// The closest name.
        near: []const u8,
        /// Whether the user must agree, also with `.run`.
        confirm: bool,
    ) ParseError!bool {
        const mode = parser.options.settings.closest;
        if (mode == .hint) return false;

        if (mode == .run and !confirm) {
            if (parser.options.prompt) |prompt| {
                try prompt.print("note: '{s}' assumed to be " ++ kind ++ " '{s}'\n", .{ written, near });
                try prompt.flush();
            }
            return true;
        }

        const answers = parser.options.answers orelse return false;
        const prompt = parser.options.prompt orelse return false;
        var buffer: [96]u8 = undefined;
        const meaning = std.fmt.bufPrint(&buffer, kind ++ " '{s}'", .{near}) catch near;

        return guess.ask(answers, prompt, written, meaning);
    }

    /// Writes the completion file for `--completions=fish`. Always returns an error:
    /// `error.Help` when it wrote the file, `error.InvalidArguments` for another
    /// shell or separator.
    fn completion(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type of the arguments.
        comptime T: type,
        /// The argument, which starts with `--completions`.
        arg: []const u8,
    ) ParseError {
        const wanted = [_]u8{ '-', '-' } ++ "completions";
        const rest = arg[wanted.len..];
        const separator = parser.options.assignment_separator;

        if (rest.len == 0 or rest[0] != separator or !std.mem.eql(u8, rest[1..], "fish")) {
            const failure = parser.fail("completions are only for fish", .{});
            try parser.hint("write --completions{c}fish", .{separator});
            return failure;
        }
        if (parser.options.output) |output| {
            completions.writeFish(T, output, parser.options) catch |err| switch (err) {
                error.WriteFailed => return error.WriteFailed,
                error.UnsupportedSeparator => return parser.fail("fish needs '=' for values", .{}),
            };
        }

        return error.Help;
    }

    /// Reports that the command is missing. Returns `error.InvalidArguments`.
    fn noCommand(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The union of commands.
        comptime T: type,
    ) ParseError {
        @setEvalBranchQuota(field_shape.branch_quota);
        const failure = parser.fail("a command is necessary", .{});
        try parser.hint("use one of: {s}", .{comptime joined(commandNames(T), ", ")});
        try parser.more();

        return failure;
    }

    /// Reports a wrong command name, with the closest name or all names. Returns
    /// `error.InvalidArguments`.
    fn unknownCommand(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The union of commands.
        comptime T: type,
        /// The name that the user typed.
        name: []const u8,
    ) ParseError {
        @setEvalBranchQuota(field_shape.branch_quota);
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

    /// Reads the arguments of a command that has no flags. It accepts only `--help`
    /// and `-h`.
    fn noFlags(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) ParseError!void {
        parser.path = path;
        _ = try parser.flags(struct {}, path);
    }

    /// Reads all the arguments that remain as the flags and positional arguments of
    /// `T`. A command name ends the flags of a struct with a `command` field. A
    /// mistake in `T` stops the build.
    fn flags(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) ParseError!T {
        @setEvalBranchQuota(field_shape.branch_quota);
        comptime check(T);
        const names = comptime flagNames(T);

        var values: [names.len]std.ArrayList([:0]const u8) = @splat(.empty);
        var positionals: std.ArrayList([:0]const u8) = .empty;
        var only_positionals = false;
        var chosen: if (hasCommand(T)) ?@FieldType(T, "command") else void = if (hasCommand(T)) null else {};

        while (parser.next()) |arg| {
            if (hasCommand(T) and !isFlag(arg)) {
                // The command takes all the arguments that remain.
                parser.outer = try std.mem.concat(parser.arena, []const u8, &.{ parser.outer, comptime longNames(T) });
                chosen = try parser.named(@FieldType(T, "command"), T, path, arg);
                break;
            }
            if (only_positionals or !isFlag(arg)) {
                try positionals.append(parser.arena, arg);
                continue;
            }
            if (isHelp(arg)) return parser.help(T, path);
            if (std.mem.eql(u8, arg, "--")) {
                only_positionals = true;
                continue;
            }
            try parser.flag(T, path, arg, &values);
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
        if (hasCommand(T)) {
            parser.path = path;
            result.command = chosen orelse defaultOf(T, "command") orelse
                return parser.noCommand(@FieldType(T, "command"));
        }

        return result;
    }

    /// Adds the text of one flag to the list of its field.
    fn flag(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
        /// The argument, which starts with `-`.
        arg: [:0]const u8,
        /// The texts of each flag, in the order of `flagNames`.
        values: []std.ArrayList([:0]const u8),
    ) ParseError!void {
        @setEvalBranchQuota(field_shape.branch_quota);
        const separator = std.mem.findScalar(u8, arg, parser.options.assignment_separator);
        const written = arg[0 .. separator orelse arg.len];

        if (try parser.take(T, arg, written, values)) return;
        if (try parser.group(T, arg, values)) return;

        // Only a long name can be a wrong spelling of a long name.
        if (std.mem.startsWith(u8, written, "--")) {
            if (closest(written[2..], comptime longNames(T))) |near| {
                const confirm = guess.needsConfirm(T, near);
                const long = try std.fmt.allocPrint(parser.arena, "--{s}", .{near});
                if (try parser.accept("the flag", written, long, confirm)) {
                    return parser.guessed(T, path, arg, long, values);
                }
            }
        }

        return parser.unknownFlag(T, written);
    }

    /// Adds the value of the flag that `written` names. Returns false when `T` has no
    /// such flag. A flag without `=` and with no value gives "true" for a `bool` or a
    /// count.
    fn take(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The full argument. The value follows the first separator.
        arg: [:0]const u8,
        /// The name with its dashes, long or short.
        written: []const u8,
        /// The texts of each flag, in the order of `flagNames`.
        values: []std.ArrayList([:0]const u8),
    ) ParseError!bool {
        @setEvalBranchQuota(field_shape.branch_quota);
        const separator = std.mem.findScalar(u8, arg, parser.options.assignment_separator);

        inline for (comptime flagNames(T), 0..) |name, value_index| {
            const long = "--" ++ comptime dashed(name);
            const is_short = if (comptime shortName(T, name)) |byte|
                written.len == 2 and written[0] == '-' and written[1] == byte
            else
                false;

            if (is_short or std.mem.eql(u8, written, long)) {
                const Value = Scalar(@FieldType(T, name));
                if (comptime isCount(T, name)) {
                    if (separator != null) return parser.extraValue(written);
                }
                const text: [:0]const u8 = if (separator) |at|
                    arg[at + 1 ..]
                else if (comptime isBare(T, name))
                    "true"
                else
                    "";
                if (text.len == 0) return parser.noValue(written, comptime example(Value));

                try values[value_index].append(parser.arena, text);
                return true;
            }
        }

        return false;
    }

    /// Takes a flag with the name that the parser guessed.
    fn guessed(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
        /// The argument that the user typed.
        arg: [:0]const u8,
        /// The guessed name, with two dashes.
        long: []const u8,
        /// The texts of each flag, in the order of `flagNames`.
        values: []std.ArrayList([:0]const u8),
    ) ParseError!void {
        if (std.mem.eql(u8, long, "--help")) return parser.help(T, path);

        const separator = std.mem.findScalar(u8, arg, parser.options.assignment_separator);
        const found = try parser.take(T, if (separator) |at| arg[at.. :0] else "", long, values);
        std.debug.assert(found);
    }

    /// Reads `-vx` as `-v -x`. Returns false when the settings or the names do not
    /// allow it. A group of one counting flag, such as `-vvv`, needs no setting.
    fn group(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The argument, which starts with `-`.
        arg: []const u8,
        /// The texts of each flag, in the order of `flagNames`.
        values: []std.ArrayList([:0]const u8),
    ) ParseError!bool {
        @setEvalBranchQuota(field_shape.branch_quota);
        if (arg.len < 3 or arg[1] == '-') return false;
        // One letter again and again needs no setting when it counts, as in `-vvv`.
        const is_count = std.mem.allEqual(u8, arg[1..], arg[1]) and isCounter(T, arg[1]);
        if (!parser.options.settings.group_short and !is_count) return false;
        // All the letters must be correct before one of them counts.
        for (arg[1..]) |byte| {
            if (!isSwitch(T, byte)) return false;
        }

        for (arg[1..]) |byte| {
            inline for (comptime flagNames(T), 0..) |name, value_index| {
                if (shortName(T, name) == byte) try values[value_index].append(parser.arena, "true");
            }
        }

        return true;
    }

    /// Reports a value for a flag that counts. Returns `error.InvalidArguments`.
    fn extraValue(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The name of the flag, as the user typed it.
        written: []const u8,
    ) ParseError {
        const failure = parser.fail("{s} takes no value", .{written});
        try parser.hint("write {s} one time for each step", .{written});
        try parser.more();

        return failure;
    }

    /// Reports a flag without its value. Returns `error.InvalidArguments`.
    ///
    /// The hint repeats the next argument if it can be the value, as in `--port 80`.
    fn noValue(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The name of the flag, as the user typed it.
        written: []const u8,
        /// The example value, used when no argument can be the value.
        shape: []const u8,
    ) ParseError {
        const failure = parser.fail("{s} needs a value", .{written});
        const rest = parser.argv[parser.index..];
        const given = if (rest.len > 0 and !isFlag(rest[0])) rest[0] else shape;

        try parser.hint("write {s}{c}{s}", .{ written, parser.options.assignment_separator, given });
        try parser.more();

        return failure;
    }

    /// Reports a wrong flag name. Returns `error.InvalidArguments`. The hint can
    /// move the flag before the command, give the closest name or split a group.
    fn unknownFlag(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The name with its dashes, without the value.
        written: []const u8,
    ) ParseError {
        @setEvalBranchQuota(field_shape.branch_quota);
        const failure = parser.fail("unknown flag '{s}'", .{written});
        const names = comptime longNames(T);

        const long = std.mem.trimStart(u8, written, "-");
        if (isOneOf(parser.outer, long) and std.mem.startsWith(u8, written, "--")) {
            try parser.hint("write {s} before the command", .{written});
        } else if (closest(long, names)) |near| {
            try parser.hint("did you mean '--{s}'?", .{near});
        } else if (areShortNames(T, written)) {
            try parser.hint("write each short name alone, as in -{c} -{c}", .{ written[1], written[2] });
        }
        try parser.more();

        return failure;
    }

    /// Reports an argument that has no place. Returns `error.InvalidArguments`. An
    /// argument that equals a long flag name gets a hint to add `--`.
    fn unexpected(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The argument.
        argument: []const u8,
    ) ParseError {
        @setEvalBranchQuota(field_shape.branch_quota);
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
    /// Without text, it returns the default, and 0 for a count without one.
    ///
    /// Errors:
    /// - `error.InvalidArguments`: a necessary flag is absent, a value is wrong, or
    ///   the flag occurs again but is not a list or a count.
    fn resolve(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of flags.
        comptime T: type,
        /// The name of the field.
        comptime name: []const u8,
        /// The values that the user gave, in order.
        texts: []const [:0]const u8,
    ) ParseError!@FieldType(T, name) {
        @setEvalBranchQuota(field_shape.branch_quota);
        const Field = @FieldType(T, name);
        const long = "--" ++ comptime dashed(name);

        if (comptime isCount(T, name)) {
            if (texts.len == 0) return defaultOf(T, name) orelse 0;
            return std.math.cast(Field, texts.len) orelse std.math.maxInt(Field);
        }
        if (texts.len == 0) {
            return defaultOf(T, name) orelse parser.missingFlag(long, comptime example(Scalar(Field)));
        }

        if (comptime isList(Field)) {
            return parser.list(Field, long, texts);
        }

        if (texts.len > 1) return parser.repeated(long);

        return parser.value(Field, long, texts[0]);
    }

    /// Returns the arguments without a name, in field order. A list takes all that
    /// remain. A field without an argument gets its default.
    ///
    /// Errors:
    /// - `error.InvalidArguments`: an argument is absent, wrong or too many.
    fn positional(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The struct of the `positional` field.
        comptime T: type,
        /// The arguments without a name.
        texts: []const [:0]const u8,
    ) ParseError!T {
        @setEvalBranchQuota(field_shape.branch_quota);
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

    /// Returns one item for each text, in a slice that `arena` owns.
    fn list(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The slice type of the field.
        comptime T: type,
        /// The name of the flag or argument, for the message.
        label: []const u8,
        /// The texts of the items.
        texts: []const [:0]const u8,
    ) ParseError!T {
        const Item = @typeInfo(T).pointer.child;
        const items = try parser.arena.alloc(Item, texts.len);

        for (items, texts) |*item, text| item.* = try parser.value(Item, label, text);

        return items;
    }

    /// Returns `text` as a `T`. A string result points to `text`. For a text that is
    /// not correct, it returns `error.InvalidArguments`.
    fn value(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type of the value, which can be optional.
        comptime T: type,
        /// The name of the flag or argument, for the message.
        label: []const u8,
        /// The text of one value.
        text: [:0]const u8,
    ) ParseError!T {
        const Value = Scalar(T);

        if (Value == [:0]const u8) return text;

        return fmt.parseValue(Value, text) catch |err| parser.badValue(Value, label, text, err);
    }

    /// Reports a value that `parseValue` refused. Returns
    /// `error.InvalidArguments`.
    fn badValue(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type of the value.
        comptime T: type,
        /// The name of the flag or argument.
        label: []const u8,
        /// The text that the user gave.
        text: []const u8,
        /// The error of `parseValue`.
        err: anyerror,
    ) ParseError {
        const failure = parser.fail("bad value '{s}' for {s}", .{ text, label });

        try parser.valueHint(T, text, err);
        try parser.more();

        return failure;
    }

    /// Says which values are correct for `T`.
    fn valueHint(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The type of the value.
        comptime T: type,
        /// The text that the user gave.
        text: []const u8,
        /// The error of `parseValue`. Only a type with `parse` shows its name.
        err: anyerror,
    ) Io.Writer.Error!void {
        @setEvalBranchQuota(field_shape.branch_quota);
        if (T == Io.Duration) return parser.hint("use a duration, such as 30s or 1h30m", .{});
        if (T == ByteSize) return parser.hint("use a size, such as 512B or 64KiB", .{});
        if (T == Io.net.IpAddress) return parser.hint("use an address, such as 127.0.0.1:8080 or [::1]:8080", .{});
        if (comptime hasParse(T)) {
            // A type can say which values are correct.
            if (@hasDecl(T, "value_hint")) return parser.hint("{s}", .{@as([]const u8, T.value_hint)});

            return parser.hint("the value is not correct ({s})", .{@errorName(err)});
        }

        switch (@typeInfo(T)) {
            .int => try parser.hint("use a whole number from {d} to {d}", .{
                std.math.minInt(T), std.math.maxInt(T),
            }),
            .float => try parser.hint("use a number, such as 0.5", .{}),
            .bool => try parser.hint("use true or false", .{}),
            .@"enum" => try parser.badName(T, text),
            // lint:allow switch_else: `parseValue` cannot fail for a string.
            else => {},
        }
    }

    /// Writes a hint for a wrong enum name: the closest name, or all names. Enum names
    /// keep their `_`.
    fn badName(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The enum.
        comptime T: type,
        /// The text that the user gave.
        text: []const u8,
    ) Io.Writer.Error!void {
        @setEvalBranchQuota(field_shape.branch_quota);
        const names: []const []const u8 = comptime std.meta.fieldNames(T);
        if (closest(text, names)) |near| return parser.hint("did you mean '{s}'?", .{near});

        return parser.hint("use one of: {s}", .{comptime joined(names, ", ")});
    }

    /// Reports a necessary flag that is absent. Returns `error.InvalidArguments`.
    fn missingFlag(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The long name, with two dashes.
        long: []const u8,
        /// The example value.
        shape: []const u8,
    ) ParseError {
        const failure = parser.fail("{s} is necessary", .{long});
        try parser.hint("add {s}{c}{s}", .{ long, parser.options.assignment_separator, shape });
        try parser.more();

        return failure;
    }

    /// Reports a necessary argument that is absent. Returns
    /// `error.InvalidArguments`.
    fn missingArgument(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The name of the argument, in angle brackets.
        label: []const u8,
    ) ParseError {
        const failure = parser.fail("{s} is necessary", .{label});
        try parser.hint("add a value for {s}", .{label});
        try parser.more();

        return failure;
    }

    /// Reports a flag that occurs again. Returns `error.InvalidArguments`.
    fn repeated(
        /// The parser, which holds the command line and the position in it.
        parser: *Parser,
        /// The long name, with two dashes.
        long: []const u8,
    ) ParseError {
        const failure = parser.fail("{s} occurs more than one time", .{long});
        try parser.hint("keep only one {s}", .{long});
        try parser.more();

        return failure;
    }
};

/// Whether `T` has a `format` declaration, which gives its default in `--help`.
fn hasFormat(
    /// Any type.
    comptime T: type,
) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union", .@"enum" => @hasDecl(T, "format"),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// Whether `T` has a `parse` declaration, which reads its value.
fn hasParse(
    /// Any type.
    comptime T: type,
) bool {
    return switch (@typeInfo(T)) {
        .@"struct", .@"union", .@"enum" => @hasDecl(T, "parse"),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// Whether `arg` asks for the help text: `--help` or `-h`.
fn isHelp(
    /// One argument.
    arg: []const u8,
) bool {
    return std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h");
}

/// Whether `arg` names a flag. `-` alone, and `-` before a digit, are positional
/// arguments. So `-.5` is a flag.
fn isFlag(
    /// One argument.
    arg: []const u8,
) bool {
    return arg.len > 1 and arg[0] == '-' and !std.ascii.isDigit(arg[1]);
}

/// A longer word than this gets no suggestion.
const suggestion_len_max = 64;

/// Returns the name that is nearest to `word`, or null if none is near. The
/// result is an item of `names`.
///
/// A near name needs at most 2 edits, and fewer than half as many edits as it has
/// bytes. An edit adds, removes, changes or swaps bytes. The first of two equal
/// names wins. A word or a name of more than 64 bytes has no match.
///
/// ```zig
/// // The user typed `--prot`.
/// const near = stdx.flags.closest("prot", &.{ "port", "verbose" }); // "port"
/// ```
pub fn closest(
    /// The wrong name.
    word: []const u8,
    /// The correct names.
    names: []const []const u8,
) ?[]const u8 {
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
fn distance(
    /// The first word.
    a: []const u8,
    /// The second word, at most 64 bytes. A longer one stops the program in safe builds.
    b: []const u8,
) usize {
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
fn example(
    /// The type of a field, without `?`. A list gives its item.
    comptime T: type,
) []const u8 {
    return placeholder(if (isList(T)) @typeInfo(T).pointer.child else T);
}

/// Returns the names as one text. `names` must have at least one item, or the
/// build stops.
fn joined(
    /// The texts to join.
    comptime names: []const []const u8,
    /// The text between two names.
    comptime separator: []const u8,
) []const u8 {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        var result: []const u8 = names[0];
        for (names[1..]) |name| result = result ++ separator ++ name;

        return result;
    }
}

/// The names of the commands of a union, as a user types them.
fn commandNames(
    /// The union of commands.
    comptime T: type,
) []const []const u8 {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        var names: []const []const u8 = &.{};
        for (@typeInfo(T).@"union".field_names) |name| names = names ++ .{dashed(name)};

        return names;
    }
}

/// The long names that a user can type, without the two dashes.
fn longNames(
    /// The struct of flags.
    comptime T: type,
) []const []const u8 {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        var names: []const []const u8 = &.{"help"};
        for (flagNames(T)) |name| names = names ++ .{dashed(name)};

        return names;
    }
}

/// Whether `name` is in `names`. It returns false for "help", which is correct at
/// each level.
fn isOneOf(
    /// The long names of flags.
    names: []const []const u8,
    /// One name, without dashes.
    name: []const u8,
) bool {
    for (names) |each| {
        if (std.mem.eql(u8, each, name)) return !std.mem.eql(u8, name, "help");
    }

    return false;
}

/// True when `byte` is the short name of a flag that counts.
fn isCounter(
    /// The struct of flags.
    comptime T: type,
    /// A short name.
    byte: u8,
) bool {
    @setEvalBranchQuota(field_shape.branch_quota);
    inline for (comptime flagNames(T)) |name| {
        if (shortName(T, name) == byte) return isCount(T, name);
    }

    return false;
}

/// True when `byte` is the short name of a flag with no value.
fn isSwitch(
    /// The struct of flags.
    comptime T: type,
    /// A short name.
    byte: u8,
) bool {
    @setEvalBranchQuota(field_shape.branch_quota);
    inline for (comptime flagNames(T)) |name| {
        if (shortName(T, name) == byte) return isBare(T, name);
    }

    return false;
}

/// True for short names in one group, such as `-pv`.
fn areShortNames(
    /// The struct of flags.
    comptime T: type,
    /// The argument that the user typed, without a value.
    written: []const u8,
) bool {
    @setEvalBranchQuota(field_shape.branch_quota);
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

/// Returns the default of a field, or null when it has none. For an
/// optional field with the default `null`, the result is not null, and holds
/// `null`.
fn defaultOf(
    /// The struct of the field.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) ?@FieldType(T, name) {
    const info = @typeInfo(T).@"struct";
    const index = std.meta.fieldIndex(T, name).?;

    return info.field_attrs[index].defaultValue(@FieldType(T, name));
}

/// Stops the build for a mistake in the type, such as a name in `flags` that is
/// not a field.
fn check(
    /// The struct of flags.
    comptime T: type,
) void {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        if (@hasField(T, "help")) @compileError("flags: 'help' is reserved");

        field_shape.checkEntries(T);
        for (flagNames(T)) |name| {
            if (shortName(T, name) == 'h') @compileError("flags: -h is reserved");
        }

        if (@hasField(T, "positional")) checkPositional(@FieldType(T, "positional"));
        if (@hasField(T, "positional") and hasCommand(T)) {
            @compileError("flags: a type with commands cannot have 'positional'");
        }
    }
}

/// Stops the build when a necessary argument follows an optional one, or a list is
/// not the last argument.
fn checkPositional(
    /// The struct of the `positional` field.
    comptime T: type,
) void {
    @setEvalBranchQuota(field_shape.branch_quota);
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

/// Writes the text that `--help` shows for the top level of `Args`. It does not
/// check `Args` for mistakes, as `parseSlice` does.
///
/// ```zig
/// var buffer: [1024]u8 = undefined;
/// var writer: std.Io.Writer = .fixed(&buffer);
///
/// // The type that the program parses also gives its help text.
/// const Args = struct { port: u16 = 8080 };
/// try stdx.flags.writeHelp(Args, &writer, .{ .program = "serve" });
/// ```
///
/// Errors:
/// - `error.WriteFailed`: `writer` failed, or a flag name with its values needs more
///   than 128 bytes.
pub fn writeHelp(
    /// The struct of flags, or the union of commands.
    comptime Args: type,
    /// Gets the text.
    writer: *Io.Writer,
    /// `program` and `assignment_separator` apply.
    options: Options,
) Io.Writer.Error!void {
    return writeCommandHelp(Args, "", writer, options);
}

/// Writes the help text of the command at `path`.
fn writeCommandHelp(
    /// The type of the command.
    comptime T: type,
    /// The commands that led here, each one after a space.
    comptime path: []const u8,
    /// Gets the text.
    writer: *Io.Writer,
    /// Gives the program name and the separator.
    options: Options,
) Io.Writer.Error!void {
    try writer.print("Usage: {s}{s}", .{ options.program, path });
    switch (@typeInfo(T)) {
        .@"union" => try writer.writeAll(" <command>\n"),
        .@"struct" => if (hasCommand(T))
            try writer.writeAll(" [flags] <command>\n")
        else
            try writeUsage(T, writer),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => comptime unreachable,
    }
    if (@hasDecl(T, "about")) try writer.print("\n{s}\n", .{T.about});

    switch (@typeInfo(T)) {
        .@"union" => try writeCommands(T, writer),
        .@"struct" => {
            if (hasCommand(T)) try writeCommands(@FieldType(T, "command"), writer);
            try writeRows(T, writer, options.assignment_separator);
        },
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => comptime unreachable,
    }
}

/// Writes the "Commands" part of the help text.
fn writeCommands(
    /// The union of commands.
    comptime T: type,
    /// Gets the text.
    writer: *Io.Writer,
) Io.Writer.Error!void {
    @setEvalBranchQuota(field_shape.branch_quota);
    try writer.writeAll("\nCommands:\n");
    inline for (@typeInfo(T).@"union".field_names) |name| {
        try writeRow(writer, "  " ++ comptime dashed(name), description(T, name));
        try writer.writeByte('\n');
    }
}

/// Writes the end of the "Usage" line: the flags and the positional arguments.
fn writeUsage(
    /// The struct of flags.
    comptime T: type,
    /// Gets the text.
    writer: *Io.Writer,
) Io.Writer.Error!void {
    @setEvalBranchQuota(field_shape.branch_quota);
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

/// Writes the "Arguments" and "Flags" parts of the help text. A label of a flag
/// has at most 128 bytes, or the result is `error.WriteFailed`.
fn writeRows(
    /// The struct of flags.
    comptime T: type,
    /// Gets the text.
    writer: *Io.Writer,
    /// The byte between a name and its value.
    separator: u8,
) Io.Writer.Error!void {
    @setEvalBranchQuota(field_shape.branch_quota);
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
        if (comptime !isBare(T, name)) {
            const Item = if (comptime isList(Value)) @typeInfo(Value).pointer.child else Value;
            try label.print("{c}{s}", .{ separator, comptime placeholder(Item) });
        }

        try writeRow(writer, label.buffered(), description(T, name));
        if (comptime isCount(T, name)) {
            try writer.writeByte('\n');
        } else try writeDefault(T, name, writer);
    }
    try writeRow(writer, "  -h, --help", "Show this text");
    try writer.writeByte('\n');
}

/// Writes a label and its text, with no new line. The text starts in column 31,
/// or one space after a longer label.
fn writeRow(
    /// Gets the text.
    writer: *Io.Writer,
    /// The name of the flag, argument or command.
    label: []const u8,
    /// The help text, which can be empty.
    text: []const u8,
) Io.Writer.Error!void {
    const column = 30;

    try writer.writeAll(label);
    if (text.len == 0) return;
    try writer.splatByteAll(' ', column -| label.len);
    try writer.print(" {s}", .{text});
}

/// Ends a row with the default, or with a mark that the value is necessary.
fn writeDefault(
    /// The struct of the field.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
    /// Gets the text.
    writer: *Io.Writer,
) Io.Writer.Error!void {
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

/// Writes " (default: ...)" for a value. It writes nothing for a type that it
/// cannot show. `shown` is a value of any flag type.
fn writeValue(
    /// Gets the text.
    writer: *Io.Writer,
    /// The default value.
    shown: anytype,
) Io.Writer.Error!void {
    @setEvalBranchQuota(field_shape.branch_quota);
    const T = @TypeOf(shown);

    if (T == []const u8 or T == [:0]const u8) return writer.print(" (default: {s})", .{shown});
    if (T == Io.Duration or T == ByteSize) return writer.print(" (default: {f})", .{shown});
    // Before the switch, because an enum with no named tags has no `@tagName`.
    if (comptime hasFormat(T)) return writer.print(" (default: {f})", .{shown});

    switch (@typeInfo(T)) {
        .int, .float => try writer.print(" (default: {d})", .{shown}),
        .@"enum" => try writer.print(" (default: {s})", .{@tagName(shown)}),
        // A type with no `format` has no text form that the parser knows.
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => {},
    }
}

/// What the help text and the messages show in the place of a value.
fn placeholder(
    /// The type of one value.
    comptime T: type,
) []const u8 {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        if (T == []const u8 or T == [:0]const u8) return "<text>";
        if (T == Io.Duration) return "<duration>";
        if (T == ByteSize) return "<size>";
        if (T == Io.net.IpAddress) return "<address>";
        if (T == Date) return "<date>";
        if (hasParse(T)) return "<value>";

        return switch (@typeInfo(T)) {
            .@"enum" => joined(std.meta.fieldNames(T), "|"),
            // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
            else => "<" ++ @typeName(T) ++ ">",
        };
    }
}
