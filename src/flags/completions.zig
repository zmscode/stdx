//! Writes the completion file of a shell from an argument type. See docs/flags.md.

const std = @import("std");
const Io = std.Io;
const shell = @import("../shell/shell.zig");
const field_shape = @import("shape.zig");
const Options = @import("flags.zig").Options;

// docs:context const Args = struct { port: u16 = 8080 };
// docs:context var out: *std.Io.Writer = undefined;

/// Why `writeFishCompletions` failed.
pub const Error = Io.Writer.Error || error{
    /// Fish can only write `=` between a flag and its value.
    UnsupportedSeparator,
};

/// Writes a fish completion file for a program that parses `Args`.
///
/// It offers the commands, the flags with their help text, and the names of an
/// enum value. Save it as `~/.config/fish/completions/<program>.fish`.
///
/// ```zig
/// try stdx.flags.writeFishCompletions(Args, out, .{ .program = "serve" });
/// ```
///
/// A command or flag name with a byte other than a letter, a digit, `-` or `_`
/// stops the build, because fish could run it as code. Such an enum value is
/// left out. A flag of a text or of a type with `parse` offers the files.
///
/// Errors:
/// - `error.UnsupportedSeparator`: `options.assignment_separator` is not `=`.
/// - `error.WriteFailed`: the writer failed.
pub fn writeFish(
    /// The type that `parse` reads.
    comptime Args: type,
    /// Gets the text of the file.
    out: *Io.Writer,
    /// `program` is the name that the user types.
    options: Options,
) Error!void {
    if (options.assignment_separator != '=') return error.UnsupportedSeparator;

    const script: Script = .{ .out = out, .program = options.program };
    try script.conditions();
    try script.node(Args, "");
}

/// Writes the lines of one completion file.
const Script = struct {
    /// Gets the text of the file.
    out: *Io.Writer,
    /// The name that the user types.
    program: []const u8,

    /// Writes the name of a fish function for this program. A byte of the program
    /// name that is not a letter or a digit becomes `_`.
    fn functionName(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The end of the name, such as "_at".
        suffix: []const u8,
    ) Io.Writer.Error!void {
        try script.out.writeAll("__");
        for (script.program) |byte| {
            try script.out.writeByte(if (std.ascii.isAlphanumeric(byte)) byte else '_');
        }
        try script.out.writeAll(suffix);
    }

    /// Writes the fish functions that the conditions call. `_at` is true when
    /// the line has exactly those commands, and `_under` also for words after
    /// them. `_dash` and `_value` test the word at the cursor.
    fn conditions(
        /// The writer of the file and the name of the program.
        script: Script,
    ) Io.Writer.Error!void {
        const words = "    set -l words (string match -v -- '-*' (commandline -opc)[2..])\n";
        // Fish reads a variable in a quoted index, but not a command.
        const under = "    set -l count (count $argv)\n    test \"$words[1..$count]\" = \"$argv\"\n";
        const functions = [_][3][]const u8{
            .{ "_at", words, "    test \"$words\" = \"$argv\"\n" },
            .{ "_under", words, under },
            .{ "_dash", "", "    string match -q -- '-*' (commandline -ct)\n" },
            .{ "_value", "", "    string match -q -- \"$argv=*\" (commandline -ct)\n" },
        };
        for (functions) |each| {
            try script.out.writeAll("function ");
            try script.functionName(each[0]);
            try script.out.print("\n{s}{s}end\n", .{ each[1], each[2] });
        }
    }

    /// Starts one `complete` line. `path` is the commands that lead to it.
    fn begin(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The end of the name of the test function, or null for no test.
        suffix: ?[]const u8,
        /// The commands that led here, each one after a space.
        path: []const u8,
    ) Io.Writer.Error!void {
        try script.out.print("complete -c {f}", .{shell.word(.fish, script.program)});
        const test_suffix = suffix orelse return;
        // The names in `path` are plain, so they need no quotes here.
        try script.out.writeAll(" -n '");
        try script.functionName(test_suffix);
        try script.out.print("{s}'", .{path});
    }

    /// Ends one `complete` line with the description, if there is one.
    fn end(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The help text, which can be empty.
        text: []const u8,
    ) Io.Writer.Error!void {
        if (text.len > 0) try script.out.print(" -d {f}", .{shell.word(.fish, text)});
        try script.out.writeByte('\n');
    }

    /// Writes the lines of one command, and then of the commands below it.
    fn node(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The struct of flags, or the union of commands.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) Io.Writer.Error!void {
        @setEvalBranchQuota(field_shape.branch_quota);
        const is_union = @typeInfo(T) == .@"union";
        // A struct at the top needs no test: its flags are always correct.
        // Flags that come before a command are correct only until its name.
        const has_command = field_shape.hasCommand(T);
        const suffix: ?[]const u8 = if (is_union or has_command) "_at" else if (path.len > 0) "_under" else null;

        const takes_files = !is_union and @hasField(T, "positional");
        if (!takes_files) {
            try script.begin(suffix, path);
            try script.out.writeAll(" -f\n");
        }

        try script.begin(suffix, path);
        try script.out.writeAll(" -s h -l help");
        try script.end("Show the help text");

        if (is_union) return script.commands(T, path);
        if (has_command) try script.commands(@FieldType(T, "command"), path);
        inline for (comptime field_shape.flagNames(T)) |name| {
            try script.flag(T, name, suffix, path);
        }
    }

    /// Writes the lines of each command of a union, and of the commands below it.
    fn commands(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The union of commands.
        comptime T: type,
        /// The commands that led here, each one after a space.
        comptime path: []const u8,
    ) Io.Writer.Error!void {
        @setEvalBranchQuota(field_shape.branch_quota);
        const info = @typeInfo(T).@"union";
        inline for (info.field_names, info.field_types) |field_name, Payload| {
            const name = comptime plain(field_shape.dashed(field_name));
            try script.begin("_at", path);
            try script.out.print(" -a {s}", .{name});
            try script.end(field_shape.description(T, field_name));

            const child = path ++ " " ++ name;
            if (Payload == void) {
                try script.node(struct {}, child);
            } else {
                try script.node(Payload, child);
            }
        }
    }

    /// Writes the lines of one flag.
    ///
    /// Fish puts a space after a flag that `-l` or `-s` names, and the parser
    /// needs `=`. So a flag with a value is an argument that ends in `=`, after
    /// which fish adds no space.
    fn flag(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The struct of flags.
        comptime T: type,
        /// The name of the field.
        comptime name: []const u8,
        /// The end of the name of the test function, or null for no test.
        suffix: ?[]const u8,
        /// The commands that led here, each one after a space.
        path: []const u8,
    ) Io.Writer.Error!void {
        @setEvalBranchQuota(field_shape.branch_quota);
        const Field = @FieldType(T, name);
        const Value = field_shape.Scalar(if (field_shape.isList(Field)) @typeInfo(Field).pointer.child else Field);
        const long = "--" ++ comptime plain(field_shape.dashed(name));
        const text = field_shape.description(T, name);

        if (Value == bool or comptime field_shape.isCount(T, name)) {
            try script.begin(suffix, path);
            if (field_shape.shortName(T, name)) |byte| try script.out.print(" -s {c}", .{byte});
            try script.out.print(" -l {s}", .{long[2..]});
            return script.end(text);
        }

        try script.beginValue(suffix, path, "_dash", "");
        try script.out.print(" -a '{s}='", .{long});
        try script.end(text);

        switch (@typeInfo(Value)) {
            .@"enum" => |info| {
                // A type with `parse` can accept more than its names.
                if (@hasDecl(Value, "parse")) return script.files(suffix, path, long);
                try script.beginValue(suffix, path, "_dash", "");
                try script.out.writeAll(" -a '");
                inline for (info.field_names, 0..) |field_name, index| {
                    // Fish could run an unusual name as code, so leave it out.
                    if (comptime isPlain(field_name)) {
                        if (index > 0) try script.out.writeByte(' ');
                        try script.out.writeAll(long ++ "=" ++ field_name);
                    }
                }
                try script.out.writeByte('\'');
                try script.end(text);
            },
            .int, .float => {},
            // A text can be a path, so offer the files.
            // lint:allow switch_else: the other types have their own syntax
            else => try script.files(suffix, path, long),
        }
    }

    /// Starts a line with two conditions: the commands, and the current word.
    fn beginValue(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The end of the name of the test function, or null for no test.
        suffix: ?[]const u8,
        /// The commands that led here, each one after a space.
        path: []const u8,
        /// The end of the name of the function that tests the word.
        word_test: []const u8,
        /// The argument of that function, which can be empty.
        argument: []const u8,
    ) Io.Writer.Error!void {
        try script.out.print("complete -c {f} -n '", .{shell.word(.fish, script.program)});
        if (suffix) |test_suffix| {
            try script.functionName(test_suffix);
            try script.out.print("{s}; and ", .{path});
        }
        try script.functionName(word_test);
        if (argument.len > 0) try script.out.print(" {s}", .{argument});
        try script.out.writeByte('\'');
    }

    /// Offers files after the `=` of one flag.
    fn files(
        /// The writer of the file and the name of the program.
        script: Script,
        /// The end of the name of the test function, or null for no test.
        suffix: ?[]const u8,
        /// The commands that led here, each one after a space.
        path: []const u8,
        /// The flag, with two dashes.
        long: []const u8,
    ) Io.Writer.Error!void {
        try script.beginValue(suffix, path, "_value", long);
        try script.out.writeAll(" -F\n");
    }
};

/// Whether fish reads a name as text only.
fn isPlain(
    /// A command, flag or enum name.
    comptime name: []const u8,
) bool {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        for (name) |byte| {
            if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return false;
        }
        return true;
    }
}

/// Returns `name`, or stops the build for a name that fish could read as code.
fn plain(
    /// A command or flag name.
    comptime name: []const u8,
) []const u8 {
    @setEvalBranchQuota(field_shape.branch_quota);
    comptime {
        if (!isPlain(name)) {
            @compileError("flags: a completion name can hold only letters, digits, - and _: " ++ name);
        }
        return name;
    }
}
