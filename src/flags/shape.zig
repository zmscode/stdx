//! What a field of an argument type means. The parser and the completion
//! writer share it, so that they agree.

const std = @import("std");

/// The most backwards branches that the compiler can take for one type of flags.
/// The 1000 of Zig is too few: a struct of 40 flags passes it. It is only a
/// limit, so a high value costs nothing.
pub const branch_quota = 1_000_000;

/// A slice of anything but bytes collects one item for each time it occurs.
///
/// ```zig
/// const repeats = isList([]const u16); // true
/// const text = isList([]const u8); // false, one value
/// ```
pub fn isList(
    /// The type of a field.
    comptime T: type,
) bool {
    return switch (@typeInfo(T)) {
        .pointer => |info| info.size == .slice and info.child != u8,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// The type of one value: `T` in `?T`.
///
/// ```zig
/// const Value = Scalar(?f32); // f32
/// ```
pub fn Scalar(
    /// The type of a field.
    comptime T: type,
) type {
    return switch (@typeInfo(T)) {
        .optional => |info| info.child,
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => T,
    };
}

/// The name of a field as a user types it, with `-` for `_`.
///
/// ```zig
/// const name = comptime dashed("dry_run"); // "dry-run"
/// ```
pub fn dashed(
    /// The name of a field.
    comptime name: []const u8,
) []const u8 {
    @setEvalBranchQuota(branch_quota);
    comptime {
        var result = name[0..name.len].*;
        std.mem.replaceScalar(u8, &result, '_', '-');
        const final = result;

        return &final;
    }
}

/// True for a struct whose `command` field is a set of commands. Its flags come
/// before the name of the command.
///
/// ```zig
/// const Args = struct { verbose: bool = false, command: union(enum) { run, stop } };
/// const nested = hasCommand(Args); // true
/// ```
pub inline fn hasCommand(
    /// A struct of flags, or any other type.
    comptime T: type,
) bool {
    if (@typeInfo(T) != .@"struct") return false;
    if (!@hasField(T, "command")) return false;

    // A union with `parse` is one value, such as an IP address.
    const Field = @FieldType(T, "command");
    if (@typeInfo(Field) != .@"union") return false;

    return !@hasDecl(Field, "parse");
}

/// The names of the fields that are flags.
///
/// ```zig
/// const Args = struct { port: u16 = 8080, positional: struct { path: []const u8 } };
/// const names = comptime flagNames(Args); // "port"
/// ```
pub fn flagNames(
    /// The struct of flags.
    comptime T: type,
) []const []const u8 {
    @setEvalBranchQuota(branch_quota);
    comptime {
        var names: []const []const u8 = &.{};
        for (@typeInfo(T).@"struct".field_names) |name| {
            const is_command = hasCommand(T) and std.mem.eql(u8, name, "command");
            if (!is_command and !std.mem.eql(u8, name, "positional")) names = names ++ .{name};
        }

        return names;
    }
}

/// What the parser knows about one flag or argument, beside its type.
///
/// ```zig
/// pub const flags = .{
///     .port = stdx.flags.Flag{ .short = 'p', .help = "The port to listen on" },
/// };
/// ```
pub const Flag = struct {
    /// The short name, as in `-p`.
    short: ?u8 = null,
    /// The text in `--help` and in completions.
    help: []const u8 = "",
    /// Whether a guess of this name always asks first. See `Settings.closest`.
    confirm: bool = false,
    /// Whether the flag counts how often it occurs, as in `-vvv`. The field must
    /// be an unsigned whole number, and the flag takes no value.
    count: bool = false,
};

/// What the parser knows about one command of a union.
///
/// ```zig
/// pub const commands = .{
///     .delete = stdx.flags.CommandInfo{ .help = "Remove a project", .confirm = true },
/// };
/// ```
pub const CommandInfo = struct {
    /// The text in `--help` and in completions.
    help: []const u8 = "",
    /// Whether a guess of this name always asks first. See `Settings.closest`.
    confirm: bool = false,
};

/// The type that describes a field of `T`.
fn Entry(
    /// The struct of flags, or the union of commands.
    comptime T: type,
) type {
    return if (@typeInfo(T) == .@"union") CommandInfo else Flag;
}

/// The entry of a field or a command, with the defaults when there is none.
///
/// ```zig
/// const Args = struct {
///     port: u16 = 8080,
///
///     pub const flags = .{ .port = Flag{ .short = 'p' } };
/// };
/// const short = entry(Args, "port").short; // 'p'
/// ```
pub fn entry(
    /// The struct of flags, or the union of commands.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) Entry(T) {
    const decl = if (@typeInfo(T) == .@"union") "commands" else "flags";
    if (!@hasDecl(T, decl)) return .{};

    const entries = @field(T, decl);
    if (!@hasField(@TypeOf(entries), name)) return .{};

    return @field(entries, name);
}

/// The short name of a field.
///
/// Returns null when the field has no short name.
///
/// ```zig
/// const Args = struct {
///     port: u16 = 8080,
///
///     pub const flags = .{ .port = Flag{ .short = 'p' } };
/// };
/// const short = shortName(Args, "port"); // 'p'
/// ```
pub fn shortName(
    /// The struct of flags.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) ?u8 {
    return entry(T, name).short;
}

/// Whether a flag counts how often it occurs.
///
/// ```zig
/// const Args = struct {
///     verbose: u8 = 0,
///
///     pub const flags = .{ .verbose = Flag{ .count = true } };
/// };
/// const counts = isCount(Args, "verbose"); // true
/// ```
pub fn isCount(
    /// The struct of flags.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) bool {
    return entry(T, name).count;
}

/// Whether a flag stands alone, with no value after it.
///
/// ```zig
/// const Args = struct { force: bool = false, port: u16 = 8080 };
/// const alone = isBare(Args, "force"); // true
/// const with_value = isBare(Args, "port"); // false
/// ```
pub fn isBare(
    /// The struct of flags.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) bool {
    return Scalar(@FieldType(T, name)) == bool or isCount(T, name);
}

/// The help text of a field or a command. It is empty when there is none.
///
/// ```zig
/// const Args = struct {
///     port: u16 = 8080,
///
///     pub const flags = .{ .port = Flag{ .help = "The port to listen on" } };
/// };
/// const text = description(Args, "port"); // "The port to listen on"
/// ```
pub fn description(
    /// The struct or union of the field.
    comptime T: type,
    /// The name of the field.
    comptime name: []const u8,
) []const u8 {
    return entry(T, name).help;
}

/// Stops the build for a mistake in the `flags` or `commands` declaration, such
/// as a name that is not a field.
///
/// ```zig
/// const Args = struct {
///     port: u16 = 8080,
///
///     pub const flags = .{ .port = Flag{ .short = 'p' } };
/// };
/// // A name in `flags` that is not a field stops the build here.
/// checkEntries(Args);
/// ```
pub fn checkEntries(
    /// The struct of flags, or the union of commands.
    comptime T: type,
) void {
    @setEvalBranchQuota(branch_quota);
    comptime {
        const is_union = @typeInfo(T) == .@"union";
        const decl = if (is_union) "commands" else "flags";
        const wrong = if (is_union) "flags" else "commands";

        for (.{ "help", "short", "confirm", wrong }) |old| {
            if (@hasDecl(T, old)) {
                @compileError("flags: write 'pub const " ++ decl ++ "' in the place of '" ++ old ++ "'");
            }
        }
        if (!@hasDecl(T, decl)) return;

        const entries = @field(T, decl);
        for (@typeInfo(@TypeOf(entries)).@"struct".field_names) |name| {
            checkEntry(T, name, @TypeOf(@field(entries, name)));
        }
    }
}

/// Stops the build for a wrong entry: a name that no field has, the wrong type,
/// a count that is not an unsigned whole number, or a part that an argument
/// without a name cannot have.
fn checkEntry(
    /// The struct of flags, or the union of commands.
    comptime T: type,
    /// The name in `flags` or `commands`.
    comptime name: []const u8,
    /// The type of the entry.
    comptime Given: type,
) void {
    @setEvalBranchQuota(branch_quota);
    comptime {
        const decl = if (@typeInfo(T) == .@"union") "commands" else "flags";
        const is_field = @hasField(T, name);
        const is_positional = !is_field and @hasField(T, "positional") and
            @hasField(@FieldType(T, "positional"), name);

        if (!is_field and !is_positional) {
            @compileError("flags: '" ++ decl ++ "' names no field: " ++ name);
        }
        if (Given != Entry(T)) {
            const wanted = if (Entry(T) == Flag) "Flag" else "CommandInfo";
            @compileError("flags: write stdx.flags." ++ wanted ++ "{ ... } for " ++ name);
        }
        if (is_field and Given == Flag) {
            if (@field(@field(T, decl), name).count) {
                const info = @typeInfo(@FieldType(T, name));
                if (info != .int or info.int.signedness != .unsigned) {
                    @compileError("flags: a count needs an unsigned whole number: " ++ name);
                }
            }
        }
        if (is_positional) {
            const given = @field(@field(T, decl), name);
            if (given.short != null or given.confirm or given.count) {
                @compileError("flags: an argument without a name takes only 'help': " ++ name);
            }
        }
    }
}
