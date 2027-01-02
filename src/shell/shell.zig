//! Writes and reads the words of a shell command, for sh, bash, zsh and fish.
//!
//! The overview of the module is in `docs/shell.md`, beside this file.
//!
//! Adapted from baskingspot/stdx. The `.bash` and `.fish` byte classes are those
//! of direnv. See THIRD_PARTY.md.
//!
//! ```zig
//! // Show a command that a person can paste into their shell.
//! try stdx.shell.writeCommand(.posix, out, &.{ "rm", "my notes.txt" }); // rm 'my notes.txt'
//! ```

const std = @import("std");
const Io = std.Io;
const split_module = @import("split.zig");
const expand_module = @import("expand.zig");

// docs:context var out: *std.Io.Writer = undefined;
// docs:context var init: std.process.Init = undefined;
// docs:context var dialect: Dialect = undefined;
// docs:context var path: []const u8 = undefined;
// docs:context var name: []const u8 = undefined;

/// The words of a command line.
pub const Words = split_module.Words;
/// Why a text cannot be split.
pub const SplitError = split_module.SplitError;
/// Reads a command line into its words.
pub const split = split_module.split;
/// Puts values in the place of `$NAME`.
pub const expand = expand_module.expand;

/// The shell that reads the word.
///
/// ```zig
/// const dialect: stdx.shell.Dialect = .fish;
/// try stdx.shell.writeExport(dialect, out, "EDITOR", "zed"); // set -gx EDITOR 'zed'
/// ```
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

/// Whether `quote` changes `bytes`: it is empty, or not safe without quotes. It
/// is always true for `.fish`.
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
/// Use it to show a command that a person can paste into their shell. With
/// `.posix`, a program name such as `a=b` stays bare and sets a variable.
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

/// One quoted word, for `{f}` in a format string. `word` makes it.
///
/// ```zig
/// const path: stdx.shell.Word = stdx.shell.word(.posix, "my notes.txt");
/// try out.print("cat {f}", .{path}); // cat 'my notes.txt'
/// ```
pub const Word = struct {
    /// The shell that reads the word.
    dialect: Dialect,
    /// The bytes to quote. The caller owns them.
    bytes: []const u8,

    /// Writes the word, as `quote` does. `{f}` calls it.
    ///
    /// ```zig
    /// try out.print("cd {f}", .{stdx.shell.word(.fish, path)});
    /// ```
    pub fn format(
        /// The word.
        self: Word,
        /// Gets the text.
        out: *Io.Writer,
    ) Io.Writer.Error!void {
        return quote(self.dialect, out, self.bytes);
    }
};

/// A word that a format string can print with `{f}`.
///
/// ```zig
/// try out.print("rm -- {f}", .{stdx.shell.word(.posix, name)});
/// ```
pub fn word(
    /// The shell that reads the word.
    dialect: Dialect,
    /// The bytes of the word, which must stay valid until it is printed.
    bytes: []const u8,
) Word {
    return .{ .dialect = dialect, .bytes = bytes };
}

/// Why a line that names a variable cannot be written.
pub const ExportError = Io.Writer.Error || error{
    /// The name is empty, starts with a digit, or has a byte that is not a
    /// letter, a digit or `_`.
    InvalidName,
};

/// Why `writeList` failed.
pub const ListError = ExportError || error{
    /// An item has a `:`, which divides the items.
    InvalidItem,
};

/// Returns `error.InvalidName` when `name` cannot be the name of a variable.
fn checkName(
    /// The name to check.
    name: []const u8,
) error{
    /// The name is empty, starts with a digit, or has a byte that is not permitted.
    InvalidName,
}!void {
    if (name.len == 0 or std.ascii.isDigit(name[0])) return error.InvalidName;
    for (name) |byte| {
        if (!expand_module.isNameByte(byte)) return error.InvalidName;
    }
}

/// Writes one line that removes a variable: `unset NAME`, or `set -e NAME` for
/// fish.
///
/// ```zig
/// try stdx.shell.writeUnset(dialect, out, "VIRTUAL_ENV");
/// ```
///
/// Errors:
/// - `error.InvalidName`: the name could run as code.
/// - `error.WriteFailed`: the writer failed.
pub fn writeUnset(
    /// The shell that reads the line.
    dialect: Dialect,
    /// Gets the line, with its newline.
    out: *Io.Writer,
    /// The name of the variable.
    name: []const u8,
) ExportError!void {
    try checkName(name);
    switch (dialect) {
        .posix, .bash => try out.print("unset {s}\n", .{name}),
        .fish => try out.print("set -e {s}\n", .{name}),
    }
}

/// Writes one line that sets a variable to a list, such as a search path.
///
/// A program that the shell starts sees the items with `:` between them, in each
/// dialect. In fish the variable is a list, and in the other shells it is text.
///
/// ```zig
/// try stdx.shell.writeList(dialect, out, "MANPATH", &.{ "/opt/man", "/usr/share/man" });
/// ```
///
/// Errors:
/// - `error.InvalidName`: the name could run as code.
/// - `error.InvalidItem`: an item has a `:`.
/// - `error.WriteFailed`: the writer failed.
pub fn writeList(
    /// The shell that reads the line.
    dialect: Dialect,
    /// Gets the line, with its newline.
    out: *Io.Writer,
    /// The name of the variable.
    name: []const u8,
    /// The items, in order.
    items: []const []const u8,
) ListError!void {
    try checkName(name);
    for (items) |item| {
        if (std.mem.findScalar(u8, item, ':') != null) return error.InvalidItem;
    }

    if (dialect == .fish) {
        try out.print("set -gx --path {s}", .{name});
        for (items) |item| try out.print(" {f}", .{word(dialect, item)});
        return out.writeByte('\n');
    }

    // Quoted parts that touch are one word.
    try out.print("export {s}=", .{name});
    if (items.len == 0) try out.writeAll("''");
    for (items, 0..) |item, index| {
        if (index > 0) try out.writeByte(':');
        try quote(dialect, out, item);
    }
    try out.writeByte('\n');
}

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
    try checkName(name);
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
/// With `.posix`, do not write the word first in a command: `a=b` there sets a
/// variable.
///
/// ```zig
/// try out.writeAll("cd ");
/// try stdx.shell.quote(.posix, out, "My Documents"); // cd 'My Documents'
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn quote(
    /// The shell that reads the word.
    dialect: Dialect,
    /// Gets the text.
    out: *Io.Writer,
    /// The word. All bytes except zero are permitted.
    bytes: []const u8,
) Io.Writer.Error!void {
    if (bytes.len == 0) return out.writeAll("''");

    switch (dialect) {
        .posix => try quotePosix(out, bytes),
        .bash => try quoteBash(out, bytes),
        .fish => try quoteFish(out, bytes),
    }
}

/// Writes the word for `.posix`, in single quotes when it is not safe without them.
fn quotePosix(
    /// Gets the text.
    out: *Io.Writer,
    /// The bytes of the word. It is not empty.
    bytes: []const u8,
) Io.Writer.Error!void {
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

/// Whether the word is safe without quotes in `.posix`.
fn isBarePosix(
    /// The bytes of the word. It is not empty.
    bytes: []const u8,
) bool {
    // zsh expands a word such as `=ls` to the path of the command.
    if (bytes[0] == '=') return false;

    for (bytes) |byte| {
        const is_bare = std.ascii.isAlphanumeric(byte) or
            std.mem.findScalar(u8, "_@%+=:,./-", byte) != null;
        if (!is_bare) return false;
    }

    return true;
}

/// Writes the word for `.bash`, in `$'...'` when it is not safe without quotes.
fn quoteBash(
    /// Gets the text.
    out: *Io.Writer,
    /// The bytes of the word.
    bytes: []const u8,
) Io.Writer.Error!void {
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
fn isBareBash(
    /// The bytes of the word.
    bytes: []const u8,
) bool {
    for (bytes) |byte| {
        switch (byte) {
            ','...'9', '@'...'Z', '_' => {},
            else => return false,
        }
    }

    return true;
}

/// Fish has no `$'...'`, so an escape for a byte goes between two quoted parts.
fn quoteFish(
    /// Gets the text.
    out: *Io.Writer,
    /// The bytes of the word.
    bytes: []const u8,
) Io.Writer.Error!void {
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
