//! Shell words from any bytes, and bytes from shell words.
//!
//! The overview of the module is in `shell.md`, beside this file.
//!
//! Adapted from baskingspot/stdx. The `.bash` and `.fish` byte classes are those
//! of direnv. See THIRD_PARTY.md.

const std = @import("std");
const Io = std.Io;
const split_module = @import("split.zig");
const expand_module = @import("expand.zig");

/// The words of a command line.
pub const Words = split_module.Words;
/// Why a text cannot be split.
pub const SplitError = split_module.SplitError;
/// Reads a command line into its words.
pub const split = split_module.split;
/// Puts values in the place of `$NAME`.
pub const expand = expand_module.expand;

/// The shell that reads the word.
pub const Dialect = enum {
    /// Single quotes, for `sh`, dash, bash and zsh.
    posix,
    /// `$'...'` quoting, for bash and zsh. The output is one line of ASCII.
    bash,
    /// Single quotes of fish.
    fish,

    /// The dialect of a shell, from its name or path, such as the value of
    /// `SHELL`. Null for a shell that this module does not know.
    ///
    /// ```zig
    /// const path = init.environ_map.get("SHELL") orelse "/bin/sh";
    /// const dialect = stdx.shell.Dialect.fromPath(path) orelse .posix;
    /// ```
    pub fn fromPath(
        /// For example `/opt/homebrew/bin/fish`.
        path: []const u8,
    ) ?Dialect {
        const name = std.fs.path.basename(path);
        const known = [_]struct { name: []const u8, dialect: Dialect }{
            .{ .name = "sh", .dialect = .posix },
            .{ .name = "dash", .dialect = .posix },
            .{ .name = "ksh", .dialect = .posix },
            .{ .name = "bash", .dialect = .bash },
            .{ .name = "zsh", .dialect = .bash },
            .{ .name = "fish", .dialect = .fish },
        };
        for (known) |shell| {
            if (std.mem.eql(u8, name, shell.name)) return shell.dialect;
        }
        return null;
    }
};

/// Whether `quote` changes `bytes`: it is empty, or not safe without quotes.
///
/// ```zig
/// const is_plain = !stdx.shell.needsQuotes(.posix, "notes.txt");
/// ```
pub fn needsQuotes(
    /// The shell that reads the word.
    dialect: Dialect,
    /// The word.
    bytes: []const u8,
) bool {
    if (bytes.len == 0) return true;

    return switch (dialect) {
        .posix => !isBarePosix(bytes),
        .bash => !isBareBash(bytes),
        .fish => true,
    };
}

/// Writes a command line: each argument as one word, with spaces between them.
///
/// Use it to show a command that a person can paste into their shell.
///
/// ```zig
/// try stdx.shell.writeCommand(.fish, out, &.{ "rm", "my notes.txt" });
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeCommand(
    /// The shell that reads the line.
    dialect: Dialect,
    /// Gets the text.
    out: *Io.Writer,
    /// The program and its arguments.
    argv: []const []const u8,
) Io.Writer.Error!void {
    for (argv, 0..) |argument, index| {
        if (index > 0) try out.writeByte(' ');
        try quote(dialect, out, argument);
    }
}

/// Why `writeExport` failed.
pub const ExportError = Io.Writer.Error || error{
    /// The name is not letters, digits and `_`, or starts with a digit.
    InvalidName,
};

/// Writes one line that sets an environment variable in the shell of the user:
/// `export NAME=value`, or `set -gx NAME value` for fish.
///
/// ```zig
/// // The user runs: eval "$(my-tool env)", or: my-tool env | source
/// try stdx.shell.writeExport(dialect, out, "EDITOR", "zed --wait");
/// ```
///
/// Errors:
/// - `error.InvalidName`: the name could run as code.
/// - `error.WriteFailed`: the writer failed.
pub fn writeExport(
    /// The shell that reads the line.
    dialect: Dialect,
    /// Gets the line, with its newline.
    out: *Io.Writer,
    /// The name of the variable.
    name: []const u8,
    /// The value. All bytes except zero are permitted.
    value: []const u8,
) ExportError!void {
    if (name.len == 0 or std.ascii.isDigit(name[0])) return error.InvalidName;
    for (name) |byte| {
        if (!expand_module.isNameByte(byte)) return error.InvalidName;
    }

    switch (dialect) {
        .posix, .bash => try out.print("export {s}=", .{name}),
        .fish => try out.print("set -gx {s} ", .{name}),
    }
    try quote(dialect, out, value);
    try out.writeByte('\n');
}

/// Writes `bytes` as one word that the shell reads back without a change. A word
/// that is safe without quotes stays as it is, but not in `.fish`.
///
/// A shell word cannot hold a zero byte, so a value with one does not come back.
/// Do not write the word first in a command: `a=b` there sets a variable.
pub fn quote(dialect: Dialect, out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    if (bytes.len == 0) return out.writeAll("''");

    switch (dialect) {
        .posix => try quotePosix(out, bytes),
        .bash => try quoteBash(out, bytes),
        .fish => try quoteFish(out, bytes),
    }
}

fn quotePosix(out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    if (isBarePosix(bytes)) return out.writeAll(bytes);

    try out.writeByte('\'');
    for (bytes) |byte| {
        // A single quote cannot be inside single quotes.
        if (byte == '\'') {
            try out.writeAll("'\\''");
        } else {
            try out.writeByte(byte);
        }
    }
    try out.writeByte('\'');
}

fn isBarePosix(bytes: []const u8) bool {
    // zsh expands a word such as `=ls` to the path of the command.
    if (bytes[0] == '=') return false;

    for (bytes) |byte| {
        const is_bare = std.ascii.isAlphanumeric(byte) or
            std.mem.findScalar(u8, "_@%+=:,./-", byte) != null;
        if (!is_bare) return false;
    }

    return true;
}

fn quoteBash(out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    if (isBareBash(bytes)) return out.writeAll(bytes);

    try out.writeAll("$'");
    for (bytes) |byte| {
        switch (byte) {
            '\'', '\\' => try out.print("\\{c}", .{byte}),
            '\t' => try out.writeAll("\\t"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f, 0x7f...0xff => {
                try out.print("\\x{x:0>2}", .{byte});
            },
            else => try out.writeByte(byte),
        }
    }
    try out.writeByte('\'');
}

/// direnv keeps lowercase letters out of this set, so they get quotes.
fn isBareBash(bytes: []const u8) bool {
    for (bytes) |byte| {
        switch (byte) {
            ','...'9', '@'...'Z', '_' => {},
            else => return false,
        }
    }

    return true;
}

/// Fish has no `$'...'`, so an escape for a byte goes between two quoted parts.
fn quoteFish(out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    try out.writeByte('\'');
    for (bytes) |byte| {
        switch (byte) {
            '\'', '\\' => try out.print("\\{c}", .{byte}),
            '\t' => try out.writeAll("'\\t'"),
            '\n' => try out.writeAll("'\\n'"),
            '\r' => try out.writeAll("'\\r'"),
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f, 0x7f...0xff => {
                try out.print("'\\X{x:0>2}'", .{byte});
            },
            else => try out.writeByte(byte),
        }
    }
    try out.writeByte('\'');
}
