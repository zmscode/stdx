//! What the parser does with a name that is wrong, and the settings that
//! control it. See flags.md.

const std = @import("std");
const Io = std.Io;
const field_shape = @import("shape.zig");

/// What a wrong command or flag name does.
pub const Closest = enum {
    /// Stop, and show the closest name.
    hint,
    /// Ask the person if they meant the closest name.
    ask,
    /// Use the closest name, and say so.
    run,
};

/// How the command line is read. Put it in your settings type, and
/// `stdx.config.File` adds its section to a new `config.zon`.
///
/// ```zig
/// const Settings = struct { command_line: stdx.flags.Settings = .{} };
/// ```
pub const Settings = struct {
    /// What a wrong command or flag name does.
    closest: Closest = .hint,
    /// Whether `-vx` means `-v -x`, for flags without a value.
    group_short: bool = false,

    /// The lines of this section in a new config file.
    pub const template =
        \\// A wrong command or flag name: .hint, .ask or .run.
        \\// .closest = .hint,
        \\// Whether -vx means -v -x, for flags without a value.
        \\// .group_short = false,
        \\
    ;
};

/// Whether `confirm` of `T` marks a name. A guess of a marked name always asks.
pub fn needsConfirm(
    /// The struct of flags, or the union of commands.
    comptime T: type,
    /// The name as a user types it, without dashes.
    name: []const u8,
) bool {
    if (!@hasDecl(T, "confirm")) return false;

    inline for (@typeInfo(@TypeOf(T.confirm)).@"struct".field_names) |field| {
        if (!@hasField(T, field)) @compileError("flags: 'confirm' names no field: " ++ field);
        if (std.mem.eql(u8, name, comptime field_shape.dashed(field))) return @field(T.confirm, field);
    }

    return false;
}

/// Asks a yes or no question. Only `y` and `yes` mean yes.
///
/// ```zig
/// const yes = try ask(input, output, "'delet'", "the command 'delete'");
/// ```
pub fn ask(
    /// The answer of the person.
    answers: *Io.Reader,
    /// Gets the question.
    prompt: *Io.Writer,
    /// What the person wrote.
    written: []const u8,
    /// What it can mean.
    meaning: []const u8,
) Io.Writer.Error!bool {
    try prompt.print("'{s}' assumed to be {s}. Is that correct? [y/N] ", .{ written, meaning });
    try prompt.flush();

    // No answer that can be read is not a yes.
    const line = answers.takeDelimiter('\n') catch return false;
    const answer = std.mem.trim(u8, line orelse return false, " \t\r");

    return std.ascii.eqlIgnoreCase(answer, "y") or std.ascii.eqlIgnoreCase(answer, "yes");
}
