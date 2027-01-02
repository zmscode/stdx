//! What the parser does with a name that is wrong, and the settings that
//! control it. See docs/flags.md.

const std = @import("std");
const Io = std.Io;
const field_shape = @import("shape.zig");

// docs:context var input: *std.Io.Reader = undefined;
// docs:context var output: *std.Io.Writer = undefined;

/// What a wrong command or flag name does.
///
/// ```zig
/// // Ask before the parser uses the closest name.
/// const settings: stdx.flags.Settings = .{ .closest = .ask };
/// ```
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

/// Whether the entry of a name has `confirm`. A guess of such a name always asks.
///
/// ```zig
/// const Args = struct {
///     force: bool = false,
///
///     pub const flags = .{ .force = stdx.flags.Flag{ .confirm = true } };
/// };
/// const must_ask = needsConfirm(Args, "force"); // true
/// ```
///
/// Returns false for a name that no field has.
pub fn needsConfirm(
    /// The struct of flags, or the union of commands.
    comptime T: type,
    /// The name as a user types it, without dashes.
    name: []const u8,
) bool {
    @setEvalBranchQuota(field_shape.branch_quota);
    inline for (comptime std.meta.fieldNames(T)) |field| {
        if (std.mem.eql(u8, name, comptime field_shape.dashed(field))) {
            return field_shape.entry(T, field).confirm;
        }
    }

    return false;
}

/// Asks a yes or no question and blocks for the answer. Only `y` and `yes`, in
/// upper or lower case, mean yes.
///
/// ```zig
/// // The text is: 'delet' assumed to be the command 'delete'. Is that correct?
/// const yes = try ask(input, output, "delet", "the command 'delete'");
/// ```
///
/// Returns true for yes. It returns false when it cannot read an answer.
///
/// Errors:
/// - `error.WriteFailed`: `prompt` failed.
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
